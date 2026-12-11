# Pitcher predictability score and go/hold picks

Scripts: `pipeline/28_pitcher_score.R` (score), `R/velo_pick.R` (go/hold rule, tested in `tests/testthat/test-velo-pick.R`), `pipeline/25_dk_velo_check.R` (live line check). Output: `data/predictions/pitcher_score.csv`. Built 2026-12-11 from the 2026 regular-season per-pitch results of `pipeline/24_velocity_ou.R`.

## The score

For each pitcher, on family-anchored lines (the line sits at the expected speed of the family the book expects, as DraftKings sets it):

- **edge**: how much better the model's P(over) is than a pitcher-by-count lookup book, as log loss per pitch. It is shrunk toward the league average by sample size, so a reliever with 50 pitches can't top the list on luck.
- **score**: that edge as a percentile from 0 to 100 among the 748 pitchers with 30 or more paper bets.
- **go list**: a score of 60 or higher, the top 40% (303 pitchers).

The csv also has shrunk paper ROI against the stand-in book at a 4.5% margin, the raw ROI, the number of bets and pitches, and the model's hit rate.

## Does it hold up?

I scored pitchers on games before the 2026 All-Star break and judged them only on paper ROI after it.

| First-half score, quintile | Second-half paper ROI, family lines |
|---|---|
| Bottom 20% | -0.2% |
| 20-40% | +5.0% |
| 40-60% | +11.5% |
| 60-80% | +11.1% |
| Top 20% | +17.1% |

Ranking by edge beat ranking by each pitcher's own past ROI. The rank correlation with second-half ROI was 0.29 for edge against 0.20 for ROI on family lines, and edge also won on 50/50 and gap lines. Past ROI is noisier: a few long-odds wins swing it.

All of the ROI figures are against a stand-in book with no knowledge of the previous pitch, the batter or the game situation. Real DraftKings prices will cut every row. What carries over is the order: the bottom of the list made nothing even against the weak book.

## Top of the list (full 2026)

| Pitcher | Team | Score | Edge | Shrunk ROI | Bets |
|---|---|---|---|---|---|
| Garrett Cleavinger | TB | 100 | 0.065 | +39.9% | 450 |
| Shane Smith | CWS | 100 | 0.055 | +31.9% | 121 |
| Corbin Burnes | AZ | 100 | 0.054 | +24.9% | 129 |
| Eric Cerantola | KC | 100 | 0.049 | +34.8% | 73 |
| Paul Blackburn | NYY | 99 | 0.047 | +34.5% | 921 |
| Carlos Vargas | SEA | 99 | 0.045 | +30.4% | 168 |
| Jameson Taillon | CHC | 99 | 0.044 | +28.3% | 874 |
| Tommy Nance | TOR | 99 | 0.044 | +29.7% | 772 |
| Tyler Holton | DET | 99 | 0.043 | +29.7% | 942 |
| Ryan Yarbrough | NYY | 99 | 0.038 | +24.6% | 721 |

At the bottom are Josh Hader, Sean Burke, Aroldis Chapman and Kevin Gausman. Gausman's sides are easy to call (the model hits 76%), but a simple count lookup calls them just as well, so there is no edge over a book.

## Go/hold

`go_hold()` takes the model's P(over), the posted American odds and the pitcher's go-list flag. It returns GO OVER, GO UNDER or HOLD with the reason: an edge under 5% expected value, or a pitcher off the go list. A pitcher with no score is not gated.

Live, keep one session open and type each line as it comes in:

```
Rscript pipeline/25_dk_velo_check.R watch <gamePk>
93.5 -115 -105
```

It prints the pick and logs it to `data/live/dk_velo_log.csv`. `score <gamePk>` grades the log after the game. Velocity tables are cached per pitcher for the session, so each line after a pitcher's first takes about one feed fetch (~0.7 s).

**Limit:** the check uses the live runner's latest prediction and refuses one that is stale. Today's runner (`14_live_game.R`) is often a pitch behind (see `docs/velocity_speed_floor.md`), so the fast-runner rebuild is what makes go/hold usable live. No bets are placed by any of this.
