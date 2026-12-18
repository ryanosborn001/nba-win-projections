# backtest/check_simulation.R: (1) do 80% win ranges contain the real final total ~80% of the time in
# past seasons? (2) do the tiebreakers behave?   Rscript backtest/check_simulation.R  (after run_backtest.R and run_pipeline.R)
source("R/utils.R"); source("R/01_fetch_data.R"); source("R/03_player_model.R"); source("R/04_team_model.R"); source("R/05_simulate.R")
suppressMessages(library(jsonlite))
# --- 1. interval coverage in the backtest (simulated, same machinery: tau draw + game noise)
d <- readRDS("backtest/results/backtest_detail.rds"); E <- d$E; W <- d$W
pr <- read_json("backtest/params.json", simplifyVector = TRUE)
set.seed(1); cov <- list()
for (k in split(E, by = c("season", "cutoff"))) {
  S <- k$season[1]; cn <- as.character(k$cutoff[1]); tau <- pr$tau$tau[pr$tau$cutoff == cn]
  sg <- sqrt(k$s_full[1]^2 - 2 * tau^2); tms <- sort(unique(c(k$home, k$away)))
  hi <- match(k$home, tms); ai <- match(k$away, tms); ns <- 2000
  D <- matrix(rnorm(length(tms) * ns), length(tms)) * tau
  hw <- matrix(runif(nrow(k) * ns), nrow(k)) < pnorm((k$m_full + D[hi, ] - D[ai, ]) / sg)
  ew <- sapply(seq_along(tms), function(i) colSums(hw[hi == i, , drop = FALSE]) + colSums(!hw[ai == i, , drop = FALSE]))
  w <- W[season == S & cutoff == cn][match(tms, tm)]
  lo <- w$w_c + apply(ew, 2, quantile, 0.1, type = 1); hi_ <- w$w_c + apply(ew, 2, quantile, 0.9, type = 1)
  cov[[length(cov) + 1]] <- data.table(season = S, cutoff = cn, inside = w$final_w >= lo & w$final_w <= hi_,
                                        width = hi_ - lo)
}
cov <- rbindlist(cov)
fwrite(cov[, .(coverage = mean(inside), avg_width = mean(width), n = .N), by = cutoff], "backtest/results/range_coverage.csv")
cat("80% range coverage in past seasons (target 80%):\n"); print(cov[, .(coverage = round(mean(inside), 3), avg_width = round(mean(width), 1), n = .N), by = cutoff])
# --- 2. tiebreak behaviour on the real schedule
games <- load_rds("games"); fut <- games[completed == FALSE & counts_in_standings == TRUE]
ctx <- make_context(games, fut); ix <- function(t) match(t, ctx$tms)
w <- rep(30, 30); cw <- rep(10, 30); dw <- rep(3, 30); hw <- rep(TRUE, nrow(fut))
w[ix("BOS")] <- 60; w[ix("NYK")] <- 60          # two-team tie at the top of the East
a <- seed_one(w, cw, dw, hw, ctx); h <- ctx$H0[ix("BOS"), ix("NYK")]; g <- ctx$G0[ix("BOS"), ix("NYK")]
fb <- sum(fut$home == "BOS" & fut$away == "NYK"); fn <- sum(fut$home == "NYK" & fut$away == "BOS")
cat(sprintf("\nBOS-NYK tie: BOS h2h so far %d of %d; remaining with home wins: BOS home %d, NYK home %d -> seeds BOS %d, NYK %d\n",
            h, g, fb, fn, a[ix("BOS")], a[ix("NYK")]))
# same wins, h2h split -> division leader decides (both Atlantic) -> division record
w2 <- rep(30, 30); w2[ix("MIA")] <- 60; w2[ix("ATL")] <- 60; cw2 <- cw; cw2[ix("ATL")] <- 40
r <- replicate(200, { s <- seed_one(w2, cw2, dw, hw, ctx); s[ix("ATL")] < s[ix("MIA")] })
cat(sprintf("MIA-ATL tie (same division): ATL ahead in %.0f%% of draws (h2h so far %d-%d)\n", 100 * mean(r),
            ctx$H0[ix("ATL"), ix("MIA")], ctx$H0[ix("MIA"), ix("ATL")]))
# all tied -> seeds are still a permutation of 1..15 in each conference
s <- seed_one(rep(41, 30), cw, dw, hw, ctx)
cat("All 30 tied: each conference gets seeds 1-15 exactly once:", all(sapply(ctx$confs, function(cf) setequal(s[cf], 1:15))), "\n")
