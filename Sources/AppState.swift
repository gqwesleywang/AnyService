import AppKit
import ServiceManagement
import SwiftUI

struct ToastMessage: Equatable {
    let text: String
    let isError: Bool
}

@MainActor
final class AppState: ObservableObject {
    @Published var overview: OverviewResponse?
    @Published var isOffline = false
    @Published var lastError: String?
    @Published var isRefreshing = false
    @Published var busyKeys: Set<String> = []
    @Published var toast: ToastMessage?

    @Published var autoRefresh: Bool {
        didSet {
            UserDefaults.standard.set(autoRefresh, forKey: "anyservice.autoRefresh")
            restartTimer()
        }
    }

    @Published var showCountInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showCountInMenuBar, forKey: "anyservice.showCount")
        }
    }

    @Published var launchAtLogin: Bool = false

    @Published var ignoredProjectIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(ignoredProjectIDs).sorted(), forKey: "anyservice.ignoredProjects")
        }
    }

    private var timer: Timer?
    private var toastTask: Task<Void, Never>?

    init() {
        if UserDefaults.standard.object(forKey: "anyservice.autoRefresh") == nil {
            self.autoRefresh = true
        } else {
            self.autoRefresh = UserDefaults.standard.bool(forKey: "anyservice.autoRefresh")
        }

        if UserDefaults.standard.object(forKey: "anyservice.showCount") == nil {
            self.showCountInMenuBar = true
        } else {
            self.showCountInMenuBar = UserDefaults.standard.bool(forKey: "anyservice.showCount")
        }

        let savedIgnored = UserDefaults.standard.stringArray(forKey: "anyservice.ignoredProjects") ?? []
        self.ignoredProjectIDs = Set(savedIgnored)

        if #available(macOS 13.0, *) {
            self.launchAtLogin = SMAppService.mainApp.status == .enabled
        }

        Task { await refresh() }
        restartTimer()
    }

    var projects: [ProjectItem] { overview?.projects ?? [] }
    var visibleProjects: [ProjectItem] { projects.filter { !ignoredProjectIDs.contains($0.id) } }
    var ignoredProjects: [ProjectItem] { projects.filter { ignoredProjectIDs.contains($0.id) } }
    var aiEngines: [AIEngineItem] { overview?.aiEngines ?? [] }
    var hermesJobs: [HermesJobItem] { overview?.hermes?.jobs ?? [] }
    var launchAgents: [LaunchAgentItem] { overview?.launchAgents ?? [] }
    var summary: OverviewSummary? { overview?.summary }

    var showAISection: Bool { ConfigStore.shared.config.enableAIEngines }
    var showHermesSection: Bool { ConfigStore.shared.config.enableHermesCron && !hermesJobs.isEmpty }

    var menuBarCountText: String {
        guard showCountInMenuBar, overview != nil else {
            return ""
        }
        return "\(visibleProjects.filter(\.running).count)"
    }

    func ignoreProject(_ project: ProjectItem) {
        ignoredProjectIDs.insert(project.id)
        showToast("已忽略「\(project.displayName)」，可在下方「已忽略」中恢复", isError: false)
    }

    func restoreProject(_ project: ProjectItem) {
        ignoredProjectIDs.remove(project.id)
        showToast("已恢复显示「\(project.displayName)」", isError: false)
    }

    func restoreAllIgnoredProjects() {
        ignoredProjectIDs.removeAll()
        showToast("已恢复全部已忽略项目", isError: false)
    }

    func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard autoRefresh else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh(silent: true)
            }
        }
    }

    func refresh(silent: Bool = false) async {
        if isRefreshing { return }
        if !silent { isRefreshing = true }
        defer { if !silent { isRefreshing = false } }

        let data = await LocalControlEngine.shared.getOverview()
        self.overview = data
        self.isOffline = !data.ok
        self.lastError = data.error
    }

    func runProjectAction(id: String, action: String) {
        let key = "proj:\(id)"
        guard !busyKeys.contains(key) else { return }
        busyKeys.insert(key)

        Task {
            defer { busyKeys.remove(key) }
            let res = await LocalControlEngine.shared.projectAction(id: id, action: action)
            showToast(res.message ?? res.error ?? (res.ok ? "操作完成" : "操作失败"), isError: !res.ok)
            if res.ok {
                try? await Task.sleep(nanoseconds: 550_000_000)
                await refresh(silent: true)
            }
        }
    }

    func runServiceAction(label: String, action: String) {
        let key = "svc:\(label)"
        guard !busyKeys.contains(key) else { return }
        busyKeys.insert(key)

        Task {
            defer { busyKeys.remove(key) }
            let res = await LocalControlEngine.shared.serviceAction(label: label, action: action)
            showToast(res.message ?? res.error ?? (res.ok ? "操作完成" : "操作失败"), isError: !res.ok)
            if res.ok {
                try? await Task.sleep(nanoseconds: 650_000_000)
                await refresh(silent: true)
            }
        }
    }

    func openLogs(for project: ProjectItem) {
        LogWindowController.shared.showLogs(for: project.id, displayName: project.displayName)
    }

    func openProjectEditor(for project: ProjectItem) {
        UtilityWindowController.shared.showProjectEditor(for: project, state: self)
    }

    func openAgentEditor(for agent: LaunchAgentItem) {
        UtilityWindowController.shared.showAgentEditor(for: agent, state: self)
    }

    func openSettings() {
        UtilityWindowController.shared.showSettings(state: self)
    }

    func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func toggleLaunchAtLogin() {
        guard #available(macOS 13.0, *) else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.unregister()
                launchAtLogin = false
                showToast("已关闭开机自启", isError: false)
            } else {
                try SMAppService.mainApp.register()
                launchAtLogin = true
                showToast("已开启开机自启", isError: false)
            }
        } catch {
            showToast("设置开机自启失败：\(error.localizedDescription)", isError: true)
        }
    }

    func showToast(_ text: String, isError: Bool) {
        toast = ToastMessage(text: text, isError: isError)
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }
}
