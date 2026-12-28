// Plot pane, after Positron's: history navigation, save and copy, zoom (Fit,
// 50–200%), sizing policy (Auto, Square, Landscape, Portrait, Fill,
// Intrinsic, custom sizes), a dark filter, the code that drew the plot, and a
// thumbnail history. R re-renders the plot whenever the size it needs changes.

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { create } from "zustand";
import { host } from "../host/client";
import { closedPlots, renderPlot, useComms, type PlotEntry } from "../comms";
import { useStore } from "../store";
import { openFile } from "../editor/files";
import { confirmDialog, formDialog } from "./Dialogs";
import { PlotIcon } from "./plotIcons";
import { SavePlotDialog } from "./SavePlotDialog";
import { applyToDocument, askAssistant, convertExecution, STATUS_LABEL, useFigures, type Conversion } from "../figures";
import { applyJournalToDocument, exportJournal, journalExecution, mmToPx, reviewWithAssistant, useJournal, type JournalFigure } from "../journal";
import { JOURNALS, type JournalTheme } from "@rsage/shared";
import {
  customPolicy,
  displayScale,
  parseCustom,
  plotSize,
  policyLabel,
  POLICIES,
  ZOOMS,
  type Size,
  type SizingPolicy,
  type Zoom,
} from "../plotSizing";

type HistoryPos = "auto" | "bottom" | "right" | "hidden";
type DarkFilter = "off" | "on";

interface Prefs {
  policy: SizingPolicy;
  zoom: Zoom;
  customSizes: Size[];
  darkFilter: DarkFilter;
  history: HistoryPos;
}

const KEY = "rsage.plots";
const DEFAULTS: Prefs = { policy: "auto", zoom: "fit", customSizes: [], darkFilter: "off", history: "auto" };
export const usePlotPrefs = create<Prefs>(() => {
  try {
    return { ...DEFAULTS, ...JSON.parse(localStorage.getItem(KEY) ?? "{}") };
  } catch {
    return DEFAULTS;
  }
});
usePlotPrefs.subscribe((s) => {
  try {
    localStorage.setItem(KEY, JSON.stringify(s));
  } catch {}
});

/** Intrinsic sizes (CSS px) by plot, from Ark (e.g. a Quarto chunk's fig-width). null = none. */
const useIntrinsic = create<Record<string, Size | null>>(() => ({}));

async function fetchIntrinsic(commId: string) {
  if (commId in useIntrinsic.getState() || closedPlots.has(commId)) return;
  useIntrinsic.setState({ [commId]: null });
  try {
    const r = (await host.call("comm.rpc", { commId, method: "get_intrinsic_size" })) as { width: number; height: number; unit: string } | null;
    if (r && r.width > 0 && r.height > 0) {
      const k = r.unit === "inches" ? 96 : 1;
      useIntrinsic.setState({ [commId]: { width: Math.round(r.width * k), height: Math.round(r.height * k) } });
    }
  } catch {}
}

type MenuItem = { label: string; checked?: boolean; disabled?: boolean; hint?: string; run: () => void } | "-";

