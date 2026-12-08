import CapyBarCore
import Foundation

// What keeps hidden icons hidden through sleep, restarts of MenuBarAgent, a login and
// app updates. The system is faked: `RestrictionKeeper` gets a scripted `resend` and a
// `ManualClock`, so it runs with the shipping delays without waiting for them. One
// section keeps the real timers, over a real `Restriction` and `FakeBackend`.

/// Real-timer delays short enough for tests, long enough to tell the triggers apart.
private let fastPolicy = RestrictionKeeper.Policy(
    firstDelay: [
        .agentRestarted: .milliseconds(10), .woke: .milliseconds(20), .sessionActivated: .milliseconds(10),
        .failed: .milliseconds(10),
    ],
    maxAttempts: 3)

/// Polls until `condition` holds, so the test does not race the timers it waits for.
@MainActor
private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        await wait(.milliseconds(2))
    }
    return true
}

@MainActor
private func checkEventually(
    _ name: String, file: String = #fileID, line: Int = #line, _ condition: () -> Bool
) async {
    let holds = await waitUntil(condition)
    check(holds, name, file: file, line: line)
}

/// A resend that answers from a script: true = MenuBarAgent accepted it. Its keeper
/// runs on `clock` with the shipping delays, so the tests move time instead of waiting.
@MainActor
private final class ScriptedResend {
    var answers: [Bool]
    private(set) var calls = 0
    var wanted = true
    /// Runs inside each resend, with its number, before it answers.
    var onCall: ((Int) -> Void)?
    let clock = ManualClock()

    init(answers: [Bool] = []) { self.answers = answers }

    func makeKeeper() -> RestrictionKeeper {
        RestrictionKeeper(
            policy: .standard, scheduler: clock,
            isWanted: { [unowned self] in wanted },
            resend: { [unowned self] done in
                calls += 1
                onCall?(calls)
                done(answers.isEmpty ? true : answers.removeFirst())
            })
    }
}

