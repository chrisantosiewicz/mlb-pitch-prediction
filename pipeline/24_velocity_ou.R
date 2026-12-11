# 24_velocity_ou.R ------------------------------------------------------------
# Would the next-pitch model beat a sportsbook's next-pitch velocity
# over/under? Scores the 2026 test pitches only. No odds data exists for these
# markets, so the "book" is a stand-in built from the same velocity inputs and a
# simpler pitch mix; the only difference between model and book is the
# pitch-type probabilities.
#
# P(speed > line) = sum_g p_g * P(speed > line | pitcher, group g)
#   p_g:  model (pred_2026.parquet) or book mix
#   speed | group ~ Normal(mu_g + today's offset, sd_g), all causal
#
# Writes data/predictions/velo_ou_2026.rds and docs/velocity_ou.md.

suppressPackageStartupMessages({
  library(dplyr)
  library(arrow)
})
source("R/constants.R")

VELO_GAMES <- 10        # prior appearances used for velocity and mix
SD_FLOOR <- 0.6         # mph; minimum spread per pitcher x group
MIN_GROUP_PITCHES <- 15 # below this, a group's velocity is shrunk to league spread
TODAY_SHRINK <- 15      # pitches; shrinkage of today's velocity offset
COUNT_SHRINK <- 30      # pitches; count-bucket mix shrunk toward overall mix
HOLDS <- c(0.045, 0.09) # book margins: about -110/-110 and -120/-120
EDGES <- c(0, 0.03, 0.05, 0.10)
set.seed(2026)

pitches <- open_dataset("data/clean/pitches") |>
  filter(game_year %in% c(2025L, 2026L), game_type == "R") |>
  select(game_pk, game_date, game_year, pitcher, pa_id, pitch_number,
         pitcher_game_pitch_no, balls, strikes, pitch_group, release_speed) |>
  collect() |>
  filter(!is.na(pitch_group), pitch_group %in% PITCH_GROUPS) |>
  mutate(bucket = case_when(balls > strikes ~ "behind",
                            strikes > balls ~ "ahead", TRUE ~ "even"))

# ---- rolling per-appearance history (strictly before this game) ----
games <- pitches |> distinct(pitcher, game_pk, game_date) |>
  arrange(pitcher, game_date, game_pk) |>
  group_by(pitcher) |> mutate(app_no = row_number()) |> ungroup()
pitches <- inner_join(pitches, games, by = c("pitcher", "game_pk", "game_date"))

roll_prev <- function(x, k) {
  cs <- cumsum(x)
  prev <- dplyr::lag(cs, 1, default = 0)
  prev - dplyr::lag(cs, k + 1, default = 0)
}

# every pitcher x group x appearance, so missing groups count as zero
grid <- tidyr::expand_grid(games, pitch_group = PITCH_GROUPS)
by_game <- pitches |>
  group_by(pitcher, app_no, pitch_group) |>
  summarise(n = n(), nv = sum(!is.na(release_speed)),
            s1 = sum(release_speed, na.rm = TRUE), s2 = sum(release_speed^2, na.rm = TRUE),
            .groups = "drop")
hist <- grid |>
  left_join(by_game, by = c("pitcher", "app_no", "pitch_group")) |>
  mutate(across(c(n, nv, s1, s2), ~ coalesce(.x, 0))) |>
  arrange(pitcher, pitch_group, app_no) |>
  group_by(pitcher, pitch_group) |>
  mutate(h_n = roll_prev(n, VELO_GAMES), h_nv = roll_prev(nv, VELO_GAMES),
         h_s1 = roll_prev(s1, VELO_GAMES), h_s2 = roll_prev(s2, VELO_GAMES)) |>
  ungroup() |>
  mutate(mu = h_s1 / h_nv, sd_raw = sqrt(pmax(h_s2 / h_nv - mu^2, 0)))

league_sd <- hist |> filter(h_nv >= 50) |> group_by(pitch_group) |>
  summarise(lsd = median(sd_raw), .groups = "drop")
hist <- hist |> left_join(league_sd, by = "pitch_group") |>
  mutate(w = h_nv / (h_nv + MIN_GROUP_PITCHES),
         sd = pmax(sqrt(w * sd_raw^2 + (1 - w) * lsd^2), SD_FLOOR),
         sd = ifelse(h_nv == 0, NA, sd)) |>
  group_by(pitcher, app_no) |>
  mutate(mix_a = h_n / sum(h_n)) |> ungroup() |>
  select(pitcher, app_no, pitch_group, mu, sd, mix_a, h_n)

