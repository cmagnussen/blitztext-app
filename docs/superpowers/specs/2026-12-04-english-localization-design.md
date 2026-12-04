# English localization (design)

## Intent
Blitztext should be fully usable in English: every user-facing text, including settings, menu bar, alerts and permission prompts. The user picks the app language in the settings. The change ships as one pull request.

## Goals
- All UI text exists in German and English.
- Setting "Sprache der App": System, Deutsch, English. A change needs an app restart; the settings offer a relaunch button. With "System", the app picks the first language in the system list that it offers (German or English); when none is in the list it shows German.
- New installations dictate in the app language by default; saved choices stay unchanged.

## Non-goals
- AI prompts (they already follow the transcript language, `PromptLanguage`).
- README and docs.
- More languages. The structure allows them, none are built.
- Live language switching without restart.

## Constraints
- No new dependency. No POEditor; the repository holds the strings (`.strings` files).
- German source text stays as is, so existing behaviour does not change for German users.

## Approaches
1. **German text as key, `en.lproj/Localizable.strings` (chosen).** Smallest diff: SwiftUI literals localize themselves. Needs no rewrite of call sites.
2. English keys: every call site (about 240) changes. Rejected.
3. String Catalog (`.xcstrings`): bigger diff, tool-managed file. Rejected.

## Design
- `developmentLanguage: de` in `project.yml`. `en.lproj` with `Localizable.strings` and `InfoPlist.strings`; `de.lproj/InfoPlist.strings` for the permission texts.
- SwiftUI `Text`/`Button`/`Label` literals stay; interpolated strings become format keys (`%@`, `%lld`). Dynamic strings use `LocalizedStringKey` or `String(localized:)`.
- AppKit texts (`NSAlert`, menu, status item) use `String(localized:)`.
- Language setting stores `AppleLanguages` in the app's defaults; "System" removes the override. Relaunch button restarts the app.
- `TranscriptionSettings.language` default follows the app language for new installations.
- Test: `en.lproj/Localizable.strings` parses, has no duplicate keys, and every entry has the same placeholders as its key.

## Left to the builder
Wording of the English texts, where the setting sits in the settings layout, how the relaunch is done.
