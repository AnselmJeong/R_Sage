// "논문용" in the Plots pane: redraws the figure the current plot's code draws
// at a journal's printed width, type sizes and line weights (host
// figures.journal, R rsageFigures::journal), shows it at that size with the
// journal checks, exports it, writes the code into the .qmd chunk after
// showing the change, and hands it to the assistant for a review.

import { create } from "zustand";
import { applyJournalFigure, JOURNALS, type JournalFormat, type JournalOptions, type JournalResult } from "@rsage/shared";
import { host } from "./host/client";
import { useStore } from "./store";
import { allCommands } from "./commands";
import { getModel, openInEditor } from "./editor/files";
import { useAssistant } from "./assistant";
import { useFigures } from "./figures";

export interface JournalFigure {
  result: JournalResult;
  /** The code that drew the original figure, as it was run. */
  ranCode: string;
  sourceFile?: string;
  options: JournalOptions;
}

/** Journal figures by the execution that drew them in the Plots pane. */
export const useJournal = create<{ byExecution: Record<string, JournalFigure>; busy: boolean; last: JournalOptions }>(() => ({
  byExecution: {},
  busy: false,
  last: load(),
}));

const KEY = "rsage.journal";
function load(): JournalOptions {
  try {
    const v = JSON.parse(localStorage.getItem(KEY) ?? "{}");
    return { journal: v.journal ?? "nature", theme: v.theme ?? "simple" };
  } catch {
    return { journal: "nature", theme: "simple" };
  }
}
/** The journal and look are remembered; width and height belong to one figure. */
function remember(o: JournalOptions) {
  const last = { journal: o.journal, theme: o.theme };
  useJournal.setState({ last });
  try {
    localStorage.setItem(KEY, JSON.stringify(last));
  } catch {}
}

const notify = (text: string, level: "info" | "error" = "info") => useStore.getState().notify(text, level);

/** CSS pixels (96 per inch) for a size in mm, so the Plots pane draws the figure at its printed size. */
export const mmToPx = (mm: number) => Math.round((mm / 25.4) * 96);

/**
 * Makes the plot an execution drew journal-ready. On a journal preview it
 * redoes the original with new options; on a tidyplots preview it uses the
 * tidyplots code.
 */
export async function journalExecution(executionId: string, options?: JournalOptions) {
  const prev = useJournal.getState().byExecution[executionId];
  const conv = useFigures.getState().byExecution[executionId];
  const exec = useStore.getState().executions[executionId];
  const ranCode = prev?.ranCode ?? conv?.result.code ?? exec?.code;
  if (!ranCode?.trim()) return notify("이 플롯을 만든 코드를 찾지 못했습니다.", "error");
  const sourceFile = prev ? prev.sourceFile : conv ? conv.sourceFile : exec?.source?.file;
  const base: JournalOptions = prev?.options ?? { ...useJournal.getState().last, name: chunkLabel(sourceFile, ranCode) };
  const opts: JournalOptions = { ...base, ...options };
  // A new journal starts at its first column width.
  if (options?.journal && options.journal !== base.journal && options.width_mm === undefined) {
    opts.width_mm = JOURNALS.find((j) => j.id === options.journal)?.widths[0];
  }
  useJournal.setState({ busy: true });
  try {
    const result = await host.call("figures.journal", { code: ranCode, options: opts });
    switch (result.status) {
      case "missing":
        return void offerInstall(result.missing ?? [], () => journalExecution(executionId, options));
      case "none":
      case "error":
        return notify(result.message ?? "논문용으로 다듬지 못했습니다.", "error");
    }
    remember(opts);
    if (result.previewExecutionId) {
      const fig: JournalFigure = { result, ranCode, sourceFile, options: { ...opts, width_mm: result.size?.width_mm, height_mm: result.size?.height_mm } };
      useJournal.setState((s) => ({ byExecution: { ...s.byExecution, [result.previewExecutionId!]: fig } }));
    }
  } catch (e: any) {
    notify(`논문용으로 다듬지 못했습니다: ${e?.message ?? e}`, "error");
  } finally {
    useJournal.setState({ busy: false });
  }
}

async function offerInstall(pkgs: string[], then: () => Promise<void>) {
  const { confirmDialog } = await import("./components/Dialogs");
  const ok = await confirmDialog({ title: "패키지 설치", message: `R 패키지가 필요합니다: ${pkgs.join(", ")}. 설치한 뒤 이어서 할까요?`, confirm: "설치" });
  if (!ok) return;
  const { installPackages } = await import("./packages");
  if (await installPackages(pkgs)) await then();
  else notify(`${pkgs.join(", ")} 설치에 실패했습니다. 콘솔을 확인해 주세요.`, "error");
}