# count-aware mix: same window, by count bucket, shrunk toward the overall mix
by_bucket <- pitches |> count(pitcher, app_no, bucket, pitch_group, name = "nb")
grid_b <- tidyr::expand_grid(games, bucket = c("ahead", "even", "behind"), pitch_group = PITCH_GROUPS)
mix_b <- grid_b |>
  left_join(by_bucket, by = c("pitcher", "app_no", "bucket", "pitch_group")) |>
  mutate(nb = coalesce(nb, 0L)) |>
  arrange(pitcher, bucket, pitch_group, app_no) |>
  group_by(pitcher, bucket, pitch_group) |>
  mutate(h_nb = roll_prev(nb, VELO_GAMES)) |> ungroup() |>
  group_by(pitcher, app_no, bucket) |> mutate(tot_b = sum(h_nb)) |> ungroup() |>
  select(pitcher, app_no, bucket, pitch_group, h_nb, tot_b)

# ---- today's velocity offset (earlier pitches this game, shrunk to 0) ----
pitches <- pitches |>
  left_join(select(hist, pitcher, app_no, pitch_group, mu), by = c("pitcher", "app_no", "pitch_group")) |>
  arrange(pitcher, game_pk, pitcher_game_pitch_no) |>
  group_by(pitcher, game_pk) |>
  mutate(resid = ifelse(is.na(release_speed) | is.na(mu), 0, release_speed - mu),
         has = as.numeric(!is.na(release_speed) & !is.na(mu)),
         off = dplyr::lag(cumsum(resid), default = 0) /
               (dplyr::lag(cumsum(has), default = 0) + TODAY_SHRINK)) |>
  ungroup() |> select(-mu, -resid, -has)

# ---- 2026 test pitches with model probabilities ----
pred <- read_parquet("data/predictions/pred_2026.parquet")
test <- pitches |> filter(game_year == 2026L, !is.na(release_speed)) |>
  inner_join(select(pred, game_pk, pa_id, pitch_number, starts_with("prob_")),
             by = c("game_pk", "pa_id", "pitch_number")) |>
  mutate(row = row_number())

long <- test |>
  select(row, pitcher, app_no, bucket, off, starts_with("prob_")) |>
  tidyr::pivot_longer(starts_with("prob_"), names_to = "pitch_group", values_to = "p_model",
                      names_prefix = "prob_") |>
  left_join(hist, by = c("pitcher", "app_no", "pitch_group")) |>
  left_join(mix_b, by = c("pitcher", "app_no", "bucket", "pitch_group")) |>
  filter(!is.na(mu)) |>                         # groups with no velocity history drop out
  mutate(mix_b = (h_nb + COUNT_SHRINK * mix_a) / (tot_b + COUNT_SHRINK)) |>
  group_by(row) |>
  mutate(p_model = p_model / sum(p_model), mix_a = mix_a / sum(mix_a), mix_b = mix_b / sum(mix_b),
         mu = mu + off) |>
  ungroup()

rows <- sort(unique(long$row))
long <- long |> mutate(row_idx = match(row, rows))
y_speed <- test$release_speed[rows]
game <- test$game_pk[rows]

# P(over L) for every row at once; line holds one value per row
p_over <- function(line, w) {
  p <- long[[w]] * pnorm(line[long$row_idx], long$mu, long$sd, lower.tail = FALSE)
  as.vector(rowsum(p, long$row_idx, reorder = TRUE))
}

# Line A, "50/50": the x.5 line that puts the count-aware book closest to even.
# Line B, "gap": the x.5 line halfway between the pitcher's main fastball and
# his hardest non-fastball, where pitch type decides the bet.
book_mean <- as.vector(rowsum(long$mix_b * long$mu, long$row_idx, reorder = TRUE))
base <- floor(book_mean) + 0.5
line_even <- base
best_gap <- rep(Inf, length(base))
for (j in -8:8) {
  L <- base + j
  gap <- abs(p_over(L, "mix_b") - 0.5)
  better <- gap < best_gap
  line_even[better] <- L[better]
  best_gap[better] <- gap[better]
}

gap_tbl <- long |> mutate(fam = PITCH_FAMILY[pitch_group]) |> group_by(row_idx) |>
  summarise(fb = { i <- fam == "FB"; if (any(i)) mu[i][which.max(mix_a[i])] else NA_real_ },
            nonfb = { i <- fam != "FB"; if (any(i)) max(mu[i]) else NA_real_ }, .groups = "drop") |>
  arrange(row_idx)
line_gap <- floor((gap_tbl$fb + gap_tbl$nonfb) / 2) + 0.5
has_gap <- !is.na(line_gap) & (gap_tbl$fb - gap_tbl$nonfb) >= 3
line_gap[!has_gap] <- line_even[!has_gap]

