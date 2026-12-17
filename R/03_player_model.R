# 03_player_model.R: player ratings, per-game role share, availability, expected shares.
# All ratings are points per 100 possessions vs an average player; offence and defence separate.
#
# 1. Rating  : this season's OpenRAPM, pulled lightly toward last season's
#              r = (p_now * R_now + k * R_prev) / (p_now + k),  k = 800 possessions
#              Rookies: this season's value as-is (no penalty); under 250 possessions it is
#              scaled toward 0 (= league average): r = R_now * p_now / 250.
# 2. Role    : share of the game he plays WHEN AVAILABLE, from box scores, weighted by
#              each game's possessions (pace) and recency. Injury absences don't count;
#              a coach's-decision DNP counts as an available game with 0 minutes.
# 3. Availability: ESPN injury report + data/overrides.csv.
# 4. Expected share for a game = role x availability, rescaled so the team sums to 5.

ATHLETE_STATS <- "https://site.web.api.espn.com/apis/common/v3/sports/basketball/nba/athletes/%s/stats"
ROLE_HALF_LIFE_GAMES <- 20   # recent games count more: a game 20 team-games ago has half the weight
ROLE_PRIOR_GAMES     <- CFG$min_games_for_role   # games of "prior" when blending low-sample roles
OUT_NO_DATE_DAYS     <- 14   # an "Out" with no return date is assumed out 2 more weeks

# ------------------------------------------------------------------ ratings ---
build_ratings <- function(rapm_cur, rapm_hist, id_map, rosters, k = CFG$prior_k_possessions) {
  S <- CFG$season
  # everyone on a current roster, plus anyone rated this season
  ids <- unique(c(id_map[espn_id %in% rosters$espn_id & !is.na(player_id), player_id], rapm_cur$player_id))
  out <- data.table(player_id = ids)
  out <- merge(out, rapm_cur[, .(player_id, rapm_player = player, off_now = off, def_now = def,
                                 poss_now = poss, se_now = se)], by = "player_id", all.x = TRUE)

  # prior = most recent earlier season within 3 years, decayed 15% per extra year of gap
  h <- rapm_hist[season >= S - 3][order(player_id, -season)][, .SD[1], by = player_id]
  h[, decay := 0.85^(S - 1 - season)]
  out <- merge(out, h[, .(player_id, prior_season = season, off_prev = off * decay, def_prev = def * decay,
                          poss_prev = poss)], by = "player_id", all.x = TRUE)
  out[, rookie := !player_id %in% rapm_hist$player_id]

  # fringe level: what low-minute players rate on average (used only when we know nothing)
  fr <- rapm_cur[poss < 400, .(off = weighted.mean(off, poss), def = weighted.mean(def, poss))]
  out[, `:=`(has_now = !is.na(off_now), has_prev = !is.na(off_prev))]
  out[, rating_basis := fcase(
    has_now & has_prev, "this season + last",
    has_now & rookie,   "this season (rookie)",
    has_now,            "this season",
    has_prev,           "last season only",
    default =           "no rating: fringe level")]
  out[, w_now := fcase(has_now & has_prev, poss_now / (poss_now + k),
                       has_now,            1,
                       default =           0)]
  rookie_scale <- function(x, p) x * pmin(1, p / CFG$rookie_shrink_possessions)
  out[, off := fcase(has_now & has_prev, w_now * off_now + (1 - w_now) * off_prev,
                     has_now & rookie,   rookie_scale(off_now, poss_now),
                     has_now,            off_now,
                     has_prev,           off_prev,
                     default =           fr$off)]
  out[, def := fcase(has_now & has_prev, w_now * def_now + (1 - w_now) * def_prev,
                     has_now & rookie,   rookie_scale(def_now, poss_now),
                     has_now,            def_now,
                     has_prev,           def_prev,
                     default =           fr$def)]
  out[, total := off + def]
  attr(out, "fringe") <- fr
  out
}

# ------------------------------------------------------- prior-season minutes ---
# Only needed for players with few games this season (injured, just signed).
fetch_prior_minutes <- function(espn_ids) {
  prev_year <- CFG$season - 1                # ESPN labels 2025-26 as 2026
  rbindlist(lapply(espn_ids, function(id) {
    res <- tryCatch(fetch_cached(sprintf(ATHLETE_STATS, id), sprintf("espn/athlete/%s.json", id),
                                 "Player history", max_age_hours = 24 * 7), error = function(e) NULL)
    if (is.null(res)) return(NULL)
    cat_avg <- Filter(function(c) identical(c$name, "averages"), res$data$categories)
    if (!length(cat_avg)) return(NULL)
    nm <- unlist(cat_avg[[1]]$names)
    rows <- Filter(function(s) identical(as.integer(s$season$year), as.integer(prev_year)), cat_avg[[1]]$statistics)
    if (!length(rows)) return(NULL)
    tot <- Filter(function(s) grepl("Totals", s$teamSlug %||% ""), rows)   # traded: use the season total row
    r <- if (length(tot)) tot[[1]] else rows[[length(rows)]]
    v <- unlist(r$stats)
    data.table(espn_id = id, prev_gp = num(v[match("gamesPlayed", nm)]), prev_mpg = num(v[match("avgMinutes", nm)]))
  }))
}

