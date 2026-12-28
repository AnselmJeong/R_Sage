# "논문용" in the Plots pane: redraws a ggplot (or tidyplot, or patchwork)
# at a journal's printed width with its type sizes and line weights, checks
# the result against the journal's profile, and writes plain ggplot2 code
# for the document (no R Sage or ggpubfigs needed to render it again).
#
# Journal profiles come from Iris (inst/journals.csv, see inst/LICENSE.iris).
# The "simple" and "grid" looks follow ggpubfigs' theme_simple() and
# theme_grid(), scaled to the journal's type size instead of 12 pt.

#' Journal profiles
#'
#' @return A data frame with one row per profile: journal, widths (list of
#'   numeric mm), max_height_mm, min_pt, max_pt, base_pt, panel_pt,
#'   panel_case ("lower"/"upper"), min_stroke_pt, min_marker_pt, photo_ppi,
#'   provisional (logical).
journal_profiles <- function() {
  path <- system.file("journals.csv", package = "rsageFigures")
  if (!nzchar(path)) path <- file.path("inst", "journals.csv")
  d <- utils::read.csv(path, stringsAsFactors = FALSE, na.strings = "")
  out <- lapply(seq_len(nrow(d)), function(i) {
    r <- d[i, ]
    widths <- if (is.na(r$widths_mm)) c(89, 178) else as.numeric(strsplit(r$widths_mm, "|", fixed = TRUE)[[1]])
    min_pt <- r$min_pt
    max_pt <- if (is.na(r$max_pt)) NA_real_ else r$max_pt
    # Body type: 7 pt where the journal allows it, else as close as it gets;
    # 9 pt for no particular journal (Iris: aim for 8-10 pt).
    base <- if (is.na(max_pt)) 9 else min(max(7, min_pt), max_pt)
    list(
      journal = r$journal,
      widths = widths,
      max_height_mm = r$max_height_mm,
      min_pt = min_pt,
      max_pt = max_pt,
      base_pt = base,
      panel_pt = if (is.na(r$panel_pt)) base + 1 else r$panel_pt,
      panel_case = if (identical(r$panel_case, "upper")) "upper" else "lower",
      min_stroke_pt = r$min_stroke_pt,
      min_marker_pt = r$min_marker_pt,
      photo_ppi = r$photo_ppi,
      provisional = identical(r$provisional, "yes")
    )
  })
  stats::setNames(out, d$journal)
}

JOURNAL_DEFAULTS <- list(
  journal = "nature", width_mm = NULL, height_mm = NULL, theme = "simple",
  family = NULL, name = "figure", dir = "figures"
)

