library(ggplot2)

level_of <- function(r, check) {
  for (c in r$checks) if (identical(c$check, check)) return(c$level)
  NA_character_
}

run_code <- function(code, env = new.env()) {
  exprs <- parse(text = code)
  for (e in exprs) v <- withVisible(eval(e, env))
  env
}

test_that("journal profiles come from the Iris table", {
  p <- journal_profiles()
  expect_setequal(names(p), c("general", "nature", "science", "science-art", "cell"))
  expect_equal(p$nature$widths, c(89, 183))
  expect_equal(p$nature$base_pt, 7)
  expect_equal(p$nature$panel_case, "lower")
  expect_equal(p$science$panel_case, "upper")
  expect_equal(p$general$base_pt, 9)
  expect_true(p$cell$provisional)
})

test_that("a ggplot is redrawn at the journal size and keeps its data", {
  code <- "p <- ggplot(mtcars, aes(wt, mpg)) + geom_point() + geom_smooth(method = 'lm', formula = y ~ x)\np"
  r <- journal(code, list(journal = "nature", width_mm = 89, height_mm = 60, family = "sans"))
  expect_equal(r$status, "ok")
  expect_equal(r$target$assign, "p")
  expect_equal(r$size$width_mm, 89)
  expect_equal(r$chunk_options$`fig-width`, round(89 / 25.4, 2))
  expect_match(r$code, "theme_bw(base_size = 7", fixed = TRUE)
  expect_match(r$code, 'ggsave("figures/figure.pdf", p, width = 89, height = 60', fixed = TRUE)
  expect_equal(level_of(r, "가장 작은 글자"), "ok")
  # Only the look changes: the same numbers are drawn.
  cmp <- compare(capture(code)$plot, r$plot)
  expect_true(cmp$ok)
  # The document code runs on its own (ggsave writes into a temp folder here).
  old <- setwd(tempdir())
  on.exit(setwd(old))
  env <- run_code(r$code)
  expect_true(inherits(get("p", env), "ggplot"))
  expect_true(file.exists(file.path(tempdir(), "figures", "figure.pdf")))
})

test_that("an unassigned figure gets a name, and print() is unwrapped", {
  r <- journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(family = "sans"))
  expect_match(r$code, "^fig <- ggplot\\(mtcars")
  expect_match(r$code, "\nfig\ndir.create", fixed = TRUE)
  r2 <- journal("print(ggplot(mtcars, aes(wt, mpg)) + geom_point())", list(family = "sans"))
  expect_equal(r2$status, "ok")
  expect_match(r2$code, "^fig <- ggplot\\(mtcars, aes\\(wt, mpg\\)\\) \\+ geom_point\\(\\)\n")
})

test_that("checks catch small type, thin lines, small points and tall figures", {
  code <- "ggplot(mtcars, aes(wt, mpg)) + geom_point(size = 0.5) + geom_line(linewidth = 0.05) + annotate('text', x = 3, y = 30, label = 'tiny', size = 1)"
  r <- journal(code, list(journal = "science", width_mm = 57, height_mm = 50, family = "sans"))
  expect_equal(level_of(r, "가장 작은 글자"), "fail")
  expect_equal(level_of(r, "가장 가는 선"), "fail")
  expect_equal(level_of(r, "가장 작은 점"), "warn")
  tall <- journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(journal = "nature", height_mm = 200, family = "sans"))
  expect_equal(level_of(tall, "높이"), "fail")
  odd <- journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(journal = "nature", width_mm = 100, family = "sans"))
  expect_equal(level_of(odd, "폭"), "warn")
})

test_that("groups shown only by colour are flagged, not when shape or position also tells them apart", {
  r <- journal("ggplot(mtcars, aes(wt, mpg, colour = factor(cyl))) + geom_point()", list(family = "sans"))
  expect_equal(level_of(r, "흑백 구별"), "warn")
  r2 <- journal("ggplot(mtcars, aes(wt, mpg, colour = factor(cyl), shape = factor(cyl))) + geom_point()", list(family = "sans"))
  expect_true(is.na(level_of(r2, "흑백 구별")))
  r3 <- journal("ggplot(mtcars, aes(factor(cyl), mpg, fill = factor(cyl))) + geom_boxplot()", list(family = "sans"))
  expect_true(is.na(level_of(r3, "흑백 구별")))
})

