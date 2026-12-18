import Foundation

let version = "1.0.0"

let usage = """
powertracker \(version) — power usage of an Apple silicon Mac, and of the local model servers on it.

USAGE
  powertracker run        Sample continuously, store history, serve the dashboard
  powertracker now        Print one reading (system, components, top processes)
  powertracker report     Print energy totals from the stored history
  powertracker install    Install as a LaunchAgent (starts at login, restarts on crash)
  powertracker uninstall  Stop and remove the LaunchAgent (history is kept)
  powertracker status     Show whether the LaunchAgent is running

OPTIONS (run / install)
  --host ADDR        Address to serve on (default 0.0.0.0 = whole LAN; 127.0.0.1 = this Mac only)
  --port N           Dashboard port (default 9876)
  --interval SECS    Sampling interval (default 1)
  --price X          Electricity price per kWh, for cost figures (also settable in the dashboard)
  --currency CODE    ISO currency code for --price (default USD)
  --match a,b        Extra process names / argv substrings to count as model servers
  --data-dir DIR     Where history is stored (default ~/Library/Application Support/PowerTracker)
  --ollama URL       Ollama API, to show loaded models (default http://127.0.0.1:11434)
  --lmstudio URL     LM Studio API, to show loaded models (default http://127.0.0.1:1234)
  --omlx URL         oMLX server, to show its loaded model (default http://127.0.0.1:8000)
  --omlx-usage PATH  oMLX's usage history, for energy per request and per token
                     (default ~/.omlx/usage.sqlite3)
  --no-http          Record only; don't serve the dashboard

No root needed: readings come from IOReport energy counters, the SMC (PSTR = total system
power) and per-process energy/GPU-time accounting.
"""

let argv = Array(CommandLine.arguments.dropFirst())
let command = argv.first ?? "help"
let opts = Options.parse(Array(argv.dropFirst()))

func fmtW(_ w: Double) -> String { String(format: w < 10 ? "%.2f W" : "%.1f W", w) }
func fmtWh(_ wh: Double) -> String { wh >= 1000 ? String(format: "%.2f kWh", wh / 1000) : String(format: "%.1f Wh", wh) }
func fmtBytes(_ b: UInt64) -> String { String(format: "%.1f GB", Double(b) / 1_073_741_824) }
func pad(_ s: String, _ n: Int, right: Bool = false) -> String {
    let t = String(s.prefix(n))
    let fill = String(repeating: " ", count: max(0, n - t.count))
    return right ? fill + t : t + fill
}

switch command {
case "run":
    let tracker: Tracker
    do { tracker = try Tracker(opts: opts) } catch { die("\(error)") }
    if !tracker.hasIOReport { log("warning: IOReport energy counters unavailable; CPU/GPU split will be zero") }
    if !tracker.hasSMCPower { log("warning: SMC PSTR unavailable; system power = sum of CPU+GPU+ANE+DRAM") }
    tracker.start()

    var server: HTTPServer?
    if !opts.noHTTP {
        let api = API(tracker: tracker)
        do { server = try HTTPServer(host: opts.host, port: opts.port, route: api.route) } catch { die("\(error)") }
        server?.start { log("dashboard on \(Launchd.dashboardURL(opts)) (data: \(opts.dbPath))") }
    } else {
        log("recording to \(opts.dbPath)")
    }

    // Write the partial minute before exiting so restarts don't lose data.
    var signalSources: [DispatchSourceSignal] = []
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler {
            tracker.flush()
            log("stopped")
            exit(0)
        }
        src.resume()
        signalSources.append(src)
    }
    withExtendedLifetime((server, signalSources)) { dispatchMain() }

