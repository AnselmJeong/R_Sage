# The piecewiseSEM workflow (the default engine).
sim <- function(n = 300, seed = 11) {
  set.seed(seed)
  d <- data.frame(age = rnorm(n))
  d$x <- 0.5 * d$age + rnorm(n)
  d$m <- 0.6 * d$x + rnorm(n)
  d$y <- 0.5 * d$m + 0.3 * d$x + 0.4 * d$age + rnorm(n)
  d
}
TIERS <- list(background = "age", early = "x", middle = "m", outcome = "y")
P <- function(from, to, type = "regression", ...) list(from = from, to = to, type = type, ...)
TRUE_PATHS <- list(P("age", "x"), P("x", "m"), P("m", "y"), P("x", "y"), P("age", "y"))
codes <- function(r) vapply(r$notes, function(n) n$code %||% "", "")
`%||%` <- function(a, b) if (is.null(a)) b else a
ids <- function(r) vapply(r$tables, function(t) t$id, "")
tab <- function(r, id) r$tables[[which(ids(r) == id)]]$data
fast <- list(estimation = list(bootstrap = 200L))

test_that("a true prior DAG is not rejected; C, k and coefficients match piecewiseSEM", {
  d <- sim()
  r <- analyse(d, modifyList(fast, list(workflow = list(type = "confirmatory"), paths = TRUE_PATHS, focus = list(exposure = "x", outcome = "y"))))
  v <- tab(r, "verdict")
  expect_equal(v$verdict, "기각되지 않음")
  t <- tab(r, "testability")
  expect_equal(t$n[t$item == "k = V(V−1)/2 − A − E"], 4 * 3 / 2 - 5)
  expect_equal(t$n[t$item == "실제로 검정한 주장"], 1)
  fit <- piecewiseSEM::psem(lm(x ~ age, d), lm(m ~ x, d), lm(y ~ m + x + age, d), data = d)
  fc <- piecewiseSEM::fisherC(fit, conserve = TRUE, .progressBar = FALSE)
  expect_equal(v$C, fc$Fisher.C, tolerance = 1e-3)
  expect_equal(v$p, fc$P.Value, tolerance = 1e-2)
  ct <- tab(r, "coefficients")
  cf <- piecewiseSEM::coefs(fit)
  expect_equal(ct$est[ct$path == "x → m"], cf$Estimate[cf$Response == "m" & cf$Predictor == "x"], tolerance = 1e-3)
  expect_true(all(ct$status == "검출"))
  # Wright: indirect = a * b on the standardised scale, total = direct + indirect.
  e <- tab(r, "effects")
  a <- cf$Std.Estimate[cf$Response == "m" & cf$Predictor == "x"]
  b <- cf$Std.Estimate[cf$Response == "y" & cf$Predictor == "m"]
  expect_equal(e$est[e$component == "x → m → y"], a * b, tolerance = 1e-3)
  expect_equal(e$est[e$component == "총효과"], e$est[e$component == "직접효과"] + e$est[e$component == "간접효과 합"], tolerance = 1e-8)
  ind <- e[e$component == "간접효과 합", ]
  expect_true(ind$ci.lower < ind$est && ind$est < ind$ci.upper && ind$ci.lower > 0)
  expect_true(any(vapply(r$hints, function(h) grepl("기각되지 않았습니다", h$title), TRUE)))
  rt <- tab(r, "report_text")
  expect_match(rt$text[rt$item == "방법 절"], "Fisher's C")
  expect_match(rt$text[rt$item == "그림 설명"], "표시되지 않은 경로는 사전 가설에 따라 생략")
  expect_true("diagram" %in% vapply(r$plots, function(p) p$id, ""))
})

test_that("a prior DAG missing a real arrow is rejected, coefficients are withheld and a minimal fix is offered", {
  paths <- list(P("age", "x"), P("x", "m"), P("m", "y"), P("age", "y"))
  r <- analyse(sim(), list(workflow = list(type = "confirmatory"), variables = TIERS, paths = paths))
  expect_equal(tab(r, "verdict")$verdict, "기각")
  expect_false("coefficients" %in% ids(r))
  cl <- tab(r, "claims")
  expect_equal(cl$flag[cl$claim == "x ⊥ y"], "p < 0.05")
  broken <- Filter(function(h) identical(h$kind, "modification"), r$hints)[[1]]
  s <- broken$suggestions[[1]]
  added <- Filter(function(p) identical(p$origin, "posthoc"), s$options$paths)
  expect_equal(c(added[[1]]$from, added[[1]]$to, added[[1]]$type), c("x", "y", "regression"))
  expect_equal(s$options$workflow$type, "exploratory")
  # The suggestion opens a 6A modification that compares the fit before and after.
  r2 <- analyse(sim(), modifyList(s$options, fast))
  m <- tab(r2, "modification")
  expect_true(m$p[1] < 0.05 && m$p[2] > 0.05)
  expect_match(tab(r2, "coefficients")$status[tab(r2, "coefficients")$path == "x → y"], "사후 수정")
})