#' Make a figure journal-ready
#'
#' @param code R code as text, usually a whole chunk.
#' @param options list(journal, width_mm, height_mm, theme, family, name,
#'   dir). `theme` is "simple" (ggpubfigs theme_simple at the journal's
#'   size), "big" (larger tick labels and heavier lines, for small panels),
#'   "grid" (with major grid lines) or "keep" (the figure's own theme, only
#'   type sizes and the font changed). `family` NULL means Arial, or a
#'   Korean font when the figure has Hangul. `name` and `dir` make the
#'   ggsave() path in the document code.
#' @param envir Environment the code reads its data from (not modified).
#' @return list(kind, status, code, target, chunk_options, size, family,
#'   profile, checks, notes, plot, message). `status` is "ok", "none" or
#'   "error"; `checks` is a list of list(check, value, limit, level, note)
#'   where level is "ok", "warn" or "fail".
journal <- function(code, options = list(), envir = globalenv()) {
  opt <- utils::modifyList(JOURNAL_DEFAULTS, options[!vapply(options, is.null, logical(1))])
  profiles <- journal_profiles()
  prof <- profiles[[opt$journal]]
  res <- list(kind = NULL, status = "error", code = NULL, target = NULL, chunk_options = NULL, size = NULL, family = NULL,
              profile = NULL, checks = list(), notes = character(), plot = NULL, message = NULL)
  if (is.null(prof)) return(utils::modifyList(res, list(message = sprintf("알 수 없는 저널입니다: %s", opt$journal))))

  cap <- capture(code, envir)
  res$kind <- cap$kind
  if (cap$kind %in% c("none", "base", "lattice")) {
    res$status <- "none"
    res$message <- if (cap$kind == "none") "이 코드에서 그림을 찾지 못했습니다." else "ggplot2(또는 tidyplots)로 그린 그림만 논문용으로 다듬을 수 있습니다. base R·lattice 그림은 어시스턴트에게 맡기세요."
    return(res)
  }
  if (cap$kind == "error") return(utils::modifyList(res, list(message = cap$message)))

  width <- as.numeric(opt$width_mm %||% prof$widths[1])
  height <- as.numeric(opt$height_mm %||% round(width * 0.75))
  patch <- inherits(cap$plot, "patchwork")
  tidy <- inherits(cap$plot, "tidyplot")
  hangul <- has_hangul(cap$plot)
  family <- opt$family %||% if (hangul) korean_family() else "Arial"
  if (hangul && is.null(opt$family)) {
    res$notes <- c(res$notes, sprintf("한글이 있어 Arial 대신 %s로 그립니다.", family))
  }

  name <- if (is.null(cap$target$assign)) "fig" else cap$target$assign
  steps <- journal_code(name, prof, opt$theme, family, patch, tidy)
  save <- sprintf(
    'dir.create(%s, showWarnings = FALSE)\nggsave(%s, %s, width = %s, height = %s, units = "mm", device = %s)',
    expr_text(opt$dir), expr_text(file.path(opt$dir, paste0(opt$name, ".pdf"))), name, fmt(width), fmt(height), pdf_device()$code
  )
  lines <- strsplit(code, "\n", fixed = TRUE)[[1]]
  orig <- lines[cap$target$first_line:cap$target$last_line]
  if (is.null(cap$target$assign)) {
    m <- regmatches(paste(orig, collapse = "\n"), regexec("^(\\s*)print\\(([\\s\\S]*)\\)\\s*$", paste(orig, collapse = "\n"), perl = TRUE))[[1]]
    orig <- if (length(m)) strsplit(m[3], "\n", fixed = TRUE)[[1]] else orig
    orig[1] <- paste0("fig <- ", sub("^\\s*", "", orig[1]))
    new <- c(orig, steps, "fig", save)
  } else {
    new <- c(orig, steps, save)
  }
  res$code <- paste(new, collapse = "\n")
  res$target <- cap$target[c("first_line", "last_line", "assign")]
  res$chunk_options <- list(`fig-width` = round(width / 25.4, 2), `fig-height` = round(height / 25.4, 2))
  res$size <- list(width_mm = width, height_mm = height)
  res$family <- family
  res$profile <- prof[c("journal", "widths", "max_height_mm", "min_pt", "max_pt", "base_pt", "panel_pt", "panel_case", "min_stroke_pt", "min_marker_pt", "photo_ppi", "provisional")]

  env <- new.env(parent = cap$env)
  assign(name, cap$plot, envir = env)
  after <- tryCatch({
    for (s in steps) eval(parse(text = s), env)
    get(name, envir = env)
  }, error = function(e) e)
  if (inherits(after, "error")) return(utils::modifyList(res, list(message = conditionMessage(after))))
  res$plot <- after
  res$checks <- journal_check(after, prof, width, height, family)
  res$status <- "ok"
  res
}

#' journal() as JSON for the app
#'
#' @param plot_file When given, the finished figure is saved there as .rds.
journal_json <- function(code, options = list(), envir = globalenv(), plot_file = NULL) {
  r <- journal(code, options, envir)
  if (!is.null(plot_file) && !is.null(r$plot)) saveRDS(r$plot, plot_file)
  r$plot <- NULL
  jsonlite::toJSON(r, auto_unbox = TRUE, null = "null", dataframe = "rows", digits = NA)
}

