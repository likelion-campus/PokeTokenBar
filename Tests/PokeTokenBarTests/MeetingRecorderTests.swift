import AppKit
import XCTest
@testable import PokeTokenBar

/// The recorder's rules with a fake microphone, calendar, speech model and closing window; no test touches the real ones.
@MainActor
final class MeetingRecorderTests: XCTestCase {
    private final class Fake {
        var allowed = true
        var recordError: Error?
        var transcript: Result<String?, Error> = .success("hello")
        var canTranscribe = true
        var calendarDelay: Duration?
        var permissionDelay: Duration?
        var calendarAllowed = true
        var calendarRequests = 0
        var events: Result<[MeetingCalendar.Event], Error> = .success([])
        var eventsAskedFor: [DateInterval] = []
        var suggested: [MeetingRecorder.Details] = []
        /// What the user changes in the window before closing it.
        var typed: (inout MeetingRecorder.Details) -> Void = { _ in }
        var duringDetails: (() -> Void)?
        var started: [URL] = []
        var stops = 0
        var transcribed: [URL] = []
        var free: Int64? = 10_000_000_000
        var packError: Error?
        var fail: (@MainActor () -> Void)?
        var summary: Result<String, Error> = .success("minutes")
        var summarized: [(text: String, attendees: [String], provider: UsageStore.MeetingSummaryProvider)] = []
        var duringSummary: (() -> Void)?

        @MainActor var backend: MeetingRecorder.Backend {
            .init(requestMicrophone: { self.allowed },
                  freeSpace: { _ in self.free },
                  record: { file, onFailure in
                      try Data("audio".utf8).write(to: file)
                      if let error = self.recordError { throw error }
                      self.started.append(file)
                      self.fail = onFailure
                      return { self.stops += 1 }
                  },
                  pack: { file in
                      if let error = self.packError { throw error }
                      let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                      try FileManager.default.copyItem(at: file, to: target)
                      return target
                  },
                  canTranscribe: { self.canTranscribe },
                  transcribe: { file in
                      self.transcribed.append(file)
                      return try self.transcript.get()
                  },
                  summarize: { text, attendees, provider in
                      self.summarized.append((text, attendees, provider))
                      self.duringSummary?()
                      return try self.summary.get()
                  },
                  requestCalendar: {
                      self.calendarRequests += 1
                      if let delay = self.permissionDelay { try? await Task.sleep(for: delay) }
                      return self.calendarAllowed
                  },
                  events: {
                      self.eventsAskedFor.append($0)
                      if let delay = self.calendarDelay { try? await Task.sleep(for: delay) }
                      return try self.events.get()
                  },
                  askDetails: { _, suggested in
                      self.suggested.append(suggested)
                      self.duringDetails?()
                      var details = suggested
                      self.typed(&details)
                      return details
                  })
        }
    }

