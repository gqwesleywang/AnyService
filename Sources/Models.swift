import Foundation

// MARK: - User Configuration (Persisted in ~/Library/Application Support/AnyService/config.json)

struct ProjectOverride: Codable, Equatable {
    var customName: String?
    var ports: [Int]?
    var startCommand: String?
    var url: String?
    var launchAgentLabel: String?
    var note: String?

    var isEmpty: Bool {
        let nameEmpty = (customName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let portsEmpty = (ports ?? []).isEmpty
        let cmdEmpty = (startCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let urlEmpty = (url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let laEmpty = (launchAgentLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let noteEmpty = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return nameEmpty && portsEmpty && cmdEmpty && urlEmpty && laEmpty && noteEmpty
    }
}

struct AgentOverride: Codable, Equatable {
    var customName: String?
    var note: String?

    var isEmpty: Bool {
        let nameEmpty = (customName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let noteEmpty = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return nameEmpty && noteEmpty
    }
}

struct AppConfig: Codable, Equatable {
    var projectRoots: [String]
    var projectOverrides: [String: ProjectOverride]
    var agentOverrides: [String: AgentOverride]
    var enableAIEngines: Bool
    var enableHermesCron: Bool

    static func defaultConfig() -> AppConfig {
        let defaultRoot = (FileManager.default.homeDirectoryForCurrentUser.path as NSString)
            .appendingPathComponent("Documents/Projects")
        return AppConfig(
            projectRoots: [defaultRoot],
            projectOverrides: [:],
            agentOverrides: [:],
            enableAIEngines: true,
            enableHermesCron: true
        )
    }
}

// MARK: - Runtime Overview Models

struct OverviewResponse: Codable {
    let ok: Bool
    let generatedAt: String?
    let projectsRoot: String?
    let summary: OverviewSummary?
    let projects: [ProjectItem]?
    let aiEngines: [AIEngineItem]?
    let hermes: HermesSection?
    let launchAgents: [LaunchAgentItem]?
    let error: String?
}

struct OverviewSummary: Codable {
    let projectsRunning: Int
    let projectsTotal: Int
    let aiReady: Int
    let aiTotal: Int
    let hermesEnabled: Int
    let hermesJobs: Int
    let agentsRunning: Int
    let agentsTotal: Int
}

struct ProcessInfoItem: Codable, Identifiable {
    let port: Int
    let pid: Int
    let command: String
    let etime: String
    let args: String?
    let cwd: String?

    var id: String { "\(port)-\(pid)" }
}

struct ProjectItem: Codable, Identifiable {
    let id: String
    let name: String
    let path: String
    let customName: String?
    let kind: String
    let running: Bool
    let ports: [Int]
    let processes: [ProcessInfoItem]
    let url: String
    let canStart: Bool
    let note: String
    let launchAgentLabel: String?
    let hasOverride: Bool

    var displayName: String {
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return name
    }

    var resolvedURL: URL? {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return URL(string: url)
    }
}

struct AIEngineItem: Codable, Identifiable {
    let name: String
    let port: Int
    let running: Bool
    let apiReady: Bool
    let pids: [Int]
    let models: [String]
    let detail: String

    var id: String { name }
}

struct HermesSection: Codable {
    let jobs: [HermesJobItem]
}

struct HermesJobItem: Codable, Identifiable {
    let profile: String
    let id: String
    let name: String
    let enabled: Bool
    let schedule: String
    let scheduleHuman: String
    let lastStatus: String
    let lastRun: String
    let nextRun: String
    let error: String
}

struct LaunchAgentItem: Codable, Identifiable {
    let label: String
    let plist: String
    let loaded: Bool
    let running: Bool
    let state: String
    let pid: Int?
    let lastExit: String
    let program: String
    let customName: String?
    let note: String?

    var id: String { label }

    var displayName: String {
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return label
    }
}

struct ActionResponse: Codable {
    let ok: Bool
    let message: String?
    let error: String?
}

struct LogResponse: Codable {
    let ok: Bool
    let logFile: String?
    let content: String?
    let error: String?
}
