import SwiftUI

struct LiveOverlay: View {
    @ObservedObject var dictation: Dictation
    @ObservedObject var live: LiveReadout

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var expanded: Bool { dictation.phase.busy && !live.text.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                activity
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if expanded && dictation.phase == .listening && live.handsFree {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(L10n.tr("live.handsFree"))
                        .help(L10n.tr("live.handsFreeHint"))
                }
                Spacer(minLength: 4)
                controls
            }
            .frame(height: 23)
            if expanded {
                Text(displayText)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(3)
                    .truncationMode(.head)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                    .accessibilityLabel(L10n.tr("live.draft"))
                    .accessibilityValue(live.text)
            }
        }
        .padding(.horizontal, expanded ? 16 : 12)
        .padding(.vertical, expanded ? 11 : 7)
        .frame(width: expanded ? 414 : compactWidth, alignment: .leading)
        .modifier(VoiceGlass(expanded: expanded, opaque: reduceTransparency))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: expanded)
    }

    private var compactWidth: CGFloat {
        if case let .notice(message) = dictation.phase, message.title.count > 23 { return 254 }
        return 202
    }

    private var displayText: String {
        guard live.text.count > 300 else { return live.text }
        let tail = live.text.suffix(300)
        guard let space = tail.firstIndex(where: \.isWhitespace) else { return "… " + tail }
        return "… " + tail[tail.index(after: space)...]
    }

    private var title: String {
        switch dictation.phase {
        case .idle: "Detto"
        case .listening: expanded ? live.intent.title : (live.handsFree ? L10n.tr("live.handsFree") : L10n.tr("live.listening"))
        case .transcribing: expanded ? live.intent.title : L10n.tr("live.transcribing")
        case .refining: L10n.tr("live.refining")
        case let .notice(message): message.title
        }
    }

    @ViewBuilder private var activity: some View {
        switch dictation.phase {
        case .listening:
            HStack(spacing: 2.5) {
                ForEach(Array([0.38, 0.71, 1.0, 0.68, 0.44].enumerated()), id: \.offset) { _, band in
                    Capsule().fill(.teal)
                        .frame(width: 2.5, height: 4 + 13 * band * live.level)
                }
            }
            .frame(width: 23, height: 21)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: live.level)
            .accessibilityHidden(true)
        case .transcribing, .refining:
            ProgressView().controlSize(.small).frame(width: 23, height: 21).accessibilityHidden(true)
        case let .notice(message):
            Image(systemName: message == .inserted || message == .copied ? "checkmark.circle.fill" : "waveform")
                .foregroundStyle(.teal).frame(width: 23).accessibilityHidden(true)
        case .idle: EmptyView()
        }
    }

    @ViewBuilder private var controls: some View {
        switch dictation.phase {
        case .listening:
            Button(L10n.tr("action.stop"), systemImage: "stop.fill") { dictation.toggleRecording() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(L10n.tr("live.stopHint"))
        case .transcribing, .refining:
            Button(L10n.tr("action.cancel"), systemImage: "xmark") { dictation.cancel() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        case .notice(.readyToCopy):
            if let item = dictation.last { Button(L10n.tr("action.copy")) { dictation.copy(item.text) }.buttonStyle(.borderless) }
        case .idle, .notice: EmptyView()
        }
    }
}

private struct VoiceGlass: ViewModifier {
    let expanded: Bool
    let opaque: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 21 : 18, style: .continuous)
        if opaque {
            content.background(.background, in: shape).overlay(shape.strokeBorder(.primary.opacity(0.14)))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(.regularMaterial, in: shape).overlay(shape.strokeBorder(.primary.opacity(0.14)))
        }
    }
}
