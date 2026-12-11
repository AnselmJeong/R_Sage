# Engine pieces of the piecewiseSEM workflow (docs/modules/path.md, 13):
# one regression per endogenous variable with the family the user chose,
# d-separation tests and Fisher's C, coefficients, log-likelihood AIC and
# bootstrap refits for indirect effects and selection stability.

FAMILY_LABEL <- c(gaussian = "선형 (lm)", binomial = "로지스틱 (glm, binomial)", poisson = "포아송 (glm, poisson)", negbin = "음이항 (MASS::glm.nb)")
FAMILY_FN <- c(gaussian = "lm", binomial = "glm(family = binomial)", poisson = "glm(family = poisson)", negbin = "MASS::glm.nb")
MIXED_FN <- c(gaussian = "lme4::lmer", binomial = "lme4::glmer(family = binomial)", poisson = "lme4::glmer(family = poisson)", negbin = "lme4::glmer.nb")

# The family of each variable: the user's row, else binomial for 0/1
# variables and linear for the rest. A family the values cannot take falls
# back to linear with a problem text.
variable_families <- function(vars, d, prep, o) {
  chosen <- list()
  for (r in rows_of(o$families)) {
    v <- one(r$variable)
    f <- one(r$family)
    if (!is.null(v) && !is.null(f) && f != "auto") chosen[[v]] <- f
  }
  fam <- character()
  how <- character()
  problems <- character()
  for (v in vars) {
    x <- d[[v]]
    x <- x[!is.na(x)]
    kind <- prep$info[[v]]$kind %||% "numeric"
    f <- chosen[[v]]
    auto <- is.null(f) || !f %in% names(FAMILY_LABEL)
    if (auto) f <- if (kind %in% c("binary", "binary01")) "binomial" else "gaussian"
    ok <- switch(f, binomial = all(x %in% c(0, 1)), poisson = , negbin = all(x >= 0 & abs(x - round(x)) < 1e-8), TRUE)
    if (!ok) {
      problems <- c(problems, sprintf("%s: %s 회귀에 맞지 않는 값이 있어 선형 회귀로 적합했습니다%s.", v, FAMILY_LABEL[[f]],
                                      if (f == "binomial") " (0과 1만 됩니다)" else " (0 이상의 정수만 됩니다)"))
      f <- "gaussian"
      auto <- FALSE
    }
    fam[[v]] <- f
    how[[v]] <- if (auto) "자동" else "지정"
  }
  list(family = fam, how = how, problems = problems)
}

# One regression: y on its parents (or on 1), with a random intercept per
# cluster when there is one. `d` uses the safe names; the cluster column is
# ".cluster". REML is kept for psem (its F tests need it) and turned off for
# likelihood comparisons.
fit_equation <- function(y, preds, d, fam, cluster = FALSE, reml = TRUE) {
  rhs <- if (length(preds)) paste(preds, collapse = " + ") else "1"
  if (cluster) rhs <- paste(rhs, "+ (1 | .cluster)")
  f <- stats::as.formula(paste(y, "~", rhs))
  if (cluster) {
    switch(fam,
      gaussian = eval(bquote(lme4::lmer(.(f), data = d, REML = .(reml)))),
      binomial = eval(bquote(lme4::glmer(.(f), family = stats::binomial, data = d))),
      poisson = eval(bquote(lme4::glmer(.(f), family = stats::poisson, data = d))),
      negbin = eval(bquote(lme4::glmer.nb(.(f), data = d))))
  } else {
    switch(fam,
      gaussian = eval(bquote(stats::lm(.(f), data = d))),
      binomial = eval(bquote(stats::glm(.(f), family = stats::binomial, data = d))),
      poisson = eval(bquote(stats::glm(.(f), family = stats::poisson, data = d))),
      negbin = eval(bquote(MASS::glm.nb(.(f), data = d))))
  }
}

# Estimate, standard error and the critical value of its 95% interval for
# one predictor of a fitted equation (t for linear models without
# clusters, z otherwise).
wald <- function(m, x, fam) {
  if (inherits(m, "merMod")) {
    est <- lme4::fixef(m)[[x]]
    se <- sqrt(diag(as.matrix(stats::vcov(m))))[[x]]
    q <- stats::qnorm(0.975)
  } else {
    cf <- stats::coef(summary(m))
    est <- cf[x, 1]
    se <- cf[x, 2]
    q <- if (fam == "gaussian") stats::qt(0.975, stats::df.residual(m)) else stats::qnorm(0.975)
  }
  c(est = unname(est), se = unname(se), q = unname(q))
}

