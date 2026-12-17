# backtest/run_backtest.R: rebuild the model at past cutoffs, fit its parameters, and
# score it honestly against simple baselines.          Rscript backtest/run_backtest.R
#
# For each past season S (2015-16 ... 2025-26, minus the two COVID seasons) and each
# cutoff (15 Nov, 15 Dec, 15 Jan) we rebuild exactly what the model would have known:
#   - rosters and per-game roles from box scores played before the cutoff
#   - player ratings from the PREVIOUS season's OpenRAPM (season S's own ratings would
#     leak the future; this is the honest substitute; see the caveat in the report)
#   - results ratings from games played before the cutoff
# then predict every remaining game. Coefficients are fitted on all seasons for the
# production parameters, and leave-one-season-out (LOSO) for the reported accuracy.
#
# Writes backtest/params.json and backtest/results/*.csv

source("R/utils.R")
source("R/01_fetch_data.R")
source("R/03_player_model.R")
source("R/04_team_model.R")

SEASONS  <- unlist(CFG$backtest_seasons)
CUTOFFS  <- c(nov = "11-15", dec = "12-15", jan = "01-15")
PENALTY_GRID <- c(4, 8, 12, 16, 24, 32, 48)
RECENT_HCA_SEASONS <- tail(SEASONS, 3)
OUT_DIR <- "backtest/results"; dir.create(OUT_DIR, showWarnings = FALSE)
rh <- load_rds("rapm_history")

cutoff_date <- function(S, md) as.Date(sprintf("%d-%s", if (substr(md, 1, 2) %in% c("10", "11", "12")) S - 1 else S, md))