case "now":
    let sampler = Sampler(extraPatterns: opts.match)
    Thread.sleep(forTimeInterval: max(1, opts.interval))
    let s = sampler.sample()
    let src = sampler.hasSMCPower ? "" : "  (estimated: no SMC PSTR)"
    print("System        \(fmtW(s.sysW))\(src)")
    let cpuNote = ["smc": " (SMC CPU rail)", "processes": " (sum of processes)"][s.cpuSource.rawValue] ?? ""
    print("  CPU \(fmtW(s.cpuW))\(cpuNote)   GPU \(fmtW(s.gpuW))   ANE \(fmtW(s.aneW))   DRAM \(s.dramOK ? fmtW(s.dramW) : "n/a")")
    print(String(format: "  GPU busy %.0f%%   CPU busy %.0f%%   memory %@ of %@", s.gpuUtil * 100, s.cpuUtil * 100,
                 fmtBytes(s.memUsed), fmtBytes(s.memTotal)))
    print("Model servers \(fmtW(s.modelDirectW)) measured CPU+GPU (the dashboard adds their share of load overhead)")
    print("")
    print(pad("PROCESS", 30) + pad("PID", 7, right: true) + pad("POWER", 11, right: true) + pad("CPU", 9, right: true)
          + pad("GPU", 9, right: true) + pad("GPU%", 7, right: true) + pad("MEMORY", 9, right: true))
    var rows = Array(s.procs.prefix(10))
    for p in s.procs where p.model && !rows.contains(where: { $0.pid == p.pid }) { rows.append(p) }
    for p in rows {
        let name = (p.model ? "* " : "  ") + p.label + (p.hint.map { " (\($0))" } ?? "")
        print(pad(name, 30) + pad(String(p.pid), 7, right: true) + pad(fmtW(p.watts), 11, right: true)
              + pad(fmtW(p.cpuW), 9, right: true) + pad(fmtW(p.gpuW), 9, right: true)
              + pad(String(format: "%.0f%%", p.gpuBusy * 100), 7, right: true) + pad(fmtBytes(p.memBytes), 9, right: true))
    }
    print("\n* = model server")

