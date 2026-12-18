import CMacPower
import Foundation

struct ProcSample {
    let pid: Int32
    let label: String
    let model: Bool
    let hint: String?
    let cpuW: Double
    let gpuW: Double
    let gpuBusy: Double   // fraction of wall time this process kept the GPU busy
    let memBytes: UInt64
    // Energy over the interval, for accumulation.
    let cpuJ: Double
    let gpuJ: Double
    var watts: Double { cpuW + gpuW }
}

struct Sample {
    let ts: Double        // unix seconds at the end of the interval
    let dt: Double        // interval length, seconds
    let sysW: Double
    let sysEstimated: Bool  // true when the SMC has no PSTR and sys = sum of components
    let cpuW, gpuW, aneW, dramW: Double
    let cpuSource: CPUSource
    let procCPUW: Double      // sum of per-process CPU power (only processes we can read)
    let dramOK: Bool          // false when this chip's DRAM counter doesn't update (dramW is then 0)
    let modelDirectW: Double  // measured CPU + GPU of model-server processes
    // Filled in by the Tracker, which knows the idle floor:
    var baseW = 0.0           // idle floor at this moment
    var modelW = 0.0          // model servers' share of the load above the idle floor
    let gpuUtil: Double   // 0...1
    let cpuUtil: Double   // 0...1
    let memUsed: UInt64
    let memTotal: UInt64
    let procs: [ProcSample]   // every process that used energy, plus idle model servers
}

/// Where the CPU total comes from.
enum CPUSource: String {
    case ioreport    // the chip's "CPU Energy" counter
    case smc         // the SMC's CPU power-rail reading (PSVR), when that counter doesn't update
    case processes   // sum of per-process CPU energy, when neither is available
}

/// Takes one reading per call. Not thread-safe: drive it from one queue.
final class Sampler {
    private let ior: OpaquePointer?
    private let smc: OpaquePointer?
    private var classifier: Classifier

    private var lastNs: UInt64 = 0
    private var lastAbs: UInt64 = 0
    private var prevProc: [Int32: (start: UInt64, energy: UInt64, cpu: UInt64)] = [:]
    private var prevGPU: [UInt64: UInt64] = [:]
    private var prevTicks: (busy: UInt64, total: UInt64) = (0, 0)
    private var meta: [Int32: ProcMeta] = [:]
    private var procBuf = [pt_proc](repeating: pt_proc(), count: 16384)
    private var gpuBuf = [pt_gpu_client](repeating: pt_gpu_client(), count: 4096)

    let hasSMCPower: Bool
    let hasIOReport: Bool
    let hasCPURail: Bool
    private var lastPSTR: Double?

    init(extraPatterns: [String]) {
        ior = pt_ioreport_open()
        smc = pt_smc_open()
        classifier = Classifier(extra: extraPatterns)
        var f: Float = 0
        hasSMCPower = smc != nil && pt_smc_read_float(smc, "PSTR", &f) == 0
        hasCPURail = smc != nil && pt_smc_read_float(smc, "PSVR", &f) == 0
        hasIOReport = ior != nil
        _ = prime()
    }

    deinit {
        pt_ioreport_close(ior)
        pt_smc_close(smc)
    }

    /// Establish baselines; the next `sample()` measures from here.
    @discardableResult
    private func prime() -> Bool {
        var e = pt_energy()
        _ = pt_ioreport_sample(ior, &e)
        lastNs = pt_now_continuous_ns()
        lastAbs = pt_now_abs()
        var b: UInt64 = 0, t: UInt64 = 0
        if pt_cpu_ticks(&b, &t) == 0 { prevTicks = (b, t) }
        let n = Int(pt_list_procs(&procBuf, Int32(procBuf.count)))
        prevProc.removeAll(keepingCapacity: true)
        for p in procBuf.prefix(max(0, n)) { prevProc[p.pid] = (p.start_abstime, p.energy_nj, p.cpu_ns) }
        let g = Int(pt_gpu_clients(&gpuBuf, Int32(gpuBuf.count)))
        prevGPU.removeAll(keepingCapacity: true)
        for c in gpuBuf.prefix(max(0, g)) { prevGPU[c.entry_id] = c.gpu_ns }
        return true
    }

