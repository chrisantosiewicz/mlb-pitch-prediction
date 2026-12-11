# Next-pitch velocity over/under: the speed and accuracy floor

Scripts: `pipeline/26_velo_latency.R` (speed), `pipeline/24_velocity_ou.R` (accuracy, `methods` and `family` tables in `data/predictions/velo_ou_2026.rds`), `pipeline/27_feed_lag_logger.R` (live feed lag). Run 2026-12-10, offseason: speed is measured on this PC against the public MLB feed for finished games, accuracy on all 703,127 regular-season 2026 pitches (out of sample: the model was trained through 2025, velocity inputs use only earlier games and earlier pitches today).

## Bottom line

- **Compute is not the bottleneck.** From the moment the feed shows a pitch, the fast path prices the next pitch in about 75 ms (trimmed fetch 68 ms, parse 2 ms, P(over) 0.006 ms). The full in-game XGBoost model costs 26 ms per state, and all 40 possible next states (8 pitch types x 5 results) can be scored in about 1 s while the current pitch is still in flight (4 s from release to result). So the best model costs nothing in latency.
- **The current runner is too slow to use.** Live during the postseason it posted each prediction a median 21.7 s after the previous pitch's result, which was 1.1 s *after* the next pitch was already thrown; 54% of predictions came too late. The cause is the design (8 s polls, an 826 KB feed, and a 1 s rebuild of the whole game on every poll), not the model.
- **The accuracy floor is pitch type, not speed.** If you knew the pitch type, the over/under on a 50/50 line is right 92% of the time. The model gets 58%; a pitcher-by-count lookup table gets 52%. Every point of edge is in predicting the family.
- **Best simulation method: the analytic mixture.** P(over) = sum over pitch types of P(type) x P(speed > line | pitcher, type), with a Normal speed per type. An empirical residual shape adds nothing, Monte Carlo with 100 draws is worse, and with 1,000 draws it only matches the analytic answer at 100x the cost.
- **Unmeasured: the public feed's own lag.** Only a live game can show how long after MLB's endTime the public feed carries the pitch. The runner's record suggests something like 10 to 15 s, which would leave only a few seconds before the next pitch. `27_feed_lag_logger.R` measures it to the second on the first spring training game.

## Speed

Time between pitches, from the feed's own timestamps (1,476 pitches, 5 postseason games):

| Stage | Median |
|---|---|
| Release (startTime) to result and speed posted (endTime) | 4.0 s |
| Result posted to next release | 18.6 s (10th percentile 12.0 s, 90th 66 s) |

Each step of feed to prediction (median of 20 runs, p90 in brackets):

| Step | Current runner | Fast path |
|---|---|---|
| Wait for the next poll (half the interval) | 4 s (8 s polls) | 0.5 s (1 s polls) |
| Fetch the feed | 695 ms (707), 826 KB full feed | 68 ms (139), 77 KB with `fields=` |
| Parse JSON | 25 ms | 1.7 ms |
| Rebuild game state | 1,004 ms (every pitch, every poll) | ~0 (update with the one new pitch) |
| Pitch-type model | 26 ms (in-game XGBoost, one state) | 0 at post time (all 40 next states pre-scored during the 4 s the pitch is in flight) |
| P(over) for a line | 0.006 ms analytic | 0.006 ms analytic (Monte Carlo 10k draws: 0.65 ms) |
| **Total after the feed shows the pitch** | **about 5.7 s** | **about 0.6 s, of which 0.5 s is poll timing** |

The fast path's remaining floor is the poll interval and the public feed. Polling faster than once a second buys little against a feed that updates every few seconds, and a 70 ms fetch is already near the network round trip.

The runner's real record (1,133 live predictions): median 21.7 s from the previous pitch's endTime to the prediction (10th percentile 12.0 s), median headroom before the next release -1.1 s. Its own delay accounts for roughly 6 s of that; the rest is the public feed trailing MLB's endTime, which is why that lag is the number to measure next.

## Accuracy

Three line types stand in for DraftKings (no history of its lines exists):

- **50/50 line**: the x.5 line where a pitcher-by-count lookup book is closest to even money.
- **Family line** (how DraftKings sets it, per Chris): the x.5 line at the expected speed of the family the book thinks is coming, so it sits low when off-speed is expected and high when a fastball is. Unders hit 61.5% here, because the line sits at the top of the predicted family.
- **Gap line**: halfway between the pitcher's main fastball and his hardest non-fastball (pitchers with a 3+ mph gap), where pitch type decides the bet.

Hit rate (side with P > 0.5) and log loss, 2026:

| Tier | Cost per pitch | 50/50 | Family line | Gap line |
|---|---|---|---|---|
| Lookup: pitcher's overall mix | ~0 | 51.3%, 0.697 | 69.8%, 0.595 | 57.2%, 0.675 |
| Lookup: pitcher x count mix | ~0 | 52.2%, 0.691 | 69.8%, 0.594 | 58.9%, 0.665 |
| Model (XGBoost pitch type) + analytic Normal | 26 ms, pre-scorable | **58.0%, 0.673** | **70.4%, 0.586** | **62.4%, 0.640** |
| Oracle: knows the pitch type (ceiling) | | 92.1%, 0.182 | 85.1%, 0.279 | 98.3%, 0.049 |

By what was actually thrown, on 50/50 lines the model is right 56.8% on fastballs and 59.4% on breaking and off-speed pitches (lookup: 53.9% and 50.2%).

Family prediction itself (fastball or not): model 64.2% right (log loss 0.619), count lookup 61.2% (0.649), overall lookup 59.3% (0.661).

P(over) methods, model probabilities, 50/50 line (log loss / calibration error):

| Method | Log loss | ECE | Cost |
|---|---|---|---|
| Analytic Normal mixture | 0.673 | 0.017 | 0.006 ms |
| Empirical residual shape (fit on 2025) | 0.673 | 0.017 | not timed (a table lookup) |
| Monte Carlo, 100 draws | 0.678 | 0.029 | ~0.01 ms |
| Monte Carlo, 1,000 draws | 0.673 | 0.018 | ~0.07 ms |

Monte Carlo costs are scaled from the timed 10,000-draw run. Its accuracy rows use the exact sampling error of k draws (Binomial(k, p)/k around the analytic value), which is what simulating would give.

## How to read this

- The family line is the hardest to beat: it already encodes the book's family call, so the model's edge there is 0.6 points of hit rate. Against a book as good as the count lookup, the edge lives on 50/50 and gap-style lines. How DraftKings' real lines compare is still unknown; `25_dk_velo_check.R` logs them for that.
- Accuracy numbers use the original pre-game model's 2026 test probabilities (`pred_2026.parquet`); timing uses the in-game model, the heavier of the two.
- These are hit rates against stand-in books with no margin. DraftKings charges vig, so a hit rate near 52.4% at -110 is break-even.

## Next

1. Run `Rscript pipeline/27_feed_lag_logger.R <gamePk>` on the first spring training game (late February 2027) to measure the public feed's lag.
2. Rebuild the live runner on the fast path: 1 s trimmed polls, incremental state, the 40 next states pre-scored while each pitch is in flight, analytic P(over) for any line posted.
