import ActivityKit
import AppIntents
import WidgetKit
import SwiftUI

@main
struct ZenGongWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZenGongLiveActivity()
    }
}

struct ZenGongLiveActivity: Widget {
    private let gold = Color(red: 0.84, green: 0.67, blue: 0.36)
    private let darkZenBg = Color(red: 0.09, green: 0.08, blue: 0.06)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeditationActivityAttributes.self) { context in
            lockScreenView(context: context)
                .activityBackgroundTint(darkZenBg)
                .activitySystemActionForegroundColor(gold)

        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.and.waves.left.and.right.fill")
                            .foregroundStyle(gold)
                        Text("ZEN GONG")
                            .font(.system(size: 11, weight: .semibold, design: .serif))
                            .tracking(2)
                            .foregroundStyle(gold)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    countdownText(state: context.state)
                        .font(.system(size: 22, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(maxWidth: 84, alignment: .trailing)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        liveProgressBar(state: context.state)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(context.state.milestoneSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.75))
                                Text("\(context.attributes.totalDurationMinutes)m Session")
                                    .font(.system(size: 10))
                                    .foregroundStyle(gold.opacity(0.8))
                            }

                            Spacer()

                            if !context.state.isRunning {
                                Button(intent: EndMeditationIntent()) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .frame(width: 32, height: 32)
                                        .background(Color.white.opacity(0.14))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }

                            Button(intent: ToggleMeditationIntent()) {
                                HStack(spacing: 5) {
                                    Image(systemName: context.state.isRunning ? "pause.fill" : "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(context.state.isRunning ? "Pause" : "Resume")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(gold)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.isRunning ? "bell.and.waves.left.and.right.fill" : "pause.fill")
                    .font(.caption)
                    .foregroundStyle(gold)
            } compactTrailing: {
                countdownText(state: context.state)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(gold)
                    .frame(maxWidth: 50)
            } minimal: {
                Image(systemName: context.state.isRunning ? "bell.fill" : "pause.fill")
                    .font(.caption2)
                    .foregroundStyle(gold)
            }
            .keylineTint(gold)
        }
    }

    @ViewBuilder
    private func lockScreenView(context: ActivityViewContext<MeditationActivityAttributes>) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "bell.and.waves.left.and.right.fill")
                            .font(.caption)
                            .foregroundStyle(gold)
                        Text("ZEN GONG • \(context.attributes.totalDurationMinutes)M")
                            .font(.system(size: 11, weight: .semibold, design: .serif))
                            .tracking(2)
                            .foregroundStyle(gold)
                    }

                    Text(context.state.milestoneSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }

                Spacer()

                countdownText(state: context.state)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)

                if !context.state.isRunning {
                    Button(intent: EndMeditationIntent()) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button(intent: ToggleMeditationIntent()) {
                    Image(systemName: context.state.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(gold)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            liveProgressBar(state: context.state)
        }
        .padding(16)
    }

    @ViewBuilder
    private func countdownText(state: MeditationActivityAttributes.ContentState) -> some View {
        if state.isRunning, let range = state.activeTimerRange {
            Text(timerInterval: range, countsDown: true)
        } else {
            Text(state.pausedRemainingText)
        }
    }

    @ViewBuilder
    private func liveProgressBar(state: MeditationActivityAttributes.ContentState) -> some View {
        if state.isRunning, let range = state.activeTimerRange {
            ProgressView(timerInterval: range, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(gold)
        } else {
            ProgressView(value: state.pausedProgress)
                .tint(gold.opacity(0.6))
        }
    }
}
