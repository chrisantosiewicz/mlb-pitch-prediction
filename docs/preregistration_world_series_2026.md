# 2026 World Series test plan (written before the series)

*Written 2026-10-20 and committed before any World Series pitch exists. Game 1 is 2026-10-23 (Tampa Bay Rays at Milwaukee Brewers, American Family Field). The git history shows this file existed before the first pitch. Anything added after Game 1 starts is labeled exploratory.*

## Why

[postseason_2026_results.md](postseason_2026_results.md) found five things in the 2025 and 2026 (through the LCS) postseasons. The World Series is a fresh, untouched sample for checking them. Nothing below changes after the series starts.

## What is frozen

- **Models:** the 2026 test models, refit on 2023-2025 and unchanged since 2026-10-08. The app xgboost is `models/final_xgboost.ubj` (md5 `6eb863a994e8…`). The comparison mixes are L1 (prior seasons) and L3 (prior + current form + platoon tilt), with settings from `models/mixes.json` (md5 `c84ad4c3fec3…`) and the batter layer from `models/batter.json` (md5 `e97e245a87bc…`). No retraining, tuning or threshold changes during the series.
- **Exploratory, not part of any decision:** the in-game xgboost used by the live tracker (`models/final_xgboost_ingame.ubj`, md5 `5592e940d32b…`) and the logistic models are scored and reported. Per-game cards and "notable at-bat" picks are illustration, not evidence.
- **Data:** each game is pulled, cleaned and featurized with the same code as `pipeline/20_postseason.R`. L1 uses 2023-2025. L2/L3, relabel repair, the mix-change flag and the batter layer use the 2026 regular season plus only *earlier* postseason games, including earlier World Series games. Previous-pitch features stay within the plate appearance. A provisional version from the MLB live feed may be scored right after a game. The official numbers always use the Savant pull, which replaces the feed version once available.

## Hypotheses

The "2025-26 estimate" column is the pooled earlier-postseason value: 82 games, 24,089 pitches, the 2026 games through the LCS only. The "reference" is the regular-season value the World Series is compared against, computed here for the two World Series rosters. The 25 pitchers on the active rosters on 2026-10-20 include 22 with 2026 postseason pitches; the provisional reference weights them by those postseason pitch shares.

| id | hypothesis | statistic | 2025-26 estimate | reference (WS rosters, 2026 regular season) |
|---|---|---|---|---|
| H1 | Starters throw a smaller share of their team's pitches | starters' share of team pitches, WS minus the same two teams' regular season | 48.6% vs 57.9% (−9.4 pts) | TB 55.5%, MIL 56.0% |
| H2 | Starts are shorter | pitches per start minus that starter's regular-season average (starters with 3+ regular-season starts) | −11.2 pitches | per starter, e.g. Peralta 92.5, Rasmussen 88.7, Misiorowski 88.2, Henderson 83.6, Martinez 81.4 |
| H3 | Fewer four-seamers than the model predicts | four-seam share, actual minus xgboost predicted | −1.6 pts | −0.0 pts |
| H3b | More breaking balls and offspeed than predicted | breaking + offspeed share, actual minus predicted | +1.3 pts | −0.8 pts |
| H4a | xgboost beats L3 (his usual mix) | log loss per pitch, xgboost minus L3 | −0.076 | −0.088 |
| H4b | xgboost beats L1 (his prior-season mix) | log loss per pitch, xgboost minus L1 | −0.334 | −0.308 |
| H4c | xgboost's edge over L3 is smaller than in the regular season | gain over L3, WS minus the same pitchers' regular season (reweighted to WS pitch shares) | −0.020 | regular-season gain +0.088 |
| H5 | Four-seamers are over-predicted (calibration gap) | four-seam calibration error (10 bins) minus the error a perfectly calibrated model shows on the same predictions | +1.05 pts | regular-season calibration error 1.0 pts (raw) |

The final reference is recomputed after the series exactly as in `20_postseason.R`. It uses the pitchers who actually pitched in the World Series, with each pitcher's regular-season pitches reweighted to his World Series pitch share; H1 uses the two teams' regular seasons and H2 each starter's own regular-season starts.

## Decision rule (series alone)

- Intervals are 95%, from 500 bootstrap draws that resample World Series games. H4c and H1 resample World Series games and regular-season games independently.
- **Supported**: the interval excludes zero in the predicted direction. **Contradicted**: the interval excludes zero in the opposite direction. Otherwise **not decided**, reported as "leaning yes" or "leaning no" by the sign of the estimate.
- **H5** is supported if fewer than 5% of 500 perfectly calibrated draws (outcomes simulated from the model's own four-seam probabilities) reach the observed calibration error, AND the model's mean predicted four-seam share is above the actual share.

## Power: what one series can and cannot decide

Expected standard errors come from drawing 4 or 7 games at a time from the 82 earlier postseason games (2,000 draws; about 1,150 pitches for 4 games and 2,025 for 7). Power is the chance of "supported" if the true effect equals the 2025-26 estimate.

| id | SE, 4 games | power, 4 games | SE, 7 games | power, 7 games | what the series can do |
|---|---|---|---|---|---|
| H1 | 7.4 pts | 25% | 5.5 pts | 40% | adds to pooled; unlikely to decide alone |
| H2 | 7.7 pitches | 30% | 6.1 pitches | 45% | may decide in a long series; mainly adds to pooled |
| H3 | 2.0 pts | 12% | 1.5 pts | 19% | only adds to pooled |
| H3b | 2.3 pts | 8% | 1.7 pts | 11% | only adds to pooled |
| H4a | 0.021 | 95% | 0.016 | >99% | series alone can decide |
| H4b | 0.070 | >99% | 0.056 | >99% | series alone can decide |
| H4c | 0.021 | 15% | 0.016 | 24% | only adds to pooled |
| H5 | 1.4 pts | 12% | 1.1 pts | 16% | only adds to pooled |

So the series alone can test only whether the model still beats both mixes (H4a, H4b). The behavioral hypotheses (H1-H3, H4c, H5) are mostly far too noisy in 4-7 games. A "not decided" result on them is the expected outcome and is not evidence against them.

## Pooled update (pre-specified)

After the series, every hypothesis is re-estimated on three postseason sets: 2025; 2026 Wild Card through LCS; and the 2026 World Series. The bootstrap resamples games within season, with 2025 and 2026 as the two strata, and the same statistics and decision rule apply. This pooled result, not the series alone, is the answer for H1-H3, H4c and H5. It is reported next to the 2025-26 estimate above, so the series' contribution is visible.

## Running scoreboard (during the series)

`docs/world_series_tracker.md` shows each hypothesis after every game: estimate, interval and status.

- **Too early**: fewer than 2 games played.
- **On track**: the series-to-date estimate points in the predicted direction.
- **Off track**: it points the other way.

The status is a running description only. The decision rule above is applied once, after the last game.

## What will not change

The statistics, reference definitions, decision rules, minimum-starts filter (3), bin count (10), bootstrap draws (500) and the frozen model files listed above. If the series is shortened or a game is suspended, completed games are scored as they are.

*Numbers in this file: `pipeline/21_world_series_prereg.R` (from the caches written by `pipeline/20_postseason.R`), output in `data/predictions/ws_prereg.rds`.*
