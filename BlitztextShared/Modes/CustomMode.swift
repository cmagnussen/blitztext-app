import Foundation

// Own modes, shared by the Mac and the iOS app: the model and the templates. Each app stores
// them its own way (iOS in the App Group, the Mac in its settings file). Foundation only, so
// the Mac tests compile it.

/// A user-defined mode: the transcript goes through a language model with this instruction.
struct CustomMode: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var icon: String
    var prompt: String
    /// One of the Blackboat accent families (`CustomModeColor`), nil for the default. Only the
    /// Mac lets the user choose it; a nil value is left out of the JSON, so modes stored by
    /// earlier builds keep their shape.
    var color: String?

    static func new(
        name: String = "",
        icon: String = "wand.and.stars",
        prompt: String = "",
        color: String? = nil
    ) -> CustomMode {
        CustomMode(id: "custom-\(UUID().uuidString)", name: name, icon: icon, prompt: prompt, color: color)
    }

    /// Without an instruction the mode keeps the text word for word and needs no language model.
    var hasInstruction: Bool {
        !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The colour to show; missing or unknown values fall back to evening, like the writing modes.
    var colorChoice: CustomModeColor {
        get { color.flatMap(CustomModeColor.init(rawValue:)) ?? .evening }
        set { color = newValue.rawValue }
    }

    /// Symbols to choose from in the editors. Every template's symbol is among them, so a mode
    /// made from a template shows its symbol as chosen and can get it back.
    static let symbols = [
        "wand.and.stars", "envelope.fill", "arrowshape.turn.up.left.fill", "number", "list.bullet", "globe",
        "text.append", "briefcase.fill", "person.2.fill", "checklist", "quote.bubble.fill",
        "doc.text.fill", "lightbulb.fill",
    ]
}

/// The three accent families of the Blackboat tokens (`BlackboatColor.Source`), by name.
enum CustomModeColor: String, CaseIterable, Identifiable {
    case day
    case evening
    case night

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .day: return L("Blau")
        case .evening: return L("Violett")
        case .night: return L("Lila")
        }
    }
}

/// Ready-made instructions the user can add with one tap. Name and instruction come in the
/// UI language: a mode added or seeded with English UI is English. A mode once added keeps
/// what it got; switching the UI language changes nothing in it.
struct CustomModeTemplate: Identifiable {
    let id: String
    let nameKey: String.LocalizationValue
    let icon: String
    let germanPrompt: String
    let englishPrompt: String

    var name: String { L(nameKey) }

    func name(in language: UILanguage) -> String { L(nameKey, in: language) }

    /// The name in either UI language, to tell whether a mode came from this template.
    var allNames: Set<String> { Set(UILanguage.allCases.map(name(in:))) }

    var prompt: String { prompt(in: UIText.language) }

    func prompt(in language: UILanguage) -> String {
        language == .english ? englishPrompt : germanPrompt
    }

    func makeMode() -> CustomMode {
        .new(name: name, icon: icon, prompt: prompt)
    }

    static let email = CustomModeTemplate(
        id: "email",
        nameKey: "Als E-Mail",
        icon: "envelope.fill",
        germanPrompt: """
        Du schreibst aus einem gesprochenen Transkript eine E-Mail auf Deutsch. Behalte die Perspektive wie gesprochen („ich“ bleibt „ich“, „wir“ bleibt „wir“).
        Regeln:
        - Beginne direkt mit der Anrede. Wird ein Name genannt, nutze ihn („Hallo Jana,“), sonst „Hallo,“.
        - Danach die Anliegen in ein bis drei kurzen Absätzen, zusammengehörige Sätze in einem Absatz.
        - Jede Bitte, jede Frist und jeder Termin aus dem Transkript bleibt erhalten. Erfinde nichts dazu.
        - Ende mit einem kurzen Gruß wie „Viele Grüße“.
        - Schreibe keine Betreffzeile und keine Erklärungen.
        """,
        englishPrompt: """
        You turn a spoken transcript into an email, written in the language of the transcript. Keep the perspective as spoken ("I" stays "I", "we" stays "we").
        Rules:
        - Start right away with the greeting. If a name is mentioned, use it ("Hi Jana,"), otherwise "Hi,".
        - Then the points in one to three short paragraphs, sentences that belong together in one paragraph.
        - Every request, deadline and appointment from the transcript stays. Do not invent anything.
        - End with a short closing such as "Best regards".
        - Write no subject line and no explanations.
        """
    )

