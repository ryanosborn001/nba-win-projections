# utils.R: shared helpers: config, logging, polite HTTP with "last good" caching,
# team code mapping, name normalisation, macOS notifications.

suppressPackageStartupMessages({
  library(data.table)
  library(httr2)
  library(jsonlite)
  library(yaml)
})

# ---------- config ----------
CFG <- yaml::read_yaml("config.yml")$default
dir.create(CFG$paths$cache_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(CFG$paths$log_dir, recursive = TRUE, showWarnings = FALSE)

# ---------- run status: warnings collected here end up on the dashboard ----------
RUN <- new.env()
RUN$warnings <- character()
RUN$started  <- Sys.time()
RUN$log_file <- file.path(CFG$paths$log_dir, format(Sys.time(), "run_%Y-%m-%d_%H%M%S.log"))

log_msg <- function(..., level = "INFO") {
  line <- sprintf("[%s] %-5s %s", format(Sys.time(), "%H:%M:%S"), level, paste0(...))
  message(line)
  cat(line, "\n", file = RUN$log_file, append = TRUE)
}
warn_stale <- function(msg) {           # a user-facing data warning (shown as a banner)
  RUN$warnings <- unique(c(RUN$warnings, msg))
  log_msg(msg, level = "WARN")
}

# ---------- HTTP ----------
# Plain, identified requests to public endpoints. If a source refuses or fails,
# we fall back to the last good cached copy: we never try to get around a refusal.
http_json <- function(url, tries = 3) {
  req <- request(url) |>
    req_user_agent("nba-wins-model (personal research project; R httr2)") |>
    req_timeout(30) |>
    req_retry(max_tries = tries, backoff = function(i) 2^i)
  resp <- req_perform(req)
  resp_body_json(resp, simplifyVector = FALSE)
}

# Fetch JSON, save it as the new "last good" copy, or fall back to that copy.
# Returns list(data = <parsed json>, fresh = TRUE/FALSE, fetched_at = POSIXct)
fetch_cached <- function(url, cache_file, label, max_age_hours = 0) {
  cache_file <- file.path(CFG$paths$cache_dir, cache_file)
  dir.create(dirname(cache_file), recursive = TRUE, showWarnings = FALSE)
  if (max_age_hours > 0 && file.exists(cache_file) &&
      difftime(Sys.time(), file.mtime(cache_file), units = "hours") < max_age_hours) {
    return(list(data = read_json(cache_file, simplifyVector = FALSE), fresh = TRUE,
                fetched_at = file.mtime(cache_file)))
  }
  out <- tryCatch({
    d <- http_json(url)
    write_json(d, cache_file, auto_unbox = TRUE, null = "null", digits = NA)
    list(data = d, fresh = TRUE, fetched_at = Sys.time())
  }, error = function(e) {
    log_msg(sprintf("%s: download failed (%s)", label, conditionMessage(e)), level = "WARN")
    NULL
  })
  if (!is.null(out)) return(out)
  if (!file.exists(cache_file)) stop(sprintf("%s: download failed and no cached copy exists", label))
  age <- file.mtime(cache_file)
  warn_stale(sprintf("%s could not be updated; using data from %s", label, format(age, "%d %b %H:%M")))
  list(data = read_json(cache_file, simplifyVector = FALSE), fresh = FALSE, fetched_at = age)
}

# ---------- teams ----------
# ESPN team id, ESPN abbreviation -> NBA/OpenRAPM abbreviation, conference, division
TEAMS <- fread(text = "
espn_id,espn_abbr,tm,city,name,conf,div,color
1,ATL,ATL,Atlanta,Hawks,East,Southeast,#C8102E
2,BOS,BOS,Boston,Celtics,East,Atlantic,#007A33
17,BKN,BKN,Brooklyn,Nets,East,Atlantic,#000000
30,CHA,CHA,Charlotte,Hornets,East,Southeast,#1D1160
4,CHI,CHI,Chicago,Bulls,East,Central,#CE1141
5,CLE,CLE,Cleveland,Cavaliers,East,Central,#860038
8,DET,DET,Detroit,Pistons,East,Central,#C8102E
11,IND,IND,Indiana,Pacers,East,Central,#002D62
14,MIA,MIA,Miami,Heat,East,Southeast,#98002E
15,MIL,MIL,Milwaukee,Bucks,East,Central,#00471B
18,NY,NYK,New York,Knicks,East,Atlantic,#006BB6
19,ORL,ORL,Orlando,Magic,East,Southeast,#0077C0
20,PHI,PHI,Philadelphia,76ers,East,Atlantic,#006BB6
28,TOR,TOR,Toronto,Raptors,East,Atlantic,#CE1141
27,WSH,WAS,Washington,Wizards,East,Southeast,#002B5C
6,DAL,DAL,Dallas,Mavericks,West,Southwest,#00538C
7,DEN,DEN,Denver,Nuggets,West,Northwest,#0E2240
9,GS,GSW,Golden State,Warriors,West,Pacific,#1D428A
10,HOU,HOU,Houston,Rockets,West,Southwest,#CE1141
12,LAC,LAC,LA,Clippers,West,Pacific,#C8102E
13,LAL,LAL,Los Angeles,Lakers,West,Pacific,#552583
29,MEM,MEM,Memphis,Grizzlies,West,Southwest,#5D76A9
16,MIN,MIN,Minnesota,Timberwolves,West,Northwest,#0C2340
3,NO,NOP,New Orleans,Pelicans,West,Southwest,#0C2340
25,OKC,OKC,Oklahoma City,Thunder,West,Northwest,#007AC1
21,PHX,PHX,Phoenix,Suns,West,Pacific,#1D1160
22,POR,POR,Portland,Trail Blazers,West,Northwest,#E03A3E
23,SAC,SAC,Sacramento,Kings,West,Pacific,#5A2D81
24,SA,SAS,San Antonio,Spurs,West,Southwest,#000000
26,UTAH,UTA,Utah,Jazz,West,Northwest,#002B5C
", colClasses = list(character = "espn_id"))
espn_to_tm <- function(espn_id) TEAMS$tm[match(as.character(espn_id), TEAMS$espn_id)]

# ---------- names (to match ESPN players to OpenRAPM players) ----------
norm_name <- function(x) {
  x <- iconv(x, from = "UTF-8", to = "ASCII//TRANSLIT")
  x <- tolower(x)
  x <- gsub("[^a-z -]", "", x)          # drops accent marks left by transliteration ("d\"emin" -> "demin")
  x <- gsub("-", " ", x)
  x <- gsub("\\b(jr|sr|ii|iii|iv|v)\\b", "", x)
  gsub("\\s+", " ", trimws(x))
}

# ---------- dates ----------
# NBA game dates are US Eastern. "Today" must be the US date, not Melbourne's
# (Melbourne is 16 hours ahead, so its date is usually a day later).
today_us <- function() as.Date(format(Sys.time(), tz = "America/New_York"))

# ---------- misc ----------
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a
num <- function(x) suppressWarnings(as.numeric(x))

notify_mac <- function(title, text) {
  if (Sys.info()[["sysname"]] != "Darwin") return(invisible())
  esc <- function(s) gsub('"', "'", s)
  system2("osascript", c("-e", shQuote(sprintf('display notification "%s" with title "%s"', esc(text), esc(title)))),
          stdout = FALSE, stderr = FALSE)
}

save_rds <- function(x, name) saveRDS(x, file.path(CFG$paths$cache_dir, paste0(name, ".rds")))
load_rds <- function(name) readRDS(file.path(CFG$paths$cache_dir, paste0(name, ".rds")))
