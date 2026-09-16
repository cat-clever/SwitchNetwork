import SwiftUI

/// 展示一次「应用配置」的逐项结果。
/// 自动应用不弹窗，用户就是靠这里和日志知道"到底为什么没生效"。
struct ApplyReportRow: View {
    let report: ApplyReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: report.hasFailure
                      ? Symbols.resolve("xmark.circle.fill", fallback: "xmark.circle")
                      : Symbols.resolve("checkmark.circle.fill", fallback: "checkmark.circle"))
                    .font(.system(size: 12))
                    .foregroundColor(report.hasFailure ? Theme.dangerColor : Theme.successColor)
                Text(report.summary)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            ForEach(report.steps) { step in
                HStack(alignment: .top, spacing: 6) {
                    Circle()
                        .fill(color(for: step.outcome))
                        .frame(width: 5, height: 5)
                        .padding(.top, 5)
                    Text(L.t("%@：%@", step.title, step.detail))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func color(for outcome: StepOutcome) -> Color {
        switch outcome {
        case .success: return Theme.successColor
        case .warning: return Theme.warningColor
        case .failure: return Theme.dangerColor
        }
    }
}

/// 路由检查结果的一行：上面是配置里写的，下面是路由表里实际的，不一致时把差异点出来。
struct RouteCheckRow: View {
    let result: RouteCheckResult

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbolName)
                .font(.system(size: 12))
                .foregroundColor(tint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.route.summary)
                    .font(.system(size: 12, weight: .medium))
                Text(result.status.label)
                    .font(.system(size: 11))
                    .foregroundColor(result.status.isProblem ? tint : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actual = result.actual {
                    Text(L.t("路由表里：%@", actual.summary))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var symbolName: String {
        switch result.status {
        case .ok:
            return Symbols.resolve("checkmark.circle.fill", fallback: "checkmark.circle")
        case .missing:
            return Symbols.resolve("plus.circle.fill", fallback: "plus.circle")
        case .wrongGateway, .maskMismatch:
            return Symbols.resolve("arrow.triangle.2.circlepath", fallback: "arrow.clockwise")
        case .connectedConflict:
            return Symbols.resolve("exclamationmark.triangle.fill", fallback: "exclamationmark.triangle")
        case .notChecked:
            return Symbols.resolve("questionmark.circle", fallback: "circle")
        }
    }

    private var tint: Color {
        switch result.status {
        case .ok: return Theme.successColor
        case .missing: return Theme.warningColor
        case .wrongGateway, .maskMismatch: return Theme.warningColor
        case .connectedConflict: return Theme.dangerColor
        case .notChecked: return Color.secondary
        }
    }
}

/// 路由表里有、但配置里没写的一条路由。
///
/// 只陈述本应用确实知道的事：这条不在这份配置里、接口是谁。
/// 来源一概不下结论——实测这种路由多半是 VPN / 代理软件写的或系统自动生成的，
/// 原来那句「可能是在『路由表』页手动加的」会让用户以为是自己干的，反而误导。
struct UndeclaredRouteRow: View {
    let entry: RouteEntry
    /// 这个网段写在别的哪份配置里（应用知道，因为配置都在它手上）。
    /// 这是唯一能确定说出口的来源，也是最该提醒的：那份配置一应用，这条就回来了。
    let ownerName: String?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: Symbols.resolve("arrow.triangle.branch", fallback: "arrow.triangle.merge"))
                .font(.system(size: 12))
                .foregroundColor(Color.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.summary)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var detail: String {
        if let owner = ownerName {
            return L.t("写在配置「%@」里，应用那份配置时会写回来", owner)
        }
        if entry.isTunnelInterface {
            return L.t("接口 %@，多半是 VPN 下发的", entry.interface)
        }
        return L.t("接口 %@，来源本应用判断不了", entry.interface)
    }
}
