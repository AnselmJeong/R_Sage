// Converting a figure to tidyplots: the types the host and the UI share, and
// how a conversion is written back into the .qmd chunk that drew the figure.

export type FigureColors = "auto" | "friendly" | "okabeito" | "seaside" | "ibm" | "apple" | "metro" | "candy" | "viridis";
export type FigureTheme = "tidyplot" | "minimal_xy" | "minimal_y" | "minimal_x" | "ggplot2";

export interface FigureOptions {
  colors?: FigureColors;
  theme?: FigureTheme;
  /** "fill": the figure fills the chunk's size; "fixed": tidyplots' own 50 mm panels. */
  size?: "fill" | "fixed";
}

export interface FigureCheck {
  check: string;
  before: string;
  after: string;
  ok: boolean;
}

export interface FigureConversion {
  /** What drew the original: ggplot, tidyplot (already converted), base, lattice, none, error. */
  kind: string;
  /**
   * rule: every part converted and checked · partial: some parts kept as ggplot
   * code or dropped (see notes) · mismatch: converted, but the check found
   * differences · ai: needs the assistant · unsupported · already · none · error ·
   * missing: R packages to install first (see missing).
   */
  status: "rule" | "partial" | "mismatch" | "ai" | "unsupported" | "already" | "none" | "error" | "missing";
  code?: string | null;
  /** Lines of the original code (1-based, inclusive) the conversion replaces. */
  target?: { first_line: number; last_line: number; assign?: string | null } | null;
  notes: string[];
  /** ggplot terms kept with tidyplots::add(). */
  kept: string[];
  checks?: FigureCheck[] | null;
  message?: string | null;
  missing?: string[];
  /** Execution that drew the converted figure in the Plots pane. */
  previewExecutionId?: string;
}

// ----- 논문용 (journal-ready figures) -----

export type JournalId = "nature" | "science" | "science-art" | "cell" | "general";
export type JournalTheme = "simple" | "big" | "grid" | "keep";
export type JournalFormat = "pdf" | "svg" | "tiff" | "png";

export interface JournalOptions {
  journal?: JournalId;
  width_mm?: number;
  /** Omitted: three quarters of the width. */
  height_mm?: number;
  theme?: JournalTheme;
  /** Omitted: Arial, or a Korean font when the figure has Hangul. */
  family?: string;
  /** File name (no extension) for ggsave() in the document code: the chunk label. */
  name?: string;
  /** Folder for exports and ggsave() (relative to the project). */
  dir?: string;
}

export interface JournalProfile {
  journal: JournalId;
  widths: number[];
  max_height_mm: number | null;
  min_pt: number;
  max_pt: number | null;
  base_pt: number;
  panel_pt: number;
  panel_case: "lower" | "upper";
  min_stroke_pt: number | null;
  min_marker_pt: number | null;
  photo_ppi: number;
  provisional: boolean;
}

export interface JournalCheck {
  check: string;
  value: string;
  limit: string;
  level: "ok" | "warn" | "fail";
  note?: string | null;
}

export interface JournalResult {
  kind: string | null;
  /** ok · none (no ggplot here) · error · missing (R packages to install, see missing). */
  status: "ok" | "none" | "error" | "missing";
  /** Code for the target lines: the figure's own code, the journal look and ggsave(). */
  code?: string | null;
  target?: { first_line: number; last_line: number; assign?: string | null } | null;
  /** Chunk options to set, in inches. */
  chunk_options?: Record<string, number> | null;
  size?: { width_mm: number; height_mm: number } | null;
  family?: string | null;
  profile?: JournalProfile | null;
  checks: JournalCheck[];
  notes: string[];
  message?: string | null;
  missing?: string[];
  /** Execution that drew the finished figure in the Plots pane. */
  previewExecutionId?: string;
  /** Where the finished figure is kept for exporting (host side). */
  plotFile?: string;
}

/** Journals as the 논문용 bar lists them. */
export const JOURNALS: { id: JournalId; label: string; widths: number[] }[] = [
  { id: "nature", label: "Nature", widths: [89, 183] },
  { id: "science", label: "Science", widths: [57, 121, 184] },
  { id: "cell", label: "Cell (잠정)", widths: [85, 114, 174] },
  { id: "science-art", label: "Science (AAAS art)", widths: [90, 183] },
  { id: "general", label: "일반", widths: [89, 178] },
];

/**
 * Writes a journal figure into a .qmd: replaces the target lines like a
 * tidyplots conversion (no library added) and sets the chunk's #| options
 * (fig-width, fig-height), replacing ones it already has.
 */
