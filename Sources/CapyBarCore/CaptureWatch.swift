import CoreAudio
import CoreMediaIO
import Foundation
import os

private let logger = Log.logger("capture")

/// Whether any app records from a microphone or a camera right now.
public struct CaptureStatus: Equatable, Sendable {
    public var microphone: Bool
    public var camera: Bool

    public init(microphone: Bool = false, camera: Bool = false) {
        self.microphone = microphone
        self.camera = camera
    }

    public enum Dot: Hashable, Sendable {
        case microphone, camera
    }

    /// The dot on the capybara, coloured like macOS's own indicator: green for the camera,
    /// which wins because it usually comes with the microphone, orange for the microphone.
    public var dot: Dot? {
        camera ? .camera : microphone ? .microphone : nil
    }

    public var isActive: Bool { camera || microphone }

    /// The panel row's title.
    public var title: String {
        switch (camera, microphone) {
        case (true, true): String(localized: "Camera and Microphone")
        case (true, false): String(localized: "Camera")
        default: String(localized: "Microphone")
        }
    }

    /// For the capybara's tooltip and VoiceOver; nil while nothing is in use.
    public var statusLine: String? {
        switch (camera, microphone) {
        case (true, true): String(localized: "Camera and microphone in use")
        case (true, false): String(localized: "Camera in use")
        case (false, true): String(localized: "Microphone in use")
        case (false, false): nil
        }
    }

    /// The panel row's glyph; the camera wins, as for the dot.
    public var symbol: String { camera ? "video.fill" : "mic.fill" }
}

/// A Core Audio or Core Media IO object the watch listens to.
package enum CaptureObject: Hashable, Sendable {
    /// Core Audio's daemon restarted: every listener is gone and must be added again.
    case audioService
    /// The list of processes that use Core Audio.
    case audioProcessList
    /// The list of audio devices.
    case audioDeviceList
    /// Which input device is the default: a Bluetooth headset switching to its microphone.
    case defaultInputDevice
    /// Whether any process uses this audio device. The most reliable signal: Core Audio
    /// doesn't announce a process's own input starting or stopping reliably (measured on
    /// 27.2.1: Chrome's never did). Output devices too: a Bluetooth headset's microphone
    /// may never say it runs, while its output changes when a call starts.
    case audioDevice(UInt32)
    /// Whether this process records. Not reliable alone, but sometimes the only signal.
    case audioProcess(UInt32)
    /// The list of cameras.
    case cameraList
    /// Whether any process uses this camera.
    case camera(UInt32)
}

/// A process using Core Audio, as read right now.
package struct AudioProcess: Equatable, Sendable {
    package var pid: pid_t
    package var isRunningInput: Bool
    /// The devices it reads from; empty when Core Audio doesn't say, which doesn't count
    /// as the microphone.
    package var inputDevices: [UInt32]

    package init(pid: pid_t, isRunningInput: Bool, inputDevices: [UInt32] = []) {
        self.pid = pid
        self.isRunningInput = isRunningInput
        self.inputDevices = inputDevices
    }
}

/// What the watch reads. `SystemCaptureHardware` asks Core Audio and Core Media IO;
/// tests pass a fake.
@MainActor
package protocol CaptureHardware: AnyObject {
    func audioProcesses() -> [UInt32]
    /// Nil once the process is gone.
    func audioProcess(_ id: UInt32) -> AudioProcess?
    func audioDevices() -> [UInt32]
    /// A device that hears a microphone: false for one that only captures what the Mac
    /// plays (a process tap, which macOS shows in purple, not orange).
    func isMicrophone(_ device: UInt32) -> Bool
    func cameras() -> [UInt32]
    /// A virtual camera (OBS, Camo) may say it runs all the time; a real one behind it
    /// still says so when used.
    func isVirtual(camera id: UInt32) -> Bool
    func isRunning(camera id: UInt32) -> Bool
    /// Calls `changed` on the main actor whenever the object changes. False if it can't.
    func listen(to object: CaptureObject, changed: @escaping @MainActor () -> Void) -> Bool
    func stopListening(to object: CaptureObject)
}

