import AppKit
import Observation

/// Records a meeting from the pet's right-click menu and writes its transcript and summary next to the audio. The
/// recording runs in `folder`, the app's own; the finished files go to `library`, which macOS may refuse. Only the
/// transcript and the attendees typed for it leave this Mac, and only for the summary selected in Settings (Claude
/// unless changed). No text or file name is logged.
@MainActor
@Observable
final class MeetingRecorder: NSObject {
    enum Phase: Equatable { case idle, starting, recording(since: Date) }
    enum Badge: Equatable { case recording, transcribing, summarizing, saved }
    enum Problem: Equatable, CaseIterable {
        case microphoneDenied, diskFull, cannotRecord, interrupted, notTranscribed, noSpeech
        case documentsDenied, summaryNotSetUp, notSummarized
    }

    /// What the window that ends a recording holds, as typed.
    struct Details: Sendable, Equatable {
        var name = ""
        /// `nil`: not asked for, because no summary will list them.
        var attendees: String?
    }

    /// What touches the microphone, the calendar, the speech model and the screen, so tests run without any of them.
    struct Backend {
        var requestMicrophone: () async -> Bool
        /// Free bytes on the folder's disk; `nil` when unknown.
        var freeSpace: (_ folder: URL) -> Int64?
        /// Starts recording into the file and returns what stops it. `onFailure`: the recording ended by itself.
        var record: (_ file: URL, _ onFailure: @escaping @MainActor () -> Void) throws -> () -> Void
        /// Copies the recorded stream into an .m4a and returns that temporary file.
        var pack: (_ file: URL) async throws -> URL
        var canTranscribe: () async -> Bool
        /// `nil`: this macOS or this Mac has no transcription.
        var transcribe: (_ file: URL) async throws -> String?
        var summarize: (_ transcript: String, _ attendees: [String], _ provider: UsageStore.MeetingSummaryProvider) async throws -> String
        var requestCalendar: () async -> Bool
        var events: (_ during: DateInterval) async throws -> [MeetingCalendar.Event]
        /// Shows the window with `suggested` filled in. A blank name keeps the date; attendees may be blank too.
        var askDetails: (_ l: L, _ suggested: Details) async -> Details
    }

    private(set) var phase: Phase = .idle
    private(set) var transcriptsInProgress = 0
    private(set) var summariesInProgress = 0
    private(set) var showsSaved = false
    /// What the pet's bubble says went wrong. It stays until the pet is clicked or its menu opens.
    private(set) var notice: Problem?
    private var microphoneDenied = false

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let library: URL?
    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendarTimeout: Duration
    @ObservationIgnored private let summaryProvider: () -> UsageStore.MeetingSummaryProvider
    @ObservationIgnored private let language: () -> AppLanguage
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var stopAudio: (() -> Void)?
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var savedExpiry: Task<Void, Never>?

    init(folder: URL = AppStatePaths.directory().appendingPathComponent("Meetings", isDirectory: true),
         library: URL? = nil, backend: Backend = .live, now: @escaping () -> Date = Date.init,
         calendarTimeout: Duration = .seconds(3),
         summaryProvider: @escaping () -> UsageStore.MeetingSummaryProvider = { .off },
         language: @escaping () -> AppLanguage) {
        self.folder = folder
        self.library = library
        self.summaryProvider = summaryProvider
        self.backend = backend
        self.now = now
        self.calendarTimeout = calendarTimeout
        self.language = language
    }

    var l: L { L(language()) }

    var badge: Badge? {
        if case .recording = phase { return .recording }
        if transcriptsInProgress > 0 { return .transcribing }
        if summariesInProgress > 0 { return .summarizing }
        return showsSaved ? .saved : nil
    }

