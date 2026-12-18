// The dashboard: one self-contained page (no CDN, works offline on the LAN).
let dashboardHTML = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Power</title>
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'%3E%3Cpath d='M13 2 4 14h7l-1 8 9-12h-7z' fill='%23f47230'/%3E%3C/svg%3E">
<style>
:root {
  color-scheme: light;
  --page: #f9f9f9; --surface: #ffffff; --ink: #191919; --ink2: #666666;
  --grid: #e7e7e7; --axis: #c2c2c2; --ring: rgba(11,11,11,0.10); --wash: rgba(11,11,11,0.04);
  --s-sys: #257de0; --s-model: #f47230; --s-rest: #9dc8f7; --s-floor: #d9d9d9;
  --s-cpu: #00b894; --s-gpu: #f2a600; --s-ane: #ee7fac; --s-dram: #008a17; --s-other: #a3a3a3;
  --good: #0aac23; --critical: #dc3c3d; --area: 0.10;
  --ink-on-light-fill: #0b0b0b;  /* labels inside yellow / light-gray fills */
}
@media (prefers-color-scheme: dark) {
  :root {
    color-scheme: dark;
    --page: #0b0b0b; --surface: #191919; --ink: #efefef; --ink2: #9c9c9c;
    --grid: #303030; --axis: #474747; --ring: rgba(255,255,255,0.10); --wash: rgba(255,255,255,0.05);
    --s-sys: #338ced; --s-model: #e76624; --s-rest: #1b64be; --s-floor: #3a3a3a;
    --s-cpu: #00a888; --s-gpu: #d28e05; --s-ane: #e24d8b; --s-dram: #0aac23; --s-other: #5c5c5c;
    --area: 0.16;
    --ink-on-light-fill: #ffffff;
  }
}
* { box-sizing: border-box; }
html, body { margin: 0; background: var(--page); color: var(--ink);
  font: 14px/1.45 system-ui, -apple-system, "Segoe UI", sans-serif; -webkit-font-smoothing: antialiased; }
main { max-width: 1200px; margin: 0 auto; padding: 24px 20px 48px; }
h1, h2, h3 { margin: 0; font-weight: 600; }
h1 { font-size: 22px; letter-spacing: -0.01em; }
h2 { font-size: 16px; }
h3 { font-size: 14px; }
.sub, .meta, .label, .tick, .note { color: var(--ink2); }
.sub { margin-top: 2px; }
header.top { display: flex; justify-content: space-between; align-items: flex-end; gap: 16px; flex-wrap: wrap; margin-bottom: 20px; }
.top-right { display: flex; align-items: center; gap: 16px; flex-wrap: wrap; }
.price { display: inline-flex; align-items: center; gap: 6px; color: var(--ink2); }
.price input { font: inherit; color: var(--ink); background: var(--surface); border: 1px solid var(--axis);
  border-radius: 8px; padding: 4px 8px; width: 82px; font-variant-numeric: tabular-nums; }
