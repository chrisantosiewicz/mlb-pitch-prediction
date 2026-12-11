# 28_pitcher_score.R ----------------------------------------------------------
# Pitcher predictability score for next-pitch velocity over/unders: which
# pitchers the model reads best. The score is the percentile of the pitcher's
# log-loss edge over a count-aware stand-in book on family-anchored lines,
# shrunk toward the league for sample size (empirical Bayes). Edge beat
# shrunk paper ROI as a ranking out of sample: both were scored on games
# before the All-Star break and judged on paper ROI after it.
#
# Input: data/predictions/velo_ou_2026_rows.parquet (pipeline/24_velocity_ou.R)
# Writes data/predictions/pitcher_score.csv and pitcher_score.rds.
#   Rscript pipeline/28_pitcher_score.R

suppressPackageStartupMessages({
  library(dplyr)
})
source("R/velo_pick.R")

HOLD <- 0.045             # book margin, about -110/-110
MIN_EV <- 0.05            # matches pipeline/25_dk_velo_check.R
SPLIT_DATE <- as.Date("2026-07-14")   # All-Star break
MIN_BETS <- 30            # below this a pitcher is listed but not ranked
GO_SCORE <- 60            # go list: top 40% by score (the two quintiles that held up in the second half)
LINES <- c(family = "fam", even = "even", gap = "gap")

rows <- arrow::read_parquet("data/predictions/velo_ou_2026_rows.parquet") |> mutate(game_date = as.Date(game_date))
names_tbl <- arrow::read_parquet("app/data/players.parquet") |> filter(role == "P") |>
  select(pitcher = player_id, name = full_name, team)

# one row per paper bet at one line type, priced like 24_velocity_ou.R's bet_sim
paper_bets <- function(d, line_type) {
  s <- LINES[[line_type]]
  line <- d[[paste0("line_", s)]]; pm <- d[[paste0("p_model_", s)]]; pb <- d[[paste0("p_book_", s)]]
  pb <- pmin(pmax(pb, 1e-4), 1 - 1e-4)
  keep <- if (s == "gap") d$has_gap else rep(TRUE, nrow(d))
  odds_over <- 1 / (pb * (1 + HOLD)); odds_under <- 1 / ((1 - pb) * (1 + HOLD))
  ev_over <- pm * odds_over - 1; ev_under <- (1 - pm) * odds_under - 1
  over <- ev_over >= ev_under
  bet <- keep & pmax(ev_over, ev_under) > MIN_EV
  win <- ifelse(over, d$speed > line, d$speed <= line)
  y <- as.numeric(d$speed > line)
  ll <- function(p) { p <- pmin(pmax(p, 1e-4), 1 - 1e-4); -(y * log(p) + (1 - y) * log(1 - p)) }
  tibble(pitcher = d$pitcher, game_date = d$game_date, line_type = line_type, keep = keep, bet = bet,
         pnl = ifelse(bet, ifelse(win, ifelse(over, odds_over, odds_under) - 1, -1), NA),
         hit = (pm > 0.5) == (y == 1), gain = ll(pb) - ll(pm))   # log-loss edge over the book, per pitch
}

# Empirical-Bayes shrinkage: between-pitcher variance = observed variance of
# the raw means minus their average sampling variance.
shrink <- function(mean, se2, n, min_n) {
  ok <- n >= min_n & is.finite(se2)
  league <- weighted.mean(mean[ok], n[ok])
  tau2 <- max(var(mean[ok]) - mean(se2[ok]), 1e-6)
  league + tau2 / (tau2 + se2) * (mean - league)
}

score_pitchers <- function(b) {
  b |> filter(keep) |> group_by(pitcher, line_type) |>
    summarise(pitches = n(), bets = sum(bet), roi_raw = if (any(bet)) mean(pnl[bet]) else NA_real_,
              roi_se2 = if (sum(bet) > 1) var(pnl[bet]) / sum(bet) else NA_real_,
              hit_rate = mean(hit), gain_se2 = var(gain) / n(), gain = mean(gain), .groups = "drop") |>
    group_by(line_type) |>
    mutate(roi = shrink(roi_raw, roi_se2, bets, MIN_BETS), edge = shrink(gain, gain_se2, pitches, MIN_BETS)) |>
    ungroup()
}

bets <- bind_rows(lapply(names(LINES), function(l) paper_bets(rows, l)))

# ---- out-of-sample check: score on the first half, judge on the second ----
first <- score_pitchers(filter(bets, game_date < SPLIT_DATE))
second <- bets |> filter(game_date >= SPLIT_DATE, bet) |> group_by(pitcher, line_type) |>
  summarise(bets2 = n(), pnl2 = sum(pnl), .groups = "drop")
check <- first |> filter(bets >= MIN_BETS) |> inner_join(second, by = c("pitcher", "line_type")) |>
  group_by(line_type) |>
  mutate(by_roi = ntile(roi, 5), by_edge = ntile(edge, 5)) |> ungroup()
oos <- bind_rows(lapply(c(`shrunk ROI` = "by_roi", `shrunk log-loss edge` = "by_edge"), function(k)
  check |> group_by(line_type, quintile = .data[[k]]) |>
    summarise(pitchers = n(), bets = sum(bets2), roi_second_half = sum(pnl2) / sum(bets2), .groups = "drop")),
  .id = "ranked_by")
# rank correlation between first-half score and second-half ROI, per pitcher
cors <- check |> group_by(line_type) |>
  summarise(pitchers = n(),
            cor_roi = cor(roi, pnl2 / bets2, method = "spearman"),
            cor_edge = cor(edge, pnl2 / bets2, method = "spearman"), .groups = "drop")

# ---- full-season score, the list to use ----
full <- score_pitchers(bets) |> left_join(names_tbl, by = "pitcher")
ranked <- full |> filter(line_type == "family", bets >= MIN_BETS) |>
  mutate(score = round(100 * percent_rank(edge)), go_list = score >= GO_SCORE) |>
  arrange(desc(edge)) |>
  select(pitcher, name, team, score, edge, roi, roi_raw, bets, pitches, hit_rate, go_list)

print(as.data.frame(cors)); print(as.data.frame(oos)); print(head(as.data.frame(ranked), 25))
write.csv(ranked, "data/predictions/pitcher_score.csv", row.names = FALSE)
saveRDS(list(ranked = ranked, all_lines = full, oos = oos, cors = cors,
             settings = list(GO_SCORE = GO_SCORE, HOLD = HOLD, MIN_EV = MIN_EV, SPLIT_DATE = SPLIT_DATE, MIN_BETS = MIN_BETS),
             created = as.character(Sys.time())), "data/predictions/pitcher_score.rds")
