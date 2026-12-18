# NBA Rest-of-Season Win Projections — Final Spec

*Season 2026–27 · drafted 18 Dec 2026 · status: **awaiting "go"***

## 1. Goal

Project every NBA team's final 2026–27 regular-season win total. Start from each team's actual W–L and simulate only the games still to be played. Team strength comes mainly from **OpenRAPM single-season player ratings**, weighted by each player's **per-game playing share when available**, and blended with the team's results so far. The model also produces playoff, play-in and seed odds and player **wins added** (offence and defence). Results go to a light, Letterboxd-inspired dashboard on GitHub Pages that a casual fan can use. Everything refreshes daily with one command, run on your Mac.

## 2. Data sources

| Data | Source | How | Refresh |
|---|---|---|---|
| Current player RAPM (O, D, total, possessions, SE) | **OpenRAPM** (Nathan Walker, openrapm.com) | **You export the CSV by hand** into `data/openrapm/`. The pipeline uses the newest file that contains season 2027. Neither Claude nor the pipeline ever reads openrapm.com, because the site bars AI agents and scraping. | About 1–2× a week, by you |
| Past seasons of RAPM (priors, backtest) | `openrapm_ratings_all_seasons.csv` (already in the folder) | Local file | Static |
| Schedule, results, Cup final | ESPN public site API (all 30 team schedules, combined) | `httr2` | Daily |
| Box scores (games played, minutes, team possessions) | ESPN game summaries | `httr2` | Daily, new games only (cached forever) |
| Rosters and positions | ESPN team rosters | `httr2` | Daily |
| Injuries | ESPN injury report (status and expected return date), plus your `data/overrides.csv` | `httr2` | Daily |
| Past results (backtest) | ESPN team schedules for past seasons | `httr2` | Once, then cached |

*Changed in Stage 1:* NBA.com's CDN and stats sites refuse plain automated requests (HTTP 403). We don't disguise requests to get past a refusal, so all NBA data comes from ESPN's public JSON, which serves normal requests. ESPN and OpenRAPM players are linked by name, with `data/player_id_map.csv` for manual fixes.

Every source keeps a cached "last good" copy that is used if a download fails.

**Credit and terms:** "Player ratings: OpenRAPM by Nathan Walker (openrapm.com)" appears in the dashboard footer, the About page and the README. Raw OpenRAPM CSVs are **git-ignored** and never published. Only derived outputs are. You'll read `LICENSE-RATINGS.md` at github.com/bbstats/openrapm before the repo goes public.

**Season rules:** the W–L record counts official regular-season games only. **The NBA Cup final is used as evidence of team strength (in the results part of the model) but is not added to the W–L record**, so records match NBA.com. Play-in games are postseason.

## 3. Player model

All ratings are points per 100 possessions. Offence (O) and defence (D) are handled separately throughout.

