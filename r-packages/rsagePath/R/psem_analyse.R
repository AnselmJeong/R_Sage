# The piecewiseSEM workflow (docs/modules/path.md, 13): the study type is
# recorded first, the graph's testable claims are counted, missing arrows
# are tested by d-separation and Fisher's C, and the verdict decides the
# branch (keep every arrow / rejection / comparison of pre-specified
# alternatives). Exploration starts from the saturated model and reports
# selection stability. Every path is reported by its kind.

PSEM_SECTIONS <- c("연구 계획", "자료와 회귀식", "검정 가능성", "d-분리 검정", "대안 모형 비교", "탐색", "경로 계수", "효과 분해",
                   "공변인 안내", "보고", "재현 정보")
TYPE_LABEL <- c(confirmatory = "엄격한 확증", alternatives = "대안 모형 비교", exploratory = "모형 생성 (탐색)")
TYPE_STATUS <- c(confirmatory = "기각 여부와 계수 모두 확증적", alternatives = "후보 집합 안에서의 선택은 확증적",
                 exploratory = "최종 모형과 계수는 다음 연구에서 검정할 가설")
POSTHOC <- "#8e44ad"

# Rows of a path list: from, to, type (regression / covariance / independent),
# origin (prior / posthoc) and reason.
dag_rows <- function(rows, problems_env = NULL) {
  out <- list()
  for (r in rows_of(rows)) {
    a <- one(r$from)
    b <- one(r$to)
    if (is.null(a) || is.null(b) || a == b) next
    type <- one(r$type) %||% "regression"
    if (!type %in% c("regression", "covariance", "independent")) type <- "regression"
    origin <- if (identical(one(r$origin), "posthoc")) "posthoc" else "prior"
    out[[length(out) + 1]] <- data.frame(from = a, to = b, type = type, origin = origin, reason = one(r$reason) %||% "",
                                         stringsAsFactors = FALSE)
  }
  e <- if (length(out)) do.call(rbind, out) else
    data.frame(from = character(), to = character(), type = character(), origin = character(), reason = character(), stringsAsFactors = FALSE)
  key <- ifelse(e$type == "regression", paste(e$from, e$to), paste(pmin(e$from, e$to), pmax(e$from, e$to)))
  e[!duplicated(key), , drop = FALSE]
}

# Model A is the path list; B, C, D are A with the listed changes.
candidate_graphs <- function(o, type) {
  A <- dag_rows(o$paths)
  out <- list(A = A)
  if (type != "alternatives") return(out)
  alt <- rows_of(o$alternatives)
  for (nm in c("B", "C", "D")) {
    rows <- Filter(function(r) identical(one(r$model) %||% "B", nm), alt)
    if (!length(rows)) next
    g <- A
    for (r in rows) {
      a <- one(r$from)
      b <- one(r$to)
      if (is.null(a) || is.null(b) || a == b) next
      t <- one(r$type) %||% "regression"
      same <- (g$from == a & g$to == b) | (g$type != "regression" & g$from == b & g$to == a)
      if (identical(one(r$change), "remove")) g <- g[!same, , drop = FALSE]
      else if (!any(same & g$type == t)) {
        g <- g[!same, , drop = FALSE]
        g <- rbind(g, data.frame(from = a, to = b, type = t, origin = "prior", reason = "", stringsAsFactors = FALSE))
      }
    }
    out[[nm]] <- g
  }
  out
}

edge_text <- function(e) ifelse(e$type == "regression", paste(e$from, "→", e$to),
                                ifelse(e$type == "covariance", paste(e$from, "↔", e$to), paste(e$from, "⊥", e$to)))

p_eq <- function(p) ifelse(is.na(p), "p = NA", ifelse(p < 0.001, "p < 0.001", paste("p =", formatC(p, digits = 3, format = "f"))))

