import Foundation

struct Options {
    var host = "0.0.0.0"
    var port: UInt16 = 9876
    var interval: Double = 1.0
    var dataDir = Options.defaultDataDir
    var price: Double? = nil          // per kWh
    var currency = "USD"
    var match: [String] = []          // extra model-server patterns
    var ollamaURL = "http://127.0.0.1:11434"
    var lmstudioURL = "http://127.0.0.1:1234"
    var omlxURL = "http://127.0.0.1:8000"
    var omlxUsage: String? = nil      // oMLX's usage history (requests and tokens per hour)
    var noHTTP = false

    static var defaultDataDir: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("PowerTracker").path
    }

    var dbPath: String { (dataDir as NSString).appendingPathComponent("power.sqlite") }
    var omlxUsagePath: String { omlxUsage ?? ("~/.omlx/usage.sqlite3" as NSString).expandingTildeInPath }

    /// Flags in the form `--name value` or `--name=value`.
    static func parse(_ args: [String]) -> Options {
        var o = Options()
        var i = 0
        func fail(_ msg: String) -> Never {
            FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
            exit(2)
        }
        while i < args.count {
            var flag = args[i]
            var value: String? = nil
            if let eq = flag.firstIndex(of: "="), flag.hasPrefix("--") {
                value = String(flag[flag.index(after: eq)...])
                flag = String(flag[..<eq])
            }
            func next() -> String {
                if let v = value { return v }
                i += 1
                guard i < args.count else { fail("missing value for \(flag)") }
                return args[i]
            }
            switch flag {
            case "--host": o.host = next()
            case "--port":
                guard let p = UInt16(next()) else { fail("bad --port") }
                o.port = p
            case "--interval":
                guard let v = Double(next()), v >= 0.25, v <= 60 else { fail("--interval must be 0.25...60 seconds") }
                o.interval = v
            case "--data-dir": o.dataDir = (next() as NSString).expandingTildeInPath
            case "--price":
                guard let v = Double(next()), v >= 0 else { fail("bad --price") }
                o.price = v
            case "--currency": o.currency = next().uppercased()
            case "--match":
                o.match += next().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    .filter { !$0.isEmpty }
            case "--ollama": o.ollamaURL = next()
            case "--lmstudio": o.lmstudioURL = next()
            case "--omlx": o.omlxURL = next()
            case "--omlx-usage": o.omlxUsage = (next() as NSString).expandingTildeInPath
            case "--no-http": o.noHTTP = true
            default: fail("unknown option \(flag) (see `powertracker help`)")
            }
            i += 1
        }
        return o
    }

    /// The flags to pass back to `run` (used when installing the LaunchAgent).
    var runArguments: [String] {
        var a = ["run", "--host", host, "--port", String(port), "--interval", String(interval),
                 "--data-dir", dataDir, "--currency", currency,
                 "--ollama", ollamaURL, "--lmstudio", lmstudioURL, "--omlx", omlxURL]
        if let p = price { a += ["--price", String(p)] }
        if !match.isEmpty { a += ["--match", match.joined(separator: ",")] }
        if let u = omlxUsage { a += ["--omlx-usage", u] }
        if noHTTP { a.append("--no-http") }
        return a
    }
}
