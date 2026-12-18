# 05_simulate.R: Monte Carlo of the rest of the regular season, seeding and play-in.
#
# 1. Strength for every team on every future game date: role x availability that day
#    (injured players out until their return date, day-to-day doubts on the next game),
#    rescaled to 5 on-court slots, x player ratings -> RAPM side; plus the results side.
# 2. Each simulated season draws a "true strength" offset for every team (tau, fitted in
#    the backtest), then plays every remaining game: P(home) = Φ(margin / σ_game), where
#    σ_game = sqrt(σ² - 2 τ²) so the total spread matches the fitted game error.
# 3. Seeds 1-15 in each conference with NBA tiebreakers, then the play-in (7v8, 9v10,
#    loser 7/8 v winner 9/10) to get the chance of reaching the playoffs either way.
#
# Tiebreakers (NBA rules, simplified - documented in the README):
#   two teams  : head-to-head, division leader, division record (same division only),
#                conference record, random draw
#   3+ teams   : division leader, head-to-head among all tied, division record (all same
#                division only), conference record, random draw
#   Simplifications: the "record vs playoff teams" and point-differential steps are skipped
#   (they fall to the random draw), and a multi-team tie is ordered in one pass rather than
#   restarting the steps each time one team is separated.

SIM_CHUNK <- 2000

# ------------------------------------------------- strength by game date -----
future_strengths <- function(fetched, players, pace) {
  fut <- fetched$games[completed == FALSE & counts_in_standings == TRUE]
  td <- unique(rbind(fut[, .(tm = home, date)], fut[, .(tm = away, date)]))
  setorder(td, tm, date)
  td[, is_next := seq_len(.N) == 1L, by = tm]
  pl <- players[, .(tm, espn_id, role, off, def, avail_from, next_game_avail)]
  x <- merge(td, pl, by = "tm", allow.cartesian = TRUE)
  x[, av := avail_on(x, date, is_next)]
  x[, share := normalise_shares(role * av), by = .(tm, date)]
  ts <- x[, .(rapm_off = sum(share * off) * pace / 100, rapm_def = sum(share * def) * pace / 100,
              share_sum = sum(share), n_out = sum(role >= 0.25 & av == 0)), by = .(tm, date)]
  ts[, rapm_net := rapm_off + rapm_def]
  list(team_dates = ts, player_dates = x[share > 0, .(tm, date, espn_id, share)])
}

# -------------------------------------------------------- seeding helpers -----
make_context <- function(games, fut) {
  tms <- TEAMS$tm; idx <- function(t) match(t, tms)
  done <- games[completed == TRUE & counts_in_standings == TRUE]
  conf <- TEAMS$conf; div <- TEAMS$div
  H0 <- G0 <- matrix(0, 30, 30)
  hw0 <- done$home_pts > done$away_pts
  wi <- ifelse(hw0, idx(done$home), idx(done$away)); li <- ifelse(hw0, idx(done$away), idx(done$home))
  for (k in seq_along(wi)) { H0[wi[k], li[k]] <- H0[wi[k], li[k]] + 1 }
  G0 <- H0 + t(H0)
  same_conf <- function(h, a) conf[h] == conf[a]
  same_div  <- function(h, a) div[h] == div[a]
  hd <- idx(done$home); ad <- idx(done$away)
  cw0 <- tabulate(wi[same_conf(hd, ad)], 30); dw0 <- tabulate(wi[same_div(hd, ad)], 30)
  hi <- idx(fut$home); ai <- idx(fut$away)
  cg <- tabulate(c(hd[same_conf(hd, ad)], ad[same_conf(hd, ad)], hi[same_conf(hi, ai)], ai[same_conf(hi, ai)]), 30)
  dg <- tabulate(c(hd[same_div(hd, ad)], ad[same_div(hd, ad)], hi[same_div(hi, ai)], ai[same_div(hi, ai)]), 30)
  list(tms = tms, conf = conf, div = div, H0 = H0, G0 = G0, hi = hi, ai = ai,
       is_conf = same_conf(hi, ai), is_div = same_div(hi, ai), cw0 = cw0, dw0 = dw0,
       cgames = pmax(cg, 1), dgames = pmax(dg, 1),
       divs = split(seq_len(30), div), confs = split(seq_len(30), conf))
}

