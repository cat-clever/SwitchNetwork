import AppKit

/// 带图标的二次确认弹窗。
///
/// 为什么不用 SwiftUI 的 `.alert`：它在 macOS 上不支持指定图标，弹窗左边要么没有图，
/// 要么由系统挑一个，改不了。删除配置这种不可逆操作希望弹窗上明确出现应用自己的图标，
/// 只能换成 NSAlert 自己设 `icon`。
///
/// 用 `runModal()` 而不是 sheet：观感和原来的 `.alert` 一致（都是居中的模态面板），
/// 调用点也还是「问一句、拿到答案、继续」，不用拆成回调。
enum ConfirmAlert {

    /// 弹一个确认框，等用户选完再返回。
    /// - Returns: 点了确认按钮为 true；点取消、按 Esc、直接关掉窗口都是 false。
    @discardableResult
    static func present(title: String,
                        message: String,
                        confirmTitle: String,
                        cancelTitle: String = L.t("取消"),
                        isDestructive: Bool = true) -> Bool {
        // 应用是 LSUIElement，不点一下可能不会自己浮到最前，弹窗会藏在别的窗口后面。
        // 用户此刻刚点过窗口里的按钮，通常已经是前台，这里是兜底。
        SystemCompat.activateApp()

        let alert = NSAlert()
        alert.alertStyle = isDestructive ? .critical : .informational
        alert.messageText = title
        alert.informativeText = message
        // 和顶栏、Dock 里用的是同一张图。
        alert.icon = NSImage(named: "SwitchNetworkLogo")
        let confirmButton = alert.addButton(withTitle: confirmTitle)
        if isDestructive {
            // macOS 11 起可用，正好是部署下限：让「删除」按红色渲染。
            confirmButton.hasDestructiveAction = true
        }
        alert.addButton(withTitle: cancelTitle)

        return alert.runModal() == .alertFirstButtonReturn
    }
}
