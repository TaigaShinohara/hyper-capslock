import HyperCapsLockCore
import SwiftUI

struct LiveTestBannerView: View {
    var appState: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(appState.runtimeTitle) · \(appState.config.triggerMode.title)")
                    .font(.subheadline.weight(.semibold))
                if let description {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cockpitCardSurface()
        .accessibilityElement(children: .combine)
    }

    private var statusColor: Color {
        if appState.runtimeStatus.isOperational && appState.isSecureInputActive {
            return AppTheme.orange
        }
        switch appState.runtimeStatus {
        case .running: return AppTheme.teal
        case .waitingForPermission, .waitingForInput, .blocked: return AppTheme.orange
        case .restorationFailed: return .red
        case .stopped: return .secondary
        }
    }

    private var description: String? {
        let status = appState.runtimeStatus
        if status.isOperational && appState.isSecureInputActive {
            return "パスワード欄やセキュアキーボード入力中のため、macOS の仕様でキー変換が一時的に待機しています。入力を終えると自動で戻ります。"
        }
        switch status {
        case .running:
            if appState.config.onboardingStep == .completed && !appState.config.hasHoldShortcuts {
                return "現在は単押し Esc のみ。長押しの組み合わせは未設定です。"
            }
            if appState.isHoldingHyper {
                return "トリガーキーを長押し中。組み合わせるキーを押せます。"
            }
            if let feedback = appState.recentFeedbacks.first {
                return "\(feedback.summary)（\(feedback.detail)）"
            }
            return "トリガーキーの単押しで Esc を送れます。"
        case .waitingForInput:
            if !appState.isAppActive {
                return "このウィンドウをクリックして前面にしてから、選んだキーを短く押してください。"
            }
            return status.detail
        case .waitingForPermission, .stopped, .blocked, .restorationFailed:
            return status.detail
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
            case .waitingForPermission:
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
