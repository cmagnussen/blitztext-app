import XCTest

final class AppLanguageTests: XCTestCase {
    private let suiteName = "AppLanguageTests-\(UUID().uuidString)"

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }

    func testStoreEnglishSetsAppleLanguages() {
        withDefaults { defaults in
            AppLanguage.english.store(in: defaults)
            XCTAssertEqual(AppLanguage.stored(in: defaults), .english)
            XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["en"])
        }
    }

    func testStoreSystemRemovesAppleLanguages() {
        withDefaults { defaults in
            AppLanguage.german.store(in: defaults)
            AppLanguage.system.store(in: defaults)
            XCTAssertEqual(AppLanguage.stored(in: defaults), .system)
            // object(forKey:) would fall back to the global domain, so look at the suite's own domain.
            XCTAssertNil(defaults.persistentDomain(forName: suiteName)?["AppleLanguages"])
        }
    }

    func testUnknownStoredValueIsSystem() {
        withDefaults { defaults in
            defaults.set("klingon", forKey: "BlitztextAppLanguage")
            XCTAssertEqual(AppLanguage.stored(in: defaults), .system)
        }
    }

    func testDefaultDictationLanguage() {
        XCTAssertEqual(AppLanguage.defaultDictationLanguage(preferredLocalizations: ["en-US"]), "en")
        XCTAssertEqual(AppLanguage.defaultDictationLanguage(preferredLocalizations: ["de"]), "de")
        XCTAssertEqual(AppLanguage.defaultDictationLanguage(preferredLocalizations: ["fr"]), "de")
        XCTAssertEqual(AppLanguage.defaultDictationLanguage(preferredLocalizations: []), "de")
    }

    func testNeedsRestart() {
        func check(_ l: AppLanguage, launch: String?, sys: [String] = []) -> Bool {
            AppLanguage.needsRestart(selected: l, launchLocalization: launch, systemPreferred: sys)
        }
        XCTAssertTrue(check(.english, launch: "de"))
        XCTAssertFalse(check(.german, launch: "de"))
        XCTAssertFalse(check(.system, launch: "en", sys: ["en-US"]))
        XCTAssertTrue(check(.system, launch: "en", sys: ["de-DE"]))
        XCTAssertFalse(check(.german, launch: nil))
        XCTAssertFalse(check(.german, launch: "fr"))
        XCTAssertFalse(check(.system, launch: "de", sys: ["fr-FR"]))
    }
}
