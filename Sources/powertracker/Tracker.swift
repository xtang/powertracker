import CMacPower
import Foundation

struct LivePoint {
    let ts: Double
    let sys, model, cpu, gpu, ane: Double
    let dram: Double?   // nil when this chip doesn't report DRAM power
    let base: Double
}

struct LoadedModel {
    let server: String
    let name: String
    let detail: String?
    let vramBytes: Int64?
    let until: String?
}

struct HostInfo {
    let product: String
    let chip: String
    let memBytes: UInt64
    let hostname: String
    let cores: Int
}

/// Owns the sampler, the minute accumulator and the in-memory live window.
final class Tracker {
    let opts: Options
    let store: Store
    let host: HostInfo
    let started = Date()

    private let sampler: Sampler
    private let queue = DispatchQueue(label: "powertracker.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var modelTimer: DispatchSourceTimer?

    // Guarded by `lock`.
    private let lock = NSLock()
    private var ring: [LivePoint] = []
    private var latest: Sample?
    private var minuteTs: Int64 = 0
    private var minute = Energy()
    private var minuteProcs: [String: ProcEnergy] = [:]
    private var lifetime = Energy()          // since this process started (Prometheus counters)
    private var loaded: [LoadedModel] = []
    private let ringCapacity = 3600

    // Idle floor: the lowest 10-second average system power seen recently. Sampler queue only.
    // (Short, because a model server with a request every minute is never idle for a whole minute.)
    private var floorHistory: Double?           // last 7 days, from the database
    private var floorSession: Double?           // this run
    private var floorRefreshed = Date.distantPast
    private var window: [(dt: Double, j: Double)] = []
    private var windowSecs = 0.0, windowJ = 0.0

    var hasSMCPower: Bool { sampler.hasSMCPower }
    var hasIOReport: Bool { sampler.hasIOReport }

    init(opts: Options) throws {
        self.opts = opts
        self.store = try Store(path: opts.dbPath)
        self.sampler = Sampler(extraPatterns: opts.match)
        self.host = Tracker.hostInfo()
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + opts.interval, repeating: opts.interval, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t

        let m = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        m.schedule(deadline: .now() + 2, repeating: 5)
        m.setEventHandler { [weak self] in self?.pollModelServers() }
        m.resume()
        modelTimer = m
    }

    /// Flush the partial minute (on shutdown).
    func flush() {
        queue.sync {
            lock.lock()
            let (ts, e, p) = (minuteTs, minute, minuteProcs)
            minute = Energy()
            minuteProcs = [:]
            lock.unlock()
            if ts > 0, e.secs > 0 { store.addMinute(ts: ts, e, procs: p) }
        }
    }

    private func tick() {
        var s = sampler.sample()
        // After sleep or a stall the interval isn't trustworthy: show it, don't integrate it.
        let integrate = s.dt <= max(5, opts.interval * 5)
        let mts = Int64(s.ts) - Int64(s.ts) % 60
        let avg10 = attribute(&s, track: integrate)

        var toFlush: (Int64, Energy, [String: ProcEnergy])?
        lock.lock()
        latest = s
        ring.append(LivePoint(ts: s.ts, sys: s.sysW, model: s.modelW, cpu: s.cpuW, gpu: s.gpuW, ane: s.aneW,
                              dram: s.dramOK ? s.dramW : nil, base: s.baseW))
        if ring.count > ringCapacity { ring.removeFirst(ring.count - ringCapacity) }
        if mts != minuteTs {
            if minuteTs > 0, minute.secs > 0 { toFlush = (minuteTs, minute, minuteProcs) }
            minuteTs = mts
            minute = Energy()
            minuteProcs = [:]
        }
        if integrate {
            if let a = avg10 { minute.sysFloor = min(minute.sysFloor, a) }
            minute.add(s)
            lifetime.add(s)
            for p in s.procs where p.cpuJ > 0 || p.gpuJ > 0 {
                var acc = minuteProcs[p.label] ?? ProcEnergy(model: p.model, cpuJ: 0, gpuJ: 0)
                acc.cpuJ += p.cpuJ
                acc.gpuJ += p.gpuJ
                acc.model = acc.model || p.model
                minuteProcs[p.label] = acc
            }
        }
        lock.unlock()

        if let (ts, e, p) = toFlush { store.addMinute(ts: ts, e, procs: p) }
    }

    /// Splits system power into idle floor + model servers + everything else.
    ///
    /// The SoC's energy counters (CPU, GPU, ANE, DRAM) miss part of what load really costs: memory
    /// fabric, SRAM and power-delivery losses grow with load too. So model servers get their measured
    /// share of the counters applied to the whole load above the idle floor, never less than what was
    /// measured for them directly.
    /// Returns the current 10-second average, once there is one.
    private func attribute(_ s: inout Sample, track: Bool) -> Double? {
        var avg10: Double?
        if track {
            window.append((s.dt, s.sysW * s.dt))
            windowSecs += s.dt
            windowJ += s.sysW * s.dt
            while let first = window.first, windowSecs - first.dt >= 10 {
                window.removeFirst()
                windowSecs -= first.dt
                windowJ -= first.j
            }
            // >= 1 W filters out a sensor glitch; no Mac idles that low.
            if windowSecs >= 8, windowJ / windowSecs >= 1 {
                avg10 = windowJ / windowSecs
                floorSession = min(floorSession ?? avg10!, avg10!)
            }
        } else {
            window.removeAll()  // don't average across a gap
            windowSecs = 0
            windowJ = 0
        }
        if Date().timeIntervalSince(floorRefreshed) > 600 {
            floorHistory = store.idleFloor(from: Date().timeIntervalSince1970 - 7 * 86400)
            floorRefreshed = Date()
        }
        // The model's share of the measured activity. When CPU comes from the SMC rail, which also
        // counts caches and power-delivery losses that no process is charged for, compare against the
        // per-process sum, so both sides measure the same thing; the rest is spread like DRAM overhead.
        let cpuMeasured = s.cpuSource == .ioreport ? s.cpuW : s.procCPUW
        let direct = cpuMeasured + s.gpuW + s.aneW + s.dramW
        guard let floor = [floorHistory, floorSession].compactMap({ $0 }).min() else {
            s.modelW = s.modelDirectW  // no floor yet (first seconds of the first run)
            return avg10
        }
        let load = max(0, s.sysW - floor)
        let share = direct > 0 ? min(1, s.modelDirectW / direct) : 0
        s.modelW = min(s.sysW, max(s.modelDirectW, load * share))
        s.baseW = max(0, min(floor, s.sysW - s.modelW))
        return avg10
    }

    // MARK: snapshots for the API

    func snapshot(since: Double) -> (latest: Sample?, points: [LivePoint], loaded: [LoadedModel]) {
        lock.lock()
        defer { lock.unlock() }
        let pts: [LivePoint]
        if let i = ring.firstIndex(where: { $0.ts > since }) { pts = Array(ring[i...]) } else { pts = [] }
        return (latest, pts, loaded)
    }

    /// Stored totals plus the not-yet-flushed minute when it falls in range.
    func totals(from: Double, to: Double) -> Energy {
        var e = store.totals(from: from, to: to)
        lock.lock()
        if minuteTs > 0, Double(minuteTs) >= from, Double(minuteTs) < to { e.add(minute) }
        lock.unlock()
        return e
    }

    func lifetimeEnergy() -> Energy {
        lock.lock()
        defer { lock.unlock() }
        return lifetime
    }

    // MARK: model servers

    private func pollModelServers() {
        lock.lock()
        let labels = Set((latest?.procs ?? []).filter { $0.model }.map { $0.label.lowercased() })
        lock.unlock()

        var found: [LoadedModel] = []
        let group = DispatchGroup()
        let flock = NSLock()

        if labels.contains(where: { $0.hasPrefix("ollama") }), let url = URL(string: opts.ollamaURL + "/api/ps") {
            group.enter()
            fetchJSON(url) { obj in
                defer { group.leave() }
                guard let models = (obj as? [String: Any])?["models"] as? [[String: Any]] else { return }
                let items = models.map { m -> LoadedModel in
                    let d = m["details"] as? [String: Any]
                    let detail = [d?["parameter_size"] as? String, d?["quantization_level"] as? String]
                        .compactMap { $0 }.joined(separator: " · ")
                    return LoadedModel(server: "Ollama", name: (m["name"] as? String) ?? "?",
                                       detail: detail.isEmpty ? nil : detail,
                                       vramBytes: (m["size_vram"] as? NSNumber)?.int64Value,
                                       until: m["expires_at"] as? String)
                }
                flock.lock(); found += items; flock.unlock()
            }
        }
        if labels.contains(where: { $0.hasPrefix("lm studio") || $0.hasPrefix("lms") || $0.hasPrefix("llmster") }),
           let url = URL(string: opts.lmstudioURL + "/api/v0/models") {
            group.enter()
            fetchJSON(url) { obj in
                defer { group.leave() }
                guard let data = (obj as? [String: Any])?["data"] as? [[String: Any]] else { return }
                let items = data.filter { ($0["state"] as? String) == "loaded" }.map { m -> LoadedModel in
                    let detail = [m["arch"] as? String, m["quantization"] as? String].compactMap { $0 }
                        .joined(separator: " · ")
                    return LoadedModel(server: "LM Studio", name: (m["id"] as? String) ?? "?",
                                       detail: detail.isEmpty ? nil : detail, vramBytes: nil, until: nil)
                }
                flock.lock(); found += items; flock.unlock()
            }
        }
        // oMLX's /health needs no API key. It names the default model and how many are loaded,
        // not which ones, so the default is shown as such.
        if labels.contains(where: { $0.hasPrefix("omlx") }), let url = URL(string: opts.omlxURL + "/health") {
            group.enter()
            fetchJSON(url) { obj in
                defer { group.leave() }
                guard let h = obj as? [String: Any], let pool = h["engine_pool"] as? [String: Any],
                      let n = (pool["loaded_count"] as? NSNumber)?.intValue, n > 0 else { return }
                let total = (pool["model_count"] as? NSNumber)?.intValue
                let name = (h["default_model"] as? String).map { "\($0) (default)" } ?? "\(n) model\(n == 1 ? "" : "s")"
                let detail = "\(n)" + (total.map { " of \($0)" } ?? "") + " loaded"
                let item = LoadedModel(server: "oMLX", name: name, detail: detail,
                                       vramBytes: (pool["current_model_memory"] as? NSNumber)?.int64Value, until: nil)
                flock.lock(); found.append(item); flock.unlock()
            }
        }
        group.wait()
        lock.lock()
        loaded = found.sorted { ($0.server, $0.name) < ($1.server, $1.name) }
        lock.unlock()
    }

    private func fetchJSON(_ url: URL, _ done: @escaping (Any?) -> Void) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            guard let data, (resp as? HTTPURLResponse)?.statusCode == 200 else { return done(nil) }
            done(try? JSONSerialization.jsonObject(with: data))
        }.resume()
    }

    // MARK: host

    static func hostInfo() -> HostInfo {
        func sysctlString(_ name: String) -> String {
            var size = 0
            sysctlbyname(name, nil, &size, nil, 0)
            var buf = [CChar](repeating: 0, count: max(size, 1))
            sysctlbyname(name, &buf, &size, nil, 0)
            return String(cString: buf)
        }
        var pbuf = [CChar](repeating: 0, count: 128)
        let product = pt_product_name(&pbuf, Int32(pbuf.count)) > 0 ? String(cString: pbuf) : sysctlString("hw.model")
        var used: UInt64 = 0, total: UInt64 = 0
        _ = pt_mem(&used, &total)
        let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        return HostInfo(product: product, chip: sysctlString("machdep.cpu.brand_string"), memBytes: total,
                        hostname: name, cores: ProcessInfo.processInfo.processorCount)
    }
}
