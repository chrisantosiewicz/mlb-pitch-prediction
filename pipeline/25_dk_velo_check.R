# 25_dk_velo_check.R ----------------------------------------------------------
# Paper-trade helper for DraftKings next-pitch velocity over/unders.
# Reads the live runner's predictions (never writes to them) and the public
# game feed, prices the posted line, and appends the check to a log.
#
#   Rscript pipeline/25_dk_velo_check.R check <game_pk> <line> <over_odds> <under_odds>
#   Rscript pipeline/25_dk_velo_check.R watch <game_pk>   # type "<line> <over> <under>" per line; q quits
#   Rscript pipeline/25_dk_velo_check.R score <game_pk>
# The pick is go (over/under) or hold: hold when the edge is under MIN_EV or the
# pitcher is off the go list in data/predictions/pitcher_score.csv.
#
# Odds are American (e.g. -120 +100). No bets are placed; this only logs.

suppressPackageStartupMessages({
  library(dplyr)
})
source("R/constants.R")
source("R/live.R")
source("R/velo_pick.R")

VELO_GAMES <- 10      # matches pipeline/24_velocity_ou.R
SD_FLOOR <- 0.6
MIN_GROUP_PITCHES <- 15
TODAY_SHRINK <- 15
MIN_EV <- 0.05        # paper pick only above this expected value
LOG_PATH <- "data/live/dk_velo_log.csv"

SCORE_PATH <- "data/predictions/pitcher_score.csv"
pitcher_scores <- if (file.exists(SCORE_PATH)) read.csv(SCORE_PATH) else data.frame(pitcher = integer(), score = numeric(), go_list = logical())
vh_cache <- new.env()   # velocity tables, one per pitcher, kept for the session in watch mode

# Every pitch in the feed with its speed (the state builder in live.R drops speed).
feed_speeds <- function(feed) {
  bind_rows(lapply(feed$liveData$plays$allPlays, function(p) {
    bind_rows(lapply(Filter(function(ev) isTRUE(ev$isPitch), p$playEvents), function(ev) tibble(
      at_bat = p$about$atBatIndex, pitch_number = ev$pitchNumber,
      pitcher = p$matchup$pitcher$id,
      pitch_group = { code <- ev$details$type$code %||% NA_character_
                      if (is.na(code)) NA_character_ else pitch_group_of(code) },
      speed = as.numeric(ev$pitchData$startSpeed %||% NA))))
  }))
}

velocity_history <- function(pitcher_id, tonight) {
  pitcher_id <- as.integer(pitcher_id); tonight <- as.integer(tonight)
  sets <- c("data/clean/pitches", "data/clean/postseason_2026/pitches")
  d <- bind_rows(lapply(sets[dir.exists(sets)], function(s) arrow::open_dataset(s) |>
    filter(pitcher == pitcher_id) |>
    select(game_pk, game_date, pitch_group, release_speed) |> collect() |>
    mutate(game_pk = as.integer(game_pk), game_date = as.Date(game_date)) |>
    filter(game_pk != tonight)))
  last_games <- d |> distinct(game_pk, game_date) |> arrange(desc(game_date)) |> head(VELO_GAMES)
  d |> semi_join(last_games, by = "game_pk") |>
    filter(pitch_group %in% PITCH_GROUPS, !is.na(release_speed)) |>
    group_by(pitch_group) |>
    summarise(n = n(), mu = mean(release_speed), sd_raw = sd(release_speed), .groups = "drop") |>
    mutate(sd_raw = coalesce(sd_raw, 1.2), w = n / (n + MIN_GROUP_PITCHES),
           sd = pmax(sqrt(w * sd_raw^2 + (1 - w) * 1.2^2), SD_FLOOR))
}