/** The label of the chunk that holds the code, for file names; "figure" when there is none. */
function chunkLabel(file: string | undefined, code: string): string {
  const text = file ? getModel(file)?.getValue() : undefined;
  if (!text) return "figure";
  const lines = text.split("\n");
  const first = code.split("\n").find((l) => l.trim());
  const at = first ? lines.findIndex((l) => l === first) : -1;
  for (let i = at; i >= 0; i--) {
    if (/^\s*(`{3,}|~{3,})/.test(lines[i]!)) {
      const inline = /\{r[\s,]+([\w.-]+)/.exec(lines[i]!)?.[1];
      if (inline && !inline.includes("=")) return inline;
      for (let j = i + 1; j < lines.length && /^\s*#\|/.test(lines[j]!); j++) {
        const m = /^\s*#\|\s*label:\s*["']?([\w.-]+)/.exec(lines[j]!);
        if (m) return m[1]!;
      }
      return "figure";
    }
  }
  return "figure";
}

export async function exportJournal(f: JournalFigure, format: JournalFormat) {
  const size = f.result.size;
  if (!f.result.plotFile || !size) return;
  try {
    const { path } = await host.call("figures.export", {
      plotFile: f.result.plotFile,
      format,
      name: f.options.name ?? "figure",
      dir: f.options.dir ?? "figures",
      width_mm: size.width_mm,
      height_mm: size.height_mm,
      ppi: Math.max(600, f.result.profile?.photo_ppi ?? 300),
    });
    const root = useStore.getState().project?.path;
    notify(`${root && path.startsWith(root) ? path.slice(root.length + 1) : path}에 저장했습니다.`);
  } catch (e: any) {
    notify(`내보내지 못했습니다: ${e?.message ?? e}`, "error");
  }
}

/** Shows the change to the .qmd and applies it when the user agrees. */
export async function applyJournalToDocument(f: JournalFigure) {
  const r = f.result;
  if (!r.code || !r.target) return;
  if (!f.sourceFile || !/\.(qmd|rmd)$/i.test(f.sourceFile)) {
    return notify("Quarto 문서에서 실행한 그림만 문서에 반영할 수 있습니다. 코드를 복사해 쓰세요.", "error");
  }
  await openInEditor(f.sourceFile);
  const model = getModel(f.sourceFile);
  if (!model) return notify("문서를 열지 못했습니다.", "error");
  const before = model.getValue();
  const edit = applyJournalFigure(before, f.ranCode, r.target, r.code, r.chunk_options ?? {});
  if (!edit) return notify("그림을 그린 코드가 문서에서 바뀌어 찾지 못했습니다. 코드를 복사해 직접 붙여 넣으세요.", "error");
  const { confirmDialog } = await import("./components/Dialogs");
  const { DiffView } = await import("./components/AssistantPanel");
  const ok = await confirmDialog({
    title: "문서에 반영",
    message: `${f.sourceFile.split("/").pop()}의 그림에 ${journalLabel(f)} 규격의 테마와 크기를 넣고, 렌더할 때 ${f.options.dir ?? "figures"}/${f.options.name ?? "figure"}.pdf로 저장하게 합니다. ⌘Z로 되돌릴 수 있습니다.`,
    detail: <DiffView before={before} after={edit.text} />,
    confirm: "반영",
  });
  if (!ok) return;
  if (model.getValue() !== before) return notify("그사이 문서가 바뀌었습니다. 다시 반영해 주세요.", "error");
  let a = 0;
  while (a < before.length && a < edit.text.length && before[a] === edit.text[a]) a++;
  let b = 0;
  while (b < before.length - a && b < edit.text.length - a && before[before.length - 1 - b] === edit.text[edit.text.length - 1 - b]) b++;
  const start = model.getPositionAt(a);
  const end = model.getPositionAt(before.length - b);
  model.pushEditOperations(
    [],
    [{ range: { startLineNumber: start.lineNumber, startColumn: start.column, endLineNumber: end.lineNumber, endColumn: end.column }, text: edit.text.slice(a, edit.text.length - b) }],
    () => null,
  );
  notify("문서에 반영했습니다. 저장하면 파일에 쓰입니다.");
}

export function journalLabel(f: JournalFigure): string {
  const j = JOURNALS.find((x) => x.id === f.options.journal);
  return `${j?.label.replace(/ \(.*\)$/, "") ?? "일반"} ${f.result.size?.width_mm ?? ""}mm`;
}

/** Puts a review request in the assistant's input box; the user sends it. */
export function reviewWithAssistant(f: JournalFigure) {
  const fence = (code: string) => "```r\n" + code.replace(/\n+$/, "") + "\n```";
  const r = f.result;
  const flagged = r.checks.filter((c) => c.level !== "ok");
  const parts = [
    `이 그림을 ${journalLabel(f)} (높이 ${r.size?.height_mm ?? "?"}mm) 논문용 그림으로 검토하고 고쳐 주세요.`,
    "",
    f.sourceFile ? `파일: ${f.sourceFile}` : "콘솔에서 그린 그림입니다 (파일 없음).",
    "원래 코드:",
    fence(f.ranCode),
    "",
    "논문용 규격을 적용한 코드 (플롯 창에 보이는 그림):",
    fence(r.code ?? ""),
  ];
  if (flagged.length) parts.push("", "규격 점검에서 걸린 점: " + flagged.map((c) => `${c.check} ${c.value} (기준 ${c.limit})${c.note ? ` ${c.note}` : ""}`).join("; "));
  parts.push("", "get_figure_guide로 검토 지침을 읽고, get_plot으로 그림을 본 뒤, 가장 크게 오해될 수 있는 점부터 말해 주세요. 데이터와 요약값은 바꾸지 마세요.");
  allCommands().find((x) => x.id === "view.assistant")?.run();
  useAssistant.setState({ draft: parts.join("\n") });
}