analyse_psem <- function(data, o) {
  type <- o$workflow$type %||% "exploratory"
  if (!type %in% names(TYPE_LABEL)) type <- "exploratory"
  alpha <- num(o$workflow$alpha, 0.05)
  src <- if (type == "exploratory") (o$structure$source %||% "saturated") else "specified"
  if (!src %in% names(SOURCE_LABEL)) src <- "saturated"
  seed <- as.integer(num(o$seed, 2026))
  R <- max(100L, as.integer(num(o$estimation$bootstrap, 1000)))
  standardized <- !identical(o$estimation$scale, "raw")
  tier <- tier_of(o)
  cluster <- one(o$variables$cluster)
  cands <- candidate_graphs(o, type)
  path_vars <- unique(unlist(lapply(cands, function(g) c(g$from, g$to))))
  vars <- if (src == "specified") path_vars else unique(names(tier))
  focus_x <- one(o$focus$exposure)
  focus_y <- one(o$focus$outcome)
  unknown <- setdiff(c(vars, cluster, focus_x, focus_y), names(data))
  if (length(unknown)) stop("데이터에 없는 변수: ", paste(unique(unknown), collapse = ", "))

  notes <- list()
  tables <- list()
  plots <- list()
  hints <- list()
  add <- function(x) {
    if (is.null(x)) return(invisible())
    if (inherits(x, "rsage_table")) tables[[x$id]] <<- x
    else if (inherits(x, "rsage_plot")) plots[[x$id]] <<- x
    else if (inherits(x, "rsage_note")) notes[[length(notes) + 1]] <<- x
    else if (inherits(x, "rsage_hint")) hints[[length(hints) + 1]] <<- x
    else if (is.list(x)) for (i in x) add(i)
  }
  used <- c("rsagePath", "piecewiseSEM")
  finish <- function(exports = list(), info = list()) {
    rsage::rs_result("path", "경로 분석", tables = unname(tables), plots = unname(plots), notes = notes, hints = hints,
                     options = o, packages = unique(used[vapply(used, has, TRUE)]), exports = exports, sections = PSEM_SECTIONS,
                     data_info = c(list(variables = vars, workflow = type), info))
  }

  # Step 0: the record of what was decided before seeing the data.
  recorded <- one(o$workflow$recorded)
  plan <- data.frame(item = c("분석 성격", "결과의 지위", "판정 규칙", "기각되었을 때", "사전 기록"),
    value = c(TYPE_LABEL[[type]], TYPE_STATUS[[type]],
              sprintf("Fisher's C의 p < %s이면 모형 기각 (모형 전체 단위로 판정)", format(alpha)),
              switch(type, confirmatory = "기각 사실과 깨진 독립 주장을 보고하고, 수정은 탐색(6A)으로 넘깁니다",
                     alternatives = "미리 정한 후보끼리 d-분리 검정 후 AIC로 비교합니다(4C). 모두 기각되면 탐색으로 넘깁니다",
                     exploratory = "탐색 결과는 다음 연구에서 검정할 가설입니다"),
              recorded %||% "적지 않음"), stringsAsFactors = FALSE)
  add(rsage::rs_table("plan", "연구 계획 (0단계)", plan, labels = c(item = "항목", value = "내용"), section = "연구 계획",
    description = "이 분석이 어느 성격인지가 이후 모든 결과의 지위를 정합니다(Jöreskog 1993). 데이터를 보기 전에 정해 문서로 남깁니다."))
  if (type != "exploratory" && is.null(recorded))
    add(note("사전 기록(분석 계획서나 방법 절 초안의 날짜)을 적지 않았습니다. 확증 결과로 보고하려면 데이터를 보기 전에 가설 모형과 판정 규칙을 정해 두었어야 합니다.", "path_no_record", "info"))
  if (type == "confirmatory" && length(rows_of(o$alternatives)))
    add(note("엄격한 확증에서는 대안 모형을 쓰지 않습니다. 대안 모형을 비교하려면 분석 성격을 '대안 모형 비교'로 바꾸세요.", "path_alternatives_ignored", "info"))

  if (src == "specified" && !nrow(cands$A)) {
    add(note("가설 모형에 경로를 넣으세요 (보내는 변수 → 받는 변수). 빠진 화살표가 검정할 가설이 됩니다.", "path_need_variables"))
    return(finish())
  }
  dup <- names(tier)[duplicated(names(tier))]
  if (length(dup)) {
    add(note(sprintf("한 변수를 두 단계에 넣었습니다: %s", paste(unique(dup), collapse = ", ")), "path_need_variables"))
    return(finish())
  }
  prep <- prepare_columns(data, vars)
  for (v in names(prep$recoded)) add(note(sprintf("%s: %s", v, prep$recoded[[v]]), "path_recoded", "info"))
  if (length(prep$dropped))
    add(note(sprintf("모형에서 뺀 변수: %s", paste(sprintf("%s (%s)", names(prep$dropped), unlist(prep$dropped)), collapse = ", ")), "path_dropped_variable"))
  vars <- prep$vars
  if (length(vars) < 2) {
    add(note("변수를 둘 이상 넣으세요. 탐색은 단계 상자에, 가설 모형은 경로 목록에 넣습니다.", "path_need_variables"))
    return(finish())
  }
  for (nm in names(cands)) {
    g <- cands[[nm]]
    cands[[nm]] <- g[g$from %in% vars & g$to %in% vars, , drop = FALSE]
  }
  bad <- Filter(function(g) has_cycle(g[g$type == "regression", , drop = FALSE]), cands)
  if (length(bad)) {
    add(note("화살표가 순환합니다 (예: A → B → A). d-분리 검정은 순환 없는 그래프(DAG)에만 씁니다.", "path_invalid_paths"))
    return(finish())
  }
  if (!is.null(cluster) && !has("lme4")) {
    add(note("lme4 패키지가 없어 묶음(환자·기관)을 무시하고 적합했습니다. install.packages(\"lme4\")", "path_backend_missing"))
    cluster <- NULL
  }

  # Step 2: one complete-case data set for every equation.
  raw <- prep$data[vars]
  cl_raw <- if (!is.null(cluster)) data[[cluster]] else NULL
  complete <- stats::complete.cases(raw) & (if (is.null(cl_raw)) TRUE else !is.na(cl_raw))
  if (sum(complete) < 10) {
    add(note(sprintf("모든 변수가 관측된 행이 %d개뿐이라 분석할 수 없습니다.", sum(complete)), "path_need_variables"))
    return(finish())
  }
  split <- NULL
  if (isTRUE(o$confirm$enabled)) {
    if (type == "exploratory") {
      split <- split_rows(complete, complete, o)
      if (!is.null(split$problem)) {
        add(note(split$problem, "path_split_too_small"))
        split <- NULL
      }
    } else add(note("확증과 대안 비교는 미리 정한 모형을 전체 자료로 검정하므로 나누지 않았습니다. 나누기는 탐색에서 씁니다.", "path_split_ignored", "info"))
  }
  dropped_n <- sum(!complete)
  add(rsage::rs_table("sample", "분석 표본 (완전 사례)", data.frame(
    item = c("데이터 행", "모든 변수가 관측된 행 (완전 사례)", "결측으로 뺀 행",
             if (!is.null(split)) c(sprintf("탐색에 쓴 행 (%.0f%%)", 100 * split$fraction), "확인에 쓴 행 (겹치지 않음)")),
    n = c(nrow(data), sum(complete), dropped_n, if (!is.null(split)) c(sum(split$find), sum(split$fit)))),
    labels = c(item = "항목", n = "행 수"), section = "자료와 회귀식",
    notes = c(if (!is.null(cluster)) sprintf("묶음 %s: %d개 (모든 식에 무작위 절편)", cluster, length(unique(cl_raw[complete]))),
              if (!is.null(split)) sprintf("완전 사례를 seed %d로 무작위로 나눴습니다. 같은 seed와 비율이면 늘 같은 행으로 나뉩니다.", seed)),
    description = "모든 식이 같은 관측치를 씁니다. 식마다 n이 다르면 d-분리 검정과 AIC가 서로 다른 표본을 섞게 됩니다."))
  if (dropped_n > 0) {
    dt <- data.frame(variable = vars, missing = vapply(vars, function(v) sum(is.na(raw[[v]])), 0),
                     kept = vapply(vars, function(v) mean(raw[[v]][complete], na.rm = TRUE), 0),
                     dropped = vapply(vars, function(v) { x <- raw[[v]][!complete]; if (all(is.na(x))) NA_real_ else mean(x, na.rm = TRUE) }, 0),
                     stringsAsFactors = FALSE)
    add(rsage::rs_table("dropout", "탈락자 특성", dt,
      labels = c(variable = "변수", missing = "결측 수", kept = "분석한 행의 평균", dropped = "뺀 행의 평균 (관측된 값)"), section = "자료와 회귀식",
      description = sprintf("결측 때문에 %d행(%.0f%%)을 뺐습니다. 뺀 행의 평균이 분석한 행과 크게 다르면 결과를 일반화할 때 조심합니다.", dropped_n, 100 * dropped_n / nrow(data))))
  }

  fams <- variable_families(vars, raw[complete, , drop = FALSE], prep, o)
  for (p in fams$problems) add(note(p, "path_family_mismatch"))
  map <- safe_names(vars)
  inv <- stats::setNames(names(map), map)
  famm <- stats::setNames(fams$family[vars], unname(map[vars]))
  make_d <- function(rows) {
    dd <- raw[rows, , drop = FALSE]
    names(dd) <- unname(map[names(dd)])
    if (!is.null(cluster)) dd$.cluster <- factor(cl_raw[rows])
    rownames(dd) <- NULL
    dd
  }
  rows_all <- complete
  rows_find <- if (is.null(split)) complete else split$find
  rows_fit <- if (is.null(split)) complete else split$fit
  d_all <- make_d(rows_all)
  use_cluster <- !is.null(cluster)
  if (use_cluster) used <- c(used, "lme4")
  if (any(famm == "negbin")) used <- c(used, "MASS")

  # The graph(s) to test.
  learned <- NULL
  if (src == "saturated") {
    if (length(unique(tier[vars])) < 2) {
      add(note("모든 변수가 한 단계에 있어 화살표 방향을 정할 수 없습니다. 먼저 정해지는 변수를 앞 단계로 옮기세요.", "path_one_tier"))
      return(finish())
    }
    kp <- knowledge_problems(o, vars, tier)
    if (length(kp)) {
      add(note(paste(kp, collapse = " / "), "path_invalid_paths"))
      return(finish())
    }
    g <- saturated_graph(vars, tier, o)
    cands <- list(A = data.frame(g, origin = "prior", reason = "", stringsAsFactors = FALSE))
  } else if (src == "learned") {
    if (!has("bnlearn")) {
      add(note("bnlearn 패키지가 없어 구조를 찾지 못했습니다. install.packages(\"bnlearn\")", "path_backend_missing"))
      return(finish())
    }
    used <- c(used, "bnlearn")
    dl <- standardize(raw[rows_find, , drop = FALSE])
    learned <- tryCatch(learned_graph(dl, vars, tier, o), error = function(e) e)
    if (inherits(learned, "error")) {
      add(note(sprintf("구조를 찾지 못했습니다: %s", conditionMessage(learned)), "path_component_failed"))
      return(finish())
    }
    add(learned_items(learned, vars, tier, o, split))
    cands <- list(A = data.frame(learned$edges, origin = "prior", reason = "", stringsAsFactors = FALSE))
  }

  layout_tier <- function(mv, reg) if (all(mv %in% names(tier))) tier[mv] else depth_of(mv, reg)
  testability_items <- function(run, label = NULL) {
    t <- run$test
    rows <- data.frame(item = c("변수 V", "화살표 A", "상관된 오차 E", "k = V(V−1)/2 − A − E", "psem 기저 집합의 주장",
                                "외생 쌍: 독립 주장으로 더함 (⊥)", "외생 쌍: 상관으로 선언 (↔)", "외생 쌍: 지정 안 함 (검정에서 빠짐)", "실제로 검정한 주장"),
                       n = c(t$V, t$A, t$E, t$k, run$basis_n %||% NA, t$exo_tested, t$exo_cov, t$exo_unclassified, NROW(run$claims)),
                       stringsAsFactors = FALSE)
    out <- list(rsage::rs_table(paste0("testability", label %||% ""), paste0("검정 가능한 주장 (1단계)", if (!is.null(label)) paste0(": 모형 ", label) else ""), rows,
      labels = c(item = "항목", n = "수"), section = "검정 가능성",
      notes = "psem은 외생 변수 쌍을 모두 기저 집합에서 뺍니다. 독립을 가설로 주장하는 쌍은 경로 목록에 ⊥로 적으면 직접 검정해 Fisher's C에 더합니다.",
      description = "모형 검정의 대상은 빠진 화살표뿐입니다. k가 0이면 포화 모형이라 검정할 내용이 없고, k가 작으면 검정력도 작습니다."))
    if (t$exo_unclassified > 0) {
      u <- t$unclassified
      shown <- utils::head(paste(inv_or(u[1, ]), "–", inv_or(u[2, ])), 6)
      out[[length(out) + 1]] <- note(sprintf("외생 변수 쌍 %d개를 상관(↔)으로도 독립(⊥)으로도 지정하지 않아 검정에서 빠졌습니다: %s%s. 연관이 당연하면 ↔, 독립을 주장하면 ⊥로 적으세요.",
                                             t$exo_unclassified, paste(shown, collapse = ", "), if (length(shown) < t$exo_unclassified) " 외" else ""), "path_exogenous_unclassified", "info")
    }
    if (nrow(run$indep_ignored %||% data.frame()))
      out[[length(out) + 1]] <- note(sprintf("⊥로 적은 쌍 중 모형 안의 외생 변수끼리가 아닌 것은 따로 더하지 않았습니다(화살표가 없는 쌍은 이미 기저 집합에 있고, 화살표가 하나도 없는 변수는 모형 밖입니다): %s",
                                             paste(edge_text(run$indep_ignored), collapse = ", ")), "path_indep_ignored", "info")
    if (isTRUE(run$saturated)) out[[length(out) + 1]] <- note("검정할 독립 주장이 없는 포화 모형입니다. psem으로 얻는 것은 식마다 알맞은 회귀를 쓰는 유연성뿐이고 모형 검정은 없습니다.", "path_saturated", "info")
    else if (NROW(run$claims) < 3) out[[length(out) + 1]] <- note(sprintf("검정한 주장이 %d개뿐이라 검정력이 작습니다. 기각되지 않아도 가설을 지지한다고 보기 어렵습니다.", NROW(run$claims)), "path_few_claims", "info")
    out
  }
  inv_or <- function(v) unname(ifelse(v %in% names(inv), inv[v], v))
  claims_table <- function(run, id, title, section = "d-분리 검정", description = NULL) {
    cl <- run$claims
    if (!NROW(cl)) return(NULL)
    rsage::rs_table(id, title, data.frame(claim = sprintf("%s ⊥ %s", cl$a, cl$b), given = ifelse(nzchar(cl$given), cl$given, "(없음)"),
                                          p = cl$p, source = cl$source, flag = ifelse(cl$p < 0.05, "p < 0.05", ""), stringsAsFactors = FALSE),
      labels = c(claim = "독립 주장", given = "조건 변수", p = "p", source = "출처", flag = "단서"), section = section,
      notes = sprintf("Fisher's C = %.2f, df = %d, %s. psem::dSep(conserve = TRUE, conditioning = TRUE).", run$C[["C"]], as.integer(run$C[["df"]]), p_eq(run$C[["p"]])),
      description = description %||% "빠진 화살표마다 '이 두 변수는 이 조건에서 독립이어야 한다'는 주장입니다. 판정은 아래 Fisher's C로 모형 전체 단위로 하고, 개별 p는 기각되었을 때 어디가 문제인지 찾는 단서로만 씁니다.")
  }
  verdict_table <- function(run, id = "verdict", title = "모형 판정 (3단계)", section = "d-분리 검정", what = "사전 모형") {
    if (isTRUE(run$saturated)) return(NULL)
    rsage::rs_table(id, title, data.frame(C = run$C[["C"]], df = run$C[["df"]], p = run$C[["p"]], k = NROW(run$claims),
                                          verdict = if (run$rejected) "기각" else "기각되지 않음", stringsAsFactors = FALSE),
      labels = c(C = "Fisher's C", df = "df (2k)", p = "p", k = "주장 수 k", verdict = "판정"), section = section,
      notes = sprintf("C = −2 Σ ln pᵢ ~ χ²(2k). 판정 기준 p < %s.", format(alpha)),
      description = sprintf("기각되면 %s이 데이터로 반박된 것입니다(확증적 결과). 기각되지 않으면 '모순되지 않는다'까지이고, 같은 독립 관계를 함의하는 동등 DAG도 똑같이 통과합니다.", what))
  }
  equations_table <- function(run, rows) {
    reg <- run$reg
    endo <- unique(reg$to)
    if (!length(endo)) return(NULL)
    r2 <- run$r2
    r2v <- function(v) {
      if (is.null(r2)) return(NA_real_)
      i <- which(as.character(r2$Response) == map[[v]])
      if (!length(i)) return(NA_real_)
      x <- if ("R.squared" %in% names(r2)) r2$R.squared[i] else r2$Marginal[i]
      suppressWarnings(as.numeric(x))
    }
    check <- vapply(endo, function(v) {
      m <- run$models[[map[[v]]]]
      f <- famm[[map[[v]]]]
      out <- character()
      if (f == "poisson" && !inherits(m, "merMod")) {
        disp <- sum(stats::residuals(m, type = "pearson")^2) / stats::df.residual(m)
        if (is.finite(disp) && disp > 1.5) out <- c(out, sprintf("과산포 %.1f: 음이항 고려", disp))
      }
      if (inherits(m, "glm") && !isTRUE(m$converged)) out <- c(out, "수렴 안 됨")
      if (inherits(m, "merMod") && isTRUE(lme4::isSingular(m))) out <- c(out, "묶음 분산 0 (singular)")
      if (!length(out)) "" else paste(out, collapse = "; ")
    }, "")
    rsage::rs_table("equations", "구조방정식 (2단계)", data.frame(
      variable = endo, parents = vapply(endo, function(v) paste(reg$from[reg$to == v], collapse = ", "), ""),
      fn = vapply(endo, function(v) (if (use_cluster) MIXED_FN else FAMILY_FN)[[fams$family[[v]]]], ""),
      how = unname(fams$how[endo]), r2 = vapply(endo, r2v, 0), check = unname(check), stringsAsFactors = FALSE),
      labels = c(variable = "내생 변수", parents = "부모 (DAG)", fn = "회귀", how = "회귀 선택", r2 = "R²", check = "점검"), section = "자료와 회귀식",
      notes = c(sprintf("모든 식이 같은 %d행을 씁니다.", sum(rows)),
                if (any(fams$family[endo] != "gaussian")) "비선형 연결 함수 식의 R²는 piecewiseSEM::rsquared의 기본 방법입니다.",
                if (use_cluster) "묶음 자료는 혼합 모형의 고정효과 R²(marginal)입니다."),
      description = "내생 변수마다 'DAG상의 부모'로 회귀한 식입니다. 회귀의 종류는 종속 변수의 분포로 정합니다(0/1 → 로지스틱, 개수 → 포아송·음이항). 출력의 질은 이 회귀들의 질을 넘지 못하므로 잔차와 과산포를 따로 점검합니다.")
  }

  # Step 5: coefficients, figure, effects and covariates of an accepted graph.
  estimate_items <- function(run, d_used, title_note = NULL, origin = NULL, boot = NULL, coef_title = "경로 계수 (5단계)", diagram_note = NULL) {
    out <- list()
    ct <- psem_coef_table(run, famm, inv)
    if (is.null(ct)) return(list(note("경로 계수를 구하지 못했습니다.", "path_fit_failed")))
    ct$origin <- if (is.null(origin)) "prior" else unname(origin[paste(ct$from, ct$to)] %||% "prior")
    ct$origin[is.na(ct$origin)] <- "prior"
    ct$status <- ifelse(ct$type == "covariance", "상관된 오차", ifelse(ct$origin == "posthoc", ifelse(ct$detected, "사후 수정 · 검출", "사후 수정 · 검출 안 됨"),
                                                                ifelse(ct$detected, "검출", "검출 안 됨")))
    if (isTRUE(o$output$coefficients)) out[[length(out) + 1]] <- rsage::rs_table("coefficients", coef_title,
      ct[, c("path", "status", "scale", "est", "ci.lower", "ci.upper", "p", "std", "mde")],
      labels = c(path = "경로", status = "구분", scale = "척도", est = "추정값", ci.lower = "95% 하한", ci.upper = "95% 상한", p = "p",
                 std = "표준화 계수", mde = "검출 가능한 최소 효과 (≈1.96×SE)"), section = "경로 계수",
      notes = c(title_note, "검출 = 95% 구간이 0을 포함하지 않음. '검출 안 됨'은 효과가 없다는 뜻이 아니라 이 자료로 검출하지 못했다는 뜻이고, 오른쪽 열은 이 자료로 검출할 수 있는 최소 효과입니다.",
                "경로가 많으면 우연히 0을 벗어나는 것도 있으므로 '확실한 경로' 같은 표현은 쓰지 않습니다.",
                if (any(ct$type == "covariance")) "상관된 오차(↔)의 값은 두 식 잔차의 편상관입니다."),
      description = "각 내생 변수를 DAG상의 부모로 회귀한 계수가 경로 계수입니다. d-분리 검정에 쓴 회귀의 계수가 아닙니다. 포함한 화살표는 구간이 0을 포함해도 모형에서 빼지 않습니다(4A).")
    reg <- ct[ct$type == "regression", , drop = FALSE]
    mv <- unique(c(run$reg$from, run$reg$to, run$cov$from, run$cov$to))
    if (isTRUE(o$plots$diagram)) {
      lay <- node_layout(mv, layout_tier(mv, run$reg))
      out[[length(out) + 1]] <- rsage::rs_plot("diagram", "경로 그림", psem_diagram(ct, lay, o$plots$labels %||% "std", standardized),
        size = diagram_size(lay), section = "경로 계수", alt = "가설 모형의 경로와 계수를 그린 그림. 실선은 검출된 경로, 점선은 검출되지 않은 경로",
        description = paste(c(diagram_note %||% "표시되지 않은 경로는 사전 가설에 따라 생략하고 d-분리 검정으로 확인한 것입니다.",
                              sprintf("실선과 숫자는 효과가 검출된 경로(%s), 점선은 포함했지만 검출되지 않은 경로입니다. 파랑은 양, 빨강은 음의 관계입니다.", if (standardized) "표준화 계수" else "추정값"),
                              if (any(ct$origin == "posthoc")) "보라색은 데이터를 본 뒤 더한 사후 수정 경로(탐색적)입니다.",
                              if (any(ct$type == "covariance")) "회색 곡선은 상관된 오차입니다."), collapse = " "))
    }
    # Effects by Wright's rules with bootstrap intervals.
    want_focus <- !is.null(focus_x) || !is.null(focus_y)
    if (want_focus || isTRUE(o$output$allEffects)) {
      if (is.null(boot)) boot <- boot_equations(run$regm, d_used, famm, use_cluster, R, seed)
      draws <- if (standardized) boot$std else boot$raw
      colnames(draws) <- NULL
      cm <- equation_coefs(run$regm, d_used, famm, use_cluster)
      point <- if (standardized) cm[, "std"] else cm[, "raw"]
      regn <- data.frame(from = inv_or(run$regm$from), to = inv_or(run$regm$to), stringsAsFactors = FALSE)
      nonlin <- names(famm)[famm != "gaussian"]
      if (want_focus) {
        if (is.null(focus_x) || is.null(focus_y) || focus_x == focus_y) {
          out[[length(out) + 1]] <- note("효과를 나누려면 노출(X)과 결과(Y)를 서로 다른 변수로 고르세요.", "path_focus_needed", "info")
        } else if (!focus_x %in% mv || !focus_y %in% mv) {
          out[[length(out) + 1]] <- note(sprintf("%s 모형에 없어 효과를 나누지 못했습니다.", josa(paste(setdiff(c(focus_x, focus_y), mv), collapse = ", "), c("이", "가"))), "path_no_route")
        } else {
          fe <- wright_effects(point, draws, regn, mv, focus_x, focus_y)
          if (!fe$has_route) {
            out[[length(out) + 1]] <- note(sprintf("이 그래프에는 %s에서 %s로 가는 화살표 경로가 없습니다.", focus_x, focus_y), "path_no_route")
          } else {
            et <- fe$table
            on_route <- unique(unlist(fe$routes))
            bad_cov <- run$cov[run$cov$from %in% c(focus_x, on_route, focus_y) & run$cov$to %in% c(focus_x, on_route, focus_y), , drop = FALSE]
            nl <- intersect(setdiff(unique(c(on_route, focus_y)), focus_x), inv_or(nonlin))
            out[[length(out) + 1]] <- rsage::rs_table("effects", sprintf("%s → %s 효과 분해", focus_x, focus_y), et[, c("component", "est", "ci.lower", "ci.upper", "share")],
              labels = c(component = "효과", est = "추정값", ci.lower = "95% 하한", ci.upper = "95% 상한", share = "총효과 중 비율(%)"), section = "효과 분해",
              notes = c(sprintf("Wright의 규칙: 경로별 간접효과는 경로 위 계수의 곱, 총효과 = 직접 + 간접 합. 구간은 %s 부트스트랩 %d회 백분위 구간입니다(모든 식을 다시 적합).",
                                if (use_cluster) "묶음 단위" else "행 단위", nrow(clean_draws(draws) %||% matrix(0, 0, 0))),
                        if (length(nl)) sprintf("%s의 식은 선형이 아니라 계수가 로그 오즈·로그 척도입니다. 계수의 곱은 확률 척도의 간접효과가 아니고, 덧셈 분해도 선형 척도에서만 성립합니다. 하나의 확률 척도 수치가 필요하면 반사실적 매개분석(mediation 패키지)을 쓰세요.", paste(nl, collapse = ", ")),
                        if (nrow(bad_cov)) sprintf("%s 사이에 상관된 오차가 있어(측정되지 않은 공통 원인), 이 연결을 거치는 간접효과는 매개로 해석할 수 없습니다.", paste(edge_text(bad_cov), collapse = ", ")),
                        "관찰 자료에서 매개 변수와 결과 사이의 교란을 DAG에 다 넣지 못했다면 'effect'보다 'association'이 정확합니다."),
              description = "직접효과는 다른 변수를 거치지 않는 부분, 간접효과는 중간 변수를 거쳐 가는 부분입니다. psem은 계수 곱의 표준오차를 주지 않으므로 구간은 부트스트랩으로 구합니다.")
            if (isTRUE(o$plots$effects)) out[[length(out) + 1]] <- rsage::rs_plot("effects", sprintf("%s → %s 효과", focus_x, focus_y), effects_plot(et, focus_x, focus_y),
              size = rsage::rs_figure_size(y_items = nrow(et), label_chars = max(nchar(et$component)), legend = FALSE), section = "효과 분해",
              alt = "직접효과, 경로별 간접효과, 간접효과 합, 총효과의 점과 95% 구간",
              description = "점은 추정값, 가로선은 95% 부트스트랩 구간입니다. 세로선(0)을 넘지 않는 구간이 0과 구별되는 효과입니다.")
            tot <- et[et$kind == "total", ]
            ind <- et[et$kind == "indirect_total", ]
            share <- if (abs(tot$est) > 1e-8) 100 * ind$est / tot$est else NA
            out[[length(out) + 1]] <- rsage::rs_hint("effect", if (is.finite(share)) sprintf("%s → %s: 총효과의 %.0f%%가 다른 변수를 거칩니다", focus_x, focus_y, share) else sprintf("%s → %s 효과 분해", focus_x, focus_y),
              text = sprintf("간접효과 합 %s [%s, %s], 총효과 %s [%s, %s]. 이 DAG가 맞다는 가정 아래의 분해입니다.", fmt(ind$est), fmt(ind$ci.lower), fmt(ind$ci.upper), fmt(tot$est), fmt(tot$ci.lower), fmt(tot$ci.upper)),
              kind = "mediation", variables = c(focus_x, focus_y), plot = if (isTRUE(o$plots$effects)) "effects")
          }
          if (isTRUE(o$covariates$guide)) {
            out[[length(out) + 1]] <- covariate_items(focus_x, focus_y, mv, regn, run$cov[, c("from", "to")], data, prep)
            if (has("dagitty")) used <<- c(used, "dagitty")
          }
        }
      }
      if (isTRUE(o$output$allEffects)) {
        ae <- tryCatch(wright_all(point, draws, regn, mv), error = function(e) NULL)
        if (!is.null(ae) && nrow(ae)) out[[length(out) + 1]] <- rsage::rs_table("all_effects", "모든 변수 쌍의 효과", ae,
          labels = c(from = "앞 변수", to = "뒤 변수", direct = "직접", indirect = "간접", total = "총효과", ci.lower = "총효과 95% 하한", ci.upper = "총효과 95% 상한"),
          section = "효과 분해", description = "화살표 경로로 이어진 모든 쌍의 직접·간접·총효과(Wright의 규칙)입니다. 총효과 크기 순입니다.")
      }
    } else out[[length(out) + 1]] <- note("노출(X)과 결과(Y)를 고르면 직접·간접효과를 나누고 공변인을 안내합니다.", "path_focus_needed", "info")
    attr(out, "coef") <- ct
    out
  }

  report <- list(type = type)
  main_run <- NULL
  d_main <- d_all
  rows_main <- rows_all

  if (type %in% c("confirmatory", "alternatives") || src == "specified") {
    # Steps 1-4 on the pre-specified graph(s).
    runs <- lapply(cands, function(g) run_candidate(g, d_all, famm, use_cluster, map, alpha))
    if (src == "specified" && type == "exploratory" && !is.null(split)) {
      runs <- lapply(cands, function(g) run_candidate(g, make_d(rows_fit), famm, use_cluster, map, alpha))
      d_main <- make_d(rows_fit)
      rows_main <- rows_fit
      add(note(sprintf("확인용 %d행만으로 검정·추정했습니다. 이 경로 목록을 탐색용 행에서 얻었다면 이 결과가 독립 표본 확인입니다.", sum(rows_fit)), "path_split", "info"))
    }
    failed <- Filter(function(r) !is.null(r$error), runs)
    if (length(failed)) {
      add(note(paste(sprintf("모형 %s: %s", names(failed), vapply(failed, `[[`, "", "error")), collapse = " / "), "path_fit_failed"))
      if (length(failed) == length(runs)) return(finish())
      runs <- Filter(function(r) is.null(r$error), runs)
    }
    for (nm in names(runs)) {
      w <- runs[[nm]]$warnings
      w <- w[!grepl("nobars|reformulas|Fisher's C has been adjusted", w)]
      if (length(w)) add(note(sprintf("모형 %s 적합 경고: %s", nm, paste(utils::head(unique(w), 3), collapse = " / ")), "path_backend_warning", "info"))
    }
    A <- cands$A
    reasons <- A
    add(rsage::rs_table("dag", "가설 모형과 근거 (1단계)", data.frame(path = edge_text(reasons),
        kind = c(regression = "화살표", covariance = "상관된 오차", independent = "독립 주장 (외생 쌍)")[reasons$type],
        origin = ifelse(reasons$origin == "posthoc", "사후 수정", "사전"), reason = ifelse(nzchar(reasons$reason), reasons$reason, "(근거 없음)"), stringsAsFactors = FALSE),
      labels = c(path = "경로", kind = "종류", origin = "정한 시점", reason = "근거"), section = "검정 가능성",
      notes = "근거는 시간 순서가 가장 강하고, 그다음이 기전, 그다음이 선행 연구입니다. 같은 현상을 두 방식으로 잰 변수나 숨은 공통 원인이 의심되는 쌍은 화살표가 아니라 상관된 오차(↔)로 둡니다.",
      description = "모형 A의 화살표와 상관된 오차, 직접 검정할 외생 쌍입니다. 빠진 화살표는 '내 가설은 이 경로가 없다'는 주장입니다."))
    if (any(A$type != "independent" & !nzchar(A$reason)))
      add(note(sprintf("근거를 적지 않은 경로가 %d개 있습니다. 보고서에는 화살표와 빠진 화살표마다 근거가 필요합니다.", sum(A$type != "independent" & !nzchar(A$reason))), "path_no_reason", "info"))

    if (type == "alternatives" && length(runs) > 1) {
      add(lapply(names(runs), function(nm) testability_items(runs[[nm]], nm)))
      for (nm in names(runs)) add(claims_table(runs[[nm]], paste0("claims", nm), sprintf("d-분리 검정: 모형 %s", nm)))
      all_vars <- unique(unlist(lapply(runs, `[[`, "vars")))
      aics <- lapply(runs, function(r) tryCatch(loglik_aic(r$regm, unname(map[all_vars]), d_all, famm, use_cluster), error = function(e) NULL))
      ok <- vapply(names(runs), function(nm) !runs[[nm]]$rejected && !is.null(aics[[nm]]), TRUE)
      aicc <- vapply(aics, function(a) if (is.null(a)) NA_real_ else a[["aicc"]], 0)
      delta <- ifelse(ok, aicc - min(aicc[ok], Inf), NA_real_)
      wts <- ifelse(ok, exp(-delta / 2) / sum(exp(-delta[ok] / 2)), NA_real_)
      changes <- vapply(names(runs), function(nm) if (nm == "A") "기준 모형" else {
        rr <- Filter(function(r) identical(one(r$model) %||% "B", nm), rows_of(o$alternatives))
        paste(vapply(rr, function(r) sprintf("%s %s", if (identical(one(r$change), "remove")) "빼기" else "더하기",
                                               edge_text(data.frame(from = one(r$from) %||% "?", to = one(r$to) %||% "?", type = one(r$type) %||% "regression"))), ""), collapse = ", ")
      }, "")
      interp <- ifelse(!ok, "기각 (비교에서 탈락)", ifelse(delta < 2, "가장 지지되거나 사실상 구별되지 않음 (ΔAICc < 2)", ifelse(delta < 4, "약간 덜 지지됨", ifelse(delta < 10, "덜 지지됨 (4~7)", "거의 지지되지 않음 (≥ 10)"))))
      cmp <- data.frame(model = names(runs), changes = changes, k = vapply(runs, function(r) NROW(r$claims), 0),
                        C = vapply(runs, function(r) r$C[["C"]], 0), p = vapply(runs, function(r) r$C[["p"]], 0),
                        aic = vapply(aics, function(a) if (is.null(a)) NA_real_ else a[["aic"]], 0), aicc = aicc, delta = delta, weight = wts,
                        dsep_aic = vapply(names(runs), function(nm) if (is.null(aics[[nm]])) NA_real_ else runs[[nm]]$C[["C"]] + 2 * aics[[nm]][["K"]], 0),
                        interp = interp, stringsAsFactors = FALSE)
      add(rsage::rs_table("comparison", "대안 모형 비교 (4C)", cmp,
        labels = c(model = "모형", changes = "A와 다른 점", k = "주장 수", C = "Fisher's C", p = "p", aic = "AIC (로그우도)", aicc = "AICc", delta = "ΔAICc",
                   weight = "Akaike 가중치", dsep_aic = "d-sep AIC (C + 2K)", interp = "해석"), section = "대안 모형 비교",
        notes = c(sprintf("먼저 후보마다 d-분리 검정을 하고(p < %s면 탈락), 남은 후보를 같은 완전 사례 %d행에서 최대우도로 적합한 로그우도 AICc로 비교했습니다(Shipley & Douma 2020).", format(alpha), sum(rows_all)),
                  "로그우도 AIC는 부모가 없는 변수도 절편만 있는 식(x ~ 1)으로 넣어 모든 변수의 우도를 더합니다. 상관된 오차는 우도에 들어가지 않습니다.",
                  if (use_cluster) "혼합 모형은 비교를 위해 REML = FALSE로 다시 적합했습니다."),
        description = "ΔAICc < 2면 사실상 구별되지 않고, 4~7이면 덜 지지되며, 10 이상이면 거의 지지되지 않습니다. 데이터를 본 뒤 후보를 더하기 시작하면 그 시점부터 탐색입니다."))
      survivors <- names(runs)[ok]
      if (length(survivors) > 1) {
        s <- cmp[ok, ]
        eq <- s$model[abs(s$aic - s$aic[which.min(s$aicc)]) < 1e-6]
        if (length(eq) > 1) add(note(sprintf("모형 %s의 AIC가 같습니다. 같은 독립 관계를 함의하는 동등 DAG일 수 있으니 방향은 시간 순서 같은 자료 밖 근거로 정하세요.", paste(eq, collapse = ", ")), "path_equivalent", "info"))
      }
      if (!length(survivors)) {
        report$rejected <- TRUE
        add(rsage::rs_hint("verdict", "미리 정한 후보 모형이 모두 기각되었습니다",
          text = "후보 집합 안에 자료와 모순되지 않는 모형이 없습니다(확증적 결과). 기각된 모형의 계수는 해석하지 않습니다. 수정은 탐색(6A)으로 하고, 결과는 다음 연구의 가설로 보고합니다.",
          evidence = paste(sprintf("%s: C = %.2f, %s", cmp$model, cmp$C, p_eq(cmp$p)), collapse = "; "), kind = "verdict"))
        add(broken_claim_items(runs$A, cands$A, o, tier, alpha))
      } else {
        best <- survivors[which.min(aicc[survivors])]
        main_run <- runs[[best]]
        report$best <- best
        report$comparison <- cmp
        add(rsage::rs_hint("verdict", sprintf("후보 중 모형 %s가 가장 지지됩니다 (ΔAICc = 0)", best),
          text = sprintf("기각되지 않은 후보 %d개를 AICc로 비교했습니다. 후보 집합 안에서의 선택은 확증적입니다. 아래 경로 계수는 모형 %s의 것입니다.", length(survivors), best),
          evidence = paste(sprintf("%s: ΔAICc %s, 가중치 %s", cmp$model[ok], fmt(cmp$delta[ok]), fmt(cmp$weight[ok])), collapse = "; "), kind = "verdict"))
      }
    } else {
      if (type == "alternatives") add(note("대안 모형(B, C, D)을 적지 않아 모형 A 하나만 검정했습니다. '대안 모형' 목록에 A와 다른 점을 적으세요.", "path_no_alternatives", "info"))
      run <- runs[[1]]
      add(testability_items(run))
      add(claims_table(run, "claims", "d-분리 검정: 독립 주장 (3단계)"))
      add(verdict_table(run, what = if (type == "exploratory") "이 모형" else "사전 모형"))
      report$run <- run
      if (type == "exploratory") {
        # Step 6A: a modified graph; compare with the graph before the post-hoc paths.
        prior <- A[A$origin != "posthoc", , drop = FALSE]
        if (any(A$origin == "posthoc") && nrow(prior[prior$type == "regression", , drop = FALSE])) {
          before <- run_candidate(prior, d_main, famm, use_cluster, map, alpha)
          post <- A[A$origin == "posthoc", , drop = FALSE]
          add(rsage::rs_table("modification", "사후 수정 (6A)", data.frame(
            step = c("수정 전 (사전 경로만)", sprintf("수정 후 (+ %s)", paste(edge_text(post), collapse = ", "))),
            C = c(before$C[["C"]], run$C[["C"]]), df = c(before$C[["df"]], run$C[["df"]]), p = c(before$C[["p"]], run$C[["p"]]),
            reason = c("", paste(ifelse(nzchar(post$reason), post$reason, "(근거 없음)"), collapse = " / ")), stringsAsFactors = FALSE),
            labels = c(step = "모형", C = "Fisher's C", df = "df", p = "p", reason = "수정 근거"), section = "탐색",
            notes = c("수정은 한 번에 하나씩 하고, 데이터상의 근거와 이론상의 근거를 구분해 기록합니다.",
                      if (nrow(post) > 1) "여러 번 넣고 빼서야 맞았다면 원래 이론이 상당히 틀렸다고 적습니다."),
            description = "데이터를 본 뒤 더한 경로는 탐색적입니다. 수정 후 적합도는 확증이 아니며, 가능하면 독립 표본에서 확인합니다."))
          report$modification <- list(before = before, post = post)
        }
        main_run <- run
        add(rsage::rs_hint("verdict", if (isTRUE(run$saturated)) "탐색: 검정할 주장이 없는 모형입니다" else sprintf("탐색 모형의 정합성 점검: Fisher's C = %.2f, %s", run$C[["C"]], p_eq(run$C[["p"]])),
          text = "데이터를 보며 고친 모형이라 이 적합도는 확증적 검정이 아닙니다. 최종 모형과 계수는 다음 연구에서 검정할 가설로 보고합니다.", kind = "verdict"))
      } else if (run$saturated) {
        main_run <- run
        add(rsage::rs_hint("verdict", "검정할 주장이 없는 포화 모형입니다",
          text = "빠진 화살표가 없어 자료와 어긋날 수 없습니다. 모형 검정 없이 계수만 추정했습니다. 가설로 '없다'고 주장하는 경로를 빼야 검정할 내용이 생깁니다.", kind = "verdict"))
      } else if (!run$rejected) {
        main_run <- run
        add(rsage::rs_hint("verdict", sprintf("사전 모형이 기각되지 않았습니다 (Fisher's C = %.2f, df = %d, %s)", run$C[["C"]], as.integer(run$C[["df"]]), p_eq(run$C[["p"]])),
          text = "자료가 가설과 모순되지 않는다는 뜻까지입니다. 검정력이 부족하면 실제로 있는 경로도 통과할 수 있고, 동등 DAG도 똑같이 통과합니다. 포함한 화살표는 구간이 0을 포함해도 빼지 않고 추정합니다(4A).",
          evidence = sprintf("독립 주장 %d개, 판정 기준 p < %s", NROW(run$claims), format(alpha)), kind = "verdict"))
      } else {
        report$rejected <- TRUE
        add(rsage::rs_hint("verdict", sprintf("사전 모형이 기각되었습니다 (Fisher's C = %.2f, df = %d, %s)", run$C[["C"]], as.integer(run$C[["df"]]), p_eq(run$C[["p"]])),
          text = "가설이 데이터로 반박된 확증적 결과입니다(4B). 기각된 DAG의 계수는 편향되었을 수 있어 추정하지 않았습니다. 아래 깨진 독립 주장을 보고, 수정은 탐색(6A)으로 합니다. 화살표를 더 빼면 깨진 주장은 그대로 남습니다.",
          kind = "verdict"))
        add(broken_claim_items(run, A, o, tier, alpha))
      }
    }
  } else {
    # Exploration from the saturated or learned graph (6B).
    d_find <- make_d(rows_find)
    run <- run_candidate(cands$A, d_find, famm, use_cluster, map, alpha)
    if (!is.null(run$error)) {
      add(note(paste("모형을 적합하지 못했습니다:", run$error), "path_fit_failed"))
      return(finish())
    }
    add(testability_items(run))
    report$run <- run
    if (src == "learned") {
      add(claims_table(run, "claims", "d-분리 검정: 찾은 구조 (정합성 점검)"))
      add(verdict_table(run, title = "찾은 구조의 정합성 점검", what = "찾은 구조"))
      main_run <- run
      d_main <- d_find
      rows_main <- rows_find
      if (!is.null(split)) {
        chk <- run_candidate(cands$A, make_d(rows_fit), famm, use_cluster, map, alpha)
        if (is.null(chk$error)) {
          add(claims_table(chk, "claims_confirm", "독립 표본 확인: 찾은 구조의 d-분리 검정"))
          add(verdict_table(chk, id = "verdict_confirm", title = "독립 표본 확인", what = "찾은 구조"))
          main_run <- chk
          d_main <- make_d(rows_fit)
          rows_main <- rows_fit
          report$confirm <- chk
        }
      }
      add(rsage::rs_hint("verdict", "탐색: 데이터에서 찾은 구조입니다",
        text = if (is.null(split)) "같은 자료로 구조를 찾고 검정했으므로 Fisher's C는 확증이 아니라 정합성 점검입니다. 찾은 구조는 다음 연구에서 검정할 가설입니다."
               else "구조는 탐색용 행에서 찾고, 겹치지 않는 확인용 행에서 d-분리 검정과 계수 추정을 했습니다.", kind = "verdict"))
    } else {
      # 6B: simplify the saturated graph by a stated rule and report how
      # often each path is selected in bootstrap resamples.
      ct_s <- psem_coef_table(run, famm, inv)
      if (is.null(ct_s)) {
        add(note("포화 모형의 계수를 구하지 못했습니다.", "path_fit_failed"))
        return(finish())
      }
      boot <- boot_equations(run$regm, d_find, famm, use_cluster, R, seed)
      stab <- colMeans(boot$sig, na.rm = TRUE)
      reg_s <- ct_s[ct_s$type == "regression", , drop = FALSE]
      keyr <- paste(inv_or(run$regm$from), inv_or(run$regm$to))
      reg_s$stability <- stab[match(paste(reg_s$from, reg_s$to), keyr)]
      keep <- reg_s[reg_s$detected, c("from", "to"), drop = FALSE]
      simp_edges <- rbind(data.frame(from = keep$from, to = keep$to, type = rep("regression", nrow(keep)), stringsAsFactors = FALSE),
                          cands$A[cands$A$type == "covariance", c("from", "to", "type"), drop = FALSE])
      simp_edges$origin <- "posthoc"
      simp_edges$reason <- "포화 모형에서 95% 구간이 0을 포함하지 않음"
      simp <- if (nrow(keep)) run_candidate(simp_edges, d_find, famm, use_cluster, map, alpha) else NULL
      if (!is.null(simp) && !is.null(simp$error)) simp <- NULL
      ct_simp <- if (!is.null(simp)) psem_coef_table(simp, famm, inv) else NULL
      simp_std <- if (!is.null(ct_simp)) ct_simp$std[match(paste(reg_s$from, reg_s$to), paste(ct_simp$from, ct_simp$to))] else NA_real_
      add(rsage::rs_table("simplification", "포화 모형의 단순화와 선택 안정성 (6B)", data.frame(
        path = reg_s$path, est = reg_s$est, ci.lower = reg_s$ci.lower, ci.upper = reg_s$ci.upper, std = reg_s$std,
        decision = ifelse(reg_s$detected, "남김", "제거"), stability = 100 * reg_s$stability, simp = simp_std, stringsAsFactors = FALSE),
        labels = c(path = "경로", est = "포화 모형 추정값", ci.lower = "95% 하한", ci.upper = "95% 상한", std = "표준화 계수",
                   decision = "선택 규칙 적용", stability = "선택 안정성 (%)", simp = "단순화 모형 표준화 계수"),
        section = "탐색",
        notes = c("선택 규칙: 포화 모형에서 95% 구간이 0을 포함한 경로를 제거한다(후진 단계적 선택).",
                  sprintf("선택 안정성 = %s 부트스트랩 %d회마다 같은 규칙을 적용했을 때 그 경로가 남은 비율.", if (use_cluster) "묶음 단위" else "행 단위", boot$R),
                  "단순화 모형의 계수는 선택 때문에 과대추정되었을 수 있습니다. 계수는 포화 모형 값을 기준으로 봅니다."),
        description = "남은 계수는 과대추정되고 선택 후 신뢰구간은 너무 좁으며, 경계 근처의 경로는 표본에 따라 들어갔다 빠집니다. 안정성이 50% 근처인 경로는 이 자료로 있다 없다를 말하기 어렵습니다."))
      if (!is.null(simp)) {
        add(claims_table(simp, "claims_simplified", "단순화 모형의 d-분리 검정 (정합성 점검)", section = "탐색",
          description = "단순화 모형을 다시 psem에 넣은 결과입니다. 개별 경로는 당연히 통과하지만, 여러 경로를 한꺼번에 뺀 공동 효과나 조건 집합이 바뀐 영향은 여기서 걸립니다. 확증이 아닙니다."))
        add(verdict_table(simp, id = "verdict_simplified", title = "단순화 모형의 정합성 점검", section = "탐색", what = "단순화 모형"))
        report$simplified <- simp
        if (!is.null(split)) {
          chk <- run_candidate(simp_edges, make_d(rows_fit), famm, use_cluster, map, alpha)
          if (is.null(chk$error)) {
            add(claims_table(chk, "claims_confirm", "독립 표본 확인: 단순화 모형의 d-분리 검정", section = "탐색",
              description = "탐색용 행에서 고른 단순화 모형을 겹치지 않는 확인용 행에서 검정했습니다. 같은 자료를 두 번 쓰지 않았으므로 이 판정은 확증적입니다."))
            add(verdict_table(chk, id = "verdict_confirm", title = "독립 표본 확인", section = "탐색", what = "단순화 모형"))
            report$confirm <- chk
          }
        }
      }
      report$stability <- reg_s
      main_run <- run
      d_main <- d_find
      rows_main <- rows_find
      ndet <- sum(reg_s$detected)
      add(rsage::rs_hint("verdict", sprintf("탐색: 포화 모형의 경로 %d개 중 %d개가 검출되었습니다", nrow(reg_s), ndet),
        text = paste0("포화 모형의 모든 경로 추정값이 주 결과입니다. 단순화 모형은 가설 생성용이고, 그 적합도는 확증이 아니라 정합성 점검입니다.",
                      if (!is.null(report$confirm)) sprintf(" 확인용 행에서 단순화 모형은 %s(C = %.2f, %s).", if (report$confirm$rejected) "기각되었습니다" else "기각되지 않았습니다", report$confirm$C[["C"]], p_eq(report$confirm$C[["p"]])) else ""),
        evidence = if (ndet) paste(utils::head(sprintf("%s (안정성 %.0f%%)", reg_s$path[reg_s$detected], 100 * reg_s$stability[reg_s$detected]), 6), collapse = ", ") else "검출된 경로 없음",
        kind = "verdict", suggestions = if (ndet) list(rsage::rs_suggest("단순화 모형을 경로 목록으로 열기", "org.rsage.path/path",
          exploratory_options(o, simp_edges, "포화 모형에서 95% 구간이 0을 포함하지 않음"), title = "경로 분석: 단순화 모형"))))
      add(estimate_items(run, d_find, title_note = "포화 모형(가능한 경로 모두)의 추정값입니다. 탐색의 주 결과입니다.", boot = boot,
                         coef_title = "포화 모형의 경로 계수", diagram_note = "단계 순서상 가능한 경로를 모두 넣은 포화 모형입니다."))
      main_run <- NULL
    }
  }
  if (!is.null(main_run)) {
    eq_rows <- rows_main
    add(equations_table(main_run, eq_rows))
    origin <- stats::setNames(main_run$edges$origin, paste(main_run$edges$from, main_run$edges$to))
    if (any(main_run$edges$type == "covariance")) {
      cv <- main_run$edges[main_run$edges$type == "covariance", ]
      origin <- c(origin, stats::setNames(cv$origin, paste(cv$to, cv$from)))
    }
    ei <- estimate_items(main_run, d_main, origin = origin,
                         diagram_note = if (src != "specified") "데이터에서 찾은 구조입니다(탐색적)." else NULL)
    report$coef <- attr(ei, "coef")
    add(ei)
  } else if (!is.null(report$run) && is.null(report$stability)) {
    add(equations_table(report$run, rows_all))
  } else if (!is.null(report$run)) {
    add(equations_table(report$run, rows_find))
    report$coef <- psem_coef_table(report$run, famm, inv)
  }

  # Step 7: reporting text.
  add(report_items(report, alpha, sum(rows_all), dropped_n, R, fams, use_cluster, cands, o))
  code <- psem_code(cands, report, vars, fams$family, cluster, src)
  add(rsage::rs_table("code", "psem 코드 (재현)", data.frame(line = code), labels = c(line = "R"), section = "재현 정보",
    description = "이 결과의 d-분리 검정과 계수를 piecewiseSEM으로 다시 얻는 코드입니다. 데이터 이름은 data로 바꿔 쓰세요."))
  pk <- c(sprintf("분석 성격: %s", TYPE_LABEL[[type]]), sprintf("구조: %s", SOURCE_LABEL[[src]]),
          sprintf("판정: Fisher's C, α = %s", format(alpha)), sprintf("부트스트랩: %d회, %s, seed %d", R, if (use_cluster) "묶음 단위" else "행 단위", seed),
          sprintf("자료: 완전 사례 %d행%s", sum(rows_all), if (!is.null(split)) sprintf(" (탐색 %d / 확인 %d)", sum(split$find), sum(split$fit)) else ""))
  add(rsage::rs_table("provenance", "재현 정보", data.frame(item = pk), labels = c(item = "항목"), section = "재현 정보",
    description = "같은 결과를 다시 얻는 데 필요한 조건입니다. 패키지 버전은 아래 줄에 있습니다."))
  exports <- list()
  fit_obj <- (main_run %||% report$run)$fit
  if (isTRUE(o$export$model$enabled) && !is.null(fit_obj)) exports[[o$export$model$saveAs %||% "path_model"]] <- fit_obj
  finish(exports, list(n = sum(rows_all), structure = src))
}