    private struct Boom: Error {}

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ptb-meeting-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func files(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    func testRecordNameAndTranscribe() async throws {
        let fake = Fake(), folder = folder()
        fake.typed = { $0.name = " 주간 회의 / A:B " }
        var time = Date(timeIntervalSince1970: 1_800_000_000)
        let start = time
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, now: { time }, language: { .en })
        await recorder.start()
        XCTAssertEqual(recorder.phase, .recording(since: start))
        XCTAssertEqual(recorder.badge, .recording)
        time += 12 * 60 + 59
        XCTAssertEqual(recorder.menuItems(enabled: true).first?.title, L(.en).meetingStop(minutes: 12))

        await recorder.stop()?.value
        let base = MeetingRecorder.dateName(start) + " 주간 회의 A B"
        XCTAssertEqual(files(folder), [base + ".m4a", base + ".txt"])
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(base + ".txt"), encoding: .utf8), "hello")
        XCTAssertEqual(fake.stops, 1)
        XCTAssertEqual(recorder.badge, .saved)
        XCTAssertNil(recorder.notice)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700, "only this account may open the folder")
    }

    func testASecondStartWhileRecordingDoesNothing() async {
        let fake = Fake()
        let recorder = MeetingRecorder(folder: folder(), backend: fake.backend, language: { .en })
        await recorder.start()
        await recorder.start()
        XCTAssertEqual(fake.started.count, 1)
        XCTAssertNotNil(recorder.stop())
        XCTAssertNil(recorder.stop(), "nothing left to stop")
        XCTAssertEqual(fake.stops, 1)
    }

    func testARefusedMicrophoneIsReportedAndLeavesNoFile() async {
        let fake = Fake(), folder = folder()
        fake.allowed = false
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertEqual(recorder.notice, .microphoneDenied)
        XCTAssertEqual(files(folder), [])
        let l = L(.en)
        XCTAssertEqual(recorder.menuItems(enabled: true).map(\.title),
                       [l.meetingStart, l.meetingOpenPrivacySettings, l.meetingOpenFolder, ""])
        fake.allowed = true
        await recorder.start()
        XCTAssertNil(recorder.notice, "a start that works clears the last problem")
        XCTAssertEqual(recorder.menuItems(enabled: true).count, 3)
    }

    func testAFullDiskIsReportedBeforeRecording() async {
        let fake = Fake(), folder = folder()
        fake.free = MeetingRecorder.minimumFreeSpace - 1
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertEqual(recorder.notice, .diskFull)
        XCTAssertEqual(files(folder), [])
        fake.free = nil
        await recorder.start()
        XCTAssertEqual(recorder.badge, .recording, "an unknown size does not block a meeting")
    }

    func testAFailedStartLeavesNoEmptyRecording() async {
        let fake = Fake(), folder = folder()
        fake.recordError = Boom()
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertEqual(recorder.notice, .cannotRecord)
        XCTAssertEqual(files(folder), [])
    }

    func testARecordingThatEndsByItselfIsKeptAndReported() async {
        let fake = Fake(), folder = folder()
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        fake.fail?()
        fake.fail?()   // both delegate calls may arrive
        XCTAssertEqual(recorder.phase, .idle)
        for _ in 0..<200 where recorder.notice == nil { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorder.notice, .interrupted)
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["m4a", "txt"])
        XCTAssertEqual(fake.transcribed.count, 1)
        XCTAssertTrue(fake.suggested.isEmpty, "no window for a recording that ended by itself")
        XCTAssertEqual(fake.calendarRequests, 0)
        recorder.dismissNotice()
        XCTAssertNil(recorder.notice)
    }

    func testAFailedTranscriptKeepsTheAudioAndIsRetriedAtLaunch() async {
        let fake = Fake(), folder = folder()
        fake.transcript = .failure(Boom())
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(recorder.notice, .notTranscribed)
        XCTAssertNil(recorder.badge, "a failure does not read as saved")
        XCTAssertEqual(files(folder).count, 1)

        let next = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await next.finishLeftovers()
        XCTAssertNil(next.notice, "a retry at launch fails quietly")
        fake.transcript = .success("later")
        await next.finishLeftovers()
        XCTAssertEqual(files(folder).count, 2)
        let calls = fake.transcribed.count
        await next.finishLeftovers()
        XCTAssertEqual(fake.transcribed.count, calls, "a finished recording is not transcribed again")
    }

    func testWithoutTranscriptionTheAudioAloneIsSaved() async {
        let fake = Fake(), folder = folder()
        fake.transcript = .success(nil)
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(files(folder).count, 1)
        XCTAssertNil(recorder.notice)
        XCTAssertEqual(recorder.badge, .saved)
    }

    func testQuittingClosesTheFileWithoutAskingForAName() async {
        let fake = Fake(), folder = folder()
        fake.typed = { $0.name = "asked" }
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        recorder.stopForQuit()
        XCTAssertEqual(fake.stops, 0)
        await recorder.start()
        recorder.stopForQuit()
        XCTAssertEqual(fake.stops, 1)
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["aac"])
        XCTAssertFalse(files(folder).contains { $0.contains("asked") })
        XCTAssertEqual(fake.calendarRequests, 0)

        await MeetingRecorder(folder: folder, backend: fake.backend, language: { .en }).finishLeftovers()
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["m4a", "txt"], "the next launch finishes it")
    }

    func testAStreamThatCannotBePackedIsKept() async {
        let fake = Fake(), folder = folder()
        fake.packError = Boom()
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(recorder.notice, .notTranscribed)
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["aac"])
    }

    func testASilentRecordingIsKeptAndNotTriedAgain() async {
        let fake = Fake(), folder = folder()
        fake.transcript = .success("")
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(recorder.notice, .noSpeech)
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["m4a", "txt"])
        await recorder.finishLeftovers()
        XCTAssertEqual(fake.transcribed.count, 1)
    }

    // MARK: summary

    private func recorder(_ fake: Fake, _ folder: URL, library: URL? = nil,
                          _ provider: UsageStore.MeetingSummaryProvider = .claude) -> MeetingRecorder {
        MeetingRecorder(folder: folder, library: library, backend: fake.backend, summaryProvider: { provider }, language: { .en })
    }

    func testTheChosenAISummarizesTheTranscriptNextToIt() async throws {
        let fake = Fake(), folder = folder()
        let recorder = recorder(fake, folder, .codex)
        var badge: MeetingRecorder.Badge?
        fake.duringSummary = { badge = recorder.badge }
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(fake.summarized.map(\.text), ["hello"])
        XCTAssertEqual(fake.summarized.map(\.provider), [.codex])
        XCTAssertEqual(badge, .summarizing)
        XCTAssertEqual(recorder.badge, .saved)
        let summary = try XCTUnwrap(files(folder).first { $0.hasSuffix(".md") })
        XCTAssertTrue(summary.precomposedStringWithCanonicalMapping.hasSuffix(" 요약.md"))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(summary), encoding: .utf8), "minutes")
    }

    func testAFailedSummaryKeepsTheRecordingAndTheTranscript() async {
        for (error, notice) in [(MeetingSummarizer.Failure.notSetUp as Error, MeetingRecorder.Problem.summaryNotSetUp),
                                (MeetingSummarizer.Failure.failed, .notSummarized), (Boom(), .notSummarized)] {
            let fake = Fake(), folder = folder()
            fake.summary = .failure(error)
            let recorder = recorder(fake, folder)
            await recorder.start()
            await recorder.stop()?.value
            XCTAssertEqual(recorder.notice, notice)
            XCTAssertNil(recorder.badge)
            XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["m4a", "txt"])
            await recorder.finishLeftovers()
            XCTAssertEqual(fake.summarized.count, 1, "a failed summary is not sent again by itself")
        }
    }

    func testNothingIsSentWithoutAChoiceOrWithoutSpeech() async {
        let fake = Fake(), folder = folder()
        let off = recorder(fake, folder, .off)
        await off.start()
        await off.stop()?.value
        await recorder(fake, folder).finishLeftovers()
        XCTAssertTrue(fake.summarized.isEmpty, "a meeting that ended without a summary is not sent when one is chosen later")
        fake.transcript = .success("")
        let silent = recorder(fake, folder)
        await silent.start()
        await silent.stop()?.value
        XCTAssertTrue(fake.summarized.isEmpty)
        XCTAssertEqual(silent.notice, .noSpeech)
    }

    func testAQuitDuringTheSummaryIsFinishedAtTheNextLaunch() async throws {
        let fake = Fake(), folder = folder()
        let copy = folder.appendingPathExtension("copy")
        addTeardownBlock { try? FileManager.default.removeItem(at: copy) }
        fake.duringSummary = { try? FileManager.default.copyItem(at: folder, to: copy) }   // what a quit right now leaves
        let first = recorder(fake, folder)
        await first.start()
        await first.stop()?.value
        fake.duringSummary = nil
        let list = copy.appendingPathComponent(".unfinished.json")
        let paths = try JSONDecoder().decode([String].self, from: Data(contentsOf: list))
        XCTAssertEqual(paths.count, 1)
        try JSONEncoder().encode(paths.map { copy.path + "/" + ($0 as NSString).lastPathComponent }).write(to: list)

        await recorder(fake, copy).finishLeftovers()
        XCTAssertEqual(fake.summarized.count, 2)
        XCTAssertEqual(fake.transcribed.count, 1, "the transcript was done already")
        XCTAssertEqual(files(copy).count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: list.path))
    }

    func testARecordingAQuitLeftIsFinishedWithoutASummaryWhenItIsOff() async {
        let fake = Fake(), folder = folder()
        let first = recorder(fake, folder)
        await first.start()
        first.stopForQuit()
        await recorder(fake, folder, .off).finishLeftovers()   // what the app passes with meeting recording off
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["m4a", "txt"])
        XCTAssertTrue(fake.summarized.isEmpty)
        await recorder(fake, folder).finishLeftovers()
        XCTAssertTrue(fake.summarized.isEmpty, "nor later, when it is switched on again")
    }

    // MARK: name and attendees

    /// Records from `start` for 50 minutes and ends the recording.
    private func recordAMeeting(_ fake: Fake, _ folder: URL, start: Date = Date(timeIntervalSince1970: 1_800_000_000),
                                _ provider: UsageStore.MeetingSummaryProvider = .claude,
                                calendarTimeout: Duration = .seconds(30)) async -> MeetingRecorder {
        var time = start
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, now: { time }, calendarTimeout: calendarTimeout,
                                       summaryProvider: { provider }, language: { .ko })
        await recorder.start()
        time += 50 * 60
        await recorder.stop()?.value
        return recorder
    }

    func testTheCalendarFillsInBothFieldsAndTheEditedOnesAreUsed() async throws {
        let fake = Fake(), folder = folder(), start = Date(timeIntervalSince1970: 1_800_000_000)
        fake.events = .success([.init(title: "달빛 서점 주간 회의", start: start - 300, end: start + 3300,
                                      people: [.init(name: "소담", email: "a@x.test"), .init(name: "미르", email: "b@x.test")])])
        fake.typed = { $0.attendees? += ", 가온 " }
        fake.duringDetails = {
            XCTAssertEqual(self.files(folder).map { ($0 as NSString).pathExtension }, ["aac"], "saved before the window opens")
        }
        let recorder = await recordAMeeting(fake, folder)
        XCTAssertEqual(fake.eventsAskedFor, [DateInterval(start: start, duration: 50 * 60)])
        XCTAssertEqual(fake.suggested, [.init(name: "달빛 서점 주간 회의", attendees: "소담, 미르")])
        XCTAssertEqual(fake.summarized.map(\.attendees), [["소담", "미르", "가온"]])
        XCTAssertNil(recorder.notice)
        XCTAssertEqual(files(folder).count, 3)
        XCTAssertTrue(files(folder).allSatisfy { $0.precomposedStringWithCanonicalMapping.contains("달빛 서점 주간 회의") })
        // The attendees go to the summary and nowhere else.
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            XCTAssertNil(try Data(contentsOf: folder.appendingPathComponent(name)).range(of: Data("가온".utf8)), name)
        }
    }

    func testWithoutACalendarThereIsAPlainNameAndEverythingElseWorks() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = MeetingCalendar.Event(title: "회의", start: start, end: start + 3600, people: [.init(name: "소담")])
        let cases: [(allowed: Bool, events: Result<[MeetingCalendar.Event], Error>)] = [
            (false, .success([event])), (true, .success([])), (true, .failure(Boom())),
        ]
        for (allowed, events) in cases {
            let fake = Fake(), folder = folder()
            fake.calendarAllowed = allowed
            fake.events = events
            let recorder = await recordAMeeting(fake, folder)
            XCTAssertEqual(fake.suggested, [.init(name: "회의", attendees: "")])
            XCTAssertTrue(files(folder).allSatisfy { $0.precomposedStringWithCanonicalMapping.contains(" 회의") })
            XCTAssertEqual(fake.eventsAskedFor.count, allowed ? 1 : 0, "a refused calendar is not read")
            XCTAssertEqual(fake.summarized.map(\.attendees), [[]])
            XCTAssertNil(recorder.notice)
            XCTAssertEqual(recorder.badge, .saved)
            XCTAssertEqual(files(folder).count, 3)
        }
    }

    /// Nobody reads the attendees then, so nobody is made to type them. The name still comes from the calendar.
    func testAttendeesAreNotAskedForWithoutASummary() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for (provider, canTranscribe) in [(UsageStore.MeetingSummaryProvider.off, true), (.claude, false)] {
            let fake = Fake(), folder = folder()
            fake.canTranscribe = canTranscribe
            if !canTranscribe { fake.transcript = .success(nil) }
            fake.events = .success([.init(title: "주간 회의", start: start, end: start + 3600, people: [.init(name: "소담")])])
            let recorder = await recordAMeeting(fake, folder, provider)
            XCTAssertEqual(fake.suggested, [.init(name: "주간 회의", attendees: nil)])
            XCTAssertTrue(fake.summarized.isEmpty)
            XCTAssertNil(recorder.notice)
            XCTAssertEqual(files(folder).count, canTranscribe ? 2 : 1)
        }
    }

    func testACalendarThatDoesNotAnswerDoesNotHoldUpTheWindow() async {
        let fake = Fake(), folder = folder(), start = Date(timeIntervalSince1970: 1_800_000_000)
        fake.calendarDelay = .seconds(20)
        fake.events = .success([.init(title: "늦은 일정", start: start, end: start + 3600)])
        let began = ContinuousClock.now
        let recorder = await recordAMeeting(fake, folder, calendarTimeout: .milliseconds(50))
        XCTAssertTrue(ContinuousClock.now - began < .seconds(10), "the late answer is not waited for")
        XCTAssertEqual(fake.suggested, [.init(name: "회의", attendees: "")])
        XCTAssertNil(recorder.notice)
        XCTAssertEqual(files(folder).count, 3)
    }

    func testThePermissionQuestionMayTakeLongerThanTheCalendar() async {
        let fake = Fake(), start = Date(timeIntervalSince1970: 1_800_000_000)
        fake.permissionDelay = .milliseconds(600)
        fake.events = .success([.init(title: "주간 회의", start: start, end: start + 3600)])
        _ = await recordAMeeting(fake, folder(), calendarTimeout: .milliseconds(300))
        XCTAssertEqual(fake.suggested, [.init(name: "주간 회의", attendees: "")])
    }

    func testTheSuggestedNameIsTheOneTheFileGets() async {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for (title, name) in [("디자인/개발\n14:00", "디자인 개발 14 00"), (" / ", "회의"), ("", "회의"),
                              (String(repeating: "가", count: 300), String(repeating: "가", count: 60))] {
            let fake = Fake()
            fake.events = .success([.init(title: title, start: start, end: start + 3600)])
            _ = await recordAMeeting(fake, folder())
            XCTAssertEqual(fake.suggested, [.init(name: name, attendees: "")])
        }
    }

    func testAnErasedNameLeavesTheDate() async {
        let fake = Fake(), folder = folder()
        fake.typed = { $0.name = "" }
        _ = await recordAMeeting(fake, folder)
        let date = MeetingRecorder.dateName(Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(files(folder).map(\.precomposedStringWithCanonicalMapping), [date + " 요약.md", date + ".m4a", date + ".txt"])
    }

    func testEveryFileOfALongEmojiTitleIsSaved() async {
        let fake = Fake(), folder = folder(), start = Date(timeIntervalSince1970: 1_800_000_000)
        fake.events = .success([.init(title: String(repeating: "🇰🇷", count: 80), start: start, end: start + 3600)])
        let recorder = await recordAMeeting(fake, folder)
        XCTAssertNil(recorder.notice)
        XCTAssertEqual(files(folder).filter { $0.contains("🇰🇷") }.count, 3)
    }

    func testARecordingFinishedAtTheNextLaunchHasNoAttendees() async {
        let fake = Fake(), folder = folder()
        let first = recorder(fake, folder)
        await first.start()
        first.stopForQuit()
        await recorder(fake, folder).finishLeftovers()
        XCTAssertEqual(fake.summarized.map(\.attendees), [[]])
        XCTAssertTrue(fake.suggested.isEmpty)
        XCTAssertEqual(fake.calendarRequests, 0)
    }

    func testTypedAttendeesAreSplitAtCommas() {
        XCTAssertEqual(MeetingRecorder.attendees(" 소담,미르 ,, Kim  Haneul，가온、나래\n다온\u{7}\n"),
                       ["소담", "미르", "Kim Haneul", "가온", "나래", "다온"])
        XCTAssertEqual(MeetingRecorder.attendees(" , \n"), [])
    }

    func testTheWindowHasTwoNamedFieldsThatTabMovesBetween() {
        for language in AppLanguage.allCases {
            let l = L(language)
            let window = MeetingDetailsWindow(l, .init(name: "회의", attendees: "소담, 미르"))
            XCTAssertEqual(window.details, .init(name: "회의", attendees: "소담, 미르"))
            XCTAssertEqual(window.name.accessibilityLabel(), l.meetingNameLabel)
            XCTAssertEqual(window.attendees?.accessibilityLabel(), l.meetingAttendeesLabel)
            XCTAssertEqual(window.attendees?.cell?.wraps, true, "a long list stays readable")
            XCTAssertTrue(window.alert.window.initialFirstResponder === window.name)
            XCTAssertTrue(window.name.nextKeyView === window.attendees)
            window.alert.layout()
            window.alert.window.makeFirstResponder(window.name)
            XCTAssertEqual(window.name.currentEditor()?.selectedRange, NSRange(location: 0, length: 2), "typing replaces the suggestion")
            XCTAssertEqual(window.alert.buttons.map(\.keyEquivalent), ["\r"], "Return closes the window")
            let nameOnly = MeetingDetailsWindow(l, .init(name: "회의", attendees: nil))
            XCTAssertNil(nameOnly.attendees)
            XCTAssertEqual(nameOnly.details, .init(name: "회의", attendees: nil))
        }
    }

    // MARK: where the files go

    func testFinishedFilesGoToTheLibraryWhoseNameIsComposed() async throws {
        let fake = Fake(), folder = folder(), documents = self.folder()
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let library = documents.appendingPathComponent("회의록 녹음", isDirectory: true)
        let recorder = recorder(fake, folder, library: library)
        await recorder.start()
        XCTAssertEqual(files(folder).count, 1, "the running recording stays in the app's folder")
        XCTAssertEqual(files(documents), [])
        await recorder.stop()?.value
        XCTAssertEqual(files(folder), [])
        XCTAssertEqual(files(library).count, 3)
        XCTAssertNil(recorder.notice)
        let stored = try XCTUnwrap(files(documents).first)
        XCTAssertEqual(Array(stored.utf8), Array("회의록 녹음".precomposedStringWithCanonicalMapping.utf8))
        let open = await recorder.folderToOpen()
        XCTAssertEqual(open, library)

        let again = self.recorder(fake, folder, library: library)
        await again.start()
        await again.stop()?.value
        XCTAssertEqual(files(library).count, 6, "a second meeting replaces nothing")
    }

    func testARefusedDocumentsFolderKeepsEverythingInTheAppsFolder() async throws {
        let fake = Fake(), folder = folder(), documents = self.folder()
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o500])
        let recorder = recorder(fake, folder, library: documents.appendingPathComponent("회의록 녹음", isDirectory: true))
        await recorder.start()
        await recorder.stop()?.value
        XCTAssertEqual(recorder.notice, .documentsDenied)
        XCTAssertEqual(files(folder).count, 3)
        let open = await recorder.folderToOpen()
        XCTAssertEqual(open, folder)
    }

    // MARK: names

    func testAnUnnamedRecordingKeepsItsDateAndNeverReplacesAnother() throws {
        let folder = folder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(MeetingRecorder.dateName(Date(timeIntervalSince1970: 0), timeZone: .gmt), "1970-01-01 00.00.00")
        let first = MeetingRecorder.freeURL(in: folder, base: "a")
        try Data().write(to: first)
        XCTAssertEqual(MeetingRecorder.rename(first, to: "  \n"), first)
        XCTAssertEqual(MeetingRecorder.freeURL(in: folder, base: "a").lastPathComponent, "a 2.aac")
        try Data().write(to: folder.appendingPathComponent("b.txt"))
        XCTAssertEqual(MeetingRecorder.freeURL(in: folder, base: "b").lastPathComponent, "b 2.aac", "a transcript counts too")
        XCTAssertEqual(MeetingRecorder.cleanName("../../x\ny"), ".. .. x y")
        XCTAssertEqual(MeetingRecorder.cleanName(String(repeating: "가", count: 200))?.count, 60)
    }

    // MARK: menus and setting

    /// The bubble shows two lines of body and one of title; a longer text would be cut.
    func testEveryNoticeFitsTheBubbleInEveryLanguage() {
        for language in AppLanguage.allCases {
            for problem in MeetingRecorder.Problem.allCases {
                let content = L(language).meetingBubble(problem)
                let layout = FloatingPetController.measureSpeechBubbleLayout(title: content.title, body: content.body)
                XCTAssertFalse(layout.wouldTruncate, "\(language) \(content.body)")
                XCTAssertLessThanOrEqual(layout.unclampedTitleWidth, FloatingPetController.bubbleContentWidth, "\(language) \(content.title)")
            }
        }
    }

    func testMenuRowsFollowTheSettingAndTheRecording() async {
        let fake = Fake(), l = L(.ko)
        let recorder = MeetingRecorder(folder: folder(), backend: fake.backend, language: { .ko })
        XCTAssertTrue(recorder.menuItems(enabled: false).isEmpty)
        XCTAssertEqual(recorder.menuItems(enabled: true).map(\.title), [l.meetingStart, l.meetingOpenFolder, ""])
        XCTAssertTrue(recorder.statusMenuItems().isEmpty, "the menu bar has them only while recording")
        await recorder.start()
        XCTAssertEqual(recorder.menuItems(enabled: false).first?.title, l.meetingStop(minutes: 0), "turned off, still stoppable")
        XCTAssertEqual(recorder.statusMenuItems().first?.title, l.meetingStop(minutes: 0))

        let menu = NSMenu(title: "")
        menu.addItem(withTitle: "Quit", action: nil, keyEquivalent: "")
        menu.insertOnTop(recorder.statusMenuItems())
        XCTAssertEqual(menu.items.map(\.title), [l.meetingStop(minutes: 0), l.meetingOpenFolder, "", "Quit"])
    }
}
