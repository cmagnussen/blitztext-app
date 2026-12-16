import XCTest

/// Names marked during a meeting become the names of the detected speakers.
final class SpeakerMarksTests: XCTestCase {
    /// Anna 0 to 20 s, Ben 20.5 to 40 s, silence, Anna again 60 to 70 s.
    private let turns = [
        SpeakerTurn(speaker: 1, start: 0, end: 20),
        SpeakerTurn(speaker: 2, start: 20.5, end: 40),
        SpeakerTurn(speaker: 1, start: 60, end: 70),
    ]

    // MARK: - One mark

    func testMarkInsideATurnThatGoesOnNamesThatSpeaker() {
        XCTAssertEqual(SpeakerMarks.speaker(at: 5, in: turns), 1)
        XCTAssertEqual(SpeakerMarks.speaker(at: 25, in: turns), 2)
    }

    /// Pressed just as Anna stops and Ben starts: the mark is meant for Ben, who goes on.
    func testMarkAtTheEndOfATurnLooksAhead() {
        XCTAssertEqual(SpeakerMarks.speaker(at: 19.6, in: turns), 2)
    }

    /// Pressed a moment after Ben stopped: nobody talks ahead, so the one just before counts.
    func testMarkJustAfterATurnTakesTheSpeakerBefore() {
        XCTAssertEqual(SpeakerMarks.speaker(at: 41.5, in: turns), 2)
    }

    /// Pressed in the pause, Anna starts again a few seconds later.
    func testMarkInAPauseTakesTheSpeakerWithinReach() {
        XCTAssertEqual(SpeakerMarks.speaker(at: 57, in: turns), 1)
    }

    func testMarkInALongSilenceIsDropped() {
        XCTAssertNil(SpeakerMarks.speaker(at: 50, in: turns))
        XCTAssertNil(SpeakerMarks.speaker(at: 90, in: turns))
        XCTAssertNil(SpeakerMarks.speaker(at: 5, in: []))
    }

    // MARK: - Names per speaker

