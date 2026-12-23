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
        transcribe: { file in
            guard #available(macOS 26, *) else { return nil }
            return try await MeetingTranscriber.text(of: file)
        },
        summarize: { try await MeetingSummarizer.summary(of: $0, with: $1) },
        askName: { l in
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.placeholderString = l.meetingNamePlaceholder
            field.setAccessibilityLabel(l.meetingNamePlaceholder)
            let alert = NSAlert()
            alert.messageText = l.meetingSavedTitle
            alert.informativeText = l.meetingSavedBody
            alert.accessoryView = field
            alert.addButton(withTitle: l.meetingNameDone)
            alert.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return field.stringValue
        })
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

    static func text(of file: URL) async throws -> String? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { return nil }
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