#' Save a finished figure (an .rds from journal_json) at its printed size
#'
#' @param format "pdf" (cairo_pdf, or Quartz on a Mac without cairo; fonts
#'   embedded), "svg" (svglite, text
#'   stays editable), "tiff" or "png" (ragg, at `ppi`).
journal_export <- function(plot_file, path, format, width_mm, height_mm, ppi = 300) {
  p <- readRDS(plot_file)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  dev <- switch(format,
    pdf = pdf_device()$fun,
    svg = if (requireNamespace("svglite", quietly = TRUE)) svglite::svglite else grDevices::svg,
    tiff = if (requireNamespace("ragg", quietly = TRUE)) ragg::agg_tiff else "tiff",
    png = if (requireNamespace("ragg", quietly = TRUE)) ragg::agg_png else "png",
    stop("알 수 없는 형식입니다: ", format)
  )
  args <- list(path, p, width = width_mm, height = height_mm, units = "mm", device = dev)
  if (format %in% c("tiff", "png")) args$dpi <- ppi
  if (format == "tiff" && requireNamespace("ragg", quietly = TRUE)) args$compression <- "lzw"
  # Anything drawn by a device that fails to open goes to this null device,
  # not to the session's plot device (it would show up as an empty plot).
  cur <- grDevices::dev.cur()
  grDevices::pdf(NULL)
  guard <- grDevices::dev.cur()
  on.exit({
    if (guard %in% grDevices::dev.list()) grDevices::dev.off(guard)
    if (cur > 1 && cur %in% grDevices::dev.list()) grDevices::dev.set(cur)
  }, add = TRUE)
  if (file.exists(path)) unlink(path)
  do.call(ggplot2::ggsave, args)
  if (!file.exists(path)) stop("파일을 쓰지 못했습니다: ", path)
  normalizePath(path)
}

#' The PDF device to use, and how to write it in document code
#'
#' cairo_pdf embeds fonts and handles Unicode, but CRAN's R for macOS needs
#' XQuartz for it. Without a working cairo, macOS's own Quartz PDF device
#' does the same (it embeds Arial and Apple SD Gothic Neo); elsewhere the
#' plain pdf() device is the last resort.
#'
#' @return list(name, fun, code): `fun` takes ggsave()'s arguments, `code`
#'   is the same as R code for ggsave(device = ).
pdf_device <- function() {
  if (cairo_works()) return(list(name = "cairo", fun = grDevices::cairo_pdf, code = "cairo_pdf"))
  if (isTRUE(capabilities("aqua"))) {
    return(list(
      name = "quartz",
      fun = function(filename, width, height, bg = "white", ...) grDevices::quartz(type = "pdf", file = filename, width = width, height = height, bg = bg),
      code = 'function(filename, ...) grDevices::quartz(type = "pdf", file = filename, ...)'
    ))
  }
  list(name = "pdf", fun = grDevices::pdf, code = "grDevices::pdf")
}

cairo_works <- local({
  ok <- NULL
  function() {
    if (is.null(ok)) {
      f <- tempfile(fileext = ".pdf")
      before <- grDevices::dev.list()
      ok <<- tryCatch(suppressWarnings({
        grDevices::cairo_pdf(f)
        opened <- setdiff(grDevices::dev.list(), before)
        # A cairo that cannot load may open nothing: never close someone else's device.
        if (length(opened)) grDevices::dev.off(opened[1])
        length(opened) > 0 && file.exists(f) && file.size(f) > 0
      }), error = function(e) FALSE)
      unlink(f)
    }
    ok
  }
})

# ---- code ------------------------------------------------------------------

# Lines added after the figure's own code. `name` holds the figure.
journal_code <- function(name, prof, theme, family, patch, tidy) {
  pt <- prof$base_pt
  big <- identical(theme, "big")
  tick <- if (big) pt else max(prof$min_pt, pt - 1)
  # Line weights in ggplot2's mm: 0.5 pt (0.75 pt for "big"), never below the journal's minimum.
  stroke <- max(if (big) 0.75 else 0.5, prof$min_stroke_pt %||% 0, na.rm = TRUE)
  # R draws lwd 1 as 1/96 inch (0.75 pt), and ggplot2 turns linewidth into lwd with .pt.
  lw <- fmt(stroke / (ggplot2::.pt * 0.75))
  fam <- expr_text(family)
  look <- if (identical(theme, "keep")) {
    sprintf("theme(\n    text = element_text(size = %s, family = %s),\n    axis.text = element_text(size = %s),\n    legend.text = element_text(size = %s)\n  )", pt, fam, tick, tick)
  } else {
    grid <- if (identical(theme, "grid")) sprintf('element_line(colour = "grey85", linewidth = %s)', lw) else "element_blank()"
    paste0(
      sprintf("theme_bw(base_size = %s, base_family = %s) +\n  theme(\n", pt, fam),
      "    plot.background = element_rect(fill = \"transparent\", colour = NA),\n",
      "    panel.background = element_blank(),\n",
      "    panel.border = element_blank(),\n",
      "    panel.grid.minor = element_blank(),\n",
      sprintf("    panel.grid.major = %s,\n", grid),
      sprintf("    axis.line = element_line(colour = \"black\", linewidth = %s),\n", lw),
      sprintf("    axis.ticks = element_line(colour = \"black\", linewidth = %s),\n", lw),
      sprintf("    axis.text = element_text(colour = \"black\", size = %s),\n", tick),
      sprintf("    axis.title = element_text(size = %s),\n", pt),
      sprintf("    legend.text = element_text(size = %s),\n", tick),
      sprintf("    legend.title = element_text(size = %s),\n", pt),
      "    legend.background = element_rect(fill = \"transparent\", colour = NA),\n",
      "    legend.key = element_rect(fill = \"transparent\", colour = NA),\n",
      sprintf("    strip.background = element_rect(colour = \"black\", linewidth = %s),\n", lw),
      sprintf("    strip.text = element_text(colour = \"black\", size = %s),\n", tick),
      sprintf("    plot.title = element_text(size = %s, hjust = 0)\n", pt + 1),
      "  )"
    )
  }
  out <- character()
  if (tidy) out <- c(out, sprintf("%s <- tidyplots::adjust_size(%s, width = NA, height = NA)", name, name))
  if (patch) {
    tags <- if (prof$panel_case == "upper") "A" else "a"
    out <- c(out, sprintf(
      "%s <- %s +\n  patchwork::plot_annotation(tag_levels = %s) &\n  %s &\n  theme(plot.tag = element_text(size = %s, face = \"bold\", family = %s))",
      name, name, expr_text(tags), look, prof$panel_pt, fam
    ))
  } else {
    out <- c(out, sprintf("%s <- %s +\n  %s", name, name, look))
  }
  out
}

