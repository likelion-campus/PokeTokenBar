import SwiftUI

/// "● Recording" on the pet. It only tells; the menu starts and stops.
@MainActor
struct MeetingBadgeView: View {
    let recorder: MeetingRecorder

    var body: some View {
        if let badge = recorder.badge {
            HStack(spacing: 3) {
                if badge == .recording { Circle().fill(.red).frame(width: 6, height: 6) }
                Text(text(badge)).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.75), in: Capsule())
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }
    }

    private func text(_ badge: MeetingRecorder.Badge) -> String {
        switch badge {
        case .recording: recorder.l.meetingBadgeRecording
        case .transcribing: recorder.l.meetingBadgeTranscribing
        case .summarizing: recorder.l.meetingBadgeSummarizing
        case .saved: recorder.l.meetingBadgeSaved
        }
    }
}

/// The switch in Settings, under the floating pet.
@MainActor
struct MeetingSettingsRow: View {
    @Bindable var store: UsageStore
    let l: L

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(l.meetingSettingLabel)
                Text(l.meetingSettingHint).font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle(l.meetingSettingLabel, isOn: $store.meetingRecordingEnabled)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// Who summarizes, under that switch while it is on.
@MainActor
struct MeetingSummaryRow: View {
    @Bindable var store: UsageStore
    let l: L

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(l.meetingSummaryLabel)
                Spacer()
                Picker(l.meetingSummaryLabel, selection: $store.meetingSummaryProvider) {
                    Text(l.meetingSummaryClaude).tag(UsageStore.MeetingSummaryProvider.claude)
                    Text(verbatim: "Codex").tag(UsageStore.MeetingSummaryProvider.codex)
                    Text(verbatim: "Kiro").tag(UsageStore.MeetingSummaryProvider.kiro)
                    Text(l.meetingSummaryOff).tag(UsageStore.MeetingSummaryProvider.off)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            // Below the row: beside the picker the text wraps to five lines.
            Text(l.meetingSummaryHint).font(.caption2).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
