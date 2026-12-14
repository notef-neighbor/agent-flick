import ActivityKit
import SwiftUI
import WidgetKit

private extension TalkActivityAttributes.ContentState {
    var tint: Color { meter == nil ? .cyan : .mint }
}

private struct TalkPortrait: View {
    let state: TalkActivityAttributes.ContentState
    let size: CGFloat
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let phase = state.talkPhase {
                Image(uiImage: portrait(phase.activityFace(meter: state.meter)))
                    .renderingMode(.original)
            } else {
                Image(systemName: state.symbol)
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(state.tint)
            }
        }
        .frame(width: size, height: size)
    }

    private func portrait(_ face: AgentFace) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image {
            AgentFacePainter.draw(face, in: $0.cgContext, diameter: size)
        }
    }
}

private struct VoiceMeter: View {
    let level: Int

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4) { index in
                Capsule()
                    .fill(Color.mint.opacity(index < level ? 1 : 0.28))
                    .frame(width: 3, height: CGFloat(5 + index * 4))
            }
        }
        .accessibilityLabel("マイク音量")
        .accessibilityValue("\(level) / 4")
    }
}

struct TalkActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TalkActivityAttributes.self) { context in
            let state = context.state
            HStack(spacing: 14) {
                TalkPortrait(state: state, size: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Muse").font(.caption.bold()).foregroundStyle(state.tint)
                        if let level = state.meter { VoiceMeter(level: level) }
                    }
                    Text(state.phase).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.72)
                    if !state.line.isEmpty { Text(state.line).font(.subheadline).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.035, green: 0.075, blue: 0.14))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 4) {
                        TalkPortrait(state: state, size: 32).accessibilityHidden(true)
                        Text("Muse").font(.headline).foregroundStyle(state.tint)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let level = state.meter { VoiceMeter(level: level) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 5) {
                        Text(state.phase).font(.title2.bold()).foregroundStyle(state.tint)
                        if !state.line.isEmpty { Text(state.line).font(.subheadline).lineLimit(2) }
                    }
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 6)
                }
            } compactLeading: {
                TalkPortrait(state: state, size: 22).accessibilityLabel(state.phase)
            } compactTrailing: {
                if let level = state.meter {
                    HStack(spacing: 3) {
                        Text("話して").font(.caption2.bold())
                        VoiceMeter(level: level)
                    }.foregroundStyle(state.tint)
                } else {
                    Text(state.phase).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                }
            } minimal: {
                TalkPortrait(state: state, size: 22).accessibilityLabel(state.phase)
            }
            .keylineTint(state.tint)
        }
    }
}

@main
struct AdvPilotWidgets: WidgetBundle {
    var body: some Widget { TalkActivityWidget() }
}
