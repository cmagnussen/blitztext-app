import SwiftUI

/// What changed in this release. Shown once per `version`: on the next popover opening,
/// or right after the first dictation for people who only use the shortcuts.
enum WhatsNew {
    /// Bump together with the items when a release deserves a note.
    static let version = "1.21.1"

    struct Item: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    static var items: [Item] { [
        Item(
            icon: "capsule",
            title: L("Aufnahmeanzeige"),
            detail: L("Die Aufnahmeanzeige erscheint wieder zuverl\u{00E4}ssig, wenn der Mac aus dem Ruhezustand aufwacht, der Bildschirm wieder angeht oder du den Benutzer wechselst.")
        ),
        Item(
            icon: "keyboard",
            title: L("Blitztext Lokal"),
            detail: L("Das versteckte K\u{00FC}rzel fn + Shift + Ctrl f\u{00FC}r Blitztext Lokal steht jetzt unter Einstellungen, Diktat, Tastenk\u{00FC}rzel. Dort kannst du es auch ausschalten.")
        ),
        Item(
            icon: "globe",
            title: L("Englisch"),
            detail: L("Blitztext gibt es jetzt auch auf Englisch. Die Sprache stellst du unter Einstellungen, Allgemein, Sprache um.")
        ),
        Item(
            icon: "person.wave.2",
            title: L("Wer gerade spricht"),
            detail: L("W\u{00E4}hrend ein Meeting l\u{00E4}uft, markierst du, wer spricht: auf der Meeting-Seite oder mit einem Rechtsklick auf die Aufnahmeanzeige. Die Namen stehen danach im Transkript und in der Zusammenfassung.")
        ),
        Item(
            icon: "character.book.closed",
            title: L("Ersetzungen"),
            detail: L("Eine Ersetzung darf jetzt mehrere Zeilen haben, etwa ein Gru\u{00DF} mit Namen. Ein Klick auf eine Ersetzung \u{00F6}ffnet sie zum Bearbeiten. Hast du fr\u{00FC}her \u{201E}\\n\u{201C} hineingeschrieben, \u{00F6}ffne die Ersetzung einmal und setz dort einen echten Zeilenumbruch.")
        ),
        Item(
            icon: "externaldrive",
            title: L("Modelle entfernen"),
            detail: L("Unter Einstellungen, Modelle siehst du jedes geladene Modell f\u{00FC}r die Spracherkennung mit seiner Gr\u{00F6}\u{00DF}e. Whisper und Cohere Nano kannst du dort entfernen, Parakeet bleibt.")
        ),
        Item(
            icon: "waveform",
            title: "Whisper",
            detail: L("Ein \u{201E}Thank you\u{201C}, das niemand gesagt hat, schreibt Whisper jetzt viel seltener, auch mitten im Text.")
        ),
        Item(
            icon: "lock.shield",
            title: "macOS 27.3",
            detail: L("Ab macOS 27.3 hei\u{00DF}t die Freigabe zum Einf\u{00FC}gen anders. Blitztext zeigt dir die neuen Schritte. Reicht die Freigabe nicht, bleibt das Diktat in der Zwischenablage.")
        ),
        Item(
            icon: "square.grid.2x2",
            title: L("Modi"),
            detail: L("Hast du sechs oder mehr Modi, zeigt die Hauptseite die vier, die du am meisten nutzt. Die anderen findest du unter \u{201E}Weitere Modi\u{201C}.")
        ),
        Item(
            icon: "mic",
            title: L("Mikrofon"),
            detail: L("Steckst du ein Mikrofon ein und macOS nimmt es als Standard, diktiert Blitztext damit, bis du es wieder trennst. Ein USB-Mikrofon an einem anderen Anschluss erkennt Blitztext wieder.")
        ),
        Item(
            icon: "checkmark.seal",
            title: "Cohere Nano",
            detail: L("Nano bekommt neu exportierte Modelldateien. Mit den alten kam auf manchen Macs nur Unsinn heraus. Hast du Nano geladen, tauscht Blitztext die Dateien im Hintergrund aus, ohne Datenlimit und mit nur etwa 1,5 MB Download.")
        ),
        Item(
            icon: "text.cursor",
            title: L("Kleinigkeiten"),
            detail: L("Nach einem F\u{00FC}llwort am Satzanfang bleibt der Gro\u{00DF}buchstabe. In manchen Editoren beginnt eine Zeile nicht mehr mit einem Leerzeichen.")
        ),
    ]}
}

struct WhatsNewView: View {
    @Bindable var appState: AppState

    private var needsSetup: Bool {
        !appState.isConfigured || !appState.canRewrite
    }

    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    /// Room for the list. The popover never grows past the screen (taller, macOS moves it
    /// and cuts off its top): with many items the list scrolls between the title and
    /// "Verstanden", like the middle of the main page.
    private var listMaxHeight: CGFloat {
        max(160, appState.popoverHeightLimit - headerHeight - footerHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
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
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }

            FittingScrollView(maxHeight: listMaxHeight) {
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
                            title: L("Noch ein Schritt"),
                            detail: L("Lade einmal ein Modell f\u{00FC}r die Spracherkennung, sonst kann Blitztext nicht transkribieren.")
                        )
                    } else if !appState.canRewrite {
                        NoticeRow(
                            icon: "key",
                            title: L("KI-Modi einrichten"),
                            detail: L("Ohne Apple Intelligence brauchen Blitztext+, $%&! und :) einen eigenen API-Key.")
                        )
                    }
                }
                .padding(16)
            }

            VStack(spacing: 0) {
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
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
    }
}
