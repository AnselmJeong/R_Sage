# Extracted from test-convert.R:78

# setup ------------------------------------------------------------------------
library(testthat)
test_env <- simulate_test_env(package = "rsageFigures", path = "..")
attach(test_env, warn.conflicts = FALSE)

# prequel ----------------------------------------------------------------------
examples <- function() {
  path <- test_path("..", "..", "inst", "examples", "figures.qmd")
  if (!file.exists(path)) path <- system.file("examples", "figures.qmd", package = "rsageFigures")
  lines <- readLines(path, encoding = "UTF-8")
  starts <- grep("^```\\{r\\}", lines)
  ends <- grep("^```$", lines)
  out <- list()
  for (s in starts) {
    body <- lines[(s + 1):(min(ends[ends > s]) - 1)]
    label <- sub("^#\\| label: ", "", body[grepl("^#\\| label:", body)])
    cap <- body[grepl("^#\\| fig-cap:", body)]
    if (!length(cap)) next
    out[[label]] <- list(code = paste(body[!grepl("^#\\|", body)], collapse = "\n"), expect = sub(".*\\((\\w+)[^)]*\\)\\s*$", "\\1", cap))
  }
  out
}

# test -------------------------------------------------------------------------
skip_if_not_installed("tidyplots")
before <- "ggplot2::ggplot(ToothGrowth, ggplot2::aes(supp, len)) + ggplot2::stat_summary(fun = mean, geom = 'bar')"
same <- "ToothGrowth |> tidyplot(x = supp, y = len) |> add_mean_bar()"
wrong <- "ToothGrowth |> tidyplot(x = supp, y = len) |> add_median_bar()"
expect_true(check(before, same)$ok)
r <- check(before, wrong)
expect_false(r$ok)
expect_false(r$checks$ok[r$checks$check == "<eb><a7><89><eb><8c><80> <eb><86><92><ec><9d><b4>"])
