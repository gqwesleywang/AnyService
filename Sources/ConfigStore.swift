import Foundation

final class ConfigStore {
    static let shared = ConfigStore()

    private let fm = FileManager.default
    let appSupportDir: String
    let configFilePath: String
    private let legacyNotesPath: String
    private let lock = NSLock()
    private var cached: AppConfig

    private init() {
        let home = fm.homeDirectoryForCurrentUser.path
        self.appSupportDir = "\(home)/Library/Application Support/AnyService"
        self.configFilePath = "\(appSupportDir)/config.json"
        self.legacyNotesPath = "\(appSupportDir)/project_notes.json"
        self.cached = Self.loadFromDisk(
            configPath: configFilePath,
            legacyNotesPath: legacyNotesPath,
            fm: fm
        )
    }

    var config: AppConfig {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    func update(_ mutate: (inout AppConfig) -> Void) {
        lock.lock()
        var next = cached
        mutate(&next)
        cached = next
        lock.unlock()
        saveToDisk(next)
    }

    func setProjectOverride(id: String, override: ProjectOverride?) {
        update { cfg in
            if let ov = override, !ov.isEmpty {
                cfg.projectOverrides[id] = ov
            } else {
                cfg.projectOverrides.removeValue(forKey: id)
            }
        }
    }

    func setAgentOverride(label: String, override: AgentOverride?) {
        update { cfg in
            if let ov = override, !ov.isEmpty {
                cfg.agentOverrides[label] = ov
            } else {
                cfg.agentOverrides.removeValue(forKey: label)
            }
        }
    }

    func addProjectRoot(_ path: String) {
        let normalized = (path as NSString).expandingTildeInPath
        update { cfg in
            if !cfg.projectRoots.contains(normalized) {
                cfg.projectRoots.append(normalized)
            }
        }
    }

    func removeProjectRoot(_ path: String) {
        update { cfg in
            cfg.projectRoots.removeAll { $0 == path }
        }
    }

    private func saveToDisk(_ cfg: AppConfig) {
        do {
            try fm.createDirectory(atPath: appSupportDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(cfg)
            let tmpPath = configFilePath + ".tmp"
            try data.write(to: URL(fileURLWithPath: tmpPath), options: .atomic)
            if fm.fileExists(atPath: configFilePath) {
                _ = try? fm.replaceItemAt(
                    URL(fileURLWithPath: configFilePath),
                    withItemAt: URL(fileURLWithPath: tmpPath)
                )
            } else {
                try fm.moveItem(atPath: tmpPath, toPath: configFilePath)
            }
        } catch {
            // Silently ignore write failures in background sync
        }
    }

    private static func loadFromDisk(configPath: String, legacyNotesPath: String, fm: FileManager) -> AppConfig {
        if let data = fm.contents(atPath: configPath),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return decoded
        }

        var cfg = AppConfig.defaultConfig()
        // Migrate generic project_notes.json if present (no hardcoded project paths)
        if let data = fm.contents(atPath: legacyNotesPath),
           let notes = try? JSONDecoder().decode([String: String].self, from: data) {
            for (k, v) in notes where !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cfg.projectOverrides[k] = ProjectOverride(customName: v)
            }
        }
        return cfg
    }
}
