# Direct, indirect and total effects of a fitted psem graph by Wright's
# rules, with bootstrap intervals from refitted equations.

# B[to, from] = coefficient of the arrow from -> to.
arrow_matrix <- function(values, reg, vars) {
  B <- matrix(0, length(vars), length(vars), dimnames = list(vars, vars))
  ok <- is.finite(values)
  if (any(ok)) B[cbind(reg$to[ok], reg$from[ok])] <- values[ok]
  B
}

clean_draws <- function(draws) {
  if (is.null(draws) || !NROW(draws)) return(NULL)
  draws <- draws[stats::complete.cases(draws), , drop = FALSE]
  if (nrow(draws) < 10) NULL else draws
}

# Decomposition of x -> y from arrow coefficients (point) and their draws.
wright_effects <- function(point, draws, reg, vars, x, y, cap = 20) {
  all <- routes(x, y, reg)
  all <- all[order(vapply(all, length, 0))]
  indirect <- Filter(function(p) length(p) > 2, all)
  fun <- function(values) {
    B <- arrow_matrix(values, reg, vars)
    T <- total_effects(B)
    spec <- vapply(indirect, function(p) prod(vapply(seq_len(length(p) - 1), function(i) B[p[i + 1], p[i]], 0)), 0)
    c(direct = B[y, x], total = T[y, x], spec)
  }
  p0 <- fun(point)
  D <- clean_draws(draws)
  W <- if (is.null(D)) NULL else t(apply(D, 1, fun))
  ci <- if (is.null(W)) matrix(NA_real_, length(p0), 2) else t(apply(W, 2, interval))
  tab <- data.frame(component = c("직접효과", "총효과", vapply(indirect, function(p) paste(p, collapse = " → "), "")),
                    kind = c("direct", "total", rep("indirect", length(indirect))),
                    est = unname(p0), ci.lower = ci[, 1], ci.upper = ci[, 2], stringsAsFactors = FALSE)
  spec <- tab[tab$kind == "indirect", , drop = FALSE]
  spec <- spec[order(-abs(spec$est)), , drop = FALSE]
  many <- nrow(spec) > cap
  if (many) spec <- spec[seq_len(cap), , drop = FALSE]
  ind_ci <- if (is.null(W)) c(NA_real_, NA_real_) else interval(W[, 2] - W[, 1])
  sum_row <- data.frame(component = "간접효과 합", kind = "indirect_total", est = p0[[2]] - p0[[1]], ci.lower = ind_ci[1], ci.upper = ind_ci[2])
  if (!any(reg$from == x & reg$to == y)) {
    tab$component[1] <- "직접효과 (화살표 없음)"
    tab[1, c("ci.lower", "ci.upper")] <- NA_real_
  }
  out <- rbind(tab[1, ], spec, sum_row, tab[2, ])
  tot <- p0[[2]]
  out$share <- if (abs(tot) > 1e-8) 100 * out$est / tot else NA_real_
  out$share[out$kind == "total"] <- 100
  rownames(out) <- NULL
  list(table = out, many = many, n_routes = length(indirect), has_route = length(all) > 0, routes = indirect)
}

# Total effect of every ordered pair joined by a route.
wright_all <- function(point, draws, reg, vars) {
  pairs <- list()
  for (a in vars) for (b in descendants(a, reg)) pairs[[length(pairs) + 1]] <- c(a, b)
  if (!length(pairs)) return(NULL)
  fun <- function(values) {
    T <- total_effects(arrow_matrix(values, reg, vars))
    vapply(pairs, function(p) T[p[2], p[1]], 0)
  }
  B <- arrow_matrix(point, reg, vars)
  tot <- fun(point)
  D <- clean_draws(draws)
  ci <- if (is.null(D)) matrix(NA_real_, length(pairs), 2) else t(apply(t(apply(D, 1, fun)), 2, interval))
  if (length(pairs) == 1 && !is.null(D)) ci <- matrix(interval(apply(D, 1, fun)), 1)
  direct <- vapply(pairs, function(p) B[p[2], p[1]], 0)
  out <- data.frame(from = vapply(pairs, `[`, "", 1), to = vapply(pairs, `[`, "", 2), direct = direct,
                    indirect = tot - direct, total = tot, ci.lower = ci[, 1], ci.upper = ci[, 2], stringsAsFactors = FALSE)
  out[order(-abs(out$total)), , drop = FALSE]
}