/// Tells when an app starts or stops using a microphone or a camera. Event-driven: Core
/// Audio and Core Media IO announce changes of the devices, processes and cameras, and
/// each one reads everything again, so nothing polls. CapyBar only reads whether they're
/// in use; it never opens a microphone or camera, so this needs no permission.
///
/// One-shot waits smooth the signals: everything is read once more shortly after a
/// change (a value can flip after its announcement), and the microphone or the camera
/// goes off only once it has been off for a moment of its own (an app restarting its
/// input would make it blink).
@MainActor
public final class CaptureWatch {
    /// The second read after a change.
    package static let settleDelay: Duration = .milliseconds(500)
    /// How long something must be off before its dot goes.
    package static let offDelay: Duration = .seconds(1)

    private let hardware: any CaptureHardware
    private let ownPID: pid_t
    private let scheduler: any OneShotScheduler
    private let onChange: @MainActor (CaptureStatus) -> Void
    private var listening = Set<CaptureObject>()
    private var isWatching = false
    private var settleRead: ScheduledAction?
    /// Waits for the microphone or the camera to stay off for `offDelay`.
    private var offReads: [CaptureStatus.Dot: ScheduledAction] = [:]
    private static let everything: Set<CaptureStatus.Dot> = [.microphone, .camera]
    public private(set) var status = CaptureStatus()

    public convenience init(onChange: @escaping @MainActor (CaptureStatus) -> Void) {
        self.init(hardware: SystemCaptureHardware(), ownPID: getpid(), onChange: onChange)
    }

    package init(
        hardware: any CaptureHardware, ownPID: pid_t, scheduler: any OneShotScheduler = TaskScheduler(),
        onChange: @escaping @MainActor (CaptureStatus) -> Void
    ) {
        self.hardware = hardware
        self.ownPID = ownPID
        self.scheduler = scheduler
        self.onChange = onChange
    }

    /// Always listened to; per-device, per-process and per-camera listeners come and go
    /// with them.
    private static let lists: Set<CaptureObject> = [
        .audioService, .audioProcessList, .audioDeviceList, .defaultInputDevice, .cameraList,
    ]

    /// Starts watching and reports at once if something is in use.
    public func start() {
        guard !isWatching else { return }
        isWatching = true
        refresh(offNow: Self.everything)
    }

    /// Adds every listener again and reads everything, reporting what changed. For when
    /// listeners may have been lost: Core Audio restarted, the Mac woke, the user came back.
    public func resync() {
        guard isWatching else { return }
        stopListeningToAll()
        changed()
    }

    /// Stops listening. The status goes back to nothing in use, without a report.
    public func stop() {
        guard isWatching else { return }
        isWatching = false
        stopListeningToAll()
        settleRead?.cancel()
        settleRead = nil
        for read in offReads.values { read.cancel() }
        offReads = [:]
        status = CaptureStatus()
    }

    private func stopListeningToAll() {
        for object in listening { hardware.stopListening(to: object) }
        listening = []
    }

    /// Something announced a change: read now, and once more a moment later.
    private func changed() {
        refresh(offNow: [])
        settleRead?.cancel()
        settleRead = scheduler.schedule(after: Self.settleDelay) { [weak self] in
            self?.settleRead = nil
            self?.refresh(offNow: [])
        }
    }

    /// Reads everything again: a handful of property reads, only when something changed.
    /// The microphone or camera that went off stays shown until `offDelay` has passed
    /// since it did, unless it is in `offNow`.
    private func refresh(offNow: Set<CaptureStatus.Dot>) {
        guard isWatching else { return }
        let read = readStatus()
        let shown = CaptureStatus(
            microphone: shows(.microphone, read: read.microphone, was: status.microphone, offNow: offNow),
            camera: shows(.camera, read: read.camera, was: status.camera, offNow: offNow))
        guard shown != status else { return }
        // Debug and private: the system log must not keep a history of when they were used.
        let state = "microphone \(shown.microphone ? "on" : "off"), camera \(shown.camera ? "on" : "off")"
        logger.debug("\(state, privacy: .private)")
        status = shown
        onChange(shown)
    }

    /// Whether `source` shows. On while read on, which ends its wait to go off; once off,
    /// still shown until its own wait ends, so another one stopping can't cut it short.
    private func shows(_ source: CaptureStatus.Dot, read: Bool, was: Bool, offNow: Set<CaptureStatus.Dot>) -> Bool {
        if read || offNow.contains(source) || !was {
            offReads.removeValue(forKey: source)?.cancel()
            return read
        }
        if offReads[source] == nil {
            offReads[source] = scheduler.schedule(after: Self.offDelay) { [weak self] in
                self?.offReads[source] = nil
                self?.refresh(offNow: [source])
            }
        }
        return true
    }

