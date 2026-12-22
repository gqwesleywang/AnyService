import Foundation

final class LocalControlEngine {
    static let shared = LocalControlEngine()

    private let fm = FileManager.default
    private let homeDir: String
    private let logDir: String
    private let launchAgentsDir: String

    private let httpSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.5
        cfg.timeoutIntervalForResource = 2.0
        return URLSession(configuration: cfg)
    }()

    private init() {
        self.homeDir = fm.homeDirectoryForCurrentUser.path
        self.launchAgentsDir = "\(homeDir)/Library/LaunchAgents"
        self.logDir = "\(ConfigStore.shared.appSupportDir)/logs"
    }

    // MARK: - Public API

    func getOverview() async -> OverviewResponse {
        await Task.detached(priority: .userInitiated) { [self] in
            let cfg = ConfigStore.shared.config
            let byPort = self.listeningPorts()
            let launchAgents = self.checkLaunchAgents(config: cfg)
            let discovered = self.discoverProjects(config: cfg, launchAgents: launchAgents)

            var projects: [ProjectItem] = discovered.map { proj in
                let ov = cfg.projectOverrides[proj.id]
                let procs = self.matchProcesses(for: proj, byPort: byPort)

                let resolvedUrl: String
                if let customUrl = nonEmptyOrNil(ov?.url) {
                    resolvedUrl = customUrl
                } else if let livePort = procs.first?.port {
                    resolvedUrl = self.makeLocalURL(port: livePort)
                } else {
                    resolvedUrl = proj.url
                }

                let mergedPorts = procs.isEmpty
                    ? proj.ports
                    : Array(Set(procs.map(\.port) + proj.ports)).sorted()

                let displayNote: String
                if let customNote = nonEmptyOrNil(ov?.note) {
                    displayNote = customNote
                } else {
                    displayNote = proj.note
                }

                return ProjectItem(
                    id: proj.id,
                    name: proj.name,
                    path: proj.path,
                    customName: ov?.customName,
                    kind: proj.kind,
                    running: !procs.isEmpty,
                    ports: mergedPorts,
                    processes: procs,
                    url: resolvedUrl,
                    canStart: proj.canStart,
                    note: displayNote,
                    launchAgentLabel: proj.launchAgentLabel,
                    hasOverride: ov != nil && !(ov?.isEmpty ?? true)
                )
            }

            projects.sort { a, b in
                if a.running != b.running { return a.running && !b.running }
                let ea = a.processes.map { Self.parseEtimeSeconds($0.etime) }.min() ?? .infinity
                let eb = b.processes.map { Self.parseEtimeSeconds($0.etime) }.min() ?? .infinity
                if ea != eb { return ea < eb }
                return a.displayName.lowercased() < b.displayName.lowercased()
            }

            let aiEngines = cfg.enableAIEngines ? self.checkAIEngines(byPort: byPort) : []
            let hermesJobs = cfg.enableHermesCron ? self.checkHermesCron() : []

            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"

            let summary = OverviewSummary(
                projectsRunning: projects.filter(\.running).count,
                projectsTotal: projects.count,
                aiReady: aiEngines.filter(\.apiReady).count,
                aiTotal: aiEngines.count,
                hermesEnabled: hermesJobs.filter(\.enabled).count,
                hermesJobs: hermesJobs.count,
                agentsRunning: launchAgents.filter(\.running).count,
                agentsTotal: launchAgents.count
            )

            return OverviewResponse(
                ok: true,
                generatedAt: fmt.string(from: Date()),
                projectsRoot: cfg.projectRoots.joined(separator: ", "),
                summary: summary,
                projects: projects,
                aiEngines: aiEngines,
                hermes: HermesSection(jobs: hermesJobs),
                launchAgents: launchAgents,
                error: nil
            )
        }.value
    }

    func projectAction(id: String, action: String) async -> ActionResponse {
        await Task.detached(priority: .userInitiated) { [self] in
            guard ["start", "stop", "restart"].contains(action) else {
                return ActionResponse(ok: false, message: nil, error: "不支持的操作：\(action)")
            }

            let config = ConfigStore.shared.config
            let ov = config.projectOverrides[id]
            let launchAgents = self.checkLaunchAgents(config: config)
            let discovered = Dictionary(uniqueKeysWithValues: self.discoverProjects(config: config, launchAgents: launchAgents).map { ($0.id, $0) })
            guard let proj = discovered[id] else {
                return ActionResponse(ok: false, message: nil, error: "未找到项目：\(id)")
            }

            // If user bound OR auto-detected a LaunchAgent managing this project, use launchctl cleanly
            if let label = proj.launchAgentLabel {
                let plist = "\(self.launchAgentsDir)/\(label).plist"
                if self.fm.fileExists(atPath: plist) || self.isAgentLoaded(label) {
                    return self.launchAgentProjectAction(id: id, label: label, plist: plist, action: action)
                }
            }

            let byPort = self.listeningPorts()
            let matched = self.matchProcesses(for: proj, byPort: byPort)
            let sortedPids = Array(Set(matched.map(\.pid))).sorted()

            if (action == "stop" || action == "restart") && !sortedPids.isEmpty {
                self.stopPids(sortedPids, waitPorts: action == "restart" ? Array(Set(matched.map(\.port) + proj.ports)) : nil)
                if action == "stop" {
                    let pidText = sortedPids.map(String.init).joined(separator: ", ")
                    return ActionResponse(ok: true, message: "已停止 \(id)（PID: \(pidText)）", error: nil)
                }
            }

            if action == "stop" {
                return ActionResponse(ok: true, message: "\(id) 当前未运行", error: nil)
            }

            guard let cmd = proj.startCommand, let first = cmd.first else {
                return ActionResponse(ok: false, message: nil, error: "\(id) 未配置启动命令，请点击编辑图标添加")
            }

            let env = self.buildEnv()
            let executablePath: String
            let arguments: [String]

            if let customCmd = nonEmptyOrNil(ov?.startCommand),
               customCmd.contains(" ") || customCmd.contains("&&") || customCmd.contains("|") {
                executablePath = "/bin/zsh"
                arguments = ["-lc", customCmd]
            } else {
                guard let exe = self.which(first, pathEnv: env["PATH"] ?? "") else {
                    return ActionResponse(ok: false, message: nil, error: "找不到可执行文件：\(first)")
                }
                executablePath = exe
                arguments = Array(cmd.dropFirst())
            }

            try? self.fm.createDirectory(atPath: self.logDir, withIntermediateDirectories: true)
            let logPath = "\(self.logDir)/\(id).log"
            let logURL = URL(fileURLWithPath: logPath)
            if !self.fm.fileExists(atPath: logPath) {
                self.fm.createFile(atPath: logPath, contents: nil)
            }

            guard let fh = try? FileHandle(forWritingTo: logURL) else {
                return ActionResponse(ok: false, message: nil, error: "无法写入日志文件")
            }
            defer { try? fh.close() }
            fh.seekToEndOfFile()
            let stamp = ISO8601DateFormatter().string(from: Date())
            if let header = "\n=== [\(stamp)] \(action): cwd=\(proj.startCwd) cmd=\(executablePath) \(arguments.joined(separator: " ")) ===\n".data(using: .utf8) {
                fh.write(header)
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executablePath)
            proc.arguments = arguments
            proc.currentDirectoryURL = URL(fileURLWithPath: proj.startCwd)
            proc.environment = env
            proc.standardOutput = fh
            proc.standardError = fh
            proc.standardInput = FileHandle.nullDevice

            do {
                try proc.run()
            } catch {
                return ActionResponse(ok: false, message: nil, error: "启动 \(id) 失败：\(error.localizedDescription)")
            }

            // Poll up to ~4s using port + args + cwd matching
            for _ in 0..<16 {
                if !proc.isRunning {
                    if proc.terminationStatus != 0 {
                        let tail = self.readTail(path: logPath, maxLines: 5)
                        return ActionResponse(ok: false, message: nil, error: "\(id) 启动失败（退出码 \(proc.terminationStatus)）：\(tail)")
                    }
                    // Process exited 0 (e.g., start.sh used nohup &), check once more if listener is up
                    let curPorts = self.listeningPorts()
                    if let ready = self.matchProcesses(for: proj, byPort: curPorts).first {
                        let verb = action == "restart" ? "重启" : "启动"
                        return ActionResponse(ok: true, message: "已\(verb) \(id)（:\(ready.port) 已就绪）", error: nil)
                    }
                    break
                }
                let curPorts = self.listeningPorts()
                if let ready = self.matchProcesses(for: proj, byPort: curPorts).first {
                    let verb = action == "restart" ? "重启" : "启动"
                    return ActionResponse(ok: true, message: "已\(verb) \(id)（:\(ready.port) 已就绪）", error: nil)
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            return ActionResponse(ok: true, message: "已发送 \(action) 指令给 \(id)（PID \(proc.processIdentifier)）", error: nil)
        }.value
    }

    func serviceAction(label: String, action: String) async -> ActionResponse {
        await Task.detached(priority: .userInitiated) { [self] in
            let uid = getuid()
            let target = "gui/\(uid)/\(label)"
            let plistPath = "\(self.launchAgentsDir)/\(label).plist"

            if action == "kickstart" {
                var (rc, out, err) = self.run(["/bin/launchctl", "kickstart", "-k", target], timeout: 10)
                if rc != 0 && self.fm.fileExists(atPath: plistPath) {
                    (rc, out, err) = self.run(["/bin/launchctl", "bootstrap", "gui/\(uid)", plistPath], timeout: 10)
                }
                if rc == 0 {
                    return ActionResponse(ok: true, message: "已重启 \(label)", error: nil)
                }
                return ActionResponse(ok: false, message: nil, error: (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines))
            } else if action == "stop" {
                let (rc, out, err) = self.run(["/bin/launchctl", "kill", "SIGTERM", target], timeout: 10)
                if rc == 0 {
                    return ActionResponse(ok: true, message: "已停止 \(label)", error: nil)
                }
                return ActionResponse(ok: false, message: nil, error: (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return ActionResponse(ok: false, message: nil, error: "不支持的操作：\(action)")
        }.value
    }

    func readProjectLogs(projectId: String, lines: Int = 150) async -> LogResponse {
        await Task.detached(priority: .userInitiated) { [self] in
            let config = ConfigStore.shared.config
            var cands: [String] = ["\(self.logDir)/\(projectId).log"]

            if let proj = self.discoverProjects(config: config, launchAgents: []).first(where: { $0.id == projectId }) {
                for dir in Array(Set(["\(proj.startCwd)/logs", "\(proj.path)/logs"])) {
                    if let files = try? self.fm.contentsOfDirectory(atPath: dir) {
                        for f in files.sorted() where f.hasSuffix(".log") {
                            cands.append("\(dir)/\(f)")
                        }
                    }
                }
            }

            for fp in cands where self.fm.fileExists(atPath: fp) {
                let content = self.readTail(path: fp, maxLines: min(max(lines, 1), 500))
                return LogResponse(ok: true, logFile: fp, content: content.isEmpty ? "（日志为空）" : content, error: nil)
            }
            return LogResponse(ok: true, logFile: cands.first, content: "暂无日志文件（通过 AnyService 启动后将自动记录）", error: nil)
        }.value
    }

    // MARK: - Process Matching (Port + args + cwd)

    private func matchProcesses(for proj: ProjectConfig, byPort: [Int: [ProcessInfoItem]]) -> [ProcessInfoItem] {
        var matched: [ProcessInfoItem] = []
        var seen = Set<String>()

        func appendUnique(_ pr: ProcessInfoItem) {
            if seen.insert(pr.id).inserted {
                matched.append(pr)
            }
        }

        // 1) Port match
        for pt in proj.ports {
            for pr in (byPort[pt] ?? []) {
                appendUnique(pr)
            }
        }

        // 2) Full-path args or cwd match (works even with no configured port!)
        let folderPrefix = proj.path.hasSuffix("/") ? proj.path : proj.path + "/"
        for list in byPort.values {
            for pr in list {
                let args = pr.args ?? ""
                let cwd = pr.cwd ?? ""
                if args.contains(proj.path) || cwd == proj.path || cwd.hasPrefix(folderPrefix) {
                    appendUnique(pr)
                }
            }
        }

        return matched
    }

    // MARK: - Bound LaunchAgent Action

    private func isAgentLoaded(_ label: String) -> Bool {
        let uid = getuid()
        let (rc, _, _) = run(["/bin/launchctl", "print", "gui/\(uid)/\(label)"], timeout: 3)
        return rc == 0
    }

    private func launchAgentProjectAction(id: String, label: String, plist: String, action: String) -> ActionResponse {
        let uid = getuid()
        let target = "gui/\(uid)/\(label)"
        if action == "stop" {
            let (rc, out, err) = run(["/bin/launchctl", "bootout", target], timeout: 10)
            if rc == 0 {
                return ActionResponse(ok: true, message: "已停止 \(id)（\(label)）", error: nil)
            }
            return ActionResponse(ok: false, message: nil, error: (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if action == "restart" {
            var (rc, out, err) = run(["/bin/launchctl", "kickstart", "-k", target], timeout: 10)
            if rc != 0 && fm.fileExists(atPath: plist) {
                (rc, out, err) = run(["/bin/launchctl", "bootstrap", "gui/\(uid)", plist], timeout: 10)
            }
            if rc == 0 {
                return ActionResponse(ok: true, message: "已重启 \(id)（\(label)）", error: nil)
            }
            return ActionResponse(ok: false, message: nil, error: (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var (rc, out, err) = fm.fileExists(atPath: plist)
            ? run(["/bin/launchctl", "bootstrap", "gui/\(uid)", plist], timeout: 10)
            : (1, "", "")
        if rc != 0 {
            (rc, out, err) = run(["/bin/launchctl", "kickstart", "-k", target], timeout: 10)
        }
        if rc == 0 {
            return ActionResponse(ok: true, message: "已启动 \(id)（\(label)）", error: nil)
        }
        return ActionResponse(ok: false, message: nil, error: (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Generic Project Discovery

    private struct ProjectConfig {
        let id: String
        let name: String
        let path: String
        let startCwd: String
        let startCommand: [String]?
        let launchAgentLabel: String?
        let kind: String
        let ports: [Int]
        let url: String
        let canStart: Bool
        let note: String
    }

    private func discoverProjects(config: AppConfig, launchAgents: [LaunchAgentItem]) -> [ProjectConfig] {
        var result: [ProjectConfig] = []
        var seenIDs = Set<String>()

        for rawRoot in config.projectRoots {
            let root = (rawRoot as NSString).expandingTildeInPath
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in entries.sorted() {
                guard !name.hasPrefix(".") else { continue }
                let full = "\(root)/\(name)"
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }

                var projectID = name
                if seenIDs.contains(projectID) {
                    let parentName = (root as NSString).lastPathComponent
                    projectID = "\(parentName)/\(name)"
                }
                seenIDs.insert(projectID)
                let ov = config.projectOverrides[projectID]
                result.append(inferProject(id: projectID, name: name, folder: full, override: ov, launchAgents: launchAgents))
            }
        }
        return result
    }

    private func inferProject(
        id: String,
        name: String,
        folder: String,
        override ov: ProjectOverride?,
        launchAgents: [LaunchAgentItem]
    ) -> ProjectConfig {
        var startCwd = folder
        var startCmd: [String]?
        var kind = "Directory"
        var note = "自动发现"
        var canStart = false

        // 1) LaunchAgent: explicit override or generic auto-match by program path inside project folder
        var detectedLabel = nonEmptyOrNil(ov?.launchAgentLabel)
        if detectedLabel == nil {
            let folderPrefix = folder.hasSuffix("/") ? folder : folder + "/"
            // Prefer a running/loaded LaunchAgent whose command path lives inside this folder (and contains "server"/"radar"/"web"/"app" if multiple)
            let matches = launchAgents.filter { $0.program.contains(folderPrefix) || $0.program.contains(folder) }
            if let preferred = matches.first(where: {
                let p = $0.program.lowercased()
                return $0.loaded && (p.contains("server") || p.contains("radar") || p.contains("web") || p.contains("start"))
            }) ?? matches.first(where: { $0.loaded }) {
                detectedLabel = preferred.label
            }
        }

        // 2) Detect start script / command in root first, then 1-level subdirs
        if let customCmd = nonEmptyOrNil(ov?.startCommand) {
            kind = "Custom"
            note = customCmd
            startCmd = customCmd.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            canStart = true
        } else if let detected = detectRunnableEntry(in: folder, defaultPort: ov?.ports?.first) {
            startCwd = detected.cwd
            startCmd = detected.command
            kind = detected.kind
            note = detected.note
            canStart = true
        } else if let subdirEntry = detectSubdirEntry(in: folder, defaultPort: ov?.ports?.first) {
            startCwd = subdirEntry.cwd
            startCmd = subdirEntry.command
            kind = subdirEntry.kind
            note = subdirEntry.note
            canStart = true
        }

        if let la = detectedLabel {
            if kind == "Directory" { kind = "LaunchAgent" }
            if note == "自动发现" { note = la }
            canStart = true
        }

        // 3) Infer ports: user override > .env PORT= > start.sh PORT= > none
        let configuredPorts = ov?.ports?.filter { $0 > 0 && $0 <= 65535 } ?? []
        var ports: [Int] = configuredPorts
        if ports.isEmpty {
            if let p = detectPortFromDotEnv(startCwd) ?? detectPortFromDotEnv(folder) {
                ports = [p]
            } else if let p = detectPortFromStartScript(startCwd) ?? detectPortFromStartScript(folder) {
                ports = [p]
            }
        }

        let urlString: String
        if let customUrl = nonEmptyOrNil(ov?.url) {
            urlString = customUrl
        } else if let firstPort = ports.first {
            urlString = makeLocalURL(port: firstPort)
        } else {
            urlString = ""
        }

        return ProjectConfig(
            id: id,
            name: name,
            path: folder,
            startCwd: startCwd,
            startCommand: startCmd,
            launchAgentLabel: detectedLabel,
            kind: kind,
            ports: ports,
            url: urlString,
            canStart: canStart,
            note: note
        )
    }

    private struct RunnableEntry {
        let cwd: String
        let command: [String]
        let kind: String
        let note: String
    }

    private func detectRunnableEntry(in folder: String, defaultPort: Int?) -> RunnableEntry? {
        if fm.fileExists(atPath: "\(folder)/start.sh") {
            return RunnableEntry(cwd: folder, command: ["bash", "start.sh"], kind: "Shell (start.sh)", note: "./start.sh")
        }
        let pkgPath = "\(folder)/package.json"
        if let data = fm.contents(atPath: pkgPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let scripts = obj["scripts"] as? [String: Any] {
            if scripts["dev"] != nil {
                return RunnableEntry(cwd: folder, command: ["npm", "run", "dev"], kind: "Node.js", note: "npm run dev")
            }
            if scripts["start"] != nil {
                return RunnableEntry(cwd: folder, command: ["npm", "start"], kind: "Node.js", note: "npm start")
            }
        }
        for entry in ["server.py", "app.py", "main.py"] {
            if fm.fileExists(atPath: "\(folder)/\(entry)") {
                return RunnableEntry(cwd: folder, command: ["python3", entry], kind: "Python", note: entry)
            }
        }
        if fm.fileExists(atPath: "\(folder)/index.html") {
            let port = defaultPort ?? (8300 + (abs(stableHash((folder as NSString).lastPathComponent)) % 90))
            return RunnableEntry(
                cwd: folder,
                command: ["python3", "-m", "http.server", String(port), "--bind", "localhost"],
                kind: "Static HTML",
                note: "静态站点"
            )
        }
        return nil
    }

    private func detectSubdirEntry(in folder: String, defaultPort: Int?) -> RunnableEntry? {
        guard let entries = try? fm.contentsOfDirectory(atPath: folder) else { return nil }
        let skip: Set<String> = ["node_modules", "venv", ".venv", ".git", "dist", "build", "data", "docs", "tests", "logs", "archive", "backups", "cache"]
        let priority = ["radar", "backend", "server", "api", "app", "web", "frontend"]

        let subdirs = entries.filter { name in
            guard !name.hasPrefix("."), !skip.contains(name.lowercased()) else { return false }
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: "\(folder)/\(name)", isDirectory: &isDir) && isDir.boolValue
        }.sorted { a, b in
            let ia = priority.firstIndex(of: a.lowercased()) ?? Int.max
            let ib = priority.firstIndex(of: b.lowercased()) ?? Int.max
            if ia != ib { return ia < ib }
            return a.lowercased() < b.lowercased()
        }

        for sub in subdirs {
            let subPath = "\(folder)/\(sub)"
            if fm.fileExists(atPath: "\(subPath)/start.sh") {
                return RunnableEntry(cwd: subPath, command: ["bash", "start.sh"], kind: "Shell (\(sub)/start.sh)", note: "./\(sub)/start.sh")
            }
        }
        return nil
    }

    private func detectPortFromDotEnv(_ folder: String) -> Int? {
        for filename in [".env", ".env.local"] {
            let path = "\(folder)/\(filename)"
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            if let captured = firstCapture(#"(?m)^\s*PORT\s*=\s*["']?(\d{2,5})["']?\s*$"#, in: text),
               let port = Int(captured), port > 0 && port <= 65535 {
                return port
            }
        }
        return nil
    }

    private func detectPortFromStartScript(_ folder: String) -> Int? {
        let path = "\(folder)/start.sh"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let patterns = [
            #"(?m)^(?:export\s+)?(?:HTTP_)?PORT\s*=\s*["']?\$\{[^:}]+:-(\d{2,5})\}["']?"#,
            #"(?m)^(?:export\s+)?(?:HTTP_)?PORT\s*=\s*["']?(\d{2,5})["']?\s*$"#,
            #"--port[=\s]+["']?(\d{2,5})["']?"#,
        ]
        for pat in patterns {
            if let cap = firstCapture(pat, in: text), let port = Int(cap), port > 0 && port <= 65535 {
                return port
            }
        }
        return nil
    }

    // MARK: - Listening Ports (lsof + ps + cwd)

    private func listeningPorts() -> [Int: [ProcessInfoItem]] {
        let (rc, out, _) = run(["/usr/sbin/lsof", "-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"], timeout: 8)
        guard rc == 0 || !out.isEmpty else { return [:] }

        var curPid: Int?
        var curCmd = ""
        var raw: [(port: Int, pid: Int, cmd: String)] = []

        for line in out.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let val = String(line.dropFirst())
            switch tag {
            case "p":
                curPid = Int(val)
                curCmd = ""
            case "c":
                curCmd = val
            case "n":
                if let pid = curPid, let port = extractTrailingPort(val) {
                    raw.append((port, pid, curCmd))
                }
            default:
                break
            }
        }

        let uniquePids = Array(Set(raw.map(\.pid))).sorted()
        var psInfo: [Int: (etime: String, args: String)] = [:]
        var cwdMap: [Int: String] = [:]

        if !uniquePids.isEmpty {
            let pidArg = uniquePids.map(String.init).joined(separator: ",")

            let (rc2, out2, _) = run(["/bin/ps", "-p", pidArg, "-o", "pid=,etime=,args="], timeout: 5)
            if rc2 == 0 {
                for line in out2.split(separator: "\n", omittingEmptySubsequences: true) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
                    if parts.count >= 2, let pid = Int(parts[0]) {
                        let etime = String(parts[1])
                        let args = parts.count >= 3 ? String(parts[2]) : ""
                        psInfo[pid] = (etime, args)
                    }
                }
            }

            let (rc3, out3, _) = run(["/usr/sbin/lsof", "-nP", "-a", "-p", pidArg, "-d", "cwd", "-Fn"], timeout: 5)
            if rc3 == 0 || !out3.isEmpty {
                var p: Int?
                for line in out3.split(separator: "\n", omittingEmptySubsequences: true) {
                    guard let tag = line.first else { continue }
                    let val = String(line.dropFirst())
                    if tag == "p" {
                        p = Int(val)
                    } else if tag == "n", let pid = p {
                        cwdMap[pid] = val
                    }
                }
            }
        }

        var result: [Int: [ProcessInfoItem]] = [:]
        var seen = Set<String>()
        for entry in raw {
            let key = "\(entry.port)-\(entry.pid)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let info = psInfo[entry.pid] ?? ("—", "")
            result[entry.port, default: []].append(
                ProcessInfoItem(
                    port: entry.port,
                    pid: entry.pid,
                    command: entry.cmd,
                    etime: info.etime,
                    args: info.args,
                    cwd: cwdMap[entry.pid]
                )
            )
        }
        return result
    }

    // MARK: - AI Engines

    private func checkAIEngines(byPort: [Int: [ProcessInfoItem]]) -> [AIEngineItem] {
        var engines: [AIEngineItem] = []

        var omlxPids = pgrep("omlx")
        var omlxPort = 8000
        for cand in [8000, 8080, 11434] {
            if let procs = byPort[cand], procs.contains(where: { ($0.command + ($0.args ?? "")).lowercased().contains("omlx") }) {
                omlxPort = cand
                break
            }
        }
        var (ready, models, detail) = probeHTTPModelsSync(port: omlxPort)
        if !ready {
            for cand in [8080, 11434] {
                let (r2, m2, d2) = probeHTTPModelsSync(port: cand)
                if r2 {
                    omlxPort = cand
                    ready = r2
                    models = m2
                    detail = d2
                    break
                }
            }
        }
        if omlxPids.isEmpty, let list = byPort[omlxPort] {
            omlxPids = list.map(\.pid)
        }
        engines.append(AIEngineItem(
            name: "oMLX",
            port: omlxPort,
            running: !omlxPids.isEmpty || ready,
            apiReady: ready,
            pids: Array(omlxPids.prefix(6)),
            models: Array(models.prefix(12)),
            detail: ready ? "\(models.count) 个模型在线" : detail
        ))

        var lmsPids = pgrep("LM Studio|lms")
        let (lmsReady, lmsModels, lmsDetail) = probeHTTPModelsSync(port: 1234)
        if lmsPids.isEmpty, let list = byPort[1234] {
            lmsPids = list.map(\.pid)
        }
        engines.append(AIEngineItem(
            name: "LM Studio",
            port: 1234,
            running: !lmsPids.isEmpty || lmsReady,
            apiReady: lmsReady,
            pids: Array(lmsPids.prefix(6)),
            models: Array(lmsModels.prefix(12)),
            detail: lmsReady ? "\(lmsModels.count) 个模型在线" : lmsDetail
        ))

        return engines
    }

    private func probeHTTPModelsSync(port: Int) -> (Bool, [String], String) {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = port
        comps.path = "/v1/models"
        guard let url = comps.url else {
            return (false, [], "URL 无效")
        }
        let sem = DispatchSemaphore(value: 0)
        var outcome: (Bool, [String], String) = (false, [], "超时")
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.5)
        let task = httpSession.dataTask(with: req) { data, _, error in
            defer { sem.signal() }
            if let error = error {
                outcome = (false, [], String(error.localizedDescription.prefix(80)))
                return
            }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                outcome = (false, [], "响应格式异常")
                return
            }
            let models = items.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
            outcome = (true, models, "共 \(models.count) 个可用模型")
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 1.8)
        return outcome
    }

    // MARK: - Hermes Cron

    private func checkHermesCron() -> [HermesJobItem] {
        var jobFiles: [(profile: String, path: String)] = []
        let hermesDir = "\(homeDir)/.hermes"
        let defaultJobs = "\(hermesDir)/cron/jobs.json"
        if fm.fileExists(atPath: defaultJobs) {
            jobFiles.append(("default", defaultJobs))
        }
        let profilesDir = "\(hermesDir)/profiles"
        if let profs = try? fm.contentsOfDirectory(atPath: profilesDir) {
            for prof in profs.sorted() {
                let fp = "\(profilesDir)/\(prof)/cron/jobs.json"
                if fm.fileExists(atPath: fp) {
                    jobFiles.append((prof, fp))
                }
            }
        }

        var jobs: [HermesJobItem] = []
        for (prof, fp) in jobFiles {
            let dbPath = (fp as NSString).deletingLastPathComponent + "/executions.db"
            let execMap = readHermesExecutions(dbPath: dbPath)

            guard let data = fm.contents(atPath: fp),
                  let root = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            let rawList: [[String: Any]]
            if let dict = root as? [String: Any] {
                if let arr = dict["jobs"] as? [[String: Any]] {
                    rawList = arr
                } else if let map = dict["jobs"] as? [String: [String: Any]] {
                    rawList = Array(map.values)
                } else {
                    rawList = []
                }
            } else if let arr = root as? [[String: Any]] {
                rawList = arr
            } else {
                rawList = []
            }

            for item in rawList {
                let jid = stringVal(item["id"] ?? item["job_id"])
                let schedRaw = item["schedule"] ?? item["cron"]
                let schedStr: String
                if let dict = schedRaw as? [String: Any] {
                    schedStr = stringVal(dict["expr"] ?? dict["cron"])
                } else {
                    schedStr = stringVal(schedRaw)
                }
                let finalSched = schedStr.isEmpty ? "—" : schedStr
                let ex = execMap[jid]
                let lastStatus = nonEmpty(stringVal(item["last_status"] ?? item["status"]), fallback: ex?.status ?? "—")
                let lastRun = formatRunTime(item["last_run_at"] ?? item["lastRunAt"] ?? ex?.startedAt)
                let nextRun = formatRunTime(item["next_run_at"] ?? item["nextRunAt"])
                let errText = nonEmpty(stringVal(item["last_error"]), fallback: ex?.error ?? "")

                jobs.append(HermesJobItem(
                    profile: prof,
                    id: jid,
                    name: nonEmpty(stringVal(item["name"] ?? item["title"]), fallback: jid.isEmpty ? "未命名" : jid),
                    enabled: (item["enabled"] as? Bool) ?? true,
                    schedule: finalSched,
                    scheduleHuman: translateCron(finalSched),
                    lastStatus: lastStatus,
                    lastRun: lastRun,
                    nextRun: nextRun,
                    error: String(errText.prefix(120))
                ))
            }
        }
        return jobs
    }

    private func readHermesExecutions(dbPath: String) -> [String: (status: String, startedAt: String, error: String)] {
        guard fm.fileExists(atPath: dbPath) else { return [:] }
        let (rc, out, _) = run([
            "/usr/bin/sqlite3", "-readonly", "-json", dbPath,
            "SELECT job_id, status, started_at, error FROM executions ORDER BY id DESC LIMIT 200;"
        ], timeout: 3)
        guard rc == 0, let data = out.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return [:]
        }
        var map: [String: (String, String, String)] = [:]
        for r in rows {
            let jid = stringVal(r["job_id"])
            if jid.isEmpty || map[jid] != nil { continue }
            map[jid] = (
                nonEmpty(stringVal(r["status"]), fallback: "—"),
                nonEmpty(stringVal(r["started_at"]), fallback: "—"),
                stringVal(r["error"])
            )
        }
        return map
    }

    // MARK: - LaunchAgents

    private func checkLaunchAgents(config: AppConfig) -> [LaunchAgentItem] {
        guard let files = try? fm.contentsOfDirectory(atPath: launchAgentsDir) else { return [] }
        let uid = getuid()
        var out: [LaunchAgentItem] = []

        for file in files.sorted() where file.hasSuffix(".plist") {
            let fp = "\(launchAgentsDir)/\(file)"
            guard let data = fm.contents(atPath: fp),
                  let pl = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                continue
            }
            let stem = (file as NSString).deletingPathExtension
            let label = nonEmpty(stringVal(pl["Label"]), fallback: stem)
            let progArgs: [String]
            if let arr = pl["ProgramArguments"] as? [Any] {
                progArgs = arr.map { "\($0)" }
            } else if let p = pl["Program"] {
                progArgs = ["\(p)"]
            } else {
                progArgs = []
            }

            let (rc, info, _) = run(["/bin/launchctl", "print", "gui/\(uid)/\(label)"], timeout: 4)
            let loaded = rc == 0
            var state = "unloaded"
            var pid: Int?
            var lastExit = "—"

            if loaded {
                if let m = firstCapture(#"state\s*=\s*(\S+)"#, in: info) { state = m }
                if let m = firstCapture(#"\bpid\s*=\s*(\d+)"#, in: info) { pid = Int(m) }
                if let m = firstCapture(#"last exit code\s*=\s*([^\n]+)"#, in: info) {
                    lastExit = m.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            let ov = config.agentOverrides[label]
            out.append(LaunchAgentItem(
                label: label,
                plist: fp,
                loaded: loaded,
                running: state == "running" || pid != nil,
                state: state,
                pid: pid,
                lastExit: lastExit,
                program: progArgs.joined(separator: " "),
                customName: ov?.customName,
                note: ov?.note
            ))
        }
        return out
    }

    // MARK: - Subprocess & Helpers

    private func makeLocalURL(port: Int) -> String {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = port
        return comps.string ?? ""
    }

    private func run(_ cmd: [String], timeout: TimeInterval = 8) -> (Int32, String, String) {
        guard let exe = cmd.first else { return (1, "", "Empty command") }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = Array(cmd.dropFirst())
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return (1, "", error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            return (124, "", "timeout")
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private func pgrep(_ pattern: String) -> [Int] {
        let (rc, out, _) = run(["/usr/bin/pgrep", "-f", pattern], timeout: 3)
        guard rc == 0 else { return [] }
        return out.split(separator: "\n").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    private func stopPids(_ pids: [Int], waitPorts: [Int]?) {
        for p in pids { kill(pid_t(p), SIGTERM) }
        Thread.sleep(forTimeInterval: 0.6)
        for p in pids where kill(pid_t(p), 0) == 0 {
            kill(pid_t(p), SIGKILL)
        }
        if let waitPorts = waitPorts, !waitPorts.isEmpty {
            for _ in 0..<10 {
                let cur = listeningPorts()
                if !waitPorts.contains(where: { cur[$0] != nil }) { break }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
    }

    private func buildEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "PYTHONPATH")
        env["PYTHONUNBUFFERED"] = "1"
        var extras = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/local/sbin",
            "\(homeDir)/.local/bin",
            "\(homeDir)/.cargo/bin",
        ]
        let nvmRoot = "\(homeDir)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmRoot) {
            for v in versions.sorted(by: >) {
                extras.append("\(nvmRoot)/\(v)/bin")
            }
        }
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        var merged: [String] = []
        for p in extras + current where !p.isEmpty && !merged.contains(p) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                merged.append(p)
            }
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    private func which(_ cmd: String, pathEnv: String) -> String? {
        if cmd.hasPrefix("/") {
            return fm.isExecutableFile(atPath: cmd) ? cmd : nil
        }
        for dir in pathEnv.split(separator: ":") {
            let full = "\(dir)/\(cmd)"
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    private func readTail(path: String, maxLines: Int) -> String {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.suffix(maxLines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractTrailingPort(_ val: String) -> Int? {
        guard let idx = val.lastIndex(of: ":") else { return nil }
        let portStr = val[val.index(after: idx)...]
        return Int(portStr)
    }

    private func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }

    private func stableHash(_ s: String) -> Int {
        var h = 5381
        for byte in s.utf8 {
            h = ((h << 5) &+ h) &+ Int(byte)
        }
        return h
    }

    private func stringVal(_ any: Any?) -> String {
        guard let v = any, !(v is NSNull) else { return "" }
        return "\(v)"
    }

    private func nonEmpty(_ s: String, fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : t
    }

    private func nonEmptyOrNil(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private func formatRunTime(_ any: Any?) -> String {
        guard let v = any, !(v is NSNull) else { return "—" }
        if let num = v as? NSNumber {
            var secs = num.doubleValue
            if secs > 1e12 { secs /= 1000.0 }
            let fmt = DateFormatter()
            fmt.dateFormat = "MM-dd HH:mm"
            return fmt.string(from: Date(timeIntervalSince1970: secs))
        }
        let s = "\(v)".trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "—" : String(s.prefix(16))
    }

    private static func parseEtimeSeconds(_ etime: String) -> Double {
        var s = etime.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "—" { return .infinity }
        var days = 0.0
        if let idx = s.firstIndex(of: "-") {
            days = Double(s[..<idx]) ?? 0
            s = String(s[s.index(after: idx)...])
        }
        let nums = s.split(separator: ":").compactMap { Double($0) }
        if nums.count == 2 { return days * 86400 + nums[0] * 60 + nums[1] }
        if nums.count == 3 { return days * 86400 + nums[0] * 3600 + nums[1] * 60 + nums[2] }
        return .infinity
    }

    private func translateCron(_ expr: String) -> String {
        let s = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty || s == "—" { return "未配置" }
        let presets: [String: String] = [
            "@hourly": "每小时整点",
            "@daily": "每天 00:00",
            "@midnight": "每天 00:00",
            "@weekly": "每周日 00:00",
            "@monthly": "每月 1 日 00:00",
            "@yearly": "每年 1 月 1 日 00:00",
            "@annually": "每年 1 月 1 日 00:00",
        ]
        if let hit = presets[s.lowercased()] { return hit }
        let parts = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard parts.count == 5 else { return s }
        let (mi, hr, dom, mon, dow) = (parts[0], parts[1], parts[2], parts[3], parts[4])

        func pad2(_ x: String) -> String {
            String(format: "%02d", Int(x) ?? 0)
        }
        func dowText(_ w: String) -> String {
            if w == "*" { return "" }
            if w == "1-5" || w.uppercased() == "MON-FRI" { return "工作日" }
            if w == "0,6" || w == "6,0" { return "周末" }
            let map = ["0": "周日", "1": "周一", "2": "周二", "3": "周三", "4": "周四", "5": "周五", "6": "周六", "7": "周日"]
            return "每" + w.split(separator: ",").map { map[String($0)] ?? String($0) }.joined(separator: "、")
        }

        if mi.hasPrefix("*/") && hr == "*" && dom == "*" && mon == "*" && dow == "*" {
            return "每 \(mi.dropFirst(2)) 分钟"
        }
        if mi == "0" && hr.hasPrefix("*/") && dom == "*" && mon == "*" && dow == "*" {
            return "每 \(hr.dropFirst(2)) 小时整点"
        }
        if let _ = Int(mi), let _ = Int(hr), dom == "*", mon == "*" {
            let prefix = dowText(dow)
            return "\(prefix.isEmpty ? "每天" : prefix) \(pad2(hr)):\(pad2(mi))"
        }
        if let _ = Int(mi), hr.contains(","), dom == "*", mon == "*" {
            let times = hr.split(separator: ",").map { "\(pad2(String($0))):\(pad2(mi))" }.joined(separator: "、")
            let prefix = dowText(dow)
            return "\(prefix.isEmpty ? "每天" : prefix) \(times)"
        }
        if let _ = Int(mi), let _ = Int(hr), dom != "*", mon == "*", dow == "*" {
            return "每月 \(dom) 日 \(pad2(hr)):\(pad2(mi))"
        }
        return s
    }
}