export function applyJournalFigure(
  text: string,
  ranCode: string,
  target: { first_line: number; last_line: number },
  newCode: string,
  chunkOptions: Record<string, number | string>,
): FigureEdit | null {
  const edit = applyFigureConversion(text, ranCode, target, newCode, { library: null });
  if (!edit) return null;
  const lines = edit.text.split("\n");
  const chunk = rChunkRanges(lines).find((c) => c.start <= edit.line - 1 && edit.line - 1 < c.end);
  if (!chunk) return edit;
  let line = edit.line;
  let last = chunk.start; // after the last #| line
  while (last < chunk.end && /^\s*#\|/.test(lines[last]!)) last++;
  for (const [key, value] of Object.entries(chunkOptions)) {
    const re = new RegExp(`^\\s*#\\|\\s*${key.replace(/[-]/g, "\\-")}\\s*:`);
    const at = lines.slice(chunk.start, last).findIndex((l) => re.test(l));
    const opt = `#| ${key}: ${value}`;
    if (at >= 0) lines[chunk.start + at] = opt;
    else {
      lines.splice(last, 0, opt);
      last++;
      line++;
    }
  }
  return { text: lines.join("\n"), line, addedLibrary: false };
}

export interface FigureEdit {
  /** New text of the whole file. */
  text: string;
  /** 1-based first line the conversion starts on in the new text. */
  line: number;
  /** True when library(tidyplots) was added. */
  addedLibrary: boolean;
}

/**
 * Writes a conversion back into a .qmd: finds the R chunk that holds the
 * code that drew the figure (the whole chunk or the part that was run),
 * replaces the target lines with the new code and, unless the
 * document already loads it, adds library(tidyplots) to the setup chunk (the
 * chunk labelled setup, else the first R chunk). Returns null when the code
 * is no longer in the file.
 */
export function applyFigureConversion(
  text: string,
  ranCode: string,
  target: { first_line: number; last_line: number },
  newCode: string,
  opts: { library?: string | null } = {},
): FigureEdit | null {
  const library = opts.library === undefined ? "tidyplots" : opts.library;
  const lines = text.split("\n");
  const ran = ranCode.replace(/\n+$/, "").split("\n");
  const chunks = rChunkRanges(lines);
  // Where the run code starts in the file: a chunk whose code holds it line for line.
  let at = -1;
  for (const c of chunks) {
    const body = lines.slice(c.start, c.end);
    for (let i = 0; i + ran.length <= body.length; i++) {
      if (ran.every((l, k) => body[i + k] === l)) {
        at = c.start + i;
        break;
      }
    }
    if (at >= 0) break;
  }
  if (at < 0) return null;

  const from = at + target.first_line - 1;
  const to = at + target.last_line; // exclusive
  const indent = /^\s*/.exec(lines[from] ?? "")![0];
  const replacement = newCode.split("\n").map((l) => (l ? indent + l : l));
  lines.splice(from, to - from, ...replacement);
  let line = from + 1;

  const loads = !library || new RegExp(`\\blibrary\\(\\s*["']?${library}["']?\\s*\\)|\\brequire\\(\\s*["']?${library}`).test(text);
  if (!loads) {
    const after = rChunkRanges(lines);
    const setup = after.find((c) => lines.slice(c.start, c.end).some((l) => /^\s*#\|\s*label:\s*setup\s*$/.test(l))) ?? after.find((c) => /setup/.test(lines[c.start - 1] ?? "")) ?? after[0];
    if (setup) {
      let i = setup.start;
      while (i < setup.end && /^\s*#\|/.test(lines[i]!)) i++;
      // After the chunk's other library() calls, so tidyplots loads last.
      let j = i;
      for (let k = i; k < setup.end; k++) if (/^\s*library\(/.test(lines[k]!)) j = k + 1;
      lines.splice(j, 0, `library(${library})`);
      if (j < line) line++;
    }
  }
  return { text: lines.join("\n"), line, addedLibrary: !!library && !loads };
}

/** R chunks as [start, end) line ranges of their code (0-based). */
function rChunkRanges(lines: string[]): { start: number; end: number }[] {
  const out: { start: number; end: number }[] = [];
  for (let i = 0; i < lines.length; i++) {
    const open = /^\s*(`{3,}|~{3,})\s*\{[rR](?:[\s,}])/.exec(lines[i]!);
    if (!open) continue;
    const fence = open[1]!;
    let j = i + 1;
    while (j < lines.length && !new RegExp(`^\\s*${fence[0] === "`" ? "`" : "~"}{${fence.length},}\\s*$`).test(lines[j]!)) j++;
    out.push({ start: i + 1, end: j });
    i = j;
  }
  return out;
}
