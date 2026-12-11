source(file.path("..", "..", "R", "velo_pick.R"))

test_that("go_hold picks the side with positive expected value", {
  r <- go_hold(0.62, -110, -110)
  expect_equal(r$pick, "over")
  expect_equal(r$ev_over, 0.62 * (1 + 100 / 110) - 1)
  expect_equal(go_hold(0.35, -110, -110)$pick, "under")
})

test_that("go_hold holds on a thin edge or a pitcher off the go list", {
  expect_equal(go_hold(0.53, -110, -110)$pick, "hold")
  r <- go_hold(0.70, -110, -110, on_go_list = FALSE)
  expect_equal(r$pick, "hold")
  expect_equal(r$reason, "pitcher not on the go list")
  expect_equal(go_hold(0.70, -110, -110, on_go_list = TRUE)$pick, "over")
})

test_that("go_hold rejects impossible inputs", {
  expect_error(go_hold(1.2, -110, -110))
  expect_error(go_hold(0.5, 0, -110))
})
