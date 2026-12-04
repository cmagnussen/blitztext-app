# English localization Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Blitztext shows all UI text in German or English, chosen in the settings, applied after an app restart.

**Architecture:** German source text stays as the string key. `en.lproj/Localizable.strings` maps each key to English; German needs no table. SwiftUI literals localize themselves; dynamic and AppKit strings go through `LocalizedStringKey` or `String(localized:)`. A small `AppLanguage` type stores the choice and writes `AppleLanguages`.

**Tech Stack:** Swift 5.10, SwiftUI + AppKit, XcodeGen (`BlitztextMac/project.yml`), XCTest. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-04-english-localization-design.md`

## Global Constraints

- No new dependency. No POEditor; strings live in the repo as `.strings` files.
- `developmentLanguage: de` and `DEVELOPMENT_LANGUAGE: de` in `project.yml`. German text stays the key; German users see no change.
- Not touched: AI prompts, `PromptLanguage`, number/time/spelling parsers, hallucination and rewrite filters (they work on German text on purpose), README and docs. `BlitztextShared` is also compiled into the iOS app: every change there must keep German output when no `en` table exists.
- Language values: `system`, `de`, `en`. A saved dictation language is never changed.
- Commit per task. Branch: `feat/english-localization`.

## Review Focus

- A key with `%`, `"`, `„“` or `\n` is escaped wrongly in `.strings`, so the English text never shows. Test: key parity in Task 1.
- An interpolated key (`"\(count) Modelle …"`) becomes `%lld` and the entry is written with `%d`, so the number is garbled. Test: placeholder parity in Task 1.
- Restart while a dictation or meeting is running loses the recording. The relaunch button must ask first when `appState` is recording (Task 3).
- `build.sh` copies resources by hand; `en.lproj` may not reach `Blitztext.app`. Check in Task 1.
- System language list: the app picks the first language in the system list that it offers (German or English); when none is in the list it shows German. Called out in the PR text.

---

### Task 1: Localization scaffolding and strings test

**Files:**
- Modify: `BlitztextMac/project.yml` (`developmentLanguage`, `DEVELOPMENT_LANGUAGE`, test target source for the new test)
- Create: `BlitztextMac/Resources/en.lproj/Localizable.strings`, `en.lproj/InfoPlist.strings`, `de.lproj/InfoPlist.strings` (the two usage descriptions from `Info.plist`: `NSMicrophoneUsageDescription`, `NSAudioCaptureUsageDescription`)
- Test: `BlitztextMac/Tests/LocalizableStringsTests.swift`

**Interfaces:**
- Produces: `en.lproj/Localizable.strings` in `"German key" = "English text";` form, UTF-8, one entry per line. Later tasks only append.

- [ ] **Step 1: Write the failing test** `LocalizableStringsTests` (reads the file via `#filePath` + `../Resources/en.lproj/Localizable.strings`, parses entries with a regex):
  - `testNoDuplicateKeys`: every key occurs once.
  - `testPlaceholdersMatchKey`: for each entry the multiset of `%@`, `%lld`, `%d`, `%f` in key and value is equal.
  - `testNoEmptyValues`: no empty English text.
- [ ] **Step 2: Run it, expect FAIL** (file missing): `cd BlitztextMac && xcodegen generate && xcodebuild test -project BlitztextMac.xcodeproj -scheme BlitztextMac -destination 'platform=macOS' -only-testing:BlitztextMacTests/LocalizableStringsTests`
- [ ] **Step 3: Create the three files and the `project.yml` changes.** Seed `Localizable.strings` with `"Allgemein" = "General";`. The two `InfoPlist.strings` hold the German and English permission texts.
- [ ] **Step 4: Run the test, expect PASS.**
- [ ] **Step 5: Check the bundle.** `./build.sh --debug`, then `ls <derived data>/Build/Products/Debug/Blitztext.app/Contents/Resources/` shows `en.lproj` and `de.lproj`. If not, extend the manual copy step in `build.sh`.
- [ ] **Step 6: Commit** `feat(mac): localization scaffolding for English`