check <- function(game_pk, line, over_odds, under_odds) {
  pred_path <- sprintf("data/live/%s_predictions.csv", game_pk)
  if (!file.exists(pred_path)) stop("No live predictions yet for game ", game_pk)
  preds <- read.csv(pred_path, check.names = FALSE)
  cur <- preds[nrow(preds), ]
  feed <- fetch_feed(game_pk)
  speeds <- feed_speeds(feed)
  play <- feed$liveData$plays$currentPlay
  pid <- play$matchup$pitcher$id
  # the pitch about to be thrown, per the feed; refuse to price a stale prediction
  n_thrown <- sum(vapply(play$playEvents, function(ev) isTRUE(ev$isPitch), TRUE))
  next_key <- paste(play$about$atBatIndex, n_thrown + 1, sep = "-")
  if (!identical(cur$key, next_key)) {
    stop(sprintf("Live predictions are at pitch %s but the next pitch is %s; wait for the runner and retry.",
                 cur$key, next_key), call. = FALSE)
  }
  ck <- as.character(pid)
  if (is.null(vh_cache[[ck]])) vh_cache[[ck]] <- velocity_history(pid, game_pk)
  vh <- vh_cache[[ck]]
  # today's offset: earlier pitches tonight versus his recent averages, shrunk to 0
  today <- speeds |> filter(pitcher == pid, !is.na(speed)) |> inner_join(vh, by = "pitch_group")
  off <- sum(today$speed - today$mu) / (nrow(today) + TODAY_SHRINK)
  probs <- unlist(cur[paste0("p_", vh$pitch_group)])
  probs <- probs / sum(probs)
  p_model <- sum(probs * pnorm(line, vh$mu + off, vh$sd, lower.tail = FALSE))

  raw <- american_to_prob(c(over_odds, under_odds))
  p_dk <- raw[1] / sum(raw)                         # vig removed
  ps <- pitcher_scores[match(pid, pitcher_scores$pitcher), ]
  dec <- go_hold(p_model, over_odds, under_odds, on_go_list = ps$go_list, min_ev = MIN_EV)
  ev_over <- dec$ev_over; ev_under <- dec$ev_under; pick <- dec$pick

  row <- data.frame(logged_at = format(Sys.time(), tz = "UTC", usetz = TRUE), game_pk = game_pk,
                    key = cur$key, pitcher = cur$pitcher_name, batter = cur$batter_name, count = cur$count,
                    line = line, over_odds = over_odds, under_odds = under_odds,
                    p_model = round(p_model, 4), p_dk_fair = round(p_dk, 4), dk_hold = round(sum(raw) - 1, 4),
                    ev_over = round(ev_over, 4), ev_under = round(ev_under, 4), pick = pick,
                    today_offset = round(off, 2), speed = NA, won = NA, profit = NA)
  write.table(row, LOG_PATH, sep = ",", row.names = FALSE, append = file.exists(LOG_PATH),
              col.names = !file.exists(LOG_PATH))
  cat(sprintf("%s vs %s, %s count (pitch %s)\n", cur$pitcher_name, cur$batter_name, cur$count, cur$key))
  cat(sprintf("Line %.1f: model over %.1f%%, DraftKings fair over %.1f%% (hold %.1f%%)\n",
              line, 100 * p_model, 100 * p_dk, 100 * (sum(raw) - 1)))
  cat(sprintf("EV over %+.1f%%, under %+.1f%%  ->  %s%s\n", 100 * ev_over, 100 * ev_under,
              if (pick == "hold") "HOLD" else paste("GO", toupper(pick)),
              if (pick == "hold") paste0(" (", dec$reason, ")") else ""))
  cat(sprintf("Pitcher score: %s\n", if (is.na(ps$score)) "not scored"
              else sprintf("%d/100%s", ps$score, if (isTRUE(as.logical(ps$go_list))) ", on the go list" else "")))
}

score <- function(game_pk) {
  log <- read.csv(LOG_PATH)
  speeds <- feed_speeds(fetch_feed(game_pk)) |> mutate(key = paste(at_bat, pitch_number, sep = "-"))
  i <- log$game_pk == game_pk
  log$speed[i] <- speeds$speed[match(log$key[i], speeds$key)]
  done <- i & !is.na(log$speed)
  over <- log$speed > log$line
  log$won[done] <- ifelse(log$pick[done] == "over", over[done],
                          ifelse(log$pick[done] == "under", !over[done], NA))
  pay <- ifelse(log$pick == "over", american_payout(log$over_odds), american_payout(log$under_odds))
  log$profit[done] <- ifelse(is.na(log$won[done]), NA, ifelse(log$won[done], pay[done], -1))
  write.csv(log, LOG_PATH, row.names = FALSE)
  picks <- log[!is.na(log$profit), ]
  cat(sprintf("Logged lines: %d, scored: %d, paper picks: %d, units: %+.2f, ROI: %+.1f%%\n",
              nrow(log), sum(!is.na(log$speed)), nrow(picks), sum(picks$profit),
              if (nrow(picks)) 100 * mean(picks$profit) else NA))
  if (any(!is.na(log$speed))) {
    s <- log[!is.na(log$speed), ]
    y <- as.numeric(s$speed > s$line)
    ll <- function(p) -mean(y * log(p) + (1 - y) * log(1 - p))
    cat(sprintf("Log loss on scored lines: model %.3f, DraftKings %.3f\n", ll(s$p_model), ll(s$p_dk_fair)))
  }
}

args <- commandArgs(trailingOnly = TRUE)
if (length(args) && args[1] == "check" && length(args) == 5) {
  check(args[2], as.numeric(args[3]), as.numeric(args[4]), as.numeric(args[5]))
} else if (length(args) == 2 && args[1] == "watch") {
  con <- file("stdin"); open(con)
  cat("Type: <line> <over_odds> <under_odds>   (q to quit)\n")
  while (length(inp <- readLines(con, n = 1)) && inp != "q") {
    x <- suppressWarnings(as.numeric(strsplit(trimws(inp), "\\s+")[[1]]))
    if (length(x) != 3 || anyNA(x)) { cat("need three numbers, e.g. 93.5 -115 -105\n"); next }
    tryCatch(check(args[2], x[1], x[2], x[3]), error = function(e) cat("error:", conditionMessage(e), "\n"))
  }
} else if (length(args) == 2 && args[1] == "score") {
  score(args[2])
} else {
  stop("Usage: check <game_pk> <line> <over_odds> <under_odds> | watch <game_pk> | score <game_pk>")
}