test_that("exogenous pairs: unclassified ones are reported, ⊥ adds a claim, ↔ removes one", {
  set.seed(4)
  n <- 200
  d <- data.frame(a = rnorm(n), b = rnorm(n))
  d$c <- 0.5 * d$a + 0.5 * d$b + rnorm(n)
  d$y <- 0.5 * d$c + rnorm(n)
  base <- list(P("a", "c"), P("b", "c"), P("c", "y"))
  r <- analyse(d, list(workflow = list(type = "confirmatory"), paths = base))
  t <- tab(r, "testability")
  get <- function(t, k) t$n[t$item == k]
  expect_equal(get(t, "k = V(V−1)/2 − A − E"), 3)
  expect_equal(get(t, "외생 쌍: 지정 안 함 (검정에서 빠짐)"), 1)
  expect_equal(get(t, "psem 기저 집합의 주장") + get(t, "외생 쌍: 지정 안 함 (검정에서 빠짐)"), get(t, "k = V(V−1)/2 − A − E"))
  expect_true("path_exogenous_unclassified" %in% codes(r))
  r2 <- analyse(d, list(workflow = list(type = "confirmatory"), paths = c(base, list(P("a", "b", "independent")))))
  t2 <- tab(r2, "testability")
  expect_equal(get(t2, "실제로 검정한 주장"), 3)
  expect_true("외생 쌍 (⊥ 지정)" %in% tab(r2, "claims")$source)
  r3 <- analyse(d, list(workflow = list(type = "confirmatory"), paths = c(base, list(P("a", "b", "covariance")))))
  expect_equal(get(tab(r3, "testability"), "k = V(V−1)/2 − A − E"), 2)
  expect_false("path_exogenous_unclassified" %in% codes(r3))
})

test_that("pre-specified alternatives: rejected candidates drop out and the rest are ranked by log-likelihood AICc", {
  d <- sim()
  paths <- list(P("age", "x"), P("x", "m"), P("m", "y"), P("age", "y"))
  alt <- list(list(model = "B", change = "add", from = "x", type = "regression", to = "y"),
              list(model = "C", change = "add", from = "x", type = "regression", to = "y"),
              list(model = "C", change = "add", from = "age", type = "regression", to = "m"))
  r <- analyse(d, modifyList(fast, list(workflow = list(type = "alternatives"), paths = paths, alternatives = alt)))
  cmp <- tab(r, "comparison")
  expect_equal(cmp$interp[cmp$model == "A"], "기각 (비교에서 탈락)")
  expect_true(all(is.finite(cmp$delta[cmp$model %in% c("B", "C")])))
  expect_equal(sum(cmp$weight, na.rm = TRUE), 1)
  # Log-likelihood AIC over every variable, the exogenous one by an intercept-only model.
  ll <- logLik(lm(age ~ 1, d)) + logLik(lm(x ~ age, d)) + logLik(lm(m ~ x, d)) + logLik(lm(y ~ m + age + x, d))
  K <- 2 + 3 + 3 + 5
  expect_equal(cmp$aic[cmp$model == "B"], -2 * as.numeric(ll) + 2 * K, tolerance = 1e-6)
  expect_true(cmp$delta[cmp$model == "B"] == 0)
  expect_true(any(vapply(r$hints, function(h) grepl("모형 B", h$title), TRUE)))
  expect_match(tab(r, "report_text")$text[1], "경쟁 인과 모형")
})

test_that("each variable gets its own regression family", {
  set.seed(7)
  n <- 250
  d <- data.frame(x = rnorm(n))
  d$m <- 0.5 * d$x + rnorm(n)
  d$y <- rbinom(n, 1, plogis(0.9 * d$m))
  d$k <- rpois(n, exp(0.3 * d$x))
  d$bad <- rpois(n, 2) + 0.5
  r <- analyse(d, modifyList(fast, list(workflow = list(type = "confirmatory"),
    paths = list(P("x", "m"), P("m", "y"), P("x", "k"), P("x", "bad")),
    families = list(list(variable = "k", family = "poisson"), list(variable = "bad", family = "poisson")),
    focus = list(exposure = "x", outcome = "y"))))
  eq <- tab(r, "equations")
  expect_equal(eq$fn[eq$variable == "y"], "glm(family = binomial)")
  expect_equal(eq$how[eq$variable == "y"], "자동")
  expect_equal(eq$fn[eq$variable == "k"], "glm(family = poisson)")
  expect_equal(eq$fn[eq$variable == "bad"], "lm")
  expect_true("path_family_mismatch" %in% codes(r))
  ct <- tab(r, "coefficients")
  expect_equal(ct$scale[ct$path == "m → y"], "로그 오즈")
  # Standardised coefficients follow piecewiseSEM (latent-linear for logistic).
  fit <- piecewiseSEM::psem(lm(m ~ x, d), glm(y ~ m, binomial, d), glm(k ~ x, poisson, d), lm(bad ~ x, d), data = d)
  cf <- piecewiseSEM::coefs(fit)
  expect_equal(ct$std[ct$path == "m → y"], cf$Std.Estimate[cf$Response == "y"], tolerance = 1e-3)
  my <- equation_coefs(data.frame(from = "m", to = "y"), d, c(y = "binomial"), FALSE)
  expect_equal(unname(my[1, "std"]), cf$Std.Estimate[cf$Response == "y"], tolerance = 1e-3)
  expect_true(any(grepl("mediation", unlist(r$tables[[which(ids(r) == "effects")]]$notes))))
})