# ---------------------------------------------------------- one season -------
build_season <- function(S, leak = FALSE) {
  hdir <- file.path(CFG$paths$cache_dir, "history", S)
  games <- add_rest(readRDS(file.path(hdir, "games.rds")))
  parts <- lapply(list.files(file.path(hdir, "box"), full.names = TRUE), readRDS)
  pg <- rbindlist(lapply(parts, `[[`, "players"), fill = TRUE)
  tg <- rbindlist(lapply(parts, `[[`, "team"), fill = TRUE)
  if (!"dnp_reason" %in% names(pg)) pg[, dnp_reason := NA_character_]
  # ESPN's 2017-18 box scores carry broken turnover counts (median ~1 a game); when a
  # season's turnovers are clearly broken, use a league-typical 14.5 a game for pace
  if (median(tg$tov, na.rm = TRUE) < 8) tg[, poss_est := fga + 0.44 * fta - oreb + 14.5]
  pace <- mean(tg$poss_est, na.rm = TRUE)

  # identity: ESPN player -> OpenRAPM id, using season S names + team (identity only, no ratings)
  pl <- unique(pg[, .(espn_id, player, tm)], by = "espn_id")[, key := norm_name(player)]
  cand <- unique(rh[season %in% c(S, S - 1), .(player_id, player, team)], by = "player_id")[, key := norm_name(player)]
  m <- merge(pl, cand[, .(key, player_id, rteam = team)], by = "key", all.x = TRUE, allow.cartesian = TRUE)
  m[, n := .N, by = espn_id]
  m <- unique(m[n == 1 | mapply(grepl, tm, rteam)], by = "espn_id")[, .(espn_id, player_id)]

  # prior ratings: season S-1, else S-2 decayed; else the S-1 fringe level
  # leak = TRUE (diagnostic only, never used for params): season S's own full-season
  # ratings, an upper bound on what current-season RAPM can add
  rs <- if (leak) S else S - 1
  p1 <- rh[season == rs, .(player_id, off, def)]
  p2 <- rh[season == rs - 1 & !player_id %in% p1$player_id, .(player_id, off = 0.85 * off, def = 0.85 * def)]
  prior <- rbind(p1, p2)
  fr <- rh[season == S - 1 & poss < 400, .(off = weighted.mean(off, poss), def = weighted.mean(def, poss))]

  final <- compute_standings(games)[, .(tm, final_w = w, final_g = g)]

  rows <- list(); teams <- list()
  for (cn in names(CUTOFFS)) {
    C <- cutoff_date(S, CUTOFFS[[cn]])
    done <- games[completed == TRUE & date < C]
    fut  <- games[completed == TRUE & date >= C & counts_in_standings == TRUE]
    pgC <- merge(pg, done[, .(game_id, date)], by = "game_id")
    tgC <- tg[game_id %in% done$game_id]
    # roster at the cutoff: each player's latest team, if listed in the last 21 days
    last <- pgC[order(date)][, .SD[.N], by = espn_id][date >= C - 21, .(espn_id, player, tm)]
    roles <- build_roles(pgC[, !"date"], tgC, done, last)
    r <- merge(last, roles[, .(espn_id, role_now, n_avail)], by = "espn_id", all.x = TRUE)
    r[is.na(n_avail), `:=`(role_now = 0, n_avail = 0)]
    r[is.na(role_now), role_now := 0]
    r[, role := fifelse(n_avail >= CFG$min_games_for_role, role_now, role_now * n_avail / CFG$min_games_for_role)]
    r <- merge(r, m, by = "espn_id", all.x = TRUE)
    r <- merge(r, prior, by = "player_id", all.x = TRUE)
    r[is.na(off), `:=`(off = fr$off, def = fr$def)]
    r[, share := normalise_shares(role), by = tm]
    rapm <- rapm_team(r[, .(tm, share, off, def)], pace)

    st <- compute_standings(done)[, .(tm, w_c = w, g_c = g, pd_c = pt_diff)]
    f <- fut[, .(game_id, date, home, away, home_flag, b2b_diff, rested_diff, margin = home_pts - away_pts)]
    f <- merge(f, rapm[, .(home = tm, rapm_net_h = rapm_net)], by = "home")
    f <- merge(f, rapm[, .(away = tm, rapm_net_a = rapm_net)], by = "away")
    for (pen in PENALTY_GRID) {
      rr <- results_ratings(done, pen)
      f[, (paste0("dres_", pen)) := rr$res_net[match(home, rr$tm)] - rr$res_net[match(away, rr$tm)]]
    }
    f[, `:=`(season = S, cutoff = cn, d_rapm = rapm_net_h - rapm_net_a,
             n_games = (st$g_c[match(home, st$tm)] + st$g_c[match(away, st$tm)]) / 2)]
    rows[[cn]] <- f
    teams[[cn]] <- merge(merge(st, final, by = "tm"), rapm[, .(tm, rapm_net)], by = "tm")[, `:=`(season = S, cutoff = cn)]
  }
  log_msg(sprintf("Backtest season %d: %d future-game rows, pace %.1f, %d/%d players linked",
                  S, sum(sapply(rows, nrow)), pace, sum(!is.na(m$player_id)), nrow(m)))
  list(games = rbindlist(rows), teams = rbindlist(teams), final_st = compute_standings(games)[, season := S])
}

# ----------------------------------------------------------------- fit -------
fit_margin_model <- function(d, pen, use = c("both", "rapm", "res")) {
  use <- match.arg(use)
  d <- copy(d); d[, dres := get(paste0("dres_", pen))]
  d[, recent := as.integer(season %in% RECENT_HCA_SEASONS)]
  rhs <- c("home_flag", "home_flag:recent", "b2b_diff", "rested_diff")
  if (use != "res")  rhs <- c(rhs, "d_rapm:cutoff")
  if (use != "rapm") rhs <- c(rhs, "dres:cutoff")
  lm(as.formula(paste("margin ~ 0 +", paste(rhs, collapse = " + "))), data = d)
}

predict_margin <- function(fit, d, pen) {
  d <- copy(d); d[, dres := get(paste0("dres_", pen))]
  d[, recent := as.integer(season %in% RECENT_HCA_SEASONS)]
  predict(fit, newdata = d)
}