# Options that reopen a graph as an exploratory path list.
exploratory_options <- function(o, edges, reason) {
  paths <- lapply(seq_len(nrow(edges)), function(i) list(from = edges$from[i], type = edges$type[i], to = edges$to[i],
                                                         origin = edges$origin[i] %||% "posthoc", reason = edges$reason[i] %||% reason))
  opts <- list(workflow = list(type = "exploratory", alpha = o$workflow$alpha), structure = list(source = "specified"), paths = paths,
               variables = variables_options(o),
               families = o$families, estimation = o$estimation, seed = as.integer(num(o$seed, 2026)))
  fx <- one(o$focus$exposure)
  fy <- one(o$focus$outcome)
  if (!is.null(fx) || !is.null(fy)) opts$focus <- Filter(Negate(is.null), list(exposure = fx, outcome = fy))
  opts
}

# Step 4B / 6A: the broken claims, and one button per claim that reopens the
# graph with a link between that pair (direction from the tiers when they
# say, else a correlated error) as an exploratory modification.
broken_claim_items <- function(run, A, o, tier, alpha) {
  cl <- run$claims
  if (!NROW(cl)) return(NULL)
  cl <- cl[order(cl$p), , drop = FALSE]
  broken <- cl[cl$p < 0.05, , drop = FALSE]
  if (!nrow(broken)) broken <- utils::head(cl, 1)
  out <- list()
  sug <- lapply(seq_len(min(nrow(broken), 3)), function(i) {
    a <- broken$a[i]
    b <- broken$b[i]
    ta <- if (a %in% names(tier)) tier[[a]] else NA
    tb <- if (b %in% names(tier)) tier[[b]] else NA
    link <- if (!is.na(ta) && !is.na(tb) && ta != tb) {
      if (ta < tb) data.frame(from = a, to = b, type = "regression") else data.frame(from = b, to = a, type = "regression")
    } else data.frame(from = a, to = b, type = "covariance")
    new <- rbind(A[, c("from", "to", "type", "origin", "reason")],
                 data.frame(link, origin = "posthoc", reason = sprintf("깨진 독립 주장 %s ⊥ %s (%s)", a, b, p_eq(broken$p[i])), stringsAsFactors = FALSE))
    rsage::rs_suggest(sprintf("%s 더해 탐색으로 열기", josa(edge_text(link), c("을", "를"))), "org.rsage.path/path",
                      exploratory_options(o, new, ""), title = sprintf("경로 분석: 수정 (%s)", edge_text(link)))
  })
  rsage::rs_hint("broken", sprintf("깨진 독립 주장 %d개", sum(cl$p < 0.05)),
    text = "기각을 해소하는 수정은 대개 깨진 주장의 쌍 사이에 화살표나 상관된 오차를 더하는 것입니다. 방향은 시간 순서와 기전으로 정하고, 정할 수 없으면 상관된 오차로 둡니다. 수정은 한 번에 하나씩 하고 탐색적이라고 밝힙니다.",
    evidence = paste(utils::head(sprintf("%s ⊥ %s | %s: %s", broken$a, broken$b, ifelse(nzchar(broken$given), broken$given, "∅"), p_eq(broken$p)), 5), collapse = "; "),
    kind = "modification", variables = unique(c(broken$a, broken$b)), suggestions = sug)
}

