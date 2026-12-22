import AppKit
import Observation

/// Records a meeting from the pet's right-click menu and writes its transcript next to the audio. Everything stays in
/// `folder` on this Mac: nothing is uploaded, and no text or file name is logged. A summary step would start where
/// `finish` writes the transcript.
@MainActor
@Observable
final class MeetingRecorder: NSObject {
    enum Phase: Equatable { case idle, starting, recording(since: Date) }
    enum Badge: Equatable { case recording, transcribing, saved }
    enum Problem: Equatable { case microphoneDenied, diskFull, cannotRecord, interrupted, notTranscribed, noSpeech }

    /// What touches the microphone, the speech model and the screen, so tests run without any of them.
    struct Backend {
        var requestMicrophone: () async -> Bool
        /// Free bytes on the folder's disk; `nil` when unknown.
        var freeSpace: (_ folder: URL) -> Int64?
        /// Starts recording into the file and returns what stops it. `onFailure`: the recording ended by itself.
        var record: (_ file: URL, _ onFailure: @escaping @MainActor () -> Void) throws -> () -> Void
        /// Copies the recorded stream into an .m4a and returns that temporary file.
        var pack: (_ file: URL) async throws -> URL
        /// `nil`: this macOS or this Mac has no transcription.
        var transcribe: (_ file: URL) async throws -> String?
        /// The name typed for a finished recording; `nil` or blank keeps the date.
        var askName: (L) -> String?
    }

    private(set) var phase: Phase = .idle
    private(set) var transcriptsInProgress = 0
    private(set) var showsSaved = false
    /// What the pet's bubble says went wrong. It stays until the pet is clicked or its menu opens.
    private(set) var notice: Problem?
    private var microphoneDenied = false

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let backend: Backend
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let language: () -> AppLanguage
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var stopAudio: (() -> Void)?
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var savedExpiry: Task<Void, Never>?

    init(folder: URL = AppStatePaths.directory().appendingPathComponent("Meetings", isDirectory: true),
         backend: Backend = .live, now: @escaping () -> Date = Date.init, language: @escaping () -> AppLanguage) {
        self.folder = folder
        self.backend = backend
        self.now = now
        self.language = language
    }

    var l: L { L(language()) }

    var badge: Badge? {
        if case .recording = phase { return .recording }
        if transcriptsInProgress > 0 { return .transcribing }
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

    /// Ends the recording, then asks for its name. The audio is already saved while the name is asked for.
    @discardableResult
    func stop() -> Task<Void, Never>? {
        guard let saved = endRecording() else { return nil }
        let named = Self.rename(saved, to: backend.askName(l))
        return Task { await self.finish([named]) }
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

    // MARK: Transcript

    /// Recordings a quit, a crash or an update left unfinished.
    func finishLeftovers() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let waiting = files.filter {
            $0.pathExtension == Self.streamExtension
                || ($0.pathExtension == Self.audioExtension && !FileManager.default.fileExists(atPath: Self.transcriptURL($0).path))
        }
        await finish(waiting.sorted { $0.path < $1.path }, reportsProblems: false)
    }

    private func finish(_ files: [URL], reportsProblems: Bool = true) async {
        guard !files.isEmpty else { return }
        transcriptsInProgress += 1
        var problem: Problem?
        for file in files {
            do {
                let audio = try await packed(file)
                guard let text = try await backend.transcribe(audio) else { continue }
                // An empty transcript is written too, or every launch would try the silent recording again.
                try text.write(to: Self.transcriptURL(audio), atomically: true, encoding: .utf8)
                if text.isEmpty { problem = .noSpeech }
            } catch {
                problem = .notTranscribed
            }
        }
        transcriptsInProgress -= 1
        if let problem {
            if reportsProblems { notice = problem }
        } else {
            showSaved()
        }
    }

    /// The .m4a of a recorded stream. The stream is deleted only once the .m4a is in place.
    private func packed(_ file: URL) async throws -> URL {
        guard file.pathExtension == Self.streamExtension else { return file }
        let temporary = try await backend.pack(file)
        let audio = file.deletingPathExtension().appendingPathExtension(Self.audioExtension)
        try? FileManager.default.removeItem(at: audio)   // a half-made one from a quit; `freeURL` keeps the name ours
        try FileManager.default.moveItem(at: temporary, to: audio)
        try? FileManager.default.removeItem(at: file)
        return audio
    }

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
    static let streamExtension = "aac"
    static let audioExtension = "m4a"
    /// About three hours of sound (29 MB an hour), twice: the stream and its .m4a exist together for a moment.
    static let minimumFreeSpace: Int64 = 200_000_000

    static func transcriptURL(_ audio: URL) -> URL { audio.deletingPathExtension().appendingPathExtension("txt") }

    static func dateName(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }

    /// `base`, or `base 2`, `base 3`…: never a name an earlier meeting already uses.
    static func freeURL(in folder: URL, base: String) -> URL {
        func url(_ name: String) -> URL { folder.appendingPathComponent(name + "." + streamExtension) }
        func taken(_ url: URL) -> Bool {
            [streamExtension, audioExtension, "txt"].contains {
                FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension($0).path)
            }
        }
        var candidate = url(base), n = 2
        while taken(candidate) { candidate = url("\(base) \(n)"); n += 1 }
        return candidate
    }

    /// Characters a file name cannot hold become spaces; blank input gives nil.
    static func cleanName(_ typed: String?) -> String? {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let words = (typed ?? "").components(separatedBy: bad).joined(separator: " ").split(separator: " ")
        // 60 characters stay below the 255-byte limit of a file name in every supported language.
        let name = String(words.joined(separator: " ").prefix(60)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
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
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(folder)
    }
}

extension NSMenu {
    func insertOnTop(_ items: [NSMenuItem]) {
        for (index, item) in items.enumerated() { insertItem(item, at: index) }
    }
}