# seeds (1..15 within conference) for one simulated season
seed_one <- function(w, cw, dw, hwcol, ctx) {
  divlead <- NULL
  get_divlead <- function() {
    if (is.null(divlead)) {
      divlead <<- integer(30)
      for (d in ctx$divs) divlead[d[rank_group(d, FALSE)[1]]] <<- 1L
    }
    divlead
  }
  h2h_pct <- function(sub) {
    gi <- which(ctx$hi %in% sub & ctx$ai %in% sub)
    fw <- tabulate(match(ifelse(hwcol[gi], ctx$hi[gi], ctx$ai[gi]), sub), length(sub))
    wins <- rowSums(ctx$H0[sub, sub, drop = FALSE]) + fw
    gp <- rowSums(ctx$G0[sub, sub, drop = FALSE]) + tabulate(match(c(ctx$hi[gi], ctx$ai[gi]), sub), length(sub))
    ifelse(gp > 0, wins / gp, 0.5)
  }
  break_tie <- function(sub, use_dl) {
    h <- h2h_pct(sub)
    dl <- if (use_dl) get_divlead()[sub] else rep(0L, length(sub))
    dp <- if (all(ctx$div[sub] == ctx$div[sub[1]])) dw[sub] / ctx$dgames[sub] else rep(0, length(sub))
    cp <- cw[sub] / ctx$cgames[sub]
    rnd <- runif(length(sub))
    if (length(sub) == 2) order(-h, -dl, -dp, -cp, -rnd) else order(-dl, -h, -dp, -cp, -rnd)
  }
  # order of the teams in grp (indices into grp), best first
  rank_group <- function(grp, use_dl) {
    o <- order(-w[grp]); ww <- w[grp][o]
    r <- rle(ww); ends <- cumsum(r$lengths); starts <- ends - r$lengths + 1
    for (k in which(r$lengths > 1)) {
      pos <- starts[k]:ends[k]
      o[pos] <- o[pos][break_tie(grp[o[pos]], use_dl)]
    }
    o
  }
  seed <- integer(30)
  for (cf in ctx$confs) seed[cf[rank_group(cf, TRUE)]] <- seq_along(cf)
  seed
}