# Step 7: methods and results sentences, and how each kind of path is reported.
report_items <- function(report, alpha, n, dropped, R, fams, cluster, cands, o) {
  type <- report$type
  run <- report$run
  fam_used <- unique(fams$family)
  fn_text <- paste(vapply(fam_used, function(f) (if (cluster) MIXED_FN else FAMILY_FN)[[f]], ""), collapse = ", ")
  common <- sprintf("분석에는 모든 변수가 관측된 %d명의 완전 사례를 사용하였다%s. 각 내생 변수는 DAG상의 부모로 회귀하였으며(%s), d-분리 검정은 piecewiseSEM의 회귀 기울기 방법(conserve = TRUE)으로 하였다. 판정 기준은 Fisher's C의 p < %s였다.",
                    n, if (dropped) sprintf("(결측으로 %d명 제외)", dropped) else "", fn_text, format(alpha))
  methods <- switch(type,
    confirmatory = paste("경로 모형은 분석 전에 수립한 인과 가설에 따라 구성하였다. 가설상 존재하지 않는 경로가 함의하는 조건부 독립을 합집합 기저 집합으로 도출하여 각각 검정하고, Fisher's C 통계량으로 통합하였다. 가설에 포함한 경로는 추정치의 95% 신뢰구간이 0을 포함하더라도 모형에서 제거하지 않았다.", common,
                         sprintf("간접효과의 95%% 신뢰구간은 %d회 부트스트랩 재표집으로 구하였다.", R)),
    alternatives = paste(sprintf("분석 전에 %d개의 경쟁 인과 모형을 명시하였다. 각 모형을 d-분리 검정으로 평가하고, 기각되지 않은 모형은 같은 완전 사례 자료에서 최대우도로 적합한 로그우도 기반 AICc로 비교하였다.", length(cands)), common),
    exploratory = paste(if (!is.null(report$stability)) sprintf("모든 가능한 경로를 포함한 포화 모형을 먼저 적합하였다. 이어 95%% 신뢰구간이 0을 포함한 경로를 제거한 단순화 모형을 구성하고, 그 정합성을 d-분리 검정으로 점검하였다. 제거할 경로를 같은 자료에서 선택하였으므로 단순화 모형의 적합도는 확증적 검정이 아니며, 이 모형은 후속 연구에서 검정할 가설로 제시한다. 각 경로의 선택 안정성은 %d회 부트스트랩 재표집에서 같은 규칙을 적용해 평가하였다.", R)
                        else if (!is.null(report$modification)) "사전 모형을 자료에 비추어 수정하였다. 수정은 깨진 독립 주장에 대응하는 경로를 하나씩 더하는 방식으로 하였고, 수정 순서와 근거, 수정 전후의 적합도를 함께 보고한다. 수정된 모형은 탐색적이며 후속 연구에서 검정할 가설로 제시한다."
                        else "경로 구조는 자료를 보며 정하였으므로 이 분석은 탐색적이며, 결과는 후속 연구에서 검정할 가설로 제시한다.", common))
  results <- character()
  verdict_of <- function(r) sprintf("Fisher's C = %.2f, df = %d, %s", r$C[["C"]], as.integer(r$C[["df"]]), p_eq(r$C[["p"]]))
  if (!is.null(run) && !isTRUE(run$saturated) && type != "exploratory") {
    results <- c(results, if (isTRUE(report$rejected)) {
      cl <- run$claims[run$claims$p < 0.05, , drop = FALSE]
      sprintf("사전 모형은 기각되었다(%s). %s", verdict_of(run),
              if (nrow(cl)) paste0("깨진 독립 주장: ", paste(sprintf("%s ⊥ %s | {%s} (%s)", cl$a, cl$b, cl$given, p_eq(cl$p)), collapse = "; "), ".") else "")
    } else sprintf("사전 모형은 자료와 모순되지 않았다(%s).", verdict_of(run)))
  }
  if (!is.null(report$best)) results <- c(results, sprintf("기각되지 않은 후보 중 모형 %s의 AICc가 가장 작았다.", report$best))
  ct <- report$coef
  if (!is.null(ct) && !isTRUE(report$rejected)) {
    reg <- ct[ct$type == "regression", , drop = FALSE]
    det <- reg[reg$detected, , drop = FALSE]
    nd <- reg[!reg$detected, , drop = FALSE]
    est_text <- function(r) sprintf("%s (b = %s, 95%% CI %s – %s)", r$path, fmt(r$est), fmt(r$ci.lower), fmt(r$ci.upper))
    if (nrow(det)) results <- c(results, sprintf("효과가 검출된 경로: %s.", paste(vapply(seq_len(nrow(det)), function(i) est_text(det[i, ]), ""), collapse = "; ")))
    if (nrow(nd)) results <- c(results, sprintf("포함했지만 효과가 검출되지 않은 경로: %s.", paste(vapply(seq_len(nrow(nd)), function(i) est_text(nd[i, ]), ""), collapse = "; ")))
  }
  if (!is.null(report$confirm)) results <- c(results, sprintf("독립 확인 표본에서 %s(%s).", if (report$confirm$rejected) "기각되었다" else "기각되지 않았다", verdict_of(report$confirm)))
  caption <- switch(type,
    exploratory = "실선과 숫자는 95% 신뢰구간이 0을 포함하지 않은 경로, 점선은 포함한 경로다. 이 구조는 자료를 보며 정한 탐색적 모형이다.",
    "표시되지 않은 경로는 사전 가설에 따라 생략하고 d-분리 검정으로 확인한 것이다. 실선과 숫자는 효과가 검출된 경로, 점선은 포함했지만 검출되지 않은 경로다.")
  if (any(cands$A$origin == "posthoc")) caption <- paste(caption, "보라색은 사후 수정 경로(탐색적)다.")
  rows <- data.frame(item = c("방법 절", if (length(results)) "결과", "그림 설명"),
                     text = c(methods, if (length(results)) paste(results, collapse = " "), caption), stringsAsFactors = FALSE)
  kinds <- data.frame(
    kind = c("사전에 생략한 경로", "포함했고 효과가 검출된 경로", "포함했지만 검출되지 않은 경로", "사후 수정 경로"),
    text = c("생략 근거, 각 독립 주장의 p, Fisher's C (자유도, p)", "추정값, 95% 신뢰구간", "추정값, 95% 신뢰구간, '검출되지 않았다'", "수정 순서와 근거, 수정 전후 적합도, '탐색적' 명시"),
    figure = c("그리지 않음", "실선 + 숫자", "점선", "보라색"), stringsAsFactors = FALSE)
  list(
    rsage::rs_table("report_text", "보고 문장 (7단계)", rows, labels = c(item = "항목", text = "문장"), section = "보고",
      description = "논문 방법·결과 절과 그림 설명에 옮겨 쓸 초안입니다. 숫자는 이 결과에서 채웠습니다. 사전 기록 날짜와 각 경로의 근거를 덧붙이세요."),
    rsage::rs_table("report_rules", "경로 종류별 보고 규칙", kinds, labels = c(kind = "경로의 종류", text = "방법·결과에 적을 것", figure = "그림"), section = "보고",
      description = "독자가 '그림에 없는 경로 = 효과 없음'으로 읽지 않게, 세 종류의 경로를 끝까지 구분해 보고합니다. 구간이 0을 벗어난 경로만 그리는 방식은 쓰지 않습니다."))
}