# SD of the response used to standardise (piecewiseSEM's rules): the
# observed SD for linear models, the latent-linear SD for logistic models
# and Menard's observation-error SD for the other families.
sd_response <- function(m, y, d, fam) {
  if (fam == "gaussian") return(stats::sd(d[[y]]))
  eta <- stats::predict(m, type = "link")
  if (fam == "binomial") {
    link <- tryCatch(stats::family(m)$link, error = function(e) "logit")
    return(sqrt(stats::var(eta) + if (identical(link, "probit")) 1 else pi^2 / 3))
  }
  mu <- stats::predict(m, type = "response")
  stats::sd(eta) / stats::cor(d[[y]], mu)
}

# Fits every equation of a graph and returns, per arrow, the raw and
# standardised coefficient and whether its 95% interval excludes 0.
equation_coefs <- function(reg, d, fam, cluster) {
  out <- matrix(NA_real_, nrow(reg), 3, dimnames = list(NULL, c("raw", "std", "sig")))
  for (y in unique(reg$to)) {
    rows <- which(reg$to == y)
    preds <- reg$from[rows]
    m <- tryCatch(suppressWarnings(suppressMessages(fit_equation(y, preds, d, fam[[y]], cluster))), error = function(e) NULL)
    if (is.null(m)) next
    sdy <- tryCatch(sd_response(m, y, d, fam[[y]]), error = function(e) NA_real_)
    for (i in rows) {
      w <- tryCatch(wald(m, reg$from[i], fam[[y]]), error = function(e) c(est = NA, se = NA, q = NA))
      out[i, "raw"] <- w[["est"]]
      out[i, "std"] <- w[["est"]] * stats::sd(d[[reg$from[i]]]) / sdy
      out[i, "sig"] <- as.numeric(abs(w[["est"]]) > w[["q"]] * w[["se"]])
    }
  }
  out
}

# Bootstrap refits of the graph's equations: rows resampled, or whole
# clusters when there are clusters. Returns raw, std and sig matrices
# (draws x arrows).
boot_equations <- function(reg, d, fam, cluster, R, seed) {
  n <- nrow(d)
  ids <- if (cluster) split(seq_len(n), d$.cluster) else NULL
  draws <- with_seed(seed, lapply(seq_len(R), function(b) {
    if (cluster) {
      pick <- sample.int(length(ids), length(ids), replace = TRUE)
      rows <- unlist(ids[pick], use.names = FALSE)
      db <- d[rows, , drop = FALSE]
      db$.cluster <- rep(seq_along(pick), lengths(ids[pick]))
    } else {
      db <- d[sample.int(n, n, replace = TRUE), , drop = FALSE]
    }
    equation_coefs(reg, db, fam, cluster)
  }))
  pick <- function(k) do.call(rbind, lapply(draws, function(m) m[, k]))
  list(raw = pick("raw"), std = pick("std"), sig = pick("sig"), R = R)
}

# The psem object of a graph. Correlated errors become a %~~% b.
build_psem <- function(reg, cov, d, fam, cluster) {
  models <- lapply(unique(reg$to), function(y) fit_equation(y, reg$from[reg$to == y], d, fam[[y]], cluster))
  names(models) <- unique(reg$to)
  ce <- lapply(seq_len(nrow(cov)), function(i)
    eval(call("%~~%", as.name(cov$from[i]), as.name(cov$to[i])), envir = asNamespace("piecewiseSEM")))
  list(fit = do.call(piecewiseSEM::psem, c(unname(models), ce, list(data = d))), models = models)
}

# d-separation claims from psem (conserve = TRUE, conditioning = TRUE):
# the tested pair, the conditioning set and the p value.
dsep_claims <- function(fit, inv) {
  dt <- piecewiseSEM::dSep(fit, conserve = TRUE, conditioning = TRUE, .progressBar = FALSE)
  if (!NROW(dt)) return(data.frame(a = character(), b = character(), given = character(), p = numeric(), source = character()))
  parts <- strsplit(as.character(dt$Independ.Claim), " ~ ", fixed = TRUE)
  back <- function(v) unname(ifelse(v %in% names(inv), inv[v], v))
  rows <- lapply(seq_along(parts), function(i) {
    resp <- trimws(parts[[i]][1])
    rhs <- trimws(strsplit(parts[[i]][2], "+", fixed = TRUE)[[1]])
    rhs <- rhs[!grepl("|", rhs, fixed = TRUE) & !grepl("^\\(", rhs)]
    data.frame(a = back(rhs[1]), b = back(resp), given = paste(back(rhs[-1]), collapse = ", "),
               p = as.numeric(dt$P.Value[i]), source = "기저 집합", stringsAsFactors = FALSE)
  })
  do.call(rbind, rows)
}

