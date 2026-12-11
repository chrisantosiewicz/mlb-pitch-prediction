# 26_velo_latency.R -----------------------------------------------------------
# How fast can a next-pitch velocity over/under be priced after a pitch lands?
# Measures each stage of feed -> prediction:
#   1. pitch timing in the feed: release (startTime) -> result posted
#      (endTime), and the window from then to the next release
#   2. the current runner's real record (data/live/*_predictions.csv)
#   3. network fetch: full feed vs a fields-trimmed feed
#   4. compute: full JSON parse + state rebuild + XGBoost vs the fast path
#      (precomputed table lookup; next states can be pre-scored while the pitch is in flight)
# Writes data/predictions/velo_latency.rds. Offseason note: no game is live,
# so stages 1-2 use the postseason games already played; stages 3-4 are measured on this machine now.
#   Rscript pipeline/26_velo_latency.R

suppressPackageStartupMessages({
  library(dplyr)
})
for (f in c("constants", "features", "boost_model", "report", "live", "ingame")) source(file.path("R", paste0(f, ".R")))

GAMES <- c(849799, 849803, 849804, 849805, 849812)   # postseason games the runner tracked live
BASE <- "https://statsapi.mlb.com/api/v1.1/game/%s/feed/live"
TRIM <- paste0("&fields=liveData,plays,allPlays,about,atBatIndex,playEvents,isPitch,pitchNumber,",
               "startTime,endTime,pitchData,startSpeed,details,type,code")
REPS <- 20

iso_time <- function(x) as.POSIXct(sub("Z$", "", x), format = "%Y-%m-%dT%H:%M:%OS", tz = "UTC")

# ---- 1. pitch timing from the feed: startTime ~ release, endTime ~ result and speed posted ----
# (The feed's timecode archive cannot measure publish lag: its snapshots are
# stamped at the pitch's own startTime, so every pitch looks instant there.)
pitch_times <- function(game_pk) {
  feed <- jsonlite::fromJSON(sprintf(BASE, game_pk), simplifyVector = FALSE)
  bind_rows(lapply(feed$liveData$plays$allPlays, function(p) {
    ev <- Filter(function(e) isTRUE(e$isPitch), p$playEvents)
    if (!length(ev)) return(NULL)
    tibble(at_bat = p$about$atBatIndex,
           pitch_number = vapply(ev, function(e) as.integer(e$pitchNumber %||% NA), 1L),
           start = iso_time(vapply(ev, function(e) e$startTime %||% NA_character_, "")),
           end = iso_time(vapply(ev, function(e) e$endTime %||% NA_character_, "")))
  })) |> arrange(start) |>
    mutate(game_pk = game_pk, key = paste(at_bat, pitch_number),
           post_s = as.numeric(end - start, units = "secs"),              # release -> result posted
           window_s = as.numeric(lead(start) - end, units = "secs"))      # result posted -> next release
}
times_tbl <- bind_rows(lapply(GAMES, pitch_times))

# ---- 2. what the existing runner (8 s polls, full rebuild) actually did ----
runner_tbl <- bind_rows(lapply(GAMES, function(g) {
  path <- sprintf("data/live/%s_predictions.csv", g)
  if (!file.exists(path)) return(NULL)
  pr <- read.csv(path) |> filter(mode == "live") |>
    mutate(key = paste(at_bat, pitch_number), at = as.POSIXct(sub(" UTC$", "", predicted_at), tz = "UTC"))
  ev <- times_tbl |> filter(game_pk == g) |> mutate(prev_end = lag(end))
  pr |> inner_join(ev, by = "key") |>
    transmute(game_pk = g, key,
              after_prev_s = as.numeric(at - prev_end, units = "secs"),   # pitch N posted -> prediction for N+1
              headroom_s = as.numeric(start - at, units = "secs")) |>     # prediction -> pitch N+1 released
    filter(is.finite(after_prev_s), abs(after_prev_s) < 600)            # drop pre-game and break rows
}))