### Task 2: AppLanguage and dictation default

**Files:**
- Create: `BlitztextMac/Services/AppLanguage.swift`
- Modify: `BlitztextMac/project.yml` (add file to `BlitztextMacTests` sources), `BlitztextMac/Features/Workflows/WorkflowProtocol.swift` (`TranscriptionSettings.language` default)
- Test: `BlitztextMac/Tests/AppLanguageTests.swift`

**Interfaces:**
- Produces:
  - `enum AppLanguage: String, CaseIterable, Identifiable { case system, german = "de", english = "en" }`
  - `static func stored(in defaults: UserDefaults = .standard) -> AppLanguage` (own key `BlitztextAppLanguage`, default `.system`)
  - `func store(in defaults: UserDefaults = .standard)`: saves the key; for `de`/`en` writes `AppleLanguages = [code]`, for `system` removes `AppleLanguages`.
  - `static func defaultDictationLanguage(preferredLocalizations: [String]) -> String`: `"en"` if the first entry starts with `en`, else `"de"`.

- [ ] **Step 1: Write failing tests** with a throwaway `UserDefaults(suiteName:)`: `store(.english)` then `stored == .english` and `AppleLanguages == ["en"]`; `store(.system)` removes `AppleLanguages`; unknown stored value gives `.system`; `defaultDictationLanguage(["en-US"]) == "en"`, `(["de"]) == "de"`, `(["fr"]) == "de"`, `([]) == "de"`.
- [ ] **Step 2: Run, expect FAIL** (command as in Task 1, `-only-testing:BlitztextMacTests/AppLanguageTests`).
- [ ] **Step 3: Implement `AppLanguage`.**
- [ ] **Step 4: Use `defaultDictationLanguage(preferredLocalizations: Bundle.main.preferredLocalizations)` as the default of `TranscriptionSettings.language`.** Update its doc comment (new installs follow the app language; saved values decode unchanged).
- [ ] **Step 5: Run tests, expect PASS. Commit** `feat(mac): AppLanguage and dictation default`

### Task 3: Language setting in the settings

**Files:**
- Modify: `BlitztextMac/Features/Settings/SettingsContentView.swift` (new row in the `.general` pane of `CustomizeSettingsView`)
- Test: none (UI); verified in Task 8.

**Interfaces:**
- Consumes: `AppLanguage` from Task 2.
- Produces: picker "Sprache der App" (System / Deutsch / English); after a change a note "Neustart nötig" and a button "Jetzt neu starten" (`AppLanguage.relaunch()` is a static helper added here that starts a new instance of `Bundle.main.bundleURL`, then terminates). If a recording or meeting is active, the button shows a confirmation `NSAlert` first.

- [ ] **Step 1: Add the picker and state** (`@State private var chosenLanguage = AppLanguage.stored()`; `onChange` calls `store()`).
- [ ] **Step 2: Add the restart note and button;** find the "is recording" flag on `appState` and the meeting controller before writing the guard.
- [ ] **Step 3: Add the new German keys with English text to `Localizable.strings`.**
- [ ] **Step 4: Build** (`./build.sh --debug`), open settings, switch to English, restart, confirm the picker shows English. **Commit** `feat(mac): app language setting with restart`

### Task 4: Settings texts

**Files:** `BlitztextMac/Features/Settings/` (`SettingsContentView.swift`, `CustomModesSection.swift`, `MacAIProviderSection.swift`, `AppModeRulesSection.swift`, `LocalLanguageModelSection.swift`, `PipelineOverviewSection.swift`, `GermanVariantPicker.swift`), `Localizable.strings`.