# Unconditional independence of two exogenous variables the user claims (⊥).
# Both directions are fitted when either variable is not linear, and the
# smaller p kept (psem's conserve rule).
exogenous_claim <- function(a, b, d, fam, cluster) {
  p_of <- function(y, x) {
    m <- suppressWarnings(suppressMessages(fit_equation(y, x, d, fam[[y]], cluster)))
    w <- wald(m, x, fam[[y]])
    if (inherits(m, "merMod") || fam[[y]] != "gaussian") 2 * stats::pnorm(-abs(w[["est"]] / w[["se"]]))
    else 2 * stats::pt(-abs(w[["est"]] / w[["se"]]), stats::df.residual(m))
  }
  both <- fam[[a]] != "gaussian" || fam[[b]] != "gaussian"
  p <- tryCatch(if (both) min(p_of(b, a), p_of(a, b)) else p_of(b, a), error = function(e) NA_real_)
  p
}

fisher_c <- function(p) {
  p <- p[is.finite(p)]
  if (!length(p)) return(c(C = NA_real_, df = 0, p = NA_real_))
  C <- -2 * sum(log(pmax(p, 1e-300)))
  c(C = C, df = 2 * length(p), p = stats::pchisq(C, 2 * length(p), lower.tail = FALSE))
}

# Log-likelihood AIC over every variable (Shipley & Douma 2020): each
# variable's equation on its parents, or on 1 when it has none, fitted by
# ML. Candidates over the same variables and rows are then comparable.
loglik_aic <- function(reg, vars, d, fam, cluster) {
  ll <- 0
  K <- 0
  for (v in vars) {
    m <- suppressWarnings(suppressMessages(fit_equation(v, reg$from[reg$to == v], d, fam[[v]], cluster, reml = FALSE)))
    l <- stats::logLik(m)
    ll <- ll + as.numeric(l)
    K <- K + attr(l, "df")
  }
  n <- nrow(d)
  aic <- -2 * ll + 2 * K
  c(aic = aic, aicc = aic + 2 * K * (K + 1) / max(n - K - 1, 1), K = K, loglik = ll)
}

# Counting the testable claims of a graph (workflow step 1).
testability <- function(vars, reg, cov, indep) {
  V <- length(vars)
  A <- nrow(reg)
  E <- nrow(cov)
  exo <- setdiff(vars, reg$to)
  key <- function(a, b) paste(pmin(a, b), pmax(a, b))
  exo_pairs <- if (length(exo) > 1) utils::combn(exo, 2) else matrix(character(), 2, 0)
  exo_keys <- if (ncol(exo_pairs)) key(exo_pairs[1, ], exo_pairs[2, ]) else character()
  cov_keys <- if (E) key(cov$from, cov$to) else character()
  ind_keys <- if (nrow(indep)) key(indep$from, indep$to) else character()
  list(V = V, A = A, E = E, k = V * (V - 1) / 2 - A - E, exo = exo,
       exo_cov = sum(exo_keys %in% cov_keys), exo_tested = sum(exo_keys %in% ind_keys),
       exo_unclassified = sum(!exo_keys %in% c(cov_keys, ind_keys)),
       unclassified = if (length(exo_keys)) exo_pairs[, !exo_keys %in% c(cov_keys, ind_keys), drop = FALSE] else exo_pairs)
}