    func testEachMarkedSpeakerGetsTheName() {
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 1.5, name: "Anna"), SpeakerMark(time: 22, name: "Ben")],
            turns: turns
        )
        XCTAssertEqual(names, [1: "Anna", 2: "Ben"])
    }

    func testMostMarksWin() {
        let names = SpeakerMarks.names(
            marks: [
                SpeakerMark(time: 22, name: "Ben"), SpeakerMark(time: 30, name: "Anna"),
                SpeakerMark(time: 35, name: "Ben"), SpeakerMark(time: 2, name: "Anna"),
            ],
            turns: turns
        )
        XCTAssertEqual(names, [1: "Anna", 2: "Ben"])
    }

    /// One mark each on Ben's turn: the one with more of his speech around it wins. Ben's turn
    /// ends at 40, so a mark at 39.5 (resolved to Ben from the speech just before) covers
    /// less of him than one at 25.
    func testTieGoesToTheMarkCoveringMoreSpeech() {
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 25, name: "Ben"), SpeakerMark(time: 39.5, name: "Bernd")],
            turns: turns
        )
        XCTAssertEqual(names[2], "Ben")
    }

    func testFullTieGoesToTheLaterMark() {
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 25, name: "Ben"), SpeakerMark(time: 30, name: "Bernd")],
            turns: turns
        )
        XCTAssertEqual(names[2], "Bernd")
    }

    func testNamesDifferingInCaseCountAsOneWithTheLatestSpelling() {
        let names = SpeakerMarks.names(
            marks: [
                SpeakerMark(time: 22, name: "ben"), SpeakerMark(time: 26, name: " Ben "),
                SpeakerMark(time: 30, name: "Bernd"),
            ],
            turns: turns
        )
        XCTAssertEqual(names[2], "Ben")
    }

    /// The detection split one person into two speakers: both take the name.
    func testOneNameMayGoToTwoSpeakers() {
        let split = turns + [SpeakerTurn(speaker: 3, start: 80, end: 90)]
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 2, name: "Anna"), SpeakerMark(time: 82, name: "Anna")],
            turns: split
        )
        XCTAssertEqual(names, [1: "Anna", 3: "Anna"])
    }

    /// One detected voice: it can take one name, but several names mean the detection put
    /// several people together, and none of them fits.
    func testOneVoiceTakesOnlyASingleName() {
        let one = [SpeakerTurn(speaker: 1, start: 0, end: 60)]
        XCTAssertEqual(SpeakerMarks.names(marks: [SpeakerMark(time: 5, name: "Anna")], turns: one), [1: "Anna"])
        XCTAssertEqual(
            SpeakerMarks.names(marks: [SpeakerMark(time: 5, name: "Anna"), SpeakerMark(time: 30, name: "Ben")], turns: one),
            [:]
        )
    }

    func testEmptyNamesAndMarksInSilenceAreSkipped() {
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 5, name: "  "), SpeakerMark(time: 50, name: "Clara")],
            turns: turns
        )
        XCTAssertEqual(names, [:])
    }

    /// Online meeting: the microphone is speaker 0 and stays "Ich". A mark while the user
    /// talks is dropped instead of going to whoever talks next on the call.
    func testMarkOnTheOwnMicrophoneIsDropped() {
        let own = SpeakerMarks.turns(
            from: [
                TimedWord(text: "Ich", start: 44, end: 44.3), TimedWord(text: "fange", start: 44.4, end: 44.8),
                TimedWord(text: "an", start: 44.9, end: 47),
            ],
            speaker: 0
        )
        XCTAssertEqual(own, [SpeakerTurn(speaker: 0, start: 44, end: 47)])
        let names = SpeakerMarks.names(
            marks: [SpeakerMark(time: 44.5, name: "Paul"), SpeakerMark(time: 22, name: "Ben")],
            turns: turns + own,
            ignoring: [0]
        )
        XCTAssertEqual(names, [2: "Ben"])
    }

    func testWordsFarApartMakeSeparateStretches() {
        let words = [
            TimedWord(text: "Ja", start: 1, end: 1.2),
            TimedWord(text: "genau", start: 1.5, end: 2),
            TimedWord(text: "Danke", start: 10, end: 10.5),
        ]
        XCTAssertEqual(SpeakerMarks.turns(from: words, speaker: 0), [
            SpeakerTurn(speaker: 0, start: 1, end: 2),
            SpeakerTurn(speaker: 0, start: 10, end: 10.5),
        ])
    }

    // MARK: - Meeting record

    private func record(marks: [SpeakerMark]?, names: [Int: String] = [:]) -> MeetingRecord {
        var record = MeetingRecord(
            id: UUID(), createdAt: Date(), title: "Meeting", duration: 70, status: .pending,
            turns: [
                MeetingTurn(speaker: 1, start: 0, text: "Die Agenda steht."),
                MeetingTurn(speaker: 2, start: 20.5, text: "Den Raum buche ich."),
            ],
            speakerNames: names
        )
        record.speakerMarks = marks
        return record
    }

    func testApplyingMarksNamesTheTranscript() {
        var meeting = record(marks: [SpeakerMark(time: 2, name: "Anna"), SpeakerMark(time: 22, name: "Ben")])
        meeting.applySpeakerMarks(turns: turns)
        XCTAssertEqual(meeting.name(for: 1), "Anna")
        XCTAssertEqual(meeting.name(for: 2), "Ben")
        XCTAssertEqual(meeting.transcriptText, "Anna: Die Agenda steht.\n\nBen: Den Raum buche ich.")
    }

    func testANameTheUserGaveStays() {
        var meeting = record(marks: [SpeakerMark(time: 2, name: "Anna"), SpeakerMark(time: 22, name: "Ben")], names: [2: "Benjamin"])
        meeting.applySpeakerMarks(turns: turns)
        XCTAssertEqual(meeting.speakerNames, [1: "Anna", 2: "Benjamin"])
    }

    /// A detected speaker without a word in the transcript gets no name: "Neue Person" may
    /// take that number later and must not inherit it.
    func testSpeakerWithoutTranscriptGetsNoName() {
        var meeting = record(marks: [SpeakerMark(time: 82, name: "Clara")])
        meeting.applySpeakerMarks(turns: turns + [SpeakerTurn(speaker: 3, start: 80, end: 90)])
        XCTAssertEqual(meeting.speakerNames, [:])
    }

    func testWithoutMarksNothingChanges() {
        var meeting = record(marks: nil, names: [1: "Jana"])
        meeting.applySpeakerMarks(turns: turns)
        XCTAssertEqual(meeting.speakerNames, [1: "Jana"])
    }

    func testMarkedNamesInFirstUseOrderOnce() {
        let meeting = record(marks: [
            SpeakerMark(time: 2, name: "Anna"), SpeakerMark(time: 22, name: "Ben"),
            SpeakerMark(time: 30, name: "anna"), SpeakerMark(time: 31, name: " "),
        ])
        XCTAssertEqual(meeting.markedNames, ["Anna", "Ben"])
    }

    // MARK: - Stored meetings

    /// A meeting without marks is stored exactly as before, so older versions read it unchanged.
    func testMeetingWithoutMarksHasNoNewKey() throws {
        let data = try JSONEncoder().encode(record(marks: nil))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["speakerMarks"])
    }

    /// Meetings stored by earlier versions keep loading.
    func testMeetingFromAnEarlierVersionDecodes() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record(marks: nil))) as? [String: Any])
        json["speakerMarks"] = nil
        let decoded = try JSONDecoder().decode(MeetingRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.speakerMarks)
        XCTAssertEqual(decoded.turns.count, 2)
    }

    func testMarksSurviveStoring() throws {
        let meeting = record(marks: [SpeakerMark(time: 12.25, name: "Anna")])
        let decoded = try JSONDecoder().decode(MeetingRecord.self, from: JSONEncoder().encode(meeting))
        XCTAssertEqual(decoded.speakerMarks, [SpeakerMark(time: 12.25, name: "Anna")])
        XCTAssertEqual(decoded, meeting)
    }
}
