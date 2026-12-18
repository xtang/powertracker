import Foundation

/// JSON-safe number: rounds, and turns NaN/inf into null. Goes through a decimal so the JSON
/// says 0.33, not 0.33000000000000002.
private func num(_ x: Double, _ digits: Int = 2) -> Any {
    guard x.isFinite else { return NSNull() }
    let p = pow(10.0, Double(digits))
    return NSDecimalNumber(string: String((x * p).rounded() / p))
}

private func wh(_ joules: Double) -> Double { joules / 3600 }

extension Energy {
    func json() -> [String: Any] {
        [
            "secs": num(secs, 0),
            "wh": num(wh(sysJ), 3),
            "model_wh": num(wh(modelJ), 3),
            "model_direct_wh": num(wh(modelDirectJ), 3),
            "base_wh": num(wh(baseJ), 3),
            "cpu_wh": num(wh(cpuJ), 3),
            "gpu_wh": num(wh(gpuJ), 3),
            "ane_wh": num(wh(aneJ), 3),
            "dram_wh": num(wh(dramJ), 3),
            "avg_w": secs > 0 ? num(sysJ / secs) : NSNull(),
            "avg_model_w": secs > 0 ? num(modelJ / secs) : NSNull(),
            "peak_w": num(sysMax),
            "gpu_util": secs > 0 ? num(gpuUtilSecs / secs, 3) : NSNull(),
        ]
    }
}

extension ModelUse {
    func json() -> [String: Any] {
        [
            "name": name, "requests": requests, "prompt_tokens": promptTokens, "cached_tokens": cachedTokens,
            "completion_tokens": completionTokens, "prefill_s": num(prefillSecs, 1), "generation_s": num(generationSecs, 1),
            "wh": num(wh(joules), 4), "prefill_wh": num(wh(prefillJ), 4), "generation_wh": num(wh(generationJ), 4),
        ]
    }
}

extension LLMStats {
    func json() -> [String: Any] {
        ["source": "oMLX", "total": total.json(), "models": models.map { $0.json() }, "hours": hours,
         "idle_wh": num(wh(idleJ), 4), "skipped_requests": skippedRequests]
    }
}

final class API {
    let tracker: Tracker
    let cal = Calendar.current

    init(tracker: Tracker) { self.tracker = tracker }

    func route(_ r: HTTPRequest) -> HTTPResponse {
        switch r.path {
        case "/", "/index.html": return .text(dashboardHTML, type: "text/html; charset=utf-8")
        case "/api/live": return .json(live(since: Double(r.query["since"] ?? "") ?? 0))
        case "/api/summary": return .json(summary())
        case "/api/range":
            guard let spec = RangeSpec(r.query["range"] ?? "24h", cal: cal) else {
                return .text("unknown range\n", status: 400)
            }
            return .json(range(spec))
        case "/api/export.csv":
            guard let spec = RangeSpec(r.query["range"] ?? "30d", cal: cal) else {
                return .text("unknown range\n", status: 400)
            }
            return .text(csv(spec), type: "text/csv; charset=utf-8")
        case "/metrics": return .text(metrics(), type: "text/plain; version=0.0.4; charset=utf-8")
        case "/healthz": return .text("ok\n")
        default: return .text("not found\n", status: 404)
        }
    }

    // MARK: /api/live

