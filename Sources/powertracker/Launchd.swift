import Foundation

/// Installs the tracker as a per-user LaunchAgent: starts at login, restarts if it dies.
enum Launchd {
    static let label = "local.powertracker"
    static var plistPath: String { NSString(string: "~/Library/LaunchAgents/\(label).plist").expandingTildeInPath }
    static var logPath: String { NSString(string: "~/Library/Logs/powertracker.log").expandingTildeInPath }
    static var domain: String { "gui/\(getuid())" }

    static func install(_ opts: Options) {
        let fm = FileManager.default
        let binDir = (Options.defaultDataDir as NSString).appendingPathComponent("bin")
        let dest = (binDir as NSString).appendingPathComponent("powertracker")
        guard let src = Bundle.main.executableURL?.resolvingSymlinksInPath().path else {
            die("cannot locate this executable")
        }
        do {
            try fm.createDirectory(atPath: binDir, withIntermediateDirectories: true)
            try fm.createDirectory(atPath: (plistPath as NSString).deletingLastPathComponent,
                                   withIntermediateDirectories: true)
            try fm.createDirectory(atPath: opts.dataDir, withIntermediateDirectories: true)
            if src != dest {
                // Copy to a temp name then rename, so a running copy is never half-written.
                let tmp = dest + ".new"
                try? fm.removeItem(atPath: tmp)
                try fm.copyItem(atPath: src, toPath: tmp)
                if fm.fileExists(atPath: dest) { _ = try fm.replaceItemAt(URL(fileURLWithPath: dest), withItemAt: URL(fileURLWithPath: tmp)) }
                else { try fm.moveItem(atPath: tmp, toPath: dest) }
            }
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [dest] + opts.runArguments,
                "RunAtLoad": true,
                "KeepAlive": true,
                "ThrottleInterval": 10,
                "StandardOutPath": logPath,
                "StandardErrorPath": logPath,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: plistPath))
        } catch {
            die("install failed: \(error)")
        }
        _ = launchctl(["bootout", "\(domain)/\(label)"])  // ignore "not loaded"
        // A just-booted-out job can take a moment to go away ("Bootstrap failed: 5: Input/output error").
        var (code, out) = launchctl(["bootstrap", domain, plistPath])
        for _ in 0..<5 where code != 0 {
            Thread.sleep(forTimeInterval: 1)
            (code, out) = launchctl(["bootstrap", domain, plistPath])
        }
        guard code == 0 else { die("launchctl bootstrap failed (\(code)): \(out)") }
        print("Installed and started \(label)")
        print("  binary:    \(dest)")
        print("  agent:     \(plistPath)")
        print("  data:      \(opts.dbPath)")
        print("  log:       \(logPath)")
        if !opts.noHTTP { print("  dashboard: \(dashboardURL(opts))") }
    }

    static func uninstall() {
        let (code, out) = launchctl(["bootout", "\(domain)/\(label)"])
        if code != 0 && !out.contains("No such process") && !out.contains("Could not find") {
            print("launchctl bootout: \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        try? FileManager.default.removeItem(atPath: plistPath)
        print("Stopped and removed \(label).")
        print("Your history is kept in \(Options.defaultDataDir); delete that folder to remove it.")
    }

    static func status() {
        let (code, out) = launchctl(["print", "\(domain)/\(label)"])
        guard code == 0 else {
            print("not installed (run `powertracker install`)")
            return
        }
        // launchctl repeats "state =" for sub-sections; keep the job's own (first) line of each key.
        var keys = Set<String>()
        let interesting = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                guard let key = ["state =", "pid =", "last exit code =", "runs ="].first(where: { line.hasPrefix($0) }) else { return false }
                return keys.insert(key).inserted
            }
        print("\(label): " + interesting.joined(separator: ", "))
    }

    static func dashboardURL(_ o: Options) -> String {
        // The network host name (e.g. "My-Mac-Studio.local"), not the display name, which may not be ASCII.
        var name = ProcessInfo.processInfo.hostName
        if name.isEmpty || name == "localhost" { name = "localhost" } else if !name.contains(".") { name += ".local" }
        let h = ["0.0.0.0", "*", "::", ""].contains(o.host) ? name : o.host
        return "http://\(h):\(o.port)/"
    }

    private static func launchctl(_ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

func die(_ msg: String) -> Never {
    FileHandle.standardError.write(("powertracker: " + msg + "\n").data(using: .utf8)!)
    exit(1)
}
