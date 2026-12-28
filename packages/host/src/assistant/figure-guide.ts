// Figure guidance for the assistant (tool get_figure_guide). Condensed and
// rewritten for R from Iris by Jacob L. Steenwyk (MIT,
// https://github.com/JLSteenwyk/iris): review-figure, improve-figure,
// colorblind-friendly, journal-ready, show-individuals and the evidence
// review of the main iris skill. Python and illustration parts are left out.

export const FIGURE_GUIDE_TOPICS = ["review", "improve", "colorblind", "journal", "individuals"] as const;
export type FigureGuideTopic = (typeof FIGURE_GUIDE_TOPICS)[number];

const COMMON = `Figures in R Sage are ggplot2 or tidyplots (a tidyplot is a ggplot). Look at the figure with get_plot and read the code that drew it before you judge it. Never change the data, the population, units, sign conventions, the summary (mean vs median), the uncertainty (SE vs SD vs CI) or exclusions unless the user asks for a scientific change. When you change only the look, check that the numbers are the same with run_r: rsageFigures::check(before = "<old code>", after = "<new code>") (ok and checks). Write plain ggplot2 code that renders without R Sage.`;

export const FIGURE_GUIDE: Record<FigureGuideTopic, string> = {
  review: `# Reviewing a figure for publication
${COMMON}

Start with the most consequential way a reader could misread the figure, then the rest in order of harm. For each point say what a reader would conclude, why it is wrong or unsupported, and the smallest fix.

Check, from the records (str(), count()) not the picture alone:
- The independent unit: are points subjects, or repeated measurements of the same subject shown as if independent? Pairs and nesting must be visible (lines between pairs, facets or colour by subject).
- Denominators and n: every proportion needs its denominator; give n per group in the axis label, caption or a label.
- Missing values and exclusions: dropped rows (ggplot warns "Removed n rows") must be stated; incomplete pairs shown, not silently dropped.
- Summaries hiding the data: a bar of means with error bars hides the distribution; show the individual points when n is small (say under ~30 per group).
- Uncertainty: state which interval (SE, SD, 95% CI) in the caption; a ratio's reference is 1, a difference's is 0, draw it.
- Axes: a bar chart must start at zero; a truncated or log axis must be obvious; zeros on a log scale need handling.
- Exact ties and overplotting: jitter only with disclosure (position_jitter(height = 0) keeps y exact), or count ties.
- Colour carries meaning only with a second cue (see the colorblind topic).
- Type and lines at printed size (see the journal topic).

Finish with a caption draft (what each mark is, n, interval type, test) and alt text (one or two sentences stating the finding and what the marks show).`,

  improve: `# Improving an existing figure
${COMMON}

1. Save the original code and write a short change list: what changes and what must stay the same.
2. Fix false readings first: a missing condition, a truncated domain, an ambiguous denominator, mixed units.
3. Bring the decisive comparison together: put the control next to the treatment (order factor levels with forcats::fct_relevel), align shared axes (facet_wrap(scales = "fixed") or patchwork with the same limits), label lines directly instead of a distant legend when there are few groups.
4. Resolve crowding at the printed size: recompose (fewer facets per row, coord_flip for long labels, shorter labels) before shrinking type.
5. Keep the existing colour mapping; add a second encoding (shape, linetype, direct labels).
6. Redraw at the final size, compare with the original (rsageFigures::check), and update the caption and alt text.
Report the change list, the code, and anything you could not verify.`,

  colorblind: `# Colour vision and grayscale
${COMMON}

- Groups must stay distinguishable without colour: add shape (geom_point(aes(shape = g))), linetype, position or direct labels (geom_text at line ends, or ggrepel).
- Keep the user's colours unless they ask to change them. When they do, use an Okabe-Ito palette (scale_colour_manual(values = palette.colors(palette = "Okabe-Ito")[-1])) or viridis (scale_colour_viridis_d()). Avoid red-green contrasts and rainbow scales for ordered data; use a sequential scale for ordered data and a diverging scale centred on a meaningful value (scale_fill_gradient2(midpoint = 0)).
- Check: draw the figure as seen with each colour vision deficiency and look at each with get_plot. With run_r:
  cvd <- function(p, f) { b <- ggplot2::ggplot_build(p); for (i in seq_along(b$data)) for (a in c("colour", "fill")) if (a %in% names(b$data[[i]])) b$data[[i]][[a]] <- f(b$data[[i]][[a]]); grid::grid.newpage(); grid::grid.draw(ggplot2::ggplot_gtable(b)) }
  cvd(p, colorspace::deutan); cvd(p, colorspace::protan); cvd(p, colorspace::tritan); cvd(p, colorspace::desaturate)
  (The legend keeps the original colours; judge the marks.) Say which views you checked.
- Report which pairs of groups become hard to tell apart and the fix.`,

  journal: `# Preparing a figure for a journal
${COMMON}

Set the final size before styling: draw at the printed width in mm and check type at that size. R Sage's Plots pane "논문용" bar applies these profiles and exports; use the same numbers in code.

| Journal | Widths (mm) | Body type at print | Panel letters |
| Nature | 89 or 183, height ≤ 170 | 5–7 pt | a b c, bold 8 pt |
| Science | 57, 121 or 184 | 6–9 pt, aim 7; lines ≥ 0.5 pt, symbols ≥ 6 pt | A B C, bold 10 pt |
| Cell (provisional) | 85, 114 or 174 | 6–8 pt; lines ≥ 0.5 pt | A B C, bold 8 pt |
| None given | 89 or 178 | aim 8–10 pt, never below 7 | follow the project |

- Size: ggsave("figures/name.pdf", p, width = 89, height = 60, units = "mm", device = cairo_pdf) and the chunk's #| fig-width/fig-height in inches (mm / 25.4). Type: theme_bw(base_size = 7, base_family = "Arial") or theme(text = element_text(size = 7)); tick labels one point smaller but not below the minimum; geom_text size is in mm (size = pt / .pt).
- Line weight: linewidth is converted with .pt; 0.5 pt is about linewidth = 0.23.
- Multi-panel figures: patchwork with plot_annotation(tag_levels = "a") (or "A") and theme(plot.tag = element_text(face = "bold")).
- PDF device: cairo_pdf embeds fonts, but CRAN's R for macOS needs XQuartz for cairo ("failed to load cairo DLL"). Check with rsageFigures::pdf_device()$name; on a Mac without cairo use device = function(filename, ...) grDevices::quartz(type = "pdf", file = filename, ...) (Quartz embeds Arial and Apple SD Gothic Neo).
- Fonts: Arial/Helvetica embedded. Arial has no Hangul: for Korean labels use a Korean font (e.g. "Apple SD Gothic Neo") and say so.
- Export vectors (PDF, or SVG with svglite for editable text) for plots; raster (ragg::agg_tiff) at ≥ 300 ppi, 600 for line art. Higher export dpi cannot restore pixels lost earlier.
- These are design targets checked in December 2026, not a guarantee: tell the user to confirm the journal's current author instructions and AI-use policy (Science restricts AI-assisted illustrative art; data plots made from code are normally fine, disclose in Methods or acknowledgments).
- Give a Methods sentence with actual versions: packageVersion("ggplot2"), and cite ggpubfigs (Steenwyk & Rokas 2021, Microbiology Resource Announcements 10:e00871-21) only if its themes were used.`,

  individuals: `# Showing individual observations
${COMMON}

- Small groups (under ~30): show every point (geom_point or ggbeeswarm::geom_quasirandom) over or instead of a box or bar; put the summary on top with stat_summary.
- Paired or repeated measures: connect each subject's points with geom_line(aes(group = id)); show the within-subject difference as its own panel when the question is about change; mark incomplete pairs.
- Nested data (cells within animals): colour or facet by the independent unit and summarise at that unit; say n at both levels.
- Ties and overplotting: geom_count or a beeswarm keeps exact values; jitter only along the categorical axis (position_jitter(height = 0)) and say so.
- Exceptions and outliers stay visible and labelled (ggrepel::geom_text_repel on the few points that matter), never removed silently.
- Counts and proportions: zero baseline, denominators in labels; separate "not detected", "not measured" and "absent".`,
};

export function figureGuide(topic: string | undefined): string {
  if (topic && (FIGURE_GUIDE_TOPICS as readonly string[]).includes(topic)) return FIGURE_GUIDE[topic as FigureGuideTopic];
  return `Topics: ${FIGURE_GUIDE_TOPICS.join(", ")}.\n\n${FIGURE_GUIDE.review}`;
}
