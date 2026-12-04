import SwiftUI

/// What changed in this release. Shown once per `version`: on the next popover opening,
/// or right after the first dictation for people who only use the shortcuts.
enum WhatsNew {
    /// Bump together with the items when a release deserves a note.
    static let version = "1.19"

    struct Item: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    static let items: [Item] = [
        Item(
            icon: "mic",
            title: String(localized: "Mikrofon"),
            detail: String(localized: "Ein gew\u{00E4}hltes Mikrofon nimmt jetzt direkt auf. Der Eingang von macOS bleibt unver\u{00E4}ndert, ein laufender Call beh\u{00E4}lt sein Mikrofon.")
        ),
        Item(
            icon: "number",
            title: String(localized: "Zahlen"),
            detail: String(localized: "Auf Deutsch stehen Zahlen vor einer Einheit oder W\u{00E4}hrung als Ziffern da, etwa 20 Euro oder 3,5 Prozent. Kleine Zahlen wie zwei Personen bleiben W\u{00F6}rter.")
        ),
        Item(
            icon: "character.book.closed",
            title: String(localized: "W\u{00F6}rterbuch"),
            detail: String(localized: "Unter Einstellungen, W\u{00F6}rterbuch kopierst du Begriffe und Ersetzungen als Text und f\u{00FC}gst sie anderswo wieder ein. Dazu kommt nur, was noch fehlt.")
        ),
        Item(
            icon: "text.cursor",
            title: String(localized: "Leerzeichen"),
            detail: String(localized: "Diktierst du gleich nach einem Diktat weiter, fehlt nach dem Punkt kein Leerzeichen mehr. Blitztext liest das Feld dazu auch am Ende der Aufnahme.")
        ),
        Item(
            icon: "lock.shield",
            title: String(localized: "Datenschutz"),
            detail: String(localized: "Wer Blitztext mit den lokalen Daten entfernt, l\u{00F6}scht jetzt auch den Schl\u{00FC}ssel im Schl\u{00FC}sselbund.")
        ),
    ]
}

struct WhatsNewView: View {
    @Bindable var appState: AppState

    private var needsSetup: Bool {
        !appState.isConfigured || !appState.canRewrite
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Neu in Blitztext \(WhatsNew.version)")
                    .font(BlackboatType.publicSans(20, .bold, relativeTo: .title3))
                Text("Einmal kurz, dann geht es weiter wie gewohnt.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider().opacity(0.16)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(WhatsNew.items) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.ui(14, .semibold))
                            .foregroundStyle(BlitztextTheme.accent)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.ui(13, .semibold))
                            Text(item.detail)
                                .font(.ui(11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if !appState.isConfigured {
                    NoticeRow(
                        icon: "arrow.down.circle",
                        title: String(localized: "Noch ein Schritt"),
                        detail: String(localized: "Lade einmal ein Modell f\u{00FC}r die Spracherkennung, sonst kann Blitztext nicht transkribieren.")
                    )
                } else if !appState.canRewrite {
                    NoticeRow(
                        icon: "key",
                        title: String(localized: "KI-Modi einrichten"),
                        detail: String(localized: "Ohne Apple Intelligence brauchen Blitztext+, $%&! und :) einen eigenen API-Key.")
                    )
                }
            }
            .padding(16)

            Divider().opacity(0.16)

            HStack(spacing: 8) {
                Spacer()
                if needsSetup {
                    Button {
                        appState.markWhatsNewSeen()
                        appState.openSettings()
                    } label: {
                        Text("Einrichten")
                            .font(.ui(12, .medium))
                    }
                    .buttonStyle(.glassAction)
                }
                Button {
                    appState.markWhatsNewSeen()
                    appState.page = .main
                } label: {
                    Text("Verstanden")
                        .font(.ui(12, .semibold))
                }
                .buttonStyle(.glassAction)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
