# 02_load_openrapm.R: load your OpenRAPM CSV exports and link them to ESPN players.
#
# Drop new exports into data/openrapm/. The newest file containing the current
# season is used for this season; any file containing earlier seasons supplies
# last season's ratings (priors) and the backtest history.
# OpenRAPM is never downloaded automatically: the site does not allow scraping.
#
# Outputs (data/cache/*.rds):
#   rapm_current  this season: player_id, player, team, off, def, total, poss, se, rookie
#   rapm_history  all earlier seasons
#   id_map        ESPN player id <-> OpenRAPM (NBA) player id

RAPM_COLS <- c("season", "player_id", "player", "team", "offense", "defense", "total",
               "wosa", "possessions", "total_standard_error")

read_rapm <- function(f) {
  d <- fread(f, encoding = "UTF-8")
  setnames(d, sub("^﻿", "", names(d)))          # strip byte-order mark
  miss <- setdiff(RAPM_COLS, names(d))
  if (length(miss)) stop(sprintf("%s is missing columns: %s", basename(f), paste(miss, collapse = ", ")))
  d[, file := basename(f)][, file_time := file.mtime(f)]
}

load_openrapm <- function(season = CFG$season) {
  files <- list.files(CFG$paths$openrapm_dir, pattern = "\\.csv$", full.names = TRUE)
  if (!length(files)) stop("No OpenRAPM CSV found in ", CFG$paths$openrapm_dir)
  all <- rbindlist(lapply(files, read_rapm))

  # current season: newest export that contains it
  this_season <- season
  cur_files <- unique(all[all$season == this_season, .(file, file_time)])
  if (!nrow(cur_files)) stop("No OpenRAPM export contains season ", season)
  newest <- cur_files[which.max(file_time)]
  cur <- all[all$season == this_season & all$file == newest$file]
  hist <- unique(all[all$season < this_season], by = c("season", "player_id"))

  age_days <- as.numeric(difftime(Sys.time(), newest$file_time, units = "days"))
  log_msg(sprintf("OpenRAPM: %s (%d players, exported %s, %.1f days ago); history %d seasons",
                  newest$file, nrow(cur), format(newest$file_time, "%d %b %Y"), age_days, uniqueN(hist$season)))
  if (age_days > CFG$rapm_stale_days)
    warn_stale(sprintf("Player ratings (OpenRAPM) are %d days old: export a fresh CSV into data/openrapm/", floor(age_days)))

  # sanity checks
  stopifnot(!anyDuplicated(cur$player_id))
  bad <- cur[abs(offense + defense - total) > 0.05]
  if (nrow(bad)) log_msg(sprintf("%d players where offense + defense != total (rounding?)", nrow(bad)), level = "WARN")

  cur[, rookie := !player_id %in% hist$player_id]
  cur[, current_team := sub(".*/", "", team)]       # placeholder only; real team comes from ESPN rosters
  setnames(cur, c("offense", "defense", "possessions", "total_standard_error"), c("off", "def", "poss", "se"))
  setnames(hist, c("offense", "defense", "possessions", "total_standard_error"), c("off", "def", "poss", "se"))
  attr(cur, "exported") <- newest$file_time
  list(current = cur[, .(player_id, player, team, current_team, off, def, total, wosa, poss, se, rookie)],
       history = hist[, .(season, player_id, player, team, off, def, total, poss, se)],
       exported = newest$file_time)
}

# ---------------------------------------------------------------- id map -----
# Link ESPN player ids to OpenRAPM ids by normalised name (+ team to break ties).
# Fix any mismatch by hand in data/player_id_map.csv (espn_id,player_id).
build_id_map <- function(rapm_cur, rapm_hist, player_games, rosters) {
  espn <- unique(rbind(
    player_games[, .(espn_id, player, tm)],
    rosters[, .(espn_id, player, tm)]
  ), by = "espn_id")
  espn[, key := norm_name(player)]

  rapm <- unique(rbind(rapm_cur[, .(player_id, player, team)],
                       rapm_hist[season >= CFG$season - 3, .(player_id, player, team)]), by = "player_id")
  rapm[, key := norm_name(player)]

  m <- merge(espn, rapm[, .(player_id, key, rapm_team = team)], by = "key", all.x = TRUE, allow.cartesian = TRUE)
  # same normalised name for two different players: keep the one whose team matches
  m[, n := .N, by = espn_id]
  m <- m[n == 1 | mapply(grepl, tm, rapm_team)]
  m <- unique(m, by = "espn_id")

  manual_f <- "data/player_id_map.csv"
  if (file.exists(manual_f)) {
    man <- fread(manual_f, colClasses = "character")
    if (nrow(man)) {
      m <- m[!espn_id %in% man$espn_id]
      m <- rbind(m, merge(espn, man, by = "espn_id")[, .(key, espn_id, player, tm, player_id = as.integer(player_id))], fill = TRUE)
    }
  }
  m[, .(espn_id, player_id, player, tm)]
}

run_load_openrapm <- function(fetched) {
  r <- load_openrapm()
  idm <- build_id_map(r$current, r$history, fetched$player_games, fetched$rosters)

  # report: OpenRAPM players this season with no ESPN match, and ESPN players with real minutes but no rating
  mins <- fetched$player_games[, .(min = sum(min), gp = sum(min > 0)), by = espn_id]
  unmatched_espn <- merge(idm[is.na(player_id)], mins, by = "espn_id")[min >= 50][order(-min)]
  unmatched_rapm <- r$current[!player_id %in% idm$player_id][order(-poss)]
  log_msg(sprintf("ID match: %d/%d OpenRAPM players linked to ESPN", nrow(r$current) - nrow(unmatched_rapm), nrow(r$current)))
  if (nrow(unmatched_rapm)) log_msg("  OpenRAPM players not found at ESPN: ",
                                    paste(head(sprintf("%s (%d poss)", unmatched_rapm$player, unmatched_rapm$poss), 10), collapse = ", "))
  if (nrow(unmatched_espn)) log_msg("  ESPN players (50+ min) with no OpenRAPM rating: ",
                                    paste(head(sprintf("%s (%s, %.0f min)", unmatched_espn$player, unmatched_espn$tm, unmatched_espn$min), 10), collapse = ", "))
  save_rds(r$current, "rapm_current"); save_rds(r$history, "rapm_history"); save_rds(idm, "id_map")
  invisible(list(rapm_current = r$current, rapm_history = r$history, id_map = idm,
                 unmatched_rapm = unmatched_rapm, unmatched_espn = unmatched_espn, exported = r$exported))
}
