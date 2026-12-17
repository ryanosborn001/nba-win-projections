# dev_stage1_summary.R: prints a readable check of the Stage 1 data.
# Rscript R/dev_stage1_summary.R   (after run_pipeline.R)

source("R/utils.R")
games <- load_rds("games"); pg <- load_rds("player_games"); tg <- load_rds("team_games")
rost <- load_rds("rosters"); inj <- load_rds("injuries"); st <- load_rds("standings")
espn <- tryCatch(load_rds("espn_standings"), error = function(e) NULL)
rc <- load_rds("rapm_current"); idm <- load_rds("id_map")

cat("\n== GAMES ==\n")
cat(sprintf("Season games: %d (%d completed, %d remaining) | Cup final: %s\n",
            games[counts_in_standings == TRUE, .N], games[counts_in_standings == TRUE & completed == TRUE, .N],
            games[counts_in_standings == TRUE & completed == FALSE, .N],
            games[cup_final == TRUE, paste(sprintf("%s %s %d-%d %s (%s)", date, away, away_pts, home_pts, home,
                                                  ifelse(completed, "final", "scheduled")), collapse = "; ")]))
cat(sprintf("Last completed game date: %s | next game date: %s\n",
            games[completed == TRUE, max(date)], games[completed == FALSE, min(date)]))
cat(sprintf("Neutral-site games: %d | games per team (scheduled total): %s\n", games[neutral == TRUE, .N],
            paste(range(table(c(games[counts_in_standings == TRUE, home], games[counts_in_standings == TRUE, away]))), collapse = "-")))

cat("\n== STANDINGS (from results; Cup final excluded) ==\n")
if (!is.null(espn)) st <- merge(st, espn, by = "tm", all.x = TRUE)
st[, pct := w / pmax(g, 1)]
for (cf in c("East", "West")) {
  cat(sprintf("\n%s\n", cf))
  x <- st[conf == cf][order(-pct, -pt_diff)]
  x[, rank := .I]
  print(x[, .(rank, team = paste(city, name), W = w, L = l, `pt diff/g` = round(pt_diff / g, 1), left = remaining,
              espn_check = if ("espn_w" %in% names(x)) ifelse(espn_w == w & espn_l == l, "ok", sprintf("ESPN %d-%d", espn_w, espn_l)) else "n/a")],
        row.names = FALSE)
}

cat("\n== BOX SCORES ==\n")
cat(sprintf("Player-game rows: %d | team-game rows: %d | games covered: %d\n", nrow(pg), nrow(tg), uniqueN(tg$game_id)))
cat(sprintf("Possessions per team-game: mean %.1f (range %.0f-%.0f) | team minutes: %s\n",
            mean(tg$poss_est), min(tg$poss_est), max(tg$poss_est), paste(names(table(tg$team_min)), collapse = "/")))

cat("\n== ROSTERS & INJURIES ==\n")
cat(sprintf("Roster players: %d | position groups: %s\n", nrow(rost), paste(capture.output(print(table(rost$pos_group, useNA = "ifany")))[2], collapse = "")))
print(table(rost$pos_group, useNA = "ifany"))
cat(sprintf("Injury report: %d players | %s | out for season: %d | with return date: %d\n",
            nrow(inj), paste(names(table(inj$status)), table(inj$status), collapse = ", "),
            sum(inj$out_for_season), sum(!is.na(inj$return_date))))

cat("\n== OPENRAPM LINK ==\n")
linked <- rc[player_id %in% idm$player_id]
cat(sprintf("OpenRAPM 2027 players linked to ESPN: %d / %d (%.1f%% of possessions)\n",
            nrow(linked), nrow(rc), 100 * sum(linked$poss) / sum(rc$poss)))
mins <- pg[, .(min = sum(min)), by = espn_id]
m <- merge(mins, idm, by = "espn_id", all.x = TRUE)
cat(sprintf("ESPN minutes played by players with an OpenRAPM rating: %.1f%%\n", 100 * m[!is.na(player_id), sum(min)] / m[, sum(min)]))
