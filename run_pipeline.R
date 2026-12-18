# run_pipeline.R: the one command.  From the project folder:  Rscript run_pipeline.R
# Stages are added as they are built (see SPEC.md §11).

source("R/utils.R")
source("R/01_fetch_data.R")
source("R/02_load_openrapm.R")
source("R/03_player_model.R")
source("R/04_team_model.R")
source("R/05_simulate.R")
source("R/06_wins_added.R")
source("R/08_build_dashboard.R")

main <- function() {
  log_msg("=== NBA win projections: pipeline start ===")
  fetched <- run_fetch()
  rapm    <- run_load_openrapm(fetched)
  players <- run_player_model(fetched, rapm)
  teams   <- run_team_model(fetched, players)
  sim     <- run_simulation(fetched, players, teams)
  wa      <- run_wins_added(fetched, rapm, players, teams, sim)
  site    <- build_dashboard(fetched, rapm, players, teams, sim, wa)
  log_msg(sprintf("=== done in %.0f s; %d data warning(s) ===",
                  as.numeric(difftime(Sys.time(), RUN$started, units = "secs")), length(RUN$warnings)))
  invisible(list(fetched = fetched, rapm = rapm, players = players, teams = teams, sim = sim, wins_added = wa))
}

if (sys.nframe() == 0) {
  res <- tryCatch(main(), error = function(e) {
    log_msg(conditionMessage(e), level = "ERROR")
    notify_mac("NBA projections: run failed", conditionMessage(e))
    quit(status = 1)
  })
}
