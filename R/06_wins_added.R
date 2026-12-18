# 06_wins_added.R: player wins added (offence and defence), and the team equation.
#
#   points added = (rating - baseline) x possessions / 100      (offence and defence separately)
#   wins added   = points added / points-per-win                 (points per win fitted in the backtest)
# baseline = replacement level (measured: possession-weighted rating of this season's
# low-minute players, < 400 possessions) or 0 (an average player).
#
# Possessions: to date = the player's on-court possessions for this team (box scores);
# rest of season = Σ over remaining games of his expected share (role x availability that
# day) x league pace. Ratings are the model's player ratings (OpenRAPM, season-blended).
#
# The team equation adds up exactly, for each time frame:
#   baseline team + Σ players + "team & other" = wins (actual so far / projected rest / full)
# where "team & other" is everything players' ratings don't explain: what the team's
# results show beyond its players (coaching, fit, depth, luck), plus players no longer on
# the roster.

run_wins_added <- function(fetched, rapm, players, teams, sim) {
  pr <- load_params(); ppw <- pr$points_per_win
  cur <- rapm$rapm_current
  rep <- cur[poss < 400, .(off = weighted.mean(off, poss), def = weighted.mean(def, poss))]
  pace <- mean(fetched$team_games$poss_est)

  rest_poss <- sim$player_dates[, .(poss_rest = sum(share) * pace), by = .(tm, espn_id)]
  p <- merge(players[, .(tm, espn_id, player_id, player, pos_group, off, def, total, role, mpg, gp,
                         poss_todate = fifelse(is.na(poss_played), 0, poss_played),
                         status, avail_from, injury, rating_basis)],
             rest_poss, by = c("tm", "espn_id"), all.x = TRUE)
  p[is.na(poss_rest), poss_rest := 0]
  for (fr in c("todate", "rest")) {
    poss <- p[[paste0("poss_", fr)]]
    p[, paste0("wo_", fr, "_avg") := off * poss / 100 / ppw]
    p[, paste0("wd_", fr, "_avg") := def * poss / 100 / ppw]
    p[, paste0("wo_", fr, "_rep") := (off - rep$off) * poss / 100 / ppw]
    p[, paste0("wd_", fr, "_rep") := (def - rep$def) * poss / 100 / ppw]
  }
  for (b in c("avg", "rep")) for (s in c("wo", "wd"))
    p[, paste0(s, "_full_", b) := get(paste0(s, "_todate_", b)) + get(paste0(s, "_rest_", b))]

  # team equation per frame and baseline
  tp <- fetched$team_games[, .(poss_todate = sum(poss_est)), by = tm]
  pj <- sim$proj[, .(tm, w, remaining, proj_w)]
  eq <- merge(merge(pj, tp, by = "tm"), teams[, .(tm, g)], by = "tm")
  eq[, poss_rest := remaining * pace]
  rep_net <- rep$off + rep$def
  rows <- list()
  for (fr in c("todate", "rest", "full")) for (b in c("avg", "rep")) {
    target <- switch(fr, todate = eq$w, rest = eq$proj_w - eq$w, full = eq$proj_w)
    games  <- switch(fr, todate = eq$g, rest = eq$remaining, full = eq$g + eq$remaining)
    poss   <- switch(fr, todate = eq$poss_todate, rest = eq$poss_rest, full = eq$poss_todate + eq$poss_rest)
    base <- games / 2 + if (b == "rep") rep_net * 5 * poss / 100 / ppw else 0
    sp <- p[, .(s = sum(get(paste0("wo_", fr, "_", b)) + get(paste0("wd_", fr, "_", b)))), by = tm]
    sp <- sp$s[match(eq$tm, sp$tm)]
    rows[[length(rows) + 1]] <- data.table(tm = eq$tm, frame = fr, base_type = b, base = base,
                                           players = sp, other = target - base - sp, target = target)
  }
  equation <- rbindlist(rows)
  log_msg(sprintf("Wins added: replacement level off %+.2f def %+.2f (per 100) | %.1f points per win | top: %s",
                  rep$off, rep$def, ppw,
                  p[order(-(wo_full_rep + wd_full_rep))][1:3, paste(sprintf("%s %.1f", player, wo_full_rep + wd_full_rep), collapse = ", ")]))
  out <- list(players = p, equation = equation, replacement = rep, ppw = ppw)
  save_rds(out, "wins_added")
  invisible(out)
}