    private func readStatus() -> CaptureStatus {
        // Listen before reading, so a change in between still gets reported: the lists
        // before they are read, each device, process and camera before its state is.
        for object in Self.lists.subtracting(listening) { listen(to: object) }
        let devices = hardware.audioDevices()
        let processes = hardware.audioProcesses()
        let cameras = hardware.cameras().filter { !hardware.isVirtual(camera: $0) }
        follow(
            Self.lists.union(
                devices.map(CaptureObject.audioDevice) + processes.map(CaptureObject.audioProcess)
                    + cameras.map(CaptureObject.camera)))
        // Which process records is read from the processes: a device may be used by
        // CapyBar's own process only, or only to capture what the Mac plays. Input from
        // devices Core Audio doesn't name isn't counted: it may be a tap, which macOS
        // shows in purple, and an orange dot for it would be wrong.
        let microphone = processes.contains { id in
            guard let process = hardware.audioProcess(id), process.isRunningInput, process.pid != ownPID else {
                return false
            }
            return process.inputDevices.contains(where: hardware.isMicrophone)
        }
        let camera = cameras.contains { hardware.isRunning(camera: $0) }
        return CaptureStatus(microphone: microphone, camera: camera)
    }

    /// Listens to the lists and to what exists now, and no longer to gone ones. A
    /// listener that failed to add is tried again here, on the next change.
    private func follow(_ objects: Set<CaptureObject>) {
        for object in listening.subtracting(objects) {
            hardware.stopListening(to: object)
            listening.remove(object)
        }
        for object in objects.subtracting(listening) { listen(to: object) }
    }

    private func listen(to object: CaptureObject) {
        let restarted = object == .audioService
        let changed: @MainActor () -> Void = { [weak self] in
            if restarted { self?.resync() } else { self?.changed() }
        }
        if hardware.listen(to: object, changed: changed) {
            listening.insert(object)
        }
    }
}

// MARK: - Core Audio and Core Media IO

/// Listeners go through the C API with a token as client data: removing a block listener
/// returns success but leaves it firing (measured on 27.2), because Swift hands Core
/// Audio a new block for the same closure each time.
@MainActor
final class SystemCaptureHardware: CaptureHardware {
    private var audioListeners: [CaptureObject: (AudioObjectID, AudioObjectPropertyAddress, Int)] = [:]
    private var cameraListeners: [CaptureObject: (CMIOObjectID, CMIOObjectPropertyAddress, Int)] = [:]

    /// What each token calls. Shared by every instance: the C callback can't capture.
    private static var handlers: [Int: @MainActor () -> Void] = [:]
    private static var nextToken = 1

    /// Runs on the main actor; a token already removed does nothing.
    fileprivate static func fire(_ token: Int) {
        handlers[token]?()
    }

