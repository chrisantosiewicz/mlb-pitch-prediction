# 2026 World Series test plan, addendum: do pitchers adjust to the hitter? (written before the series)

*Draft written 2026-10-22, to be committed before Game 1 (2026-10-23, Tampa Bay Rays at Milwaukee Brewers). It adds two hypotheses to [preregistration_world_series_2026.md](preregistration_world_series_2026.md); nothing in that file changes. The estimates below come from the exploratory analysis in [batter_adaptation.md](batter_adaptation.md) (2023-2026 regular seasons, 2025-26 postseasons through the 2026 LCS), which has not seen a World Series pitch.*

## What is frozen

- **Expected fastball share** for every pitch: the frozen app xgboost (`models/final_xgboost.ubj`, md5 `6eb863a994e8…`), summed over four-seam, sinker and cutter. It already knows the count, sequence, situation, the pitcher's mix and the batter layer (how pitchers have attacked this hitter before). The residual (fastball thrown 0/1 minus expected share) therefore measures adjustment *beyond* what the model already knows about this hitter.
- **Hitter's fastball edge**: his xwOBA on plate appearances ending on a fastball minus his xwOBA on plate appearances ending on a breaking ball or offspeed pitch. It uses all 2026 games *before* the current game (regular season, earlier postseason and earlier World Series games), each side shrunk toward the 2025 league rate with 60 PA of league average.
- **Fastball damage earlier in the series**: his xwOBA on plate appearances ending on a fastball in *earlier World Series games*, shrunk toward the 2025 league fastball rate with 10 PA of league average, minus that league rate.
- Effects are in percentage points of fastball share per +0.100 xwOBA, from least squares with count fixed effects (12 counts). Code: `R/batter_adaptation.R`, with the same functions and constants as the exploratory analysis.

## Hypotheses

Both estimate columns use exactly the statistic in the table and the frozen xgboost expectation, quoted to two decimals as printed in the source tables; they are the rows labeled "Postseasons pooled" / "Regular seasons pooled" (HB1) and "with season edge (WS addendum HB2 form)" (HB2) in [batter_adaptation.md](batter_adaptation.md). The regular-season columns use 2025-26 only, the seasons where xgboost is out of sample.

| id | hypothesis | statistic | 2025-26 postseason estimate (95%) | 2025-26 regular-season estimate (95%) |
|---|---|---|---|---|
| HB1 | Hitters with a fastball edge get fewer fastballs than the model expects | slope of the fastball residual on his fastball edge, all World Series pitches | −5.24 pts (−7.62 to −2.68) | −4.26 pts (−4.65 to −3.85) |
| HB2 | A hitter who did damage on fastballs earlier in the series gets fewer fastballs later in it | slope of the fastball residual on his fastball damage earlier in the series, games 2+, controlling for his fastball edge (two regressors, no placebo term) | −3.15 pts (−4.45 to −1.76) | −1.82 pts (−2.07 to −1.58) |

For HB2 the exploratory analysis also ran a version with a placebo term: damage in the hitter's *previous* series against a different opponent. That version gives −3.07 pts (−4.35 to −1.78) in the postseason and −1.83 pts (−2.09 to −1.60) in the 2025-26 regular season for the damage term. The placebo itself is near zero: −0.13 pts (−0.33 to +0.06) in the regular season, and −1.33 pts (−2.92 to +0.76) in the postseason. So the reaction is to this series, not just to a hot hitter. The placebo term is not part of HB2, because a single World Series has too little data for three regressors.

## Decision rule (series alone)

Same wording as the main pre-registration. Intervals are 95% from 500 bootstrap draws resampling hitters, since one series has too few games to resample games.
- **Supported**: the interval excludes zero below it.
- **Contradicted**: the interval excludes zero above it.
- Otherwise **not decided** (leaning yes or no by sign).

HB2 needs at least 2 games, and the running scoreboard shows "too early" before Game 3.

## Power

Expected standard errors come from drawing 4 or 7 games at a time from the 82 earlier postseason games (2,000 draws). Power is the chance of "supported" if the true effect equals the 2025-26 postseason estimate.

| id | SE, 4 games | power, 4 games | SE, 7 games | power, 7 games | what the series can do |
|---|---|---|---|---|---|
| HB1 | 4.7 pts | 20% | 3.5 pts | 32% | only adds to pooled |
| HB2 | 3.8 pts | 12% | 2.5 pts | 22% | only adds to pooled |

Neither hypothesis can be decided by the World Series alone. "Not decided" is the expected outcome, and it is not evidence against them.

## Pooled update (pre-specified)

After the series, both statistics are re-estimated on the 2025 postseason, the 2026 postseason through the LCS, and the 2026 World Series together, with count fixed effects as above. HB1 resamples hitters within season. HB2 resamples series (22 series: 21 earlier postseason series plus the World Series). The same decision rule applies, and the pooled result is the answer for both hypotheses.

## Not part of any decision (exploratory)

Fastball location (in-zone, edge, height, distance away from the hitter), the same tests with wOBA or OPS instead of xwOBA, and per-hitter examples on the LinkedIn cards. In the exploratory analysis, hitters with a fastball edge got fastballs slightly lower and farther away in the regular season; neither location effect was distinguishable from zero in the postseason.

## What will not change

The statistics, the shrinkage (60 PA for the edge, 10 PA for series damage), the 2025 league rates used as shrinkage targets, count fixed effects, 500 bootstrap draws and the frozen model listed above.