# --------------------------------------------------------------- role share ---
build_roles <- function(player_games, team_games, games, rosters) {
  pg <- merge(player_games, team_games[, .(game_id, tm, poss_est, team_min)], by = c("game_id", "tm"))
  pg <- merge(pg, games[, .(game_id, date)], by = "game_id")
  pg[, coach_dnp := min == 0 & !is.na(dnp_reason) & grepl("COACH", dnp_reason, ignore.case = TRUE)]
  pg[, available := min > 0 | coach_dnp]              # injury/illness/personal absences are excluded
  pg[, share_g := pmin(1, min / (team_min / 5))]       # share of the game on court (OT-safe)

  # recency: games ago in the team's own sequence
  tg_order <- unique(pg[, .(tm, game_id, date)])[order(tm, date)][, idx := seq_len(.N), by = tm]
  tg_order[, games_ago := max(idx) - idx, by = tm]
  pg <- merge(pg, tg_order[, .(tm, game_id, games_ago)], by = c("tm", "game_id"))
  pg[, w := 0.5^(games_ago / ROLE_HALF_LIFE_GAMES) * poss_est]

  av <- pg[available == TRUE]
  av <- merge(av, rosters[, .(espn_id, cur_tm = tm)], by = "espn_id", all.x = TRUE)
  av[, n_cur := sum(tm == cur_tm, na.rm = TRUE), by = espn_id]
  use <- av[(n_cur >= ROLE_PRIOR_GAMES & tm == cur_tm) | n_cur < ROLE_PRIOR_GAMES]   # traded: new team once 5+ games

  roles <- use[, .(role_now = sum(w * share_g) / sum(w), n_avail = .N), by = espn_id]
  played <- pg[min > 0, .(gp = .N, mpg = mean(min), poss_played = sum(share_g * poss_est)), by = espn_id]
  dnps <- pg[, .(coach_dnp = sum(coach_dnp), injury_dnp = sum(min == 0 & !coach_dnp & dnp)), by = espn_id]
  Reduce(function(a, b) merge(a, b, by = "espn_id", all = TRUE), list(roles, played, dnps))
}

finalise_roles <- function(roles, rosters) {
  r <- merge(rosters[, .(espn_id, player, tm, pos, pos_group)], roles, by = "espn_id", all.x = TRUE)
  for (v in c("n_avail", "gp", "coach_dnp", "injury_dnp")) set(r, which(is.na(r[[v]])), v, 0L)
  need_prior <- r[n_avail < ROLE_PRIOR_GAMES, espn_id]
  log_msg(sprintf("Role: %d roster players with < %d available games; fetching last season's minutes", length(need_prior), ROLE_PRIOR_GAMES))
  pm <- fetch_prior_minutes(need_prior)
  r <- merge(r, pm, by = "espn_id", all.x = TRUE)
  r[, role_prior := fifelse(!is.na(prev_mpg) & prev_gp >= 10, pmin(prev_mpg / 48, 0.95), NA_real_)]
  r[, role := fcase(
    n_avail >= ROLE_PRIOR_GAMES,                     role_now,
    n_avail > 0 & !is.na(role_prior),                (n_avail * role_now + ROLE_PRIOR_GAMES * role_prior) / (n_avail + ROLE_PRIOR_GAMES),
    n_avail > 0,                                     role_now * n_avail / ROLE_PRIOR_GAMES,   # few games, no history: shrink toward 0
    !is.na(role_prior),                              role_prior,
    default =                                        0)]
  r[, role_basis := fcase(n_avail >= ROLE_PRIOR_GAMES, "this season",
                          n_avail > 0 & !is.na(role_prior), "this season + last",
                          n_avail > 0, "few games",
                          !is.na(role_prior), "last season", default = "none yet")]
  r
}

