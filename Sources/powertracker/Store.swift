import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Energy accumulated over some span. Joules in, watt-hours out.
struct Energy {
    var secs = 0.0          // seconds actually measured
    var sysJ = 0.0, cpuJ = 0.0, gpuJ = 0.0, aneJ = 0.0, dramJ = 0.0
    var modelJ = 0.0        // model servers incl. their share of load overhead
    var modelDirectJ = 0.0  // model servers, measured CPU + GPU only
    var baseJ = 0.0         // idle floor
    var sysFloor = Double.infinity  // lowest 10-second average system power seen in the span
    var sysMax = 0.0
    var gpuUtilSecs = 0.0   // Σ util × dt
    var cpuUtilSecs = 0.0
    var memUsedMax = 0.0

    mutating func add(_ s: Sample) {
        secs += s.dt
        sysJ += s.sysW * s.dt
        cpuJ += s.cpuW * s.dt
        gpuJ += s.gpuW * s.dt
        aneJ += s.aneW * s.dt
        dramJ += s.dramW * s.dt
        modelJ += s.modelW * s.dt
        modelDirectJ += s.modelDirectW * s.dt
        baseJ += min(s.baseW, s.sysW) * s.dt
        sysMax = max(sysMax, s.sysW)
        gpuUtilSecs += s.gpuUtil * s.dt
        cpuUtilSecs += s.cpuUtil * s.dt
        memUsedMax = max(memUsedMax, Double(s.memUsed))
    }

    mutating func add(_ o: Energy) {
        secs += o.secs
        sysJ += o.sysJ; cpuJ += o.cpuJ; gpuJ += o.gpuJ; aneJ += o.aneJ; dramJ += o.dramJ; modelJ += o.modelJ
        modelDirectJ += o.modelDirectJ; baseJ += o.baseJ
        sysMax = max(sysMax, o.sysMax)
        sysFloor = min(sysFloor, o.sysFloor)
        gpuUtilSecs += o.gpuUtilSecs; cpuUtilSecs += o.cpuUtilSecs
        memUsedMax = max(memUsedMax, o.memUsedMax)
    }
}

struct ProcEnergy {
    var model: Bool
    var cpuJ: Double
    var gpuJ: Double
}

enum StoreError: Error, CustomStringConvertible {
    case sqlite(String)
    var description: String { if case .sqlite(let m) = self { return m }; return "" }
}

final class Store {
    private var db: OpaquePointer?