test_that("patchwork figures get panel letters in the journal's case", {
  skip_if_not_installed("patchwork")
  code <- "library(patchwork)\na <- ggplot(mtcars, aes(wt, mpg)) + geom_point()\nb <- ggplot(mtcars, aes(hp, mpg)) + geom_point()\na + b"
  r <- journal(code, list(journal = "science", width_mm = 121, family = "sans"))
  expect_equal(r$status, "ok")
  expect_match(r$code, 'plot_annotation(tag_levels = "A")', fixed = TRUE)
  expect_equal(level_of(r, "패널 글자"), "ok")
  r2 <- journal(code, list(journal = "nature", family = "sans"))
  expect_match(r2$code, 'tag_levels = "a"', fixed = TRUE)
})

test_that("tidyplots figures are released from their fixed panel size", {
  skip_if_not_installed("tidyplots")
  code <- "library(tidyplots)\ntidyplot(mtcars, x = cyl, y = mpg) |> add_mean_bar() |> add_sem_errorbar()"
  r <- journal(code, list(journal = "general", theme = "keep", family = "sans"))
  expect_equal(r$status, "ok")
  expect_match(r$code, "tidyplots::adjust_size(fig, width = NA, height = NA)", fixed = TRUE)
  expect_true(is.na(level_of(r, "흑백 구별")))
})

test_that("Hangul labels switch the default font away from Arial", {
  r <- journal('ggplot(mtcars, aes(wt, mpg)) + geom_point() + labs(x = "무게")')
  expect_false(identical(r$family, "Arial"))
  expect_true(any(grepl("한글", r$notes)))
  r2 <- journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()")
  expect_equal(r2$family, "Arial")
  r3 <- journal('ggplot(mtcars, aes(wt, mpg)) + geom_point() + labs(x = "무게")', list(family = "Arial"))
  expect_equal(r3$family, "Arial")
})

test_that("other figures are not handled", {
  expect_equal(journal("plot(1:10)")$status, "none")
  expect_equal(journal("x <- 1")$status, "none")
  expect_equal(journal("ggplot(nope, aes(a, b)) + geom_point()")$status, "error")
  expect_equal(journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(journal = "lancet"))$status, "error")
})

test_that("figures export at their printed size", {
  f <- tempfile(fileext = ".rds")
  j <- jsonlite::fromJSON(journal_json("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(family = "sans"), plot_file = f))
  expect_equal(j$status, "ok")
  expect_true(file.exists(f))
  pdf <- journal_export(f, file.path(tempdir(), "out", "a.pdf"), "pdf", 89, 60)
  expect_true(file.exists(pdf))
  skip_if_not_installed("ragg")
  skip_if_not_installed("png")
  png <- journal_export(f, file.path(tempdir(), "out", "a.png"), "png", 89, 60, ppi = 300)
  dims <- dim(png::readPNG(png))
  expect_equal(dims[2], round(89 / 25.4 * 300), tolerance = 2)
})

test_that("the PDF device works here and is written the same way in document code", {
  d <- pdf_device()
  expect_true(d$name %in% c("cairo", "quartz", "pdf"))
  r <- journal("ggplot(mtcars, aes(wt, mpg)) + geom_point()", list(family = "sans"))
  expect_match(r$code, paste0("device = ", d$code), fixed = TRUE)
  # The document code's device expression saves a PDF.
  old <- setwd(tempdir())
  on.exit(setwd(old))
  env <- run_code(r$code)
  expect_gt(file.size(file.path(tempdir(), "figures", "figure.pdf")), 0)
})

test_that("a failed export draws nothing on the session's device", {
  f <- tempfile(fileext = ".rds")
  saveRDS(ggplot(mtcars, aes(wt, mpg)) + geom_point(), f)
  grDevices::pdf(NULL)
  dev <- grDevices::dev.cur()
  on.exit(grDevices::dev.off(dev))
  before <- grDevices::dev.list()
  expect_error(journal_export(f, file.path(tempdir(), "x.bmp"), "bmp", 89, 60))
  expect_error(journal_export(f, "/proc/nope/x.pdf", "pdf", 89, 60))
  expect_equal(grDevices::dev.list(), before)
  expect_equal(grDevices::dev.cur(), dev)
})
