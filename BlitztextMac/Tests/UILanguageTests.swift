import XCTest

final class UILanguageTests: XCTestCase {
    private let both: [UILanguage] = [.german, .english]

    // MARK: - Resolution from the preferred languages

    func testFirstOfferedPreferredLanguageWins() {
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["en-US", "de-DE"], offered: both), .english)
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["de-CH", "en-GB"], offered: both), .german)
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["fr-FR", "en-GB", "de"], offered: both), .english)
    }

    func testSwissGermanCountsAsGerman() {
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["gsw-CH", "en"], offered: both), .german)
    }

    func testNoOfferedLanguageFallsBackToGerman() {
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["fr-FR", "it"], offered: both), .german)
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: [], offered: both), .german)
    }

    func testLanguageNotOfferedByThisAppIsSkipped() {
        XCTAssertEqual(UILanguage.resolve(preferredLanguages: ["en-US"], offered: [.german]), .german)
    }

    func testIdentifiers() {
        XCTAssertEqual(UILanguage(identifier: "en_GB"), .english)
        XCTAssertEqual(UILanguage(identifier: "de-AT"), .german)
        XCTAssertNil(UILanguage(identifier: "fr"))
    }

    // MARK: - Launch rules

    func testNewInstallFollowsTheDeviceWithoutStoring() {
        let decision = decide(stored: nil, existing: false, preferred: ["en-US"])
        XCTAssertEqual(decision, .init(language: .english, store: nil, mirror: nil))
    }

    func testExistingInstallKeepsGermanOnAnEnglishDevice() {
        let decision = decide(stored: nil, existing: true, preferred: ["en-US"])
        XCTAssertEqual(decision, .init(language: .german, store: .german, mirror: .german))
    }

    func testUnreadableSettingsStoreNothing() {
        let decision = decide(stored: nil, existing: nil, preferred: ["en-US"])
        XCTAssertEqual(decision, .init(language: .english, store: nil, mirror: nil))
    }

    func testStoredChoiceWinsOverTheDevice() {
        let decision = decide(stored: .english, mirrored: "en", appLanguage: "en", existing: true, preferred: ["de-DE"])
        XCTAssertEqual(decision, .init(language: .english, store: nil, mirror: nil))
    }

    func testStoredChoiceIsMirroredOnce() {
        let decision = decide(stored: .english, existing: true, preferred: ["de-DE"])
        XCTAssertEqual(decision, .init(language: .english, store: nil, mirror: .english))
    }

    func testChangeInSystemSettingsIsTakenOver() {
        let decision = decide(stored: .german, mirrored: "de", appLanguage: "en", existing: true, preferred: ["en", "de-DE"])
        XCTAssertEqual(decision, .init(language: .english, store: .english, mirror: .english))
    }

    func testResetInSystemSettingsFollowsTheDeviceAgain() {
        let decision = decide(stored: .german, mirrored: "de", appLanguage: nil, existing: true, preferred: ["en-US"])
        XCTAssertEqual(decision, .init(language: .english, store: .english, mirror: .english))
    }

    func testOnlyGermanOfferedNeverMirrors() {
        let decision = UILanguagePreference.decide(
            stored: nil, mirrored: nil, appLanguage: nil, isExistingInstall: true,
            offered: [.german], preferredLanguages: ["en-US"]
        )
        XCTAssertEqual(decision, .init(language: .german, store: .german, mirror: nil))
    }

    func testEnglishStoredButNotOfferedShowsGerman() {
        let decision = UILanguagePreference.decide(
            stored: .english, mirrored: nil, appLanguage: nil, isExistingInstall: true,
            offered: [.german], preferredLanguages: ["en-US"]
        )
        XCTAssertEqual(decision.language, .german)
    }

    // MARK: - Stored preference

    func testSelectAndConfirmWriteTheChoice() throws {
        let suite = "UILanguageTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let offered = UIText.offered
        let language = UIText.language
        defer { UIText.offered = offered; UIText.language = language }

        UIText.offered = both
        let preference = UILanguagePreference(shared: defaults, app: defaults, bundleIdentifier: suite)
        XCTAssertEqual(preference.applyAtLaunch(isExistingInstall: false, preferredLanguages: ["en-GB"]), .english)
        XCTAssertNil(preference.stored)

        preference.confirm()
        XCTAssertEqual(preference.stored, .english)
        XCTAssertEqual(defaults.stringArray(forKey: UILanguagePreference.appLanguagesKey), ["en"])

        preference.select(.german)
        XCTAssertEqual(preference.stored, .german)
        XCTAssertEqual(UIText.language, .german)
        XCTAssertEqual(preference.appLanguage, "de")
        XCTAssertEqual(preference.applyAtLaunch(isExistingInstall: true, preferredLanguages: ["en-GB"]), .german)
    }

    // MARK: - Meetings

    func testMeetingNamesForTheModelStayGerman() {
        let language = UIText.language
        defer { UIText.language = language }
        UIText.language = .english
        let record = MeetingRecord(id: UUID(), createdAt: Date(), title: "T", duration: 60, status: .done)
        XCTAssertEqual(record.modelName(for: 0), "Ich")
        XCTAssertEqual(record.modelName(for: 2), "Person 2")
    }

    func testDateTitleIsRecognisedInEveryLanguage() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let language = UIText.language
        defer { UIText.language = language }
        UIText.language = .german
        let german = MeetingRecord.title(startedAt: start)
        UIText.language = .english
        XCTAssertTrue(MeetingRecord.isDateTitle(german, startedAt: start))
        XCTAssertFalse(MeetingRecord.isDateTitle("Planung", startedAt: start))
    }

    // MARK: - Templates

    func testTemplatesWriteTheirInstructionInTheUILanguage() {
        let language = UIText.language
        defer { UIText.language = language }
        UIText.language = .english
        XCTAssertTrue(CustomModeTemplate.email.makeMode().prompt.hasPrefix("You turn a spoken transcript into an email"))
        UIText.language = .german
        XCTAssertTrue(CustomModeTemplate.email.makeMode().prompt.hasPrefix("Du schreibst aus einem gesprochenen Transkript"))
        XCTAssertEqual(CustomModeTemplate.email.name, "Als E-Mail")
        for template in CustomModeTemplate.all {
            XCTAssertFalse(template.englishPrompt.isEmpty, template.id)
            XCTAssertTrue(template.allNames.contains(template.name(in: .german)), template.id)
        }
    }

    func testOnboardingPickRewritesOnlyUnchangedSeededModes() {
        let seeded = CustomModeTemplate.defaultSeeds.map { template in
            CustomMode.new(name: template.name(in: .german), icon: template.icon, prompt: template.prompt(in: .german))
        }
        var edited = seeded[1]
        edited.prompt += " Immer mit Emojis."
        let own = CustomMode.new(name: "Antwort an Kunden", prompt: "Kurz und freundlich.")

        let modes = CustomModeTemplate.relocalized([seeded[0], edited, own], from: .german, to: .english)

        XCTAssertEqual(modes[0].id, seeded[0].id)
        XCTAssertEqual(modes[0].name, CustomModeTemplate.defaultSeeds[0].name(in: .english))
        XCTAssertEqual(modes[0].prompt, CustomModeTemplate.defaultSeeds[0].englishPrompt)
        XCTAssertEqual(modes[1], edited)
        XCTAssertEqual(modes[2], own)
        XCTAssertEqual(CustomModeTemplate.relocalized(modes, from: .english, to: .german)[0], seeded[0])
        XCTAssertEqual(CustomModeTemplate.relocalized(modes, from: .english, to: .english), modes)
    }

    private func decide(
        stored: UILanguage?,
        mirrored: String? = nil,
        appLanguage: String? = nil,
        existing: Bool?,
        preferred: [String]
    ) -> UILanguagePreference.Decision {
        UILanguagePreference.decide(
            stored: stored,
            mirrored: mirrored,
            appLanguage: appLanguage,
            isExistingInstall: existing,
            offered: both,
            preferredLanguages: preferred
        )
    }
}
