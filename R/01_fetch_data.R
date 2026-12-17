# 01_fetch_data.R: schedule & results, box scores, rosters, injuries (ESPN public JSON).
# Every source is cached; if a download fails the last good copy is used and a
# warning is recorded for the dashboard banner.
#
# Outputs (data/cache/*.rds):
#   games        one row per game: date, home/away, scores, status, cup-final flag
#   player_games one row per player per completed game: minutes, starter
#   team_games   one row per team per completed game: possessions estimate, points
#   rosters      current roster: ESPN player id, name, team, position group
#   injuries     current injury report: status, return date

ESPN <- "https://site.api.espn.com/apis/site/v2/sports/basketball/nba"

# ---------------------------------------------------------------- schedule ----
parse_score <- function(s) {
  if (is.null(s)) return(NA_real_)
  if (is.list(s)) return(num(s$value %||% s$displayValue))
  num(s)
}

parse_team_schedule <- function(js) {
  rbindlist(lapply(js$events, function(e) {
    cmp <- e$competitions[[1]]
    tms <- cmp$competitors
    h <- Filter(function(x) x$homeAway == "home", tms)[[1]]
    a <- Filter(function(x) x$homeAway == "away", tms)[[1]]
    notes <- vapply(cmp$notes %||% list(), function(n) n$headline %||% "", "")
    data.table(
      game_id   = e$id,
      start_utc = as.POSIXct(e$date, format = "%Y-%m-%dT%H:%MZ", tz = "UTC"),
      home_espn = h$team$id, away_espn = a$team$id,
      home_pts  = parse_score(h$score), away_pts = parse_score(a$score),
      completed = isTRUE(cmp$status$type$completed),
      status    = cmp$status$type$name %||% NA_character_,
      neutral   = isTRUE(cmp$neutralSite),
      comp_type = cmp$type$abbreviation %||% "STD",
      note      = paste(notes, collapse = "; ")
    )
  }))
}

fetch_schedule <- function(season = CFG$season) {
  log_msg("Schedule & results: 30 team schedules")
  all <- rbindlist(lapply(TEAMS$espn_id, function(id) {
    res <- fetch_cached(sprintf("%s/teams/%s/schedule?season=%d&seasontype=2", ESPN, id, season),
                        sprintf("espn/schedule/%s.json", id), "Schedule & results")
    parse_team_schedule(res$data)
  }))
  games <- unique(all, by = "game_id")
  games[, `:=`(home = espn_to_tm(home_espn), away = espn_to_tm(away_espn))]
  # US Eastern calendar date (for rest days / back-to-backs)
  games[, date := as.Date(format(start_utc, tz = "America/New_York", usetz = FALSE))]
  # NBA Cup final: does not count in the standings but is used as rating evidence
  games[, cup_final := comp_type == "CC" | grepl("Cup Championship", note, ignore.case = TRUE)]
  games[, counts_in_standings := !cup_final]
  games[completed == FALSE, `:=`(home_pts = NA, away_pts = NA)]
  setorder(games, start_utc)
  games[, .(game_id, date, start_utc, home, away, home_pts, away_pts, completed, status,
            neutral, cup_final, counts_in_standings, note)]
}