    init(path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            throw StoreError.sqlite("cannot open \(path): \(String(cString: sqlite3_errmsg(db)))")
        }
        sqlite3_busy_timeout(db, 5000)
        try exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS minutes(
              ts INTEGER PRIMARY KEY,           -- unix seconds, start of the minute
              secs REAL NOT NULL DEFAULT 0,     -- seconds measured within it
              sys_j REAL NOT NULL DEFAULT 0, cpu_j REAL NOT NULL DEFAULT 0, gpu_j REAL NOT NULL DEFAULT 0,
              ane_j REAL NOT NULL DEFAULT 0, dram_j REAL NOT NULL DEFAULT 0, model_j REAL NOT NULL DEFAULT 0,
              sys_max REAL NOT NULL DEFAULT 0,
              gpu_util_s REAL NOT NULL DEFAULT 0, cpu_util_s REAL NOT NULL DEFAULT 0,
              mem_used_max REAL NOT NULL DEFAULT 0,
              model_direct_j REAL NOT NULL DEFAULT 0,
              base_j REAL NOT NULL DEFAULT 0,
              sys_floor REAL NOT NULL DEFAULT 0  -- lowest 10 s average power in the minute (0 = unknown)
            );
            CREATE TABLE IF NOT EXISTS proc_hours(
              hour INTEGER NOT NULL,            -- unix seconds, start of the hour
              label TEXT NOT NULL,
              model INTEGER NOT NULL DEFAULT 0,
              cpu_j REAL NOT NULL DEFAULT 0,
              gpu_j REAL NOT NULL DEFAULT 0,
              PRIMARY KEY(hour, label)
            );
            """)
        try migrate()
    }

    /// Adds columns introduced after a database was created.
    private func migrate() throws {
        var have = Set<String>()
        if let st = prepare("PRAGMA table_info(minutes)") {
            while sqlite3_step(st) == SQLITE_ROW { have.insert(String(cString: sqlite3_column_text(st, 1))) }
            sqlite3_finalize(st)
        }
        for col in ["model_direct_j", "base_j", "sys_floor"] where !have.contains(col) {
            try exec("ALTER TABLE minutes ADD COLUMN \(col) REAL NOT NULL DEFAULT 0")
        }
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw StoreError.sqlite(msg)
        }
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var st: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &st, nil) != SQLITE_OK {
            log("sqlite prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return nil
        }
        return st
    }

    // MARK: writes

    func addMinute(ts: Int64, _ e: Energy, procs: [String: ProcEnergy]) {
        let hour = ts - ts % 3600
        _ = try? exec("BEGIN")
        if let st = prepare("""
            INSERT INTO minutes(ts,secs,sys_j,cpu_j,gpu_j,ane_j,dram_j,model_j,sys_max,gpu_util_s,cpu_util_s,mem_used_max,
                                model_direct_j,base_j,sys_floor)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(ts) DO UPDATE SET
              secs=secs+excluded.secs, sys_j=sys_j+excluded.sys_j, cpu_j=cpu_j+excluded.cpu_j,
              gpu_j=gpu_j+excluded.gpu_j, ane_j=ane_j+excluded.ane_j, dram_j=dram_j+excluded.dram_j,
              model_j=model_j+excluded.model_j, sys_max=max(sys_max,excluded.sys_max),
              gpu_util_s=gpu_util_s+excluded.gpu_util_s, cpu_util_s=cpu_util_s+excluded.cpu_util_s,
              mem_used_max=max(mem_used_max,excluded.mem_used_max),
              model_direct_j=model_direct_j+excluded.model_direct_j, base_j=base_j+excluded.base_j,
              sys_floor=CASE WHEN excluded.sys_floor > 0 AND (sys_floor = 0 OR excluded.sys_floor < sys_floor)
                             THEN excluded.sys_floor ELSE sys_floor END
            """) {
            sqlite3_bind_int64(st, 1, ts)
            for (i, v) in [e.secs, e.sysJ, e.cpuJ, e.gpuJ, e.aneJ, e.dramJ, e.modelJ, e.sysMax,
                           e.gpuUtilSecs, e.cpuUtilSecs, e.memUsedMax, e.modelDirectJ, e.baseJ,
                           e.sysFloor.isFinite ? e.sysFloor : 0].enumerated() {
                sqlite3_bind_double(st, Int32(i + 2), v)
            }
            if sqlite3_step(st) != SQLITE_DONE { log("sqlite insert minute: \(String(cString: sqlite3_errmsg(db)))") }
            sqlite3_finalize(st)
        }
        if let st = prepare("""
            INSERT INTO proc_hours(hour,label,model,cpu_j,gpu_j) VALUES(?,?,?,?,?)
            ON CONFLICT(hour,label) DO UPDATE SET
              model=max(model,excluded.model), cpu_j=cpu_j+excluded.cpu_j, gpu_j=gpu_j+excluded.gpu_j
            """) {
            for (label, p) in procs {
                // Skip background noise (< 0.1 W averaged over the minute) unless it's a model server.
                guard p.model || p.cpuJ + p.gpuJ >= 6 else { continue }
                sqlite3_reset(st)
                sqlite3_bind_int64(st, 1, hour)
                sqlite3_bind_text(st, 2, label, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(st, 3, p.model ? 1 : 0)
                sqlite3_bind_double(st, 4, p.cpuJ)
                sqlite3_bind_double(st, 5, p.gpuJ)
                if sqlite3_step(st) != SQLITE_DONE { log("sqlite insert proc: \(String(cString: sqlite3_errmsg(db)))") }
            }
            sqlite3_finalize(st)
        }
        _ = try? exec("COMMIT")
    }

    // MARK: reads

    func totals(from: Double, to: Double) -> Energy {
        var e = Energy()
        guard let st = prepare("""
            SELECT coalesce(sum(secs),0), coalesce(sum(sys_j),0), coalesce(sum(cpu_j),0), coalesce(sum(gpu_j),0),
                   coalesce(sum(ane_j),0), coalesce(sum(dram_j),0), coalesce(sum(model_j),0), coalesce(max(sys_max),0),
                   coalesce(sum(gpu_util_s),0), coalesce(sum(cpu_util_s),0), coalesce(max(mem_used_max),0),
                   coalesce(sum(model_direct_j),0), coalesce(sum(base_j),0)
            FROM minutes WHERE ts >= ? AND ts < ?
            """) else { return e }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(from))
        sqlite3_bind_int64(st, 2, Int64(to))
        if sqlite3_step(st) == SQLITE_ROW {
            e.secs = sqlite3_column_double(st, 0)
            e.sysJ = sqlite3_column_double(st, 1)
            e.cpuJ = sqlite3_column_double(st, 2)
            e.gpuJ = sqlite3_column_double(st, 3)
            e.aneJ = sqlite3_column_double(st, 4)
            e.dramJ = sqlite3_column_double(st, 5)
            e.modelJ = sqlite3_column_double(st, 6)
            e.sysMax = sqlite3_column_double(st, 7)
            e.gpuUtilSecs = sqlite3_column_double(st, 8)
            e.cpuUtilSecs = sqlite3_column_double(st, 9)
            e.memUsedMax = sqlite3_column_double(st, 10)
            e.modelDirectJ = sqlite3_column_double(st, 11)
            e.baseJ = sqlite3_column_double(st, 12)
        }
        return e
    }

    /// Energy grouped into fixed buckets aligned to `bucket` seconds.
    func series(from: Double, to: Double, bucket: Int64) -> [(t: Int64, e: Energy)] {
        var out: [(Int64, Energy)] = []
        guard let st = prepare("""
            SELECT (ts / ?1) * ?1 AS b, sum(secs), sum(sys_j), sum(cpu_j), sum(gpu_j), sum(ane_j), sum(dram_j),
                   sum(model_j), max(sys_max), sum(gpu_util_s), sum(base_j)
            FROM minutes WHERE ts >= ?2 AND ts < ?3 GROUP BY b ORDER BY b
            """) else { return out }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, bucket)
        sqlite3_bind_int64(st, 2, Int64(from))
        sqlite3_bind_int64(st, 3, Int64(to))
        while sqlite3_step(st) == SQLITE_ROW {
            var e = Energy()
            e.secs = sqlite3_column_double(st, 1)
            e.sysJ = sqlite3_column_double(st, 2)
            e.cpuJ = sqlite3_column_double(st, 3)
            e.gpuJ = sqlite3_column_double(st, 4)
            e.aneJ = sqlite3_column_double(st, 5)
            e.dramJ = sqlite3_column_double(st, 6)
            e.modelJ = sqlite3_column_double(st, 7)
            e.sysMax = sqlite3_column_double(st, 8)
            e.gpuUtilSecs = sqlite3_column_double(st, 9)
            e.baseJ = sqlite3_column_double(st, 10)
            out.append((sqlite3_column_int64(st, 0), e))
        }
        return out
    }

    func processes(from: Double, to: Double, limit: Int) -> [(label: String, model: Bool, cpuJ: Double, gpuJ: Double)] {
        var out: [(String, Bool, Double, Double)] = []
        guard let st = prepare("""
            SELECT label, max(model), sum(cpu_j), sum(gpu_j) FROM proc_hours
            WHERE hour >= ? AND hour < ? GROUP BY label ORDER BY sum(cpu_j + gpu_j) DESC LIMIT ?
            """) else { return out }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(from) - Int64(from) % 3600)
        sqlite3_bind_int64(st, 2, Int64(to))
        sqlite3_bind_int(st, 3, Int32(limit))
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((String(cString: sqlite3_column_text(st, 0)), sqlite3_column_int(st, 1) != 0,
                        sqlite3_column_double(st, 2), sqlite3_column_double(st, 3)))
        }
        return out
    }

    /// Seconds measured and model-server energy, per clock hour.
    func hourly(from: Double, to: Double) -> [Int64: (secs: Double, modelJ: Double)] {
        var out: [Int64: (Double, Double)] = [:]
        guard let st = prepare("""
            SELECT (ts / 3600) * 3600 AS h, sum(secs), sum(model_j) FROM minutes WHERE ts >= ? AND ts < ? GROUP BY h
            """) else { return out }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(from))
        sqlite3_bind_int64(st, 2, Int64(to))
        while sqlite3_step(st) == SQLITE_ROW {
            out[sqlite3_column_int64(st, 0)] = (sqlite3_column_double(st, 1), sqlite3_column_double(st, 2))
        }
        return out
    }

    /// Per hour: measured CPU + GPU energy of all model servers, and of those whose label starts with `prefix`.
    func modelProcHours(from: Double, to: Double, prefix: String) -> [Int64: (all: Double, matching: Double)] {
        var out: [Int64: (Double, Double)] = [:]
        guard let st = prepare("""
            SELECT hour, sum(cpu_j + gpu_j), sum(CASE WHEN lower(label) LIKE ? THEN cpu_j + gpu_j ELSE 0 END)
            FROM proc_hours WHERE model = 1 AND hour >= ? AND hour < ? GROUP BY hour
            """) else { return out }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, prefix.lowercased() + "%", -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(st, 2, Int64(from))
        sqlite3_bind_int64(st, 3, Int64(to))
        while sqlite3_step(st) == SQLITE_ROW {
            out[sqlite3_column_int64(st, 0)] = (sqlite3_column_double(st, 1), sqlite3_column_double(st, 2))
        }
        return out
    }

    /// Lowest 10-second average system power since `from`.
    func idleFloor(from: Double) -> Double? {
        guard let st = prepare("SELECT min(sys_floor) FROM minutes WHERE ts >= ? AND sys_floor > 0") else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(from))
        guard sqlite3_step(st) == SQLITE_ROW, sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(st, 0)
    }

    func firstTimestamp() -> Double? {
        guard let st = prepare("SELECT min(ts) FROM minutes") else { return nil }
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_ROW, sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(st, 0)
    }

    /// Raw minute rows for CSV export.
    func minuteRows(from: Double, to: Double, _ each: (Int64, Energy) -> Void) {
        guard let st = prepare("""
            SELECT ts, secs, sys_j, cpu_j, gpu_j, ane_j, dram_j, model_j, sys_max, gpu_util_s, model_direct_j, base_j
            FROM minutes WHERE ts >= ? AND ts < ? ORDER BY ts
            """) else { return }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, Int64(from))
        sqlite3_bind_int64(st, 2, Int64(to))
        while sqlite3_step(st) == SQLITE_ROW {
            var e = Energy()
            e.secs = sqlite3_column_double(st, 1)
            e.sysJ = sqlite3_column_double(st, 2)
            e.cpuJ = sqlite3_column_double(st, 3)
            e.gpuJ = sqlite3_column_double(st, 4)
            e.aneJ = sqlite3_column_double(st, 5)
            e.dramJ = sqlite3_column_double(st, 6)
            e.modelJ = sqlite3_column_double(st, 7)
            e.sysMax = sqlite3_column_double(st, 8)
            e.gpuUtilSecs = sqlite3_column_double(st, 9)
            e.modelDirectJ = sqlite3_column_double(st, 10)
            e.baseJ = sqlite3_column_double(st, 11)
            each(sqlite3_column_int64(st, 0), e)
        }
    }
}

func log(_ s: String) {
    let f = ISO8601DateFormatter()
    FileHandle.standardError.write("\(f.string(from: Date())) \(s)\n".data(using: .utf8)!)
}