    private func live(since: Double) -> [String: Any] {
        let snap = tracker.snapshot(since: max(since, Date().timeIntervalSince1970 - 3600))
        var out: [String: Any] = [
            "ts": num(Date().timeIntervalSince1970, 3),
            "interval": tracker.opts.interval,
            "sys_source": tracker.hasSMCPower ? "smc" : "estimate",
            "points": snap.points.map { p in
                [num(p.ts, 3), num(p.sys), num(p.model), num(p.cpu), num(p.gpu), num(p.ane),
                 p.dram.map { num($0) } ?? NSNull(), num(p.base)]
            },
            "loaded": snap.loaded.map { m -> [String: Any] in
                ["server": m.server, "name": m.name, "detail": m.detail ?? NSNull(),
                 "vram": m.vramBytes.map { $0 as Any } ?? NSNull(), "until": m.until ?? NSNull()]
            },
        ]
        if let s = snap.latest {
            out["now"] = [
                "sys": num(s.sysW), "cpu": num(s.cpuW), "gpu": num(s.gpuW), "ane": num(s.aneW),
                "dram": s.dramOK ? num(s.dramW) : NSNull(), "cpu_source": s.cpuSource.rawValue,
                "model": num(s.modelW), "model_direct": num(s.modelDirectW),
                "base": num(s.baseW), "gpu_util": num(s.gpuUtil, 3),
                "cpu_util": num(s.cpuUtil, 3), "mem_used": s.memUsed, "mem_total": s.memTotal,
            ]
            let me = getpid()
            out["tracker_w"] = num(s.procs.first { $0.pid == me }?.watts ?? 0, 3)
            // Top consumers, plus every model server even when idle.
            var shown = Array(s.procs.prefix(12))
            for p in s.procs where p.model && !shown.contains(where: { $0.pid == p.pid }) { shown.append(p) }
            out["procs"] = shown.map { p -> [String: Any] in
                ["pid": p.pid, "label": p.label, "model": p.model, "hint": p.hint ?? NSNull(),
                 "cpu_w": num(p.cpuW, 4), "gpu_w": num(p.gpuW, 4), "gpu_busy": num(p.gpuBusy, 3), "mem": p.memBytes]
            }
        } else {
            out["now"] = NSNull()
            out["procs"] = []
        }
        return out
    }

    // MARK: /api/summary

    private func summary() -> [String: Any] {
        let now = Date()
        let t = now.timeIntervalSince1970
        let today = cal.startOfDay(for: now)
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let month = cal.dateInterval(of: .month, for: now)!
        let h = tracker.host

        let monthE = tracker.totals(from: month.start.timeIntervalSince1970, to: t)
        var projected: Any = NSNull()
        if monthE.secs > 3600 {  // need some data before extrapolating
            projected = num(wh(monthE.sysJ / monthE.secs * month.duration), 1)
        }
        return [
            "host": [
                "product": h.product, "chip": h.chip, "memory": h.memBytes, "hostname": h.hostname, "cores": h.cores,
            ],
            "price": tracker.opts.price.map { num($0, 6) } ?? NSNull(),
            "currency": tracker.opts.currency,
            "sys_source": tracker.hasSMCPower ? "smc" : "estimate",
            "today": tracker.totals(from: today.timeIntervalSince1970, to: t).json(),
            "yesterday": tracker.totals(from: yesterday.timeIntervalSince1970, to: today.timeIntervalSince1970).json(),
            "month": monthE.json(),
            "month_projected_wh": projected,
            "since": tracker.store.firstTimestamp().map { $0 as Any } ?? NSNull(),
            "uptime": num(now.timeIntervalSince(tracker.started), 0),
        ]
    }

    // MARK: /api/range

    struct RangeSpec {
        let key: String
        let from: Date
        let to: Date
        let lineBucket: Int64
        let bars: [DateInterval]
        let barUnit: String

        init?(_ key: String, cal: Calendar) {
            let now = Date()
            self.key = key
            self.to = now
            let today = cal.startOfDay(for: now)
            func days(_ n: Int) -> [DateInterval] {
                (0..<n).reversed().map { i in
                    let s = cal.date(byAdding: .day, value: -i, to: today)!
                    return DateInterval(start: s, end: cal.date(byAdding: .day, value: 1, to: s)!)
                }
            }
            switch key {
            case "24h":
                from = now.addingTimeInterval(-86400)
                lineBucket = 120
                let hour = cal.dateInterval(of: .hour, for: now)!.start
                bars = (0..<24).reversed().map { i in
                    let s = cal.date(byAdding: .hour, value: -i, to: hour)!
                    return DateInterval(start: s, duration: 3600)
                }
                barUnit = "hour"
            case "7d": bars = days(7); from = bars[0].start; lineBucket = 900; barUnit = "day"
            case "30d": bars = days(30); from = bars[0].start; lineBucket = 3600; barUnit = "day"
            case "90d": bars = days(90); from = bars[0].start; lineBucket = 3 * 3600; barUnit = "day"
            default: return nil
            }
        }
    }