# ------------------------------------------------------------- availability ---
# Returns one row per roster player: from which date he is fully available, and the
# availability for the very next game (day-to-day players are 50/50 for one game).
build_availability <- function(rosters, injuries, today = today_us()) {
  a <- merge(rosters[, .(espn_id, player, tm)],
             injuries[, .(espn_id, status, return_date, out_for_season, injury, comment, updated)],
             by = "espn_id", all.x = TRUE)
  season_end <- as.Date(sprintf("%d-04-30", CFG$season))
  a[, source := fifelse(is.na(status), "none", "ESPN")]
  a[, status := fcase(is.na(status), "Available",
                      out_for_season == TRUE, "Out for season",
                      status == "Out", "Out",
                      grepl("Day", status), "Day-to-day",
                      default = status)]
  a[, avail_from := fcase(status == "Out for season", season_end + 1,
                          status == "Out" & !is.na(return_date), return_date,
                          status == "Out", today + OUT_NO_DATE_DAYS,
                          default = today)]
  a[, next_game_avail := fcase(status %in% c("Out", "Out for season"), 0, status == "Day-to-day", 0.5, default = 1)]

  # your manual overrides win. data/overrides.csv columns: player, status, return_date, note
  #   status: available | out | out_season | dtd     return_date: YYYY-MM-DD (for out)
  of <- CFG$paths$overrides
  if (file.exists(of)) {
    ov <- fread(of, colClasses = "character")
    if (nrow(ov)) {
      ov[, return_date := as.Date(return_date)]
      for (i in seq_len(nrow(ov))) {
        hit <- a[norm_name(player) == norm_name(ov$player[i])]
        if (!nrow(hit)) { log_msg("override not matched: ", ov$player[i], level = "WARN"); next }
        st <- tolower(ov$status[i])
        a[espn_id %in% hit$espn_id, `:=`(
          source = "override",
          status = fcase(st == "available", "Available", st %in% c("out_season", "out for season"), "Out for season",
                         st == "out", "Out", default = "Day-to-day"),
          avail_from = fcase(st == "available", today, st %in% c("out_season", "out for season"), season_end + 1,
                             st == "out", fifelse(is.na(ov$return_date[i]), today + OUT_NO_DATE_DAYS, ov$return_date[i]),
                             default = today),
          next_game_avail = fcase(st == "available", 1, st %in% c("out", "out_season", "out for season"), 0, default = 0.5))]
      }
    }
  }
  a
}

# availability of each player for a game on `game_date` (is_next: the team's next game)
avail_on <- function(av, game_date, is_next) {
  fifelse(game_date < av$avail_from, 0, fifelse(is_next, av$next_game_avail, 1))
}

# ---------------------------------------------------------- expected shares ---
# share_i = role_i x availability_i, rescaled to sum to 5, nobody above `cap`
normalise_shares <- function(x, total = 5, cap = CFG$max_on_court_share) {
  x[is.na(x)] <- 0
  if (sum(x) <= 0) return(x)
  for (it in 1:20) {
    free <- x < cap - 1e-9
    room <- total - sum(x[!free])
    if (sum(x[free]) <= 0) break
    x[free] <- x[free] * room / sum(x[free])
    if (all(x <= cap + 1e-9)) break
    x <- pmin(x, cap)
  }
  x
}

# --------------------------------------------------------------------- run ----
run_player_model <- function(fetched, rapm) {
  roles <- build_roles(fetched$player_games, fetched$team_games, fetched$games, fetched$rosters)
  roles <- finalise_roles(roles, fetched$rosters)
  rat   <- build_ratings(rapm$rapm_current, rapm$rapm_history, rapm$id_map, fetched$rosters)
  av    <- build_availability(fetched$rosters, fetched$injuries)

  pm <- merge(roles, rapm$id_map[, .(espn_id, player_id)], by = "espn_id", all.x = TRUE)
  pm <- merge(pm, rat, by = "player_id", all.x = TRUE)
  fr <- attr(rat, "fringe")
  pm[is.na(off), `:=`(off = fr$off, def = fr$def, total = fr$off + fr$def, rating_basis = "no rating: fringe level", w_now = 0)]
  pm <- merge(pm, av[, .(espn_id, status, avail_from, next_game_avail, injury, comment, source)], by = "espn_id", all.x = TRUE)

  # expected share in each team's NEXT game (display + sanity check; Stage 4 does every game)
  nxt <- fetched$games[completed == FALSE][order(date)]
  nxt <- rbind(nxt[, .(tm = home, date)], nxt[, .(tm = away, date)])[, .(next_date = min(date)), by = tm]
  pm <- merge(pm, nxt, by = "tm", all.x = TRUE)
  pm[, avail_next := fifelse(next_date < avail_from, 0, next_game_avail)]
  pm[, exp_share_next := normalise_shares(role * avail_next), by = tm]

  log_msg(sprintf("Player model: %d roster players | fringe level off %+.2f def %+.2f | rating basis: %s",
                  nrow(pm), fr$off, fr$def, paste(names(table(pm$rating_basis)), table(pm$rating_basis), collapse = ", ")))
  save_rds(pm, "player_model")
  invisible(pm)
}
