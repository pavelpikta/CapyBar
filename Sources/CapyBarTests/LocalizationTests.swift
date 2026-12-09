import Foundation

/// The Russian strings file is read by hand-written code paths only at runtime, so a
/// broken quote or a lost placeholder would show up as English text or a wrong sentence.
@MainActor
func localizationTests() {
    section("Localization: Russian strings")
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources/ru.lproj/Localizable.strings")
    guard let table = NSDictionary(contentsOf: url) as? [String: String] else {
        check(false, "Resources/ru.lproj/Localizable.strings parses")
        return
    }
    check(!table.isEmpty, "the Russian table has strings")
    func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?(?:lld|ld|d|@)/).map { String($0.0) }.sorted()
    }
    for (key, value) in table {
        check(!value.isEmpty, "translation of “\(key)” is not empty")
        check(placeholders(key) == placeholders(value), "translation of “\(key)” keeps its placeholders")
    }
}