/** Toolbar button with a dropdown, placed with fixed positioning so the panel doesn't clip it. */
function ToolMenu({ icon, label, title, items, disabled }: { icon: JSX.Element; label?: string; title: string; items: () => MenuItem[]; disabled?: boolean }) {
  const [pos, setPos] = useState<{ x: number; y: number }>();
  const btn = useRef<HTMLButtonElement>(null);
  const menu = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!pos) return;
    const close = (e: MouseEvent) => !menu.current?.contains(e.target as Node) && !btn.current?.contains(e.target as Node) && setPos(undefined);
    const esc = (e: KeyboardEvent) => e.key === "Escape" && setPos(undefined);
    window.addEventListener("mousedown", close);
    window.addEventListener("keydown", esc);
    window.addEventListener("blur", () => setPos(undefined), { once: true });
    return () => {
      window.removeEventListener("mousedown", close);
      window.removeEventListener("keydown", esc);
    };
  }, [pos]);
  useLayoutEffect(() => {
    // Keep the menu on screen.
    const m = menu.current;
    if (!m || !pos) return;
    const r = m.getBoundingClientRect();
    if (r.right > window.innerWidth - 4) m.style.left = `${Math.max(4, window.innerWidth - r.width - 4)}px`;
    // The plot pane usually sits at the bottom: open upward when the menu would run off the window.
    if (r.bottom > window.innerHeight - 4) {
      const above = btn.current!.getBoundingClientRect().top - 2;
      if (above - r.height >= 4) m.style.top = `${above - r.height}px`;
      else {
        m.style.top = "4px";
        m.style.maxHeight = `${window.innerHeight - 8}px`;
        m.style.overflowY = "auto";
      }
    }
  }, [pos]);
  return (
    <>
      <button
        ref={btn}
        className={`pt-btn ${label ? "pt-labeled" : ""} ${pos ? "active" : ""}`}
        title={title}
        disabled={disabled}
        onClick={() => {
          if (pos) return setPos(undefined);
          const r = btn.current!.getBoundingClientRect();
          setPos({ x: r.left, y: r.bottom + 2 });
        }}
      >
        {icon}
        {label && <span className="pt-label">{label}</span>}
        {PlotIcon.chevron}
      </button>
      {pos &&
        createPortal(
          <div ref={menu} className="context-menu pt-menu" style={{ left: pos.x, top: pos.y }}>
            {items().map((it, i) =>
              it === "-" ? (
                <div key={i} className="tb-sep" />
              ) : (
                <div
                  key={i}
                  className={`pt-item ${it.disabled ? "disabled" : ""}`}
                  onClick={() => {
                    if (it.disabled) return;
                    setPos(undefined);
                    it.run();
                  }}
                >
                  <span className="pt-check">{it.checked ? "✓" : ""}</span>
                  <span className="ellipsis">{it.label}</span>
                  {it.hint && <span className="muted small pt-hint">{it.hint}</span>}
                </div>
              ),
            )}
          </div>,
          document.body,
        )}
    </>
  );
}

function ToolButton({ icon, title, onClick, disabled }: { icon: JSX.Element; title: string; onClick: () => void; disabled?: boolean }) {
  return (
    <button className="pt-btn" title={title} onClick={onClick} disabled={disabled}>
      {icon}
    </button>
  );
}