fmt <- function(x) format(signif(x, 3), trim = TRUE, scientific = FALSE)

# ---- checks ----------------------------------------------------------------

#' Check a figure against a journal profile at its printed size
#'
#' Reads the drawn figure (the gtable at `width_mm` x `height_mm`), not the
#' code: the smallest type, the thinnest lines, the smallest points, panel
#' letters, the font and whether groups survive grayscale.
#'
#' @return A list of list(check, value, limit, level, note).
journal_check <- function(plot, prof, width_mm, height_mm, family = NULL) {
  out <- list()
  add <- function(check, value, limit, level, note = NULL) out[[length(out) + 1L]] <<- list(check = check, value = value, limit = limit, level = level, note = note)

  # Width and height.
  wok <- any(abs(prof$widths - width_mm) < 0.5)
  add("폭", sprintf("%s mm", fmt(width_mm)), paste(paste(fmt(prof$widths), collapse = "·"), "mm"), if (wok || prof$journal == "general") "ok" else "warn",
      if (!wok && prof$journal != "general") "저널의 단 폭과 다릅니다.")
  if (!is.na(prof$max_height_mm)) {
    add("높이", sprintf("%s mm", fmt(height_mm)), sprintf("≤ %s mm", fmt(prof$max_height_mm)), if (height_mm <= prof$max_height_mm) "ok" else "fail")
  }

  marks <- tryCatch(drawn_marks(plot, width_mm, height_mm), error = function(e) NULL)
  if (is.null(marks)) {
    add("그림 읽기", "실패", "", "warn", "그림을 그려 크기를 읽지 못했습니다. 눈으로 확인해 주세요.")
    return(out)
  }

  # Type.
  sizes <- marks$text_pt[is.finite(marks$text_pt) & marks$text_pt > 0]
  if (length(sizes)) {
    lo <- min(sizes)
    hi <- max(sizes)
    lim <- if (is.na(prof$max_pt)) sprintf("≥ %s pt", fmt(prof$min_pt)) else sprintf("%s–%s pt", fmt(prof$min_pt), fmt(prof$max_pt))
    level <- if (lo < prof$min_pt - 0.05) "fail" else "ok"
    note <- if (level == "fail") sprintf("%s pt 글자가 있습니다 (예: %s).", fmt(lo), marks$text_label[which.min(marks$text_pt)])
    add("가장 작은 글자", sprintf("%s pt", fmt(lo)), lim, level, note)
    # Titles and panel letters may sit above the body range; flag only body text over the maximum.
    if (!is.na(prof$max_pt) && hi > max(prof$max_pt, prof$panel_pt) + 0.05) {
      add("가장 큰 글자", sprintf("%s pt", fmt(hi)), sprintf("≤ %s pt", fmt(max(prof$max_pt, prof$panel_pt))), "warn", "제목이나 주석 글자가 저널 범위보다 큽니다.")
    }
  }

  # Lines.
  if (!is.na(prof$min_stroke_pt %||% NA) && length(marks$stroke_pt)) {
    thin <- min(marks$stroke_pt)
    add("가장 가는 선", sprintf("%s pt", fmt(thin)), sprintf("≥ %s pt", fmt(prof$min_stroke_pt)),
        if (thin < prof$min_stroke_pt - 0.01) "fail" else "ok",
        if (thin < prof$min_stroke_pt - 0.01) "geom의 linewidth를 올려 주세요.")
  }

  # Points.
  if (!is.na(prof$min_marker_pt %||% NA) && length(marks$marker_pt)) {
    small <- min(marks$marker_pt)
    add("가장 작은 점", sprintf("%s pt", fmt(small)), sprintf("≥ %s pt", fmt(prof$min_marker_pt)),
        if (small < prof$min_marker_pt - 0.05) "warn" else "ok",
        if (small < prof$min_marker_pt - 0.05) "geom_point()의 size를 올려 주세요.")
  }

  # Panel letters.
  if (inherits(plot, "patchwork")) {
    add("패널 글자", if (prof$panel_case == "upper") "A B C" else "a b c", sprintf("%s pt 굵게", fmt(prof$panel_pt)), "ok")
  } else if (n_facets(plot) > 1) {
    add("패널 글자", "없음 (패싯)", "", "ok", "패싯은 띠 제목으로 구별합니다. 다른 그림과 묶을 때 패널 글자를 답니다.")
  }

  # Font.
  if (!is.null(family)) {
    have <- font_available(family)
    add("글꼴", family, "내장 가능한 글꼴", if (have) "ok" else "warn", if (!have) "이 컴퓨터에 없는 글꼴입니다. 다른 글꼴로 대체됩니다.")
  }

  # Grayscale: groups told apart only by colour.
  gray <- color_only(plot)
  if (!is.null(gray)) add("흑백 구별", gray, "모양·선 종류·라벨로도 구별", "warn", "색만으로 집단을 구별합니다. 흑백 인쇄나 색각 이상에서 구별되지 않을 수 있습니다.")

  out
}

