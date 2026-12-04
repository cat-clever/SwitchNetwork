import AppKit
import SwiftUI

struct InterfaceOverviewView: View {
    @EnvironmentObject private var state: AppState
    let searchText: String

    var body: some View {
        SectionGroup(title: L.t("网络接口"),
                     subtitle: L.t("绿色圆点表示链路已建立：网线已插入并完成协商，或 Wi-Fi 已关联到网络")) {
            if visibleInterfaces.isEmpty {
                Card {
                    EmptyHint(text: state.interfaces.isEmpty ? L.t("正在读取网络接口…") : L.t("没有匹配的接口"))
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(visibleInterfaces) { status in
                        InterfaceCard(status: status)
                    }
                }
            }
        }

        ServiceOrderSection()

        if !state.privilegeGranted {
            PermissionHintGroup()
        }
    }

    private var visibleInterfaces: [InterfaceStatus] {
        if searchText.isEmpty { return state.interfaces }
        let keyword = searchText.lowercased()
        return state.interfaces.filter { status in
            if status.identifier.lowercased().contains(keyword) { return true }
            if status.displayName.lowercased().contains(keyword) { return true }
            if let service = status.serviceName, service.lowercased().contains(keyword) { return true }
            return false
        }
    }
}

struct InterfaceCard: View {
    @EnvironmentObject private var state: AppState
    let status: InterfaceStatus

