# powertracker

Tracks the power draw of an Apple silicon Mac — built for a Mac Studio serving local models —
and shows how much of it goes to the model servers (Ollama, llama.cpp, LM Studio, MLX, oMLX, vLLM…).

- **One binary, no dependencies, no `sudo`.** Samples every second, keeps history in SQLite.
- **Dashboard** on `http://<mac>:9876/`: live power, CPU/GPU/ANE/DRAM breakdown, model-server
  share, kWh and cost per hour/day, idle floor, top processes, loaded models.
- **Energy and cost per LLM request and per million input / output tokens** for oMLX, from its
  own usage history.
- **Also:** `powertracker now` / `report` in the terminal, CSV export, Prometheus `/metrics`.

## Install on the Mac Studio

Needs macOS 13+ on Apple silicon and the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone <this repo> powertracker && cd powertracker   # or copy the folder over
make install                 # builds, then installs + starts the LaunchAgent
```

`make install` is `swift build -c release` followed by `powertracker install`, which copies the binary to
`~/Library/Application Support/PowerTracker/bin/`, registers a LaunchAgent (starts at login, restarts
if it dies) and prints the dashboard URL. Pass options through `ARGS`:

```sh
make install ARGS="--price 0.32 --currency EUR --port 9876"
```

Already built on another Apple silicon Mac? Copy `.build/release/powertracker` over (e.g. with `scp`)
and run `./powertracker install` there.

The LaunchAgent runs while you are logged in. For a headless Mac Studio, turn on automatic login
(System Settings → Users & Groups), the same thing Ollama.app and LM Studio need.

## Use

| | |
|---|---|
| Dashboard | `http://<mac-studio>.local:9876/` from any machine on the LAN |
| `powertracker now` | one reading: system, components, top processes (`*` = model server) |
| `powertracker report` | energy for today / yesterday / 7 d / 30 d / this month, top processes, oMLX requests and tokens (add `--price X --currency JPY` for costs) |
| `powertracker status` | is the LaunchAgent running |
| `powertracker uninstall` | stop and remove the LaunchAgent (history is kept) |

Options for `run` / `install`:

| Option | Default | |
|---|---|---|
| `--host` | `0.0.0.0` | `127.0.0.1` to keep the dashboard to this Mac |
| `--port` | `9876` | |
| `--interval` | `1` | seconds between samples |
| `--price`, `--currency` | none, `USD` | per kWh, for cost figures (also editable in the dashboard, per browser) |
| `--match a,b` | | extra process names / argv substrings to count as model servers |
| `--data-dir` | `~/Library/Application Support/PowerTracker` | |
| `--ollama`, `--lmstudio`, `--omlx` | `http://127.0.0.1:11434`, `:1234`, `:8000` | APIs asked which models are loaded (oMLX: its key-free `/health`) |
| `--omlx-usage` | `~/.omlx/usage.sqlite3` | oMLX's usage history, read for requests and tokens |
| `--no-http` | | record only |

To change options later, run `powertracker install` again with the new ones.

## What it measures

| Figure | Source |
|---|---|
| System power | SMC key `PSTR`, the Mac's own total-power sensor. Measured inside the Mac, so a wall meter reads somewhat higher (power-supply losses). |
| CPU / GPU / ANE / DRAM | IOReport "Energy Model" energy counters (the same source as `macmon`; no root needed). See the M5 note below. |
| Per-process CPU | the kernel's per-process energy (`ri_energy_nj`) — on an M4 it sums to the CPU counter within a few %. |
| Per-process GPU | each Metal client's accumulated GPU time (IORegistry) × GPU power. |
| GPU busy | the GPU time all Metal clients used per second (the driver's own utilization figure reads 20–30% on a saturated M5 Max GPU). |
| Idle floor | lowest 10-second average system power in the last 7 days. |
| Model servers | see below |

**M5 Max on macOS 27.** There, IOReport's CPU and DRAM counters never advance for a normal user (the
GPU counter does). powertracker notices the frozen counter and takes CPU power from the SMC's CPU rail
(`PSVR`: +23 W under a CPU-only load, +0.7 W under a GPU-only one), or the sum of per-process CPU
energy if that key is missing. DRAM shows as n/a and stays in "rest of system". The dashboard footer
says which source is in use.