    private func range(_ r: RangeSpec) -> [String: Any] {
        let from = r.from.timeIntervalSince1970, to = r.to.timeIntervalSince1970
        let totals = tracker.totals(from: from, to: to)

        // Line: average power per bucket; null where we have < 20% coverage (tracker not running).
        let rows = tracker.store.series(from: from, to: to, bucket: r.lineBucket)
        var byT: [Int64: Energy] = [:]
        for row in rows { byT[row.t] = row.e }
        var t: [Any] = [], sys: [Any] = [], model: [Any] = [], cpu: [Any] = [], gpu: [Any] = []
        var ane: [Any] = [], dram: [Any] = [], peak: [Any] = [], util: [Any] = [], base: [Any] = []
        var b = Int64(from) - Int64(from) % r.lineBucket
        let nowMinute = Int64(to) - Int64(to) % 60
        while b < Int64(to) {
            t.append(b)
            // The newest bucket is still filling up: judge it against the time elapsed so far.
            let span = Double(min(r.lineBucket, max(60, nowMinute - b)))
            if let e = byT[b], e.secs >= 0.2 * span {
                sys.append(num(e.sysJ / e.secs)); model.append(num(e.modelJ / e.secs))
                cpu.append(num(e.cpuJ / e.secs)); gpu.append(num(e.gpuJ / e.secs))
                ane.append(num(e.aneJ / e.secs)); dram.append(num(e.dramJ / e.secs))
                peak.append(num(e.sysMax)); util.append(num(e.gpuUtilSecs / e.secs, 3))
                base.append(num(e.baseJ / e.secs))
            } else {
                sys.append(NSNull()); model.append(NSNull()); cpu.append(NSNull()); gpu.append(NSNull())
                ane.append(NSNull()); dram.append(NSNull()); peak.append(NSNull()); util.append(NSNull())
                base.append(NSNull())
            }
            b += r.lineBucket
        }

        let bars = r.bars.map { iv -> [String: Any] in
            let e = tracker.totals(from: iv.start.timeIntervalSince1970, to: iv.end.timeIntervalSince1970)
            return ["start": iv.start.timeIntervalSince1970, "end": iv.end.timeIntervalSince1970,
                    "wh": num(wh(e.sysJ), 3), "model_wh": num(wh(e.modelJ), 3), "base_wh": num(wh(e.baseJ), 3),
                    "secs": num(e.secs, 0)]
        }

        let procs = tracker.store.processes(from: from, to: to, limit: 15).map { p -> [String: Any] in
            ["label": p.label, "model": p.model, "cpu_wh": num(wh(p.cpuJ), 3), "gpu_wh": num(wh(p.gpuJ), 3)]
        }

        let llm = OMLXUsage.stats(store: tracker.store, path: tracker.opts.omlxUsagePath, from: from, to: to)

        return [
            "range": r.key, "from": from, "to": to,
            "totals": totals.json(),
            "llm": llm.map { $0.json() as Any } ?? NSNull(),
            "line": ["bucket": r.lineBucket, "t": t, "sys": sys, "model": model, "cpu": cpu, "gpu": gpu,
                     "ane": ane, "dram": dram, "peak": peak, "gpu_util": util, "base": base],
            "bars": ["unit": r.barUnit, "items": bars],
            "procs": procs,
        ]
    }

    // MARK: /api/export.csv