    @State private var isConfirmingRestore = false
    /// 当前配置的静态路由体检结果。只在这一行摘要里用，明细靠 isRoutesExpanded 展开。
    @State private var routeInspection: ProfileRouteInspection?
    @State private var inspectedProfileID: UUID?
    @State private var isCheckingRoutes = false
    @State private var isRoutesExpanded = false
    /// 每次发起检查就自增，用来作废上一次在途的结果。见 checkRoutes。
    @State private var routeCheckToken = 0

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 0) {
                header
                CardRowDivider()
                details
                if status.isConfigurable {
                    CardRowDivider()
                    quickSwitchRow
                } else {
                    CardRowDivider()
                    CardRow(icon: Symbols.resolve("exclamationmark.triangle", fallback: "questionmark.circle"),
                            iconTint: Theme.warningColor,
                            title: L.t("无法写入配置"),
                            subtitle: L.t("接口 %@ 在系统里没有对应的网络服务，请先到「系统设置 → 网络」里添加", status.identifier))
                }
                if showsRouteSummary {
                    CardRowDivider()
                    routeSummaryRow
                    if isRoutesExpanded, let inspection = currentRouteInspection {
                        ForEach(inspection.results) { result in
                            RouteCheckRow(result: result)
                        }
                    }
                }
                if let report = state.report(for: status.identifier) {
                    CardRowDivider()
                    ApplyReportRow(report: report)
                }
            }
        }
        .onAppear { checkRoutes() }
        // 换成另一份配置后，之前那份的对照结论就不作数了。currentProfile 依赖接口状态，
        // 而 apply 之后 monitor.refresh() 是异步的，所以要等它真正变过来再重查，
        // 不能在按钮的 action 里当场查——那一刻读到的还是旧配置。
        // 注意 macOS 上 SwiftUI 的 .onChange 回调闭包捕获的还是变更前的视图值（旧 status），
        // 必须直接用参数 newID 去 AppState 查新配置，不能再回去读旧的 self.currentProfile。
        .onChange(of: currentProfileID) { newID in
            isRoutesExpanded = false
            routeInspection = nil
            inspectedProfileID = nil
            let target = UUID(uuidString: newID).flatMap { state.profile(withID: $0) }
            checkRoutes(for: target)
        }
        .onReceive(state.routeTableChanged) { _ in
            checkRoutes()
        }
        .onReceive(state.profileSaved) { identifier in
            if latestCurrentProfile?.id == identifier {
                checkRoutes(for: state.profile(withID: identifier))
            }
        }
        .alert(isPresented: $isConfirmingRestore) {
            Alert(title: Text(L.t("不使用配置")),
                  message: Text(L.t("会把 %@ 交还系统：IP 切回 DHCP、DNS 改自动获取，并删掉本应用写进去的静态路由。该接口的自动应用也会一起关掉。", status.identifier)),
                  primaryButton: .destructive(Text(L.t("交还系统"))) {
                      state.restoreToSystem(identifier: status.identifier)
                  },
                  secondaryButton: .cancel(Text(L.t("取消"))))
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: Theme.iconCornerRadius, style: .continuous)
                .fill(iconTint.opacity(0.15))
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: status.type.symbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(iconTint)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(status.displayName)
                        .font(.system(size: 14, weight: .semibold))
                    if let secondary = status.secondaryIdentifier {
                        Text(secondary)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    HStack(spacing: 4) {
                        StatusDot(isOn: status.isConnected)
                        Text(status.connectionLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(status.isConnected ? Theme.successColor : Color.secondary)
                    }
                }
                Text(subtitleLine)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 12)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var details: some View {
        HStack(alignment: .top, spacing: 20) {
            DetailItem(label: L.t("当前 IP"), value: status.currentIPLabel)
            DetailItem(label: L.t("网关"), value: gatewayText)
            DetailItem(label: "DNS", value: dnsText)
            DetailItem(label: L.t("配置方式"), value: status.configurationMode.label)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var quickSwitchRow: some View {
        CardRow(icon: Symbols.resolve("slider.horizontal.3", fallback: "gearshape"),
                iconTint: Theme.accent,
                title: currentProfileTitle,
                subtitle: currentProfileSubtitle,
                titleAccessory: isAutoInEffect ? AnyView(TagChip(text: L.t("自动"))) : nil) {
            Menu {
                let owned = state.profiles(for: status.identifier)
                if owned.isEmpty {
                    Text(L.t("还没有为该接口保存的配置"))
                } else {
                    ForEach(owned) { profile in
                        Button(action: {
                            state.apply(profileID: profile.id, requireConnected: false)
                        }) {
                            if isCurrent(profile) {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                    Divider()
                    Button(action: { isConfirmingRestore = true }) {
                        if currentProfile == nil {
                            Label(L.t("不使用配置（交还系统）"), systemImage: "checkmark")
                        } else {
                            Text(L.t("不使用配置（交还系统）"))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(L.t("切换配置"))
                        .font(.system(size: 11.5, weight: .medium))
                    Image(systemName: Symbols.resolve("chevron.up.chevron.down", fallback: "chevron.down"))
                        .font(.system(size: 8, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.accent.opacity(0.14))
                )
                .foregroundColor(Theme.accent)
            }
            .menuStyle(BorderlessButtonMenuStyle())
            .fixedSize()
        }
    }

    // MARK: - 计算

    private var iconTint: Color {
        if !status.isConfigurable { return Color.secondary }
        return status.isConnected ? Theme.successColor : Color.secondary
    }

    private var subtitleLine: String {
        var parts: [String] = [L.t("类型 %@", status.type.label)]
        if let service = status.serviceName {
            parts.append(L.t("网络服务 %@", service))
        }
        return parts.joined(separator: " · ")
    }

    private var gatewayText: String {
        if let gateway = status.currentGateway, !gateway.isEmpty { return gateway }
        return L.t("未设置")
    }

    private var dnsText: String {
        if status.currentDNS.isEmpty { return L.t("未设置") }
        return status.currentDNS.joined(separator: ", ")
    }

    private var currentProfile: Profile? {
        return state.currentProfile(for: status)
    }

    /// 供异步/通知回调读取的最新当前配置：先从 state 取最新接口快照，避免闭包包住旧的 `status`。
    private var latestCurrentProfile: Profile? {
        let liveStatus = state.interfaceStatus(for: status.identifier) ?? status
        return state.currentProfile(for: liveStatus)
    }

    private var currentProfileTitle: String {
        if let profile = currentProfile { return profile.name }
        if !status.isConnected { return L.t("接口未连接") }
        return L.t("未匹配到已保存的配置")
    }

    private var currentProfileSubtitle: String? {
        if let profile = currentProfile {
            var parts = [profile.ipSummary]
            if let gateway = profile.gatewaySummary { parts.append(gateway) }
            parts.append(profile.dnsSummary)
            return parts.joined(separator: " · ")
        }
        if status.isConnected {
            return L.t("当前 %@，可在下面新增一份配置来固化这套参数", status.currentIPLabel)
        }
        return nil
    }

    private var isAutoInEffect: Bool {
        guard let current = currentProfile else { return false }
        guard let auto = state.autoProfile(for: status.identifier) else { return false }
        return auto.id == current.id
    }

    private func isCurrent(_ profile: Profile) -> Bool {
        guard let current = currentProfile else { return false }
        return current.id == profile.id
    }

    // MARK: - 静态路由对照

    /// 当前配置的 id。用它驱动重查：换成另一份配置时 id 会变，
    /// 但配置内容被编辑时 id 不变，那条路走 profileSaved，两条一起才覆盖全。
    private var currentProfileID: String {
        guard let profile = currentProfile else { return "" }
        return profile.id.uuidString
    }

    /// 只有当前生效的配置带了静态路由，才需要这一行。
    private var showsRouteSummary: Bool {
        guard let profile = currentProfile else { return false }
        return !profile.routes.isEmpty
    }

    /// 只在结果确实属于当前展示的配置时才返回，避免切配置瞬间把上一份配置的对照结果贴到新配置下面。
    private var currentRouteInspection: ProfileRouteInspection? {
        guard let currentID = currentProfile?.id, inspectedProfileID == currentID else { return nil }
        return routeInspection
    }

    private var routeCheckResults: [RouteCheckResult] {
        guard let inspection = currentRouteInspection else { return [] }
        return inspection.results
    }

    private var routeProblemCount: Int {
        return routeCheckResults.filter { $0.status.isProblem }.count
    }

    private var routeSummaryTitle: String {
        guard let profile = currentProfile else { return "" }
        guard let inspection = currentRouteInspection else {
            return isCheckingRoutes ? L.t("正在对照路由表…") : L.t("尚未检查")
        }
        let problems = inspection.results.filter { $0.status.isProblem }.count
        if problems == 0 {
            return L.t("%d 条静态路由，均已生效", profile.routes.count)
        }
        return L.t("%d 条静态路由，%d 条未生效", profile.routes.count, problems)
    }

    private var routeSummaryIcon: String {
        if routeProblemCount > 0 {
            return Symbols.resolve("exclamationmark.triangle.fill", fallback: "exclamationmark.triangle")
        }
        if currentRouteInspection == nil {
            return Symbols.resolve("questionmark.circle", fallback: "circle")
        }
        return Symbols.resolve("checkmark.circle.fill", fallback: "checkmark.circle")
    }

    private var routeSummaryTint: Color {
        if routeProblemCount > 0 { return Theme.warningColor }
        if currentRouteInspection == nil { return Color.secondary }
        return Theme.successColor
    }

    private var routeSummaryRow: some View {
        CardRow(icon: routeSummaryIcon,
                iconTint: routeSummaryTint,
                title: routeSummaryTitle,
                showsHover: false) {
            HStack(spacing: 2) {
                // 全都对得上时不给展开入口：一行「均已生效」已经把话说完了。
                if routeProblemCount > 0 {
                    Button(action: { isRoutesExpanded.toggle() }) {
                        HStack(spacing: 4) {
                            Text(isRoutesExpanded ? L.t("收起") : L.t("展开"))
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: isRoutesExpanded
                                  ? Symbols.resolve("chevron.up", fallback: "chevron.up")
                                  : Symbols.resolve("chevron.down", fallback: "chevron.down"))
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.warningColor.opacity(0.14))
                        )
                        .foregroundColor(Theme.warningColor)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                IconButton(symbol: "arrow.triangle.2.circlepath",
                           help: L.t("检查静态路由是否已生效"),
                           tint: Theme.accent) {
                    checkRoutes()
                }
            }
        }
    }

    private func checkRoutes() {
        checkRoutes(for: latestCurrentProfile)
    }

    private func checkRoutes(for target: Profile?) {
        // 每次发起就记一个号，结果回来对不上号就说明期间又发起了新的检查。
        // 没有这个号的话，切换配置时两次检查会打架，最后贴出来的可能是上一份配置的结论。
        routeCheckToken += 1
        let token = routeCheckToken

        guard let profile = target, !profile.routes.isEmpty else {
            routeInspection = nil
            inspectedProfileID = nil
            isCheckingRoutes = false
            return
        }
        isCheckingRoutes = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = RouteManager.inspectProfile(profile)
            DispatchQueue.main.async {
                guard token == routeCheckToken else { return }
                isCheckingRoutes = false
                routeInspection = result
                inspectedProfileID = profile.id
                // 问题都解决了就把明细收起来，免得停在一份没问题的清单上。
                if !result.results.contains(where: { $0.status.isProblem }) {
                    isRoutesExpanded = false
                }
            }
        }
    }
}

/// 网络服务优先级（macOS 的「服务顺序」）。
/// 系统据此决定用哪条链路收发数据：排在前面的优先，这也决定了没写静态路由时走哪个网关。
struct ServiceOrderSection: View {
    @EnvironmentObject private var state: AppState

    /// 正在被拖动的那一项。存名字不存下标：拖拽过程中列表一直在重排，
    /// 下标每帧都在变，存下来的那个下一帧就过期了。
    @State private var draggingName: String?
    /// 拖动期间的顺序。只在视图里排，不写回 AppState——
    /// 每经过一行就写一次的话，settings 是 @Published，几十次重绘和写盘会攒到松手时爆发。
    /// 松手时一次性提交，然后清空，回到直接显示 AppState 的顺序。
    @State private var draftOrder: [String]?
    /// 拖拽收尾的看门狗，见 startDragWatchdog。
    @State private var dragWatchdog: DispatchSourceTimer?

    var body: some View {
        SectionGroup(title: L.t("网络服务优先级"),
                     subtitle: L.t("系统按这个顺序决定用哪条链路收发数据，排在上面的优先。按住任意一行拖动就能调顺序；改完点「应用顺序」写入；插拔网卡带出新服务后要再应用一次")) {
            Card {
                if state.serviceOrder.isEmpty {
                    EmptyHint(text: L.t("正在读取网络服务…"))
                } else {
                    let entries = orderedEntries
                    ForEach(entries) { entry in
                        if position(of: entry, in: entries) > 1 {
                            CardRowDivider()
                        }
                        row(entry: entry, entries: entries)
                    }
                    CardRowDivider()
                    footer
                }
            }
            // 拖到列表空白处（页脚那一带）松手时，行的 performDrop 不会触发，
            // 拖动状态会留在那里、那一行一直半透明。这里兜一层收尾。
            // 只实现 performDrop 不实现 dropEntered：否则拖到某一行上时父子都响应，顺序会挪两次。
            .onDrop(of: ["public.text"], delegate: FinishDraggingDelegate(finish: finishDragging))
        }
    }

    /// 当前该显示的顺序：拖动中按本地草稿排，否则按 AppState 的顺序。
    private var orderedEntries: [ServiceOrderEntry] {
        let entries = state.desiredServiceOrder
        guard let draft = draftOrder else { return entries }
        // 草稿里记的是名字。系统在拖动期间冒出新服务（插网卡）时草稿里没有它，
        // 直接丢掉草稿改用真实顺序，比硬凑一份出来稳妥。
        var byName: [String: ServiceOrderEntry] = [:]
        for entry in entries { byName[entry.name] = entry }
        var result: [ServiceOrderEntry] = []
        for name in draft {
            guard let entry = byName[name] else { return entries }
            result.append(entry)
        }
        if result.count != entries.count { return entries }
        return result
    }

    /// 第几位，从 1 开始。顺序列表里服务名不重复，可以直接按值找。
    private func position(of entry: ServiceOrderEntry, in entries: [ServiceOrderEntry]) -> Int {
        return (entries.firstIndex(of: entry) ?? 0) + 1
    }

    private func row(entry: ServiceOrderEntry, entries: [ServiceOrderEntry]) -> some View {
        var parts = [L.t("第 %d 位", position(of: entry, in: entries))]
        parts.append(entry.device.isEmpty ? L.t("无对应设备") : entry.device)
        if !entry.isEnabled { parts.append(L.t("已停用")) }

        let isDragging = draggingName == entry.name

        return CardRow(icon: Symbols.resolve("arrow.up.arrow.down.circle", fallback: "arrow.up.arrow.down"),
                       iconTint: entry.isEnabled ? Theme.accent : Color.secondary,
                       title: entry.name,
                       subtitle: parts.joined(separator: " · "),
                       showsHover: false) {
            Image(systemName: Symbols.resolve("line.3.horizontal", fallback: "arrow.up.arrow.down"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 24, height: 24)
        }
        // 整行都能拖，不用非得对准那个把手——把手只是提示「这里可以拖」。
        .opacity(isDragging ? 0.4 : 1)
        // 拖拽源挂在一层透明 overlay 上，而不是整行上。
        //
        // SwiftUI 的拖拽影子就是「拖拽源视图的快照」。挂在整行上，等于把这一行拍成
        // 图片跟着光标走，松手后由 AppKit 播一段约 0.33 秒的淡出——实测 performDrop 到
        // dropExited 隔了 347ms，而这一行本身在 performDrop 那一刻就恢复不透明了
        // （draggingName 当场置 nil，全项目没有任何 withAnimation/.animation/.transition），
        // 所以慢慢淡掉的是系统的影子，不是我们的视图。那段动画在 SwiftUI 侧关不掉：
        // withTransaction + disablesAnimations 试过，打不到 AppKit 的拖拽会话。
        // 唯一能动的是快照的内容——换成透明层，影子就是一张全透明的图，没有东西可淡出。
        // 「正在拖哪一行」由上面那个 opacity(0.4) 和列表实时让位来表达，反馈并不少。
        .overlay(
            Color.clear
                .contentShape(Rectangle())
                .help(L.t("拖动调整顺序"))
                .onDrag {
                    draggingName = entry.name
                    draftOrder = entries.map { $0.name }
                    startDragWatchdog()
                    return NSItemProvider(object: entry.name as NSString)
                }
        )
        .onDrop(of: ["public.text"],
                delegate: ServiceOrderDropDelegate(targetName: entry.name,
                                                   draggingName: $draggingName,
                                                   reorder: { dragged, target in
                                                       reorderDraft(dragged: dragged, to: target)
                                                   },
                                                   finish: finishDragging))
    }

    /// 拖动经过某一行：只改本地草稿，不碰 AppState。
    private func reorderDraft(dragged: String, to target: String) {
        var names = draftOrder ?? state.desiredServiceOrder.map { $0.name }
        guard let from = names.firstIndex(of: dragged) else { return }
        guard let to = names.firstIndex(of: target) else { return }
        guard from != to else { return }
        let moved = names.remove(at: from)
        names.insert(moved, at: to)
        // 让位必须是瞬时的，不能包 withAnimation：拖动中每经过一行都会走到这里，
        // 包了就等于同时挂起好几个布局动画，松手时集中收尾，看起来就是分几次慢慢落位。
        draftOrder = names
    }

    /// 松手：把草稿提交出去，然后丢掉草稿回到显示真实顺序。
    private func finishDragging() {
        stopDragWatchdog()
        guard let draft = draftOrder else {
            draggingName = nil
            return
        }
        state.setServiceOrder(names: draft)
        draftOrder = nil
        draggingName = nil
    }

    /// 盯住拖拽什么时候结束。
    ///
    /// 松手落在列表外面（拖到最上/最下一行再往外一松、松在窗口空白处甚至窗口外）时，
    /// 没有任何 onDrop 会被调用，performDrop 和容器上那个兜底的 FinishDraggingDelegate
    /// 都不触发，draggingName 就一直留着——那一行永远卡在半透明。
    ///
    /// 松手这件事本身拿不到通知：AppKit 不为拖拽会话的结束发通知，SwiftUI 也没有对应的
    /// 回调。所以改成盯鼠标左键：拖动期间每 50ms 查一次按键状态，松开的第一次就收尾。
    /// 查的是物理按键状态而不是事件，鼠标跑到窗口外照样能发现。
    ///
    /// 用 DispatchSourceTimer 挂在后台队列，而不是主 run loop 上的 Timer：拖拽期间
    /// AppKit 跑在自己的嵌套 run loop 里，后台队列不受它影响，少一层「到底在哪个
    /// run loop 模式下会被触发」的不确定性。
    private func startDragWatchdog() {
        stopDragWatchdog()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        // 先确认按键是按下状态才「上膛」，之后连续几次都读到松开才收尾。
        // 上膛这一步是保险：万一某个环境里读不到按下状态（触控板的三指拖拽就是这样，
        // 物理左键并没有真的按下），看门狗永远不上膛，最坏也只是漏掉收尾；
        // 反过来若直接信「松开」，就会在拖动中途把草稿提交掉、行也不高亮了，比原问题更糟。
        // 连续三次（约 150ms）是防单次读数抖动。
        var armed = false
        var releasedTicks = 0
        var fired = false
        timer.setEventHandler {
            if NSEvent.pressedMouseButtons & 0x1 != 0 {
                armed = true
                releasedTicks = 0
                return
            }
            guard armed, !fired else { return }
            releasedTicks += 1
            if releasedTicks >= 3 {
                // 定时器是在主线程上 cancel 的，在那之前可能还会再触发几次，标记一下别重复投递。
                fired = true
                DispatchQueue.main.async { finishDragging() }
            }
        }
        timer.resume()
        dragWatchdog = timer
    }

    private func stopDragWatchdog() {
        if let timer = dragWatchdog {
            timer.cancel()
        }
        dragWatchdog = nil
    }

    private var footer: some View {
        HStack(spacing: 9) {
            Image(systemName: state.isServiceOrderOutOfSync
                    ? Symbols.resolve("exclamationmark.triangle.fill", fallback: "exclamationmark.triangle")
                    : Symbols.resolve("checkmark.circle.fill", fallback: "checkmark.circle"))
                .font(.system(size: 12))
                .foregroundColor(state.isServiceOrderOutOfSync ? Theme.warningColor : Theme.successColor)
            Text(state.isServiceOrderOutOfSync
                    ? L.t("与系统当前顺序不一致，点「应用顺序」写入")
                    : L.t("与系统当前顺序一致"))
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
            Spacer(minLength: 8)
            if !state.settings.serviceOrder.isEmpty {
                SecondaryButton(title: L.t("放弃自定义顺序"), symbol: "arrow.uturn.backward") {
                    state.resetServiceOrder()
                }
            }
            PrimaryButton(title: state.isApplying ? L.t("正在写入…") : L.t("应用顺序"),
                          symbol: "square.and.arrow.down",
                          disabled: state.isApplying) {
                state.applyServiceOrder()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 拖到哪一行就把被拖的那项插到那一行的位置上。
///
/// 用 dropEntered 而不是等松手：拖过去的过程中顺序就跟着让位，松手时已经是最终位置，
/// 不用等一次写入才看到结果。让位改的是视图的本地草稿，落盘只在松手时发生一次。
private struct ServiceOrderDropDelegate: DropDelegate {
    let targetName: String
    @Binding var draggingName: String?
    let reorder: (String, String) -> Void
    let finish: () -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging = draggingName else { return }
        // 拖到自己身上什么都不做，否则会在原地反复插拔。
        guard dragging != targetName else { return }
        reorder(dragging, targetName)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // 拖拽的语义是「移动」，不是拷贝。不声明的话光标会显示成加号。
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        finish()
        return true
    }
}

/// 拖到列表空白处松手时的收尾：不挪位置，只把草稿提交、清掉拖动状态。
private struct FinishDraggingDelegate: DropDelegate {
    let finish: () -> Void

    func performDrop(info: DropInfo) -> Bool {
        finish()
        return true
    }
}

/// 权限没装好时，在概览页顶部给一条醒目的提示。
struct PermissionHintGroup: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        SectionGroup(title: L.t("需要授权"),
                     subtitle: L.t("修改 IP 和路由需要 root 权限，装一次免密授权之后就不会再弹密码框")) {
            Card {
                CardRow(icon: Symbols.resolve("lock.shield", fallback: "lock"),
                        iconTint: Theme.warningColor,
                        title: L.t("尚未安装 sudo 免密授权"),
                        subtitle: L.t("没有它的话，自动应用会因为权限不足而失败。装一次即可，之后开关机都不再需要密码。"),
                        titleAccessory: AnyView(TagChip(text: L.t("未完成"), tint: Theme.warningColor))) {
                    HStack(spacing: 8) {
                        SecondaryButton(title: L.t("重新检测"), symbol: "arrow.clockwise") {
                            state.refreshPrivilegeStatus()
                        }
                        PrimaryButton(title: state.isInstallingPrivilege ? L.t("等待授权…") : L.t("一键安装授权"),
                                      symbol: "lock.open",
                                      disabled: state.isInstallingPrivilege) {
                            state.installPrivilegeAuthorization()
                        }
                    }
                }
            }
        }
    }
}
