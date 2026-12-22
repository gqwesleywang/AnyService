import AppKit
import SwiftUI

// MARK: - Project Editor

struct ProjectEditorView: View {
    let project: ProjectItem
    let onSave: (ProjectOverride?) -> Void
    let onCancel: () -> Void

    @State private var customName: String = ""
    @State private var portsText: String = ""
    @State private var startCommand: String = ""
    @State private var urlText: String = ""
    @State private var launchAgentLabel: String = ""
    @State private var noteText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("编辑项目 · \(project.name)")
                    .font(.headline)
                Text(project.path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Divider()

            Form {
                TextField("备注名称", text: $customName, prompt: Text("留空显示目录名 \(project.name)"))
                TextField("目标端口", text: $portsText, prompt: Text("如 3000 或 3000, 3001"))
                TextField("启动命令", text: $startCommand, prompt: Text("留空自动推断（如 npm run dev -- -p 3000）"))
                TextField("主页 URL", text: $urlText, prompt: Text("留空自动使用 localhost:端口"))
                TextField("关联 LaunchAgent", text: $launchAgentLabel, prompt: Text("可选，如 com.example.service"))
                TextField("简短说明", text: $noteText, prompt: Text("可选备注"))
            }
            .formStyle(.grouped)

            HStack {
                if project.hasOverride {
                    Button("恢复自动识别", role: .destructive) {
                        onSave(nil)
                    }
                    .controlSize(.small)
                }
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    let parsedPorts = portsText
                        .split(whereSeparator: { $0 == "," || $0 == "，" || $0.isWhitespace })
                        .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                        .filter { $0 > 0 && $0 <= 65535 }

                    let ov = ProjectOverride(
                        customName: trimmedOrNil(customName),
                        ports: parsedPorts.isEmpty ? nil : parsedPorts,
                        startCommand: trimmedOrNil(startCommand),
                        url: trimmedOrNil(urlText),
                        launchAgentLabel: trimmedOrNil(launchAgentLabel),
                        note: trimmedOrNil(noteText)
                    )
                    onSave(ov.isEmpty ? nil : ov)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 460)
        .onAppear {
            let ov = ConfigStore.shared.config.projectOverrides[project.id]
            customName = ov?.customName ?? ""
            if let p = ov?.ports, !p.isEmpty {
                portsText = p.map(String.init).joined(separator: ", ")
            }
            startCommand = ov?.startCommand ?? ""
            urlText = ov?.url ?? ""
            launchAgentLabel = ov?.launchAgentLabel ?? ""
            noteText = ov?.note ?? ""
        }
    }

