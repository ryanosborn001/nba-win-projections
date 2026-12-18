# NBA Rest-of-Season Win Projections (2026–27)

Projected final records, playoff/play-in/seed odds and player **wins added** for every NBA team, rebuilt every evening.

**Live dashboard: [ryanosborn001.github.io/nba-win-projections](https://ryanosborn001.github.io/nba-win-projections/)**

The model starts from each team's **real record** and simulates only the games still to be played, 10,000 times. Team strength blends two views:

- **players:** [OpenRAPM](https://openrapm.com) impact ratings, weighted by how much each player plays *when he's available*;
- **results:** the team's opponent-adjusted scoring margin so far.

Injuries are applied game by game.

The output is a static dashboard (League · Teams · Players · About) in `docs/`, built for GitHub Pages.

> Player ratings: **OpenRAPM by Nathan Walker** (openrapm.com). Schedule, results, box scores, rosters and injuries: ESPN's public data. A personal, non-commercial project; not affiliated with the NBA, ESPN, OpenRAPM or any team.

---

## How it works

**1. Banked wins.** The current W–L counts as it is; only remaining games are predicted. The NBA Cup final is used as evidence of team strength but isn't counted in the standings.

**2. Player ratings** (`R/03_player_model.R`).
- Each player's offence and defence rating is this season's OpenRAPM, blended with last season's by possessions: weight = p / (p + 800).
- Rookies use their own rating as is, pulled toward average (0) only while they have fewer than 250 possessions.
- Players with no rating get the "fringe" level of this season's low-minute players.

**3. Playing share.**
- A player's *role* is his share of the team's on-court time in games he was **available** for, weighted by possessions and recency (half-life 20 team games).
- Injury absences don't count against him. A coach's-decision DNP counts as a zero-minute game.
- For each future game, expected share = role × availability on that date (out until his return date; day-to-day = a doubt for the next game), then rescaled so the team's shares add up to exactly 5 players on court.

**4. Team ratings and the game model** (`R/04_team_model.R`).
- **RAPM side:** Σ share × rating × pace / 100.
- **Results side:** a ridge regression of points scored and allowed, adjusting for opponents and home court. This is the team's *net rating*, which is often a truer guide than its record.
- **Game margin:**

  margin = a·ΔRAPM + b·ΔResults + home court + rest

  P(home win) = Φ(margin / σ). The weights a and b depend on games played and were fitted on past seasons. At about 26 games: a ≈ 0.23, b ≈ 0.98, home court +1.7, back-to-back −2.1, σ 13.8.

**5. Simulation** (`R/05_simulate.R`).
- Each of the 10,000 seasons first draws a "true strength" offset per team (sd about 3 points per game, fitted in the backtest), then plays every remaining game.
- Seeds use NBA tiebreakers, then the play-in (7v8, 9v10, then the 8th-seed game) is simulated.
- Outputs: projected W–L, median, 80% range, top-6 / play-in / miss / reach-playoffs chances, a seed grid and best-record chance.

**6. Wins added** (`R/06_wins_added.R`).
- Points added = (rating − baseline) × possessions / 100, for offence and defence separately.
- Wins = points / 34.7 (points of season margin per win, fitted on the backtest seasons).
- The baseline is replacement level, measured from this season's sub-400-possession players (offence −2.03, defence −0.41), or an average player.
- Three frames: to date (actual possessions), rest of season (expected shares × pace), and full season.
- On each team page these add up exactly: replacement-level team + players + "team & other" = projected wins.

## How accurate is it? (honest validation)

`backtest/run_backtest.R` rebuilds the model for 9 past seasons: 2015–16 to 2025–26, excluding the COVID-affected 2019–20 and 2020–21. It does this at three dates, using only what was known on the day:
- rosters, roles and results from games played before the cutoff;
- **last** season's OpenRAPM as the player input, because this season's final ratings would leak the answer.

Each season is scored with parameters fitted **without** that season (leave-one-season-out).

**Average miss on a team's final win total (wins; lower is better)**

| Projection made on | This model | Results side only | Player side only | Current win % carried on | .500 the rest of the way |
|---|---|---|---|---|---|
| 15 Nov | **5.8** | 6.4 | 6.8 | 8.4 | 8.8 |
| 15 Dec | **4.8** | 4.9 | 5.8 | 5.6 | 7.2 |
| 15 Jan | **3.7** | 3.8 | 4.8 | 4.1 | 5.7 |

| | 15 Nov | 15 Dec | 15 Jan |
|---|---|---|---|
| 80% range contained the real total (target 80%) | 84% | 83% | 84% |
| Average 80% range width | 18 wins | 14.5 wins | 11.4 wins |
| Single games picked correctly | 64.3% | 64.5% | 65.4% |
| Brier score (coin flip = 0.25) | 0.221 | 0.219 | 0.215 |

**Calibration** (`backtest/results/calibration.csv`): game probabilities match outcomes closely. For example, games given 70–80% were won 77% of the time, and games given 30–40% were won 34% of the time.

Re-run everything with `Rscript backtest/fetch_history.R` (once, about an hour), then `Rscript backtest/run_backtest.R`, then `Rscript backtest/check_simulation.R`.

### Where it's weak

- **The value of current-season RAPM is only partly proven.** The backtest had to use last season's ratings. A deliberately leaky test with each season's own end-of-year ratings, which is an upper bound, improved the November miss from 5.8 to 5.1 wins but barely changed December or January. So the fitted RAPM weight is conservative. Daily snapshots are saved from launch so this can be tested properly later.
- **Early-season ratings are noisy.** That's why last season is blended in and the results side gains weight as games pile up.
- **Injury return dates are estimates** from public reports. "Out" with no date is assumed to mean two more weeks. Corrections can go in `data/overrides.csv`.
- **Trades:** a new arrival's role builds up over his first five games with the team.
- **Tiebreakers are simplified.** "Record vs playoff teams" and point differential fall to a random draw, and multi-team ties are ordered in one pass.
- **80% ranges are slightly cautious** (83–84% coverage).
- **Not modelled:** late-season rest and tanking, coaching changes, and in-season changes to home-court advantage.
- **ESPN data quirks:** 2017–18 box scores have broken turnover counts. A league-typical value is used for that season's pace only.

## Running it

Requirements: R (4.5+). Packages are pinned with `renv` (`renv::restore()`).

```bash
Rscript run_pipeline.R
```

One command runs data → player model → team ratings → simulation → wins added → **checks** → snapshot → dashboard → publish. It takes about a minute.

- **Player ratings:** export the current-season CSV from OpenRAPM by hand into `data/openrapm/`. The newest file is used. A banner appears if it's more than 4 days old. These files are git-ignored and never redistributed.
- **Overrides:** `data/overrides.csv` (`player,status,return_date,note`; status = available | out | out_season | dtd) wins over the injury report.
- **Checks before publishing** (`R/07_checks.R`): 30 teams; W–L matches the game results; no duplicate players; shares add to 5 in every future game; probabilities in 0–1 that add up; projections within what's still possible; the wins-added equation adds up. If any check fails, nothing is rebuilt or published, yesterday's site stays up, and a macOS notification explains why.
- **Failures and stale data:** every download keeps a last-good copy. If a source is down, the run uses the copy, shows a banner and sends a notification. Each run writes a log to `logs/`.

### Daily schedule (9 pm Melbourne time)

```bash
zsh scripts/install_schedule.sh
```

This installs a `launchd` job that runs `scripts/run_daily.sh` at 21:00 every day. If the Mac is asleep then, it runs once on wake. Remove it with `zsh scripts/install_schedule.sh --remove`.

*macOS note:* background jobs can't read the Documents, Desktop or Downloads folders unless you allow it. Either keep the project outside those folders (for example `~/Projects/`), or give `/bin/zsh` Full Disk Access in System Settings → Privacy & Security.

Publishing (commit and push of `docs/` and `data/snapshots/`) is switched on with `publish: true` in `config.yml`.

## Project layout

```
run_pipeline.R          the one command
config.yml              season, simulations, blend constants, paths, publish switch
R/01_fetch_data.R       ESPN schedule, results, box scores, rosters, injuries (cached)
R/02_load_openrapm.R    newest OpenRAPM export + history, player ID linking
R/03_player_model.R     ratings, role share, availability, expected shares
R/04_team_model.R       RAPM + results team ratings, game model
R/05_simulate.R         Monte Carlo, tiebreakers, play-in, snapshots
R/06_wins_added.R       wins added and the team equation
R/07_checks.R           pre-publish checks
R/08_build_dashboard.R  writes docs/data.js
dashboard/site/         the site (index.html, styles.css, app.js)
backtest/               history download, backtest, fitted params.json, results/
data/snapshots/         one projection file per day (trend charts, future validation)
scripts/, launchd/      daily run and schedule
SPEC.md                 the full design spec
```

## Credits

- **Player impact ratings: [OpenRAPM](https://openrapm.com) by Nathan Walker.** This project reads CSVs exported by hand from the site; it does not scrape it or redistribute its files.
- NBA schedule, results, box scores, rosters and injury reports: ESPN's public data.
- No team logos or trademarks are used.

Code: MIT licence (see `LICENSE`). The ratings and NBA data remain subject to their owners' terms.