    static let reply = CustomModeTemplate(
        id: "reply",
        nameKey: "Antworten",
        icon: "arrowshape.turn.up.left.fill",
        germanPrompt: """
        Du formulierst aus einem gesprochenen Transkript eine Antwort auf Deutsch. Das Transkript sagt, was geantwortet werden soll.
        Regeln:
        - Steht im Kontext eine Nachricht, antworte passend darauf: gleiche Anrede (du oder Sie), gleicher Ton, Bezug auf die Punkte, die das Transkript anspricht.
        - Übernimm Zusagen, Absagen, Termine und Bedingungen genau so, wie sie gesprochen wurden. Erfinde nichts dazu.
        - Kurz und klar, ohne Betreffzeile und ohne Erklärungen. Gib nur den Antworttext zurück.
        """,
        englishPrompt: """
        You turn a spoken transcript into a reply, written in the language of the transcript. The transcript says what the reply should be.
        Rules:
        - If the context holds a message, reply to it: same form of address, same tone, referring to the points the transcript mentions.
        - Keep commitments, refusals, dates and conditions exactly as spoken. Do not invent anything.
        - Short and clear, without a subject line and without explanations. Return only the reply.
        """
    )

    static let bullets = CustomModeTemplate(
        id: "bullets",
        nameKey: "Stichpunkte",
        icon: "list.bullet",
        germanPrompt: """
        Fasse das gesprochene Transkript als Stichpunkte auf Deutsch zusammen.
        Regeln:
        - Ein Gedanke pro Zeile, jede Zeile beginnt mit „- “.
        - Behalte Namen, Fristen und Zahlen. Erfinde nichts dazu.
        - Aufgaben kennzeichnest du am Zeilenanfang mit „To-do:“.
        - Keine Einleitung, keine Überschrift.
        """,
        englishPrompt: """
        Summarize the spoken transcript as bullet points, written in the language of the transcript.
        Rules:
        - One thought per line, every line starts with "- ".
        - Keep names, deadlines and numbers. Do not invent anything.
        - Mark tasks with "To-do:" at the start of the line.
        - No introduction, no heading.
        """
    )

    static let english = CustomModeTemplate(
        id: "english",
        nameKey: "Auf Englisch",
        icon: "globe",
        germanPrompt: """
        Übersetze das gesprochene Transkript in natürliches, klares Englisch.
        Behalte Ton, Perspektive und Bedeutung, glätte gesprochene Wiederholungen. Erfinde nichts dazu.
        Gib nur die Übersetzung zurück.
        """,
        englishPrompt: """
        Translate the spoken transcript into natural, clear English.
        Keep tone, perspective and meaning, smooth out spoken repetitions. Do not invent anything.
        Return only the translation.
        """
    )

    static let summary = CustomModeTemplate(
        id: "summary",
        nameKey: "Kurzfassung",
        icon: "text.append",
        germanPrompt: """
        Fasse das gesprochene Transkript in zwei bis drei klaren Sätzen auf Deutsch zusammen.
        Das Wichtigste zuerst, Namen und Fristen bleiben erhalten. Erfinde nichts dazu.
        Gib nur die Zusammenfassung zurück.
        """,
        englishPrompt: """
        Summarize the spoken transcript in two to three clear sentences, written in the language of the transcript.
        Most important first, names and deadlines stay. Do not invent anything.
        Return only the summary.
        """
    )

    static let all: [CustomModeTemplate] = [email, bullets, reply, english, summary]
    static let defaultSeeds: [CustomModeTemplate] = [email, bullets]

    /// The modes as a template wrote them in `old`, now as it writes them in `new`: for a
    /// language picked in the onboarding, after the templates were seeded in the language the
    /// app started with. A mode whose name or instruction was changed stays as it is.
    static func relocalized(_ modes: [CustomMode], from old: UILanguage, to new: UILanguage) -> [CustomMode] {
        guard old != new else { return modes }
        return modes.map { mode in
            guard let template = all.first(where: { $0.name(in: old) == mode.name && $0.prompt(in: old) == mode.prompt }) else {
                return mode
            }
            var mode = mode
            mode.name = template.name(in: new)
            mode.prompt = template.prompt(in: new)
            return mode
        }
    }
}
