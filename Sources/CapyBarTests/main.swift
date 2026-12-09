import Foundation

// `swift run CapyBarTests` runs every suite; `swift run CapyBarTests clock vpn` runs the
// suites whose names contain one of the words. Exit code 0 means every check passed.

/// Every suite, in the order they run. A new `func …Tests()` in this folder must be
/// listed here: the full run fails if one is missing.
let suites: [(name: String, run: @MainActor () async -> Void)] = [
    ("allowlistTests", { allowlistTests() }),
    ("missingIconTests", { missingIconTests() }),
    ("roomTests", { roomTests() }),
    ("installLocationTests", { installLocationTests() }),
    ("preferencesTests", { preferencesTests() }),
    ("presserTests", { presserTests() }),
    ("scannerTests", { scannerTests() }),
    ("regressionTests", { regressionTests() }),
    ("outsideClickTests", { outsideClickTests() }),
    ("updateTests", { updateTests() }),
    ("keyComboTests", { keyComboTests() }),
    ("panelSearchTests", { panelSearchTests() }),
    ("keyboardTests", { keyboardTests() }),
    ("panelNotesTests", { panelNotesTests() }),
    ("vpnTests", { vpnTests() }),
    ("captureTests", { captureTests() }),
    ("captureWatchTests", { captureWatchTests() }),
    ("clockTests", { clockTests() }),
    ("clockRestrictionTests", { clockRestrictionTests() }),
    ("menuBarAgentWatchTests", { menuBarAgentWatchTests() }),
    ("restrictionTests", { await restrictionTests() }),
    ("reliabilityTests", { await reliabilityTests() }),
    ("localizationTests", { localizationTests() }),
]

/// Suite functions declared in this folder's files: top-level, non-private `func …Tests()`.
@MainActor
func declaredSuites() -> Set<String> {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    var names: Set<String> = []
    for file in files where file.pathExtension == "swift" {
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        for match in text.matches(of: /(?m)^func (\w+Tests)\(\)/) { names.insert(String(match.1)) }
    }
    return names
}

let filters = CommandLine.arguments.dropFirst().map { $0.lowercased() }
let selected = suites.filter { suite in
    filters.isEmpty || filters.contains { suite.name.lowercased().contains($0) }
}
if selected.isEmpty {
    print("No suite matches \(filters.joined(separator: " ")). Suites:")
    suites.forEach { print("  \($0.name)") }
    exit(1)
}

for suite in selected { await suite.run() }

if filters.isEmpty {
    section("Test harness")
    let declared = declaredSuites()
    let listed = Set(suites.map(\.name))
    check(!declared.isEmpty, "suite functions are found in the test sources")
    check(
        declared.isSubset(of: listed),
        "every suite in the folder runs (missing: \(declared.subtracting(listed).sorted()))")
    check(listed.isSubset(of: declared), "every listed suite exists (stale: \(listed.subtracting(declared).sorted()))")
}

if passed == 0, failures == 0 {
    print("\nno checks ran")
    exit(1)
}
print(failures == 0 ? "\nall \(passed) passed" : "\n\(failures) failed, \(passed) passed")
exit(failures == 0 ? 0 : 1)
