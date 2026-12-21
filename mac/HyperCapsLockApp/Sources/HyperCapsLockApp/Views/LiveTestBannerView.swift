import HyperCapsLockCore
import SwiftUI

struct LiveTestBannerView: View {
    var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(appState.runtimeTitle)
            } icon: {
                Image(systemName: statusIcon)
                    .foregroundStyle(statusColor)
            }
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            if let description {
                Text(description)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var statusIcon: String {
        if appState.runtimeStatus.isOperational && appState.isSecureInputActive { return "lock.fill" }
        switch appState.runtimeStatus {
        case .running: return "checkmark.circle.fill"
        case .waitingForPermission, .waitingForInput: return "clock.fill"
        case .blocked, .restorationFailed: return "exclamationmark.triangle.fill"
        case .stopped: return "pause.circle.fill"
        }
    }

    private var statusColor: Color {
        if appState.runtimeStatus.isOperational && appState.isSecureInputActive {
            return AppTheme.orange
        }
        switch appState.runtimeStatus {
        case .running: return AppTheme.tealText
        case .waitingForPermission, .waitingForInput, .blocked: return AppTheme.orange
        case .restorationFailed: return .red
        case .stopped: return .secondary
        }
    }

    private var description: String? {
        let status = appState.runtimeStatus
        if status.isOperational && appState.isSecureInputActive {
            return "安全な入力中は変換を休止します。入力後に自動で再開します。"
        }
        switch status {
        case .running:
            if appState.isHoldingHyper && appState.config.hasHoldShortcuts {
                return "長押し中です。次のキーを押してください。"
            }
            if let feedback = appState.recentFeedbacks.first {
                return "\(feedback.summary)（\(feedback.detail)）"
            }
            return nil
        case .waitingForInput:
            if !appState.isAppActive {
                return "このウィンドウをクリックして前面にしてから、選んだキーを短く押してください。"
            }
            return status.detail
        case .waitingForPermission:
            return "許可したら、この画面で有効にしてください。"
        case .stopped, .blocked, .restorationFailed:
            return nil
        }
    }
}

struct RuntimeIssueActionsView: View {
    var appState: AppState

    private var isCritical: Bool {
        if case .restorationFailed = appState.runtimeStatus { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let detail = appState.runtimeStatus.detail, !appState.runtimeStatus.isOperational,
               appState.runtimeStatus != .waitingForPermission || appState.config.onboardingStep != .completed {
                Text(detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(appState.runtimeIssues) { issue in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(isCritical ? .red : AppTheme.orange)
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(issue.title)
                            .font(.subheadline.weight(.semibold))
                        Text(issue.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            switch appState.runtimeStatus {
            case .restorationFailed:
                HStack {
                    Button("復元を再試行", action: appState.stop)
                        .buttonStyle(.bordered)
                    Button("キーボード設定を開く", action: appState.openKeyboardModifierSettings)
                        .buttonStyle(.bordered)
                    Button("手順を見る", action: appState.openSetupGuide)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            case .waitingForPermission where appState.config.onboardingStep != .completed:
                Button("アクセシビリティを許可", action: appState.requestAccessibilityPermission)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            case .blocked:
                HStack {
                    Button("設定を再確認", action: appState.retryRuntime)
                        .buttonStyle(.bordered)
                    Button("アクセシビリティを開く", action: appState.openAccessibilitySettings)
                        .buttonStyle(.bordered)
                    Button("入力監視を開く", action: appState.openInputMonitoringSettings)
                        .buttonStyle(.bordered)
                    Button("手順を見る", action: appState.openSetupGuide)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            default:
                if !appState.runtimeIssues.isEmpty {
                    Button("手順を見る", action: appState.openSetupGuide)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (isCritical ? Color.red : AppTheme.orange).opacity(0.11),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }
}
