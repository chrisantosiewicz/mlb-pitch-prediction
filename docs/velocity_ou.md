# Next-pitch velocity over/under: 2026 paper test

Script: `pipeline/24_velocity_ou.R` (output `data/predictions/velo_ou_2026.rds`). Run 2026-10-23.

## Method

P(speed > line) = sum over pitch groups of P(group) x P(speed > line | pitcher, group).

- **P(group)**: the model's 2026 test probabilities (`pred_2026.parquet`), or a stand-in book's mix.
- **Speed given group**: Normal, with the pitcher's mean and spread for that group over his previous 10 appearances, plus today's offset (earlier pitches this game, shrunk with 15 pitches of weight). Model and books share this part exactly, so any difference comes from pitch-type prediction alone.
- **Stand-in books** (no odds feed carries these markets):
  - *overall mix*: the pitcher's group shares over his last 10 appearances
  - *count-aware mix*: the same, split by ahead / even / behind in the count, shrunk toward the overall mix
- **Lines**: *50/50 line* is the x.5 mph line that makes the count-aware book closest to even money. *Gap line* is the x.5 line halfway between the pitcher's main fastball and his hardest non-fastball (pitchers with at least a 3 mph gap), where pitch type decides the bet.
- **Paper bets**: the book prices its own probability with a 4.5% or 9% margin (about -110/-110 or -120/-120). Bet one unit on a side when the model's EV is above the threshold. ROI intervals bootstrap by game.

## Results (703,127 regular-season 2026 pitches)

| Line | Model log loss | Count-aware book | Overall-mix book |
|---|---|---|---|
| 50/50 | 0.673 | 0.691 | 0.697 |
| Gap | 0.640 | 0.665 | 0.675 |

Paper ROI against the count-aware book at the 9% margin, betting at 5%+ model EV: **+13.5%** on 50/50 lines and **+18.1%** on gap lines (95% intervals within about 0.5 points). The full grid is in the rds.

## How to read this

These numbers are an upper bound. The stand-in books know the pitcher's mix and the count but not the previous pitch, the batter or the game situation, which is where the model gets its edge. DraftKings prices with its own model, and nobody outside DraftKings knows how good it is. Whether there is real money here depends on how DraftKings' prices compare to these stand-ins, and only logged DraftKings prices can answer that.