# Text sizes, stroke widths and point sizes as drawn, in points.
drawn_marks <- function(plot, width_mm, height_mm) {
  grDevices::pdf(NULL, width = width_mm / 25.4, height = height_mm / 25.4)
  on.exit(grDevices::dev.off(), add = TRUE)
  # Fonts missing from the null device only warn; sizes are what matter here.
  g <- suppressWarnings(if (inherits(plot, "patchwork")) patchwork::patchworkGrob(plot) else ggplot2::ggplotGrob(plot))
  text_pt <- numeric()
  text_label <- character()
  stroke <- numeric()
  marker <- numeric()
  walk <- function(x, gp = grid::gpar()) {
    if (is.null(x)) return()
    if (inherits(x, "gtable")) {
      for (k in x$grobs) walk(k, merge_gp(gp, x$gp))
      return()
    }
    if (!inherits(x, "grob") && !inherits(x, "gList")) return()
    if (inherits(x, "gList")) {
      for (k in x) walk(k, gp)
      return()
    }
    gp <- merge_gp(gp, x$gp)
    if (inherits(x, "text") || inherits(x, "titleGrob") && !is.null(x$label)) {
      lab <- as.character(x$label)
      if (length(lab) && any(nzchar(trimws(lab)))) {
        fs <- (gp$fontsize %||% 12) * (gp$cex %||% 1)
        text_pt <<- c(text_pt, rep_len(fs, 1))
        text_label <<- c(text_label, lab[nzchar(trimws(lab))][1])
      }
    }
    if (inherits(x, c("polyline", "segments", "lines")) || (inherits(x, c("rect", "polygon", "pathgrob")) && !all(is.na(gp$col %||% NA)))) {
      lwd <- gp$lwd
      col <- gp$col
      if (!is.null(lwd)) {
        keep <- is.finite(lwd) & lwd > 0
        if (!is.null(col)) keep <- keep & !is.na(rep_len(col, length(lwd))) & rep_len(col, length(lwd)) != "transparent"
        # R's lwd 1 is 1/96 inch = 0.75 pt.
        stroke <<- c(stroke, unique(lwd[keep]) * 0.75)
      }
    }
    if (inherits(x, "points")) {
      fs <- gp$fontsize
      if (!is.null(fs)) marker <<- c(marker, unique(fs[is.finite(fs) & fs > 0]))
    }
    if (!is.null(x$children)) for (k in x$children) walk(k, gp)
    if (!is.null(x$grobs)) for (k in x$grobs) walk(k, gp)
  }
  suppressWarnings(walk(g))
  list(text_pt = round(text_pt, 2), text_label = text_label, stroke_pt = round(stroke, 3), marker_pt = round(marker, 2))
}