    private func csv(_ r: RangeSpec) -> String {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        var s = "minute,seconds_measured,system_wh,idle_floor_wh,model_servers_wh,model_servers_measured_wh,cpu_wh,gpu_wh,ane_wh,dram_wh,avg_system_w,peak_system_w,gpu_util\n"
        tracker.store.minuteRows(from: r.from.timeIntervalSince1970, to: r.to.timeIntervalSince1970) { ts, e in
            let d = Date(timeIntervalSince1970: TimeInterval(ts))
            let avg = e.secs > 0 ? e.sysJ / e.secs : 0
            let util = e.secs > 0 ? e.gpuUtilSecs / e.secs : 0
            s += "\(iso.string(from: d)),\(Int(e.secs)),"
            s += [wh(e.sysJ), wh(e.baseJ), wh(e.modelJ), wh(e.modelDirectJ), wh(e.cpuJ), wh(e.gpuJ), wh(e.aneJ), wh(e.dramJ)]
                .map { String(format: "%.4f", $0) }.joined(separator: ",")
            s += String(format: ",%.2f,%.2f,%.3f\n", avg, e.sysMax, util)
        }
        return s
    }

    // MARK: /metrics (Prometheus)

    private func metrics() -> String {
        func esc(_ v: String) -> String {
            v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        func f(_ x: Double) -> String { x.isFinite ? String(format: "%.4f", x) : "NaN" }
        let snap = tracker.snapshot(since: .infinity)
        let life = tracker.lifetimeEnergy()
        var m = ""
        if let s = snap.latest {
            m += "# HELP powertracker_power_watts Power draw over the last sampling interval.\n"
            m += "# TYPE powertracker_power_watts gauge\n"
            for (k, v) in [("system", s.sysW), ("cpu", s.cpuW), ("gpu", s.gpuW), ("ane", s.aneW),
                           ("dram", s.dramW), ("model_servers", s.modelW), ("model_servers_measured", s.modelDirectW),
                           ("idle_floor", s.baseW)] where k != "dram" || s.dramOK {
                m += "powertracker_power_watts{source=\"\(k)\"} \(f(v))\n"
            }
            m += "# HELP powertracker_gpu_utilization_ratio Share of time the GPU was busy (0-1).\n"
            m += "# TYPE powertracker_gpu_utilization_ratio gauge\n"
            m += "powertracker_gpu_utilization_ratio \(f(s.gpuUtil))\n"
            m += "# HELP powertracker_cpu_utilization_ratio CPU utilization across all cores (0-1).\n"
            m += "# TYPE powertracker_cpu_utilization_ratio gauge\n"
            m += "powertracker_cpu_utilization_ratio \(f(s.cpuUtil))\n"
            m += "# HELP powertracker_memory_used_bytes Memory used (app + wired + compressed).\n"
            m += "# TYPE powertracker_memory_used_bytes gauge\n"
            m += "powertracker_memory_used_bytes \(s.memUsed)\n"
            m += "# HELP powertracker_process_power_watts CPU + attributed GPU power of the top processes.\n"
            m += "# TYPE powertracker_process_power_watts gauge\n"
            var shown = Array(s.procs.prefix(10))
            for p in s.procs where p.model && !shown.contains(where: { $0.pid == p.pid }) { shown.append(p) }
            for p in shown {
                m += "powertracker_process_power_watts{process=\"\(esc(p.label))\",pid=\"\(p.pid)\",model_server=\"\(p.model)\"} \(f(p.watts))\n"
            }
        }
        m += "# HELP powertracker_energy_joules_total Energy measured since the tracker started.\n"
        m += "# TYPE powertracker_energy_joules_total counter\n"
        for (k, v) in [("system", life.sysJ), ("cpu", life.cpuJ), ("gpu", life.gpuJ), ("ane", life.aneJ),
                       ("dram", life.dramJ), ("model_servers", life.modelJ),
                       ("model_servers_measured", life.modelDirectJ), ("idle_floor", life.baseJ)] {
            m += "powertracker_energy_joules_total{source=\"\(k)\"} \(f(v))\n"
        }
        return m
    }
}