case "report":
    guard FileManager.default.fileExists(atPath: opts.dbPath) else {
        die("no history at \(opts.dbPath) yet — start the tracker with `powertracker run` or `powertracker install`")
    }
    let store: Store
    do { store = try Store(path: opts.dbPath) } catch { die("\(error)") }
    let cal = Calendar.current
    let now = Date()
    let today = cal.startOfDay(for: now)
    let rows: [(String, Date, Date)] = [
        ("Today", today, now),
        ("Yesterday", cal.date(byAdding: .day, value: -1, to: today)!, today),
        ("Last 7 days", cal.date(byAdding: .day, value: -6, to: today)!, now),
        ("Last 30 days", cal.date(byAdding: .day, value: -29, to: today)!, now),
        ("This month", cal.dateInterval(of: .month, for: now)!.start, now),
    ]
    print(pad("PERIOD", 14) + pad("ENERGY", 12, right: true) + pad("MODEL SERVERS", 18, right: true)
          + pad("AVG POWER", 12, right: true) + pad("PEAK", 10, right: true) + pad("MEASURED", 10, right: true)
          + (opts.price != nil ? "   COST" : ""))
    for (name, a, b) in rows {
        let e = store.totals(from: a.timeIntervalSince1970, to: b.timeIntervalSince1970)
        let avg = e.secs > 0 ? fmtW(e.sysJ / e.secs) : "—"
        var line = pad(name, 14) + pad(fmtWh(e.sysJ / 3600), 12, right: true)
            + pad(fmtWh(e.modelJ / 3600), 13, right: true)
            + pad(String(format: "%.0f%%", e.sysJ > 0 ? e.modelJ / e.sysJ * 100 : 0), 5, right: true)
            + pad(avg, 12, right: true) + pad(e.secs > 0 ? fmtW(e.sysMax) : "—", 10, right: true)
            + pad(String(format: "%.1f h", e.secs / 3600), 10, right: true)
        if let p = opts.price { line += String(format: "   %.2f %@", e.sysJ / 3_600_000 * p, opts.currency) }
        print(line)
    }
    let procs = store.processes(from: cal.date(byAdding: .day, value: -29, to: today)!.timeIntervalSince1970,
                                to: now.timeIntervalSince1970, limit: 8)
    if !procs.isEmpty {
        print("\nTOP PROCESSES, LAST 30 DAYS (CPU + attributed GPU energy)")
        for p in procs {
            print("  " + (p.model ? "* " : "  ") + pad(p.label, 30) + pad(fmtWh((p.cpuJ + p.gpuJ) / 3600), 12, right: true))
        }
        print("  * = model server")
    }

    // Requests and tokens from oMLX's own usage history, with the energy measured for oMLX.
    let llmRows: [(String, LLMStats)] = [("Today", today), ("Last 7 days", cal.date(byAdding: .day, value: -6, to: today)!),
                                         ("Last 30 days", cal.date(byAdding: .day, value: -29, to: today)!)]
        .compactMap { name, a in
            OMLXUsage.stats(store: store, path: opts.omlxUsagePath, from: a.timeIntervalSince1970,
                            to: now.timeIntervalSince1970).map { (name, $0) }
        }
    if !llmRows.isEmpty {
        func tok(_ n: Int) -> String {
            n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fK", Double(n) / 1e3) : String(n)
        }
        func whs(_ j: Double) -> String {
            let w = j / 3600
            return w < 0.1 ? String(format: "%.3f Wh", w) : w < 10 ? String(format: "%.2f Wh", w) : fmtWh(w)
        }
        func per(_ j: Double, _ n: Int, _ k: Double) -> String { n > 0 ? whs(j / Double(n) * k) : "—" }
        func cost(_ j: Double, _ n: Int, _ k: Double) -> String {
            guard let p = opts.price, n > 0 else { return "—" }
            let c = j / 3_600_000 * p / Double(n) * k
            return String(format: c < 1 ? "%.4f" : "%.2f", c)
        }
        print("\nLLM REQUESTS (oMLX), energy above the idle floor, hours the tracker measured")
        print(pad("PERIOD", 14) + pad("REQUESTS", 9, right: true) + pad("IN TOKENS", 11, right: true)
              + pad("OUT TOKENS", 11, right: true) + pad("ENERGY", 11, right: true) + pad("PER REQ", 11, right: true)
              + pad("PER 1M IN", 11, right: true) + pad("PER 1M OUT", 12, right: true))
        for (name, s) in llmRows {
            let t = s.total
            print(pad(name, 14) + pad(String(t.requests), 9, right: true) + pad(tok(t.promptTokens), 11, right: true)
                  + pad(tok(t.completionTokens), 11, right: true) + pad(whs(t.joules), 11, right: true)
                  + pad(per(t.joules, t.requests, 1), 11, right: true) + pad(per(t.prefillJ, t.promptTokens, 1e6), 11, right: true)
                  + pad(per(t.generationJ, t.completionTokens, 1e6), 12, right: true))
            if opts.price != nil {
                print(pad("  cost, \(opts.currency)", 56) + pad(cost(t.joules, t.requests, 1), 11, right: true)
                      + pad(cost(t.prefillJ, t.promptTokens, 1e6), 11, right: true)
                      + pad(cost(t.generationJ, t.completionTokens, 1e6), 12, right: true))
            }
        }
        if let s = llmRows.last?.1, !s.models.isEmpty {
            print("\n  BY MODEL, LAST 30 DAYS")
            for m in s.models {
                print("  " + pad(m.name, 33) + pad(String(m.requests), 7, right: true) + pad(tok(m.promptTokens), 11, right: true)
                      + pad(tok(m.completionTokens), 11, right: true) + pad(whs(m.joules), 11, right: true)
                      + pad(per(m.joules, m.requests, 1), 11, right: true) + pad(per(m.prefillJ, m.promptTokens, 1e6), 11, right: true)
                      + pad(per(m.generationJ, m.completionTokens, 1e6), 12, right: true))
            }
        }
        if let s = llmRows.last?.1 {
            if s.idleJ > 0 { print("  oMLX also used \(whs(s.idleJ)) in measured hours with no requests (not counted above).") }
            if s.skippedRequests > 0 { print("  \(s.skippedRequests) requests in hours the tracker wasn't running are left out.") }
        }
        print("  Input/output split by time spent reading the prompt vs writing the answer.")
    }

case "install": Launchd.install(opts)
case "uninstall": Launchd.uninstall()
case "status": Launchd.status()
case "version", "--version", "-v": print(version)
case "help", "--help", "-h": print(usage)
default:
    FileHandle.standardError.write("unknown command \(command)\n\n\(usage)\n".data(using: .utf8)!)
    exit(2)
}