### 3.1 Player rating (heavily weighted to this season)
- **Veterans:** `r = (p_now × R_now + k × R_prev) / (p_now + k)`, with k ≈ 800 possessions (tuned in the backtest, with a hard rule that this season carries **at least 60%** of the weight for rotation players). `R_prev` is last season's OpenRAPM. A starter is about 68% this season now and about 88% by April. Players who've missed a lot of this season, such as Anthony Edwards with 282 possessions, lean more on last season.
- **Rookies** (no earlier OpenRAPM season): use this season's OpenRAPM **as-is**. It's already regularised toward league average, so there's no negative prior. Only below 250 possessions: `r = R_now × p_now / 250`, a mild pull toward 0 (average), never a penalty.
- **No 2027 rows yet** (hasn't played this season): use `R_prev`.

### 3.2 Role share per game (not raw totals)
- `role share s_i = player possessions ÷ team possessions in the games he played`. Team possessions per game are estimated from box scores (FGA + 0.44·FTA − OREB + TOV), and the result is checked against minutes share.
- Fewer than 5 games: blend toward last season's share.
- **Traded players:** count for their current team. Use their share with the new team once they've played 5+ games there, and their full-season share before that.

### 3.3 Availability and expected share for each future game
- ESPN status → availability: Out 0 until the listed return date, then 1. Out for season 0. Day-to-day or questionable 0.5 for the next game only, then 1. Probable 0.9 for the next game. `overrides.csv` (player, status, return date) beats ESPN.
- `e_i = s_i × a_i`, rescaled so a team's shares **add up to exactly 5**, with each player capped at 0.95 (about 46 minutes) and the excess spread across the others.

## 4. Team strength and game model (replaces Elo)

- **RAPM team rating for game g:** `O_T = λ · Σ e_i · O_i`, `D_T = λ · Σ e_i · D_i`, `Net = O + D`, centred on league average. λ is a **fitted scaling factor**, probably 1.3–1.6, because RAPM pulls everyone toward zero.
- **Results rating:** each team's schedule-adjusted point margin per 100 possessions (ridge regression of game margins on team and home indicators, shrunk toward 0). The Cup final is included here.
- **Expected margin for a game:**
  `m = [w · (Net_home − Net_away) + (1 − w) · (Res_home − Res_away)] × pace/100 + HCA + rest`
  w is fitted for the point of the season, probably about 0.5–0.7 in mid-December. HCA is fitted on the last 3 seasons (about +2 points). Rest: a back-to-back penalty (about −1.5) plus the rest-day gap between the teams, fitted. Travel and altitude are left out.
- **Win probability:** `P(home win) = Φ(m / σ)`, with σ fitted (about 12.5).
- **No running state:** everything is recalculated from scratch each day, so ratings can't drift.

## 5. Season simulation

- 10,000 seasons, with a fixed random seed for each date.
- **Each simulated season first draws a "true" strength offset for every team** from its rating uncertainty, then plays every remaining game. The uncertainty is set in the backtest so that 80% ranges actually contain the outcome about 80% of the time.
- Seeding follows the NBA tiebreak order: head-to-head, division leader, division record (same division only), conference record, then a random draw. Multi-team ties are resolved in the same order. Any simplifications are documented.
- **Output for each team:** current W–L, projected W–L (mean), median, 80% range, chance of a top-6 seed, chance of the play-in (7–10), chance of missing out, a seed grid (1st–15th in the conference), and chance of the best record in the league.

## 6. Wins added

- **Replacement level:** measured from the data, separately for O and D, as the possession-weighted rating of end-of-bench and two-way players (probably about −1.5 total).
- `points added = λ · (r − replacement) · possessions / 100` for O and D separately. `wins = points / PPW`, where PPW (points per win) is fitted on the last 3 seasons, probably about 30.
- Three columns: **to date** (actual possessions), **rest of season** (Σ expected share × availability × projected team possessions), and **full season** (the sum).
- The headline is **wins above replacement**. A toggle or tooltip shows **wins vs an average player**.
- **The team view adds up:** replacement-team wins + Σ player wins + a **"team/other"** row (coaching, fit and luck, from the results part of the model) = projected wins.

## 7. Validation (honest reporting)

- **Backtest seasons:** 2015–16 to 2025–26, **excluding** 2019–20 and 2020–21. Projections are made as of mid-December (and other dates).
- **No leakage:** the backtest uses the **previous season's** OpenRAPM as the player input (end-of-season RAPM would leak the future). λ, w, HCA, rest, σ, k, the uncertainty and PPW are fitted from this. *Limitation, stated openly:* the value of current-season RAPM is only partly proven until daily snapshots build up. Snapshots are saved from launch day.
- **Metrics:** mean absolute error in final wins, compared with (a) current win % carried forward and (b) .500 for every remaining game; 80% range coverage; single-game Brier score and log loss; a calibration chart.
- The README and the About page include a plain-English **"where it's weak"** section.

## 8. Dashboard

Static Quarto site (`reactable` tables, small charts) on GitHub Pages from `docs/`.

*Changed in Stage 5:* built as a plain static site (HTML, CSS and vanilla JavaScript in `dashboard/site/`, with every number in `docs/data.js` written by `R/08_build_dashboard.R`) instead of Quarto. It keeps the approved design preview exactly, needs no extra tools for the daily run, and loads fast. Extra page: a player card at `#/player/<id>`. Team ratings are shown in points per game (not per 100 possessions), and the team page adds the team's actual point margin so far.

**Style:** inspired by Letterboxd's interaction patterns, not its look or branding. Light, neutral and accessible: off-white background, warm-grey text, one neutral accent, team colours only as small accents. High contrast and colourblind-safe, clean sans-serif, mobile-friendly. **No logos or trademarked images.** Plain-English labels, with ⓘ tooltips and "How is this calculated?" panels opened on demand.

- **Top nav:** League · Teams · Players · About, with player/team search always visible.
- **League:** team cards in a grid (projected record + range bar) with a toggle to a sortable table (record, projected W–L, 80% range, playoff, play-in and miss %, O/D/net), an East/West toggle, and a projected-wins chart with range bars.
- **Team page:** header strip (projected W–L, playoff %, O/D/net), seed grid, projected-wins trend line from launch day, a roster table (ORAPM, DRAPM, role share, availability, wins added O/D, to date, rest of season, full season), and a wins-added bar chart with the team/other row.
- **Players:** search; filters for team, position (Guard / Wing / Big, from NBA roster positions) and offence vs defence; a sortable leaderboard; a player card with an O/D bar, role, availability and wins added.
- **Footer:** "Last updated", "RAPM data as of …" (yellow banner if more than 4 days old), banners for any other stale data, and credits.

## 9. Automation and operations

- **One command:** `Rscript run_pipeline.R` runs data → players → teams → simulation → checks → dashboard build → (later) git commit and push of `docs/`.
- **Schedule:** a macOS `launchd` job at **9 pm AEDT** every day (all NBA games finish by about 5–6 pm AEDT). A missed run catches up when the Mac wakes.
- **Failures:** every source keeps a "last good" cached copy, and stale data is used with a dashboard banner. **Checks before publishing:** 30 teams, W–L matches the results, no duplicate players, each team's shares add up to 5 in every future game, probabilities between 0 and 1. If any check fails, nothing is published and yesterday's site stays up.
- **Alerts:** a macOS notification for a failure or stale data, plus a log file for each run in `logs/`.
- **Reproducible:** `renv` lockfile, R 4.5.1.
- **Version control:** local git from Stage 0, with a commit after each stage. GitHub, Pages, the README and the LinkedIn entry come after completion.

## 10. File structure

```
NBA Wins model/
├── NBA-Wins-model.Rproj
├── run_pipeline.R            # the one command
├── config.yml                # season, sims, k, cut-offs, paths
├── R/
│   ├── 01_fetch_data.R       # schedule, results, box scores, rosters, injuries (cached)
│   ├── 02_load_openrapm.R    # newest export + history, validation
│   ├── 03_player_model.R     # ratings, role share, availability
│   ├── 04_team_model.R       # RAPM + results ratings, game model
│   ├── 05_simulate.R         # Monte Carlo, tiebreaks, seeding
│   ├── 06_wins_added.R
│   ├── 07_checks.R           # pre-publish checks
│   ├── 08_build_dashboard.R
│   └── utils.R               # logging, caching, notifications
├── backtest/
│   ├── fit_parameters.R      # λ, w, HCA, rest, σ, k, uncertainty, PPW
│   └── validation_report.qmd
├── dashboard/site/           # site source (index.html, styles.css, app.js); mockup/ = Stage 0 preview
├── data/
│   ├── openrapm/             # your CSV exports (git-ignored)
│   ├── cache/                # last-good raw pulls (git-ignored)
│   ├── overrides.csv
│   └── snapshots/            # daily projections (for trends and validation)
├── docs/                     # built site → GitHub Pages
├── logs/
├── launchd/com.nbawins.daily.plist
├── README.md
└── SPEC.md
```

## 11. Build stages (working output shown after each)

0. **Setup + design preview:** project, renv, git, and a static mockup of the League and Team pages using dummy numbers, for you to approve the look.
1. **Data:** all sources pulled and cached, with a summary of standings and schedule shown.
2. **Player model:** ratings, role shares and availability, with a sample of rosters shown.
3. **Team ratings + backtest fit:** fitted parameters and backtest accuracy compared with the baselines.
4. **Simulation:** projections and playoff odds table.
5. **Dashboard:** the full site built locally.
6. **Automation:** launchd job, checks, notifications, README.
7. *(After completion)* GitHub repo, Pages, profile README, LinkedIn project text.

## 12. Known risks and weaknesses (up front)

- OpenRAPM data is only as fresh as your last export (handled by the staleness banner).
- The value of current-season RAPM isn't fully backtested (see §7).
- Injury return dates from ESPN are rough. Use `overrides.csv` for big cases.
- RAPM struggles with players who are always on the court together (their impact is hard to separate), and it can't capture fit or changes in role after trades.
- The results part of the model includes luck. Shrinkage reduces this but doesn't remove it.
