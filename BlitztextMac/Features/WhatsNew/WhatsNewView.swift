import SwiftUI

/// What changed in this release. Shown once per `version`: on the next popover opening,
/// or right after the first dictation for people who only use the shortcuts.
enum WhatsNew {
    /// Bump together with the items when a release deserves a note.
    static let version = "1.20.1"

    struct Item: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    static let items: [Item] = [
        Item(
            icon: "menubar.rectangle",
            title: "Men\u{00FC}",
            detail: "Klappst du die Modellliste auf, bleibt das Fenster unter dem Symbol in der Men\u{00FC}leiste."
        ),
        Item(
            icon: "waveform.circle",
            title: "Cohere Transcribe",
            detail: "Im Men\u{00FC} unter Modell steht jetzt Cohere Transcribe 2 Nano zur Wahl, jedes Modell mit Balken f\u{00FC}r Genauigkeit und Tempo. Nano macht weniger Fehler als Parakeet, ist daf\u{00FC}r langsamer. Parakeet bleibt Standard, hat den Stern und macht weiter die Meetings."
        ),
        Item(
            icon: "person.2.wave.2",
            title: "Meetings aus Audiodateien",
            detail: "Ein Interview oder ein aufgezeichnetes Telefonat wertest du jetzt wie ein Meeting aus, die Personen getrennt. Unter Meetings mit \u{201E}Audiodatei auswerten\u{201C}, die Datei bleibt unver\u{00E4}ndert."
        ),
        Item(
            icon: "doc.richtext",
            title: "Meetings kopieren und sichern",
            detail: "\u{201E}Transkript kopieren\u{201C} und \u{201E}Alles kopieren\u{201C} f\u{00FC}gen einen Absatz je Person mit fettem Namen ein. Daneben sicherst du das Ergebnis als Markdown-Datei, unverschl\u{00FC}sselt."
        ),
        Item(
            icon: "arrow.triangle.2.circlepath",
            title: "Parakeet Ultra statt Whisper Small",
            detail: "Whisper Small gibt es nicht mehr. Wer es genutzt hat, diktiert jetzt mit Parakeet Ultra, genauer und schneller. Whisper Large v3 Turbo bleibt."
        ),
        Item(
            icon: "waveform",
            title: "Whisper",
            detail: "Nach einer Denkpause erfindet Whisper am Ende kein \u{201E}Thank you\u{201C} mehr. Kommt ein Diktat ganz klein geschrieben heraus, versucht Blitztext es noch einmal mit Gro\u{00DF}buchstaben."
        ),
        Item(
            icon: "return",
            title: "Enter",
            detail: "Auf Wunsch dr\u{00FC}ckt Blitztext nach dem Einf\u{00FC}gen Enter, etwa im Chat oder in der Suche. Du schaltest das je Modus unter Einstellungen, Modi ein."
        ),
        Item(
            icon: "text.cursor",
            title: "Weiterschreiben",
            detail: "Endet ein Diktat am Ende eines mehrzeiligen Textfelds, setzt Blitztext ein Leerzeichen dahinter. So schreibst du gleich weiter."
        ),
        Item(
            icon: "doc.on.clipboard",
            title: "Zwischenablage",
            detail: "Findet ein Diktat kein Textfeld, bleibt der Text in der Zwischenablage, und Blitztext sagt es dir."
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
                        title: "Noch ein Schritt",
                        detail: "Lade einmal ein Modell f\u{00FC}r die Spracherkennung, sonst kann Blitztext nicht transkribieren."
                    )
                } else if !appState.canRewrite {
                    NoticeRow(
                        icon: "key",
                        title: "KI-Modi einrichten",
                        detail: "Ohne Apple Intelligence brauchen Blitztext+, $%&! und :) einen eigenen API-Key."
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
