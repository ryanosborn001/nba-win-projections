# 08_build_dashboard.R: writes the static site into docs/ (GitHub Pages serves that folder).
# The page itself (dashboard/site: index.html, styles.css, app.js) is plain HTML/CSS/JS;
# this step writes docs/data.js with every number the pages show. Nothing on the site is
# a placeholder: every figure comes from this run.

SITE_SRC <- "dashboard/site"

# (no %-d / %-I: not supported by every platform's strftime)
fmt_aedt <- function(t) {
  f <- function(x) format(t, x, tz = CFG$timezone)
  sprintf("%s %d %s, %d:%s %s %s", f("%a"), as.integer(f("%d")), f("%b %Y"), as.integer(f("%I")), f("%M"), f("%p"), f("%Z"))
}
fmt_day  <- function(d) sprintf("%d %s", as.integer(format(as.Date(d), "%d")), format(as.Date(d), "%b"))
fmt_date <- function(t) sprintf("%d %s", as.integer(format(t, "%d", tz = CFG$timezone)), format(t, "%b %Y", tz = CFG$timezone))

build_dashboard <- function(fetched, rapm, players, teams, sim, wa) {
  r1 <- function(x, d = 2) round(x, d)
  pr <- load_params()

  # ---- teams
  tm <- merge(sim$proj, teams[, .(tm, g, off = team_off, def = team_def, net = team_net,
                                  rapm_net, res_net, pt_diff)], by = "tm")
  tm <- merge(TEAMS[, .(tm, city, name, color)], tm, by = "tm")
  tm[, conf_rank := frank(-proj_w, ties.method = "first"), by = conf]
  tm[, net_pg := pt_diff / g]
  teams_out <- tm[, .(tm, city, name, conf, div, color, g, w, l, proj_w = r1(proj_w, 1), lo = lo80, hi = hi80,
                      med = med_w, conf_rank, p_top6 = r1(p_top6, 3), p_playin = r1(p_playin, 3),
                      p_out = r1(p_miss, 3), p_playoffs = r1(p_playoffs, 3), p_seed1 = r1(p_seed1, 3),
                      p_best = r1(p_best, 3), off = r1(off), def = r1(def), net = r1(net),
                      rapm_net = r1(rapm_net), res_net = r1(res_net), net_pg = r1(net_pg, 1))]

  seeds <- lapply(split(sim$seed_grid, by = "tm", keep.by = FALSE), function(x) r1(unlist(x), 3))

  # ---- trend: every saved daily snapshot
  snaps <- rbindlist(lapply(list.files(CFG$paths$snapshot_dir, pattern = "\\.csv$", full.names = TRUE), fread), fill = TRUE)
  setorder(snaps, tm, date)
  trend <- lapply(split(snaps, by = "tm", keep.by = FALSE),
                  function(x) Map(function(d, y, lo, hi) list(d = as.character(d), y = r1(y, 1), lo = lo, hi = hi),
                                  x$date, x$proj_w, x$lo80, x$hi80) |> unname())

  # ---- team equation
  eq <- wa$equation
  equation <- lapply(split(eq, by = "tm"), function(x) {
    out <- list()
    for (i in seq_len(nrow(x))) out[[x$frame[i]]][[x$base_type[i]]] <-
      list(base = r1(x$base[i]), players = r1(x$players[i]), other = r1(x$other[i]), target = r1(x$target[i]))
    out
  })

  # ---- players
  p <- wa$players
  back_txt <- function(status, d) fifelse(status == "Out for season", "Season",
                                  fifelse(status == "Out" & !is.na(d), fmt_day(d), NA_character_))
  p[, status_lbl := fcase(status %in% c("Out", "Out for season"), "Out", status == "Day-to-day", "Day-to-day", default = "Available")]
  p[, back := back_txt(status, avail_from)]
  wcols <- grep("^w[od]_(todate|rest|full)_(avg|rep)$", names(p), value = TRUE)
  p[, (wcols) := lapply(.SD, r1), .SDcols = wcols]
  pl <- p[, .(id = espn_id, player, tm, pos = pos_group, off = r1(off), def = r1(def), total = r1(total),
              share = r1(fifelse(is.na(role), 0, role), 3), minutes = round(fifelse(is.na(role), 0, role) * 48),
              gp = fifelse(is.na(gp), 0L, as.integer(gp)), status = status_lbl, back, injury, basis = rating_basis,
              wo_todate_rep, wd_todate_rep, wo_rest_rep, wd_rest_rep, wo_full_rep, wd_full_rep,
              wo_todate_avg, wd_todate_avg, wo_rest_avg, wd_rest_avg, wo_full_avg, wd_full_avg)]
  players_out <- split(pl, by = "tm", keep.by = TRUE)

  # ---- validation (About page)
  rd <- function(f) if (file.exists(f)) fread(f) else NULL
  val <- list(mae = rd("backtest/results/mae_by_cutoff.csv"), rmse = rd("backtest/results/rmse_by_cutoff.csv"),
              coverage = rd("backtest/results/range_coverage.csv"), games = rd("backtest/results/game_scores.csv"),
              calibration = rd("backtest/results/calibration.csv"),
              params = list(hca = r1(pr$hca), b2b = r1(pr$b2b), sigma = r1(pr$sigma, 1), ppw = r1(pr$points_per_win, 1),
                            by_cutoff = pr$by_cutoff, seasons = pr$seasons),
              replacement = list(off = r1(wa$replacement$off), def = r1(wa$replacement$def)))

  rapm_exported <- rapm$exported
  rapm_age <- as.numeric(difftime(Sys.time(), rapm_exported, units = "days"))
  data <- list(
    updated = fmt_aedt(Sys.time()), updated_iso = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    season_label = CFG$season_label, sims = sim$n_sims,
    rapm_through = fmt_date(rapm_exported), rapm_age_days = round(rapm_age, 1),
    rapm_stale = rapm_age > CFG$rapm_stale_days, warnings = as.list(RUN$warnings),
    games_left = nrow(sim$games), games_played = sum(teams$g) / 2,
    teams = teams_out, seeds = seeds, trend = trend, equation = equation, players = players_out,
    validation = val
  )

  site <- CFG$paths$site_dir
  dir.create(site, showWarnings = FALSE)
  for (f in c("index.html", "styles.css", "app.js")) file.copy(file.path(SITE_SRC, f), file.path(site, f), overwrite = TRUE)
  file.create(file.path(site, ".nojekyll"))
  writeLines(paste0("window.DATA = ", toJSON(data, dataframe = "rows", auto_unbox = TRUE, na = "null", digits = NA, null = "null"), ";"),
             file.path(site, "data.js"), useBytes = TRUE)
  log_msg(sprintf("Dashboard: wrote %s/ (%d teams, %d players, %d trend days)", site, nrow(teams_out), nrow(pl),
                  uniqueN(snaps$date)))
  invisible(data)
}
