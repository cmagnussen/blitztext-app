import SwiftUI

/// "Spricht gerade" during a recording: a click on a name marks that this person is talking
/// now. After the meeting the detected voices take these names (`SpeakerMarks`), so nobody
/// has to rename "Person 2" from memory.
struct SpeakerMarksCard: View {
    let meeting: MeetingController
    @State private var newName = ""
    /// When the typing of a new name began: the person was talking then, not when Enter came.
    @State private var typingSince: TimeInterval?

    private var isPaused: Bool { meeting.pausedAt != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Spricht gerade", systemImage: "person.wave.2")
                    .font(.ui(12.5, .semibold))
                    .foregroundStyle(BlitztextTheme.accent)
                Spacer(minLength: 4)
                if let mark = meeting.lastMark {
                    Text("\(mark.name) bei \(MeetingView.clock(mark.time))")
                        .font(.ui(11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button {
                        meeting.undoLastMark()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help("Letzte Markierung zur\u{00FC}cknehmen")
                    .accessibilityLabel("Markierung \(mark.name) zur\u{00FC}cknehmen")
                }
            }

            if !meeting.markedNames.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(meeting.markedNames, id: \.self) { name in
                        Button {
                            meeting.markSpeaker(name)
                        } label: {
                            // Tinted like the page's other buttons: on the white card a white
                            // chip did not look clickable.
                            Text(name)
                                .font(.ui(12.5, .semibold))
                                .foregroundStyle(BlitztextTheme.accent)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(BlitztextTheme.accent.opacity(0.12)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("\(name) spricht gerade")
                        .accessibilityLabel("\(name) spricht gerade")
                    }
                }
                .disabled(isPaused)
            }

            HStack(spacing: 6) {
                TextField("Name, Enter markiert", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(12))
                    .onSubmit(markNewName)
                    .onChange(of: newName) { _, value in
                        if value.isEmpty {
                            typingSince = nil
                        } else if typingSince == nil {
                            typingSince = meeting.recordingTime
                        }
                    }
                Button(action: markNewName) {
                    Image(systemName: "plus.circle.fill")
                        .font(.ui(15))
                        .foregroundStyle(BlitztextTheme.accent)
                }
                .buttonStyle(.borderless)
                .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Diese Person spricht gerade")
            }
            .disabled(isPaused)

            Text(isPaused
                 ? "In der Pause wird nichts markiert."
                 : "Klick auf den Namen, wenn jemand spricht. Danach tragen die erkannten Stimmen diese Namen. Geht auch mit Rechtsklick auf die lila Anzeige.")
                .font(.ui(11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .glassPanel()
    }

    private func markNewName() {
        guard meeting.markSpeaker(newName, at: typingSince) else { return }
        newName = ""
        typingSince = nil
    }
}