export function PlotsPanel() {
  const plots = useComms((s) => s.plots);
  const currentId = useComms((s) => s.currentPlot);
  const current = plots.find((p) => p.commId === currentId) ?? plots[plots.length - 1];
  const idx = current ? plots.indexOf(current) : -1;
  const prefs = usePlotPrefs();
  const intrinsic = useIntrinsic((s) => (current ? s[current.commId] : undefined)) ?? undefined;
  const rootRef = useRef<HTMLDivElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);
  const [viewport, setViewport] = useState<Size>();
  const [panel, setPanel] = useState<Size>();
  const [saving, setSaving] = useState<PlotEntry>();

  // Track the stage (for sizing) and the whole pane (for the history layout).
  useEffect(() => {
    const stage = stageRef.current;
    const root = rootRef.current;
    if (!stage || !root) return;
    let t: ReturnType<typeof setTimeout> | undefined;
    const measure = () => {
      clearTimeout(t);
      t = setTimeout(() => {
        const cs = getComputedStyle(stage);
        const padX = parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight);
        const padY = parseFloat(cs.paddingTop) + parseFloat(cs.paddingBottom);
        setViewport({ width: Math.floor(stage.clientWidth - padX), height: Math.floor(stage.clientHeight - padY) });
        setPanel({ width: root.clientWidth, height: root.clientHeight });
      }, 120);
    };
    const ro = new ResizeObserver(measure);
    ro.observe(stage);
    ro.observe(root);
    return () => {
      ro.disconnect();
      clearTimeout(t);
    };
  }, []);

  useEffect(() => {
    if (!current) return;
    void fetchIntrinsic(current.commId);
    rootRef.current?.querySelector(".plot-thumb.active")?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }, [current?.commId]);

  const journalFig = useJournal((s) => (current?.executionId ? s.byExecution[current.executionId] : undefined));
  const journalBusy = useJournal((s) => s.busy);
  // A journal figure is drawn at its printed size (96 px per inch), whatever the sizing policy.
  const printed = journalFig?.result.size ? { width: mmToPx(journalFig.result.size.width_mm), height: mmToPx(journalFig.result.size.height_mm) } : undefined;
  const size = viewport && (printed ?? plotSize(prefs.policy, viewport, intrinsic));
  const scale = size && viewport ? displayScale(prefs.zoom, size, viewport) : 1;
  const dpr = window.devicePixelRatio || 1;
  const pixelRatio = Math.min(4, dpr * Math.max(1, scale));
  // The image on screen may be an older render at another size (R can't draw
  // into a tiny pane, for one), so scale what is actually shown.
  const shownScale = current?.size && viewport ? displayScale(prefs.zoom, current.size, viewport) : scale;

  // Re-render the current plot at the size the policy asks for (and after R redraws it).
  useEffect(() => {
    if (!current || !size || viewport!.width < 30 || viewport!.height < 30 || closedPlots.has(current.commId)) return;
    const have = current.size;
    if (have && have.width === size.width && have.height === size.height && (current.pixelRatio ?? 0) >= pixelRatio && current.renderedVersion === current.version) return;
    let cancelled = false;
    renderPlot(current.commId, size, "png", pixelRatio)
      .then((r) => {
        if (cancelled) return;
        useComms.setState((s) => ({
          plots: s.plots.map((p) =>
            p.commId === current.commId ? { ...p, image: `data:${r.mime_type};base64,${r.data}`, size, pixelRatio, renderedVersion: current.version } : p,
          ),
        }));
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [current?.commId, current?.version, size?.width, size?.height, pixelRatio]);

  const go = (d: number) => {
    const p = plots[idx + d];
    if (p) useComms.setState({ currentPlot: p.commId });
  };

  const remove = (p: PlotEntry) => {
    if (!closedPlots.has(p.commId)) void host.call("comm.close", { commId: p.commId }).catch(() => {});
    useComms.setState((s) => {
      const i = s.plots.findIndex((x) => x.commId === p.commId);
      const rest = s.plots.filter((x) => x.commId !== p.commId);
      const cur = s.currentPlot === p.commId ? rest[Math.min(i, rest.length - 1)]?.commId : s.currentPlot;
      return { plots: rest, currentPlot: cur };
    });
  };

  const clearAll = async () => {
    if (!plots.length) return;
    const ok = await confirmDialog({ title: "모든 플롯 지우기", message: `플롯 ${plots.length}개를 모두 지울까요?`, confirm: "지우기", danger: true });
    if (!ok) return;
    for (const p of plots) if (!closedPlots.has(p.commId)) void host.call("comm.close", { commId: p.commId }).catch(() => {});
    useComms.setState({ plots: [], currentPlot: undefined });
  };

  const copy = async () => {
    if (!current?.image) return;
    try {
      const blob = await (await fetch(current.image)).blob();
      await navigator.clipboard.write([new ClipboardItem({ [blob.type]: blob })]);
      useStore.getState().notify("플롯을 클립보드에 복사했습니다.");
    } catch (e: any) {
      useStore.getState().notify(`복사 실패: ${e.message}`, "error");
    }
  };

  const newCustomSize = async () => {
    const base = size ?? { width: 800, height: 600 };
    const v = await formDialog({
      title: "새 사용자 지정 크기",
      message: "플롯을 그릴 크기 (픽셀, 96픽셀 = 1인치)",
      fields: [
        { key: "w", label: "너비", value: String(base.width), required: true },
        { key: "h", label: "높이", value: String(base.height), required: true },
      ],
      confirm: "추가",
    });
    if (!v) return;
    const w = Math.round(Number(v.w));
    const h = Math.round(Number(v.h));
    if (!(w >= 50 && h >= 50 && w <= 10000 && h <= 10000)) {
      useStore.getState().notify("너비와 높이는 50에서 10000 사이의 숫자여야 합니다.", "error");
      return;
    }
    const s = { width: w, height: h };
    usePlotPrefs.setState((p) => ({
      policy: customPolicy(s),
      customSizes: [s, ...p.customSizes.filter((c) => c.width !== w || c.height !== h)].slice(0, 6),
    }));
  };

  const exec = current?.executionId ? useStore.getState().executions[current.executionId] : undefined;
  const conversion = useFigures((s) => (current?.executionId ? s.byExecution[current.executionId] : undefined));
  const figBusy = useFigures((s) => s.busy);
  // A converted plot's code is the tidyplots code, not the app's call that drew it.
  const code = journalFig?.result.code ?? conversion?.result.code ?? exec?.code;

  const historyPos: Exclude<HistoryPos, "auto"> =
    prefs.history === "auto" ? (panel && panel.width > panel.height * 1.4 ? "right" : "bottom") : prefs.history;
  const showHistory = plots.length > 1 && historyPos !== "hidden";
  const set = (p: Partial<Prefs>) => usePlotPrefs.setState(p);
  const isCustom = !!parseCustom(prefs.policy);
  const zoomLabel = ZOOMS.find((z) => z.value === prefs.zoom)?.label ?? "맞춤";

  return (
    <div className={`plots history-${showHistory ? historyPos : "none"}`} ref={rootRef}>
      <div className="plot-toolbar">
        <ToolButton icon={PlotIcon.back} title="이전 플롯" disabled={idx <= 0} onClick={() => go(-1)} />
        <ToolButton icon={PlotIcon.forward} title="다음 플롯" disabled={idx < 0 || idx >= plots.length - 1} onClick={() => go(1)} />
        <span className="pt-sep" />
        <ToolButton icon={PlotIcon.save} title="플롯 저장…" disabled={!current} onClick={() => current && setSaving(current)} />
        <ToolButton icon={PlotIcon.copy} title="클립보드에 복사" disabled={!current?.image} onClick={copy} />
        <button
          className="pt-btn pt-labeled"
          title="이 그림을 tidyplots로 바꿔 새 플롯으로 보기 (문서는 그대로)"
          disabled={!code || figBusy}
          onClick={() => current?.executionId && void convertExecution(current.executionId)}
        >
          {PlotIcon.tidy}
          <span className="pt-label">tidyplots</span>
        </button>
        <button
          className={`pt-btn pt-labeled ${journalFig ? "active" : ""}`}
          title="저널 규격(폭, 글자 크기, 선 굵기)으로 다시 그리고 점검하기 (문서는 그대로)"
          disabled={!code || journalBusy || !!journalFig}
          onClick={() => current?.executionId && void journalExecution(current.executionId)}
        >
          {PlotIcon.journal}
          <span className="pt-label">논문용</span>
        </button>
        <span className="pt-sep" />
        <ToolMenu
          icon={PlotIcon.zoom}
          label={zoomLabel}
          title="확대/축소"
          items={() => ZOOMS.map((z) => ({ label: z.label, checked: prefs.zoom === z.value, run: () => set({ zoom: z.value }) }))}
        />
        <ToolMenu
          icon={PlotIcon.size}
          label={policyLabel(prefs.policy === "intrinsic" && !intrinsic ? "auto" : prefs.policy)}
          title="플롯 크기"
          items={() => [
            ...POLICIES.map((p) => ({
              label: p.label,
              checked: prefs.policy === p.value,
              disabled: p.value === "intrinsic" && !intrinsic,
              hint: p.value === "intrinsic" && intrinsic ? `${intrinsic.width}×${intrinsic.height}` : undefined,
              run: () => set({ policy: p.value }),
            })),
            ...(prefs.customSizes.length ? (["-"] as MenuItem[]) : []),
            ...prefs.customSizes.map((c) => ({
              label: `${c.width} × ${c.height}`,
              checked: prefs.policy === customPolicy(c),
              hint: `${(c.width / 96).toFixed(1)}×${(c.height / 96).toFixed(1)} in`,
              run: () => set({ policy: customPolicy(c) }),
            })),
            "-",
            { label: "새 사용자 지정 크기…", run: newCustomSize },
            ...(isCustom
              ? [
                  {
                    label: "이 사용자 지정 크기 삭제",
                    run: () =>
                      usePlotPrefs.setState((p) => ({
                        policy: "auto",
                        customSizes: p.customSizes.filter((c) => customPolicy(c) !== p.policy),
                      })),
                  },
                ]
              : []),
          ]}
        />
        <ToolMenu
          icon={PlotIcon.filter}
          title="다크 필터"
          items={() => [
            { label: "다크 필터 끄기", checked: prefs.darkFilter === "off", run: () => set({ darkFilter: "off" }) },
            { label: "다크 필터 켜기 (어두운 테마에 맞춰 색 반전)", checked: prefs.darkFilter === "on", run: () => set({ darkFilter: "on" }) },
          ]}
        />
        <ToolMenu
          icon={PlotIcon.code}
          title="플롯을 만든 코드"
          disabled={!code}
          items={() => [
            {
              label: exec?.source ? `원본 열기 (${exec.source.file.split("/").pop()}:${exec.source.line})` : conversion?.sourceFile ? `원본 열기 (${conversion.sourceFile.split("/").pop()})` : "원본 열기",
              disabled: !exec?.source && !conversion?.sourceFile,
              run: () => (exec?.source ? openFile(exec.source.file, { line: exec.source.line }) : conversion?.sourceFile && openFile(conversion.sourceFile)),
            },
            { label: "코드 다시 실행", disabled: !!conversion, run: () => code && void host.call("console.execute", { code, origin: "console" }) },
            {
              label: "코드 복사",
              run: () => code && void navigator.clipboard.writeText(code).then(() => useStore.getState().notify("코드를 복사했습니다.")),
            },
          ]}
        />
        <span className="spacer" />
        {current && size && (
          <span className="pt-info muted small" title={printed ? "인쇄 크기 (100%로 보면 실제 크기)" : "R이 그리는 크기"}>
            {printed && journalFig?.result.size ? `${journalFig.result.size.width_mm}×${journalFig.result.size.height_mm} mm` : `${size.width}×${size.height}`}
            {plots.length > 1 ? ` · ${idx + 1}/${plots.length}` : ""}
          </span>
        )}
        <ToolMenu
          icon={PlotIcon.history}
          title="플롯 기록 위치"
          items={() =>
            (
              [
                ["auto", "자동"],
                ["bottom", "아래"],
                ["right", "오른쪽"],
                ["hidden", "숨김"],
              ] as [HistoryPos, string][]
            ).map(([v, l]) => ({ label: `기록: ${l}`, checked: prefs.history === v, run: () => set({ history: v }) }))
          }
        />
        <ToolButton icon={PlotIcon.close} title="이 플롯 지우기" disabled={!current} onClick={() => current && remove(current)} />
        <ToolButton icon={PlotIcon.clear} title="모든 플롯 지우기" disabled={!plots.length} onClick={clearAll} />
      </div>
      {conversion && !journalFig && current?.executionId && <ConversionBar conv={conversion} executionId={current.executionId} busy={figBusy} />}
      {journalFig && current?.executionId && <JournalBar fig={journalFig} executionId={current.executionId} busy={journalBusy} />}
      <div className="plot-body">
        <div className={`plot-stage ${prefs.zoom === "fit" ? "fit" : "zoomed"}`} ref={stageRef}>
          {current?.image && current.size ? (
            <img
              className={`plot-img ${prefs.darkFilter === "on" ? "dark-filter" : ""}`}
              src={current.image}
              alt="R plot"
              draggable={false}
              style={{ width: current.size.width * shownScale, height: current.size.height * shownScale }}
            />
          ) : current?.image ? (
            <img className="plot-img" src={current.image} alt="R plot" draggable={false} style={{ maxWidth: "100%", maxHeight: "100%" }} />
          ) : (
            <div className="plot-empty">
              {PlotIcon.size}
              <span>R에서 플롯을 그리면 여기에 표시됩니다.</span>
            </div>
          )}
        </div>
        {showHistory && (
          <div className="plot-history">
            {plots.map((p, i) => (
              <div
                key={p.commId}
                className={`plot-thumb ${p.commId === current?.commId ? "active" : ""}`}
                title={`플롯 ${i + 1}`}
                onClick={() => useComms.setState({ currentPlot: p.commId })}
              >
                {p.image ? <img src={p.image} alt="" className={prefs.darkFilter === "on" ? "dark-filter" : ""} /> : <span className="muted">…</span>}
                <button
                  className="plot-thumb-close"
                  title="이 플롯 지우기"
                  onClick={(e) => {
                    e.stopPropagation();
                    remove(p);
                  }}
                >
                  {PlotIcon.close}
                </button>
              </div>
            ))}
          </div>
        )}
      </div>
      {saving && <SavePlotDialog plot={saving} initialSize={saving.size ?? size ?? { width: 800, height: 600 }} onClose={() => setSaving(undefined)} />}
    </div>
  );
}

const COLOR_CHOICES: [string, string][] = [
  ["auto", "원본 색 유지"],
  ["friendly", "friendly (기본)"],
  ["okabeito", "Okabe-Ito"],
  ["seaside", "seaside"],
  ["ibm", "IBM"],
  ["apple", "apple"],
  ["metro", "metro"],
  ["candy", "candy"],
  ["viridis", "viridis (연속형)"],
];
const THEME_CHOICES: [string, string][] = [
  ["tidyplot", "tidyplot"],
  ["minimal_xy", "minimal xy"],
  ["minimal_y", "minimal y"],
  ["minimal_x", "minimal x"],
  ["ggplot2", "ggplot2"],
];

/** Under the toolbar for a converted plot: what was checked, the look, and applying it. */
function ConversionBar({ conv, executionId, busy }: { conv: Conversion; executionId: string; busy: boolean }) {
  const r = conv.result;
  const checks = r.checks ?? [];
  const failed = checks.filter((c) => !c.ok);
  const checkTitle = checks.map((c) => `${c.ok ? "✓" : "✗"} ${c.check}: ${c.before}${c.ok ? "" : ` → ${c.after}`}`).join("\n");
  const tone = r.status === "rule" ? "ok" : r.status === "mismatch" ? "bad" : "warn";
  const pick = (key: "colors" | "theme" | "size", v: string) => void convertExecution(executionId, { [key]: v } as any);
  const canApply = !!conv.sourceFile && /\.(qmd|rmd)$/i.test(conv.sourceFile);
  return (
    <div className="fig-bar">
      <div className="fig-row">
        <span className={`fig-status ${tone}`} title={checkTitle || undefined}>
          {STATUS_LABEL[r.status]}
          {checks.length > 0 && ` ${checks.length - failed.length}/${checks.length}`}
        </span>
        <select className="select-small" title="색 구성" value={conv.options.colors ?? "auto"} disabled={busy} onChange={(e) => pick("colors", e.target.value)}>
          {COLOR_CHOICES.map(([v, l]) => (
            <option key={v} value={v}>
              {l}
            </option>
          ))}
        </select>
        <select className="select-small" title="테마" value={conv.options.theme ?? "tidyplot"} disabled={busy} onChange={(e) => pick("theme", e.target.value)}>
          {THEME_CHOICES.map(([v, l]) => (
            <option key={v} value={v}>
              {l}
            </option>
          ))}
        </select>
        <select className="select-small" title="크기" value={conv.options.size ?? "fill"} disabled={busy} onChange={(e) => pick("size", e.target.value)}>
          <option value="fill">문서 크기에 맞춤</option>
          <option value="fixed">논문용 고정 크기</option>
        </select>
        <span className="fig-spacer" />
        {r.status !== "rule" && (
          <button className="btn btn-small" disabled={busy} onClick={() => void askAssistant(conv)} title="남은 부분을 어시스턴트에게 맡기기">
            어시스턴트에게
          </button>
        )}
        <button
          className="btn btn-small"
          onClick={() => r.code && void navigator.clipboard.writeText(r.code).then(() => useStore.getState().notify("tidyplots 코드를 복사했습니다."))}
        >
          코드 복사
        </button>
        <button
          className="btn btn-small btn-primary"
          disabled={busy || !canApply}
          title={canApply ? "원본 청크를 이 코드로 바꿉니다 (바뀌는 내용을 먼저 보여 줍니다)" : "Quarto 문서에서 실행한 그림만 문서에 반영할 수 있습니다"}
          onClick={() => void applyToDocument(conv)}
        >
          문서에 반영
        </button>
      </div>
      {(r.notes.length > 0 || failed.length > 0) && (
        <div className="fig-notes muted small" title={[...r.notes, ...failed.map((c) => `${c.check}: ${c.before} → ${c.after}`)].join("\n")}>
          {failed.length > 0 ? `원본과 다름: ${failed.map((c) => c.check).join(", ")}. ` : ""}
          {r.notes.join(" ")}
        </div>
      )}
    </div>
  );
}

const JOURNAL_THEMES: [JournalTheme, string][] = [
  ["simple", "단순 (theme_simple)"],
  ["big", "큰 글자 (작은 패널용)"],
  ["grid", "격자 (theme_grid)"],
  ["keep", "원래 테마 유지"],
];
const RATIOS: [number, string][] = [
  [0.75, "높이 3:4"],
  [1, "정사각"],
  [0.5, "높이 1:2"],
  [1.25, "높이 5:4"],
];

/** Under the toolbar for a journal figure: journal, width, height, look, checks, export and applying it. */
function JournalBar({ fig, executionId, busy }: { fig: JournalFigure; executionId: string; busy: boolean }) {
  const r = fig.result;
  const journal = JOURNALS.find((j) => j.id === fig.options.journal) ?? JOURNALS[0]!;
  const width = r.size?.width_mm ?? journal.widths[0]!;
  const height = r.size?.height_mm ?? Math.round(width * 0.75);
  const fails = r.checks.filter((c) => c.level === "fail");
  const warns = r.checks.filter((c) => c.level === "warn");
  const tone = fails.length ? "bad" : warns.length ? "warn" : "ok";
  const checkTitle = r.checks.map((c) => `${c.level === "ok" ? "✓" : c.level === "warn" ? "!" : "✗"} ${c.check}: ${c.value}${c.limit ? ` (기준 ${c.limit})` : ""}`).join("\n");
  const redo = (o: Parameters<typeof journalExecution>[1]) => void journalExecution(executionId, o);
  const ratio = RATIOS.find(([k]) => Math.abs(Math.round(width * k) - height) <= 1)?.[0];
  const canApply = !!fig.sourceFile && /\.(qmd|rmd)$/i.test(fig.sourceFile);
  const customHeight = async () => {
    const v = await formDialog({
      title: "그림 높이",
      message: journal.id === "nature" ? "mm 단위 (Nature는 170mm까지)" : "mm 단위",
      fields: [{ key: "h", label: "높이 (mm)", value: String(height), required: true }],
      confirm: "적용",
    });
    const h = v && Math.round(Number(v.h));
    if (h && h >= 20 && h <= 400) redo({ height_mm: h });
    else if (v) useStore.getState().notify("높이는 20에서 400 사이의 mm여야 합니다.", "error");
  };
  return (
    <div className="fig-bar">
      <div className="fig-row">
        <span className={`fig-status ${tone}`} title={checkTitle || undefined}>
          규격 점검 {r.checks.length - fails.length - warns.length}/{r.checks.length}
        </span>
        <select className="select-small" title="저널" value={journal.id} disabled={busy} onChange={(e) => redo({ journal: e.target.value as any })}>
          {JOURNALS.map((j) => (
            <option key={j.id} value={j.id}>
              {j.label}
            </option>
          ))}
        </select>
        <select className="select-small" title="폭 (저널의 단 폭)" value={String(width)} disabled={busy} onChange={(e) => redo({ width_mm: Number(e.target.value), height_mm: Math.round(Number(e.target.value) * (ratio ?? 0.75)) })}>
          {[...new Set([...journal.widths, width])].map((w) => (
            <option key={w} value={String(w)}>
              {w} mm{journal.widths.indexOf(w) === 0 ? " (1단)" : journal.widths.indexOf(w) === journal.widths.length - 1 ? " (2단)" : ""}
            </option>
          ))}
        </select>
        <select
          className="select-small"
          title="높이"
          value={ratio === undefined ? "custom" : String(ratio)}
          disabled={busy}
          onChange={(e) => (e.target.value === "custom" ? void customHeight() : redo({ height_mm: Math.round(width * Number(e.target.value)) }))}
        >
          {RATIOS.map(([k, l]) => (
            <option key={k} value={String(k)}>
              {l}
            </option>
          ))}
          <option value="custom">{ratio === undefined ? `높이 ${height} mm` : "높이 직접…"}</option>
        </select>
        <select className="select-small" title="테마" value={fig.options.theme ?? "simple"} disabled={busy} onChange={(e) => redo({ theme: e.target.value as JournalTheme })}>
          {JOURNAL_THEMES.map(([v, l]) => (
            <option key={v} value={v}>
              {l}
            </option>
          ))}
        </select>
        <span className="fig-spacer" />
        <button className="btn btn-small" disabled={busy} onClick={() => reviewWithAssistant(fig)} title="그림과 점검 결과를 어시스턴트 입력란에 넣습니다">
          어시스턴트에게 검토
        </button>
        <ToolMenu
          icon={PlotIcon.save}
          label="내보내기"
          title={`${fig.options.dir ?? "figures"}/ 폴더에 인쇄 크기로 저장`}
          disabled={busy || !r.plotFile}
          items={() => [
            { label: "PDF (글꼴 내장)", hint: "벡터", run: () => void exportJournal(fig, "pdf") },
            { label: "SVG (글자 편집 가능)", hint: "벡터", run: () => void exportJournal(fig, "svg") },
            { label: "TIFF", hint: "600 ppi", run: () => void exportJournal(fig, "tiff") },
            { label: "PNG", hint: "600 ppi", run: () => void exportJournal(fig, "png") },
            "-",
            {
              label: "코드 복사",
              run: () => r.code && void navigator.clipboard.writeText(r.code).then(() => useStore.getState().notify("코드를 복사했습니다.")),
            },
          ]}
        />
        <button
          className="btn btn-small btn-primary"
          disabled={busy || !canApply}
          title={canApply ? "청크에 테마, 크기, ggsave()를 넣습니다 (바뀌는 내용을 먼저 보여 줍니다)" : "Quarto 문서에서 실행한 그림만 문서에 반영할 수 있습니다"}
          onClick={() => void applyJournalToDocument(fig)}
        >
          문서에 반영
        </button>
      </div>
      {(fails.length > 0 || warns.length > 0 || r.notes.length > 0 || r.profile?.provisional) && (
        <div className="fig-notes muted small" title={checkTitle}>
          {[...fails, ...warns].map((c) => `${c.check} ${c.value}${c.note ? `: ${c.note}` : ""}`).join(" · ")}
          {(fails.length || warns.length) && r.notes.length ? " · " : ""}
          {r.notes.join(" ")}
          {r.profile?.provisional ? " Cell 규격은 잠정값입니다. 저자 지침을 확인해 주세요." : ""}
        </div>
      )}
    </div>
  );
}
