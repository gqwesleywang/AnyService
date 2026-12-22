import SwiftUI

struct MenuBarView: View {
    @ObservedObject var state: AppState

    @State private var expandProjects = true
    @State private var expandAI = true
    @State private var expandHermes = false
    @State private var expandAgents = false
    @State private var expandIgnored = false
    @State private var expandedAIModelNames: Set<String> = []
    @State private var confirmStopKey: String?

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if let toast = state.toast {
                toastBanner(toast)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    kpiStrip
                    projectsSection
                    if state.showAISection {
                        aiSection
                    }
                    if state.showHermesSection {
                        hermesSection
                    }
                    agentsSection
                }
                .padding(12)
            }
            .frame(maxHeight: 540)

            Divider()
            footerBar
        }
        .frame(width: 428)
        .onAppear {
            Task { await state.refresh(silent: true) }
        }
    }

    // MARK: - Header & Banners

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .foregroundStyle(Color.accentColor)
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 1) {
                Text("AnyService")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(state.overview?.generatedAt.map { "本地直采 · \($0.suffix(8))" } ?? "正在扫描本机…")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                state.openSettings()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5))
            }
            .buttonStyle(.borderless)
            .help("偏好设置")

            Button {
                Task { await state.refresh() }
            } label: {
                if state.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13))
                }
            }
            .buttonStyle(.borderless)
            .help("立即刷新")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 6) {
            Image(systemName: toast.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? .red : .green)
                .font(.system(size: 11.5))
            Text(toast.text)
                .font(.system(size: 11.5))
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background((toast.isError ? Color.red : Color.green).opacity(0.12))
    }

    // MARK: - KPI Strip

    private var kpiStrip: some View {
        HStack(spacing: 6) {
            kpiPill(title: "项目", value: "\(state.visibleProjects.filter(\.running).count)/\(state.visibleProjects.count)", active: state.visibleProjects.contains(where: \.running))
            if state.showAISection {
                kpiPill(title: "AI", value: "\(state.summary?.aiReady ?? 0)/\(state.summary?.aiTotal ?? 0)", active: (state.summary?.aiReady ?? 0) > 0)
            }
            if state.showHermesSection {
                kpiPill(title: "Cron", value: "\(state.summary?.hermesEnabled ?? 0)/\(state.summary?.hermesJobs ?? 0)", active: (state.summary?.hermesEnabled ?? 0) > 0)
            }
            kpiPill(title: "Agents", value: "\(state.summary?.agentsRunning ?? 0)/\(state.summary?.agentsTotal ?? 0)", active: (state.summary?.agentsRunning ?? 0) > 0)
        }
    }

    private func kpiPill(title: String, value: String, active: Bool) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - Section Header

    private func sectionHeader(title: String, badge: String, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                expanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text(badge)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - ① Projects

    private var projectsSection: some View {
        let visible = state.visibleProjects
        let ignored = state.ignoredProjects
        let visibleRunning = visible.filter(\.running).count
        let badgeText = ignored.isEmpty
            ? "\(visibleRunning) 运行中"
            : "\(visibleRunning) 运行中 · 忽略 \(ignored.count)"

        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader(
                title: "项目进程",
                badge: badgeText,
                expanded: $expandProjects
            )

            if expandProjects {
                if visible.isEmpty {
                    emptyRow(ignored.isEmpty ? "未发现项目（可在偏好设置中添加目录）" : "全部项目均已忽略")
                } else {
                    VStack(spacing: 4) {
                        ForEach(visible) { project in
                            projectRow(project)
                        }
                    }
                }

                if !ignored.isEmpty {
                    ignoredProjectsBar(ignored)
                }
            }
        }
    }

    private func ignoredProjectsBar(_ ignored: [ProjectItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        expandIgnored.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: expandIgnored ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text("已忽略 (\(ignored.count))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if expandIgnored {
                    Button("全部恢复") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            state.restoreAllIgnoredProjects()
                            expandIgnored = false
                        }
                    }
                    .font(.system(size: 10))
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            if expandIgnored {
                VStack(spacing: 3) {
                    ForEach(ignored) { project in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(project.running ? Color.green.opacity(0.6) : Color.secondary.opacity(0.25))
                                .frame(width: 6, height: 6)
                            Text(project.displayName)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let p = project.ports.first {
                                Text(":\(p)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary.opacity(0.75))
                            }
                            Spacer()
                            iconAction("eye", help: "恢复显示", tint: .accentColor) {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    state.restoreProject(project)
                                }
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.02))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private func projectRow(_ project: ProjectItem) -> some View {
        let busy = state.busyKeys.contains("proj:\(project.id)")
        let stopKey = "proj-stop:\(project.id)"
        let confirmingStop = confirmStopKey == stopKey
        let hasRemark = !(project.customName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let subtitle: String = {
            var parts: [String] = []
            if hasRemark { parts.append(project.name) }
            if let first = project.processes.first {
                parts.append(":\(first.port) · \(first.etime)")
            } else if let p = project.ports.first {
                parts.append(":\(p)")
            } else {
                parts.append(project.kind)
            }
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 8) {
            Circle()
                .fill(project.running ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 1) {
                Text(project.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(project.note)

            Spacer(minLength: 4)

            if busy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 24)
            } else if confirmingStop {
                HStack(spacing: 4) {
                    Button("杀掉") {
                        confirmStopKey = nil
                        state.runProjectAction(id: project.id, action: "stop")
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)

                    Button("取消") {
                        confirmStopKey = nil
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else {
                HStack(spacing: 4) {
                    if let url = project.resolvedURL {
                        iconAction("globe", help: "打开主页", tint: project.running ? .accentColor : .secondary) {
                            state.openURL(url)
                        }
                    }
                    if project.canStart && !project.running {
                        iconAction("play.fill", help: "启动", tint: .green) {
                            state.runProjectAction(id: project.id, action: "start")
                        }
                    }
                    if project.canStart && project.running {
                        iconAction("arrow.clockwise", help: "重启", tint: .primary) {
                            state.runProjectAction(id: project.id, action: "restart")
                        }
                    }
                    if project.running {
                        iconAction("stop.fill", help: "杀进程", tint: .red) {
                            confirmStopKey = stopKey
                        }
                    }
                    iconAction("doc.text", help: "查看日志", tint: .secondary) {
                        state.openLogs(for: project)
                    }
                    iconAction("pencil", help: "编辑备注/端口/命令", tint: project.hasOverride ? .accentColor : .secondary) {
                        state.openProjectEditor(for: project)
                    }
                    iconAction("eye.slash", help: "忽略此项目", tint: .secondary) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            state.ignoreProject(project)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(project.running ? 0.055 : 0.025))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - ② AI Engines

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(
                title: "本地 AI 引擎",
                badge: "\(state.summary?.aiReady ?? 0)/\(state.summary?.aiTotal ?? 0) 就绪",
                expanded: $expandAI
            )

            if expandAI {
                HStack(spacing: 8) {
                    ForEach(state.aiEngines) { engine in
                        aiCard(engine)
                    }
                }
                if state.aiEngines.isEmpty {
                    emptyRow("未检测到 AI 引擎")
                }

                ForEach(state.aiEngines.filter { expandedAIModelNames.contains($0.name) && !$0.models.isEmpty }) { engine in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(engine.name) 在线模型（\(engine.models.count)）")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(engine.models.joined(separator: "  ·  "))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.85))
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    private func aiCard(_ engine: AIEngineItem) -> some View {
        let dotColor: Color = engine.apiReady ? .green : (engine.running ? .orange : .secondary.opacity(0.35))
        let isExpanded = expandedAIModelNames.contains(engine.name)

        return Button {
            guard !engine.models.isEmpty else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                if isExpanded {
                    expandedAIModelNames.remove(engine.name)
                } else {
                    expandedAIModelNames.insert(engine.name)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(dotColor).frame(width: 6.5, height: 6.5)
                    Text(engine.name)
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Text(":\(engine.port)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text(engine.apiReady ? "\(engine.models.count) 个模型在线" : (engine.running ? "进程在 · API 未通" : "未运行"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(isExpanded ? 0.09 : 0.045))
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(engine.models.isEmpty ? engine.detail : "点击展开/收起模型列表")
    }

    // MARK: - ③ Hermes Cron

    private var hermesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(
                title: "Hermes 定时任务",
                badge: "\(state.summary?.hermesEnabled ?? 0)/\(state.summary?.hermesJobs ?? 0) 启用",
                expanded: $expandHermes
            )

            if expandHermes {
                VStack(spacing: 4) {
                    ForEach(state.hermesJobs) { job in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(job.enabled ? Color.green : Color.secondary.opacity(0.35))
                                .frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(job.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Text("\(job.profile) · \(job.scheduleHuman)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(job.lastStatus)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(statusColor(job.lastStatus))
                                Text(job.lastRun)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    // MARK: - ④ LaunchAgents

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(
                title: "LaunchAgents",
                badge: "\(state.summary?.agentsRunning ?? 0)/\(state.summary?.agentsTotal ?? 0) 运行中",
                expanded: $expandAgents
            )

            if expandAgents {
                if state.launchAgents.isEmpty {
                    emptyRow("~/Library/LaunchAgents 为空")
                } else {
                    VStack(spacing: 4) {
                        ForEach(state.launchAgents) { agent in
                            agentRow(agent)
                        }
                    }
                }
            }
        }
    }

    private func agentRow(_ agent: LaunchAgentItem) -> some View {
        let busy = state.busyKeys.contains("svc:\(agent.label)")
        let stopKey = "svc-stop:\(agent.label)"
        let confirmingStop = confirmStopKey == stopKey
        let dotColor: Color = agent.running ? .green : (agent.loaded ? .orange : .secondary.opacity(0.35))
        let hasRemark = !(agent.customName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            Circle().fill(dotColor).frame(width: 6.5, height: 6.5)

            VStack(alignment: .leading, spacing: 1) {
                Text(agent.displayName)
                    .font(.system(size: 11, weight: .medium, design: hasRemark ? .default : .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(hasRemark
                     ? "\(agent.label) · \(agent.pid.map { "PID \($0)" } ?? agent.state)"
                     : (agent.pid.map { "\(agent.state) · PID \($0)" } ?? agent.state))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(agent.note ?? agent.program)

            Spacer(minLength: 4)

            if busy {
                ProgressView().controlSize(.small).frame(width: 24)
            } else if confirmingStop {
                HStack(spacing: 4) {
                    Button("停止") {
                        confirmStopKey = nil
                        state.runServiceAction(label: agent.label, action: "stop")
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)

                    Button("取消") {
                        confirmStopKey = nil
                    }
                    .font(.system(size: 10))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else {
                HStack(spacing: 4) {
                    iconAction("arrow.clockwise", help: "重启服务", tint: .primary) {
                        state.runServiceAction(label: agent.label, action: "kickstart")
                    }
                    if agent.loaded {
                        iconAction("stop.fill", help: "停止服务", tint: .red) {
                            confirmStopKey = stopKey
                        }
                    }
                    iconAction("pencil", help: "编辑备注", tint: hasRemark ? .accentColor : .secondary) {
                        state.openAgentEditor(for: agent)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(agent.running ? 0.045 : 0.025))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button("偏好设置…") {
                    state.openSettings()
                }
                Divider()
                Toggle("每 10 秒自动刷新", isOn: $state.autoRefresh)
                Toggle("顶栏显示运行数", isOn: $state.showCountInMenuBar)
                Divider()
                Button {
                    state.toggleLaunchAtLogin()
                } label: {
                    Label(
                        state.launchAtLogin ? "关闭开机自启" : "开启开机自启",
                        systemImage: state.launchAtLogin ? "checkmark.circle.fill" : "circle"
                    )
                }
                if !state.ignoredProjects.isEmpty {
                    Divider()
                    Button("恢复所有已忽略项目 (\(state.ignoredProjects.count))") {
                        state.restoreAllIgnoredProjects()
                    }
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("设置")

            Text(state.autoRefresh ? "自动刷新中" : "手动刷新")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11.5))
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Helpers

    private func iconAction(_ systemName: String, help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .frame(width: 21, height: 21)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
    }

    private func statusColor(_ status: String) -> Color {
        switch status.lowercased() {
        case "ok", "success": return .green
        case "error", "failed": return .red
        default: return .secondary
        }
    }
}