# --------------------------------------------------------------- box scores ---
# Parsed once per completed game and kept forever in data/cache/box_v2/<id>.rds
# (v2 adds the did-not-play reason: "COACH'S DECISION" vs an injury/illness)
parse_box <- function(js, game_id) {
  bs <- js$boxscore
  pl <- rbindlist(lapply(bs$players, function(tp) {
    tm <- espn_to_tm(tp$team$id)
    st <- tp$statistics[[1]]
    lab <- unlist(st$names %||% st$labels)
    rbindlist(lapply(st$athletes, function(a) {
      s <- unlist(a$stats)
      mins <- if (length(s) && "MIN" %in% lab) num(s[match("MIN", lab)]) else NA_real_
      data.table(game_id = game_id, tm = tm, espn_id = a$athlete$id, player = a$athlete$displayName,
                 starter = isTRUE(a$starter), dnp = isTRUE(a$didNotPlay),
                 dnp_reason = a$reason %||% NA_character_,
                 min = ifelse(is.na(mins), 0, mins))
    }))
  }))
  get_stat <- function(stats, key) {
    v <- Filter(function(x) x$name == key, stats)
    if (!length(v)) return(NA_character_)
    v[[1]]$displayValue
  }
  tg <- rbindlist(lapply(bs$teams, function(t) {
    st <- t$statistics
    fg <- as.numeric(strsplit(get_stat(st, "fieldGoalsMade-fieldGoalsAttempted"), "-")[[1]])
    ft <- as.numeric(strsplit(get_stat(st, "freeThrowsMade-freeThrowsAttempted"), "-")[[1]])
    oreb <- num(get_stat(st, "offensiveRebounds"))
    tov  <- num(get_stat(st, "totalTurnovers")); if (is.na(tov)) tov <- num(get_stat(st, "turnovers"))
    data.table(game_id = game_id, tm = espn_to_tm(t$team$id), fga = fg[2], fta = ft[2], oreb = oreb, tov = tov)
  }))
  tg[, poss_est := fga + 0.44 * fta - oreb + tov]
  mins <- pl[, .(team_min = sum(min)), by = tm]
  tg <- merge(tg, mins, by = "tm", all.x = TRUE)
  list(players = pl, team = tg)
}

fetch_boxscores <- function(games) {
  dir <- file.path(CFG$paths$cache_dir, "box_v2"); dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  done <- games[completed == TRUE, game_id]
  have <- sub("\\.rds$", "", list.files(dir, pattern = "\\.rds$"))
  todo <- setdiff(done, have)
  log_msg(sprintf("Box scores: %d completed games, %d new to download", length(done), length(todo)))
  failed <- 0
  for (i in seq_along(todo)) {
    id <- todo[i]
    ok <- tryCatch({
      js <- http_json(sprintf("%s/summary?event=%s", ESPN, id))
      saveRDS(parse_box(js, id), file.path(dir, paste0(id, ".rds")))
      TRUE
    }, error = function(e) { log_msg(sprintf("box score %s failed: %s", id, conditionMessage(e)), level = "WARN"); FALSE })
    if (!ok) failed <- failed + 1
    if (i %% 50 == 0) log_msg(sprintf("  ...%d/%d", i, length(todo)))
    Sys.sleep(0.25)                                     # be polite
  }
  if (failed > 0) warn_stale(sprintf("%d box score(s) could not be downloaded; playing-time figures may lag by a game", failed))
  parts <- lapply(intersect(done, sub("\\.rds$", "", list.files(dir))), function(id) readRDS(file.path(dir, paste0(id, ".rds"))))
  list(player_games = rbindlist(lapply(parts, `[[`, "players")),
       team_games   = rbindlist(lapply(parts, `[[`, "team")))
}

# ------------------------------------------------------------------ rosters ---
# ESPN mostly labels players just G / F / C, so height splits the broad labels:
# a "G" 6'7"+ plays like a wing; an "F" 6'10"+ plays like a big.
pos_group <- function(p, height_in) {
  p <- toupper(p); h <- height_in
  fcase(p %in% c("C", "F-C", "C-F", "PF"), "Big",
        p %in% c("F", "SF") & !is.na(h) & h >= 82, "Big",
        p %in% c("F", "SF", "G-F", "F-G"), "Wing",
        p %in% c("G", "PG", "SG") & !is.na(h) & h >= 79, "Wing",
        p %in% c("G", "PG", "SG"), "Guard",
        default = NA_character_)
}

fetch_rosters <- function() {
  log_msg("Rosters: 30 teams")
  rbindlist(lapply(TEAMS$espn_id, function(id) {
    res <- fetch_cached(sprintf("%s/teams/%s/roster", ESPN, id), sprintf("espn/roster/%s.json", id), "Rosters")
    rbindlist(lapply(res$data$athletes, function(a) data.table(
      espn_id = a$id, player = a$displayName, tm = espn_to_tm(id),
      pos = a$position$abbreviation %||% NA_character_,
      height_in = num(a$height %||% NA),
      birth = a$dateOfBirth %||% NA_character_,
      exp_years = a$experience$years %||% NA_integer_
    )))
  }))[, pos_group := pos_group(pos, height_in)][]
}