# ---------------------------------------------------------------- run --------
run_simulation <- function(fetched, players, teams, n_sims = CFG$n_sims, today = today_us()) {
  pr <- load_params()
  pace <- mean(fetched$team_games$poss_est)
  fs <- future_strengths(fetched, players, pace)
  bad <- fs$team_dates[abs(share_sum - 5) > 1e-6]
  if (nrow(bad)) stop(sprintf("Shares do not add to 5 for %d team-dates (e.g. %s %s)", nrow(bad), bad$tm[1], bad$date[1]))

  games <- fetched$games
  fut <- add_rest(games)[completed == FALSE & counts_in_standings == TRUE]
  setorder(fut, date, start_utc, game_id)
  td <- fs$team_dates
  fut <- merge(fut, td[, .(home = tm, date, rapm_net_h = rapm_net)], by = c("home", "date"))
  fut <- merge(fut, td[, .(away = tm, date, rapm_net_a = rapm_net)], by = c("away", "date"))
  fut <- merge(fut, teams[, .(home = tm, res_net_h = res_net, g_h = g)], by = "home")
  fut <- merge(fut, teams[, .(away = tm, res_net_a = res_net, g_a = g)], by = "away")
  setorder(fut, date, start_utc, game_id)
  ab <- blend_at(pr, (fut$g_h + fut$g_a) / 2); fut[, `:=`(a = ab$a, b = ab$b)]
  pg <- predict_games(fut, pr); fut[, `:=`(margin = pg$margin, p_home = pg$p_home)]

  tau_tab <- as.data.table(pr$tau)[, n_games := pr$by_cutoff$n_games[match(cutoff, pr$by_cutoff$cutoff)]]
  tau_tm <- approx(tau_tab$n_games, tau_tab$tau, xout = teams$g[match(TEAMS$tm, teams$tm)], rule = 2)$y
  sig_g <- sqrt(pr$sigma^2 - 2 * mean(tau_tm)^2)

  ctx <- make_context(games, fut)
  G <- nrow(fut); hi <- ctx$hi; ai <- ctx$ai
  inc <- function(rows, sel = rep(TRUE, G)) { M <- matrix(0, 30, G); M[cbind(rows[sel], which(sel))] <- 1; M }
  Ah <- inc(hi); Aa <- inc(ai)
  Ahc <- inc(hi, ctx$is_conf); Aac <- inc(ai, ctx$is_conf)
  Ahd <- inc(hi, ctx$is_div);  Aad <- inc(ai, ctx$is_div)
  st <- fetched$standings[match(ctx$tms, tm)]
  w0 <- st$w
  # end-of-season strength for the play-in (healthiest late-season view + the sim's draw)
  last_str <- td[order(date)][, .SD[.N], by = tm][match(ctx$tms, tm)]
  ab_now <- blend_at(pr, teams$g[match(ctx$tms, teams$tm)])
  str_end <- ab_now$a * last_str$rapm_net + ab_now$b * teams$res_net[match(ctx$tms, teams$tm)]

  set.seed(as.integer(today))
  W <- matrix(0L, 30, n_sims); SEED <- matrix(0L, 30, n_sims); PO <- matrix(FALSE, 30, n_sims)
  BEST <- numeric(30); HW_sum <- numeric(G)
  for (c0 in seq(1, n_sims, by = SIM_CHUNK)) {
    ns <- min(SIM_CHUNK, n_sims - c0 + 1); cols <- c0:(c0 + ns - 1)
    D <- matrix(rnorm(30 * ns), 30) * tau_tm
    hw <- matrix(runif(G * ns), G) < pnorm((fut$margin + D[hi, , drop = FALSE] - D[ai, , drop = FALSE]) / sig_g)
    HW_sum <- HW_sum + rowSums(hw)
    hwn <- hw * 1; lwn <- 1 - hwn
    w  <- w0 + Ah %*% hwn + Aa %*% lwn
    cw <- ctx$cw0 + Ahc %*% hwn + Aac %*% lwn
    dw <- ctx$dw0 + Ahd %*% hwn + Aad %*% lwn
    W[, cols] <- w
    for (j in seq_len(ns)) {
      s <- seed_one(w[, j], cw[, j], dw[, j], hw[, j], ctx)
      SEED[, cols[j]] <- s
      mx <- w[, j] == max(w[, j]); BEST[mx] <- BEST[mx] + 1 / sum(mx)
      # play-in in each conference; the higher seed is at home
      po <- s <= 6
      for (cf in ctx$confs) {
        t_ <- cf[order(s[cf])][7:10]
        win <- function(h, a) runif(1) < pnorm((str_end[h] + D[h, j] - str_end[a] - D[a, j] + pr$hca) / sig_g)
        if (win(t_[1], t_[2])) { s7 <- t_[1]; l78 <- t_[2] } else { s7 <- t_[2]; l78 <- t_[1] }
        w910 <- if (win(t_[3], t_[4])) t_[3] else t_[4]
        s8 <- if (win(l78, w910)) l78 else w910
        po[c(s7, s8)] <- TRUE
      }
      PO[, cols[j]] <- po
    }
  }

  q <- function(x, p) apply(x, 1, quantile, p, type = 1)
  proj <- data.table(tm = ctx$tms, conf = ctx$conf, div = ctx$div, w = w0, l = st$l,
                     remaining = 82L - w0 - st$l,
                     proj_w = rowMeans(W), med_w = q(W, 0.5), lo80 = q(W, 0.1), hi80 = q(W, 0.9),
                     p_top6 = rowMeans(SEED <= 6), p_playin = rowMeans(SEED >= 7 & SEED <= 10),
                     p_miss = rowMeans(SEED >= 11), p_playoffs = rowMeans(PO), p_best = BEST / n_sims,
                     p_seed1 = rowMeans(SEED == 1))
  proj[, proj_l := 82 - proj_w]
  seed_grid <- as.data.table(t(sapply(1:30, function(i) tabulate(SEED[i, ], 15) / n_sims)))
  setnames(seed_grid, paste0("seed_", 1:15)); seed_grid[, tm := ctx$tms]
  win_dist <- rbindlist(lapply(1:30, function(i) data.table(tm = ctx$tms[i], wins = as.integer(names(table(W[i, ]))),
                                                            p = as.numeric(table(W[i, ])) / n_sims)))
  fut[, p_home_sim := HW_sum / n_sims]
  out <- list(date = today, n_sims = n_sims, sigma_game = sig_g, tau = setNames(tau_tm, ctx$tms),
              proj = proj, seed_grid = seed_grid, win_dist = win_dist,
              games = fut[, .(game_id, date, home, away, neutral, b2b_h, b2b_a, rapm_net_h, rapm_net_a,
                              res_net_h, res_net_a, margin, p_home, p_home_sim)],
              team_dates = fs$team_dates, player_dates = fs$player_dates)
  save_rds(out, "simulation")

  log_msg(sprintf("Simulation: %d seasons x %d remaining games | game sigma %.2f, team tau %.2f-%.2f",
                  n_sims, G, sig_g, min(tau_tm), max(tau_tm)))
  invisible(out)
}

# daily snapshot for the trend charts (one file per US date; a rerun replaces it).
# Written only after the checks pass.
write_snapshot <- function(sim, teams) {
  dir.create(CFG$paths$snapshot_dir, showWarnings = FALSE, recursive = TRUE)
  snap <- merge(sim$proj, teams[, .(tm, team_off, team_def, team_net)], by = "tm")[, date := sim$date]
  f <- file.path(CFG$paths$snapshot_dir, sprintf("%s.csv", sim$date))
  fwrite(snap, f)
  log_msg("Snapshot: ", f)
}
