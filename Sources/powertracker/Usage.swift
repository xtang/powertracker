import Foundation
import SQLite3

/// Requests, tokens and energy of one model (or of all of them) over a span.
struct ModelUse {
    var name: String
    var requests = 0
    var promptTokens = 0
    var cachedTokens = 0       // prompt tokens served from oMLX's prefix cache
    var completionTokens = 0
    var prefillSecs = 0.0
    var generationSecs = 0.0
    var prefillJ = 0.0         // energy put down to reading the prompt
    var generationJ = 0.0      // energy put down to writing the answer
    var joules: Double { prefillJ + generationJ }

    mutating func add(_ o: ModelUse) {
        requests += o.requests; promptTokens += o.promptTokens; cachedTokens += o.cachedTokens
        completionTokens += o.completionTokens; prefillSecs += o.prefillSecs; generationSecs += o.generationSecs
        prefillJ += o.prefillJ; generationJ += o.generationJ
    }
}

/// oMLX's request and token counts joined with the energy this tracker measured for oMLX.
struct LLMStats {
    var total = ModelUse(name: "all")
    var models: [ModelUse] = []
    var hours = 0              // measured hours that had requests
    var idleJ = 0.0            // oMLX energy in measured hours without requests
    var skippedRequests = 0    // requests in hours the tracker didn't measure (fully)
}

/// Reads oMLX's own usage history: requests and tokens per model per clock hour, which it keeps
/// in ~/.omlx/usage.sqlite3. This needs no API key.
enum OMLXUsage {
    struct Row {
        let hour: Int64, model: String
        let requests: Int, prompt: Int, completion: Int, cached: Int
        let prefillSecs: Double, generationSecs: Double
    }

    static func rows(path: String, from: Int64, to: Int64) -> [Row]? {
        guard FileManager.default.isReadableFile(atPath: path) else { return nil }
        // oMLX keeps the file in WAL mode but closes it between writes, which removes its -shm and
        // -wal files, and a read-only connection can't recreate them. Read it normally when oMLX has
        // it open; otherwise everything is in the main file, so read that as-is (immutable), never
        // writing to oMLX's files.
        let url = URL(fileURLWithPath: path).absoluteString
        for uri in [url + "?mode=ro", url + "?immutable=1"] {
            if let rows = query(uri: uri, from: from, to: to) { return rows }
        }
        return nil
    }

    private static func query(uri: String, from: Int64, to: Int64) -> [Row]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, """
            SELECT timestamp_hour, model_id, requests, prompt_tokens, completion_tokens, cached_tokens,
                   prefill_seconds, generation_seconds
            FROM model_usage_hourly WHERE timestamp_hour >= ? AND timestamp_hour < ?
            """, -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, from)
        sqlite3_bind_int64(st, 2, to)
        var out: [Row] = []
        var rc = sqlite3_step(st)
        while rc == SQLITE_ROW {
            out.append(Row(hour: sqlite3_column_int64(st, 0), model: String(cString: sqlite3_column_text(st, 1)),
                           requests: Int(sqlite3_column_int64(st, 2)), prompt: Int(sqlite3_column_int64(st, 3)),
                           completion: Int(sqlite3_column_int64(st, 4)), cached: Int(sqlite3_column_int64(st, 5)),
                           prefillSecs: sqlite3_column_double(st, 6), generationSecs: sqlite3_column_double(st, 7)))
            rc = sqlite3_step(st)
        }
        return rc == SQLITE_DONE ? out : nil
    }

    /// Every clock hour that overlaps [from, to) counts whole, since oMLX only keeps hourly totals.
    /// nil when there is no oMLX usage history on this Mac.
    static func stats(store: Store, path: String, from: Double, to: Double, now: Double = Date().timeIntervalSince1970) -> LLMStats? {
        let h0 = Int64(from) - Int64(from) % 3600
        let h1 = Int64(to)
        guard let rows = rows(path: path, from: h0, to: h1) else { return nil }
        let energy = store.hourly(from: Double(h0), to: Double(h1))
        let procs = store.modelProcHours(from: Double(h0), to: Double(h1), prefix: "omlx")
        var byHour: [Int64: [Row]] = [:]
        for r in rows { byHour[r.hour, default: []].append(r) }

        var s = LLMStats()
        var models: [String: ModelUse] = [:]
        for h in Set(energy.keys).union(byHour.keys).sorted() {
            let hrRows = byHour[h] ?? []
            let requests = hrRows.reduce(0) { $0 + $1.requests }
            // Use only hours the tracker measured through, so energy and requests cover the same time.
            // The latest minute isn't stored yet, hence the slack.
            let span = Double(min(3600, max(0, Int64(now) - h)))
            guard let e = energy[h], span > 0, e.secs >= 0.9 * span - 90 else {
                s.skippedRequests += requests
                continue
            }
            // oMLX's part of the model-server energy, if other model servers also ran that hour.
            var j = e.modelJ
            if let p = procs[h], p.all > 0 { j *= p.matching / p.all }
            guard requests > 0 else { s.idleJ += j; continue }
            s.hours += 1
            let busy = hrRows.reduce(0.0) { $0 + $1.prefillSecs + $1.generationSecs }
            for r in hrRows {
                // Between models by time busy; within a model, between prompt and answer by time in each.
                let t = r.prefillSecs + r.generationSecs
                let mj = busy > 0 ? j * t / busy : j * Double(r.requests) / Double(requests)
                let pj = t > 0 ? mj * r.prefillSecs / t : 0
                var m = models[r.model] ?? ModelUse(name: r.model)
                m.add(ModelUse(name: r.model, requests: r.requests, promptTokens: r.prompt, cachedTokens: r.cached,
                               completionTokens: r.completion, prefillSecs: r.prefillSecs,
                               generationSecs: r.generationSecs, prefillJ: pj, generationJ: mj - pj))
                models[r.model] = m
            }
        }
        s.models = models.values.sorted { $0.joules > $1.joules }
        for m in s.models { s.total.add(m) }
        return s
    }
}
