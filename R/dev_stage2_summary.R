# dev_stage2_summary.R: readable check of the player model (run after run_pipeline.R)
source("R/utils.R")
pm <- load_rds("player_model"); rc <- load_rds("rapm_current"); pg <- load_rds("player_games")

cat("\n== RATING BASIS ==\n"); print(pm[, .N, by = rating_basis][order(-N)])
cat("\n== ROLE BASIS ==\n");   print(pm[, .N, by = role_basis][order(-N)])
cat("\n== AVAILABILITY (next game) ==\n"); print(pm[, .N, by = status][order(-N)])

cat("\n== CHECKS ==\n")
sums <- pm[, .(sum_share = sum(exp_share_next), max_share = max(exp_share_next), n_out = sum(avail_next == 0)), by = tm]
cat(sprintf("Expected shares per team sum to: %.3f-%.3f (target 5) | max individual share %.2f\n",
            min(sums$sum_share), max(sums$sum_share), max(sums$max_share)))
# role-share sanity: box-score possessions played vs OpenRAPM possessions (should line up)
x <- merge(pm[, .(player_id, poss_played)], rc[, .(player_id, poss)], by = "player_id")
cat(sprintf("Box-score possessions vs OpenRAPM possessions: correlation %.3f, ratio %.2f (OpenRAPM also counts the Cup final)\n",
            cor(x$poss_played, x$poss, use = "complete.obs"), sum(x$poss, na.rm = TRUE) / sum(x$poss_played, na.rm = TRUE)))

show_team <- function(t) {
  d <- pm[tm == t][order(-exp_share_next, -role)][1:min(.N, 14)]
  cat(sprintf("\n---- %s ----\n", t))
  print(d[, .(player, pos = pos_group, gp, mpg = round(mpg, 1), `role %` = round(100 * role),
              basis = role_basis, `now wt` = round(w_now, 2),
              off = round(off, 2), def = round(def, 2), status,
              `next game share` = round(exp_share_next, 2))], row.names = FALSE)
  s <- d[, .(off = sum(exp_share_next * off), def = sum(exp_share_next * def))]
  cat(sprintf("Next-game lineup strength (unscaled): off %+.2f  def %+.2f  net %+.2f\n", s$off, s$def, s$off + s$def))
}
for (t in c("SAS", "MIN", "GSW", "OKC", "MIL")) show_team(t)

cat("\n== TEAM STRENGTH, NEXT GAME (unscaled, before Stage 3 calibration) ==\n")
ts <- pm[, .(off = sum(exp_share_next * off), def = sum(exp_share_next * def), out = sum(avail_next == 0 & role > 0.3)), by = tm]
ts[, net := off + def]
print(ts[order(-net), .(tm, off = round(off, 2), def = round(def, 2), net = round(net, 2), `rotation players out` = out)], row.names = FALSE)
