# velo_pick.R -----------------------------------------------------------------
# Go/hold decision for a next-pitch velocity over/under: the model's P(over)
# against the posted American odds, gated by the pitcher's predictability
# score (pipeline/28_pitcher_score.R). Paper only; nothing here places a bet.

american_to_prob <- function(o) ifelse(o < 0, -o / (-o + 100), 100 / (o + 100))
american_payout <- function(o) ifelse(o < 0, 100 / -o, o / 100)   # profit per unit staked

# on_go_list: the pitcher's go_list flag from pitcher_score.csv (NA = not scored, so not gated).
go_hold <- function(p_over, over_odds, under_odds, on_go_list = NA, min_ev = 0.05) {
  stopifnot(p_over >= 0, p_over <= 1, over_odds != 0, under_odds != 0)
  ev_over <- p_over * (1 + american_payout(over_odds)) - 1
  ev_under <- (1 - p_over) * (1 + american_payout(under_odds)) - 1
  side <- if (ev_over >= ev_under) "over" else "under"
  reason <- if (max(ev_over, ev_under) < min_ev) "edge below threshold"
            else if (isFALSE(as.logical(on_go_list))) "pitcher not on the go list"
            else NA_character_
  list(pick = if (is.na(reason)) side else "hold", side = side, ev_over = ev_over, ev_under = ev_under,
       reason = reason)
}