# ----------------------------------------------------------------- injuries ---
fetch_injuries <- function() {
  log_msg("Injuries: ESPN injury report")
  res <- fetch_cached(sprintf("%s/injuries", ESPN), "espn/injuries.json", "Injury report")
  out <- rbindlist(lapply(res$data$injuries, function(t) rbindlist(lapply(t$injuries, function(x) {
    href <- x$athlete$links[[1]]$href %||% ""
    data.table(
      espn_id = sub(".*/id/(\\d+).*", "\\1", href),
      player  = x$athlete$displayName,
      tm      = x$athlete$team$abbreviation %||% NA_character_,
      status  = x$status %||% NA_character_,
      fantasy = x$details$fantasyStatus$abbreviation %||% NA_character_,
      return_date = as.Date(x$details$returnDate %||% NA_character_),
      injury  = paste(x$details$type %||% "", x$details$detail %||% ""),
      comment = x$shortComment %||% "",
      updated = as.POSIXct(x$date %||% NA_character_, format = "%Y-%m-%dT%H:%MZ", tz = "UTC")
    )
  }))))
  out[, tm := TEAMS$tm[match(tm, TEAMS$espn_abbr)]]
  out[, out_for_season := fantasy %in% c("OFS") |
                           grepl("rest of the (regular )?season|season-ending|out for the season", comment, ignore.case = TRUE)]
  attr(out, "fetched_at") <- res$fetched_at
  out
}

# -------------------------------------------------------- standings check -----
# Our standings come from the game results. ESPN's own standings are pulled only
# to cross-check them (a pre-publish check in Stage 6).
fetch_espn_standings <- function() {
  res <- tryCatch(fetch_cached("https://site.api.espn.com/apis/v2/sports/basketball/nba/standings",
                               "espn/standings.json", "Standings check"), error = function(e) NULL)
  if (is.null(res)) return(NULL)
  rows <- list()
  for (conf in res$data$children) for (e in conf$standings$entries) {
    st <- setNames(lapply(e$stats, function(s) s$value), vapply(e$stats, function(s) s$name %||% s$type %||% "", ""))
    rows[[length(rows) + 1]] <- data.table(tm = espn_to_tm(e$team$id), espn_w = num(st$wins), espn_l = num(st$losses))
  }
  rbindlist(rows)
}

compute_standings <- function(games) {
  g <- games[completed == TRUE & counts_in_standings == TRUE]
  long <- rbind(g[, .(tm = home, opp = away, pts = home_pts, opp_pts = away_pts, date)],
                g[, .(tm = away, opp = home, pts = away_pts, opp_pts = home_pts, date)])
  long[, win := pts > opp_pts]
  st <- long[, .(g = .N, w = sum(win), l = sum(!win), pt_diff = sum(pts - opp_pts)), by = tm]
  st <- merge(TEAMS[, .(tm, city, name, conf, div)], st, by = "tm", all.x = TRUE)
  st[is.na(g), `:=`(g = 0L, w = 0L, l = 0L, pt_diff = 0)]
  st[, remaining := 82L - g]
  st[order(conf, -w / pmax(g, 1))]
}

# --------------------------------------------------------------------- run ----
run_fetch <- function() {
  games <- fetch_schedule()
  box   <- fetch_boxscores(games)
  rost  <- fetch_rosters()
  inj   <- fetch_injuries()
  stand <- compute_standings(games)
  espn  <- fetch_espn_standings()
  save_rds(games, "games"); save_rds(box$player_games, "player_games"); save_rds(box$team_games, "team_games")
  save_rds(rost, "rosters"); save_rds(inj, "injuries"); save_rds(stand, "standings")
  if (!is.null(espn)) save_rds(espn, "espn_standings")
  invisible(list(games = games, player_games = box$player_games, team_games = box$team_games,
                 rosters = rost, injuries = inj, standings = stand, espn_standings = espn))
}