    func sample() -> Sample {
        let nowNs = pt_now_continuous_ns()
        let nowAbs = pt_now_abs()
        let dt = max(Double(nowNs &- lastNs) / 1e9, 1e-3)
        let sinceAbs = lastAbs
        lastNs = nowNs
        lastAbs = nowAbs

        // --- SoC energy ---------------------------------------------------------
        var e = pt_energy()
        _ = pt_ioreport_sample(ior, &e)
        let gpuW = e.gpu_j / dt, aneW = e.ane_j / dt, dramW = e.dram_j / dt
        // CPU and DRAM never draw exactly nothing, so a zero delta means the counter doesn't update
        // (seen on an M5 Max with macOS 27, where only the GPU counter advances).
        let dramOK = e.dram_j > 0

        // --- Whole-system power ---------------------------------------------------
        var pstr: Float = 0
        if hasSMCPower, pt_smc_read_float(smc, "PSTR", &pstr) == 0, pstr.isFinite, pstr > 0 { lastPSTR = Double(pstr) }
        // A failed read reuses the last good value; the component sum is only for Macs without PSTR.
        let gotPSTR = lastPSTR != nil
        // CPU from IOReport when it updates, otherwise from the SMC's CPU rail (PSVR). On the M5 Max
        // PSVR rose 23 W under a CPU-only load and 0.7 W under a GPU-only one.
        var cpuJ = e.cpu_j
        var cpuSource = CPUSource.ioreport
        if cpuJ <= 0 {
            var psvr: Float = 0
            if hasCPURail, pt_smc_read_float(smc, "PSVR", &psvr) == 0, psvr.isFinite, psvr >= 0 {
                cpuJ = Double(psvr) * dt
                cpuSource = .smc
            } else {
                cpuSource = .processes  // filled in below, once per-process energy is known
            }
        }

        // --- Utilization / memory --------------------------------------------------
        var util: Double = 0
        var gpuMem: Int64 = 0
        _ = pt_gpu_stats(&util, &gpuMem)
        var busy: UInt64 = 0, total: UInt64 = 0
        var cpuUtil = 0.0
        if pt_cpu_ticks(&busy, &total) == 0 {
            let db = busy &- prevTicks.busy, dtot = total &- prevTicks.total
            if dtot > 0, total >= prevTicks.total { cpuUtil = Double(db) / Double(dtot) }
            prevTicks = (busy, total)
        }
        var memUsed: UInt64 = 0, memTotal: UInt64 = 0
        _ = pt_mem(&memUsed, &memTotal)

        // --- Per-process CPU energy ------------------------------------------------
        let n = Int(pt_list_procs(&procBuf, Int32(procBuf.count)))
        var cpuJByPid: [Int32: Double] = [:]
        var cpuNsByPid: [Int32: UInt64] = [:]
        var footprint: [Int32: UInt64] = [:]
        var seen = Set<Int32>()
        var nextProc: [Int32: (start: UInt64, energy: UInt64, cpu: UInt64)] = [:]
        nextProc.reserveCapacity(n)
        for p in procBuf.prefix(max(0, n)) {
            seen.insert(p.pid)
            nextProc[p.pid] = (p.start_abstime, p.energy_nj, p.cpu_ns)
            footprint[p.pid] = p.footprint
            var dE: UInt64 = 0, dC: UInt64 = 0
            if let prev = prevProc[p.pid], prev.start == p.start_abstime {
                dE = p.energy_nj >= prev.energy ? p.energy_nj - prev.energy : 0
                dC = p.cpu_ns >= prev.cpu ? p.cpu_ns - prev.cpu : 0
            } else if p.start_abstime >= sinceAbs {
                dE = p.energy_nj  // started during this interval: all of it is new
                dC = p.cpu_ns
            }
            if dE > 0 { cpuJByPid[p.pid] = Double(dE) * 1e-9 }
            if dC > 0 { cpuNsByPid[p.pid] = dC }
            if meta[p.pid]?.start != p.start_abstime {
                meta[p.pid] = classifier.classify(pid: p.pid, start: p.start_abstime)
            }
        }
        prevProc = nextProc
        if meta.count > seen.count + 256 { meta = meta.filter { seen.contains($0.key) } }

        // Older kernels don't fill ri_energy_nj: split CPU energy by CPU time instead.
        if cpuJByPid.isEmpty, !cpuNsByPid.isEmpty, cpuJ > 0 {
            let sum = Double(cpuNsByPid.values.reduce(0, +))
            for (pid, ns) in cpuNsByPid { cpuJByPid[pid] = cpuJ * Double(ns) / sum }
        }
        if cpuSource == .processes { cpuJ = cpuJByPid.values.reduce(0, +) }
        if let p = lastPSTR { cpuJ = min(cpuJ, p * dt) }
        let cpuW = cpuJ / dt
        let sysW = lastPSTR ?? (cpuW + gpuW + aneW + dramW)

        // --- Per-process GPU share ---------------------------------------------------
        let g = Int(pt_gpu_clients(&gpuBuf, Int32(gpuBuf.count)))
        var gpuNsByPid: [Int32: UInt64] = [:]
        var gpuNsTotal: UInt64 = 0
        var nextGPU: [UInt64: UInt64] = [:]
        for c in gpuBuf.prefix(max(0, g)) {
            nextGPU[c.entry_id] = c.gpu_ns
            let d: UInt64
            if let prev = prevGPU[c.entry_id] { d = c.gpu_ns >= prev ? c.gpu_ns - prev : 0 }
            else { d = c.gpu_ns }  // client opened during this interval
            if d > 0 {
                gpuNsByPid[c.pid, default: 0] += d
                gpuNsTotal += d
            }
        }
        prevGPU = nextGPU
        // GPU busy: the GPU time all clients used over the interval. The driver's own
        // "Device Utilization %" reads 20-30% with the M5 Max's GPU saturated, so use it only
        // when there are no clients to sum.
        let gpuUtil = g > 0 ? min(1, Double(gpuNsTotal) / 1e9 / dt) : util / 100

        // --- Assemble ------------------------------------------------------------------
        var procs: [ProcSample] = []
        var modelW = 0.0
        let pids = Set(cpuJByPid.keys).union(gpuNsByPid.keys).union(meta.filter { $0.value.model }.keys)
        for pid in pids {
            guard let m = meta[pid] ?? (seen.contains(pid) ? nil : gpuMeta(pid)) else { continue }
            let cJ = cpuJByPid[pid] ?? 0
            let gNs = gpuNsByPid[pid] ?? 0
            let gJ = gpuNsTotal > 0 ? e.gpu_j * Double(gNs) / Double(gpuNsTotal) : 0
            if cJ == 0, gJ == 0, !m.model { continue }
            if m.model, !seen.contains(pid), gNs == 0 { continue }  // exited
            let ps = ProcSample(pid: pid, label: m.label, model: m.model, hint: m.hint,
                                cpuW: cJ / dt, gpuW: gJ / dt, gpuBusy: min(1, Double(gNs) / 1e9 / dt),
                                memBytes: footprint[pid] ?? 0, cpuJ: cJ, gpuJ: gJ)
            if m.model { modelW += ps.watts }
            procs.append(ps)
        }
        procs.sort { $0.watts > $1.watts }

        return Sample(ts: Date().timeIntervalSince1970, dt: dt, sysW: sysW, sysEstimated: !gotPSTR,
                      cpuW: cpuW, gpuW: gpuW, aneW: aneW, dramW: dramW, cpuSource: cpuSource,
                      procCPUW: cpuJByPid.values.reduce(0, +) / dt, dramOK: dramOK,
                      modelDirectW: modelW,
                      gpuUtil: gpuUtil, cpuUtil: cpuUtil, memUsed: memUsed, memTotal: memTotal,
                      procs: procs)
    }

    /// GPU clients owned by processes whose rusage we can't read (other users).
    private func gpuMeta(_ pid: Int32) -> ProcMeta? {
        if let m = meta[pid] { return m }
        let m = classifier.classify(pid: pid, start: 0)
        meta[pid] = m
        return m
    }
}