@MainActor
func reliabilityTests() async {
    section("Reliability: retry policy")
    do {
        let policy = RestrictionKeeper.Policy.standard
        check(policy.delay(for: .agentRestarted, attempt: 1) == .seconds(1), "restart: first resend after 1 s")
        check(policy.delay(for: .agentRestarted, attempt: 3) == .seconds(4), "each retry waits twice as long")
        check(policy.delay(for: .woke, attempt: 1) == .seconds(2), "wake: 2 s, so the menu bar is back first")
        check(
            policy.delay(for: .failed, attempt: 4) == .seconds(16),
            "failure: the last retry ~30 s after the first")
        check(policy.delay(for: .failed, attempt: 1000) > .zero, "a huge attempt number does not overflow")
        check(
            RestrictionKeeper.Trigger.allCases.allSatisfy { policy.firstDelay[$0] != nil },
            "every trigger has a delay")
    }

    section("Reliability: MenuBarAgent restarts, the Mac wakes, the session returns")
    for trigger in [RestrictionKeeper.Trigger.agentRestarted, .woke, .sessionActivated] {
        let script = ScriptedResend()
        let keeper = script.makeKeeper()
        let delay = RestrictionKeeper.Policy.standard.delay(for: trigger, attempt: 1)
        keeper.trigger(trigger)
        script.clock.advance(by: delay - .milliseconds(1))
        check(script.calls == 0 && keeper.isWaiting, "\(trigger): waits before resending")
        script.clock.advance(by: .milliseconds(1))
        check(script.calls == 1, "\(trigger): sends the restriction again after \(delay)")
        script.clock.advance(by: .seconds(60))
        check(script.calls == 1, "\(trigger): sends the restriction again once")
        check(keeper.lastOutcome == .restored(trigger, attempt: 1), "\(trigger): restored")
        check(!keeper.isWaiting && script.clock.waiting == 0, "\(trigger): nothing left waiting")
    }

    section("Reliability: nothing to restore")
    do {
        let script = ScriptedResend()
        script.wanted = false
        let keeper = script.makeKeeper()
        keeper.trigger(.woke)
        script.clock.advance(by: .seconds(60))
        check(script.calls == 0 && keeper.lastOutcome == nil, "nothing hidden running: no resend")
        check(script.clock.waiting == 0, "and nothing is scheduled")

        script.wanted = true
        keeper.trigger(.woke)
        script.wanted = false  // the user showed every icon before the resend was due
        script.clock.advance(by: .seconds(60))
        check(script.calls == 0, "paused before the resend: it is skipped")

        script.wanted = true
        keeper.trigger(.agentRestarted)
        keeper.cancel()
        check(script.clock.waiting == 0, "cancel drops a waiting resend at once")
        script.clock.advance(by: .seconds(60))
        check(script.calls == 0 && !keeper.isWaiting, "cancel drops a waiting resend")
    }

    section("Reliability: MenuBarAgent not ready yet (login, restart)")
    do {
        let script = ScriptedResend(answers: [false, true])
        let keeper = script.makeKeeper()
        keeper.trigger(.failed)
        script.clock.advance(by: .seconds(2))
        check(script.calls == 1, "a failure is resent after 2 s")
        script.clock.advance(by: .seconds(4) - .milliseconds(1))
        check(script.calls == 1, "the refused resend waits twice as long before the retry")
        script.clock.advance(by: .milliseconds(1))
        check(script.calls == 2, "a refused resend is retried")
        check(keeper.lastOutcome == .restored(.failed, attempt: 2), "restored on the second attempt")
    }
    do {
        let script = ScriptedResend(answers: Array(repeating: false, count: 10))
        let keeper = script.makeKeeper()
        keeper.trigger(.agentRestarted)
        // 1 + 2 + 4 + 8 s: about 15 s after a restart, as documented.
        script.clock.advance(by: .seconds(15) - .milliseconds(1))
        check(script.calls == 3 && keeper.lastOutcome == nil, "three refusals in the first 15 s")
        script.clock.advance(by: .milliseconds(1))
        check(keeper.lastOutcome == .gaveUp(.agentRestarted, attempts: 4), "reports that it gave up after 15 s")
        script.clock.advance(by: .seconds(600))
        check(script.calls == 4, "gives up after maxAttempts, no endless loop")
        check(!keeper.isWaiting && script.clock.waiting == 0, "nothing keeps running after giving up")
    }
    do {
        let script = ScriptedResend(answers: [false, false, false])
        // The hidden app quits while the first resend is refused.
        script.onCall = { [unowned script] call in if call == 1 { script.wanted = false } }
        let keeper = script.makeKeeper()
        keeper.trigger(.failed)
        script.clock.advance(by: .seconds(60))
        check(script.calls == 1, "stops retrying once nothing hidden runs")
        check(keeper.lastOutcome == .gaveUp(.failed, attempts: 1), "and says so")
    }

    section("Reliability: several events at once")
    do {
        let script = ScriptedResend()
        let keeper = script.makeKeeper()
        // Waking often restarts MenuBarAgent too: one resend covers both.
        keeper.trigger(.woke)
        keeper.trigger(.agentRestarted)
        keeper.trigger(.sessionActivated)
        check(script.clock.waiting == 1, "back-to-back triggers leave one resend waiting")
        script.clock.advance(by: .seconds(60))
        check(script.calls == 1, "back-to-back triggers make one resend")
        check(keeper.lastOutcome == .restored(.sessionActivated, attempt: 1), "the newest trigger wins")
    }
    do {
        // A reply to an older resend must not schedule a retry over a newer trigger.
        let clock = ManualClock()
        var pending: [(Bool) -> Void] = []
        var calls = 0
        let keeper = RestrictionKeeper(
            policy: .standard, scheduler: clock, isWanted: { true },
            resend: { done in
                calls += 1
                pending.append(done)
            })
        keeper.trigger(.failed)
        clock.advance(by: .seconds(2))
        check(calls == 1, "first resend is in flight")
        keeper.trigger(.agentRestarted)
        pending.removeFirst()(false)  // the stale reply arrives: refused
        check(clock.waiting == 1, "the stale refusal did not add a retry")
        clock.advance(by: .seconds(1))
        check(calls == 2, "the newer trigger resends after its own delay")
        clock.advance(by: .seconds(60))
        check(calls == 2, "and only once")
        pending.removeFirst()(true)
        check(keeper.lastOutcome == .restored(.agentRestarted, attempt: 1), "the newer trigger's reply counts")
    }
    do {
        // The reverse order: a trigger while the reply to the first resend is still out,
        // then that reply accepts. The newer trigger's resend still goes out.
        let clock = ManualClock()
        var pending: [(Bool) -> Void] = []
        let keeper = RestrictionKeeper(
            policy: .standard, scheduler: clock, isWanted: { true },
            resend: { done in pending.append(done) })
        keeper.trigger(.woke)
        clock.advance(by: .seconds(2))
        keeper.trigger(.sessionActivated)
        pending.removeFirst()(true)
        check(keeper.lastOutcome == nil, "a stale acceptance is not reported as restored")
        clock.advance(by: .seconds(1))
        check(pending.count == 1, "the newer trigger resends anyway")
    }

    // The real timers, once: everything above runs on a `ManualClock`.
    section("Reliability: with the real Restriction")
    do {
        let fake = FakeBackend()
        // Long enough that a slow CI machine replies in time, short enough to test the timeout.
        let restriction = makeRestriction(fake, timeout: .milliseconds(300))
        let allowed: Set<String> = ["capybar", "visible.app"]
        restriction.apply(allowing: allowed)
        fake.reply(0)
        let keeper = RestrictionKeeper(
            policy: fastPolicy, scheduler: TaskScheduler(), isWanted: { true },
            resend: { done in restriction.apply(allowing: allowed, force: true) { done($0 == nil) } })

        // MenuBarAgent restarted: the same list goes out again, although it did not change.
        keeper.trigger(.agentRestarted)
        await checkEventually("restart: the same allowlist is resent") {
            fake.activations == 2 && fake.ids(of: 1) == allowed.sorted()
        }
        fake.reply(1)
        check(fake.alive == [1], "the old assertion is released once the new one holds")
        check(keeper.lastOutcome == .restored(.agentRestarted, attempt: 1), "restored")

        // The new MenuBarAgent is still starting and refuses: Restriction fails open
        // (every icon visible) and the keeper tries again.
        keeper.trigger(.sessionActivated)
        await checkEventually("session back: resent") { fake.activations == 3 }
        fake.reply(2, error: "Connection invalid")
        check(restriction.allowed == nil, "refused: fail open, every icon visible")
        await checkEventually("the keeper retries") { fake.activations == 4 }
        fake.reply(3)
        check(restriction.allowed == allowed, "hidden again")
        check(keeper.lastOutcome == .restored(.sessionActivated, attempt: 2), "restored on the second attempt")

        // After wake MenuBarAgent may not answer at all: the reply timeout fails
        // open, and the keeper tries again.
        keeper.trigger(.woke)
        await checkEventually("wake: resent") { fake.activations == 5 }
        await checkEventually("no answer: fail open after the timeout") { restriction.allowed == nil }
        await checkEventually("the keeper retries") { fake.activations == 6 }
        fake.reply(5)
        check(restriction.allowed == allowed, "hidden again")
        check(keeper.lastOutcome == .restored(.woke, attempt: 2), "restored on the second attempt")
        check(fake.alive == [5], "exactly one assertion alive, nothing leaked")
    }

    section("Reliability: a hidden app updates and relaunches")
    do {
        let own = "capybar"
        let known: Set<String> = ["finder", "slack", "dropbox"]
        let hidden: Set<String> = ["dropbox"]
        let before = Allowlist.compute(
            running: ["finder", "slack", "dropbox"], known: known, hidden: hidden, ownBundleID: own)
        let whileQuit = Allowlist.compute(
            running: ["finder", "slack"], known: known, hidden: hidden, ownBundleID: own)
        let after = Allowlist.compute(
            running: ["finder", "slack", "dropbox"], known: known, hidden: hidden, ownBundleID: own)
        check(
            before == whileQuit && whileQuit == after, "quitting and relaunching does not change the allowlist")
        check(!after.contains("dropbox"), "the updated app is still hidden: it is matched by bundle ID")
        check(
            !Allowlist.needsRestriction(running: ["finder", "slack"], hidden: hidden, ownBundleID: own),
            "while it is quit no assertion is held (no side effects)")
        check(
            Allowlist.needsRestriction(
                running: ["finder", "slack", "dropbox"], hidden: hidden, ownBundleID: own),
            "back after the update: hidden again")

        let fake = FakeBackend()
        let restriction = makeRestriction(fake)
        restriction.apply(allowing: before)
        fake.reply(0)
        restriction.apply(allowing: after)
        check(fake.activations == 1, "an unchanged allowlist is not resent: no menu bar re-layout")
    }

    section("Reliability: the real-Mac check reads markers the app writes")
    do {
        let text = repoFile("scripts/check-reliability.sh")
        // The script escapes dots for grep: `event=keeper\.restored`.
        let used = Set(
            text.replacingOccurrences(of: "\\.", with: ".").matches(of: /event=([a-z]+\.[a-z-]+)/).map {
                String($0.1)
            })
        let known = Set(LogEvent.allCases.map(\.rawValue))
        check(!used.isEmpty, "the script looks for [event=…] markers")
        check(
            used.isSubset(of: known),
            "every marker the script looks for is logged (unknown: \(used.subtracting(known).sorted()))")
        check(
            LogEvent.keeperRestored.tag("trigger=woke attempt=2")
                == "[event=keeper.restored trigger=woke attempt=2]",
            "a marker with details")
        check(LogEvent.restrictionCleared.tag() == "[event=restriction.cleared]", "a marker without details")
    }

    section("Reliability: after a restart (login)")
    do {
        // Apps that open at login after CapyBar create their icons while already hidden;
        // the cubby still lists them so they can be opened.
        check(
            Allowlist.needsUnscannedEntry(
                bundleID: "dropbox", scanned: [], hidden: ["dropbox"], iconless: [], ownBundleID: "capybar"),
            "a hidden app with no scanned icon still gets a place in the cubby")
    }
}
