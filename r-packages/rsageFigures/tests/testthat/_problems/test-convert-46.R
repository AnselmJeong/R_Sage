# Extracted from test-convert.R:46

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
r <- convert(examples()[["fig-mean-bar"]]$code)
expect_match(r$code, "add_mean_bar()", fixed = TRUE)
expect_match(r$code, "add_sem_errorbar(width = 0.2)", fixed = TRUE)
expect_match(r$code, "adjust_x_axis_title(\"<eb><b3><b4><ec><b6><a9><ec><a0><9c>\")", fixed = TRUE)
bars <- r$checks[r$checks$check == "<eb><a7><89><eb><8c><80> <eb><86><92><ec><9d><b4>", ]
expect_equal(bars$after, "16.96, 20.66")
