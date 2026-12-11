# 27_feed_lag_logger.R --------------------------------------------------------
# Measures the public feed's publish lag live: polls a fields-trimmed feed
# (~77 KB, ~70 ms) once a second and logs when each pitch first shows up with
# its speed and type, next to MLB's own startTime (release) and endTime.
# This is the one latency the offseason cannot measure (docs/velocity_speed_floor.md).
#   Rscript pipeline/27_feed_lag_logger.R <gamePk>
# Sync the PC clock first (w32tm /resync): lag is local clock minus MLB's.

FIELDS <- paste0("gameData,status,abstractGameState,liveData,plays,allPlays,about,atBatIndex,playEvents,",
                 "isPitch,pitchNumber,startTime,endTime,pitchData,startSpeed,details,type,code")
POLL_SECONDS <- 1

game_pk <- commandArgs(trailingOnly = TRUE)[1]
if (is.na(game_pk) || !grepl("^[0-9]+$", game_pk)) stop("Usage: 27_feed_lag_logger.R <gamePk>")
url <- sprintf("https://statsapi.mlb.com/api/v1.1/game/%s/feed/live?fields=%s", game_pk, FIELDS)
out <- sprintf("data/live/%s_feed_lag.csv", game_pk)
seen <- if (file.exists(out)) read.csv(out)$key else character()

repeat {
  t0 <- Sys.time()
  feed <- tryCatch(jsonlite::fromJSON(url, simplifyVector = FALSE),
                   error = function(e) { message("feed error: ", conditionMessage(e)); NULL })
  fetch_ms <- round(1000 * as.numeric(Sys.time() - t0, units = "secs"))
  if (!is.null(feed)) {
    for (p in feed$liveData$plays$allPlays) for (ev in p$playEvents) {
      if (!isTRUE(ev$isPitch) || is.null(ev$pitchData$startSpeed) || is.null(ev$details$type$code)) next
      key <- paste(p$about$atBatIndex, ev$pitchNumber, sep = "-")
      if (key %in% seen) next
      row <- data.frame(key = key, first_seen = format(t0, "%Y-%m-%dT%H:%M:%OS3Z", tz = "UTC"),
                        start_time = ev$startTime, end_time = ev$endTime %||% NA, fetch_ms = fetch_ms,
                        speed = ev$pitchData$startSpeed, type = ev$details$type$code)
      write.table(row, out, sep = ",", row.names = FALSE, append = file.exists(out), col.names = !file.exists(out))
      seen <- c(seen, key)
    }
    if (identical(feed$gameData$status$abstractGameState, "Final")) break
  }
  Sys.sleep(max(0, POLL_SECONDS - as.numeric(Sys.time() - t0, units = "secs")))
}
message("Final. Logged ", length(seen), " pitches to ", out)
