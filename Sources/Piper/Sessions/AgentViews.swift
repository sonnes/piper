import AppKit
import Agents
import SwiftUI

// MARK: Status

/// The label, the color, and the symbol of each state, for every view that shows a state.
extension AgentSession.State {
    var label: String {
        switch self {
        case .waiting: return "Waiting"
        case .running: return "Running"
        case .needsYou: return "Needs you"
        case .idle: return "Done"
        case .failed: return "Failed"
        }
    }

    var color: Color {
        switch self {
        case .waiting: return PiperTheme.paperMuted
        case .running: return PiperTheme.brand
        case .needsYou: return PiperTheme.warning
        case .idle: return PiperTheme.success
        case .failed: return PiperTheme.danger
        }
    }

    /// The SF Symbol of the state. Nil while the agent works, because a view
    /// then shows a spinner.
    var symbol: String? {
        switch self {
        case .waiting: return "clock"
        case .running: return nil
        case .needsYou: return "hand.raised"
        case .idle: return "checkmark"
        case .failed: return "exclamationmark"
        }
    }
}

/// The state of a session as a small capsule.
struct SessionStateChip: View {
    let session: AgentSession

    var body: some View {
        let color = session.state.color
        HStack(spacing: Metrics.spacing) {
            if let symbol = session.state.symbol {
                Image(systemName: symbol).font(.system(size: Metrics.glyph, weight: .bold))
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(session.blocks.isEmpty ? "Draft" : session.state.label)
        }
        .font(PiperTheme.paperUI(.body, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, Metrics.horizontalPadding)
        .frame(height: Metrics.height)
        .background(color.opacity(Metrics.fillOpacity), in: Capsule())
        .fixedSize()
    }
}

extension SessionStateChip {
    enum Metrics {
        static let spacing: CGFloat = 4
        static let glyph: CGFloat = 9
        static let horizontalPadding: CGFloat = 7
        static let height: CGFloat = 18
        /// The fill of the capsule, in the color of the state.
        static let fillOpacity = 0.13
    }
}

// MARK: Composer

/// The skills that match the command the reader is typing.
struct SkillCompletions: View {
    let actions: [SkillFolders.Action]
    let selected: Int
    var label = "Skills"
    let choose: (SkillFolders.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                if index == 0 || actions[index - 1].folder != action.folder {
                    CompletionGroupHeader(title: action.folder.name.uppercased(), isFirst: index == 0,
                                          tracking: Metrics.headerTracking)
                }
                row(action, active: index == selected)
            }
        }
        .modifier(CompletionListChrome())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func row(_ action: SkillFolders.Action, active: Bool) -> some View {
        Button { choose(action) } label: {
            HStack(spacing: Metrics.spacing) {
                Text("/" + action.skill.name)
                    .font(Font(PiperTheme.manuscript(size: Metrics.commandFontSize)))
                    .fixedSize()
                Text(action.skill.summary)
                    .font(PiperTheme.paperUI(.body))
                    .foregroundStyle(PickRow.secondary(active, otherwise: PiperTheme.paperMuted))
                    .lineLimit(1)
                Spacer(minLength: Metrics.hintGap)
                if let hint = action.skill.argumentHint {
                    Text(hint)
                        .font(Font(PiperTheme.manuscript(size: Metrics.hintFontSize)))
                        .foregroundStyle(PickRow.secondary(active, otherwise: PiperTheme.paperFaint))
                        .lineLimit(1).fixedSize()
                }
            }
            .pickRow(chosen: active)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension SkillCompletions {
    enum Metrics {
        static let headerTracking: CGFloat = 0.4
        static let spacing: CGFloat = 8
        static let commandFontSize: CGFloat = 12.5
        static let hintFontSize: CGFloat = 11
        /// The least space before the argument hint.
        static let hintGap: CGFloat = 4
    }
}