# ------------------------------------------------------------------ run ------
main <- function(leak = FALSE) {
  B <- lapply(SEASONS, build_season, leak = leak)
  G  <- rbindlist(lapply(B, `[[`, "games"));  G[, cutoff := factor(cutoff, levels = names(CUTOFFS))]
  TM <- rbindlist(lapply(B, `[[`, "teams"))
  FS <- rbindlist(lapply(B, `[[`, "final_st"))

  # 1. ridge penalty for the results side: lowest LOSO margin error (all cutoffs)
  loso <- function(pen, use = "both") {
    rbindlist(lapply(SEASONS, function(S) {
      fit <- fit_margin_model(G[season != S], pen, use)
      d <- G[season == S]
      data.table(game_id = d$game_id, season = S, cutoff = d$cutoff, pred = predict_margin(fit, d, pen),
                 sigma = summary(fit)$sigma)
    }))
  }
  pen_scores <- rbindlist(lapply(PENALTY_GRID, function(pen) {
    p <- loso(pen); data.table(penalty = pen, rmse = sqrt(mean((G$margin - p$pred)^2)))
  }))
  best_pen <- pen_scores[which.min(rmse), penalty]
  log_msg(sprintf("Ridge penalty for results side: %s (LOSO margin RMSE by penalty: %s)", best_pen,
                  paste(sprintf("%d=%.3f", pen_scores$penalty, pen_scores$rmse), collapse = ", ")))

  # 2. production fit on all seasons
  fit <- fit_margin_model(G, best_pen)
  cf <- coef(fit); sigma <- summary(fit)$sigma
  by_cut <- data.table(cutoff = names(CUTOFFS),
                       n_games = G[, .(n = median(n_games)), by = cutoff][match(names(CUTOFFS), cutoff), n],
                       a = cf[paste0("cutoff", names(CUTOFFS), ":d_rapm")],
                       b = cf[paste0("cutoff", names(CUTOFFS), ":dres")])
  if (anyNA(by_cut$a)) by_cut[, a := cf[paste0("d_rapm:cutoff", names(CUTOFFS))]]
  if (anyNA(by_cut$b)) by_cut[, b := cf[paste0("dres:cutoff", names(CUTOFFS))]]
  hca_old <- cf[["home_flag"]]; hca_recent <- hca_old + cf[["home_flag:recent"]]

  # 3. LOSO predictions for honest scoring: full model and two one-sided variants
  P_full <- loso(best_pen, "both"); P_rapm <- loso(best_pen, "rapm"); P_res <- loso(best_pen, "res")
  E <- G[, .(game_id, season, cutoff, home, away, margin)]
  E[, `:=`(m_full = P_full$pred, s_full = P_full$sigma, m_rapm = P_rapm$pred, s_rapm = P_rapm$sigma,
           m_res = P_res$pred, s_res = P_res$sigma)]
  E[, `:=`(p_full = pnorm(m_full / s_full), p_rapm = pnorm(m_rapm / s_rapm), p_res = pnorm(m_res / s_res),
           home_win = as.integer(margin > 0))]

  # 4. team strength uncertainty (tau): spread of each team's average rest-of-season miss beyond game noise
  long <- rbind(E[, .(season, cutoff, tm = home, resid = margin - m_full)], E[, .(season, cutoff, tm = away, resid = -(margin - m_full))])
  tau <- long[, .(mr = mean(resid), n = .N), by = .(season, cutoff, tm)][, .(tau = sqrt(max(0, var(mr) - mean(sigma^2 / n)))), by = cutoff]

  # 5. final-win projections vs baselines
  exp_w <- function(pcol) rbind(E[, .(season, cutoff, tm = home, p = get(pcol))], E[, .(season, cutoff, tm = away, p = 1 - get(pcol))])[
    , .(ew = sum(p)), by = .(season, cutoff, tm)]
  W <- copy(TM)
  for (v in c("full", "rapm", "res")) W <- merge(W, setnames(exp_w(paste0("p_", v)), "ew", paste0("ew_", v)), by = c("season", "cutoff", "tm"))
  W[, `:=`(proj_full = w_c + ew_full, proj_rapm = w_c + ew_rapm, proj_res = w_c + ew_res,
           proj_winpct = w_c + (final_g - g_c) * w_c / pmax(g_c, 1),
           proj_500 = w_c + (final_g - g_c) / 2)]
  score <- W[, lapply(.SD, function(p) mean(abs(p - final_w))), by = cutoff,
             .SDcols = c("proj_full", "proj_rapm", "proj_res", "proj_winpct", "proj_500")]
  score_rmse <- W[, lapply(.SD, function(p) sqrt(mean((p - final_w)^2))), by = cutoff,
                  .SDcols = c("proj_full", "proj_rapm", "proj_res", "proj_winpct", "proj_500")]
  game_scores <- E[, .(brier_full = mean((p_full - home_win)^2), brier_rapm = mean((p_rapm - home_win)^2),
                       brier_res = mean((p_res - home_win)^2), brier_coin = 0.25,
                       logloss_full = -mean(home_win * log(p_full) + (1 - home_win) * log(1 - p_full)),
                       accuracy_full = mean((p_full > 0.5) == home_win), n_games = .N), by = cutoff]
  calib <- E[, .(pred = mean(p_full), actual = mean(home_win), n = .N), by = .(bin = cut(p_full, seq(0, 1, 0.1)))][order(bin)]

  # 6. points per win (final standings, all backtest seasons)
  FS[, pd_pg := pt_diff / g]
  beta <- coef(lm(I(w - g / 2) ~ 0 + I(pd_pg * g / 82), data = FS))[[1]]   # wins above .500 per point/game over 82 games
  ppw <- 82 / beta

  params <- list(
    fitted_at = format(Sys.time(), "%Y-%m-%d %H:%M"), seasons = SEASONS,
    ridge_penalty = best_pen, by_cutoff = by_cut[, .(cutoff, n_games, a, b)],
    hca = hca_recent, hca_all_seasons_older = hca_old, b2b = cf[["b2b_diff"]], rested = cf[["rested_diff"]],
    sigma = sigma, tau = tau[match(names(CUTOFFS), cutoff), .(cutoff, tau)], points_per_win = ppw,
    prior_k_possessions = CFG$prior_k_possessions,
    note = "a and b were fitted with previous-season RAPM as the player input (no leakage); production uses current-season-weighted RAPM."
  )
  if (leak) { cat("\n*** LEAKY DIAGNOSTIC RUN: nothing written ***\n") } else {
  write_json(params, PARAMS_FILE, auto_unbox = TRUE, pretty = TRUE, digits = 6)
  fwrite(W, file.path(OUT_DIR, "team_projections.csv")); fwrite(score, file.path(OUT_DIR, "mae_by_cutoff.csv"))
  fwrite(score_rmse, file.path(OUT_DIR, "rmse_by_cutoff.csv")); fwrite(game_scores, file.path(OUT_DIR, "game_scores.csv"))
  fwrite(calib, file.path(OUT_DIR, "calibration.csv")); fwrite(pen_scores, file.path(OUT_DIR, "ridge_penalty.csv"))
  saveRDS(list(G = G, E = E, W = W), file.path(OUT_DIR, "backtest_detail.rds"))
  }

  cat("\n=== FITTED PARAMETERS (all seasons) ===\n"); print(by_cut)
  cat(sprintf("HCA recent (%s): %+.2f pts | older seasons: %+.2f | back-to-back: %+.2f | 3+ days rest: %+.2f | sigma: %.2f | points/win: %.1f\n",
              paste(RECENT_HCA_SEASONS, collapse = ","), hca_recent, hca_old, cf[["b2b_diff"]], cf[["rested_diff"]], sigma, ppw))
  cat("Team-strength uncertainty (tau, pts/game):\n"); print(tau)
  cat("\n=== FINAL-WINS ERROR (mean absolute error, wins; leave-one-season-out) ===\n"); print(score, digits = 3)
  cat("\n=== RMSE ===\n"); print(score_rmse, digits = 3)
  cat("\n=== SINGLE GAMES ===\n"); print(game_scores, digits = 3)
  cat("\n=== CALIBRATION (full model) ===\n"); print(calib, digits = 3)
  invisible(params)
}

if (sys.nframe() == 0) main(leak = "--leak" %in% commandArgs(trailingOnly = TRUE))