test_that("exploration simplifies the saturated model and reports selection stability", {
  d <- sim()
  r <- analyse(d, modifyList(fast, list(variables = TIERS)))
  s <- tab(r, "simplification")
  expect_equal(nrow(s), 6)
  expect_equal(s$decision[s$path == "age → m"], "제거")
  expect_true(all(s$decision[s$path != "age → m"] == "남김"))
  expect_true(all(s$stability >= 0 & s$stability <= 100))
  expect_true(s$stability[s$path == "x → m"] > 90)
  expect_true(s$stability[s$path == "age → m"] < 50)
  expect_equal(tab(r, "verdict_simplified")$verdict, "기각되지 않음")
  expect_match(tab(r, "report_text")$text[1], "선택 안정성")
  h <- Filter(function(h) identical(h$id, "verdict"), r$hints)[[1]]
  o2 <- h$suggestions[[1]]$options
  expect_equal(o2$structure$source, "specified")
  expect_equal(length(o2$paths), 5)
  # Split: simplify on one part, test the simplified graph on the other.
  r2 <- analyse(d, modifyList(fast, list(variables = TIERS, confirm = list(enabled = TRUE))))
  expect_true("verdict_confirm" %in% ids(r2))
  expect_equal(sum(tab(r2, "sample")$n[4:5]), nrow(d))
})

test_that("complete cases: every equation uses the same rows and the dropout is described", {
  d <- sim(200)
  d$m[1:10] <- NA
  d$y[5:15] <- NA
  r <- analyse(d, modifyList(fast, list(workflow = list(type = "confirmatory"), paths = TRUE_PATHS)))
  smp <- tab(r, "sample")
  expect_equal(smp$n[2], sum(complete.cases(d)))
  expect_true("dropout" %in% ids(r))
  expect_match(r$tables[[which(ids(r) == "equations")]]$notes[1], as.character(sum(complete.cases(d))))
})

test_that("clustered data use mixed models and a cluster bootstrap", {
  skip_if_not_installed("lme4")
  set.seed(5)
  n <- 120
  d <- data.frame(g = rep(1:30, each = 4), x = rnorm(n))
  u <- rnorm(30)[d$g]
  d$m <- 0.5 * d$x + u + rnorm(n)
  d$y <- 0.5 * d$m + u + rnorm(n)
  r <- analyse(d, list(workflow = list(type = "confirmatory"), variables = list(cluster = "g"), paths = list(P("x", "m"), P("m", "y")),
                       focus = list(exposure = "x", outcome = "y"), estimation = list(bootstrap = 100L)))
  eq <- tab(r, "equations")
  expect_true(all(eq$fn == "lme4::lmer"))
  expect_true(any(grepl("묶음 단위", r$tables[[which(ids(r) == "effects")]]$notes)))
  expect_true(any(grepl("(1 | g)", tab(r, "code")$line, fixed = TRUE)))
})

test_that("Korean names, the saturated warning and the lavaan engine switch", {
  set.seed(9)
  n <- 150
  d <- data.frame(나이 = rnorm(n))
  d$운동 <- 0.5 * d$나이 + rnorm(n)
  d$혈압 <- 0.4 * d$운동 + rnorm(n)
  r <- analyse(d, list(workflow = list(type = "confirmatory"), paths = list(P("나이", "운동"), P("운동", "혈압"), P("나이", "혈압"))))
  expect_true("path_saturated" %in% codes(r))
  expect_true(any(grepl("포화 모형", vapply(r$hints, function(h) h$title, ""))))
  expect_true(any(grepl("lm(혈압 ~ 운동 + 나이, data = d)", tab(r, "code")$line, fixed = TRUE)))
  rl <- analyse(d, list(estimation = list(engine = "lavaan"), structure = list(source = "specified"),
                        paths = list(P("나이", "운동"), P("운동", "혈압"))))
  expect_true("syntax" %in% ids(rl))
})

test_that("problems are reported instead of stopping", {
  expect_true("path_need_variables" %in% codes(analyse(sim(), list(workflow = list(type = "confirmatory")))))
  cyc <- list(P("x", "m"), P("m", "y"), P("y", "x"))
  expect_true("path_invalid_paths" %in% codes(analyse(sim(), list(workflow = list(type = "confirmatory"), paths = cyc))))
  expect_error(analyse(sim(), list(workflow = list(type = "confirmatory"), paths = list(P("x", "nope")))), "데이터에 없는 변수")
  r <- analyse(sim(), list(workflow = list(type = "confirmatory"), paths = TRUE_PATHS, alternatives = list(list(model = "B", from = "x", to = "y"))))
  expect_true("path_alternatives_ignored" %in% codes(r))
  expect_true("path_no_record" %in% codes(r))
})