# Fits one candidate graph and tests it. Returns everything later steps use.
run_candidate <- function(edges, d, fam, cluster, map, alpha) {
  inv <- stats::setNames(names(map), map)
  reg <- edges[edges$type == "regression", , drop = FALSE]
  cov <- edges[edges$type == "covariance", , drop = FALSE]
  indep <- edges[edges$type == "independent", , drop = FALSE]
  # Variables of the graph: ends of arrows and correlated errors. A ⊥ claim
  # only adds a test between two of them.
  vars <- unique(c(reg$from, reg$to, cov$from, cov$to))
  M <- function(x) unname(map[x])
  regm <- data.frame(from = M(reg$from), to = M(reg$to), stringsAsFactors = FALSE)
  covm <- data.frame(from = M(cov$from), to = M(cov$to), stringsAsFactors = FALSE)
  out <- list(edges = edges, reg = reg, cov = cov, indep = indep, vars = vars, regm = regm, covm = covm)
  out$test <- testability(vars, reg, cov, indep)
  if (!nrow(reg)) {
    out$error <- "화살표(→)가 없어 구조방정식을 만들 수 없습니다."
    return(out)
  }
  b <- tryCatch(quietly(build_psem(regm, covm, d, fam, cluster)), error = function(e) list(error = conditionMessage(e)))
  if (!is.null(b$error)) {
    out$error <- b$error
    return(out)
  }
  out$fit <- b$value$fit
  out$models <- b$value$models
  out$warnings <- b$warnings
  cl <- tryCatch(quietly(dsep_claims(out$fit, inv)), error = function(e) list(error = conditionMessage(e)))
  if (!is.null(cl$error)) {
    out$error <- paste("d-분리 검정:", cl$error)
    return(out)
  }
  claims <- cl$value
  # Exogenous pairs the user claims are independent (⊥): psem leaves every
  # exogenous pair out, so they are tested here and added to Fisher's C.
  exo <- out$test$exo
  ind_rows <- lapply(seq_len(nrow(indep)), function(i) {
    a <- indep$from[i]
    bb <- indep$to[i]
    if (!(a %in% exo && bb %in% exo)) return(NULL)
    data.frame(a = a, b = bb, given = "", p = exogenous_claim(M(a), M(bb), d, fam, cluster), source = "외생 쌍 (⊥ 지정)", stringsAsFactors = FALSE)
  })
  extra <- do.call(rbind, ind_rows)
  out$indep_ignored <- indep[!(indep$from %in% exo & indep$to %in% exo), , drop = FALSE]
  out$claims <- rbind(claims, extra)
  out$basis_n <- nrow(claims)
  fc <- fisher_c(out$claims$p)
  out$C <- fc
  out$rejected <- is.finite(fc[["p"]]) && fc[["p"]] < alpha
  out$saturated <- nrow(out$claims) == 0
  cf <- tryCatch(quietly(piecewiseSEM::coefs(out$fit)), error = function(e) list(error = conditionMessage(e)))
  out$coefs <- if (is.null(cf$error)) cf$value else NULL
  r2 <- tryCatch(quietly(piecewiseSEM::rsquared(out$fit))$value, error = function(e) NULL)
  out$r2 <- if (is.data.frame(r2)) r2 else NULL
  out
}

# Coefficient table of a fitted candidate in the original names, with the
# 95% interval and whether the effect was detected.
psem_coef_table <- function(run, fam, inv) {
  cf <- run$coefs
  if (is.null(cf) || !nrow(cf)) return(NULL)
  cf <- as.data.frame(cf, stringsAsFactors = FALSE)
  resp <- sub("^~~", "", as.character(cf$Response))
  pred <- sub("^~~", "", as.character(cf$Predictor))
  is_cov <- grepl("^~~", as.character(cf$Response))
  back <- function(v) unname(ifelse(v %in% names(inv), inv[v], v))
  est <- suppressWarnings(as.numeric(cf$Estimate))
  se <- suppressWarnings(as.numeric(cf$Std.Error))
  dfs <- suppressWarnings(as.numeric(cf$DF))
  q <- ifelse(is_cov, NA_real_, ifelse(fam[resp] == "gaussian" & is.finite(dfs), stats::qt(0.975, pmax(dfs, 1)), stats::qnorm(0.975)))
  lo <- est - q * se
  hi <- est + q * se
  p <- suppressWarnings(as.numeric(cf$P.Value))
  detected <- ifelse(is_cov, is.finite(p) & p < 0.05, is.finite(lo) & (lo > 0 | hi < 0))
  data.frame(
    from = back(ifelse(is_cov, resp, pred)), to = back(ifelse(is_cov, pred, resp)),
    type = ifelse(is_cov, "covariance", "regression"),
    path = ifelse(is_cov, paste(back(resp), "↔", back(pred)), paste(back(pred), "→", back(resp))),
    scale = ifelse(is_cov, "편상관", c(gaussian = "원래 단위", binomial = "로그 오즈", poisson = "로그", negbin = "로그")[fam[resp]]),
    est = est, se = se, ci.lower = lo, ci.upper = hi, p = p,
    std = suppressWarnings(as.numeric(cf$Std.Estimate)),
    detected = detected, mde = ifelse(is_cov | detected, NA_real_, 1.96 * se),
    stringsAsFactors = FALSE)
}
