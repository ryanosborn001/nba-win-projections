# run_pipeline.R: the one command.  From the project folder:  Rscript run_pipeline.R
# data -> players -> teams -> simulation -> wins added -> checks -> snapshot -> dashboard -> publish
# Scheduled daily at 9 pm Melbourne time by launchd (see launchd/ and README).

source("R/utils.R")
source("R/01_fetch_data.R")
source("R/02_load_openrapm.R")
source("R/03_player_model.R")
source("R/04_team_model.R")
source("R/05_simulate.R")
source("R/06_wins_added.R")
source("R/07_checks.R")
source("R/08_build_dashboard.R")

# commit the rebuilt site and today's snapshot, and push (only when config publish: true)
publish_site <- function(date) {
  if (!isTRUE(CFG$publish)) {
    log_msg("Publish: off (config publish: false); the site is rebuilt locally in docs/")
    return(invisible(FALSE))
  }
  git <- function(...) {
    out <- suppressWarnings(system2("git", c(...), stdout = TRUE, stderr = TRUE))
    st <- attr(out, "status") %||% 0L
    if (st != 0) stop(sprintf("git %s failed: %s", paste(c(...), collapse = " "), paste(tail(out, 3), collapse = " ")), call. = FALSE)
    out
  }
  git("add", "--", CFG$paths$site_dir, CFG$paths$snapshot_dir)
  if (length(git("diff", "--cached", "--name-only")) == 0) { log_msg("Publish: nothing changed"); return(invisible(FALSE)) }
  git("commit", "-q", "-m", shQuote(sprintf("Daily update %s", date)))
  git("push", "-q")
  log_msg("Publish: committed and pushed the site")
  invisible(TRUE)
}

prune_logs <- function(keep = CFG$keep_logs %||% 60) {
  f <- sort(list.files(CFG$paths$log_dir, pattern = "^run_.*\\.log$", full.names = TRUE), decreasing = TRUE)
  if (length(f) > keep) file.remove(f[-seq_len(keep)])
}

main <- function() {
  log_msg("=== NBA win projections: pipeline start ===")
  fetched <- run_fetch()
  rapm    <- run_load_openrapm(fetched)
  players <- run_player_model(fetched, rapm)
  teams   <- run_team_model(fetched, players)
  sim     <- run_simulation(fetched, players, teams)
  wa      <- run_wins_added(fetched, rapm, players, teams, sim)
  run_checks(fetched, players, teams, sim, wa)          # stops here if anything is wrong
  write_snapshot(sim, teams)
  site    <- build_dashboard(fetched, rapm, players, teams, sim, wa)
  publish_site(sim$date)
  n_warn <- length(RUN$warnings)
  log_msg(sprintf("=== done in %.0f s; %d data warning(s) ===",
                  as.numeric(difftime(Sys.time(), RUN$started, units = "secs")), n_warn))
  if (n_warn) notify_mac("NBA projections: updated with stale data", paste(RUN$warnings, collapse = " | "))
  prune_logs()
  invisible(list(fetched = fetched, rapm = rapm, players = players, teams = teams, sim = sim, wins_added = wa))
}

if (sys.nframe() == 0) {
  res <- tryCatch(main(), error = function(e) {
    log_msg(conditionMessage(e), level = "ERROR")
    notify_mac("NBA projections: run failed", conditionMessage(e))
    quit(status = 1)
  })
}