.price input.cur { width: 58px; text-transform: uppercase; }
.status { display: inline-flex; align-items: center; gap: 6px; font-weight: 500; }
.status .dot { width: 8px; height: 8px; border-radius: 50%; background: var(--ink2); }
.status.ok .dot { background: var(--good); }
.status.bad .dot { background: var(--critical); }
.status.bad { color: var(--critical); }
section { margin-top: 28px; }
.section-h { margin-bottom: 12px; }
.card { background: var(--surface); border-radius: 12px; box-shadow: 0 0 0 1px var(--ring); padding: 16px 18px; min-width: 0; }
.grid { display: grid; gap: 12px; }
.now-grid { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.now-grid .hero { grid-column: span 2; grid-row: span 2; display: flex; flex-direction: column; }
.range-grid { grid-template-columns: repeat(5, minmax(0, 1fr)); }
@media (max-width: 980px) { .range-grid { grid-template-columns: repeat(3, minmax(0, 1fr)); } }
@media (max-width: 760px) {
  .now-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .range-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@media (max-width: 460px) { .now-grid .hero { grid-row: auto; } }
.label { font-size: 13px; }
.value { font-size: 28px; font-weight: 600; letter-spacing: -0.01em; margin: 2px 0; }
.hero-value { font-size: 64px; font-weight: 600; letter-spacing: -0.02em; line-height: 1.05; margin: 6px 0 4px; }
.hero .unit { font-size: 0.45em; font-weight: 500; color: var(--ink2); margin-left: 4px; }
.meta { font-size: 13px; }
.stack { margin-top: 12px; }
.card-h { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin-bottom: 8px; }
.card-h .left { display: flex; align-items: baseline; gap: 14px; flex-wrap: wrap; }
.legend { display: flex; flex-wrap: wrap; gap: 4px 14px; list-style: none; margin: 0; padding: 0; font-size: 13px; color: var(--ink2); }
.legend li { display: inline-flex; align-items: center; gap: 6px; }
.key-line { width: 14px; height: 2px; border-radius: 1px; display: inline-block; }
.key-dash { width: 14px; height: 0; border-top: 1.5px dashed var(--ink2); display: inline-block; }
.key-box { width: 10px; height: 10px; border-radius: 3px; display: inline-block; }
button.toggle { font: inherit; font-size: 13px; color: var(--ink2); background: transparent; border: 1px solid var(--axis);
  border-radius: 8px; padding: 3px 10px; cursor: pointer; }
button.toggle[aria-pressed="true"] { color: var(--ink); background: var(--wash); }
button:focus-visible, svg:focus-visible, [tabindex]:focus-visible, a:focus-visible, input:focus-visible {
  outline: 2px solid var(--s-sys); outline-offset: 2px; }
.chart { position: relative; width: 100%; }
.chart svg { display: block; overflow: visible; }
.chart.stale { opacity: 0.55; transition: opacity .2s; }
.grid-l { stroke: var(--grid); stroke-width: 1; shape-rendering: crispEdges; }
.axis-l { stroke: var(--axis); stroke-width: 1; shape-rendering: crispEdges; }
.ref-l { stroke: var(--ink2); stroke-width: 1.5; stroke-dasharray: 6 4; }
.tick { font-size: 11px; fill: var(--ink2); font-variant-numeric: tabular-nums; }
.end-label { font-size: 12px; font-weight: 600; fill: var(--ink); font-variant-numeric: tabular-nums; }
.ref-label { font-size: 11px; fill: var(--ink2); }
.line { fill: none; stroke-width: 2; stroke-linejoin: round; stroke-linecap: round; }
.dot { stroke: var(--surface); stroke-width: 2; }
.cross { stroke: var(--ink2); stroke-width: 1; shape-rendering: crispEdges; }
.bar-g.dim { opacity: 0.45; }
.tip { position: absolute; pointer-events: none; z-index: 5; background: var(--surface); color: var(--ink);
  box-shadow: 0 0 0 1px var(--ring), 0 6px 20px rgba(0,0,0,0.12); border-radius: 10px; padding: 8px 10px;
  font-size: 12px; min-width: 150px; white-space: nowrap; }
.tip .t-h { color: var(--ink2); margin-bottom: 4px; }
.tip .row { display: flex; align-items: center; gap: 8px; }
.tip .row b { font-weight: 600; font-variant-numeric: tabular-nums; }
.tip .row span { color: var(--ink2); }
.tip .sep { height: 1px; background: var(--grid); margin: 5px 0; }
.segbar { display: flex; gap: 2px; height: 28px; margin-top: auto; padding-top: 14px; box-sizing: content-box; position: relative; }
.segbar .part { height: 28px; border-radius: 4px; display: flex; align-items: center; flex: none; padding: 0;
  font-size: 12px; font-weight: 600; font-variant-numeric: tabular-nums; color: #fff; min-width: 0; }
.segbar .part.labeled { padding: 0 8px; }
.segbar .part.dark-ink { color: var(--ink-on-light-fill); }
.segbar-legend { margin-top: 10px; }
table { border-collapse: collapse; width: 100%; font-size: 13px; }
th { text-align: left; font-weight: 500; color: var(--ink2); padding: 6px 8px; border-bottom: 1px solid var(--grid); white-space: nowrap; }
td { padding: 7px 8px; border-bottom: 1px solid var(--grid); vertical-align: middle; }
tr:last-child td { border-bottom: none; }
th.n, td.n { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
td .proc { display: inline-flex; align-items: center; gap: 8px; }
td .hint { color: var(--ink2); margin-left: 6px; }
.mdot { width: 8px; height: 8px; border-radius: 50%; background: var(--s-model); display: inline-block; flex: none; }
.ndot { width: 8px; height: 8px; display: inline-block; flex: none; }
.tag { font-size: 11px; color: var(--ink2); border: 1px solid var(--axis); border-radius: 999px; padding: 0 7px; margin-left: 6px; white-space: nowrap; }
.table-wrap { max-height: 360px; overflow: auto; }
.chips { display: flex; flex-wrap: wrap; gap: 6px; }
.chip { font-size: 12px; border-radius: 999px; padding: 2px 10px; background: var(--wash); box-shadow: 0 0 0 1px var(--ring); }
.chip span { color: var(--ink2); }
.filter-row { display: flex; align-items: center; gap: 16px; flex-wrap: wrap; margin-bottom: 12px; }
.filter-row .section-h { margin: 0; }
.seg { display: inline-flex; background: var(--wash); border-radius: 10px; padding: 3px; box-shadow: 0 0 0 1px var(--ring); }
.seg button { font: inherit; font-size: 13px; border: 0; background: transparent; color: var(--ink2); padding: 4px 12px;
  border-radius: 7px; cursor: pointer; }
.seg button[aria-pressed="true"] { background: var(--surface); color: var(--ink); font-weight: 600; box-shadow: 0 0 0 1px var(--ring); }
.filter-row a { color: var(--ink2); font-size: 13px; margin-left: auto; }
.chart-card { margin-top: 12px; }
.llm-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px 20px; margin: 6px 0 14px; }
@media (max-width: 760px) { .llm-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.llm-grid .value { font-size: 24px; }
td .sub2 { color: var(--ink2); font-size: 12px; }
.card .note { font-size: 12.5px; margin: 10px 0 0; line-height: 1.55; }
.empty { color: var(--ink2); padding: 28px 0; text-align: center; }
footer { margin-top: 36px; color: var(--ink2); font-size: 12.5px; line-height: 1.6; max-width: 860px; }
footer a { color: inherit; }
footer p { margin: 6px 0; }
.visually-hidden { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }
@media (max-width: 560px) {
  .t-now th:nth-child(3), .t-now td:nth-child(3), .t-now th:nth-child(5), .t-now td:nth-child(5),
  .t-range th:nth-child(3), .t-range td:nth-child(3), .t-range th:nth-child(4), .t-range td:nth-child(4) { display: none; }
  .hero-value { font-size: 52px; }
}
@media (forced-colors: active) { .line { stroke: CanvasText; } }
</style>
</head>
<body>
<main>
  <header class="top">
    <div>
      <h1 id="title">Power</h1>
      <div class="sub" id="host">Connecting…</div>
    </div>
    <div class="top-right">
      <label class="price">Electricity price
        <input id="price" type="number" inputmode="decimal" step="0.01" min="0" placeholder="none" aria-label="Price per kWh">
        <input id="currency" class="cur" maxlength="3" aria-label="Currency code"> per kWh
      </label>
      <span class="status" id="status" role="status"><span class="dot"></span><span id="status-text">Connecting</span></span>
    </div>
  </header>

  <section aria-labelledby="now-h">
    <h2 id="now-h" class="section-h">Right now</h2>
    <div class="grid now-grid">
      <div class="card hero">
        <div class="label">System power</div>
        <div class="hero-value" id="now-sys">–</div>
        <div class="meta" id="now-meta">&nbsp;</div>
        <div class="segbar" id="segbar" role="img"></div>
        <ul class="legend segbar-legend" id="seg-legend"></ul>
      </div>
      <div class="card tile">
        <div class="label">Model servers</div>
        <div class="value" id="now-model">–</div>
        <div class="meta" id="now-model-meta">&nbsp;</div>
      </div>
      <div class="card tile">
        <div class="label">Idle floor</div>
        <div class="value" id="now-base">–</div>
        <div class="meta">Lowest 10-second average, last 7 days</div>
      </div>
      <div class="card tile">
        <div class="label">Today</div>
        <div class="value" id="today">–</div>
        <div class="meta" id="today-meta">&nbsp;</div>
      </div>
      <div class="card tile">
        <div class="label">This month</div>
        <div class="value" id="month">–</div>
        <div class="meta" id="month-meta">&nbsp;</div>
      </div>
    </div>

    <div class="card chart-card">
      <div class="card-h">
        <div class="left"><h3>Last 15 minutes</h3><ul class="legend" id="live-legend"></ul></div>
        <button class="toggle" aria-pressed="false" data-table="live">Table</button>
      </div>
      <div class="chart" id="live-chart"></div>
      <div class="table-wrap" id="live-table" hidden></div>
    </div>

    <div class="card chart-card">
      <div class="card-h">
        <div class="left"><h3>Running now</h3><div class="chips" id="loaded"></div></div>
      </div>
      <div class="table-wrap" style="max-height:none">
        <table class="t-now">
          <thead><tr><th>Process</th><th class="n">Power</th><th class="n">CPU</th><th class="n">GPU</th><th class="n">GPU busy</th><th class="n">Memory</th></tr></thead>
          <tbody id="procs-now"></tbody>
        </table>
      </div>
    </div>
  </section>

  <section aria-labelledby="hist-h">
    <div class="filter-row">
      <h2 id="hist-h" class="section-h">History</h2>
      <div class="seg" id="range" role="group" aria-label="Time range">
        <button data-r="24h">24 hours</button><button data-r="7d">7 days</button><button data-r="30d">30 days</button><button data-r="90d">90 days</button>
      </div>
      <a id="csv" href="/api/export.csv?range=24h" download>Download CSV</a>
    </div>
    <div class="grid range-grid" id="range-tiles">
      <div class="card tile"><div class="label">Energy</div><div class="value" id="r-energy">–</div><div class="meta" id="r-energy-meta">&nbsp;</div></div>
      <div class="card tile"><div class="label">Cost</div><div class="value" id="r-cost">–</div><div class="meta" id="r-cost-meta">&nbsp;</div></div>
      <div class="card tile"><div class="label">Model servers</div><div class="value" id="r-model">–</div><div class="meta" id="r-model-meta">&nbsp;</div></div>
      <div class="card tile"><div class="label">Average power</div><div class="value" id="r-avg">–</div><div class="meta" id="r-avg-meta">&nbsp;</div></div>
      <div class="card tile"><div class="label">Peak power</div><div class="value" id="r-peak">–</div><div class="meta">Highest single reading</div></div>
    </div>

    <div class="card chart-card">
      <div class="card-h">
        <div class="left"><h3>Average power</h3><ul class="legend" id="hist-legend"></ul></div>
        <button class="toggle" aria-pressed="false" data-table="hist">Table</button>
      </div>
      <div class="chart" id="hist-chart"></div>
      <div class="table-wrap" id="hist-table" hidden></div>
    </div>

    <div class="card chart-card">
      <div class="card-h">
        <div class="left"><h3 id="bars-h">Energy per day</h3><ul class="legend" id="bars-legend"></ul></div>
        <button class="toggle" aria-pressed="false" data-table="bars">Table</button>
      </div>
      <div class="chart" id="bars-chart"></div>
      <div class="table-wrap" id="bars-table" hidden></div>
    </div>

    <div class="card chart-card">
      <div class="card-h"><div class="left"><h3>Energy by process</h3><span class="meta">Measured CPU + GPU energy</span></div></div>
      <table class="t-range">
        <thead><tr><th>Process</th><th class="n">Energy</th><th class="n">CPU</th><th class="n">GPU</th><th class="n">Share of system</th><th class="n" id="pc-cost-h">Cost</th></tr></thead>
        <tbody id="procs-range"></tbody>
      </table>
    </div>

    <div class="card chart-card" id="llm-card" hidden>
      <div class="card-h"><div class="left"><h3>LLM requests</h3><span class="meta" id="llm-meta"></span></div></div>
      <div class="llm-grid">
        <div><div class="label">Requests</div><div class="value" id="llm-req">–</div><div class="meta" id="llm-req-meta">&nbsp;</div></div>
        <div><div class="label">Per request</div><div class="value" id="llm-per-req">–</div><div class="meta" id="llm-per-req-meta">&nbsp;</div></div>
        <div><div class="label">Per 1M input tokens</div><div class="value" id="llm-per-in">–</div><div class="meta" id="llm-per-in-meta">&nbsp;</div></div>
        <div><div class="label">Per 1M output tokens</div><div class="value" id="llm-per-out">–</div><div class="meta" id="llm-per-out-meta">&nbsp;</div></div>
      </div>
      <div class="table-wrap">
        <table class="t-llm">
          <thead><tr><th>Model</th><th class="n">Requests</th><th class="n">Input tokens</th><th class="n">Output tokens</th><th class="n">Energy</th><th class="n">Per request</th><th class="n">Per 1M input</th><th class="n">Per 1M output</th></tr></thead>
          <tbody id="llm-models"></tbody>
        </table>
      </div>
      <p class="note" id="llm-note"></p>
    </div>
  </section>

  <footer>
    <p id="src-note"><b>System power</b> is the Mac's own total-power reading (SMC key PSTR). It is measured inside the Mac, so a wall-socket meter will read somewhat higher because of power-supply losses.
      <b>CPU, GPU, ANE and DRAM</b> come from the chip's energy counters; per-process figures come from the kernel's per-process energy and GPU-time accounting.<span id="comp-note"></span></p>
    <p><b>Model servers</b> (Ollama, llama.cpp, LM Studio, MLX, oMLX, vLLM…) are counted at their measured CPU + GPU energy, plus the same share of the extra memory-fabric and power-delivery draw that load adds above the <b>idle floor</b>. The idle floor is the lowest 10-second average in the last 7 days: what the Mac draws doing nothing.</p>
    <p id="overhead">&nbsp;</p>
  </footer>
</main>

<script>
'use strict';
const WINDOW = 15 * 60;
const S = {
  range: localStorage.getItem('pt.range') || '24h',
  price: null, currency: 'USD', serverPrice: null, serverCurrency: 'USD',
  points: [], lastTs: 0, live: null, summary: null, rangeData: null,
  online: null, failures: 0, liveBusy: false,
};
const COMP = [
  { key: 'cpu', name: 'CPU', color: 'var(--s-cpu)' },
  { key: 'gpu', name: 'GPU', color: 'var(--s-gpu)', darkInk: true },
  { key: 'ane', name: 'Neural Engine', color: 'var(--s-ane)' },
  { key: 'dram', name: 'Memory (DRAM)', color: 'var(--s-dram)' },
  { key: 'other', name: 'Rest of system', color: 'var(--s-other)', darkInk: true },
];
const SYS = { name: 'System', color: 'var(--s-sys)' };
const MODEL = { name: 'Model servers', color: 'var(--s-model)' };
const BAR_KEYS = [
  { key: 'base', name: 'Idle floor', color: 'var(--s-floor)' },
  { key: 'model', name: 'Model servers', color: 'var(--s-model)' },
  { key: 'rest', name: 'Everything else', color: 'var(--s-rest)' },
];

// ---------- helpers ----------
const $ = id => document.getElementById(id);
const NS = 'http://www.w3.org/2000/svg';
function svgEl(tag, attrs, parent) {
  const e = document.createElementNS(NS, tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  if (parent) parent.appendChild(e);
  return e;
}
function h(tag, props, ...kids) {
  const e = document.createElement(tag);
  if (props) for (const k in props) {
    if (k === 'class') e.className = props[k];
    else if (k === 'style') e.style.cssText = props[k];
    else if (k === 'text') e.textContent = props[k];
    else e.setAttribute(k, props[k]);
  }
  for (const c of kids) if (c != null) e.append(c);
  return e;
}
const num = v => typeof v === 'number' && isFinite(v);
function fmtW(w) {
  if (!num(w)) return '–';
  if (w === 0) return '0 W';
  if (w < 0.01) return '<0.01 W';
  if (w < 1) return w.toFixed(2) + ' W';
  if (w < 10) return w.toFixed(1) + ' W';
  return Math.round(w).toLocaleString() + ' W';
}
function fmtE(wh) {
  if (!num(wh)) return '–';
  if (wh < 1000) return (wh < 0.1 ? wh.toFixed(3) : wh < 1 ? wh.toFixed(2) : wh < 10 ? wh.toFixed(1) : Math.round(wh).toLocaleString()) + ' Wh';
  const k = wh / 1000;
  return (k < 10 ? k.toFixed(2) : k < 100 ? k.toFixed(1) : Math.round(k).toLocaleString()) + ' kWh';
}
function money(x) {
  if (S.price == null || !num(x)) return null;
  try {
    return new Intl.NumberFormat(undefined, { style: 'currency', currency: S.currency,
      minimumFractionDigits: 2, maximumFractionDigits: x < 0.01 ? 4 : x < 1 ? 3 : 2 }).format(x);
  } catch (e) { return x.toFixed(2) + ' ' + S.currency; }
}
const costOf = wh => S.price == null || !num(wh) ? null : wh / 1000 * S.price;
const TOK = new Intl.NumberFormat(undefined, { notation: 'compact', maximumFractionDigits: 1 });
const fmtTok = n => num(n) ? TOK.format(n) : '–';
const fmtGB = b => num(b) ? (b / 1073741824).toFixed(b >= 10737418240 ? 0 : 1) + ' GB' : '–';
const pct = (x, d = 0) => num(x) ? (x * 100).toFixed(d) + '%' : '–';
function fmtHours(secs) {
  if (!num(secs)) return '–';
  const hrs = secs / 3600;
  if (hrs < 1) return Math.round(secs / 60) + ' min';
  if (hrs < 48) return hrs.toFixed(hrs < 10 ? 1 : 0) + ' h';
  return (hrs / 24).toFixed(1) + ' days';
}
const DF = {
  hm: new Intl.DateTimeFormat(undefined, { hour: '2-digit', minute: '2-digit' }),
  hms: new Intl.DateTimeFormat(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
  md: new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric' }),
  wmd: new Intl.DateTimeFormat(undefined, { weekday: 'short', month: 'short', day: 'numeric' }),
  full: new Intl.DateTimeFormat(undefined, { weekday: 'short', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }),
  h: new Intl.DateTimeFormat(undefined, { hour: 'numeric' }),
};
const d = t => new Date(t * 1000);

function nice(v) {
  if (!(v > 0)) v = 1;
  const raw = v / 4, mag = Math.pow(10, Math.floor(Math.log10(raw)));
  const step = [1, 2, 2.5, 5, 10].map(s => s * mag).find(s => s >= raw);
  return { max: Math.ceil(v / step - 1e-9) * step, step };
}
function tickText(v, step) {
  const dec = step < 1 ? (step < 0.1 ? 2 : 1) : (step % 1 ? 1 : 0);
  return v.toLocaleString(undefined, { minimumFractionDigits: dec, maximumFractionDigits: dec });
}
function timeTicks(t0, t1, width) {
  const span = t1 - t0, maxTicks = Math.max(2, Math.floor(width / 84));
  const cands = [60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400, 172800, 432000, 604800, 1209600];
  const step = cands.find(c => span / c <= maxTicks) || cands[cands.length - 1];
  const ticks = [];
  if (step < 86400) {
    const off = new Date(t0 * 1000).getTimezoneOffset() * 60;
    for (let t = Math.ceil((t0 + -off) / step) * step + off; t <= t1; t += step) ticks.push(t);
    return { ticks, fmt: t => DF.hm.format(d(t)) };
  }
  const day = new Date(t0 * 1000); day.setHours(0, 0, 0, 0);
  if (day.getTime() / 1000 < t0) day.setDate(day.getDate() + 1);
  const n = step / 86400;
  for (let x = new Date(day); x.getTime() / 1000 <= t1; x.setDate(x.getDate() + n)) ticks.push(x.getTime() / 1000);
  return { ticks, fmt: t => DF.md.format(d(t)) };
}
function legend(ul, items) {
  ul.replaceChildren(...items.map(it => h('li', null,
    h('span', { class: it.kind === 'dash' ? 'key-dash' : it.kind === 'box' ? 'key-box' : 'key-line',
      style: it.kind === 'dash' ? '' : 'background:' + it.color }),
    it.name)));
}
function tipRows(tip, title, rows) {
  tip.replaceChildren(h('div', { class: 't-h', text: title }));
  for (const r of rows) {
    if (r === 'sep') { tip.append(h('div', { class: 'sep' })); continue; }
    const key = r.color ? h('span', { class: r.box ? 'key-box' : 'key-line', style: 'background:' + r.color })
                        : h('span', { class: 'key-line', style: 'background:transparent' });
    tip.append(h('div', { class: 'row' }, key, h('b', { text: r.value }), h('span', { text: r.name })));
  }
}
function placeTip(host, tip, x, y) {
  tip.hidden = false;
  const hw = host.clientWidth, tw = tip.offsetWidth, th = tip.offsetHeight;
  let left = x + 14;
  if (left + tw > hw) left = x - 14 - tw;
  tip.style.left = Math.max(0, left) + 'px';
  tip.style.top = Math.max(0, Math.min(y - th / 2, host.clientHeight - th)) + 'px';
}

// ---------- line chart ----------
function lineChart(host, cfg) {
  const W = Math.max(300, host.clientWidth), H = cfg.height || 240;
  const m = { l: 52, r: 70, t: 14, b: 28 };
  const iw = W - m.l - m.r, ih = H - m.t - m.b;
  const [t0, t1] = cfg.x;
  let vmax = 0;
  for (const s of cfg.series) for (const v of s.values) if (num(v) && v > vmax) vmax = v;
  if (cfg.ref && num(cfg.ref.value) && cfg.ref.value > vmax) vmax = cfg.ref.value;
  const { max: ymax, step } = nice(vmax * 1.08 || 1);
  const X = t => m.l + (t - t0) / ((t1 - t0) || 1) * iw;
  const Y = v => m.t + ih - (v / ymax) * ih;

  const svg = svgEl('svg', { width: W, height: H, viewBox: `0 0 ${W} ${H}`, role: 'img', tabindex: 0, 'aria-label': cfg.label });
  for (let v = 0; v <= ymax + 1e-9; v += step) {
    const y = Math.round(Y(v)) + 0.5;
    svgEl('line', { x1: m.l, x2: W - m.r, y1: y, y2: y, class: v === 0 ? 'axis-l' : 'grid-l' }, svg);
    const t = svgEl('text', { x: m.l - 8, y: y + 4, 'text-anchor': 'end', class: 'tick' }, svg);
    t.textContent = tickText(v, step) + (v + step > ymax + 1e-9 ? ' W' : '');
  }
  const tt = timeTicks(t0, t1, iw);
  for (const t of tt.ticks) {
    const x = X(t);
    if (x < m.l - 1 || x > W - m.r + 1) continue;
    const lbl = svgEl('text', { x, y: H - 8, 'text-anchor': 'middle', class: 'tick' }, svg);
    lbl.textContent = tt.fmt(t);
  }
  if (cfg.ref && num(cfg.ref.value) && cfg.ref.value > 0) {
    const y = Y(cfg.ref.value);
    svgEl('line', { x1: m.l, x2: W - m.r, y1: y, y2: y, class: 'ref-l' }, svg);
    const lbl = svgEl('text', { x: m.l + 6, y: y - 6, class: 'ref-label' }, svg);
    lbl.textContent = `${cfg.ref.name} ${fmtW(cfg.ref.value)}`;
  }
  // Split each series into runs of present, close-together points.
  const runs = vals => {
    const out = []; let cur = [];
    for (let i = 0; i < cfg.t.length; i++) {
      const v = vals[i];
      const gap = cur.length && cfg.maxGap && cfg.t[i] - cfg.t[cur[cur.length - 1]] > cfg.maxGap;
      if (!num(v) || gap) { if (cur.length) out.push(cur); cur = []; }
      if (num(v)) cur.push(i);
    }
    if (cur.length) out.push(cur);
    return out;
  };
  for (const s of cfg.series) {
    for (const r of runs(s.values)) {
      const pts = r.map(i => `${X(cfg.t[i]).toFixed(1)},${Y(s.values[i]).toFixed(1)}`);
      if (s.area) {
        const a = svgEl('path', { d: `M${pts.join('L')}L${X(cfg.t[r[r.length - 1]]).toFixed(1)},${Y(0)}L${X(cfg.t[r[0]]).toFixed(1)},${Y(0)}Z` }, svg);
        a.style.fill = s.color; a.style.fillOpacity = 'var(--area)';
      }
      if (r.length === 1) {
        const c = svgEl('circle', { cx: X(cfg.t[r[0]]), cy: Y(s.values[r[0]]), r: 2 }, svg);
        c.style.fill = s.color;
      } else {
        const p = svgEl('path', { d: 'M' + pts.join('L'), class: 'line' }, svg);
        p.style.stroke = s.color;
      }
    }
  }
  // End labels: value at the last point of each series; drop a label that would collide.
  const ends = [];
  for (const s of cfg.series) {
    let i = s.values.length - 1;
    while (i >= 0 && !num(s.values[i])) i--;
    if (i < 0 || (cfg.t[cfg.t.length - 1] - cfg.t[i]) > (cfg.endWithin || Infinity)) continue;
    ends.push({ s, i, y: Y(s.values[i]) });
  }
  const placed = [];
  for (const e of ends) {
    const x = X(cfg.t[e.i]);
    const dot = svgEl('circle', { cx: x, cy: e.y, r: 4, class: 'dot' }, svg);
    dot.style.fill = e.s.color;
    if (placed.some(p => Math.abs(p - e.y) < 15)) continue;
    placed.push(e.y);
    const lbl = svgEl('text', { x: x + 9, y: e.y + 4, class: 'end-label' }, svg);
    lbl.textContent = fmtW(e.s.values[e.i]);
  }

  // Hover: crosshair snaps to the nearest sample; one tooltip lists every series.
  const tip = h('div', { class: 'tip', hidden: '' });
  const cross = svgEl('g', { visibility: 'hidden' }, svg);
  const xl = svgEl('line', { y1: m.t, y2: m.t + ih, class: 'cross' }, cross);
  const dots = cfg.series.map(s => { const c = svgEl('circle', { r: 4, class: 'dot' }, cross); c.style.fill = s.color; return c; });
  const hit = svgEl('rect', { x: m.l, y: m.t, width: iw, height: ih, fill: 'transparent' }, svg);
  const nearest = t => {
    let lo = 0, hi = cfg.t.length - 1;
    while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (cfg.t[mid] < t) lo = mid; else hi = mid; }
    return Math.abs(cfg.t[lo] - t) <= Math.abs(cfg.t[hi] - t) ? lo : hi;
  };
  let cur = null;
  const show = i => {
    if (i == null || i < 0 || i >= cfg.t.length) return;
    cur = i;
    const x = X(cfg.t[i]);
    xl.setAttribute('x1', x); xl.setAttribute('x2', x);
    cfg.series.forEach((s, k) => {
      const v = s.values[i];
      dots[k].setAttribute('visibility', num(v) ? 'visible' : 'hidden');
      if (num(v)) { dots[k].setAttribute('cx', x); dots[k].setAttribute('cy', Y(v)); }
    });
    cross.setAttribute('visibility', 'visible');
    const rows = cfg.series.map(s => ({ color: s.color, value: num(s.values[i]) ? fmtW(s.values[i]) : 'no data', name: s.name }));
    const extra = cfg.extra ? cfg.extra(i) : [];
    tipRows(tip, cfg.tipTitle(cfg.t[i]), extra.length ? rows.concat(['sep'], extra) : rows);
    placeTip(host, tip, x, m.t + ih / 3);
  };
  const hide = () => { cur = null; host._hover = null; cross.setAttribute('visibility', 'hidden'); tip.hidden = true; };
  hit.addEventListener('pointermove', ev => {
    const r = svg.getBoundingClientRect();
    host._hover = ev.clientX - r.left;
    show(nearest(t0 + (host._hover - m.l) / iw * (t1 - t0)));
  });
  hit.addEventListener('pointerleave', hide);
  svg.addEventListener('focus', () => show(cur ?? cfg.t.length - 1));
  svg.addEventListener('blur', hide);
  svg.addEventListener('keydown', ev => {
    if (ev.key === 'ArrowLeft') { show(Math.max(0, (cur ?? cfg.t.length) - 1)); ev.preventDefault(); }
    if (ev.key === 'ArrowRight') { show(Math.min(cfg.t.length - 1, (cur ?? -1) + 1)); ev.preventDefault(); }
    if (ev.key === 'Escape') hide();
  });
  const hadFocus = host.contains(document.activeElement);
  host.replaceChildren(svg, tip);
  if (host._hover != null && cfg.t.length) show(nearest(t0 + (host._hover - m.l) / iw * (t1 - t0)));
  if (hadFocus) svg.focus({ preventScroll: true });
}

// ---------- stacked bar chart ----------
function barChart(host, cfg) {
  const W = Math.max(300, host.clientWidth), H = cfg.height || 230;
  const m = { l: 52, r: 16, t: 14, b: 28 };
  const iw = W - m.l - m.r, ih = H - m.t - m.b;
  const items = cfg.items, n = items.length;
  const totals = items.map(it => it.segs.reduce((a, b) => a + (b || 0), 0));
  const vmax = Math.max(0, ...totals);
  const kilo = vmax >= 1000;
  const div = kilo ? 1000 : 1;
  const { max: ymax, step } = nice((vmax / div) * 1.08 || 1);
  const Y = v => m.t + ih - (v / div / ymax) * ih;
  const band = iw / Math.max(1, n), bw = Math.max(2, Math.min(24, band * 0.62));
  const svg = svgEl('svg', { width: W, height: H, viewBox: `0 0 ${W} ${H}`, role: 'img', tabindex: 0, 'aria-label': cfg.label });
  for (let v = 0; v <= ymax + 1e-9; v += step) {
    const y = Math.round(m.t + ih - (v / ymax) * ih) + 0.5;
    svgEl('line', { x1: m.l, x2: W - m.r, y1: y, y2: y, class: v === 0 ? 'axis-l' : 'grid-l' }, svg);
    const t = svgEl('text', { x: m.l - 8, y: y + 4, 'text-anchor': 'end', class: 'tick' }, svg);
    t.textContent = tickText(v, step) + (v + step > ymax + 1e-9 ? (kilo ? ' kWh' : ' Wh') : '');
  }
  const every = Math.max(1, Math.ceil(n * 62 / iw));
  const groups = [];
  items.forEach((it, i) => {
    const x = m.l + band * i + (band - bw) / 2;
    const g = svgEl('g', { class: 'bar-g' }, svg);
    groups.push(g);
    let base = Y(0), first = true;
    const last = it.segs.reduce((a, v, k) => (v > 0 && (Y(0) - Y(v)) >= 0.5 ? k : a), -1);
    it.segs.forEach((v, k) => {
      if (!(v > 0)) return;
      const hgt = Y(0) - Y(v);
      if (hgt < 0.5) return;
      const top = base - hgt;
      const bottom = first ? base : base - 2;  // 2px surface gap between stacked parts
      if (bottom - top > 0.5) {
        const r = k === last ? Math.min(4, (bottom - top) / 2, bw / 2) : 0;
        const p = svgEl('path', { d: `M${x},${bottom}V${top + r}Q${x},${top} ${x + r},${top}H${x + bw - r}Q${x + bw},${top} ${x + bw},${top + r}V${bottom}Z` }, g);
        p.style.fill = cfg.keys[k].color;
      }
      base = top; first = false;
    });
    if (i % every === (n - 1) % every) {
      const lbl = svgEl('text', { x: x + bw / 2, y: H - 8, 'text-anchor': 'middle', class: 'tick' }, svg);
      lbl.textContent = cfg.xLabel(it);
    }
  });
  const tip = h('div', { class: 'tip', hidden: '' });
  const hit = svgEl('rect', { x: m.l, y: m.t, width: iw, height: ih, fill: 'transparent' }, svg);
  let cur = null;
  const show = i => {
    if (i == null || i < 0 || i >= n) return;
    cur = i;
    groups.forEach((g, k) => g.classList.toggle('dim', k !== i));
    const it = items[i];
    const rows = [{ value: fmtE(totals[i]), name: 'Total' }, 'sep'];
    for (let k = cfg.keys.length - 1; k >= 0; k--) rows.push({ color: cfg.keys[k].color, box: true, value: fmtE(it.segs[k]), name: cfg.keys[k].name });
    const c = costOf(totals[i]);
    rows.push('sep');
    if (c != null) rows.push({ value: money(c), name: 'cost' });
    rows.push({ value: fmtHours(it.secs), name: 'measured of ' + fmtHours(it.t1 - it.t0) });
    tipRows(tip, cfg.tipTitle(it), rows);
    placeTip(host, tip, m.l + band * (i + 0.5), m.t + ih / 3);
  };
  const hide = () => { cur = null; groups.forEach(g => g.classList.remove('dim')); tip.hidden = true; };
  hit.addEventListener('pointermove', ev => {
    const r = svg.getBoundingClientRect();
    show(Math.floor((ev.clientX - r.left - m.l) / band));
  });
  hit.addEventListener('pointerleave', hide);
  svg.addEventListener('focus', () => show(cur ?? n - 1));
  svg.addEventListener('blur', hide);
  svg.addEventListener('keydown', ev => {
    if (ev.key === 'ArrowLeft') { show(Math.max(0, (cur ?? n) - 1)); ev.preventDefault(); }
    if (ev.key === 'ArrowRight') { show(Math.min(n - 1, (cur ?? -1) + 1)); ev.preventDefault(); }
    if (ev.key === 'Escape') hide();
  });
  host.replaceChildren(svg, tip);
}

function table(wrap, head, rows) {
  wrap.replaceChildren(h('table', null,
    h('thead', null, h('tr', null, ...head.map((c, i) => h('th', { class: i ? 'n' : '', text: c })))),
    h('tbody', null, ...rows.map(r => h('tr', null, ...r.map((c, i) => h('td', { class: i ? 'n' : '', text: c })))))));
}

// ---------- rendering ----------
function renderHeader() {
  const s = S.summary;
  if (!s) return;
  const hst = s.host;
  $('title').textContent = hst.product;
  const parts = [hst.chip, fmtGB(hst.memory) + ' memory', hst.hostname];
  if (num(s.since)) parts.push('tracking since ' + DF.md.format(d(s.since)));
  $('host').textContent = parts.join(' · ');
}

function renderStatus() {
  const el = $('status');
  el.classList.toggle('ok', S.online === true);
  el.classList.toggle('bad', S.online === false);
  $('status-text').textContent = S.online === true ? 'Live' : S.online === false ? 'Offline, retrying' : 'Connecting';
}

function renderNow() {
  const L = S.live;
  const n = L && L.now;
  if (!n) return;
  $('now-sys').replaceChildren(document.createTextNode(n.sys < 10 ? n.sys.toFixed(1) : Math.round(n.sys).toLocaleString()), h('span', { class: 'unit', text: 'W' }));
  document.title = `${fmtW(n.sys)} · ${S.summary ? S.summary.host.product : 'Power'}`;
  $('now-meta').textContent = `GPU ${pct(n.gpu_util)} busy · CPU ${pct(n.cpu_util)} busy · ${fmtGB(n.mem_used)} of ${fmtGB(n.mem_total)} memory in use`
    + (L.sys_source === 'estimate' ? ' · estimated (no SMC total on this Mac)' : '');
  $('now-model').textContent = fmtW(n.model);
  $('now-model-meta').textContent = n.sys > 0
    ? `${pct(n.model / n.sys)} of system · ${fmtW(n.model_direct)} measured CPU + GPU`
    : '';
  $('now-base').textContent = n.base > 0 ? fmtW(n.base) : '–';

  // Component breakdown: one whole, split into parts. Chips that don't report DRAM leave it in "rest of system".
  const comps = COMP.filter(c => c.key !== 'dram' || n.dram !== null);
  const dram = n.dram || 0;
  const other = Math.max(0, n.sys - n.cpu - n.gpu - n.ane - dram);
  const vals = { cpu: n.cpu, gpu: n.gpu, ane: n.ane, dram, other };
  const total = Math.max(n.sys, n.cpu + n.gpu + n.ane + dram);
  const bar = $('segbar');
  const printed = new Set();
  bar.replaceChildren();
  bar.setAttribute('aria-label', 'Power by component: ' + comps.map(c => `${c.name} ${fmtW(vals[c.key])}`).join(', '));
  // Widths proportional to the values; parts under 2px draw nothing (their value is in the legend).
  const drawn = comps.filter(c => vals[c.key] > 0 && total > 0 && vals[c.key] / total * bar.clientWidth >= 2);
  const bw = bar.clientWidth - 2 * Math.max(0, drawn.length - 1);
  for (const c of drawn) {
    const v = vals[c.key];
    const share = v / total;
    const px = Math.max(2, share * bw);
    const part = h('div', { class: 'part' + (c.darkInk ? ' dark-ink' : ''), tabindex: 0,
      style: `width: ${px.toFixed(1)}px; background: ${c.color}`, 'aria-label': `${c.name} ${fmtW(v)}, ${pct(share)}` });
    const label = fmtW(v);
    if (px >= label.length * 7 + 18) { part.textContent = label; part.classList.add('labeled'); printed.add(c.key); }
    const showTip = () => {
      let tip = bar.querySelector('.tip');
      if (!tip) { tip = h('div', { class: 'tip' }); bar.append(tip); }
      tipRows(tip, c.name, [{ color: c.color, box: true, value: fmtW(v), name: pct(share) + ' of system' }]);
      tip.hidden = false;
      tip.style.left = Math.max(0, Math.min(part.offsetLeft, bar.clientWidth - tip.offsetWidth)) + 'px';
      tip.style.top = '-34px';
    };
    const hideTip = () => { const t = bar.querySelector('.tip'); if (t) t.hidden = true; };
    part.addEventListener('pointerenter', showTip);
    part.addEventListener('pointerleave', hideTip);
    part.addEventListener('focus', showTip);
    part.addEventListener('blur', hideTip);
    bar.append(part);
  }
  $('seg-legend').replaceChildren(...comps.map(c => h('li', null,
    h('span', { class: 'key-box', style: 'background:' + c.color }),
    printed.has(c.key) ? c.name : `${c.name} ${fmtW(vals[c.key])}`)));

  // Loaded models (Ollama / LM Studio APIs) and per-process table.
  $('loaded').replaceChildren(...(L.loaded || []).map(mm => h('span', { class: 'chip' },
    mm.name, h('span', { text: ' · ' + [mm.server, mm.detail, num(mm.vram) && mm.vram > 0 ? fmtGB(mm.vram) : null].filter(Boolean).join(' · ') }))));
  // Model servers always; anything else only when it draws something measurable.
  const shownProcs = (L.procs || []).filter(p => p.model || p.cpu_w + p.gpu_w >= 0.01).slice(0, 12);
  const rows = shownProcs.map(p => {
    const name = h('span', { class: 'proc' }, h('span', { class: p.model ? 'mdot' : 'ndot' }), p.label);
    const cell = h('td', null, name);
    if (p.hint) cell.append(h('span', { class: 'hint', text: p.hint }));
    if (p.model) cell.append(h('span', { class: 'tag', text: 'model server' }));
    if (p.model && p.cpu_w + p.gpu_w < 0.01) cell.append(h('span', { class: 'hint', text: 'idle' }));
    return h('tr', null, cell,
      h('td', { class: 'n', text: fmtW(p.cpu_w + p.gpu_w) }),
      h('td', { class: 'n', text: fmtW(p.cpu_w) }),
      h('td', { class: 'n', text: fmtW(p.gpu_w) }),
      h('td', { class: 'n', text: pct(p.gpu_busy) }),
      h('td', { class: 'n', text: fmtGB(p.mem) }));
  });
  $('procs-now').replaceChildren(...(rows.length ? rows : [h('tr', null, h('td', { colspan: 6, class: 'empty', text: 'Nothing is drawing measurable power right now.' }))]));
  const notes = [];
  if (n.cpu_source === 'smc') notes.push("On this Mac the chip's CPU energy counter doesn't update, so CPU is the SMC's CPU power-rail reading (PSVR).");
  else if (n.cpu_source === 'processes') notes.push('On this Mac CPU is the sum of per-process CPU energy.');
  if (n.dram === null) notes.push("This chip doesn't report memory (DRAM) power, so it is part of rest of system.");
  $('comp-note').textContent = notes.length ? ' ' + notes.join(' ') : '';
  $('overhead').textContent = num(L.tracker_w)
    ? `The tracker itself draws ${L.tracker_w < 0.01 ? 'less than 0.01 W' : 'about ' + fmtW(L.tracker_w)}.` : '';
}

function renderLive() {
  const pts = S.points;
  if (!pts.length) return;
  const now = pts[pts.length - 1][0];
  const t = pts.map(p => p[0]);
  const base = S.live && S.live.now ? S.live.now.base : null;
  lineChart($('live-chart'), {
    label: 'System and model-server power over the last 15 minutes',
    x: [now - WINDOW, now], t, maxGap: Math.max(5, (S.live ? S.live.interval : 1) * 5), endWithin: 10,
    series: [
      { ...SYS, values: pts.map(p => p[1]) },
      { ...MODEL, values: pts.map(p => p[2]), area: true },
    ],
    ref: base > 0 ? { name: 'Idle floor', value: base } : null,
    tipTitle: tt => DF.hms.format(d(tt)),
    extra: i => [
      { value: fmtW(pts[i][3]), name: 'CPU' }, { value: fmtW(pts[i][4]), name: 'GPU' },
      ...(pts[i][6] === null ? [] : [{ value: fmtW(pts[i][6]), name: 'DRAM' }]),
    ],
  });
  legend($('live-legend'), [{ ...SYS }, { ...MODEL }, { name: 'Idle floor', kind: 'dash' }]);
  if (!$('live-table').hidden) {
    // Per-minute averages keep the table readable.
    const byMin = new Map();
    for (const p of pts) {
      const k = Math.floor(p[0] / 60) * 60;
      const a = byMin.get(k) || [0, 0, 0, 0, 0];
      a[0] += p[1]; a[1] += p[2]; a[2] += p[3]; a[3] += p[4]; a[4]++;
      byMin.set(k, a);
    }
    table($('live-table'), ['Minute', 'System', 'Model servers', 'CPU', 'GPU'],
      [...byMin.entries()].reverse().map(([k, a]) => [DF.hm.format(d(k)), fmtW(a[0] / a[4]), fmtW(a[1] / a[4]), fmtW(a[2] / a[4]), fmtW(a[3] / a[4])]));
  }
}

function renderSummary() {
  const s = S.summary;
  if (!s) return;
  renderHeader();
  const t = s.today, mo = s.month;
  $('today').textContent = fmtE(t.wh);
  $('today-meta').textContent = [money(costOf(t.wh)), `model servers ${fmtE(t.model_wh)}`,
    num(s.yesterday.wh) && s.yesterday.wh > 0 ? `yesterday ${fmtE(s.yesterday.wh)}` : null].filter(Boolean).join(' · ');
  $('month').textContent = fmtE(mo.wh);
  $('month-meta').textContent = [money(costOf(mo.wh)),
    num(s.month_projected_wh) ? `on pace for ${fmtE(s.month_projected_wh)}` : null].filter(Boolean).join(' · ') || 'Builds up as the tracker runs';
  if (s.sys_source === 'estimate' && !$('est-note')) $('src-note').prepend(h('b', { id: 'est-note', text: 'This Mac exposes no SMC total, so system power is the sum of CPU, GPU, ANE and DRAM. ' }));
}

function renderRange() {
  const r = S.rangeData;
  if (!r) return;
  const T = r.totals;
  const span = r.to - r.from;
  $('r-energy').textContent = fmtE(T.wh);
  $('r-energy-meta').textContent = `Measured ${fmtHours(T.secs)} of ${fmtHours(span)}`;
  const c = costOf(T.wh);
  $('r-cost').textContent = c != null ? money(c) : '–';
  $('r-cost-meta').textContent = c != null && num(T.avg_w)
    ? `About ${money(T.avg_w * 730 / 1000 * S.price)} a month at this average`
    : 'Set a price per kWh at the top';
  $('r-model').textContent = fmtE(T.model_wh);
  $('r-model-meta').textContent = T.wh > 0 ? `${pct(T.model_wh / T.wh)} of energy · ${fmtE(T.model_direct_wh)} measured CPU + GPU` : ' ';
  $('r-avg').textContent = fmtW(T.avg_w);
  $('r-avg-meta').textContent = num(T.secs) && T.secs > 0 && T.base_wh > 0 ? `Idle floor averaged ${fmtW(T.base_wh * 3600 / T.secs)}` : ' ';
  $('r-peak').textContent = T.peak_w > 0 ? fmtW(T.peak_w) : '–';

  const L = r.line;
  const hasLine = L.sys.some(num);
  const hc = $('hist-chart');
  if (!hasLine) {
    hc.replaceChildren(h('div', { class: 'empty', text: 'History builds up as the tracker runs. The first point appears after a minute or two.' }));
  } else {
    lineChart(hc, {
      label: 'Average system and model-server power over the selected range',
      x: [r.from, r.to], t: L.t, height: 240,
      series: [{ ...SYS, values: L.sys }, { ...MODEL, values: L.model, area: true }],
      tipTitle: tt => (L.bucket >= 3600 ? DF.full : DF.full).format(d(tt)) + (L.bucket > 60 ? ` (+${fmtHours(L.bucket)})` : ''),
      extra: i => [
        { value: fmtW(L.peak[i]), name: 'peak' }, { value: fmtW(L.base[i]), name: 'idle floor' },
        { value: pct(L.gpu_util[i]), name: 'GPU busy' },
      ],
    });
  }
  legend($('hist-legend'), [{ ...SYS }, { ...MODEL }]);
  if (!$('hist-table').hidden) {
    const rows = [];
    for (let i = L.t.length - 1; i >= 0; i--) if (num(L.sys[i])) rows.push([DF.full.format(d(L.t[i])), fmtW(L.sys[i]), fmtW(L.model[i]), fmtW(L.base[i]), fmtW(L.peak[i]), pct(L.gpu_util[i])]);
    table($('hist-table'), ['Period start', 'System', 'Model servers', 'Idle floor', 'Peak', 'GPU busy'], rows);
  }

  // Energy per hour / day, split into idle floor, model servers and everything else.
  const B = r.bars;
  $('bars-h').textContent = B.unit === 'hour' ? 'Energy per hour' : 'Energy per day';
  const items = B.items.map(b => ({
    t0: b.start, t1: b.end, secs: b.secs,
    segs: [b.base_wh, b.model_wh, Math.max(0, b.wh - b.base_wh - b.model_wh)],
  }));
  const bc = $('bars-chart');
  if (!items.some(it => it.segs.some(v => v > 0))) {
    bc.replaceChildren(h('div', { class: 'empty', text: 'No energy recorded in this range yet.' }));
  } else {
    barChart(bc, {
      label: `Energy per ${B.unit}, split into idle floor, model servers and everything else`,
      items, keys: BAR_KEYS,
      xLabel: it => B.unit === 'hour' ? DF.hm.format(d(it.t0)) : (items.length <= 7 ? DF.wmd : DF.md).format(d(it.t0)),
      tipTitle: it => B.unit === 'hour' ? `${DF.wmd.format(d(it.t0))}, ${DF.hm.format(d(it.t0))}–${DF.hm.format(d(it.t1))}` : DF.wmd.format(d(it.t0)),
    });
  }
  legend($('bars-legend'), BAR_KEYS.slice().reverse().map(k => ({ ...k, kind: 'box' })));
  if (!$('bars-table').hidden) {
    table($('bars-table'), [B.unit === 'hour' ? 'Hour' : 'Day', 'Total', 'Model servers', 'Idle floor', 'Everything else', 'Cost', 'Measured'],
      items.slice().reverse().map(it => {
        const tot = it.segs[0] + it.segs[1] + it.segs[2];
        return [B.unit === 'hour' ? DF.full.format(d(it.t0)) : DF.wmd.format(d(it.t0)), fmtE(tot), fmtE(it.segs[1]), fmtE(it.segs[0]), fmtE(it.segs[2]), money(costOf(tot)) || '–', fmtHours(it.secs)];
      }));
  }

  // Process energy table.
  $('pc-cost-h').hidden = S.price == null;
  const prow = r.procs.map(p => {
    const e = p.cpu_wh + p.gpu_wh;
    const cell = h('td', null, h('span', { class: 'proc' }, h('span', { class: p.model ? 'mdot' : 'ndot' }), p.label));
    if (p.model) cell.append(h('span', { class: 'tag', text: 'model server' }));
    const tr = h('tr', null, cell,
      h('td', { class: 'n', text: fmtE(e) }), h('td', { class: 'n', text: fmtE(p.cpu_wh) }),
      h('td', { class: 'n', text: fmtE(p.gpu_wh) }), h('td', { class: 'n', text: T.wh > 0 ? pct(e / T.wh, 1) : '–' }));
    if (S.price != null) tr.append(h('td', { class: 'n', text: money(costOf(e)) }));
    return tr;
  });
  $('procs-range').replaceChildren(...(prow.length ? prow : [h('tr', null, h('td', { colspan: 6, class: 'empty', text: 'Per-process history appears after the first minute.' }))]));
  renderLLM(r);
}

// Requests and tokens from the model server's own usage history, with the energy measured for it.
function renderLLM(r) {
  const L = r.llm, card = $('llm-card');
  card.hidden = !L;
  if (!L) return;
  const t = L.total;
  $('llm-meta').textContent = `${L.source} · energy above the idle floor`;
  // Show cost when a price is set, energy otherwise; per n items, scaled to k.
  const per = (wh, n, k) => n > 0 && num(wh) ? wh / n * k : null;
  const tile = (id, e, extra) => {
    const c = costOf(e);
    $(id).textContent = e == null ? '–' : c != null ? money(c) : fmtE(e);
    $(id + '-meta').textContent = [e != null && c != null ? fmtE(e) : null, extra].filter(Boolean).join(' · ') || ' ';
  };
  $('llm-req').textContent = t.requests.toLocaleString();
  $('llm-req-meta').textContent = t.requests
    ? `${fmtTok(t.prompt_tokens)} in · ${fmtTok(t.completion_tokens)} out · ${fmtE(t.wh)}` : 'None in the hours measured';
  tile('llm-per-req', per(t.wh, t.requests, 1),
    t.requests ? `about ${fmtTok(t.prompt_tokens / t.requests)} in, ${fmtTok(t.completion_tokens / t.requests)} out` : null);
  tile('llm-per-in', per(t.prefill_wh, t.prompt_tokens, 1e6),
    t.prompt_tokens ? `${pct(t.cached_tokens / t.prompt_tokens)} from cache` : null);
  tile('llm-per-out', per(t.generation_wh, t.completion_tokens, 1e6),
    t.generation_s > 0 ? `${Math.round(t.completion_tokens / t.generation_s)} tokens/s` : null);

  const cell = e => {
    if (e == null) return h('td', { class: 'n', text: '–' });
    const c = costOf(e);
    return c != null ? h('td', { class: 'n' }, money(c), h('div', { class: 'sub2', text: fmtE(e) }))
                     : h('td', { class: 'n', text: fmtE(e) });
  };
  const rows = L.models.map(m => h('tr', null,
    h('td', { text: m.name }),
    h('td', { class: 'n', text: m.requests.toLocaleString() }),
    h('td', { class: 'n' }, fmtTok(m.prompt_tokens),
      m.prompt_tokens ? h('div', { class: 'sub2', text: `${pct(m.cached_tokens / m.prompt_tokens)} cached` }) : null),
    h('td', { class: 'n', text: fmtTok(m.completion_tokens) }),
    cell(m.wh),
    cell(per(m.wh, m.requests, 1)),
    cell(per(m.prefill_wh, m.prompt_tokens, 1e6)),
    cell(per(m.generation_wh, m.completion_tokens, 1e6))));
  $('llm-models').replaceChildren(...(rows.length ? rows
    : [h('tr', null, h('td', { colspan: 8, class: 'empty', text: 'No requests in the hours the tracker measured.' }))]));

  const notes = [`Energy is what ${L.source} drew above the idle floor in the clock hours the tracker measured fully, matched with ${L.source}'s own hourly request and token counts. It is split between models by time busy, and between input and output by time spent reading the prompt versus writing the answer. Reading the prompt usually works the GPU harder, so the input figures may be on the low side.`];
  if (L.idle_wh >= 0.001) notes.push(`${L.source} also used ${fmtE(L.idle_wh)} in hours with no requests; that isn't counted above.`);
  if (L.skipped_requests) notes.push(`${L.skipped_requests.toLocaleString()} requests from hours the tracker wasn't fully running are left out.`);
  $('llm-note').textContent = notes.join(' ');
}

// ---------- data ----------
async function getJSON(url) {
  const r = await fetch(url, { cache: 'no-store' });
  if (!r.ok) throw new Error(r.status + ' ' + url);
  return r.json();
}
async function pollLive() {
  if (S.liveBusy || document.hidden) return;
  S.liveBusy = true;
  try {
    const L = await getJSON('/api/live?since=' + S.lastTs);
    S.live = L;
    if (L.points.length) {
      S.points.push(...L.points);
      S.lastTs = L.points[L.points.length - 1][0];
      const cut = S.lastTs - WINDOW - 2;
      let i = 0; while (i < S.points.length && S.points[i][0] < cut) i++;
      if (i) S.points.splice(0, i);
    }
    S.online = true; S.failures = 0;
    renderNow(); renderLive();
  } catch (e) {
    if (++S.failures >= 3) S.online = false;
  } finally {
    S.liveBusy = false;
    renderStatus();
  }
}
async function pollSummary() {
  try {
    S.summary = await getJSON('/api/summary');
    if (S.serverPrice === null && localStorage.getItem('pt.price') === null && S.summary.price != null) {
      S.price = S.summary.price; $('price').value = S.price;
    }
    if (localStorage.getItem('pt.currency') === null) { S.currency = S.summary.currency; $('currency').value = S.currency; }
    S.serverPrice = S.summary.price;
    renderSummary();
  } catch (e) { /* status comes from the live poll */ }
}
async function pollRange() {
  const charts = ['hist-chart', 'bars-chart'].map($);
  charts.forEach(c => c.classList.add('stale'));
  try {
    const key = S.range;
    const r = await getJSON('/api/range?range=' + key);
    if (key === S.range) { S.rangeData = r; renderRange(); }
  } catch (e) { /* keep the previous render */ }
  finally { charts.forEach(c => c.classList.remove('stale')); }
}

function setRange(r) {
  S.range = r;
  localStorage.setItem('pt.range', r);
  for (const b of $('range').querySelectorAll('button')) b.setAttribute('aria-pressed', String(b.dataset.r === r));
  $('csv').href = '/api/export.csv?range=' + r;
  pollRange();
}

function init() {
  const sp = localStorage.getItem('pt.price');
  if (sp !== null) { S.price = sp === '' ? null : Number(sp); $('price').value = sp; }
  const sc = localStorage.getItem('pt.currency');
  if (sc) { S.currency = sc; $('currency').value = sc; } else { $('currency').value = S.currency; }
  $('price').addEventListener('change', e => {
    const v = e.target.value.trim();
    S.price = v === '' || !(Number(v) >= 0) ? null : Number(v);
    localStorage.setItem('pt.price', S.price == null ? '' : String(S.price));
    renderSummary(); renderRange();
  });
  $('currency').addEventListener('change', e => {
    const v = e.target.value.trim().toUpperCase();
    if (/^[A-Z]{3}$/.test(v)) { S.currency = v; localStorage.setItem('pt.currency', v); }
    e.target.value = S.currency;
    renderSummary(); renderRange();
  });
  for (const b of $('range').querySelectorAll('button')) b.addEventListener('click', () => setRange(b.dataset.r));
  for (const b of document.querySelectorAll('button[data-table]')) b.addEventListener('click', () => {
    const k = b.dataset.table, on = b.getAttribute('aria-pressed') !== 'true';
    b.setAttribute('aria-pressed', String(on));
    $(k + '-table').hidden = !on;
    if (k === 'live') renderLive(); else renderRange();
  });
  let rt;
  window.addEventListener('resize', () => { clearTimeout(rt); rt = setTimeout(() => { renderNow(); renderLive(); renderRange(); }, 120); });
  document.addEventListener('visibilitychange', () => { if (!document.hidden) { pollLive(); pollSummary(); } });

  setRange(['24h', '7d', '30d', '90d'].includes(S.range) ? S.range : '24h');
  pollSummary(); pollLive();
  setInterval(pollLive, 1000);
  setInterval(pollSummary, 15000);
  setInterval(pollRange, 60000);
}
init();
</script>
</body>
</html>
"""#