# R code that reproduces the d-separation tests and coefficients.
psem_code <- function(cands, report, vars, family, cluster, src) {
  bt <- function(v) ifelse(make.names(v) == v, v, paste0("`", v, "`"))
  one_model <- function(g, name) {
    reg <- g[g$type == "regression", , drop = FALSE]
    cov <- g[g$type == "covariance", , drop = FALSE]
    eqs <- vapply(unique(reg$to), function(y) {
      rhs <- paste(bt(reg$from[reg$to == y]), collapse = " + ")
      if (!is.null(cluster)) rhs <- paste0(rhs, " + (1 | ", bt(cluster), ")")
      fn <- switch(family[[y]],
        gaussian = if (is.null(cluster)) "lm(%s, data = d)" else "lme4::lmer(%s, data = d)",
        binomial = if (is.null(cluster)) "glm(%s, family = binomial, data = d)" else "lme4::glmer(%s, family = binomial, data = d)",
        poisson = if (is.null(cluster)) "glm(%s, family = poisson, data = d)" else "lme4::glmer(%s, family = poisson, data = d)",
        negbin = if (is.null(cluster)) "MASS::glm.nb(%s, data = d)" else "lme4::glmer.nb(%s, data = d)")
      paste0("  ", sprintf(fn, paste(bt(y), "~", rhs)))
    }, "")
    ces <- if (nrow(cov)) paste0("  ", bt(cov$from), " %~~% ", bt(cov$to)) else character()
    body <- c(eqs, ces)
    c(sprintf("%s <- psem(", name), paste0(body, c(rep(",", length(body) - 1), "")), ")")
  }
  out <- c("library(piecewiseSEM)", sprintf("vars <- c(%s)", paste(sprintf("\"%s\"", c(vars, cluster)), collapse = ", ")),
           "d <- na.omit(data[, vars])  # 모든 식에 같은 완전 사례")
  nms <- names(cands)
  for (nm in nms) out <- c(out, one_model(cands[[nm]], paste0("fit_", nm)))
  out <- c(out, "basisSet(fit_A)  # 검정할 독립 주장 목록",
           "summary(fit_A, conserve = TRUE, conditioning = TRUE)  # dTable, Fisher's C, 계수")
  if (length(nms) > 1) out <- c(out, sprintf("AIC(%s)  # 로그우도 AIC (외생 변수의 x ~ 1 식을 넣어야 후보끼리 비교됩니다)", paste0("fit_", nms, collapse = "); AIC(")))
  out
}

