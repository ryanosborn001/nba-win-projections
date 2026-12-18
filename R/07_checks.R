# 07_checks.R: checks before anything is published. If any check fails the run stops,
# docs/ is not rebuilt, and yesterday's site stays up.

run_checks <- function(fetched, players, teams, sim, wa) {
  fails <- character()
  check <- function(ok, msg) if (!isTRUE(ok)) fails <<- c(fails, msg)
  st <- fetched$standings

  # 30 teams everywhere
  check(nrow(st) == 30 && setequal(st$tm, TEAMS$tm), "standings do not have exactly the 30 teams")
  check(nrow(teams) == 30, "team ratings do not have 30 teams")
  check(nrow(sim$proj) == 30, "projections do not have 30 teams")

  # W-L matches the results (and ESPN's own standings when we have them)
  recomputed <- compute_standings(fetched$games)
  m <- merge(st[, .(tm, w, l)], recomputed[, .(tm, w2 = w, l2 = l)], by = "tm")
  check(all(m$w == m$w2 & m$l == m$l2), "W-L does not match the game results")
  # ESPN's own standings table can lag a game behind its results feed, so a mismatch is
  # shown as a warning rather than blocking the update
  es <- fetched$espn_standings
  if (!is.null(es) && all(c("tm", "espn_w", "espn_l") %in% names(es))) {
    me <- merge(st[, .(tm, w, l)], es, by = "tm")
    bad <- me[w != espn_w | l != espn_l]
    if (nrow(bad)) warn_stale(sprintf("Records for %s differ from ESPN's standings table (it may not have caught up yet)",
                                      paste(bad$tm, collapse = ", ")))
  }
  check(sum(st$w) == sum(st$l), "total wins and losses are not equal")
  check(all(st$w + st$l <= 82), "a team has more than 82 games")

  # players
  check(!anyDuplicated(players$espn_id), "a player appears on more than one roster")
  check(!anyNA(players$off) && !anyNA(players$def), "a player has no rating")
  check(all(abs(players$off) < 15 & abs(players$def) < 15), "a player rating is out of range (|x| >= 15)")

  # shares add to 5 in every future game (on every team-date)
  td <- sim$team_dates
  check(all(abs(td$share_sum - 5) < 1e-6), "on-court shares do not add to 5 for every future game")

  # probabilities in [0, 1] and consistent
  pcols <- c("p_top6", "p_playin", "p_miss", "p_playoffs", "p_best", "p_seed1")
  pv <- unlist(sim$proj[, ..pcols])
  check(all(pv >= 0 & pv <= 1) && all(sim$games$p_home >= 0 & sim$games$p_home <= 1), "a probability is outside 0-1")
  check(all(abs(sim$proj$p_top6 + sim$proj$p_playin + sim$proj$p_miss - 1) < 1e-9), "top-6 + play-in + miss do not add to 100%")
  check(all(abs(sim$proj[, sum(p_top6), by = conf]$V1 - 6) < 1e-6), "top-6 chances do not add to 6 per conference")
  check(abs(sum(sim$proj$proj_w) - 41 * 30) < 1e-6, "projected wins do not add to 1,230")
  check(all(sim$proj$proj_w >= sim$proj$w & sim$proj$proj_w <= sim$proj$w + sim$proj$remaining), "a projection is outside what is still possible")

  # wins added adds up
  check(all(abs(wa$equation[, base + players + other - target]) < 1e-6), "the wins-added team equation does not add up")

  if (length(fails)) {
    log_msg(sprintf("Checks FAILED (%d): %s", length(fails), paste(fails, collapse = "; ")), level = "ERROR")
    stop(sprintf("Pre-publish checks failed, nothing published: %s", paste(fails, collapse = "; ")), call. = FALSE)
  }
  log_msg("Checks: all passed (30 teams, W-L matches results, no duplicate players, shares add to 5, probabilities valid, wins add up)")
  invisible(TRUE)
}