    // MARK: Recording

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        notice = nil
        microphoneDenied = await !backend.requestMicrophone()
        guard !microphoneDenied else {
            phase = .idle
            notice = .microphoneDenied
            return
        }
        let startedAt = now()
        do {
            // A meeting is private: only this account may open the folder.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if let free = backend.freeSpace(folder), free < Self.minimumFreeSpace {
                phase = .idle
                notice = .diskFull
                return
            }
            let file = Self.freeURL(in: folder, base: Self.dateName(startedAt))
            do {
                stopAudio = try backend.record(file) { [weak self] in self?.recordingFailed() }
            } catch {
                try? FileManager.default.removeItem(at: file)   // the empty file a refused start leaves
                throw error
            }
            self.file = file
        } catch {
            phase = .idle
            notice = .cannotRecord
            return
        }
        // An idle Mac would otherwise fall asleep in the middle of a meeting and stop recording.
        awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Recording a meeting")
        phase = .recording(since: startedAt)
    }

    /// Ends the recording, then asks for its name and attendees. The audio is already saved while they are asked for.
    @discardableResult
    func stop() -> Task<Void, Never>? {
        guard case .recording(let startedAt) = phase, let saved = endRecording() else { return nil }
        let recorded = DateInterval(start: startedAt, end: max(startedAt, now()))
        return Task {
            let details = await backend.askDetails(l, await suggestedDetails(recorded))
            await finish([Self.rename(saved, to: details.name)], attendees: Self.attendees(details.attendees ?? ""))
        }
    }

    /// From the calendar. Without permission, without an event or when it cannot be read (in time): a plain name, as the
    /// date and time are in the file name already, and no attendees.
    private func suggestedDetails(_ recorded: DateInterval) async -> Details {
        let isSummarized = summaryProvider() != .off ? await backend.canTranscribe() : false
        var details = Details(name: l.meetingDefaultName, attendees: isSummarized ? "" : nil)
        guard await backend.requestCalendar(), let events = await events(during: recorded),
              let event = MeetingCalendar.event(during: recorded, from: events) else { return details }
        details.name = Self.cleanName(event.title) ?? details.name
        if isSummarized { details.attendees = MeetingCalendar.attendees(of: event).joined(separator: ", ") }
        return details
    }

    /// `nil` when the calendar fails or takes too long. A late answer is dropped: a task group would wait for it.
    private func events(during recorded: DateInterval) async -> [MeetingCalendar.Event]? {
        let (answers, answer) = AsyncStream.makeStream(of: [MeetingCalendar.Event]?.self)
        Task { answer.yield(try? await backend.events(recorded)) }
        let timeout = Task {
            try? await Task.sleep(for: calendarTimeout)
            answer.yield(nil)
        }
        defer { timeout.cancel() }
        for await first in answers { return first }
        return nil
    }

    /// Closes the audio file without asking anything; the next launch finishes it.
    func stopForQuit() { _ = endRecording() }

    private func recordingFailed() {
        guard let saved = endRecording() else { return }
        Task {
            await finish([saved])
            notice = .interrupted   // last: it matters more than how the transcript went
        }
    }

    private func endRecording() -> URL? {
        guard case .recording = phase, let file else { return nil }
        phase = .idle   // first: stopping the audio may call `recordingFailed`
        stopAudio?()
        stopAudio = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        self.file = nil
        return file
    }

    func dismissNotice() { notice = nil }

    // MARK: Transcript and summary

    /// Recordings a quit, a crash or an update left unfinished. Only those: a meeting that ended without a summary is
    /// never sent anywhere later, when a summary is switched on.
    func finishLeftovers() async {
        MeetingSummarizer.removeLeftoverFolders()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let streams = files.filter { $0.pathExtension == Self.streamExtension }.sorted { $0.path < $1.path }
        unfinished = unfinished.filter { FileManager.default.fileExists(atPath: $0) }   // deleted by the user
        await finish(unfinished.map { URL(fileURLWithPath: $0) } + streams, reportsProblems: false)
    }

    /// `attendees` are kept in memory only: a recording finished by a later launch goes without them.
    private func finish(_ files: [URL], attendees: [String] = [], reportsProblems: Bool = true) async {
        guard !files.isEmpty else { return }
        var problem: Problem?
        for file in files { problem = await finish(file, attendees: attendees) ?? problem }
        if let problem {
            if reportsProblems { notice = problem }
        } else {
            showSaved()
        }
    }

    /// Whatever is still missing of: the .m4a in its place, the transcript, the summary. A failed step keeps the files
    /// the earlier ones made.
    private func finish(_ file: URL, attendees: [String]) async -> Problem? {
        var audio = file
        var place: Problem?
        let text: String?
        transcriptsInProgress += 1
        do {
            if file.pathExtension == Self.streamExtension {
                let refused: Bool
                (audio, refused) = try await packed(file)
                if refused { place = .documentsDenied }
            }
            text = try await transcript(of: audio)
            transcriptsInProgress -= 1
        } catch {
            transcriptsInProgress -= 1
            return .notTranscribed   // still in `unfinished`: the next launch tries again
        }
        defer { unfinished.removeAll { $0 == audio.path } }
        guard let text else { return place }
        guard !text.isEmpty else { return .noSpeech }
        return await summarize(text, attendees: attendees, of: audio) ?? place
    }

    /// `nil`: no transcription on this Mac. An empty transcript is written too: the recording was silent.
    private func transcript(of audio: URL) async throws -> String? {
        let file = Self.transcriptURL(audio)
        if FileManager.default.fileExists(atPath: file.path) { return try String(contentsOf: file, encoding: .utf8) }
        guard let text = try await backend.transcribe(audio) else { return nil }
        try text.write(to: file, atomically: true, encoding: .utf8)
        return text
    }

    private func summarize(_ text: String, attendees: [String], of audio: URL) async -> Problem? {
        let provider = summaryProvider(), file = Self.summaryURL(audio)
        guard provider != .off, !FileManager.default.fileExists(atPath: file.path) else { return nil }
        summariesInProgress += 1
        defer { summariesInProgress -= 1 }
        do {
            try await backend.summarize(text, attendees, provider).write(to: file, atomically: true, encoding: .utf8)
            return nil
        } catch MeetingSummarizer.Failure.notSetUp {
            return .summaryNotSetUp
        } catch {
            return .notSummarized
        }
    }

    /// The .m4a of a recorded stream, in `library` or, when macOS refuses that, in `folder`. The stream is deleted only
    /// once the .m4a is in place.
    private func packed(_ stream: URL) async throws -> (audio: URL, refused: Bool) {
        let temporary = try await backend.pack(stream)
        let base = stream.deletingPathExtension()
        let audio: URL
        var refused = false
        if let library, let moved = await Self.move(temporary, into: library, base: base.lastPathComponent) {
            audio = moved
        } else {
            refused = library != nil
            audio = base.appendingPathExtension(Self.audioExtension)
            try? FileManager.default.removeItem(at: audio)   // a half-made one from a quit; `freeURL` keeps the name ours
            try FileManager.default.moveItem(at: temporary, to: audio)
        }
        unfinished.append(audio.path)
        try? FileManager.default.removeItem(at: stream)
        return (audio, refused)
    }

    /// Off the main actor: the first touch of Documents waits until the user answers macOS's question.
    private nonisolated static func move(_ file: URL, into library: URL, base: String) async -> URL? {
        guard isUsable(library) else { return nil }
        let target = freeURL(in: library, base: base, extension: audioExtension)
        do { try FileManager.default.moveItem(at: file, to: target) } catch { return nil }
        return target
    }

    /// Makes the folder when it is missing. `mkdir`, because FileManager stores a Korean name decomposed (NFD), which
    /// other systems show as loose letters.
    private nonisolated static func isUsable(_ library: URL) -> Bool {
        mkdir(library.path.precomposedStringWithCanonicalMapping, 0o700)
        return (try? FileManager.default.contentsOfDirectory(atPath: library.path)) != nil
    }

    /// Paths of delivered recordings whose transcript or summary is not done, kept in a hidden file across launches.
    private var unfinished: [String] {
        get { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: unfinishedURL))) ?? [] }
        set {
            if newValue.isEmpty { try? FileManager.default.removeItem(at: unfinishedURL); return }
            try? JSONEncoder().encode(newValue).write(to: unfinishedURL, options: .atomic)
        }
    }
    private var unfinishedURL: URL { folder.appendingPathComponent(".unfinished.json") }

    /// One-shot, like the hearts: no standing timer.
    private func showSaved() {
        showsSaved = true
        savedExpiry?.cancel()
        savedExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.showsSaved = false }
        }
    }

    // MARK: Files

    /// While recording: an ADTS stream. Every packet stands alone, so a crash or a forced quit keeps what was recorded;
    /// an .m4a is unreadable until it is closed.
    nonisolated static let streamExtension = "aac"
    nonisolated static let audioExtension = "m4a"
    /// About three hours of sound (29 MB an hour), twice: the stream and its .m4a exist together for a moment.
    static let minimumFreeSpace: Int64 = 200_000_000

    /// Documents › 회의록 녹음; nil for a dev instance (`PTB_STATE_DIR`), which stays in its own folder.
    static var documentsFolder: URL? {
        guard AppStatePaths.override.isEmpty else { return nil }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("회의록 녹음", isDirectory: true)
    }

    nonisolated static func transcriptURL(_ audio: URL) -> URL {
        audio.deletingPathExtension().appendingPathExtension("txt")
    }
    nonisolated static func summaryURL(_ audio: URL) -> URL {
        let base = audio.deletingPathExtension()
        return base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + " 요약.md")
    }

    static func dateName(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }

    /// `base`, or `base 2`, `base 3`…: never a name an earlier meeting already uses.
    nonisolated static func freeURL(in folder: URL, base: String, extension kind: String = streamExtension) -> URL {
        func taken(_ url: URL) -> Bool {
            let audio = url.deletingPathExtension().appendingPathExtension(audioExtension)
            return [url, audio, transcriptURL(audio), summaryURL(audio)].contains { FileManager.default.fileExists(atPath: $0.path) }
        }
        func url(_ name: String) -> URL { folder.appendingPathComponent(name + "." + kind) }
        var candidate = url(base), n = 2
        while taken(candidate) { candidate = url("\(base) \(n)"); n += 1 }
        return candidate
    }

    /// Characters a file name cannot hold become spaces; blank input gives nil.
    static func cleanName(_ typed: String?) -> String? {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let words = (typed ?? "").components(separatedBy: bad).joined(separator: " ").split(separator: " ")
        var name = String(words.joined(separator: " ").prefix(60))
        // A file name holds 255 UTF-16 units, and the date and " 요약.md" need room. Only emoji get this long.
        while name.utf16.count > 200 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The typed list as names, one line each: a pasted line break must not look like a line of the AI's input.
    nonisolated static func attendees(_ typed: String) -> [String] {
        typed.split { ",，、;\n".contains($0) || $0.isNewline }.compactMap { part in
            let words = part.components(separatedBy: .controlCharacters).joined(separator: " ").split(separator: " ")
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
    }

    /// The date stays in front of the name. A failed rename keeps the date name: the recording matters more.
    static func rename(_ file: URL, to typed: String?) -> URL {
        guard let name = cleanName(typed) else { return file }
        let target = freeURL(in: file.deletingLastPathComponent(),
                             base: file.deletingPathExtension().lastPathComponent + " " + name)
        do { try FileManager.default.moveItem(at: file, to: target) } catch { return file }
        return target
    }

    // MARK: Menu

    /// The rows on top of the pet's menu. While something is being recorded they show even with the setting off.
    func menuItems(enabled: Bool) -> [NSMenuItem] {
        let first: NSMenuItem
        switch phase {
        case .idle:
            guard enabled else { return [] }
            first = item(l.meetingStart, #selector(handleStart(_:)))
        case .starting:
            first = item(l.meetingStarting, nil)
        case .recording(let since):
            first = item(l.meetingStop(minutes: max(0, Int(now().timeIntervalSince(since) / 60))), #selector(handleStop(_:)))
        }
        var items = [first]
        if microphoneDenied { items.append(item(l.meetingOpenPrivacySettings, #selector(handleOpenPrivacySettings(_:)))) }
        return items + [item(l.meetingOpenFolder, #selector(handleOpenFolder(_:))), .separator()]
    }

    /// The menu bar's menu has them only while recording: the pet, and with it the way to stop, may be hidden.
    func statusMenuItems() -> [NSMenuItem] { phase == .idle ? [] : menuItems(enabled: true) }

    private func item(_ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        item.isEnabled = action != nil
        return item
    }

    @objc private func handleStart(_ sender: Any?) { Task { await start() } }
    @objc private func handleStop(_ sender: Any?) { stop() }
    @objc private func handleOpenPrivacySettings(_ sender: Any?) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else { return }
        NSWorkspace.shared.open(url)
    }
    @objc private func handleOpenFolder(_ sender: Any?) {
        Task { NSWorkspace.shared.open(await folderToOpen()) }
    }
    /// Where the recordings are: `folder` too when macOS keeps the app out of `library`.
    func folderToOpen() async -> URL {
        if let library, await Task.detached(operation: { Self.isUsable(library) }).value { return library }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return folder
    }
}

extension NSMenu {
    func insertOnTop(_ items: [NSMenuItem]) {
        for (index, item) in items.enumerated() { insertItem(item, at: index) }
    }
}
