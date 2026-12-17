# 04_team_model.R: team ratings and the game model (replaces Elo).
#
# Two views of each team, both in points per game vs an average team:
#   RAPM side    : Σ expected share x player rating (offence, defence), x pace/100
#   Results side : schedule-adjusted points scored / allowed so far (ridge regression,
#                  shrunk toward average; the NBA Cup final is included as evidence)
# Expected home margin for a game:
#   m = a * (RAPM_home - RAPM_away) + b * (Results_home - Results_away) + HCA + rest terms
#   P(home win) = Φ(m / σ)
# a, b, HCA, rest effects, σ and the ridge penalty are fitted on past seasons
# (backtest/run_backtest.R -> backtest/params.json). a and b depend on how many games
# have been played, so the fitted values are interpolated by games played.

PARAMS_FILE <- "backtest/params.json"

# ---------------------------------------------------------- results side -----
# Points scored by team i vs j:  pts = mu + O_i - D_j + h/2 (home) - h/2 (away)
# Ridge on O and D only; returns O, D (D positive = good defence), net = O + D, per game.
results_ratings <- function(games_done, penalty, teams = TEAMS$tm) {
  g <- games_done[completed == TRUE & !is.na(home_pts)]
  nt <- length(teams); N <- nrow(g)
  if (N == 0) return(data.table(tm = teams, res_off = 0, res_def = 0, res_net = 0, n_games = 0L))
  hi <- match(g$home, teams); ai <- match(g$away, teams)
  hsign <- ifelse(g$neutral, 0, 1)
  # rows: home scoring, away scoring.  cols: mu, h, O(1..nt), D(1..nt)
  X <- matrix(0, 2 * N, 2 + 2 * nt)
  X[, 1] <- 1
  X[1:N, 2] <- hsign / 2; X[N + 1:N, 2] <- -hsign / 2
  X[cbind(1:N, 2 + hi)] <- 1;              X[cbind(1:N, 2 + nt + ai)] <- -1
  X[cbind(N + 1:N, 2 + ai)] <- 1;          X[cbind(N + 1:N, 2 + nt + hi)] <- -1
  y <- c(g$home_pts, g$away_pts)
  P <- diag(c(0, 0, rep(penalty, 2 * nt)))
  beta <- solve(crossprod(X) + P, crossprod(X, y))
  O <- beta[2 + 1:nt]; D <- beta[2 + nt + 1:nt]
  n <- tabulate(c(hi, ai), nbins = nt)
  data.table(tm = teams, res_off = O - mean(O), res_def = D - mean(D),
             res_net = (O - mean(O)) + (D - mean(D)), n_games = n)
}

# ------------------------------------------------------------- RAPM side -----
# shares: data.table(tm, share, off, def) for one game-day; pace = possessions per game
rapm_team <- function(shares, pace) {
  shares[, .(rapm_off = sum(share * off) * pace / 100,
             rapm_def = sum(share * def) * pace / 100), by = tm][, rapm_net := rapm_off + rapm_def][]
}

# --------------------------------------------------------------- rest days ---
# days since each team's previous game (any game, incl. Cup final); NA for its first game
add_rest <- function(games) {
  long <- rbind(games[, .(game_id, date, tm = home)], games[, .(game_id, date, tm = away)])
  setorder(long, tm, date)
  long[, rest := as.numeric(date - shift(date)), by = tm]
  g <- merge(games, long[, .(game_id, home = tm, rest_h = rest)], by = c("game_id", "home"))
  g <- merge(g, long[, .(game_id, away = tm, rest_a = rest)], by = c("game_id", "away"))
  g[, `:=`(b2b_h = as.integer(!is.na(rest_h) & rest_h == 1), b2b_a = as.integer(!is.na(rest_a) & rest_a == 1),
           rested_h = as.integer(!is.na(rest_h) & rest_h >= 3), rested_a = as.integer(!is.na(rest_a) & rest_a >= 3))]
  g[, `:=`(b2b_diff = b2b_h - b2b_a, rested_diff = rested_h - rested_a, home_flag = as.integer(!neutral))]
  g
}

# --------------------------------------------------------------- params ------
load_params <- function() {
  if (!file.exists(PARAMS_FILE)) stop("No fitted parameters yet: run backtest/run_backtest.R")
  read_json(PARAMS_FILE, simplifyVector = TRUE)
}
# blend weights a (RAPM) and b (results) for a team that has played n games
blend_at <- function(params, n) {
  cut <- params$by_cutoff
  list(a = approx(cut$n_games, cut$a, xout = n, rule = 2)$y,
       b = approx(cut$n_games, cut$b, xout = n, rule = 2)$y)
}

# expected home margin and win probability
predict_games <- function(g, params) {
  m <- g$a * (g$rapm_net_h - g$rapm_net_a) + g$b * (g$res_net_h - g$res_net_a) +
       params$hca * g$home_flag + params$b2b * g$b2b_diff + params$rested * g$rested_diff
  data.table(margin = m, p_home = pnorm(m / params$sigma))
}

# ------------------------------------------------------- production run ------
# Team ratings for the dashboard and the inputs Stage 4 needs.
run_team_model <- function(fetched, players) {
  pr <- load_params()
  pace <- mean(fetched$team_games$poss_est)
  res <- results_ratings(fetched$games, pr$ridge_penalty)

  # RAPM side twice: at full health (role only) and for each team's next game
  full <- rapm_team(players[, .(share = normalise_shares(role), off, def), by = tm], pace)
  nextg <- rapm_team(players[, .(tm, share = exp_share_next, off, def)], pace)
  setnames(nextg, c("rapm_off", "rapm_def", "rapm_net"), c("next_off", "next_def", "next_net"))

  st <- fetched$standings
  tr <- Reduce(function(x, y) merge(x, y, by = "tm"), list(st[, .(tm, city, name, conf, div, g, w, l, pt_diff)], res, full, nextg))
  tr[, c("a", "b") := blend_at(pr, g)]
  # the team rating the dashboard shows: the model's blend, at full health, per game
  tr[, `:=`(team_off = a * rapm_off + b * res_off, team_def = a * rapm_def + b * res_def)]
  tr[, team_net := team_off + team_def]
  log_msg(sprintf("Team model: pace %.1f | blend at %d games: a=%.2f (RAPM) b=%.2f (results) | HCA %.2f",
                  pace, round(median(tr$g)), median(tr$a), median(tr$b), pr$hca))
  attr(tr, "pace") <- pace
  save_rds(tr, "team_ratings")
  invisible(tr)
}
