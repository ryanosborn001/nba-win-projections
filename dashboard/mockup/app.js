/* NBA Win Projections: Stage 0 design preview.
   Vanilla JS, hash routing (#/league, #/team/SAS, #/players, #/about).
   All records, projections, odds, shares, availability and wins added are PLACEHOLDERS. */
(function () {
  "use strict";
  const M = window.MOCK;
  const TEAMS = M.teams;
  const byTm = Object.fromEntries(TEAMS.map(t => [t.tm, t]));
  const app = document.getElementById("app");
  const tip = document.getElementById("tip");

  // ---------- plain-English explanations (detail on demand) ----------
  const INFO = {
    projected: "<b>Projected record</b>: the team's real wins so far, plus the average number of wins across 10,000 simulations of every game it has left.",
    range: "<b>80% range</b>: in 8 of every 10 simulated seasons, the team finished with a win total inside this range.",
    odds: "<b>Playoffs</b> = finishing in the top 6 of its conference. <b>Play-in</b> = finishing 7th–10th and getting a play-in game. <b>Miss</b> = 11th or lower.",
    rapm: "<b>Offence / defence rating</b>: points per 100 possessions a player adds on offence (or saves on defence) compared with an average NBA player, from OpenRAPM. 0 is average; +3 is very good; −3 hurts the team.",
    teamrating: "<b>Team rating</b>: the team's points per 100 possessions better (+) or worse (−) than an average team. It combines its players' ratings (weighted by how much each plays) with how the team has actually played so far.",
    wins: "<b>Wins added</b>: how many wins a player is worth compared with a <i>replacement</i> player, the kind of fringe player any team could sign. Offence and defence are shown separately. Switch to “vs average” to compare against a typical NBA player instead.",
    plays: "<b>Plays</b>: the share of the game he's on court <i>when he's available</i>. Games he missed through injury don't count against him.",
    seeds: "<b>Seed chances</b>: how often the team finished in each spot in its conference across the simulations. Seeds 1–6 go straight to the playoffs; 7–10 go to the play-in.",
    trend: "<b>Projection over time</b>: how this team's projected win total has changed day by day. The real history starts on the dashboard's launch day."
  };
  const info = key => `<button class="info" type="button" data-info="${key}" aria-label="What does this mean?" aria-expanded="false">i</button>`;

  // ---------- formatting ----------
  const sgn = (x, d = 1) => { const r = +x.toFixed(d); return (r > 0 ? "+" : r < 0 ? "−" : "") + Math.abs(r).toFixed(d); };
  const pct = p => p >= 0.995 ? ">99%" : p > 0 && p < 0.005 ? "<1%" : Math.round(p * 100) + "%";
  const rec = (w, l) => `${w}–${l}`;
  const projRec = t => rec(Math.round(t.proj_w), 82 - Math.round(t.proj_w));
  const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const signClass = x => x > 0.05 ? "pos" : x < -0.05 ? "neg" : "";
  const rankOf = (key, tm) => [...TEAMS].sort((a, b) => b[key] - a[key]).findIndex(t => t.tm === tm) + 1;
  const ord = n => n + (["th", "st", "nd", "rd"][(n % 100 - 20) % 10] || ["th", "st", "nd", "rd"][n % 100] || "th");

  // ---------- hover tooltip ----------
  function showTip(html, e) {
    tip.innerHTML = html; tip.classList.add("show");
    const pad = 14, r = tip.getBoundingClientRect();
    let x = e.clientX + pad, y = e.clientY + pad;
    if (x + r.width > innerWidth - 8) x = e.clientX - r.width - pad;
    if (y + r.height > innerHeight - 8) y = e.clientY - r.height - pad;
    tip.style.left = x + "px"; tip.style.top = y + "px";
  }
  const hideTip = () => tip.classList.remove("show");
  document.addEventListener("mousemove", e => {
    const el = e.target.closest("[data-tip]");
    el ? showTip(el.getAttribute("data-tip"), e) : hideTip();
  });

  // ---------- info popovers ----------
  let pop = null;
  function closePop() { if (pop) { pop.el.remove(); pop.btn.setAttribute("aria-expanded", "false"); pop = null; } }
  document.addEventListener("click", e => {
    const b = e.target.closest(".info");
    if (!b) { if (pop && !e.target.closest(".popover")) closePop(); return; }
    e.preventDefault(); e.stopPropagation();
    if (pop && pop.btn === b) return closePop();
    closePop();
    const el = document.createElement("div");
    el.className = "popover"; el.setAttribute("role", "dialog"); el.innerHTML = INFO[b.dataset.info] || "";
    document.body.appendChild(el);
    const r = b.getBoundingClientRect(), w = el.offsetWidth;
    el.style.left = Math.max(8, Math.min(scrollX + r.left - w / 2 + 8, scrollX + innerWidth - w - 8)) + "px";
    el.style.top = scrollY + r.bottom + 8 + "px";
    b.setAttribute("aria-expanded", "true"); pop = { el, btn: b };
  });
  document.addEventListener("keydown", e => { if (e.key === "Escape") closePop(); });

  // ---------- shared bits ----------
  const preview = `<div class="preview-note" role="note"><strong>Design preview.</strong> Team and player names and OpenRAPM ratings are real; records, projections, odds, playing time, injuries and wins added are placeholders.</div>`;
  const fresh = `<p class="freshness">Updated ${M.updated} · Player ratings through ${M.rapm_through}</p>`;
  const SEGLABEL = { conf: "Conference", view: "View", frame: "Time frame", base: "Compared with" };
  const seg = (name, opts, cur) => `<div class="seg" role="group" aria-label="${SEGLABEL[name] || name}">${opts.map(([v, l]) =>
    `<button type="button" data-seg="${name}" data-v="${v}" aria-pressed="${v === cur}">${l}</button>`).join("")}</div>`;
  const W_MIN = 10, W_MAX = 72, wx = w => ((w - W_MIN) / (W_MAX - W_MIN)) * 100;
  const oddsBar = t => `<div class="odds" data-tip="<div class='t-title'>${esc(t.city + " " + t.name)}</div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-po)'></span>Playoffs (top 6)</span><b>${pct(t.p_top6)}</b></div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-pi)'></span>Play-in (7–10)</span><b>${pct(t.p_playin)}</b></div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-out)'></span>Miss</span><b>${pct(t.p_out)}</b></div>">
      ${t.p_top6 > 0 ? `<span class="po" style="width:${t.p_top6 * 100}%"></span>` : ""}
      ${t.p_playin > 0 ? `<span class="pi" style="width:${t.p_playin * 100}%"></span>` : ""}
      ${t.p_out > 0 ? `<span class="out" style="width:${t.p_out * 100}%"></span>` : ""}</div>`;

  // ======================= LEAGUE =======================
  const L = { conf: "All", view: "cards", sort: "proj_w", dir: -1 };
  const SORTS = { proj_w: "Projected wins", p_top6: "Playoff chance", w: "Current wins", net: "Team rating" };

  function sortTeams(list) {
    const k = L.sort;
    return [...list].sort((a, b) => L.dir * (a[k] - b[k]) || b.proj_w - a.proj_w);
  }

  function card(t) {
    return `<a class="card" href="#/team/${t.tm}" style="--team:${t.color}">
      <div class="card-top"><div><div class="city">${esc(t.city)}</div><div class="team">${esc(t.name)}</div></div>
      <div class="seedtag">Proj. ${ord(t.conf_rank)} ${t.conf}</div></div>
      <div class="proj"><b class="num">${projRec(t)}</b><span class="now">now ${rec(t.w, t.l)}</span></div>
      <div class="range" data-tip="<div class='t-title'>${esc(t.name)}: ${t.proj_w.toFixed(1)} wins</div>80% range: ${t.lo}–${t.hi} wins">
        <div class="track"></div>
        <div class="tick" style="left:${wx(41)}%"></div>
        <div class="band" style="left:${wx(t.lo)}%;width:${wx(t.hi) - wx(t.lo)}%"></div>
        <div class="dot" style="left:${wx(t.proj_w)}%"></div>
      </div>
      <div class="range-labels"><span>${W_MIN}</span><span>41 wins</span><span>${W_MAX}</span></div>
      ${oddsBar(t)}
      <div class="odds-text"><span>Playoffs <b>${pct(t.p_top6)}</b></span><span>Play-in <b>${pct(t.p_playin)}</b></span></div>
    </a>`;
  }

  function leagueCards() {
    const confs = L.conf === "All" ? ["East", "West"] : [L.conf];
    return confs.map(c => `<section class="conf-block"><h2 class="conf-title">${c}ern Conference</h2>
      <div class="grid">${sortTeams(TEAMS.filter(t => t.conf === c)).map(card).join("")}</div></section>`).join("");
  }

  const COLS = [
    ["team", "Team", "", null], ["w", "Record", "r", null], ["proj_w", "Projected", "r", "projected"],
    ["range", "80% range", "", "range"], ["p_top6", "Playoffs", "r", "odds"], ["p_playin", "Play-in", "r", null],
    ["p_out", "Miss", "r", null], ["off", "Off.", "r", "teamrating"], ["def", "Def.", "r", null], ["net", "Net", "r", null]
  ];

  function leagueTable() {
    const list = sortTeams(L.conf === "All" ? TEAMS : TEAMS.filter(t => t.conf === L.conf));
    const showCuts = L.conf !== "All" && L.sort === "proj_w" && L.dir === -1;
    const head = COLS.map(([k, l, a, inf]) => {
      const sortable = !["team", "range"].includes(k);
      const s = L.sort === k ? ` aria-sort="${L.dir < 0 ? "descending" : "ascending"}"` : "";
      return `<th class="${a} ${sortable ? "sortable" : ""}" ${sortable ? `data-sort="${k}"` : ""}${s} scope="col">${l}${inf ? info(inf) : ""}${sortable ? `<span class="arrow">${L.sort === k && L.dir > 0 ? "▲" : "▼"}</span>` : ""}</th>`;
    }).join("");
    let rows = "";
    list.forEach((t, i) => {
      const cut = showCuts && (i === 5 || i === 9);
      rows += `<tr class="${cut ? "cutline" : ""}" style="--team:${t.color}">
        <td><a class="team-cell" href="#/team/${t.tm}"><span class="team-chip"></span>${esc(t.city)} ${esc(t.name)}</a></td>
        <td class="r num">${rec(t.w, t.l)}</td>
        <td class="r num"><b>${projRec(t)}</b></td>
        <td><span class="rangecell" data-tip="${t.lo}–${t.hi} wins (80% range)"><span class="band" style="left:${wx(t.lo)}%;width:${wx(t.hi) - wx(t.lo)}%"></span><span class="dot" style="left:${wx(t.proj_w)}%"></span></span></td>
        <td class="r num">${pct(t.p_top6)}</td><td class="r num">${pct(t.p_playin)}</td><td class="r num muted">${pct(t.p_out)}</td>
        <td class="r signed ${signClass(t.off)}">${sgn(t.off)}</td><td class="r signed ${signClass(t.def)}">${sgn(t.def)}</td>
        <td class="r signed ${signClass(t.net)}">${sgn(t.net)}</td></tr>`;
      if (cut) rows += `<tr class="cut-label"><td colspan="10">${i === 5 ? "↑ Playoff spots" : "↑ Play-in spots"}</td></tr>`;
    });
    return `<div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody>${rows}</tbody></table></div>`;
  }

  function renderLeague() {
    app.innerHTML = `${preview}
      <h1>Where every team is headed</h1>
      <p class="lede">Each team's projected final record, starting from its real wins so far. Built from player impact ratings and how teams have actually played.</p>
      ${fresh}
      <div class="controls">
        ${seg("conf", [["All", "Both"], ["East", "East"], ["West", "West"]], L.conf)}
        ${seg("view", [["cards", "Cards"], ["table", "Table"]], L.view)}
        <label class="sr-only" for="sortby">Sort by</label>
        <select class="select" id="sortby">${Object.entries(SORTS).map(([k, l]) => `<option value="${k}" ${k === L.sort ? "selected" : ""}>Sort: ${l}</option>`).join("")}</select>
        <span class="spacer"></span>
        <div class="legend">
          <span><span class="swatch" style="background:#b6d5f8"></span>80% range ${info("range")}</span>
          <span><span class="swatch" style="background:var(--odds-po)"></span>Playoffs</span>
          <span><span class="swatch" style="background:var(--odds-pi)"></span>Play-in ${info("odds")}</span>
        </div>
      </div>
      ${L.view === "cards" ? leagueCards() : leagueTable()}`;
    app.querySelector("#sortby").onchange = e => { L.sort = e.target.value; L.dir = -1; renderLeague(); };
    app.querySelectorAll("[data-seg]").forEach(b => b.onclick = () => { L[b.dataset.seg] = b.dataset.v; renderLeague(); });
    app.querySelectorAll("th[data-sort]").forEach(th => th.onclick = e => {
      if (e.target.closest(".info")) return;
      const k = th.dataset.sort; L.dir = L.sort === k ? -L.dir : -1; L.sort = k; renderLeague();
    });
  }

  // ======================= TEAM =======================
  const T = { frame: "full", base: "rep", sort: "war", dir: -1 };

  function playerWins(p, t) {
    const frac = T.frame === "full" ? 1 : T.frame === "todate" ? t.g / 82 : (82 - t.g) / 82;
    const shift = T.base === "avg" ? 0.75 * p.share * 82 * 0.99 / 30 / 1.4 : 0;   // mock replacement→average shift
    const o = (p.war_off - shift) * frac, d = (p.war_def - shift) * frac;
    return { o, d, tot: o + d };
  }

  function teamEquation(t, players) {
    const frac = T.frame === "full" ? 1 : T.frame === "todate" ? t.g / 82 : (82 - t.g) / 82;
    const target = T.frame === "full" ? t.proj_w : T.frame === "todate" ? t.w : t.proj_w - t.w;
    const sumP = players.reduce((s, p) => s + playerWins(p, t).tot, 0);
    const shiftAll = players.reduce((s, p) => s + 2 * 0.75 * p.share * 82 * 0.99 / 30 / 1.4, 0);
    const base = (T.base === "avg" ? 41 : 41 - shiftAll) * frac;
    return { base, sumP, other: target - base - sumP, target };
  }

  function sampleTrend(t) {         // placeholder history ending at today's projection
    const n = 14, pts = []; let v = t.proj_w - 3 * Math.sign(t.net || 1) + 1.2;
    for (let i = 0; i < n; i++) { v += (t.proj_w - v) * 0.25 + Math.sin(i * 1.7 + t.net) * 0.7; pts.push(i === n - 1 ? t.proj_w : v); }
    return pts.map((y, i) => ({ d: new Date(2026, 11, 5 + i), y, lo: y - 6 + i * 0.05, hi: y + 6 - i * 0.05 }));
  }

  function trendSvg(t) {
    const pts = sampleTrend(t), W = 520, H = 190, P = { l: 34, r: 14, t: 12, b: 26 };
    const ys = pts.flatMap(p => [p.lo, p.hi]), y0 = Math.floor(Math.min(...ys) / 5) * 5, y1 = Math.ceil(Math.max(...ys) / 5) * 5;
    const X = i => P.l + (i / (pts.length - 1)) * (W - P.l - P.r), Y = v => P.t + (1 - (v - y0) / (y1 - y0)) * (H - P.t - P.b);
    let grid = "";
    for (let v = y0; v <= y1; v += 5) grid += `<line x1="${P.l}" x2="${W - P.r}" y1="${Y(v)}" y2="${Y(v)}" stroke="var(--line)"/><text x="${P.l - 6}" y="${Y(v) + 4}" text-anchor="end" font-size="11" fill="var(--ink-2)">${v}</text>`;
    const band = pts.map((p, i) => `${X(i)},${Y(p.hi)}`).join(" ") + " " + pts.map((p, i) => `${X(i)},${Y(p.lo)}`).reverse().join(" ");
    const line = pts.map((p, i) => `${i ? "L" : "M"}${X(i)},${Y(p.y)}`).join("");
    const fmt = d => d.toLocaleDateString("en-AU", { day: "numeric", month: "short" });
    const hits = pts.map((p, i) => `<rect x="${X(i) - (W - P.l - P.r) / (pts.length - 1) / 2}" y="${P.t}" width="${(W - P.l - P.r) / (pts.length - 1)}" height="${H - P.t - P.b}" fill="transparent"
        data-i="${i}" data-tip="<div class='t-title'>${fmt(p.d)}</div><div class='t-row'><span>Projected</span><b>${p.y.toFixed(1)} wins</b></div><div class='t-row'><span>80% range</span><span>${Math.round(p.lo)}–${Math.round(p.hi)}</span></div>"/>`).join("");
    return `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Sample projected wins over time">
      ${grid}
      <polygon points="${band}" fill="#cce3fd" opacity=".7"/>
      <path d="${line}" fill="none" stroke="var(--odds-po)" stroke-width="2" stroke-linejoin="round"/>
      <line id="xh" x1="0" x2="0" y1="${P.t}" y2="${H - P.b}" stroke="var(--ink-3)" stroke-dasharray="3 3" opacity="0"/>
      <circle id="xd" r="4.5" fill="var(--odds-po)" stroke="#fff" stroke-width="2" opacity="0"/>
      <text x="${P.l}" y="${H - 6}" font-size="11" fill="var(--ink-2)">${fmt(pts[0].d)}</text>
      <text x="${W - P.r}" y="${H - 6}" font-size="11" fill="var(--ink-2)" text-anchor="end">Today</text>
      ${hits}
      <g data-pts='${JSON.stringify(pts.map((p, i) => [X(i), Y(p.y)]))}'></g>
    </svg>`;
  }

  function seedGrid(t) {
    const p = M.seeds[t.tm];
    const shade = v => {           // sequential blue, light → dark
      const a = [243, 247, 253], b = [23, 87, 172], k = Math.sqrt(Math.min(1, v / 0.45));
      return `rgb(${a.map((c, i) => Math.round(c + (b[i] - c) * k)).join(",")})`;
    };
    return `<div class="seedzones"><div class="z1">Playoffs</div><div class="z2">Play-in</div><div>Miss</div></div>
      <div class="seedgrid">${p.map((v, i) => `<div class="seedcell" style="background:${shade(v)};color:${v > 0.2 ? "#fff" : "var(--ink)"}"
        data-tip="<div class='t-title'>${ord(i + 1)} in the ${t.conf}</div>${pct(v)} of simulations">${v >= 0.01 ? Math.round(v * 100) : ""}</div>`).join("")}</div>
      <div class="seednums">${p.map((_, i) => `<span>${i + 1}</span>`).join("")}</div>`;
  }

  function warChart(t, players) {
    const rows = players.map(p => ({ p, w: playerWins(p, t) })).sort((a, b) => b.w.tot - a.w.tot);
    const eq = teamEquation(t, players);
    const ext = rows.reduce(([lo, hi], r) => [Math.min(lo, Math.min(0, r.w.o) + Math.min(0, r.w.d), eq.other), Math.max(hi, Math.max(0, r.w.o) + Math.max(0, r.w.d), eq.other)], [0, 0]);
    const lo = Math.min(-0.5, ext[0]), hi = Math.max(0.5, ext[1]), sx = v => ((v - lo) / (hi - lo)) * 100;
    const bar = (o, d) => {
      let segs = "", pos = 0, neg = 0;
      [["o", o], ["d", d]].forEach(([c, v]) => {
        if (v >= 0) { segs += `<span class="wseg ${c}" style="left:${sx(pos)}%;width:${sx(pos + v) - sx(pos)}%"></span>`; pos += v; }
        else { segs += `<span class="wseg ${c}" style="left:${sx(neg + v)}%;width:${sx(neg) - sx(neg + v)}%"></span>`; neg += v; }
      });
      return segs;
    };
    const lbl = T.base === "rep" ? "vs replacement" : "vs average";
    const body = rows.map(({ p, w }) => `<div class="war-row" data-tip="<div class='t-title'>${esc(p.player)}</div>
        <div class='t-row'><span><span class='swatch' style='background:var(--off)'></span>Offence</span><b>${sgn(w.o)}</b></div>
        <div class='t-row'><span><span class='swatch' style='background:var(--def)'></span>Defence</span><b>${sgn(w.d)}</b></div>
        <div class='t-row'><span>Total wins ${lbl}</span><b>${sgn(w.tot)}</b></div>">
        <div class="name">${esc(p.player)}</div>
        <div class="war-track"><span class="zero" style="left:${sx(0)}%"></span>${bar(w.o, w.d)}</div>
        <div class="val ${signClass(w.tot)}">${sgn(w.tot)}</div></div>`).join("");
    const other = `<div class="war-row" data-tip="<div class='t-title'>Team &amp; other</div>Coaching, fit, depth and luck: what the team's results show beyond its players' ratings.">
        <div class="name muted">Team &amp; other</div>
        <div class="war-track"><span class="zero" style="left:${sx(0)}%"></span><span class="wseg other" style="left:${sx(Math.min(0, eq.other))}%;width:${Math.abs(sx(eq.other) - sx(0))}%"></span></div>
        <div class="val ${signClass(eq.other)}">${sgn(eq.other)}</div></div>`;
    const frameTxt = { full: "full-season projected wins", todate: "actual wins so far", rest: "projected wins in the games left" }[T.frame];
    return `<div class="equation" aria-label="How the wins add up">
        <span>${T.base === "rep" ? "Replacement-level team" : "Average team"} <b class="num">${eq.base.toFixed(1)}</b></span><span class="op">+</span>
        <span>Players <b class="num">${sgn(eq.sumP)}</b></span><span class="op">+</span>
        <span>Team &amp; other <b class="num">${sgn(eq.other)}</b></span><span class="op">=</span>
        <span><b class="num">${eq.target.toFixed(1)}</b> ${frameTxt}</span></div>
      <div class="legend" style="margin-bottom:8px">
        <span><span class="swatch" style="background:var(--off)"></span>Offence</span>
        <span><span class="swatch" style="background:var(--def)"></span>Defence</span>
        <span><span class="swatch" style="background:repeating-linear-gradient(45deg,#c9c6bf 0 3px,#e7e5e0 3px 6px)"></span>Team &amp; other</span></div>
      ${body}${other}`;
  }

  function rosterTable(t, players, hl) {
    const cols = [["player", "Player", ""], ["status", "Status", ""], ["share", "Plays", ""], ["off", "Offence", "r"], ["def", "Defence", "r"],
      ["total", "Total", "r"], ["wo", "Off. wins", "r"], ["wd", "Def. wins", "r"], ["war", "Wins added", "r"]];
    const rows = players.map(p => ({ p, w: playerWins(p, t) }));
    const val = (r, k) => ({ player: r.p.player, status: r.p.status, share: r.p.share, off: r.p.off, def: r.p.def, total: r.p.total, wo: r.w.o, wd: r.w.d, war: r.w.tot }[k]);
    rows.sort((a, b) => { const x = val(a, T.sort), y = val(b, T.sort); return (typeof x === "string" ? x.localeCompare(y) : x - y) * T.dir; });
    const status = p => p.status === "Out" ? `<span class="status out"><span class="ic" aria-hidden="true">✕</span>Out${p.back ? " · " + (p.back === "Season" ? "season" : "back " + p.back) : ""}</span>`
      : p.status === "Day-to-day" ? `<span class="status dtd"><span class="ic" aria-hidden="true">!</span>Day-to-day</span>`
      : `<span class="status ok"><span class="ic" aria-hidden="true">✓</span>Available</span>`;
    const head = cols.map(([k, l, a]) => `<th class="${a} sortable" data-tsort="${k}" scope="col" ${T.sort === k ? `aria-sort="${T.dir < 0 ? "descending" : "ascending"}"` : ""}>${l}${k === "share" ? info("plays") : k === "off" ? info("rapm") : k === "war" ? info("wins") : ""}<span class="arrow">${T.sort === k && T.dir > 0 ? "▲" : "▼"}</span></th>`).join("");
    const body = rows.map(({ p, w }) => `<tr id="p${p.id}" ${String(p.id) === hl ? 'style="outline:2px solid var(--ink);outline-offset:-2px"' : ""}>
        <td><b>${esc(p.player)}</b> <span class="muted small">${p.pos}</span></td><td>${status(p)}</td>
        <td><span class="minibar" data-tip="On court ${Math.round(p.share * 100)}% of the time when available (~${p.minutes} min a game)"><i style="width:${Math.min(100, p.share * 100)}%"></i></span> <span class="num small muted">${p.minutes} min</span></td>
        <td class="r signed ${signClass(p.off)}"><span class="od-dot" style="background:var(--off)"></span>${sgn(p.off)}</td>
        <td class="r signed ${signClass(p.def)}"><span class="od-dot" style="background:var(--def)"></span>${sgn(p.def)}</td>
        <td class="r signed ${signClass(p.total)}">${sgn(p.total)}</td>
        <td class="r num">${sgn(w.o)}</td><td class="r num">${sgn(w.d)}</td><td class="r signed ${signClass(w.tot)}">${sgn(w.tot)}</td></tr>`).join("");
    return `<div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table></div>`;
  }

  function renderTeam(tm, hl) {
    const t = byTm[tm] || byTm.SAS;
    const players = M.players[t.tm] || [];
    const opts = [...TEAMS].sort((a, b) => (a.city + a.name).localeCompare(b.city + b.name))
      .map(x => `<option value="${x.tm}" ${x.tm === t.tm ? "selected" : ""}>${esc(x.city + " " + x.name)}</option>`).join("");
    app.innerHTML = `${preview}
      <div class="crumbs"><a href="#/league">← All teams</a>
        <label class="sr-only" for="teampick">Switch team</label><select class="select" id="teampick">${opts}</select></div>
      <section class="hero" style="--team:${t.color}">
        <h1>${esc(t.city)} ${esc(t.name)}</h1>
        <div class="sub">${t.conf}ern Conference · ${t.div} Division · ${fresh.replace(/<\/?p[^>]*>/g, "")}</div>
        <div class="tiles">
          <div class="tile"><div class="k">Record now</div><div class="v num">${rec(t.w, t.l)}</div><div class="s">${t.g} of 82 games played</div></div>
          <div class="tile"><div class="k">Projected ${info("projected")}</div><div class="v num">${projRec(t)}</div><div class="s">likely ${t.lo}–${t.hi} wins</div></div>
          <div class="tile"><div class="k">Playoffs ${info("odds")}</div><div class="v num">${pct(t.p_top6)}</div><div class="s">+ ${pct(t.p_playin)} play-in</div></div>
          <div class="tile"><div class="k"><span class="od-dot" style="background:var(--off)"></span>Offence ${info("teamrating")}</div><div class="v signed">${sgn(t.off)}</div><div class="s">${ord(rankOf("off", t.tm))} of 30</div></div>
          <div class="tile"><div class="k"><span class="od-dot" style="background:var(--def)"></span>Defence</div><div class="v signed">${sgn(t.def)}</div><div class="s">${ord(rankOf("def", t.tm))} of 30</div></div>
          <div class="tile"><div class="k">Overall</div><div class="v signed">${sgn(t.net)}</div><div class="s">${ord(rankOf("net", t.tm))} of 30</div></div>
        </div>
      </section>

      <div class="section two-col">
        <div class="panel"><h3>Where they'll finish ${info("seeds")}</h3><p class="hint">Chance of each final seed in the ${t.conf} (%)</p>${seedGrid(t)}
          <div style="margin-top:14px">${oddsBar(t)}<div class="odds-text"><span>Playoffs <b>${pct(t.p_top6)}</b></span><span>Play-in <b>${pct(t.p_playin)}</b></span><span>Miss <b>${pct(t.p_out)}</b></span></div></div></div>
        <div class="panel trend"><h3>Projected wins over time ${info("trend")}</h3><p class="hint">Sample line: real history starts on launch day</p>${trendSvg(t)}</div>
      </div>

      <section class="section">
        <div class="section-head"><div><h2>Who's driving it ${info("wins")}</h2><p>Each player's wins added, split into offence and defence.</p></div>
          <div class="controls" style="margin:0">${seg("frame", [["todate", "So far"], ["rest", "Rest of season"], ["full", "Full season"]], T.frame)}
          ${seg("base", [["rep", "vs replacement"], ["avg", "vs average"]], T.base)}</div></div>
        <div class="panel">${warChart(t, players)}</div>
      </section>

      <section class="section">
        <div class="section-head"><div><h2>Roster</h2><p>Click a column to sort. Ratings are points per 100 possessions vs an average player.</p></div></div>
        ${rosterTable(t, players, hl)}
      </section>`;

    app.querySelector("#teampick").onchange = e => { location.hash = "#/team/" + e.target.value; };
    app.querySelectorAll("[data-seg]").forEach(b => b.onclick = () => { T[b.dataset.seg] = b.dataset.v; renderTeam(t.tm); });
    app.querySelectorAll("th[data-tsort]").forEach(th => th.onclick = e => {
      if (e.target.closest(".info")) return;
      const k = th.dataset.tsort; T.dir = T.sort === k ? -T.dir : (["player", "status"].includes(k) ? 1 : -1); T.sort = k; renderTeam(t.tm);
    });
    // crosshair on the trend chart
    const svg = app.querySelector(".trend svg"), xh = svg.querySelector("#xh"), xd = svg.querySelector("#xd");
    const P = JSON.parse(svg.querySelector("[data-pts]").dataset.pts);
    svg.querySelectorAll("rect[data-i]").forEach(r => {
      r.onmouseenter = () => { const [x, y] = P[+r.dataset.i]; xh.setAttribute("x1", x); xh.setAttribute("x2", x); xh.setAttribute("opacity", 1); xd.setAttribute("cx", x); xd.setAttribute("cy", y); xd.setAttribute("opacity", 1); };
    });
    svg.onmouseleave = () => { xh.setAttribute("opacity", 0); xd.setAttribute("opacity", 0); };
    if (hl) { const row = document.getElementById("p" + hl); if (row) row.scrollIntoView({ block: "center" }); }
  }

  function renderStub(title, text) {
    app.innerHTML = `${preview}<h1>${title}</h1>${fresh}<div class="stub">${text}</div>`;
  }

  // ---------- search (teams + players) ----------
  const q = document.getElementById("q"), res = document.getElementById("results");
  const INDEX = [
    ...TEAMS.map(t => ({ label: `${t.city} ${t.name}`, sub: "Team", href: `#/team/${t.tm}` })),
    ...Object.entries(M.players).flatMap(([tm, ps]) => ps.map(p => ({ label: p.player, sub: tm, href: `#/team/${tm}?p=${p.id}` })))
  ];
  let sel = 0, hits = [];
  const norm = s => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
  function drawResults() {
    res.innerHTML = hits.map((h, i) => `<a href="${h.href}" class="${i === sel ? "active" : ""}" role="option"><span>${esc(h.label)}</span><span class="muted small">${h.sub}</span></a>`).join("")
      || `<div class="muted small" style="padding:8px 10px">No matches</div>`;
    res.classList.toggle("open", q.value.trim().length > 0);
  }
  q.addEventListener("input", () => { const s = norm(q.value.trim()); sel = 0; hits = s ? INDEX.filter(h => norm(h.label).includes(s)).slice(0, 8) : []; drawResults(); });
  q.addEventListener("keydown", e => {
    if (e.key === "ArrowDown") { sel = Math.min(sel + 1, hits.length - 1); drawResults(); e.preventDefault(); }
    if (e.key === "ArrowUp") { sel = Math.max(sel - 1, 0); drawResults(); e.preventDefault(); }
    if (e.key === "Enter" && hits[sel]) { location.hash = hits[sel].href; q.value = ""; res.classList.remove("open"); q.blur(); }
    if (e.key === "Escape") { q.value = ""; res.classList.remove("open"); }
  });
  res.addEventListener("click", () => { q.value = ""; res.classList.remove("open"); });
  document.addEventListener("click", e => { if (!e.target.closest(".search")) res.classList.remove("open"); });

  // ---------- router ----------
  function route() {
    closePop(); hideTip();
    const h = location.hash.replace(/^#\/?/, "") || "league";
    const [path, query] = h.split("?");
    const [page, arg] = path.split("/");
    document.querySelectorAll("[data-route]").forEach(a => a.dataset.route === page ? a.setAttribute("aria-current", "page") : a.removeAttribute("aria-current"));
    if (page === "team") renderTeam(arg, new URLSearchParams(query || "").get("p"));
    else if (page === "players") renderStub("Players", "The searchable player leaderboard with team, position and offence/defence filters is built in Stage 5, using the same cards, tables and tooltips as these pages.");
    else if (page === "about") renderStub("About the model", "Plain-English method, data credits and the honest accuracy report from the backtest go here (Stage 5).");
    else renderLeague();
    if (page !== "team" || !query) window.scrollTo(0, 0);
  }
  addEventListener("hashchange", route);
  route();
})();
