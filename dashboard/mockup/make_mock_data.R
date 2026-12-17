# Stage 0 design preview: builds PLACEHOLDER data for the dashboard mockup.
# Only the player names and OpenRAPM O/D/total values are real; records,
# projections, odds, shares, availability and wins added are invented so the
# layout can be judged. Not part of the model pipeline.
# Run from the project root:  Rscript --vanilla dashboard/mockup/make_mock_data.R

suppressPackageStartupMessages(library(jsonlite))
set.seed(2027)

teams <- read.csv(text = "
tm,city,name,conf,div,color
ATL,Atlanta,Hawks,East,Southeast,#C8102E
BOS,Boston,Celtics,East,Atlantic,#007A33
BKN,Brooklyn,Nets,East,Atlantic,#000000
CHA,Charlotte,Hornets,East,Southeast,#1D1160
CHI,Chicago,Bulls,East,Central,#CE1141
CLE,Cleveland,Cavaliers,East,Central,#860038
DET,Detroit,Pistons,East,Central,#C8102E
IND,Indiana,Pacers,East,Central,#002D62
MIA,Miami,Heat,East,Southeast,#98002E
MIL,Milwaukee,Bucks,East,Central,#00471B
NYK,New York,Knicks,East,Atlantic,#006BB6
ORL,Orlando,Magic,East,Southeast,#0077C0
PHI,Philadelphia,76ers,East,Atlantic,#006BB6
TOR,Toronto,Raptors,East,Atlantic,#CE1141
WAS,Washington,Wizards,East,Southeast,#002B5C
DAL,Dallas,Mavericks,West,Southwest,#00538C
DEN,Denver,Nuggets,West,Northwest,#0E2240
GSW,Golden State,Warriors,West,Pacific,#1D428A
HOU,Houston,Rockets,West,Southwest,#CE1141
LAC,LA,Clippers,West,Pacific,#C8102E
LAL,Los Angeles,Lakers,West,Pacific,#552583
MEM,Memphis,Grizzlies,West,Southwest,#5D76A9
MIN,Minnesota,Timberwolves,West,Northwest,#0C2340
NOP,New Orleans,Pelicans,West,Southwest,#0C2340
OKC,Oklahoma City,Thunder,West,Northwest,#007AC1
PHX,Phoenix,Suns,West,Pacific,#1D1160
POR,Portland,Trail Blazers,West,Northwest,#E03A3E
SAC,Sacramento,Kings,West,Pacific,#5A2D81
SAS,San Antonio,Spurs,West,Southwest,#000000
UTA,Utah,Jazz,West,Northwest,#002B5C
", strip.white = TRUE)

r <- read.csv("data/openrapm/openrapm_ratings_2027.csv", encoding = "UTF-8", check.names = FALSE)
names(r)[1] <- "season"
r$tm <- sub(".*/", "", r$team)                # current team = last listed (placeholder rule)

# Placeholder team strength from possession-weighted RAPM sums
agg <- do.call(rbind, lapply(split(r, r$tm), function(d) {
  w <- d$possessions / sum(d$possessions) * 5
  data.frame(tm = d$tm[1], off = sum(w * d$offense), def = sum(w * d$defense))
}))
teams <- merge(teams, agg, by = "tm")
teams$net <- teams$off + teams$def
teams$g   <- sample(25:28, nrow(teams), replace = TRUE)
teams$w   <- pmin(teams$g, pmax(0, round(teams$g * plogis(teams$net / 4.5) + rnorm(nrow(teams), 0, 1.5))))
teams$l   <- teams$g - teams$w
teams$proj_w <- round(teams$w + (82 - teams$g) * plogis(teams$net / 4.2), 1)
teams$lo  <- round(teams$proj_w - runif(nrow(teams), 5, 7))
teams$hi  <- round(teams$proj_w + runif(nrow(teams), 5, 7))

# Placeholder seed odds: ranked by projection within conference, then smeared
seed_probs <- function(rank, n = 15, spread = 1.8) {
  p <- dnorm(1:n, rank, spread); round(p / sum(p), 3)
}
teams <- teams[order(teams$conf, -teams$proj_w), ]
teams$conf_rank <- ave(teams$proj_w, teams$conf, FUN = function(x) rank(-x, ties.method = "first"))
seeds <- lapply(teams$conf_rank, seed_probs)
teams$p_top6   <- sapply(seeds, function(p) round(sum(p[1:6]), 3))
teams$p_playin <- sapply(seeds, function(p) round(sum(p[7:10]), 3))
teams$p_out    <- round(1 - teams$p_top6 - teams$p_playin, 3)

pos_pool <- c("Guard", "Wing", "Big")
players <- lapply(split(r, r$tm), function(d) {
  d <- d[order(-d$possessions), ][1:min(13, nrow(d)), ]
  share <- d$possessions / max(d$possessions) * runif(nrow(d), 0.62, 0.78)
  share <- share / sum(share) * 5
  avail <- sample(c("Available", "Available", "Available", "Available", "Day-to-day", "Out"), nrow(d), replace = TRUE)
  ret   <- ifelse(avail == "Out", sample(c("~Jan 5", "~Jan 20", "Season"), nrow(d), replace = TRUE), NA)
  rep_lvl <- -1.5
  scale_poss <- function(x) round(x, 1)
  data.frame(
    id = d$player_id, player = d$player, pos = sample(pos_pool, nrow(d), replace = TRUE),
    off = d$offense, def = d$defense, total = d$total, poss = d$possessions,
    share = round(share, 3), minutes = round(share * 48 / 1, 0) / 1,
    status = avail, back = ret,
    war_off = scale_poss((d$offense - rep_lvl / 2) * share * 82 * 99 / 100 / 30 / 1.4),
    war_def = scale_poss((d$defense - rep_lvl / 2) * share * 82 * 99 / 100 / 30 / 1.4)
  )
})

seed_list <- setNames(seeds, teams$tm)
out <- list(
  generated = "PLACEHOLDER — design preview only",
  updated = "Fri 18 Dec 2026, 9:00 pm AEDT",
  rapm_through = "16 Dec 2026",
  teams = teams,
  seeds = seed_list,
  players = players
)
writeLines(paste0("window.MOCK = ", toJSON(out, dataframe = "rows", auto_unbox = TRUE, na = "null", digits = 4), ";"),
           "dashboard/mockup/mock_data.js")
cat("wrote dashboard/mockup/mock_data.js:", nrow(teams), "teams,", sum(sapply(players, nrow)), "players\n")
