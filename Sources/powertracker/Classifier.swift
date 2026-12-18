import CMacPower
import Foundation

/// What we know about a process, computed once per (pid, start time).
struct ProcMeta {
    let start: UInt64
    let name: String
    let label: String     // stable display/grouping name, e.g. "ollama runner", "mlx_lm.server"
    let model: Bool       // is this a local-model server?
    let hint: String?     // model name from argv, when one is given there
}

/// Decides which processes are local-model servers.
struct Classifier {
    /// Matched against the lowercased process name: equal, or a prefix.
    static let namePrefixes = [
        "ollama", "llama-server", "llama-cli", "llama-swap", "llama_server", "llamafile", "rpc-server",
        "lm studio", "lmstudio", "lms", "llmster", "koboldcpp", "local-ai", "localai", "vllm", "mlx", "omlx",
        "swama", "exo", "gpt4all", "jan", "msty", "whisper-server", "sd-server", "tabbyapi",
    ]
    /// Matched as substrings of the argv of interpreter processes (python, node, ...).
    static let argPatterns = [
        "mlx_lm", "mlx-lm", "mlx_vlm", "mlx-vlm", "mlx_whisper", "mlx_audio", "omlx", "vllm", "sglang",
        "llama_cpp", "llama-cpp", "exo", "text-generation", "tabbyapi", "koboldcpp", "lmstudio",
        "transformers serve", "openai_server", "server.py --model",
    ]
    static let interpreters = ["python", "node", "bun", "deno", "uv", "ruby", "java"]

    var extra: [String] = []

    func classify(pid: Int32, start: UInt64) -> ProcMeta {
        var buf = [CChar](repeating: 0, count: 256)
        let name = pt_proc_name(pid, &buf, Int32(buf.count)) > 0 ? String(cString: buf) : "pid \(pid)"
        let lname = name.lowercased()
        let isInterp = Self.interpreters.contains { lname.hasPrefix($0) }

        let nameHit = Self.namePrefixes.contains { lname == $0 || lname.hasPrefix($0) }
        let extraNameHit = extra.contains { lname.contains($0) }

        // argv is only needed for interpreters, matches (for model hints) and user patterns.
        var args = ""
        if isInterp || nameHit || !extra.isEmpty {
            var abuf = [CChar](repeating: 0, count: 8192)
            if pt_proc_args(pid, &abuf, Int32(abuf.count)) > 0 { args = String(cString: abuf) }
        }
        let largs = args.lowercased()
        let argHit = isInterp && Self.argPatterns.contains { largs.contains($0) }
        let extraArgHit = !largs.isEmpty && extra.contains { largs.contains($0) }

        // Never count ourselves: our own argv holds the --match patterns.
        let model = pid != getpid() && (nameHit || argHit || extraNameHit || extraArgHit)
        return ProcMeta(start: start, name: name, label: label(name: name, args: args, interp: isInterp),
                        model: model, hint: model ? modelHint(args: args, interp: isInterp) : nil)
    }

    private func tokens(_ args: String) -> [String] {
        args.split(separator: " ").map(String.init)
    }

    private func label(name: String, args: String, interp: Bool) -> String {
        let t = tokens(args)
        if interp {
            // A process that renamed itself (setproctitle), e.g. oMLX's "omlx-server": use that name.
            let argv0 = t.first.map { ($0 as NSString).lastPathComponent } ?? ""
            if !argv0.isEmpty, !Self.interpreters.contains(where: { argv0.lowercased().hasPrefix($0) }) { return argv0 }
            // `python -m mlx_lm.server ...` → "mlx_lm.server"; `python serve.py` → "serve.py"
            if let i = t.firstIndex(of: "-m"), i + 1 < t.count { return t[i + 1] }
            if t.contains("-c") {  // inline code: the next word is code, not a file
                // An app's bundled interpreter (oMLX's resource tracker...) is named after the app.
                if let path = t.first, let r = path.range(of: ".app/") {
                    return (String(path[..<r.lowerBound]) as NSString).lastPathComponent + " helper"
                }
                return "\(argv0) -c"
            }
            if let script = t.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                return (script as NSString).lastPathComponent
            }
            return name
        }
        if name.lowercased() == "ollama", t.count > 1 { return "ollama \(t[1])" }  // "ollama serve" / "ollama runner"
        return name
    }

    private func modelHint(args: String, interp: Bool) -> String? {
        let t = tokens(args)
        // For interpreters, "-m" is the module, not the model.
        let flags: Set<String> = interp
            ? ["--model", "--model-path", "--model_path", "--hf-repo", "--repo"]
            : ["-m", "--model", "--model-path", "--model_path", "-hf", "--hf-repo", "--repo"]
        for (i, tok) in t.enumerated() {
            var value: String?
            if flags.contains(tok), i + 1 < t.count { value = t[i + 1] }
            else if let eq = tok.firstIndex(of: "="), flags.contains(String(tok[..<eq])) {
                value = String(tok[tok.index(after: eq)...])
            }
            guard var v = value, !v.isEmpty else { continue }
            if v.contains("sha256") { return nil }  // ollama blob paths say nothing useful
            while v.hasSuffix("/") { v.removeLast() }
            // Keep "org/repo" for Hugging Face ids, the file name for paths.
            if v.hasPrefix("/") || v.hasPrefix("~") || v.hasPrefix(".") { v = (v as NSString).lastPathComponent }
            return v
        }
        return nil
    }
}
