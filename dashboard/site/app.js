/* NBA Win Projections: the dashboard.
   Vanilla JS, hash routing (#/league, #/team/SAS, #/players, #/player/ID, #/about).
   Every number comes from data.js, written by the daily R pipeline. */
(function () {
  "use strict";
  const M = window.DATA;
  const TEAMS = M.teams;
  const byTm = Object.fromEntries(TEAMS.map(t => [t.tm, t]));
  const ALLP = Object.values(M.players).flat();
  const byPid = Object.fromEntries(ALLP.map(p => [String(p.id), p]));
  const app = document.getElementById("app");
  const tip = document.getElementById("tip");

  // ---------- plain-English explanations (detail on demand) ----------
  const INFO = {
    projected: "<b>Projected record</b>: the team's real wins so far, plus the average number of wins across " + M.sims.toLocaleString() + " simulations of every game it has left.",
    range: "<b>80% range</b>: in 8 of every 10 simulated seasons, the team finished with a win total inside this range.",
    odds: "<b>Top 6</b> = straight into the playoffs. <b>Play-in</b> = finishing 7th–10th. <b>Miss</b> = 11th or lower. <b>Reach playoffs</b> also counts teams that win through the play-in.",
    rapm: "<b>Offence / defence rating</b>: points per 100 possessions a player adds on offence (or saves on defence) compared with an average NBA player, from OpenRAPM, blended with last season while this season's sample is small. 0 is average; +3 is very good; −3 hurts the team.",
    teamrating: "<b>Team rating</b>: points per game better (+) or worse (−) than an average team on a neutral floor, at full health. It blends two views: the players' ratings, weighted by how much each plays, and the team's scoring margin so far (adjusted for opponents and home games). Early in the season, scoring margin carries most of the weight because it has predicted better in past seasons.",
    margin: "<b>Point margin so far</b>: points scored minus points allowed per game this season. It's a better guide to how good a team is than its win–loss record, so the model leans on it heavily.",
    wins: "<b>Wins added</b>: how many wins a player is worth compared with a <i>replacement</i> player, the kind of fringe player any team could sign. Offence and defence are shown separately. Switch to “vs average” to compare against a typical NBA player instead.",
    plays: "<b>Plays</b>: the share of the game he's on court <i>when he's available</i>. Games he missed through injury don't count against him.",
    seeds: "<b>Seed chances</b>: how often the team finished in each spot in its conference across the simulations. Seeds 1–6 go straight to the playoffs; 7–10 go to the play-in.",
    trend: "<b>Projection over time</b>: how this team's projected win total has changed, one point per day since the dashboard launched."
  };
  const info = key => `<button class="info" type="button" data-info="${key}" aria-label="What does this mean?" aria-expanded="false">i</button>`;

  // ---------- formatting ----------
  const sgn = (x, d = 1) => { if (x == null || isNaN(x)) return "–"; const r = +(+x).toFixed(d); return (r > 0 ? "+" : r < 0 ? "−" : "") + Math.abs(r).toFixed(d); };
  const pct = p => p >= 0.995 ? ">99%" : p > 0 && p < 0.005 ? "<1%" : Math.round(p * 100) + "%";
  const rec = (w, l) => `${w}–${l}`;
  const projRec = t => rec(Math.round(t.proj_w), 82 - Math.round(t.proj_w));
  const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const signClass = x => x > 0.05 ? "pos" : x < -0.05 ? "neg" : "";
  const rankOf = (key, tm) => [...TEAMS].sort((a, b) => b[key] - a[key]).findIndex(t => t.tm === tm) + 1;
  const ord = n => n + (["th", "st", "nd", "rd"][(n % 100 - 20) % 10] || ["th", "st", "nd", "rd"][n % 100] || "th");
  const day = s => new Date(s + "T12:00:00");
  const fmtDay = d => d.toLocaleDateString("en-AU", { day: "numeric", month: "short" });
  const teamName = t => `${t.city} ${t.name}`;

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
  const banners = () => {
    const out = [];
    if (M.rapm_stale) out.push(`Player ratings are ${Math.floor(M.rapm_age_days)} days old (through ${esc(M.rapm_through)}). Projections still update with new results and injuries.`);
    (M.warnings || []).forEach(w => { if (!/OpenRAPM/.test(w)) out.push(esc(w)); });
    return out.map(t => `<div class="banner" role="status"><span class="ic" aria-hidden="true">!</span><span>${t}</span></div>`).join("");
  };
  const fresh = `<p class="freshness">Updated ${esc(M.updated)} · Player ratings through ${esc(M.rapm_through)} · ${M.sims.toLocaleString()} simulated seasons</p>`;
  const SEGLABEL = { conf: "Conference", view: "View", frame: "Time frame", base: "Compared with", pos: "Position", side: "Offence or defence" };
  const seg = (name, opts, cur) => `<div class="seg" role="group" aria-label="${SEGLABEL[name] || name}">${opts.map(([v, l]) =>
    `<button type="button" data-seg="${name}" data-v="${v}" aria-pressed="${v === cur}">${l}</button>`).join("")}</div>`;
  const W_MIN = 10, W_MAX = 72, wx = w => ((Math.max(W_MIN, Math.min(W_MAX, w)) - W_MIN) / (W_MAX - W_MIN)) * 100;
  const oddsBar = t => `<div class="odds" data-tip="<div class='t-title'>${esc(teamName(t))}</div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-po)'></span>Top 6</span><b>${pct(t.p_top6)}</b></div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-pi)'></span>Play-in (7–10)</span><b>${pct(t.p_playin)}</b></div>
      <div class='t-row'><span><span class='swatch' style='background:var(--odds-out)'></span>Miss</span><b>${pct(t.p_out)}</b></div>
      <div class='t-row'><span>Reach playoffs (incl. play-in)</span><b>${pct(t.p_playoffs)}</b></div>">
      ${t.p_top6 > 0 ? `<span class="po" style="width:${t.p_top6 * 100}%"></span>` : ""}
      ${t.p_playin > 0 ? `<span class="pi" style="width:${t.p_playin * 100}%"></span>` : ""}
      ${t.p_out > 0 ? `<span class="out" style="width:${t.p_out * 100}%"></span>` : ""}</div>`;
  const statusBadge = p => p.status === "Out" ? `<span class="status out"><span class="ic" aria-hidden="true">✕</span>Out${p.back ? " · " + (p.back === "Season" ? "season" : "back ~" + esc(p.back)) : ""}</span>`
    : p.status === "Day-to-day" ? `<span class="status dtd"><span class="ic" aria-hidden="true">!</span>Day-to-day</span>`
    : `<span class="status ok"><span class="ic" aria-hidden="true">✓</span>Available</span>`;
  const pw = (p, frame, base) => { const o = p[`wo_${frame}_${base}`], d = p[`wd_${frame}_${base}`]; return { o, d, tot: o + d }; };
  function bindSort(root, attr, state, rerender, textKeys) {
    root.querySelectorAll(`th[${attr}]`).forEach(th => th.onclick = e => {
      if (e.target.closest(".info")) return;
      const k = th.getAttribute(attr);
      state.dir = state.sort === k ? -state.dir : (textKeys.includes(k) ? 1 : -1); state.sort = k; rerender();
    });
  }
  const cmp = (x, y) => (typeof x === "string" ? x.localeCompare(y) : (x ?? -1e9) - (y ?? -1e9));

  // ======================= LEAGUE =======================
  const L = { conf: "All", view: "cards", sort: "proj_w", dir: -1 };
  const SORTS = { proj_w: "Projected wins", p_playoffs: "Playoff chance", w: "Current wins", net: "Team rating" };
  const sortTeams = list => [...list].sort((a, b) => L.dir * (a[L.sort] - b[L.sort]) || b.proj_w - a.proj_w);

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
      <div class="odds-text"><span>Top 6 <b>${pct(t.p_top6)}</b></span><span>Play-in <b>${pct(t.p_playin)}</b></span></div>
    </a>`;
  }

  function leagueCards() {
    const confs = L.conf === "All" ? ["East", "West"] : [L.conf];
    return confs.map(c => `<section class="conf-block"><h2 class="conf-title">${c}ern Conference</h2>
      <div class="grid">${sortTeams(TEAMS.filter(t => t.conf === c)).map(card).join("")}</div></section>`).join("");
  }

  const COLS = [
    ["team", "Team", "", null], ["w", "Record", "r", null], ["proj_w", "Projected", "r", "projected"],
    ["range", "80% range", "", "range"], ["p_top6", "Top 6", "r", "odds"], ["p_playin", "Play-in", "r", null],
    ["p_out", "Miss", "r", null], ["p_playoffs", "Reach playoffs", "r", null], ["net_pg", "Margin so far", "r", "margin"],
    ["off", "Off.", "r", "teamrating"], ["def", "Def.", "r", null], ["net", "Rating", "r", null]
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
        <td><a class="team-cell" href="#/team/${t.tm}"><span class="team-chip"></span>${esc(teamName(t))}</a></td>
        <td class="r num">${rec(t.w, t.l)}</td>
        <td class="r num"><b>${projRec(t)}</b></td>
        <td><span class="rangecell" data-tip="${t.lo}–${t.hi} wins (80% range)"><span class="band" style="left:${wx(t.lo)}%;width:${wx(t.hi) - wx(t.lo)}%"></span><span class="dot" style="left:${wx(t.proj_w)}%"></span></span></td>
        <td class="r num">${pct(t.p_top6)}</td><td class="r num">${pct(t.p_playin)}</td><td class="r num muted">${pct(t.p_out)}</td>
        <td class="r num"><b>${pct(t.p_playoffs)}</b></td>
        <td class="r signed ${signClass(t.net_pg)}">${sgn(t.net_pg)}</td>
        <td class="r signed ${signClass(t.off)}">${sgn(t.off)}</td><td class="r signed ${signClass(t.def)}">${sgn(t.def)}</td>
        <td class="r signed ${signClass(t.net)}">${sgn(t.net)}</td></tr>`;
      if (cut) rows += `<tr class="cut-label"><td colspan="${COLS.length}">${i === 5 ? "↑ Top 6: straight to the playoffs" : "↑ Play-in spots"}</td></tr>`;
    });
    return `<div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody>${rows}</tbody></table></div>`;
  }

  function renderLeague() {
    app.innerHTML = `${banners()}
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
          <span><span class="swatch" style="background:var(--odds-po)"></span>Top 6</span>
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

  function trendSvg(t) {
    const pts = (M.trend[t.tm] || []).map(p => ({ d: day(p.d), y: p.y, lo: p.lo, hi: p.hi }));
    if (!pts.length) return `<p class="note">No history yet.</p>`;
    const W = 520, H = 190, P = { l: 34, r: 14, t: 12, b: 26 };
    const ys = pts.flatMap(p => [p.lo, p.hi]), y0 = Math.floor(Math.min(...ys) / 5) * 5, y1 = Math.ceil(Math.max(...ys) / 5) * 5;
    const n = pts.length, step = n > 1 ? (W - P.l - P.r) / (n - 1) : 0;
    const X = i => n > 1 ? P.l + i * step : (P.l + W - P.r) / 2, Y = v => P.t + (1 - (v - y0) / (y1 - y0)) * (H - P.t - P.b);
    let grid = "";
    for (let v = y0; v <= y1; v += 5) grid += `<line x1="${P.l}" x2="${W - P.r}" y1="${Y(v)}" y2="${Y(v)}" stroke="var(--line)"/><text x="${P.l - 6}" y="${Y(v) + 4}" text-anchor="end" font-size="11" fill="var(--ink-2)">${v}</text>`;
    const tipFor = p => `<div class='t-title'>${fmtDay(p.d)}</div><div class='t-row'><span>Projected</span><b>${p.y.toFixed(1)} wins</b></div><div class='t-row'><span>80% range</span><span>${p.lo}–${p.hi}</span></div>`;
    let marks;
    if (n === 1) {
      const p = pts[0];
      marks = `<line x1="${X(0)}" x2="${X(0)}" y1="${Y(p.hi)}" y2="${Y(p.lo)}" stroke="#b6d5f8" stroke-width="8" stroke-linecap="round"/>
        <circle cx="${X(0)}" cy="${Y(p.y)}" r="6" fill="var(--odds-po)" stroke="#fff" stroke-width="2" data-tip="${tipFor(p)}"/>`;
    } else {
      const band = pts.map((p, i) => `${X(i)},${Y(p.hi)}`).join(" ") + " " + pts.map((p, i) => `${X(i)},${Y(p.lo)}`).reverse().join(" ");
      const line = pts.map((p, i) => `${i ? "L" : "M"}${X(i)},${Y(p.y)}`).join("");
      marks = `<polygon points="${band}" fill="#cce3fd" opacity=".7"/>
        <path d="${line}" fill="none" stroke="var(--odds-po)" stroke-width="2" stroke-linejoin="round"/>
        <line id="xh" x1="0" x2="0" y1="${P.t}" y2="${H - P.b}" stroke="var(--ink-3)" stroke-dasharray="3 3" opacity="0"/>
        <circle id="xd" r="4.5" fill="var(--odds-po)" stroke="#fff" stroke-width="2" opacity="0"/>
        ${pts.map((p, i) => `<rect x="${X(i) - step / 2}" y="${P.t}" width="${step}" height="${H - P.t - P.b}" fill="transparent" data-i="${i}" data-x="${X(i)}" data-y="${Y(p.y)}" data-tip="${tipFor(p)}"/>`).join("")}`;
    }
    return `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Projected wins over time for ${esc(teamName(t))}: ${pts.map(p => fmtDay(p.d) + " " + p.y.toFixed(1)).join(", ")}">
      ${grid}${marks}
      <text x="${P.l}" y="${H - 6}" font-size="11" fill="var(--ink-2)">${fmtDay(pts[0].d)}</text>
      ${n > 1 ? `<text x="${W - P.r}" y="${H - 6}" font-size="11" fill="var(--ink-2)" text-anchor="end">${fmtDay(pts[n - 1].d)}</text>` : ""}
    </svg>`;
  }

  function seedGrid(t) {
    const p = M.seeds[t.tm];
    const shade = v => {           // sequential blue, light → dark
      const a = [243, 247, 253], b = [23, 87, 172], k = Math.sqrt(Math.min(1, v / 0.45));
      return `rgb(${a.map((c, i) => Math.round(c + (b[i] - c) * k)).join(",")})`;
    };
    return `<div class="seedzones"><div class="z1">Top 6</div><div class="z2">Play-in</div><div>Miss</div></div>
      <div class="seedgrid">${p.map((v, i) => `<div class="seedcell" style="background:${shade(v)};color:${v > 0.2 ? "#fff" : "var(--ink)"}"
        data-tip="<div class='t-title'>${ord(i + 1)} in the ${t.conf}</div>${pct(v)} of simulations">${v >= 0.01 ? Math.round(v * 100) : ""}</div>`).join("")}</div>
      <div class="seednums">${p.map((_, i) => `<span>${i + 1}</span>`).join("")}</div>`;
  }

  function warChart(t, players) {
    const eq = M.equation[t.tm][T.frame][T.base];
    const rows = players.map(p => ({ p, w: pw(p, T.frame, T.base) })).filter(r => Math.abs(r.w.o) + Math.abs(r.w.d) >= 0.05)
      .sort((a, b) => b.w.tot - a.w.tot);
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
        <div class="name"><a href="#/player/${p.id}" style="text-decoration:none">${esc(p.player)}</a></div>
        <div class="war-track"><span class="zero" style="left:${sx(0)}%"></span>${bar(w.o, w.d)}</div>
        <div class="val ${signClass(w.tot)}">${sgn(w.tot)}</div></div>`).join("");
    const other = `<div class="war-row" data-tip="<div class='t-title'>Team &amp; other</div>What the team's results show beyond its current players' ratings: coaching, fit, depth, luck, and players no longer on the roster.">
        <div class="name muted">Team &amp; other</div>
        <div class="war-track"><span class="zero" style="left:${sx(0)}%"></span><span class="wseg other" style="left:${sx(Math.min(0, eq.other))}%;width:${Math.abs(sx(eq.other) - sx(0))}%"></span></div>
        <div class="val ${signClass(eq.other)}">${sgn(eq.other)}</div></div>`;
    const frameTxt = { full: "full-season projected wins", todate: "actual wins so far", rest: "projected wins in the games left" }[T.frame];
    return `<div class="equation" aria-label="How the wins add up">
        <span>${T.base === "rep" ? "Replacement-level team" : "Average team"} <b class="num">${eq.base.toFixed(1)}</b></span><span class="op">+</span>
        <span>Players <b class="num">${sgn(eq.players)}</b></span><span class="op">+</span>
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
    const rows = players.map(p => ({ p, w: pw(p, T.frame, T.base) }));
    const val = (r, k) => ({ player: r.p.player, status: r.p.status, share: r.p.share, off: r.p.off, def: r.p.def, total: r.p.total, wo: r.w.o, wd: r.w.d, war: r.w.tot }[k]);
    rows.sort((a, b) => cmp(val(a, T.sort), val(b, T.sort)) * T.dir);
    const head = cols.map(([k, l, a]) => `<th class="${a} sortable" data-tsort="${k}" scope="col" ${T.sort === k ? `aria-sort="${T.dir < 0 ? "descending" : "ascending"}"` : ""}>${l}${k === "share" ? info("plays") : k === "off" ? info("rapm") : k === "war" ? info("wins") : ""}<span class="arrow">${T.sort === k && T.dir > 0 ? "▲" : "▼"}</span></th>`).join("");
    const body = rows.map(({ p, w }) => `<tr id="p${p.id}" ${String(p.id) === hl ? 'style="outline:2px solid var(--ink);outline-offset:-2px"' : ""}>
        <td><a href="#/player/${p.id}"><b>${esc(p.player)}</b></a> <span class="muted small">${p.pos}</span></td><td>${statusBadge(p)}</td>
        <td><span class="minibar" data-tip="On court ${Math.round(p.share * 100)}% of the time when available (~${p.minutes} min a game)"><i style="width:${Math.min(100, p.share * 100)}%"></i></span> <span class="num small muted">${p.minutes} min</span></td>
        <td class="r signed ${signClass(p.off)}"><span class="od-dot" style="background:var(--off)"></span>${sgn(p.off)}</td>
        <td class="r signed ${signClass(p.def)}"><span class="od-dot" style="background:var(--def)"></span>${sgn(p.def)}</td>
        <td class="r signed ${signClass(p.total)}">${sgn(p.total)}</td>
        <td class="r num">${sgn(w.o)}</td><td class="r num">${sgn(w.d)}</td><td class="r signed ${signClass(w.tot)}">${sgn(w.tot)}</td></tr>`).join("");
    return `<div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table></div>`;
  }

  function renderTeam(tm, hl) {
    const t = byTm[tm] || byTm[[...TEAMS].sort((a, b) => b.proj_w - a.proj_w)[0].tm];
    const players = M.players[t.tm] || [];
    const opts = [...TEAMS].sort((a, b) => teamName(a).localeCompare(teamName(b)))
      .map(x => `<option value="${x.tm}" ${x.tm === t.tm ? "selected" : ""}>${esc(teamName(x))}</option>`).join("");
    app.innerHTML = `${banners()}
      <div class="crumbs"><a href="#/league">← All teams</a>
        <label class="sr-only" for="teampick">Switch team</label><select class="select" id="teampick">${opts}</select></div>
      <section class="hero" style="--team:${t.color}">
        <h1>${esc(teamName(t))}</h1>
        <div class="sub">${t.conf}ern Conference · ${t.div} Division · Updated ${esc(M.updated)}</div>
        <div class="tiles">
          <div class="tile"><div class="k">Record now</div><div class="v num">${rec(t.w, t.l)}</div><div class="s">${t.g} of 82 games played</div></div>
          <div class="tile"><div class="k">Projected ${info("projected")}</div><div class="v num">${projRec(t)}</div><div class="s">likely ${t.lo}–${t.hi} wins</div></div>
          <div class="tile"><div class="k">Reach playoffs ${info("odds")}</div><div class="v num">${pct(t.p_playoffs)}</div><div class="s">${pct(t.p_top6)} top 6 · ${pct(t.p_playin)} play-in</div></div>
          <div class="tile"><div class="k">Margin so far ${info("margin")}</div><div class="v signed">${sgn(t.net_pg)}</div><div class="s">points a game · ${ord(rankOf("net_pg", t.tm))} of 30</div></div>
          <div class="tile"><div class="k"><span class="od-dot" style="background:var(--off)"></span>Offence ${info("teamrating")}</div><div class="v signed">${sgn(t.off)}</div><div class="s">${ord(rankOf("off", t.tm))} of 30</div></div>
          <div class="tile"><div class="k"><span class="od-dot" style="background:var(--def)"></span>Defence</div><div class="v signed">${sgn(t.def)}</div><div class="s">${ord(rankOf("def", t.tm))} of 30</div></div>
          <div class="tile"><div class="k">Team rating</div><div class="v signed">${sgn(t.net)}</div><div class="s" data-tip="Players' ratings say ${sgn(t.rapm_net)}; results so far (opponent-adjusted) say ${sgn(t.res_net)}">${ord(rankOf("net", t.tm))} of 30 · players ${sgn(t.rapm_net)}, results ${sgn(t.res_net)}</div></div>
        </div>
      </section>

      <div class="section two-col">
        <div class="panel"><h3>Where they'll finish ${info("seeds")}</h3><p class="hint">Chance of each final seed in the ${t.conf} (%)</p>${seedGrid(t)}
          <div style="margin-top:14px">${oddsBar(t)}<div class="odds-text"><span>Top 6 <b>${pct(t.p_top6)}</b></span><span>Play-in <b>${pct(t.p_playin)}</b></span><span>Miss <b>${pct(t.p_out)}</b></span><span>1st seed <b>${pct(t.p_seed1)}</b></span><span>Best record <b>${pct(t.p_best)}</b></span></div></div></div>
        <div class="panel trend"><h3>Projected wins over time ${info("trend")}</h3><p class="hint">${(M.trend[t.tm] || []).length < 2 ? "History starts on launch day; a new point is added each day." : "Line = projected wins; band = 80% range"}</p>${trendSvg(t)}</div>
      </div>

      <section class="section">
        <div class="section-head"><div><h2>Who's driving it ${info("wins")}</h2><p>Each player's wins added, split into offence and defence.</p></div>
          <div class="controls" style="margin:0">${seg("frame", [["todate", "So far"], ["rest", "Rest of season"], ["full", "Full season"]], T.frame)}
          ${seg("base", [["rep", "vs replacement"], ["avg", "vs average"]], T.base)}</div></div>
        <div class="panel">${warChart(t, players)}</div>
      </section>

      <section class="section">
        <div class="section-head"><div><h2>Roster</h2><p>Click a column to sort. Ratings are points per 100 possessions vs an average player. Wins follow the time frame chosen above.</p></div></div>
        ${rosterTable(t, players, hl)}
      </section>`;

    app.querySelector("#teampick").onchange = e => { location.hash = "#/team/" + e.target.value; };
    app.querySelectorAll("[data-seg]").forEach(b => b.onclick = () => { T[b.dataset.seg] = b.dataset.v; renderTeam(t.tm); });
    bindSort(app, "data-tsort", T, () => renderTeam(t.tm), ["player", "status"]);
    const svg = app.querySelector(".trend svg"), xh = svg && svg.querySelector("#xh"), xd = svg && svg.querySelector("#xd");
    if (xh) {
      svg.querySelectorAll("rect[data-i]").forEach(r => {
        r.onmouseenter = () => { const x = r.dataset.x, y = r.dataset.y; xh.setAttribute("x1", x); xh.setAttribute("x2", x); xh.setAttribute("opacity", 1); xd.setAttribute("cx", x); xd.setAttribute("cy", y); xd.setAttribute("opacity", 1); };
      });
      svg.onmouseleave = () => { xh.setAttribute("opacity", 0); xd.setAttribute("opacity", 0); };
    }
    if (hl) { const row = document.getElementById("p" + hl); if (row) row.scrollIntoView({ block: "center" }); }
  }

  // ======================= PLAYERS =======================
  const PL = { q: "", team: "all", pos: "all", side: "tot", frame: "full", base: "rep", sort: "war", dir: -1, limit: 50 };
  function playerRows() {
    const s = norm(PL.q.trim());
    return ALLP.filter(p => (PL.team === "all" || p.tm === PL.team) && (PL.pos === "all" || p.pos === PL.pos) && (!s || norm(p.player).includes(s)))
      .map(p => { const w = pw(p, PL.frame, PL.base); return { p, w, war: PL.side === "o" ? w.o : PL.side === "d" ? w.d : w.tot }; });
  }
  function renderPlayers(keepFocus) {
    const rows = playerRows();
    const val = (r, k) => ({ player: r.p.player, tm: r.p.tm, pos: r.p.pos, status: r.p.status, share: r.p.share, off: r.p.off, def: r.p.def, total: r.p.total, war: r.war }[k]);
    rows.sort((a, b) => cmp(val(a, PL.sort), val(b, PL.sort)) * PL.dir || b.war - a.war);
    const sideLbl = { tot: "Wins added", o: "Off. wins", d: "Def. wins" }[PL.side];
    const cols = [["rank", "#", "r"], ["player", "Player", ""], ["tm", "Team", ""], ["pos", "Pos.", ""], ["status", "Status", ""], ["share", "Plays", ""],
      ["off", "Offence", "r"], ["def", "Defence", "r"], ["total", "Total", "r"], ["war", sideLbl, "r"]];
    const head = cols.map(([k, l, a]) => k === "rank" ? `<th class="r" scope="col">#</th>` :
      `<th class="${a} sortable" data-psort="${k}" scope="col" ${PL.sort === k ? `aria-sort="${PL.dir < 0 ? "descending" : "ascending"}"` : ""}>${l}${k === "share" ? info("plays") : k === "off" ? info("rapm") : k === "war" ? info("wins") : ""}<span class="arrow">${PL.sort === k && PL.dir > 0 ? "▲" : "▼"}</span></th>`).join("");
    const body = rows.slice(0, PL.limit).map(({ p, war }, i) => {
      const t = byTm[p.tm];
      return `<tr class="clickable" data-href="#/player/${p.id}" style="--team:${t.color}">
        <td class="r muted num">${i + 1}</td>
        <td><a href="#/player/${p.id}"><b>${esc(p.player)}</b></a></td>
        <td><a class="team-cell" href="#/team/${p.tm}" style="font-weight:500"><span class="team-chip"></span>${p.tm}</a></td>
        <td class="muted">${p.pos}</td><td>${statusBadge(p)}</td>
        <td><span class="minibar" data-tip="On court ${Math.round(p.share * 100)}% of the time when available (~${p.minutes} min a game)"><i style="width:${Math.min(100, p.share * 100)}%"></i></span> <span class="num small muted">${p.minutes} min</span></td>
        <td class="r signed ${signClass(p.off)}"><span class="od-dot" style="background:var(--off)"></span>${sgn(p.off)}</td>
        <td class="r signed ${signClass(p.def)}"><span class="od-dot" style="background:var(--def)"></span>${sgn(p.def)}</td>
        <td class="r signed ${signClass(p.total)}">${sgn(p.total)}</td>
        <td class="r signed ${signClass(war)}">${sgn(war)}</td></tr>`;
    }).join("");
    const topts = [...TEAMS].sort((a, b) => teamName(a).localeCompare(teamName(b))).map(x => `<option value="${x.tm}" ${x.tm === PL.team ? "selected" : ""}>${esc(teamName(x))}</option>`).join("");
    app.innerHTML = `${banners()}
      <h1>Players</h1>
      <p class="lede">Every rostered player: impact ratings, how much he plays, and the wins he adds. Click a player for his card.</p>
      ${fresh}
      <div class="controls">
        <label class="sr-only" for="pq">Filter by name</label><input class="textfilter" id="pq" type="search" placeholder="Filter by name" value="${esc(PL.q)}">
        <label class="sr-only" for="pteam">Team</label><select class="select" id="pteam"><option value="all">All teams</option>${topts}</select>
        ${seg("pos", [["all", "All"], ["Guard", "Guards"], ["Wing", "Wings"], ["Big", "Bigs"]], PL.pos)}
        ${seg("side", [["tot", "Both"], ["o", "Offence"], ["d", "Defence"]], PL.side)}
      </div>
      <div class="controls" style="margin-top:-6px">
        ${seg("frame", [["todate", "So far"], ["rest", "Rest of season"], ["full", "Full season"]], PL.frame)}
        ${seg("base", [["rep", "vs replacement"], ["avg", "vs average"]], PL.base)}
        <span class="spacer"></span><span class="note">${rows.length} players</span>
      </div>
      <div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody>${body || `<tr><td colspan="10" class="muted">No players match.</td></tr>`}</tbody></table></div>
      ${rows.length > PL.limit ? `<button class="more" type="button" id="more">Show all ${rows.length}</button>` : ""}`;
    const qi = app.querySelector("#pq");
    qi.oninput = () => { PL.q = qi.value; PL.limit = 50; renderPlayers(true); };
    if (keepFocus) { qi.focus(); qi.setSelectionRange(qi.value.length, qi.value.length); }
    app.querySelector("#pteam").onchange = e => { PL.team = e.target.value; renderPlayers(); };
    app.querySelectorAll("[data-seg]").forEach(b => b.onclick = () => { PL[b.dataset.seg] = b.dataset.v; if (b.dataset.seg === "side") PL.sort = "war"; renderPlayers(); });
    bindSort(app, "data-psort", PL, () => renderPlayers(), ["player", "tm", "pos", "status"]);
    const more = app.querySelector("#more"); if (more) more.onclick = () => { PL.limit = 1e6; renderPlayers(); };
    app.querySelectorAll("tr[data-href]").forEach(tr => tr.onclick = e => { if (!e.target.closest("a")) location.hash = tr.dataset.href; });
  }

  // ======================= PLAYER CARD =======================
  function renderPlayer(id) {
    const p = byPid[id];
    if (!p) { app.innerHTML = `<h1>Player not found</h1><p><a href="#/players">← All players</a></p>`; return; }
    const t = byTm[p.tm];
    const lim = 8, sx = v => ((Math.max(-lim, Math.min(lim, v)) + lim) / (2 * lim)) * 100;
    const odbar = (lbl, v, color) => `<div class="odbar"><span>${lbl}</span><div class="track" data-tip="${lbl}: ${sgn(v)} points per 100 possessions vs average">
        <span class="zero" style="left:50%"></span><span class="fill" style="background:${color};left:${Math.min(sx(0), sx(v))}%;width:${Math.abs(sx(v) - sx(0))}%"></span></div>
        <span class="val ${signClass(v)}">${sgn(v)}</span></div>`;
    const frames = [["todate", "So far"], ["rest", "Rest of season"], ["full", "Full season"]];
    const wrows = frames.map(([f, l]) => {
      const r = pw(p, f, "rep"), a = pw(p, f, "avg");
      return `<tr><td>${l}</td><td class="r num">${sgn(r.o)}</td><td class="r num">${sgn(r.d)}</td><td class="r signed ${signClass(r.tot)}">${sgn(r.tot)}</td><td class="r num muted">${sgn(a.tot)}</td></tr>`;
    }).join("");
    const full = pw(p, "full", "rep");
    const leagueRank = [...ALLP].sort((a, b) => pw(b, "full", "rep").tot - pw(a, "full", "rep").tot).findIndex(x => x.id === p.id) + 1;
    const basis = { "this season + last": "This season's rating, blended with last season's while this season's sample is still small.",
      "this season (rookie)": "Rookie: this season's rating as is, pulled toward average only while he has very few possessions.",
      "this season": "This season's rating.", "last season only": "No rating yet this season, so last season's rating is used.",
      "no rating: fringe level": "No rating this season or recently, so he's treated as a typical end-of-bench player." }[p.basis] || "";
    app.innerHTML = `${banners()}
      <div class="crumbs"><a href="#/players">← All players</a><a href="#/team/${p.tm}">${esc(teamName(t))} →</a></div>
      <section class="hero" style="--team:${t.color}">
        <h1>${esc(p.player)}</h1>
        <div class="sub">${esc(teamName(t))} · ${p.pos} · ${p.gp} games this season</div>
        <div class="tiles">
          <div class="tile"><div class="k">Status</div><div class="v" style="font-size:16px;padding-top:6px">${statusBadge(p)}</div><div class="s">${p.injury ? esc(p.injury) : "&nbsp;"}</div></div>
          <div class="tile"><div class="k">Plays ${info("plays")}</div><div class="v num">${Math.round(p.share * 100)}%</div><div class="s">~${p.minutes} min a game when available</div></div>
          <div class="tile"><div class="k">Impact rating ${info("rapm")}</div><div class="v signed ${signClass(p.total)}">${sgn(p.total)}</div><div class="s">per 100 possessions</div></div>
          <div class="tile"><div class="k">Wins added ${info("wins")}</div><div class="v signed">${sgn(full.tot)}</div><div class="s">full season · ${ord(leagueRank)} in the league</div></div>
        </div>
      </section>
      <div class="section two-col">
        <div class="panel"><h3>Offence and defence</h3><p class="hint">Points per 100 possessions vs an average player</p>
          ${odbar("Offence", p.off, "var(--off)")}${odbar("Defence", p.def, "var(--def)")}
          <div class="scale"><span>−${lim}</span><span>0</span><span>+${lim}</span></div>
          <p class="note" style="margin-top:12px">${esc(basis)}</p></div>
        <div class="panel"><h3>Wins added</h3><p class="hint">vs a replacement-level player (last column: vs an average player)</p>
          <div class="table-wrap" style="box-shadow:none"><table><thead><tr><th scope="col"></th><th class="r" scope="col">Offence</th><th class="r" scope="col">Defence</th><th class="r" scope="col">Total</th><th class="r" scope="col">vs avg</th></tr></thead><tbody>${wrows}</tbody></table></div>
          <p class="note" style="margin-top:10px">Rest of season assumes he plays his usual share whenever he's available${p.status === "Out" ? (p.back === "Season" ? ", and he's out for the season" : `, and he's out until about ${esc(p.back || "a couple of weeks from now")}`) : ""}.</p></div>
      </div>`;
  }

  // ======================= ABOUT =======================
  function renderAbout() {
    const V = M.validation, P = V.params;
    const CUTL = { nov: "15 November", dec: "15 December", jan: "15 January" };
    const order = ["nov", "dec", "jan"];
    const mae = order.map(c => V.mae.find(r => r.cutoff === c)).filter(Boolean);
    const cov = Object.fromEntries((V.coverage || []).map(r => [r.cutoff, r]));
    const gs = Object.fromEntries((V.games || []).map(r => [r.cutoff, r]));
    const maeRows = mae.map(r => {
      const vals = [r.proj_full, r.proj_winpct, r.proj_500], best = Math.min(...vals);
      return `<tr><td>${CUTL[r.cutoff]}</td>${vals.map(v => `<td class="r num ${v === best ? "best" : ""}">${v.toFixed(1)}</td>`).join("")}
        <td class="r num">${cov[r.cutoff] ? Math.round(cov[r.cutoff].coverage * 100) + "%" : "–"}</td>
        <td class="r num">${gs[r.cutoff] ? Math.round(gs[r.cutoff].accuracy_full * 100) + "%" : "–"}</td></tr>`;
    }).join("");
    const dec = V.mae.find(r => r.cutoff === "dec");
    // calibration chart
    const C = V.calibration.filter(r => r.n >= 30), S = 300, pad = 36, X = v => pad + v * (S - pad - 10), Y = v => S - pad - v * (S - pad - 10);
    const calib = `<svg viewBox="0 0 ${S} ${S}" role="img" aria-label="Calibration: predicted home-win chance against how often the home team actually won, by 10-point bins">
      ${[0, .25, .5, .75, 1].map(v => `<line x1="${X(0)}" x2="${X(1)}" y1="${Y(v)}" y2="${Y(v)}" stroke="var(--line)"/><text x="${X(0) - 6}" y="${Y(v) + 4}" font-size="11" text-anchor="end" fill="var(--ink-2)">${v * 100}%</text>
        <text x="${X(v)}" y="${S - pad + 16}" font-size="11" text-anchor="${v === 1 ? "end" : v === 0 ? "start" : "middle"}" fill="var(--ink-2)">${v * 100}%</text>`).join("")}
      <line x1="${X(0)}" y1="${Y(0)}" x2="${X(1)}" y2="${Y(1)}" stroke="var(--line-strong)" stroke-dasharray="4 4"/>
      ${C.map(r => `<circle cx="${X(r.pred)}" cy="${Y(r.actual)}" r="${Math.max(4, Math.sqrt(r.n) / 7)}" fill="var(--odds-po)" stroke="#fff" stroke-width="2"
        data-tip="<div class='t-title'>Predicted ${Math.round(r.pred * 100)}%</div><div class='t-row'><span>Home team won</span><b>${Math.round(r.actual * 100)}%</b></div><div class='t-row'><span>Games</span><span>${r.n.toLocaleString()}</span></div>"/>`).join("")}
      <text x="${(X(0) + X(1)) / 2}" y="${S - 4}" font-size="11.5" text-anchor="middle" fill="var(--ink-2)">Predicted chance the home team wins</text>
    </svg>`;
    const bc = P.by_cutoff, mid = bc.find(r => r.cutoff === "dec") || bc[0];
    app.innerHTML = `<div class="prose">
      <h1>About the model</h1>
      ${fresh}
      <p class="lede">A rest-of-season projection for every NBA team. It starts from each team's real record and simulates only the games still to be played, ${M.sims.toLocaleString()} times.</p>

      <h2>How it works</h2>
      <ol>
        <li><b>Wins already banked count as they are.</b> The current record is the starting point, and the model only predicts games that haven't been played. (The NBA Cup final is used as evidence of how good teams are, but it doesn't count in the standings.)</li>
        <li><b>How good is each team? Two views, blended.</b>
          <ul>
            <li><b>Players:</b> every player's offence and defence impact rating from <a href="https://openrapm.com" rel="noopener">OpenRAPM</a>, weighted by how much he plays <i>when he's available</i>. This season's ratings dominate; last season's fill in while the sample is small. Rookies use their own rating.</li>
            <li><b>Results:</b> the team's scoring margin so far (its net rating), adjusted for the strength of its opponents and home games. This is often a truer picture than the win–loss record: a team that is 18–9 with a negative margin has probably been lucky in close games, and the model expects that to even out.</li>
          </ul>
          The blend weights were fitted on nine past seasons. Around this point in the season, a team's expected margin in a game is about ${mid.b.toFixed(2)} × the gap in results ratings plus ${mid.a.toFixed(2)} × the gap in player ratings. The player side counts for most in the first weeks of the season and less as results build up.</li>
        <li><b>Injuries, game by game.</b> A player who is out has no share of the minutes until his expected return; the others pick up his time. Day-to-day players are a doubt for the next game only.</li>
        <li><b>Each game becomes a probability</b> from the two teams' ratings, home court (worth about ${P.hca.toFixed(1)} points in recent seasons) and rest (a back-to-back costs about ${Math.abs(P.b2b).toFixed(1)} points).</li>
        <li><b>Simulate the season ${M.sims.toLocaleString()} times.</b> Each simulated season first nudges every team's true strength up or down by a realistic amount, because ratings are never exact, then plays every remaining game. Seeds use the NBA's tiebreakers, then the play-in is played out.</li>
      </ol>

      <h2>Wins added</h2>
      <p>A player's offence and defence ratings are turned into points (rating × possessions he's on court ÷ 100) and then into wins: about ${P.ppw.toFixed(0)} points of scoring margin over a season is worth one win. The comparison point is a <b>replacement-level</b> player, measured from this season's low-minute players (offence ${sgn(V.replacement.off, 2)}, defence ${sgn(V.replacement.def, 2)} per 100 possessions), or, with the toggle, an average player. On a team page the pieces add up exactly: a replacement-level team, plus the players, plus a “team &amp; other” row for everything the players' ratings don't explain, equals the projected wins.</p>

      <h2>How accurate is it?</h2>
      <p>Tested on ${P.seasons.length} past seasons (2015–16 to 2025–26, leaving out the two COVID-affected seasons). For each season the model was rebuilt using only what it would have known on the day, and fitted without that season's own results. Player ratings in the test are <i>last</i> season's, because this season's final ratings would leak the answer.</p>
      <div class="table-wrap"><table><thead><tr><th scope="col">Projection made on</th><th class="r" scope="col">This model</th><th class="r" scope="col">Current win % carried on</th><th class="r" scope="col">.500 from here</th><th class="r" scope="col">80% range hit</th><th class="r" scope="col">Games picked right</th></tr></thead>
        <tbody>${maeRows}</tbody></table></div>
      <p class="note">First three columns: average miss on a team's final win total, in wins (lower is better). “80% range hit”: how often the final total landed inside the 80% range (target 80%).</p>
      ${dec ? `<p>In mid-December the model misses a team's final win total by about <b>${dec.proj_full.toFixed(1)} wins</b> on average, compared with ${dec.proj_winpct.toFixed(1)} for simply carrying the current win percentage forward.</p>` : ""}
      <div class="kpis"><div class="panel calib"><h3>Are the game probabilities honest?</h3><p class="hint">Dots on the dashed line = when the model says 70%, it happens 70% of the time</p>${calib}</div></div>

      <h2>Where it's weak</h2>
      <ul>
        <li><b>Early-season player ratings are noisy.</b> Ratings from a few hundred possessions move a lot; that's why last season's rating is blended in and the results side carries more weight as the season goes on.</li>
        <li><b>The value of this season's player ratings is only partly tested.</b> Past-season tests had to use last season's ratings. Daily snapshots are saved from launch day so this can be checked properly.</li>
        <li><b>Injury return dates are estimates</b> from public reports; when none is given, a player listed as out is assumed to miss about two more weeks.</li>
        <li><b>Trades and new signings</b> are picked up when they show on the roster; the new player's role builds up over his first five games with the team.</li>
        <li><b>Tiebreakers are simplified slightly:</b> the "record against playoff teams" and point-differential steps are skipped (a random draw stands in), and a three-way tie is ordered in one pass.</li>
        <li><b>The 80% ranges are slightly cautious:</b> in past seasons they caught the real total about 83% of the time.</li>
        <li><b>Late-season effects</b> (resting stars, tanking) are not modelled.</li>
      </ul>

      <h2>Data and credits</h2>
      <ul>
        <li>Player impact ratings: <a href="https://openrapm.com" rel="noopener">OpenRAPM</a> by Nathan Walker, through ${esc(M.rapm_through)}.</li>
        <li>Schedule, results, box scores, rosters and injury reports: ESPN's public data.</li>
        <li>Updated every evening (Melbourne time). Not affiliated with the NBA, ESPN, OpenRAPM or any team. No logos or team trademarks are used.</li>
      </ul>
    </div>`;
  }

  // ---------- search (teams + players) ----------
  const q = document.getElementById("q"), res = document.getElementById("results");
  const norm = s => String(s).normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
  const INDEX = [
    ...TEAMS.map(t => ({ label: teamName(t), sub: "Team", href: `#/team/${t.tm}` })),
    ...ALLP.map(p => ({ label: p.player, sub: p.tm, href: `#/player/${p.id}` }))
  ];
  let sel = 0, hits = [];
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

  const fu = document.getElementById("foot-updated"); if (fu) fu.textContent = "Last updated " + M.updated + ".";
  // Teams nav goes to the top projected team
  const topTm = [...TEAMS].sort((a, b) => b.proj_w - a.proj_w)[0].tm;
  document.querySelectorAll('a[data-route="team"]').forEach(a => a.setAttribute("href", "#/team/" + topTm));

  // ---------- router ----------
  function route() {
    closePop(); hideTip();
    const h = location.hash.replace(/^#\/?/, "") || "league";
    const [path, query] = h.split("?");
    const [page, arg] = path.split("/");
    const navPage = page === "player" ? "players" : page;
    document.querySelectorAll("[data-route]").forEach(a => a.dataset.route === navPage ? a.setAttribute("aria-current", "page") : a.removeAttribute("aria-current"));
    if (page === "team") renderTeam(arg, new URLSearchParams(query || "").get("p"));
    else if (page === "players") renderPlayers();
    else if (page === "player") renderPlayer(arg);
    else if (page === "about") renderAbout();
    else renderLeague();
    document.title = (page === "team" && byTm[arg] ? teamName(byTm[arg]) + " · " : page === "player" && byPid[arg] ? byPid[arg].player + " · " : "") + "NBA Win Projections " + M.season_label;
    if (page !== "team" || !query) window.scrollTo(0, 0);
  }
  addEventListener("hashchange", route);
  route();
})();