**Model servers.** Processes are matched by name (`ollama`, `llama-server`, `LM Studio…`, `mlx…`, `omlx…`,
`vllm`, `koboldcpp`, `exo`, …) or, for `python`/`node`/`uv`, by argv (`mlx_lm`, `omlx`, `vllm`, `sglang`, …).
Add your own with `--match`.

The chip's counters miss part of what load really costs: under a full GPU load on an M4 the GPU
counter rose 12.7 W while system power rose 23 W (memory fabric, SRAM, power delivery). On an M5 Max
serving a 35B model through oMLX, system power rose ~120 W while GPU + CPU showed ~60 W: generating
text is limited by memory bandwidth, and that chip doesn't report DRAM power. So model servers are
charged their measured share of the counters applied to all load above the idle floor, and never
less than what was measured for them directly. The dashboard shows both numbers.

Every hour/day is split into **idle floor** (what the Mac draws doing nothing), **model servers** and
**everything else**.

Process energy for processes owned by other users (e.g. a model server started with `sudo`) can't be
read without root. Their GPU share is still attributed; only their CPU part is missed.

## Energy per request and per token (oMLX)

oMLX keeps its own usage history, `~/.omlx/usage.sqlite3`: requests, prompt, cached and completion
tokens, and seconds spent prefilling and generating, per model per clock hour. The tracker reads it
(read-only, no API key needed) and joins it with the energy it measured for oMLX in the same hour:

- **Only hours the tracker measured fully** count, so energy and requests cover the same time.
  Requests from before the tracker was installed are left out and the dashboard says how many.
- **oMLX's energy** is the model-server energy (measured CPU + GPU plus its share of the load above
  the idle floor), times oMLX's share of model-server CPU + GPU if other model servers also ran.
- **Between models** it is split by busy time (prefill + generation seconds); **between input and
  output** by prefill vs generation seconds. Prefill drives the GPU harder per second than
  generation, so per-input-token figures are probably somewhat low and per-output-token ones a
  little high. Cached prompt tokens cost almost nothing to process, so the input figure depends on
  the cache hit rate shown beside it.
- Energy in measured hours with **no requests** (e.g. loading a model) is reported separately and
  isn't spread over the requests.

First reading on the M5 Max, Qwen4-35B-A3B (6-bit, MTP), 16 requests of ~8 K prompt and ~2 K answer
tokens: 0.54 Wh per request, ~9 Wh per million input tokens, ~240 Wh per million output tokens,
~118 W above idle while busy.

## Data and API

History: minute rollups in `power.sqlite` (about 50 MB a year), plus hourly per-process energy. The
live view keeps the last hour in memory.

| Endpoint | |
|---|---|
| `GET /api/live?since=<unix>` | latest reading, 1-second points, processes, loaded models |
| `GET /api/summary` | today / yesterday / month totals, host info |
| `GET /api/range?range=24h\|7d\|30d\|90d` | totals, average-power series, hourly/daily energy, process energy, `llm` (oMLX requests, tokens and energy per model) |
| `GET /api/export.csv?range=…` | per-minute CSV |
| `GET /metrics` | Prometheus: `powertracker_power_watts{source=…}`, `powertracker_energy_joules_total`, per-process watts |

The dashboard is read-only and has no login. Anyone who can reach the port can see power figures,
process names and loaded models; use `--host 127.0.0.1` (and an SSH tunnel) if that's too open.

## Uninstall

```sh
powertracker uninstall            # or: make uninstall
rm -rf ~/Library/Application\ Support/PowerTracker   # history and the installed binary
```

## License

MIT. See [LICENSE](LICENSE).