# ---- 3. network fetch ----
# times a quoted expression from this script (no outside input is evaluated)
time_it <- function(expr, reps = REPS) {
  f <- substitute(expr); env <- parent.frame()
  vapply(seq_len(reps), function(i) { t0 <- Sys.time(); eval(f, env); as.numeric(Sys.time() - t0, units = "secs") }, 1)
}
g <- GAMES[length(GAMES)]
raw_text <- function(url) { con <- url(url, "rb"); on.exit(close(con)); readLines(con, warn = FALSE) }
fetch_tbl <- bind_rows(
  tibble(stage = "fetch full feed", s = time_it(raw_text(sprintf(BASE, g)))),
  tibble(stage = "fetch trimmed feed", s = time_it(raw_text(paste0(sprintf(BASE, g), "?", substring(TRIM, 2))))))
full_txt <- paste(raw_text(sprintf(BASE, g)), collapse = "\n")
trim_txt <- paste(raw_text(paste0(sprintf(BASE, g), "?", substring(TRIM, 2))), collapse = "\n")
size_tbl <- tibble(feed = c("full", "trimmed"), bytes = nchar(c(full_txt, trim_txt), type = "bytes"))

# ---- 4. compute ----
d <- load_report_data("app/data")
model <- xgboost::xgb.load("models/final_xgboost_ingame.ubj")
tau_game <- jsonlite::read_json("models/ingame_tuning.json")$tau_game
feed <- jsonlite::fromJSON(full_txt, simplifyVector = FALSE)
rows <- game_pitches(feed)
known <- rows$pitcher %in% d$players$player_id[d$players$role == "P"] &
  rows$batter %in% d$players$player_id[d$players$role == "B"]
r <- rows[which(known)[nrow(rows[known, ]) %/% 2], ]   # a mid-game pitch
pred <- predict_row_ingame(d, model, r, tau_game)

# fast path inputs: a typical eight-pitch velocity table (values only set the timing, not accuracy)
mu <- c(95.1, 94.4, 90.2, 85.6, 82.9, 79.8, 86.7, 87.1); sd <- rep(1.1, 8)
probs <- pred$model
lookup_once <- function(line) sum(probs * pnorm(line, mu, sd, lower.tail = FALSE))
mc_once <- function(line, k = 10000) { g <- sample.int(8, k, TRUE, probs); mean(rnorm(k, mu[g], sd[g]) > line) }
compute_tbl <- bind_rows(
  tibble(stage = "parse full JSON", s = time_it(jsonlite::fromJSON(full_txt, simplifyVector = FALSE))),
  tibble(stage = "parse trimmed JSON", s = time_it(jsonlite::fromJSON(trim_txt, simplifyVector = FALSE))),
  tibble(stage = "rebuild game state (all pitches)", s = time_it(game_pitches(feed))),
  tibble(stage = "XGBoost in-game model, one pitch", s = time_it(predict_row_ingame(d, model, r, tau_game))),
  tibble(stage = "P(over): analytic mixture", s = time_it(lookup_once(88.5), reps = 1000)),
  tibble(stage = "P(over): Monte Carlo, 10k draws", s = time_it(mc_once(88.5), reps = 200)))
summ <- function(x) tibble(median_ms = 1000 * median(x), p90_ms = 1000 * quantile(x, 0.9, names = FALSE))
stage_tbl <- bind_rows(fetch_tbl, compute_tbl) |> group_by(stage) |> summarise(summ(s), .groups = "drop")

time_summary <- times_tbl |> summarise(pitches = n(), games = n_distinct(game_pk),
  post_median = median(post_s, na.rm = TRUE), window_median = median(window_s, na.rm = TRUE),
  window_p10 = quantile(window_s, 0.1, na.rm = TRUE), window_p90 = quantile(window_s, 0.9, na.rm = TRUE))
runner_summary <- runner_tbl |> summarise(predictions = n(),
  after_prev_median = median(after_prev_s), after_prev_p90 = quantile(after_prev_s, 0.9),
  headroom_median = median(headroom_s), share_late = mean(headroom_s < 0))

print(size_tbl); print(stage_tbl, width = Inf); print(as.data.frame(time_summary)); print(as.data.frame(runner_summary))
saveRDS(list(times = times_tbl, time_summary = time_summary, runner = runner_tbl, runner_summary = runner_summary,
             stages = stage_tbl, sizes = size_tbl, created = as.character(Sys.time())),
        "data/predictions/velo_latency.rds")