merge_gp <- function(parent, child) {
  if (is.null(child)) return(parent)
  p <- unclass(parent)
  c0 <- unclass(child)
  # cex multiplies down the tree; the rest is replaced.
  if (!is.null(p$cex) && !is.null(c0$cex)) c0$cex <- p$cex * c0$cex
  p[names(c0)] <- c0
  do.call(grid::gpar, p)
}

n_facets <- function(plot) {
  b <- tryCatch(ggplot2::ggplot_build(plot), error = function(e) NULL)
  if (is.null(b)) return(1L)
  nrow(b$layout$layout)
}

# "색" when a discrete colour or fill tells groups apart with nothing else
# (no shape, linetype or label mapped to anything).
color_only <- function(plot) {
  if (inherits(plot, "patchwork")) return(NULL)
  maps <- c(list(plot$mapping), lapply(plot$layers, function(l) l$mapping))
  aes_names <- unique(unlist(lapply(maps, names)))
  colour <- intersect(aes_names, c("colour", "fill"))
  if (!length(colour)) return(NULL)
  if (any(c("shape", "linetype", "label", "group") %in% aes_names)) return(NULL)
  b <- tryCatch(ggplot2::ggplot_build(plot), error = function(e) NULL)
  if (is.null(b)) return(NULL)
  sc <- b$plot$scales$scales
  # One level (tidyplots' .single_color) separates nothing.
  disc <- Filter(function(s) any(colour %in% s$aesthetics) && inherits(s, "ScaleDiscrete") && length(tryCatch(s$get_limits(), error = function(e) NULL)) > 1, sc)
  if (!length(disc)) return(NULL)
  # Facets or x that already use the same variable separate the groups by position.
  colour_var <- unique(unlist(lapply(maps, function(m) lapply(m[intersect(names(m), colour)], rlang::as_label))))
  position_var <- unique(unlist(lapply(maps, function(m) lapply(m[intersect(names(m), c("x", "y"))], rlang::as_label))))
  if (length(colour_var) && all(colour_var %in% position_var)) return(NULL)
  "색만 사용"
}

has_hangul <- function(plot) {
  txt <- character()
  grab <- function(p) {
    labs <- tryCatch(if (exists("get_labs", asNamespace("ggplot2"))) ggplot2::get_labs(p) else p$labels, error = function(e) p$labels)
    txt <<- c(txt, unlist(lapply(labs, function(l) if (is.character(l)) l)))
    b <- tryCatch(ggplot2::ggplot_build(p), error = function(e) NULL)
    if (!is.null(b)) {
      for (d in b$data) if ("label" %in% names(d)) txt <<- c(txt, as.character(d$label))
      for (pp in b$layout$panel_params) for (ax in c("x", "y")) {
        lab <- tryCatch(pp[[ax]]$get_labels(), error = function(e) NULL)
        txt <<- c(txt, as.character(unlist(lab)))
      }
      for (s in b$plot$scales$scales) {
        lab <- tryCatch(s$get_labels(), error = function(e) NULL)
        txt <<- c(txt, as.character(unlist(lab)))
      }
    }
  }
  if (inherits(plot, "patchwork")) {
    for (p in plot$patches$plots) grab(p)
  }
  grab(plot)
  any(grepl("[\uac00-\ud7a3\u3131-\u318e]", txt))
}

korean_family <- function() {
  for (f in c("Apple SD Gothic Neo", "Noto Sans KR", "Noto Sans CJK KR", "NanumGothic", "Malgun Gothic")) if (font_available(f)) return(f)
  "Apple SD Gothic Neo"
}

font_available <- function(family) {
  if (!requireNamespace("systemfonts", quietly = TRUE)) return(TRUE)
  fams <- tryCatch(unique(systemfonts::system_fonts()$family), error = function(e) character())
  !length(fams) || tolower(family) %in% tolower(fams)
}
