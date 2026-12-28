// The R Sage host: every service the UI can call, behind one dispatch().
// Shell adapters (Electrobun window, browser dev server) only move
// messages; all behaviour lives here so it is testable without a window.

import { existsSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import {
  ARK_VERSION,
  discoverR,
  findArk,
  KernelSession,
  probeManual,
  type RInstallation,
} from "@rsage/kernel";
import type {
  AppInfo,
  EventName,
  ExecutionRecord,
  HostEvents,
  HostMethods,
  MethodName,
  Params,
  Result,
  SessionInfo,
} from "@rsage/shared";
import { randomUUID } from "node:crypto";
import { AssistantService } from "./assistant/service";
import { CommManager } from "./comms";
import { appDir, ConfigStore } from "./config";
import { LspBridge } from "./lsp";
import { Project } from "./project";
import { listPackages, outdatedPackages, searchCran } from "./packages";
import { GitService } from "./git";
import { listFiles, replaceInFiles, searchText } from "./search";
import { TerminalService } from "./terminal";
import { collectExecution } from "./execute";
import { renderParams, savePlot } from "./plots";
import { PreviewServer, QuartoService } from "./quarto";
import { columnValuesCode, parseColumnValues } from "./dataviewer";
import { AnalysisService } from "./analysis/service";
import { FigureService } from "./figures";
import { airVersion, formatDocument, installAir } from "./format";

export const APP_VERSION = "0.3.0";

type Handler<M extends MethodName> = (params: Params<M>) => Promise<Result<M>> | Result<M>;
export type Emit = <E extends EventName>(type: E, payload: HostEvents[E]) => void;

export interface HostOptions {
  shell: AppInfo["shell"];
  /** Native folder picker; the browser shell has none and uses the in-app browser. */
  pickFolder?: (title?: string, startingFolder?: string) => Promise<string | null>;
  pickFile?: (title?: string, extensions?: string[], startingFolder?: string) => Promise<string | null>;
  openExternal?: (path: string) => Promise<void>;
}

export class Host {
  private listeners = new Set<Emit>();
  readonly config = new ConfigStore();
  readonly session = new KernelSession();
  readonly lsp = new LspBridge(this.session);
  readonly comms = new CommManager(this.session);
  readonly assistant: AssistantService;
  readonly analyses: AnalysisService;
  readonly figures: FigureService;
  private frontendWaiters = new Map<string, (result: unknown, error?: string) => void>();
  /** R's working directory as the UI comm last reported it. */
  private rCwd?: string;
  private project?: Project;
  private rCache?: RInstallation[];
  private recentRuns: ExecutionRecord[] = [];
  private memTimer?: ReturnType<typeof setInterval>;
  private memoryBytes?: number;
  private terminals: TerminalService;
  private quarto = new QuartoService({
    log: (renderId, text) => this.emit("quarto.log", { renderId, text }),
    done: (renderId, r) => this.emit("quarto.done", { renderId, ...r }),
  });
  private preview = new PreviewServer(() => this.project?.root);
  private git = new GitService(() => this.project?.root);
  private handlers: { [M in MethodName]: Handler<M> };

  constructor(private opts: HostOptions) {
    this.terminals = new TerminalService(
      (id, data) => this.emit("terminal.data", { id, data }),
      (id, code) => this.emit("terminal.exit", { id, code }),
    );
    this.session.on("state", (s) => {
      this.emit("session.state", this.sessionInfo(s));
      if (s.state === "exited" || s.state === "stopped") this.lsp.stop();
    });
    this.session.on("output", (o) => this.emit("console.output", o));
    this.session.on("execution", (rec: ExecutionRecord) => {
      this.emit("execution", rec);
      if (rec.status !== "queued" && rec.status !== "running") {
        this.recentRuns.push(rec);
        if (this.recentRuns.length > 1000) this.recentRuns.shift();
        try {
          this.project?.appendHistory(rec);
        } catch {}
      }
    });
    const ensureSession = async () => {
      const st = this.session.state.state;
      if (st === "stopped" || st === "exited") await this.startSession();
    };
    this.analyses = new AnalysisService({
      project: () => this.project,
      session: this.session,
      ensureSession,
      rHome: () => this.currentRHome(),
      emit: (inst) => this.emit("analysis.changed", inst),
      emitDeleted: (id) => this.emit("analysis.deleted", { id }),
    });
    this.figures = new FigureService({
      session: this.session,
      ensureSession,
      rHome: () => this.currentRHome(),
      cwd: () => this.project?.root,
    });
    this.assistant = new AssistantService({
      config: this.config,
      project: () => this.project,
      session: this.session,
      comms: this.comms,
      analyses: this.analyses,
      openAnalysis: (id) => this.emit("analysis.open", { id }),
      ensureSession,
      emitItem: (conversationId, item) => this.emit("assistant.item", { conversationId, item }),
      emitDelta: (conversationId, itemId, d) => this.emit("assistant.delta", { conversationId, itemId, ...d }),
      emitState: (conversationId, running) => this.emit("assistant.state", { conversationId, running }),
      rInfo: () => ({ version: this.session.state.rVersion }),
      openUrl: (url) => this.openExternal(url),
    });
    this.comms.on("open", (c) => this.emit("comm.open", c));
    this.comms.on("close", (c) => this.emit("comm.close", c));
    this.comms.on("event", (e) => {
      if (e.target === "positron.ui" && e.method === "working_directory") {
        this.rCwd = e.params.directory;
        this.emit("session.state", this.sessionInfo());
      }
      this.emit("comm.event", e);
    });
    this.session.on("frontend_request", (r: { method: string; params: any; reply: (res: unknown, err?: string) => void }) =>
      this.onFrontendRequest(r),
    );
    this.lsp.on("notification", (method, params) => this.emit("lsp.notification", { method, params }));
    this.lsp.on("state", (running: boolean) => this.emit("lsp.state", { running }));
    this.handlers = this.buildHandlers();
    process.on("exit", () => {
      this.session.killNow();
      this.terminals.killAll();
    });
  }

  subscribe(fn: Emit): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  emit: Emit = (type, payload) => {
    for (const l of this.listeners) l(type, payload);
  };

  async dispatch(method: string, params: unknown): Promise<unknown> {
    const h = (this.handlers as any)[method];
    if (!h) throw new Error(`Unknown method: ${method}`);
    return h(params ?? {});
  }

  private async openExternal(path: string) {
    if (this.opts.openExternal) return this.opts.openExternal(path);
    const opener = process.platform === "darwin" ? "open" : "xdg-open";
    Bun.spawn([opener, path], { stdout: "ignore", stderr: "ignore" });
  }

  async dispose() {
    clearInterval(this.memTimer);
    this.terminals.killAll();
    this.assistant.dispose();
    this.analyses.dispose();
    this.figures.dispose();
    this.quarto.dispose();
    this.preview.dispose();
    this.lsp.stop();
    this.project?.unwatch();
    await this.session.shutdown();
  }

  // ---------- helpers ----------

  private sessionInfo(s: SessionInfo = this.session.state): SessionInfo {
    return { ...s, cwd: (s.pid && this.rCwd) || s.cwd, memoryBytes: s.pid ? this.memoryBytes : undefined };
  }

  private requireProject(): Project {
    if (!this.project) throw new Error("No project is open");
    return this.project;
  }

  /** Path guard for file APIs: inside the open project only. */
  private file(path: string): string {
    return this.requireProject().resolve(path);
  }

  async rInstallations(refresh = false): Promise<RInstallation[]> {
    if (!this.rCache || refresh) {
      const manual = this.config.data.manualR;
      this.rCache = await discoverR(manual);
    }
    return this.rCache;
  }

  private async chooseR(explicit?: string): Promise<RInstallation> {
    const all = await this.rInstallations();
    const wanted = explicit ?? this.project?.settings.rHome ?? this.config.data.defaultRHome;
    const pick =
      (wanted && all.find((r) => r.home === wanted)) ||
      all.find((r) => r.isPathDefault && !r.tooOld) ||
      all.find((r) => !r.tooOld) ||
      all[0];
    if (!pick) throw new Error("No R installation found. Install R from CRAN or Homebrew, or add its path manually.");
    return pick;
  }

  /** The R the session runs, or the one it would start with. */
  private async currentRHome(): Promise<string> {
    return this.session.state.rHome ?? (await this.chooseR()).home;
  }

  private async startSession(rHome?: string, restart = false): Promise<SessionInfo> {
    const arkPath = findArk();
    if (!arkPath) throw new Error("Ark kernel not found. Run `bun scripts/fetch-ark.ts` or set RSAGE_ARK_PATH.");
    const r = await this.chooseR(rHome);
    const cwd = this.project?.root ?? homedir();
    const opts = { arkPath, rHome: r.home, cwd, runtimeDir: join(appDir(), "runtime") };
    this.rCwd = undefined;
    const info = restart && this.session.state.state !== "stopped" ? await this.session.restart(opts) : await this.session.start(opts);
    this.comms.openFrontendComms();
    this.startMemorySampling();
    void this.lsp.start(cwd).catch((err) => console.warn("[lsp]", err.message));
    return this.sessionInfo(info);
  }

  /**
   * Kernel → frontend requests (rstudioapi shims, readline-style questions).
   * Ones the host can answer itself are answered here; the rest go to the UI.
   */
  private onFrontendRequest(r: { method: string; params: any; reply: (res: unknown, err?: string) => void }) {
    switch (r.method) {
      case "workspace_folder":
        return r.reply(this.project?.root ?? null);
      case "evaluate_when_clause":
        return r.reply(false);
      case "last_active_editor_context":
      case "debug_sleep":
        return r.reply(null);
      case "show_question":
      case "show_dialog":
      case "show_prompt": {
        const id = randomUUID();
        this.frontendWaiters.set(id, r.reply);
        this.emit("frontend.request", { id, method: r.method, params: r.params });
        return;
      }
      default:
        // Unknown request: answer null so R is never left blocked.
        this.emit("frontend.request", { id: "", method: r.method, params: r.params });
        return r.reply(null);
    }
  }

  private startMemorySampling() {
    clearInterval(this.memTimer);
    const sample = async () => {
      const pid = this.session.state.pid;
      if (!pid) return;
      try {
        const p = Bun.spawn(["ps", "-o", "rss=", "-p", String(pid)], { stdout: "pipe", stderr: "ignore" });
        const kb = parseInt((await new Response(p.stdout).text()).trim(), 10);
        if (!Number.isNaN(kb)) {
          this.memoryBytes = kb * 1024;
          this.emit("session.state", this.sessionInfo());
        }
      } catch {}
    };
    void sample();
    this.memTimer = setInterval(sample, 5000);
  }

  private async openProject(path: string, create = false): Promise<Project> {
    if (!create && (!existsSync(path) || !statSync(path).isDirectory())) throw new Error(`Not a folder: ${path}`);
    this.project?.unwatch();
    const p = create ? Project.create(path) : new Project(path);
    this.project = p;
    this.config.touchRecent(p.root, p.name);
    p.watch((paths) => this.emit("fs.changed", { paths }));
    this.emit("project.changed", p.info());
    // Each project gets its own R session rooted at the project folder.
    if (this.session.state.state !== "stopped") {
      void this.startSession(p.settings.rHome, true).catch((err) => console.warn("[session]", err.message));
    }
    return p;
  }

  private async isComplete(code: string): Promise<"complete" | "incomplete" | "invalid" | "unknown"> {
    const client = this.session.jupyter;
    if (!client || this.session.state.state !== "idle") return "unknown";
    try {
      const { reply } = client.request("shell", "is_complete_request", { code }, 1500);
      const r = await reply;
      return r.content.status ?? "unknown";
    } catch {
      return "unknown";
    }
  }

  private buildHandlers(): { [M in MethodName]: Handler<M> } {
    const h: { [M in MethodName]: Handler<M> } = {
      "app.info": () => ({
        version: APP_VERSION,
        shell: this.opts.shell,
        platform: `${process.platform}-${process.arch}`,
        arkPath: findArk(),
        arkVersion: ARK_VERSION,
        homeDir: homedir(),
      }),
      "app.diagnostics": async () => {
        const rs = await this.rInstallations();
        const ark = findArk();
        const quarto = this.quarto.find(this.project?.settings?.quartoPath);
        const git = Bun.which("git");
        return {
          checks: [
            { name: "R", ok: rs.length > 0, detail: rs.map((r) => `${r.version} (${r.source}) ${r.home}`).join("\n") || "not found" },
            { name: "Ark kernel", ok: !!ark, detail: ark ?? "not found" },
            { name: "Quarto", ok: !!quarto, detail: quarto ?? "not found" },
            { name: "Git", ok: !!git, detail: git ?? "not found (install Xcode Command Line Tools)" },
          ],
        };
      },

      "r.list": ({ refresh }) => this.rInstallations(refresh),
      "r.addManual": async ({ path }) => {
        const r = await probeManual(path);
        if (r) {
          this.config.update({ manualR: [...new Set([...this.config.data.manualR, r.binary])] });
          await this.rInstallations(true);
        }
        return r ?? null;
      },
      "r.setDefault": ({ home }) => {
        this.config.update({ defaultRHome: home });
      },

      "session.info": () => this.sessionInfo(),
      "session.start": ({ rHome }) => this.startSession(rHome),
      "session.restart": ({ rHome }) => this.startSession(rHome, true),
      "session.interrupt": () => this.session.interrupt(),
      "session.stop": async () => {
        this.lsp.stop();
        clearInterval(this.memTimer);
        await this.session.shutdown();
      },
      "session.libPaths": async () => (await this.session.evalText("cat(.libPaths(), sep = '\\n')")).trim().split("\n"),
      "data.columnValues": async ({ object, column, limit }) => parseColumnValues(await this.session.evalText(columnValuesCode(object, column, limit ?? 1000))),

      "console.execute": ({ code, origin, source }) => {
        const rec = this.session.execute(code, { origin: origin ?? "console", source });
        if ((origin ?? "console") === "console" && code.trim()) this.project?.pushConsoleHistory(code);
        return { executionId: rec.id };
      },
      "console.runCell": async ({ code, source }) => {
        const st = this.session.state.state;
        if (st === "stopped" || st === "exited") await this.startSession();
        const r = await collectExecution(this.session, this.comms, code, { origin: "editor", source });
        return { executionId: r.executionId, status: r.status, text: r.text, isError: r.isError, images: r.images };
      },
      "quarto.info": () => this.quarto.info(this.project?.settings?.quartoPath),
      "quarto.render": async ({ path, to }) => {
        const file = this.file(path);
        const rHome = this.session.state.rHome ?? this.project?.settings?.rHome ?? this.config.data.defaultRHome;
        return { renderId: this.quarto.render(file, { to, quarto: this.project?.settings?.quartoPath, rHome }) };
      },
      "quarto.stop": ({ renderId }) => this.quarto.stop(renderId),
      "preview.url": ({ path }) => this.preview.url(this.file(path)),
      "console.isComplete": ({ code }) => this.isComplete(code),
      "console.input": ({ value }) => this.session.inputReply(value),
      "console.history": () => this.project?.consoleHistory() ?? [],
      "console.saveHistory": async ({ path }) => {
        const items = this.project?.consoleHistory() ?? [];
        await Bun.write(this.file(path), items.join("\n") + "\n");
      },

      "history.list": ({ limit }) => {
        const persisted = this.project?.readHistory(limit ?? 500) ?? [];
        const byId = new Map(persisted.map((r) => [r.id, r]));
        for (const r of this.recentRuns) byId.set(r.id, r);
        return [...byId.values()].slice(-(limit ?? 500));
      },

      "project.open": async ({ path }) => (await this.openProject(path)).info(),
      "project.create": async ({ path }) => (await this.openProject(path, true)).info(),
      "project.close": () => {
        this.project?.unwatch();
        this.project = undefined;
        this.emit("project.changed", null);
      },
      "project.current": () => this.project?.info() ?? null,
      "project.recent": () => this.config.data.recentProjects.filter((p) => existsSync(p.path)),
      "project.updateSettings": ({ settings }) => {
        const info = this.requireProject().updateSettings(settings);
        this.emit("project.changed", info);
        return info;
      },
      "project.saveState": ({ state }) => this.project?.saveState(state),
      "project.loadState": () => this.project?.loadState() ?? null,

      "fs.list": ({ path }) => this.requireProject().list(path),
      "fs.browse": async ({ path, files }) => {
        // Folder/file picker for the browser shell: anywhere on disk.
        const { readdirSync } = await import("node:fs");
        const { dirname, resolve } = await import("node:path");
        const dir = resolve(path || homedir());
        const entries = readdirSync(dir, { withFileTypes: true })
          .filter((d) => (d.isDirectory() || (files && d.isFile())) && !d.name.startsWith("."))
          .map((d) => ({ name: d.name, path: join(dir, d.name), kind: d.isDirectory() ? ("dir" as const) : ("file" as const) }))
          .sort((a, b) => (a.kind === b.kind ? a.name.localeCompare(b.name) : a.kind === "dir" ? -1 : 1));
        return { path: dir, parent: dir === "/" ? null : dirname(dir), entries };
      },
      "fs.walk": () => listFiles(this.requireProject().root),
      "fs.read": ({ path }) => this.requireProject().read(path),
      "fs.write": ({ path, content, expectedMtimeMs, force }) =>
        this.requireProject().write(path, content, expectedMtimeMs, force),
      "fs.create": ({ path, kind }) => this.requireProject().create(path, kind),
      "fs.copyIn": async ({ from, to }) => {
        const { copyFileSync, mkdirSync } = await import("node:fs");
        const { dirname } = await import("node:path");
        const dest = this.requireProject().resolve(to);
        mkdirSync(dirname(dest), { recursive: true });
        copyFileSync(from, dest);
      },
      "fs.rename": ({ from, to }) => this.requireProject().rename(from, to),
      "fs.trash": ({ path }) => this.requireProject().trash(path),

      "search.text": (p) => searchText(this.requireProject().root, p),
      "search.replace": ({ paths, ...o }) => replaceInFiles(paths.map((x) => this.file(x)), o),

      "backup.write": ({ path, content }) => this.requireProject().writeBackup(path, content),
      "backup.list": () => this.project?.listBackups() ?? [],
      "backup.read": ({ path }) => this.requireProject().readBackup(path),
      "backup.discard": ({ path }) => this.requireProject().discardBackup(path),

      "terminal.create": ({ cols, rows }) => ({
        id: this.terminals.create(this.project?.root ?? homedir(), cols, rows),
      }),
      "terminal.write": ({ id, data }) => this.terminals.write(id, data),
      "terminal.resize": ({ id, cols, rows }) => this.terminals.resize(id, cols, rows),
      "terminal.kill": ({ id }) => this.terminals.kill(id),

      "lsp.request": ({ method, params }) => this.lsp.request(method, params),
      "lsp.notify": ({ method, params }) => {
        if (this.lsp.running) this.lsp.notify(method, params);
      },
      "lsp.status": () => ({ running: this.lsp.running }),

      "assistant.status": ({ refresh }) => this.assistant.status(refresh),
      "assistant.setKey": ({ provider, key }) => this.assistant.setKey(provider, key),
      "assistant.setOptions": (o) => this.assistant.setOptions(o),
      "assistant.login": ({ provider }) => this.assistant.login(provider),
      "assistant.cancelLogin": ({ provider }) => this.assistant.cancelLogin(provider),
      "assistant.logout": ({ provider }) => this.assistant.logout(provider),
      "assistant.list": () => this.assistant.list(),
      "assistant.load": ({ id }) => this.assistant.load(id),
      "assistant.new": () => this.assistant.create(),
      "assistant.delete": ({ id }) => this.assistant.delete(id),
      "assistant.send": ({ conversationId, text, model, context }) => {
        // The reply runs in the background; progress arrives as assistant.* events.
        this.assistant.send(conversationId, text, model, context);
      },
      "assistant.stop": ({ conversationId }) => this.assistant.stop(conversationId),
      "assistant.approve": ({ conversationId, itemId, approve, always, scope }) => this.assistant.approve(conversationId, itemId, approve, always, scope),
      "comm.list": () => this.comms.list(),
      "comm.rpc": ({ commId, method, params }) => this.comms.rpc(commId, method, params),
      "comm.close": ({ commId }) => this.comms.close(commId),
      "frontend.reply": ({ id, result, error }) => {
        const w = this.frontendWaiters.get(id);
        this.frontendWaiters.delete(id);
        w?.(result, error);
      },
      "fs.writeBase64": async ({ path, data }) => {
        await Bun.write(this.file(path), Buffer.from(data, "base64"));
      },
      "plot.save": (p) => savePlot(this.comms, p),
      "plot.render": async ({ commId, format, widthIn, heightIn, dpi }) =>
        (await this.comms.rpc(commId, "render", renderParams(format, widthIn, heightIn, dpi))) as { data: string; mime_type: string },
      "dialog.pickFolder": ({ title, startingFolder }) => (this.opts.pickFolder ? this.opts.pickFolder(title, startingFolder) : null),
      "dialog.pickFile": ({ title, extensions, startingFolder }) => (this.opts.pickFile ? this.opts.pickFile(title, extensions, startingFolder) : null),

      "git.status": () => this.git.status(),
      "git.init": () => this.git.init(),
      "git.diff": async ({ path, origPath, mode, hash }) => {
        const { existsSync, readFileSync } = await import("node:fs");
        const g = this.git;
        if (mode === "working") return { original: await g.show("", path), modified: existsSync(path) ? readFileSync(path, "utf8") : "" };
        if (mode === "staged") return { original: await g.show("HEAD", origPath ?? path), modified: await g.show("", path) };
        return { original: await g.show(`${hash}^`, origPath ?? path), modified: await g.show(hash!, path) };
      },
      "git.stage": ({ paths }) => this.git.stage(paths),
      "git.unstage": async ({ paths }) => this.git.unstage(paths, !!(await this.git.status()).hasCommits),
      "git.discard": async ({ paths, untracked }) => {
        if (paths.length) await this.git.discard(paths);
        for (const p of untracked ?? []) await this.requireProject().trash(p);
      },
      "git.commit": async ({ message, amend, all }) => ({ summary: await this.git.commit(message, { amend, all }) }),
      "git.branches": () => this.git.branches(),
      "git.checkout": ({ branch, create }) => this.git.checkout(branch, { create }),
      "git.pull": async () => ({ output: await this.git.pull() }),
      "git.push": async () => ({ output: await this.git.push() }),
      "git.fetch": () => this.git.fetch(),
      "git.log": ({ limit, path }) => this.git.log(limit, path),
      "git.commitFiles": ({ hash }) => this.git.commitFiles(hash),
      "git.addRemote": ({ name, url }) => this.git.addRemote(name, url),
      "git.ignore": async ({ pattern }) => {
        const { appendFileSync, existsSync, readFileSync } = await import("node:fs");
        const root = (await this.git.root()) ?? this.requireProject().root;
        const file = join(root, ".gitignore");
        const cur = existsSync(file) ? readFileSync(file, "utf8") : "";
        if (cur.split("\n").some((l) => l.trim() === pattern)) return;
        appendFileSync(file, `${cur && !cur.endsWith("\n") ? "\n" : ""}${pattern}\n`);
      },

      "packages.list": async () => {
        const list = await listPackages(await this.currentRHome(), this.project?.root);
        // What the session has loaded, if it is free to answer quickly.
        if (this.session.state.state === "idle") {
          try {
            const out = await this.session.evalText(`cat(sub("^package:", "", grep("^package:", search(), value = TRUE)), sep = "\\n"); cat("\\n--\\n"); cat(loadedNamespaces(), sep = "\\n")`, 3000);
            const [att = "", ld = ""] = out.split("\n--\n");
            return { ...list, attached: att.split("\n").filter(Boolean), loaded: ld.split("\n").filter(Boolean) };
          } catch {}
        }
        return list;
      },
      "packages.outdated": async () => outdatedPackages(await this.currentRHome(), this.project?.root),
      "packages.searchCran": async ({ query, limit }) => searchCran(await this.currentRHome(), query, limit),

      "format.document": ({ path, text }) => formatDocument(path, text),
      "format.status": async () => ({ air: await airVersion() }),
      "format.installAir": async () => {
        await installAir();
        return { air: await airVersion() };
      },
      "shell.openExternal": ({ path }) => this.openExternal(path),

      "analysis.modules": () =>
        this.analyses.loadedModules().map(({ dir: _d, entrypoints: _e, rSource: _r, ...m }) => m),
      "analysis.prepare": ({ moduleId }) => this.analyses.prepare(moduleId, true),
      "analysis.datasets": () => this.analyses.datasets(),
      "analysis.levels": (p) => this.analyses.levels(p.dataset, p.column),
      "analysis.list": () => this.analyses.list(),
      "analysis.get": ({ id }) => this.analyses.get(id),
      "analysis.create": (p) => this.analyses.create(p),
      "analysis.update": (p) => this.analyses.update(p),
      "analysis.clearGuide": (p) => this.analyses.setGuide(p.id, null),
      "analysis.run": ({ id }) => this.analyses.run(id),
      "analysis.cancel": ({ id }) => this.analyses.cancel(id),
      "analysis.delete": ({ id }) => this.analyses.delete(id),
      "analysis.code": ({ id }) => this.analyses.code(id),
      "analysis.showPlot": ({ id, plotId }) => this.analyses.showPlot(id, plotId),
      "figures.convert": ({ code, options }) => this.figures.convert(code, options),
      "figures.journal": ({ code, options }) => this.figures.journal(code, options),
      "figures.export": (p) => this.figures.export(p),
    };
    return h;
  }
}

export type { HostMethods };
