# backtest/fetch_history.R: one-off download of past seasons for the backtest.
#   Rscript backtest/fetch_history.R
# For each backtest season: every team's schedule & results (whole season), and box
# scores up to 15 Jan (enough to rebuild rosters and roles at the Nov/Dec/Jan cutoffs).
# Everything is cached in data/cache/history/, so re-running only fetches what's missing.

source("R/utils.R")
source("R/01_fetch_data.R")

BOX_UNTIL_MONTH_DAY <- "01-15"

fetch_history_season <- function(S) {
  dir <- sprintf("history/%d", S)
  games <- rbindlist(lapply(TEAMS$espn_id, function(id) {
    f <- file.path(CFG$paths$cache_dir, dir, sprintf("schedule_%s.json", id))
    res <- if (file.exists(f)) list(data = read_json(f, simplifyVector = FALSE)) else
      fetch_cached(sprintf("%s/teams/%s/schedule?season=%d&seasontype=2", ESPN, id, S),
                   sprintf("%s/schedule_%s.json", dir, id), sprintf("History %d schedule", S))
    parse_team_schedule(res$data)
  }))
  games <- unique(games, by = "game_id")
  games[, `:=`(home = espn_to_tm(home_espn), away = espn_to_tm(away_espn))]
  games[, date := as.Date(format(start_utc, tz = "America/New_York"))]
  games[, cup_final := comp_type == "CC" | grepl("Cup Championship|In-Season Tournament Championship", note, ignore.case = TRUE)]
  games[, counts_in_standings := !cup_final]
  games <- games[!is.na(home) & !is.na(away)]          # drop any non-NBA exhibition rows
  saveRDS(games, file.path(CFG$paths$cache_dir, dir, "games.rds"))

  bdir <- file.path(CFG$paths$cache_dir, dir, "box"); dir.create(bdir, showWarnings = FALSE, recursive = TRUE)
  until <- as.Date(sprintf("%d-%s", S, BOX_UNTIL_MONTH_DAY))
  todo <- setdiff(games[completed == TRUE & date <= until, game_id], sub("\\.rds$", "", list.files(bdir)))
  log_msg(sprintf("Season %d: %d games, %d box scores to fetch (to %s)", S, nrow(games), length(todo), until))
  for (i in seq_along(todo)) {
    tryCatch(saveRDS(parse_box(http_json(sprintf("%s/summary?event=%s", ESPN, todo[i])), todo[i]),
                     file.path(bdir, paste0(todo[i], ".rds"))),
             error = function(e) log_msg(sprintf("  box %s failed: %s", todo[i], conditionMessage(e)), level = "WARN"))
    if (i %% 100 == 0) log_msg(sprintf("  ...%d/%d", i, length(todo)))
    Sys.sleep(0.25)
  }
  invisible(games)
}

if (sys.nframe() == 0) {
  seasons <- unlist(CFG$backtest_seasons)
  # schedules first for every season (fast), then box scores
  for (S in seasons) fetch_history_season(S)
  log_msg("History download complete")
}
