import AppKit
import XCTest
@testable import PokeTokenBar

/// The recorder's rules with a fake microphone, speech model and name prompt; no test touches the real ones.
@MainActor
final class MeetingRecorderTests: XCTestCase {
    private final class Fake {
        var allowed = true
        var recordError: Error?
        var transcript: Result<String?, Error> = .success("hello")
        var name: String?
        var started: [URL] = []
        var stops = 0
        var transcribed: [URL] = []
        var free: Int64? = 10_000_000_000
        var packError: Error?
        var fail: (@MainActor () -> Void)?
        var summary: Result<String, Error> = .success("minutes")
        var summarized: [(text: String, provider: UsageStore.MeetingSummaryProvider)] = []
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
                  transcribe: { file in
                      self.transcribed.append(file)
                      return try self.transcript.get()
                  },
                  summarize: { text, provider in
                      self.summarized.append((text, provider))
                      self.duringSummary?()
                      return try self.summary.get()
                  },
                  askName: { _ in self.name })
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
        fake.name = " 주간 회의 / A:B "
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
        fake.name = "asked"
        let recorder = MeetingRecorder(folder: folder, backend: fake.backend, language: { .en })
        recorder.stopForQuit()
        XCTAssertEqual(fake.stops, 0)
        await recorder.start()
        recorder.stopForQuit()
        XCTAssertEqual(fake.stops, 1)
        XCTAssertEqual(files(folder).map { ($0 as NSString).pathExtension }, ["aac"])
        XCTAssertFalse(files(folder).contains { $0.contains("asked") })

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