    func audioProcesses() -> [UInt32] {
        Self.audioIDs(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    }

    func audioProcess(_ id: UInt32) -> AudioProcess? {
        guard let pid = Self.audioValue(id, kAudioProcessPropertyPID, as: pid_t.self),
            let input = Self.audioValue(id, kAudioProcessPropertyIsRunningInput, as: UInt32.self)
        else { return nil }
        let devices = Self.audioIDs(id, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput)
        return AudioProcess(pid: pid, isRunningInput: input != 0, inputDevices: devices)
    }

    func audioDevices() -> [UInt32] {
        Self.audioIDs(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
    }

    /// Has input streams of its own, or is an aggregate (voice processing makes one of
    /// the microphone and speakers) with such a device in it. An aggregate of taps alone
    /// has none.
    func isMicrophone(_ device: UInt32) -> Bool {
        let transport = Self.audioValue(device, kAudioDevicePropertyTransportType, as: UInt32.self)
        guard transport == kAudioDeviceTransportTypeAggregate else { return Self.hasInput(device) }
        return Self.audioIDs(device, kAudioAggregateDevicePropertyActiveSubDeviceList).contains { sub in
            Self.audioValue(sub, kAudioDevicePropertyTransportType, as: UInt32.self)
                != kAudioDeviceTransportTypeAggregate && Self.hasInput(sub)
        }
    }

    func cameras() -> [UInt32] {
        var address = Self.cameraAddress(kCMIOHardwarePropertyDevices)
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    /// Transport type 'virt', as OBS's and Camo's cameras report.
    func isVirtual(camera id: UInt32) -> Bool {
        Self.cameraValue(id, kCMIODevicePropertyTransportType) == 0x7669_7274
    }

    func isRunning(camera id: UInt32) -> Bool {
        (Self.cameraValue(id, kCMIODevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0
    }

    func listen(to object: CaptureObject, changed: @escaping @MainActor () -> Void) -> Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        switch object {
        case .audioService: return listenAudio(object, system, kAudioHardwarePropertyServiceRestarted, changed)
        case .audioProcessList: return listenAudio(object, system, kAudioHardwarePropertyProcessObjectList, changed)
        case .audioDeviceList: return listenAudio(object, system, kAudioHardwarePropertyDevices, changed)
        case .defaultInputDevice:
            return listenAudio(object, system, kAudioHardwarePropertyDefaultInputDevice, changed)
        case .audioDevice(let id): return listenAudio(object, id, kAudioDevicePropertyDeviceIsRunningSomewhere, changed)
        case .audioProcess(let id): return listenAudio(object, id, kAudioProcessPropertyIsRunningInput, changed)
        case .cameraList:
            return listenCamera(object, CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices, changed)
        case .camera(let id):
            return listenCamera(object, id, kCMIODevicePropertyDeviceIsRunningSomewhere, changed)
        }
    }

    func stopListening(to object: CaptureObject) {
        if let (id, address, token) = audioListeners.removeValue(forKey: object) {
            var address = address
            AudioObjectRemovePropertyListener(id, &address, audioListenerProc, Self.clientData(token))
            Self.handlers[token] = nil
        }
        if let (id, address, token) = cameraListeners.removeValue(forKey: object) {
            var address = address
            CMIOObjectRemovePropertyListener(id, &address, cameraListenerProc, Self.clientData(token))
            Self.handlers[token] = nil
        }
    }

    private func listenAudio(
        _ object: CaptureObject, _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
        _ changed: @escaping @MainActor () -> Void
    ) -> Bool {
        var address = Self.audioAddress(selector)
        let token = Self.register(changed)
        guard AudioObjectAddPropertyListener(id, &address, audioListenerProc, Self.clientData(token)) == noErr else {
            Self.handlers[token] = nil
            return false
        }
        audioListeners[object] = (id, address, token)
        return true
    }

    private func listenCamera(
        _ object: CaptureObject, _ id: CMIOObjectID, _ selector: Int, _ changed: @escaping @MainActor () -> Void
    ) -> Bool {
        var address = Self.cameraAddress(selector)
        let token = Self.register(changed)
        guard CMIOObjectAddPropertyListener(id, &address, cameraListenerProc, Self.clientData(token)) == noErr else {
            Self.handlers[token] = nil
            return false
        }
        cameraListeners[object] = (id, address, token)
        return true
    }

    private static func register(_ changed: @escaping @MainActor () -> Void) -> Int {
        let token = nextToken
        nextToken += 1
        handlers[token] = changed
        return token
    }

    private static func clientData(_ token: Int) -> UnsafeMutableRawPointer? {
        UnsafeMutableRawPointer(bitPattern: token)
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func audioIDs(
        _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func audioAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func cameraAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func cameraValue(_ id: CMIOObjectID, _ selector: Int) -> UInt32? {
        var address = cameraAddress(selector)
        var value: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        guard CMIOObjectGetPropertyData(id, &address, 0, nil, size, &used, &value) == noErr else { return nil }
        return value
    }

    private static func audioValue<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, as: T.Type) -> T? {
        var address = audioAddress(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }
}

/// Core Audio calls this on a thread of its own; the handler runs on the main actor.
private func audioListenerProc(
    _: AudioObjectID, _: UInt32, _: UnsafePointer<AudioObjectPropertyAddress>, _ data: UnsafeMutableRawPointer?
) -> OSStatus {
    let token = Int(bitPattern: data)
    DispatchQueue.main.async { MainActor.assumeIsolated { SystemCaptureHardware.fire(token) } }
    return noErr
}

/// Core Media IO calls this on a thread of its own; the handler runs on the main actor.
private func cameraListenerProc(
    _: CMIOObjectID, _: UInt32, _: UnsafePointer<CMIOObjectPropertyAddress>?, _ data: UnsafeMutableRawPointer?
) -> OSStatus {
    let token = Int(bitPattern: data)
    DispatchQueue.main.async { MainActor.assumeIsolated { SystemCaptureHardware.fire(token) } }
    return noErr
}