# The learned graph from bnlearn: stability table and figure.
learned_items <- function(learned, vars, tier, o, split) {
  lt <- learned$table
  out <- list(rsage::rs_table("stability", "연결 안정성 (bnlearn)", data.frame(
    from = lt$from, to = lt$to, link = ifelse(lt$type == "regression", "→", "↔"), strength = lt$strength, basis = lt$basis,
    adopted = ifelse(lt$adopted, "채택", "")),
    labels = c(from = "변수 1", to = "변수 2", link = "연결", strength = "연결 강도", basis = "방향을 정한 근거", adopted = "모형에 넣음"),
    notes = sprintf("%s 알고리즘, 재표집 %d회, %s %d행. 채택 기준: 연결 강도 ≥ %.2f.", learned$algorithm, learned$R, if (is.null(split)) "완전 사례" else "탐색용", learned$n, learned$threshold),
    section = "탐색",
    description = "구조를 데이터에서 찾은 탐색입니다. 강도가 1에 가까울수록 어떤 표본에서든 나오는 연결입니다. 방향은 단계 순서에서 왔습니다."))
  if (isTRUE(o$plots$stability)) {
    lay <- node_layout(vars, tier)
    sp <- stability_plot(lt, lay, learned$threshold)
    if (!is.null(sp)) out[[2]] <- rsage::rs_plot("stability", "찾은 연결과 강도", sp, size = diagram_size(lay), section = "탐색",
      alt = "단계별로 놓인 변수와 재표집 연결 강도를 선 굵기로 그린 그림",
      description = "실선은 모형에 넣은 연결이고, 굵고 진할수록 자주 나온 연결입니다. 회색 점선은 기준에 못 미쳐 넣지 않은 연결입니다.")
  }
  out
}

# Path diagram following the reporting rules: detected paths solid with
# their number, undetected ones dashed without, post-hoc paths purple.
psem_diagram <- function(ct, layout, how, standardized) {
  shown <- if (standardized && !all(is.na(ct$std))) ct$std else ct$est
  shown[is.na(shown)] <- ct$est[is.na(shown)]
  e <- data.frame(from = ct$from, to = ct$to, type = ct$type, stringsAsFactors = FALSE)
  e$label <- ifelse(ct$detected, edge_label(shown, ct$p, ct$detected, how), "")
  e$colour <- ifelse(ct$type == "covariance", GREY, ifelse(ct$origin == "posthoc", POSTHOC, ifelse(shown >= 0, POS, NEG)))
  e$linetype <- ifelse(ct$detected, "solid", "dashed")
  e$width <- 0.4 + 1.4 * pmin(abs(shown), 1)
  e$alpha <- ifelse(ct$detected, 1, 0.8)
  draw_graph(layout, e)
}
