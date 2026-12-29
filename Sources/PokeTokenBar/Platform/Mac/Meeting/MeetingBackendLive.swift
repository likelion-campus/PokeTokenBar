import AppKit
import AVFoundation
import Speech

extension MeetingRecorder.Backend {
    @MainActor static let live = Self(
        requestMicrophone: {
            // Without the usage text in Info.plist (swift run, tests) macOS kills the process instead of asking.
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else { return false }
            return await AVCaptureDevice.requestAccess(for: .audio)
        },
        freeSpace: { folder in
            (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        },
        record: { file, onFailure in
            let audio = try MeetingAudio(file: file, onFailure: onFailure)
            return { audio.stop() }
        },
        pack: { file in
            struct CannotPack: Error {}
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            guard let export = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetPassthrough) else {
                throw CannotPack()
            }
            export.outputURL = target
            export.outputFileType = .m4a
            await export.export()
            guard export.status == .completed else {
                try? FileManager.default.removeItem(at: target)
                throw CannotPack()
            }
            return target
        },
        canTranscribe: {
            guard #available(macOS 26, *) else { return false }
            return await MeetingTranscriber.locale() != nil
        },
        transcribe: { file in
            guard #available(macOS 26, *) else { return nil }
            return try await MeetingTranscriber.text(of: file)
        },
        summarize: { try await MeetingSummarizer.summary(of: $0, attendees: $1, with: $2) },
        requestCalendar: { await MeetingCalendar.requestAccess() },
        events: { await MeetingCalendar.events(during: $0) },
        askDetails: { l, suggested in
            await withCheckedContinuation { answer in
                // From the run loop, not from this task: a modal window inside a task holds up every other main-actor
                // task until it closes.
                RunLoop.main.perform {
                    MainActor.assumeIsolated {
                        let window = MeetingDetailsWindow(l, suggested)
                        NSApp.activate(ignoringOtherApps: true)
                        window.alert.runModal()
                        answer.resume(returning: window.details)
                    }
                }
            }
        })
}

/// The window that ends a recording: its name and, when a summary will list them, who was there.
@MainActor
struct MeetingDetailsWindow {
    let alert = NSAlert()
    let name = NSTextField()
    let attendees: NSTextField?

    var details: MeetingRecorder.Details { .init(name: name.stringValue, attendees: attendees?.stringValue) }

    init(_ l: L, _ suggested: MeetingRecorder.Details) {
        name.stringValue = suggested.name
        attendees = suggested.attendees.map {
            let field = NSTextField()   // not `NSTextField(string:)`, which never wraps
            field.stringValue = $0
            return field
        }
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        // Three lines hold a dozen names; more scroll.
        for (field, title, height) in [(name, l.meetingNameLabel, 24.0), (attendees, l.meetingAttendeesLabel, 54.0)] {
            guard let field else { continue }
            let label = NSTextField(labelWithString: title)
            field.setAccessibilityLabel(title)
            content.addArrangedSubview(label)
            content.addArrangedSubview(field)
            NSLayoutConstraint.activate([field.widthAnchor.constraint(equalToConstant: 260),
                                         field.heightAnchor.constraint(equalToConstant: height)])
        }
        content.setCustomSpacing(10, after: name)
        name.usesSingleLineMode = true
        name.cell?.isScrollable = true
        content.frame.size = content.fittingSize

        alert.messageText = l.meetingSavedTitle
        alert.informativeText = l.meetingSavedBody
        alert.accessoryView = content
        alert.addButton(withTitle: l.meetingNameDone)
        alert.window.initialFirstResponder = name
        name.nextKeyView = attendees
        attendees?.nextKeyView = name
    }
}

extension L {
    func meetingBubble(_ problem: MeetingRecorder.Problem) -> FloatingPetController.SpeechBubbleContent {
        let (title, body): (String, String) = switch problem {
        case .microphoneDenied: (meetingMicrophoneDeniedTitle, meetingMicrophoneDeniedBody)
        case .diskFull: (meetingDiskFullTitle, meetingDiskFullBody)
        case .cannotRecord: (meetingCannotRecordTitle, meetingCannotRecordBody)
        case .interrupted: (meetingInterruptedTitle, meetingInterruptedBody)
        case .notTranscribed: (meetingNotTranscribedTitle, meetingNotTranscribedBody)
        case .noSpeech: (meetingNoSpeechTitle, meetingNoSpeechBody)
        case .documentsDenied: (meetingDocumentsDeniedTitle, meetingDocumentsDeniedBody)
        case .summaryNotSetUp: (meetingNotSummarizedTitle, meetingSummaryNotSetUpBody)
        case .notSummarized: (meetingNotSummarizedTitle, meetingNotSummarizedBody)
        }
        return .init(title: title, body: body, isCritical: false)
    }
}

/// The microphone, written straight to the file.
@MainActor
private final class MeetingAudio: NSObject, AVAudioRecorderDelegate {
    private struct CannotRecord: Error {}
    private let recorder: AVAudioRecorder
    private let onFailure: @MainActor () -> Void

    init(file: URL, onFailure: @escaping @MainActor () -> Void) throws {
        recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        self.onFailure = onFailure
        super.init()
        recorder.delegate = self
        guard recorder.record() else { throw CannotRecord() }
    }

    func stop() {
        recorder.delegate = nil
        recorder.stop()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.onFailure() }   // `stop()` drops the delegate, so this end was not asked for
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        Task { @MainActor in self.onFailure() }
    }
}

/// Apple's on-device speech model (macOS 26): free, offline once downloaded, and the audio never leaves the Mac.
@available(macOS 26, *)
private enum MeetingTranscriber {
    // ponytail: Korean only, the team's meetings; a language setting when someone needs another one.
    static let language = Locale(identifier: "ko_KR")

    /// `nil`: this Mac has no transcription.
    static func locale() async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: language)
    }

    static func text(of file: URL) async throws -> String? {
        guard let locale = await locale() else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let lines = transcriber.results.reduce(into: [String]()) {
            $0.append(String($1.text.characters).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()   // no audio in the file
            }
        } catch {
            await analyzer.cancelAndFinishNow()   // ends `results`, which `lines` waits for
            throw error
        }
        return try await lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