score <- function(line, keep, label) {
  y <- as.numeric(y_speed > line)
  probs <- list(model = p_over(line, "p_model"), `book: count-aware mix` = p_over(line, "mix_b"),
                `book: overall mix` = p_over(line, "mix_a"))
  probs <- lapply(probs, function(p) pmin(pmax(p, 1e-4), 1 - 1e-4))
  metrics <- bind_rows(lapply(names(probs), function(m) {
    p <- probs[[m]][keep]; yy <- y[keep]
    tibble(lines = label, model = m, pitches = length(yy), over_rate = mean(yy),
           log_loss = -mean(yy * log(p) + (1 - yy) * log(1 - p)), brier = mean((p - yy)^2))
  }))
  list(y = y, probs = probs, metrics = metrics)
}

# Paper betting: the book prices its own fair probability with a multiplicative
# margin. One unit on whichever side the model rates above the edge threshold.
bet_sim <- function(sc, keep, label, book = "book: count-aware mix") {
  pm <- sc$probs$model; pb <- sc$probs[[book]]; y <- sc$y
  bind_rows(lapply(HOLDS, function(h) bind_rows(lapply(EDGES, function(e) {
    ev_over <- pm / (pb * (1 + h)) - 1
    ev_under <- (1 - pm) / ((1 - pb) * (1 + h)) - 1
    over <- ev_over >= ev_under
    ev <- pmax(ev_over, ev_under)
    bet <- keep & ev > e
    win <- ifelse(over, y == 1, y == 0)
    odds <- ifelse(over, 1 / (pb * (1 + h)), 1 / ((1 - pb) * (1 + h)))
    pnl <- ifelse(win, odds - 1, -1)[bet]
    by_g <- tapply(pnl, game[bet], sum); n_g <- tapply(pnl, game[bet], length)
    boot <- if (length(pnl)) replicate(500, { s <- sample(length(by_g), replace = TRUE)
                                              sum(by_g[s]) / sum(n_g[s]) }) else NA
    tibble(lines = label, book = book, hold = h, min_edge = e, bets = sum(bet),
           share_bet = mean(bet[keep]), avg_model_ev = mean(ev[bet]), roi = mean(pnl),
           roi_lo = unname(quantile(boot, 0.025, na.rm = TRUE)),
           roi_hi = unname(quantile(boot, 0.975, na.rm = TRUE)))
  }))))
}

all_rows <- rep(TRUE, length(rows))
sc_even <- score(line_even, all_rows, "50/50 line")
sc_gap <- score(line_gap, has_gap, "gap line")
metrics <- bind_rows(sc_even$metrics, sc_gap$metrics)
bets <- bind_rows(bet_sim(sc_even, all_rows, "50/50 line"),
                  bet_sim(sc_gap, has_gap, "gap line"),
                  bet_sim(sc_gap, has_gap, "gap line", "book: overall mix"))

# ---- speed vs accuracy: how P(over) is built, and how good each tier is ----
# Tiers: lookup tables (overall mix, count-aware mix), the full model, and an
# oracle that knows the pitch type (the ceiling for any pitch-type model).
# Ways to turn a mix into P(over): analytic Normal mixture, the same with an
# empirical residual shape (2025 residuals, so out of sample), and Monte Carlo
# (k draws; its error is exactly Binomial(k, p) / k around the analytic value).
actual <- test$pitch_group[rows]
long$p_oracle <- as.numeric(long$pitch_group == actual[long$row_idx])
has_actual <- as.vector(rowsum(long$p_oracle, long$row_idx, reorder = TRUE)) > 0

z25 <- pitches |> filter(game_year == 2025L, !is.na(release_speed)) |>
  inner_join(select(hist, pitcher, app_no, pitch_group, mu, sd), by = c("pitcher", "app_no", "pitch_group")) |>
  filter(!is.na(mu)) |> mutate(z = (release_speed - mu - off) / sd)
emp_cdf <- lapply(split(z25$z, z25$pitch_group), ecdf)
grp_idx <- split(seq_len(nrow(long)), long$pitch_group)

p_over_by <- function(line, w, dist = "normal") {
  z <- (line[long$row_idx] - long$mu) / long$sd
  tail <- if (dist == "normal") pnorm(z, lower.tail = FALSE) else {
    out <- numeric(length(z))
    for (g in names(grp_idx)) out[grp_idx[[g]]] <- 1 - emp_cdf[[g]](z[grp_idx[[g]]])
    out
  }
  as.vector(rowsum(long[[w]] * tail, long$row_idx, reorder = TRUE))
}