- [ ] **Step 1: List every German UI string in these files:** `grep -nE '"[^"]*[A-Za-zäöüß]{3,}[^"]*"' <file>`; ignore identifiers, SF Symbol names, log text.
- [ ] **Step 2: Convert.** Rules: plain `Text("…")` literals stay. A `String` that is shown through `Text(variable)` becomes `String(localized:)` or `LocalizedStringKey`. `NSAlert`/`NSOpenPanel` texts use `String(localized:)`. Interpolations stay inside one literal so the key is a format key. Plural pairs (`1 Modell …` / `n Modelle …`) stay two keys.
- [ ] **Step 3: Append all keys with English text,** wording short, "you" form (matches the existing README tone). Escape `"` and `\n`.
- [ ] **Step 4: Run `LocalizableStringsTests`, build. Commit** `feat(mac): localize settings`

### Task 5: Menu bar, recording pill, setup, what's new, audio file, workflows

**Files:** `Features/MenuBar/*`, `Features/RecordingIndicator/*`, `Features/WhatsNew/WhatsNewView.swift`, `Features/AudioFile/*`, `Features/Workflows/*` (mode names and user-visible status text only), `App/MenuBarStatusController.swift`, `Localizable.strings`.

- [ ] **Steps 1 to 4:** same procedure as Task 4. `NSMenuItem(title:)` in `RecordingPillInteractionView.swift` uses `String(localized:)`. Mode names that double as identifiers or history keys stay as they are; localize only the display label.
- [ ] **Commit** `feat(mac): localize menu bar, pill and workflows`

### Task 6: Meeting

**Files:** `Features/Meeting/*` (`MeetingView.swift`, `LiveNotes*.swift`, `MeetingController.swift`, `MeetingNotifier.swift`, `SummaryDisplay.swift`), `Localizable.strings`.

- [ ] **Steps 1 to 4:** as Task 4. Do not translate the text that is sent to the summarizer model or stored in saved meetings.
- [ ] **Commit** `feat(mac): localize meeting`

### Task 7: App shell, services and shared errors

**Files:** `App/BlitztextMacApp.swift` (window and panel titles), `App/AppState.swift`, `Services/*` with user-visible error or status text (`LocalTranscriptionService`, `KeychainService`, `AppUpdateService`, `InsertionFitter`, `HotkeyService`, `LaunchAtLoginService`, `BlitztextInstallLocationService`, `SystemAudioCapture`, `RecordingFile`), `BlitztextShared/AI/AIClient.swift`, `BlitztextShared/Support/DictionaryTransfer.swift`, `BlitztextShared/Support/FeedbackMail.swift`, `Localizable.strings`.

- [ ] **Steps 1 to 4:** as Task 4. Only strings a user reads (alerts, errors, status, window titles) change. Anything in `BlitztextShared` uses `String(localized:)` and stays German when no `en` entry applies.
- [ ] **Commit** `feat(mac): localize app shell, services and errors`

### Task 8: Full pass in English

- [ ] **Step 1:** `./build.sh --debug --run` with the setting on English (or launch with `-AppleLanguages "(en)"`).
- [ ] **Step 2:** Open every settings pane, the menu bar, the setup assistant, what's new, an alert (delete a custom mode), the recording pill menu. Write down every German string left.
- [ ] **Step 3:** Fix them (keys appended to `Localizable.strings`), rerun `LocalizableStringsTests` and the whole test suite: `xcodebuild test -project BlitztextMac.xcodeproj -scheme BlitztextMac -destination 'platform=macOS'`. Expected: all pass.
- [ ] **Step 4:** Switch back to German and check the same panes are unchanged.
- [ ] **Step 5: Add a short "Translations" section to `CONTRIBUTING.md`** (German text is the key; add the English line in `BlitztextMac/Resources/en.lproj/Localizable.strings`; run `LocalizableStringsTests`). **Commit** `feat(mac): finish English pass, document translations`

### Task 9: Pull request

- [ ] **Step 1:** Show the user the diff summary and wait for a go to push.
- [ ] **Step 2:** `git push -u origin feat/english-localization`, open the PR with `gh pr create`. Description: what changed, how it was tested, screenshots of the English settings, note that the app picks the first language in the system list that it offers (German or English) and shows German when none is in the list, and that the code is generated, not yet reviewed by a human.