    private func trimmedOrNil(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: - LaunchAgent Editor

struct AgentEditorView: View {
    let agent: LaunchAgentItem
    let onSave: (AgentOverride?) -> Void
    let onCancel: () -> Void

    @State private var customName: String = ""
    @State private var noteText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("编辑 LaunchAgent 备注")
                    .font(.headline)
                Text(agent.label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Divider()

            Form {
                TextField("备注名称", text: $customName, prompt: Text("如：本地代理 / 定时同步脚本"))
                TextField("简短说明", text: $noteText, prompt: Text("可选"))
            }
            .formStyle(.grouped)

            HStack {
                if (agent.customName ?? "").isEmpty == false || (agent.note ?? "").isEmpty == false {
                    Button("清除备注", role: .destructive) {
                        onSave(nil)
                    }
                    .controlSize(.small)
                }
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    let ov = AgentOverride(
                        customName: trimmedOrNil(customName),
                        note: trimmedOrNil(noteText)
                    )
                    onSave(ov.isEmpty ? nil : ov)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 420)
        .onAppear {
            let ov = ConfigStore.shared.config.agentOverrides[agent.label]
            customName = ov?.customName ?? ""
            noteText = ov?.note ?? ""
        }
    }

    private func trimmedOrNil(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: - Settings Window

struct SettingsWindowView: View {
    @ObservedObject var state: AppState
    @State private var roots: [String] = []
    @State private var enableAI: Bool = true
    @State private var enableHermes: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("AnyService 偏好设置")
                .font(.headline)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("项目扫描目录")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button {
                        pickFolder()
                    } label: {
                        Label("添加目录", systemImage: "folder.badge.plus")
                    }
                    .controlSize(.small)
                }

                if roots.isEmpty {
                    Text("尚未添加目录，点击右上角「添加目录」开始扫描。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(8)
                } else {
                    VStack(spacing: 4) {
                        ForEach(roots, id: \.self) { root in
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 11.5))
                                Text(root)
                                    .font(.system(size: 11, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    ConfigStore.shared.removeProjectRoot(root)
                                    syncFromStore()
                                    Task { await state.refresh() }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.red)
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .help("移除此扫描目录")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Toggle("每 10 秒自动刷新", isOn: $state.autoRefresh)
                Toggle("在顶栏显示运行中项目数", isOn: $state.showCountInMenuBar)
                Toggle("探测本地 AI 引擎（oMLX / LM Studio）", isOn: $enableAI)
                    .onChange(of: enableAI) { val in
                        ConfigStore.shared.update { $0.enableAIEngines = val }
                        Task { await state.refresh(silent: true) }
                    }
                Toggle("探测 Hermes 定时任务（~/.hermes）", isOn: $enableHermes)
                    .onChange(of: enableHermes) { val in
                        ConfigStore.shared.update { $0.enableHermesCron = val }
                        Task { await state.refresh(silent: true) }
                    }
                Toggle(
                    "登录时自动启动 AnyService",
                    isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { _ in state.toggleLaunchAtLogin() }
                    )
                )
            }
            .font(.system(size: 12))

            Divider()

            HStack {
                Button {
                    let url = URL(fileURLWithPath: ConfigStore.shared.appSupportDir)
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("打开配置目录", systemImage: "folder")
                }
                .controlSize(.small)

                Spacer()

                Text("config.json 本地存储")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 480)
        .onAppear {
            syncFromStore()
        }
    }

    private func syncFromStore() {
        let cfg = ConfigStore.shared.config
        roots = cfg.projectRoots
        enableAI = cfg.enableAIEngines
        enableHermes = cfg.enableHermesCron
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "添加目录"
        if panel.runModal() == .OK, let url = panel.url {
            ConfigStore.shared.addProjectRoot(url.path)
            syncFromStore()
            Task { await state.refresh() }
        }
    }
}

// MARK: - Window Controller

@MainActor
final class UtilityWindowController {
    static let shared = UtilityWindowController()
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?

    func showProjectEditor(for project: ProjectItem, state: AppState) {
        let view = ProjectEditorView(
            project: project,
            onSave: { [weak self] ov in
                ConfigStore.shared.setProjectOverride(id: project.id, override: ov)
                self?.editorWindow?.close()
                state.showToast(ov == nil ? "已恢复「\(project.name)」自动识别" : "已保存「\(project.name)」配置", isError: false)
                Task { await state.refresh() }
            },
            onCancel: { [weak self] in
                self?.editorWindow?.close()
            }
        )
        presentEditor(title: "编辑项目 · \(project.name)", rootView: view, size: NSSize(width: 460, height: 390))
    }

    func showAgentEditor(for agent: LaunchAgentItem, state: AppState) {
        let view = AgentEditorView(
            agent: agent,
            onSave: { [weak self] ov in
                ConfigStore.shared.setAgentOverride(label: agent.label, override: ov)
                self?.editorWindow?.close()
                state.showToast(ov == nil ? "已清除 \(agent.label) 备注" : "已保存 \(agent.label) 备注", isError: false)
                Task { await state.refresh() }
            },
            onCancel: { [weak self] in
                self?.editorWindow?.close()
            }
        )
        presentEditor(title: "编辑 LaunchAgent 备注", rootView: view, size: NSSize(width: 420, height: 240))
    }

    func showSettings(state: AppState) {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "AnyService 偏好设置"
        win.contentView = NSHostingView(rootView: SettingsWindowView(state: state))
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = win
    }

    private func presentEditor<Content: View>(title: String, rootView: Content, size: NSSize) {
        editorWindow?.close()
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.contentView = NSHostingView(rootView: rootView)
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.editorWindow = win
    }
}