# Family-anchored line (how Chris describes DraftKings): the x.5 line at the
# expected speed of the family the book thinks is coming, so it sits low when
# off-speed is expected and high when a fastball is.
fam_tbl <- long |> mutate(fam = PITCH_FAMILY[pitch_group]) |>
  group_by(row_idx, fam) |> summarise(pf = sum(mix_b), m = sum(mix_b * mu) / sum(mix_b), .groups = "drop") |>
  group_by(row_idx) |> slice_max(pf, n = 1, with_ties = FALSE) |> ungroup() |> arrange(row_idx)
line_fam <- floor(fam_tbl$m) + 0.5
actual_fam <- PITCH_FAMILY[actual]

clip <- function(p) pmin(pmax(p, 1e-4), 1 - 1e-4)
ece <- function(p, y) { b <- cut(p, seq(0, 1, 0.1), include.lowest = TRUE)
  sum(tapply(p - y, b, function(x) abs(mean(x)) * length(x)), na.rm = TRUE) / length(y) }
compare_methods <- function(line, keep, label) {
  y <- as.numeric(y_speed > line)
  pm <- p_over_by(line, "p_model")
  probs <- list(`lookup: overall mix` = p_over_by(line, "mix_a"),
                `lookup: count-aware mix` = p_over_by(line, "mix_b"),
                `model: analytic Normal` = pm,
                `model: empirical shape` = p_over_by(line, "p_model", "empirical"),
                `model: Monte Carlo k=100` = rbinom(length(pm), 100, pm) / 100,
                `model: Monte Carlo k=1000` = rbinom(length(pm), 1000, pm) / 1000,
                `oracle: analytic Normal` = p_over_by(line, "p_oracle"),
                `oracle: empirical shape` = p_over_by(line, "p_oracle", "empirical"))
  bind_rows(lapply(names(probs), function(m) {
    k <- keep & (!grepl("^oracle", m) | has_actual)
    p <- clip(probs[[m]][k]); yy <- y[k]; fam <- actual_fam[k]
    ll <- -(yy * log(p) + (1 - yy) * log(1 - p)); hit <- (p > 0.5) == (yy == 1)
    tibble(lines = label, method = m, pitches = length(yy), over_rate = mean(yy),
           log_loss = mean(ll), brier = mean((p - yy)^2), hit_rate = mean(hit), ece = ece(p, yy),
           hit_fb = mean(hit[fam == "FB"]), hit_non_fb = mean(hit[fam != "FB"]),
           log_loss_fb = mean(ll[fam == "FB"]), log_loss_non_fb = mean(ll[fam != "FB"]))
  }))
}
methods <- bind_rows(compare_methods(line_even, rep(TRUE, length(rows)), "50/50 line"),
                     compare_methods(line_fam, rep(TRUE, length(rows)), "family line"),
                     compare_methods(line_gap, has_gap, "gap line"))

# family prediction itself: P(fastball) from each tier
fb_prob <- function(w) as.vector(rowsum(long[[w]] * (PITCH_FAMILY[long$pitch_group] == "FB"), long$row_idx, reorder = TRUE))
y_fb <- as.numeric(actual_fam == "FB")
family <- bind_rows(lapply(c(`lookup: overall mix` = "mix_a", `lookup: count-aware mix` = "mix_b", model = "p_model"),
  function(w) { p <- clip(fb_prob(w)); tibble(log_loss = -mean(y_fb * log(p) + (1 - y_fb) * log(1 - p)),
                                               brier = mean((p - y_fb)^2), hit_rate = mean((p > 0.5) == (y_fb == 1))) }),
  .id = "tier")
print(methods, n = Inf, width = Inf)
print(family)

print(metrics, width = Inf)
print(bets, n = Inf, width = Inf)

# per-pitch results, for the pitcher predictability score (pipeline/28_pitcher_score.R)
arrow::write_parquet(tibble(
  game_pk = game, game_date = test$game_date[rows], pitcher = test$pitcher[rows], actual = actual,
  speed = y_speed, line_even = line_even, line_fam = line_fam, line_gap = line_gap, has_gap = has_gap,
  p_model_even = sc_even$probs$model, p_book_even = sc_even$probs$`book: count-aware mix`,
  p_model_fam = p_over_by(line_fam, "p_model"), p_book_fam = p_over_by(line_fam, "mix_b"),
  p_model_gap = sc_gap$probs$model, p_book_gap = sc_gap$probs$`book: count-aware mix`),
  "data/predictions/velo_ou_2026_rows.parquet")
saveRDS(list(metrics = metrics, bets = bets, methods = methods, family = family,
             settings = list(VELO_GAMES = VELO_GAMES, SD_FLOOR = SD_FLOOR, TODAY_SHRINK = TODAY_SHRINK,
                             COUNT_SHRINK = COUNT_SHRINK, HOLDS = HOLDS, EDGES = EDGES),
             created = as.character(Sys.time())),
        "data/predictions/velo_ou_2026.rds")
