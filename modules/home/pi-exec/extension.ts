import { closeSync, mkdirSync, mkdtempSync, openSync, readFileSync, renameSync, writeFileSync, writeSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { Type } from "@earendil-works/pi-ai";
import { createLocalBashOperations, type ExtensionAPI, type ExtensionContext } from "@earendil-works/pi-coding-agent";

type JobState = "running" | "completed" | "failed" | "timed_out" | "cancelled" | "lost";

type DeliveryState =
  | { status: "none" }
  | { status: "pending"; error?: string }
  | { status: "sent"; batchId: string }
  | { status: "observed" };

type PersistedJob = {
  id: string;
  owner: string;
  command: string;
  path: string;
  state: JobState;
  startedAt: number;
  endedAt?: number;
  bytes: number;
  logged: number;
  delivered: boolean;
};

type PersistedSession = {
  sequence: number;
  jobs: PersistedJob[];
};

type Job = {
  id: string;
  owner: string;
  command: string;
  path: string;
  controller: AbortController;
  state: JobState;
  result: string;
  background: boolean;
  done: Promise<void>;
  startedAt: number;
  endedAt?: number;
  bytes: number;
  logged: number;
  delivery: DeliveryState;
};

type RuntimeHooks = {
  onJobFinished: (job: Job) => void;
};

type CarriedState = {
  jobs: Map<string, Job>;
  sequence: number;
  paused: boolean;
  hooks: RuntimeHooks;
  unconfirmedRecoveryIds: Set<string>;
};

const CARRIED_KEY = Symbol.for("pi-exec.carried.v1");
const MAX_OUTPUT_BYTES = 4096;
const MAX_OUTPUT_LINES = 80;
const MAX_HEAD_CAPTURE = 2048;
const MAX_LOG_BYTES = 64 * 1024 * 1024;
const MAX_COMPLETION_BYTES = 8192;

const DEFAULT_YIELD_MS = (() => {
  const n = Number(process.env.PI_EXEC_YIELD_MS);
  return Number.isFinite(n) && n > 0 ? n : 30_000;
})();

const getCarriedMap = (): Map<string, CarriedState> => {
  const root = globalThis as Record<symbol, Map<string, CarriedState> | undefined>;
  if (!root[CARRIED_KEY]) root[CARRIED_KEY] = new Map<string, CarriedState>();
  return root[CARRIED_KEY];
};

const resolveStateDir = (): string =>
  process.env.PI_EXEC_STATE_DIR ||
  (process.env.PI_CODING_AGENT_DIR
    ? join(process.env.PI_CODING_AGENT_DIR, "exec-state")
    : join(process.env.XDG_STATE_HOME || join(homedir(), ".local", "state"), "pi-exec"));

const decodeUtf8Head = (buf: Buffer): string => {
  if (!buf.length) return "";
  let i = buf.length - 1;
  while (i > 0 && (buf[i] & 0xc0) === 0x80) i--;
  const lead = buf[i];
  const expected =
    lead < 0x80 ? 1 : (lead & 0xe0) === 0xc0 ? 2 : (lead & 0xf0) === 0xe0 ? 3 : (lead & 0xf8) === 0xf0 ? 4 : 1;
  return buf.subarray(0, i + expected <= buf.length ? buf.length : i).toString("utf8");
};

const decodeUtf8Tail = (buf: Buffer): string => {
  let start = 0;
  while (start < buf.length && (buf[start] & 0xc0) === 0x80) start++;
  return buf.subarray(start).toString("utf8");
};

const sliceUtf8Head = (value: string, maxBytes: number): string => {
  if (maxBytes <= 0) return "";
  const buf = Buffer.from(value, "utf8");
  if (buf.length <= maxBytes) return value;
  let end = maxBytes;
  while (end > 0 && (buf[end] & 0xc0) === 0x80) end--;
  return buf.subarray(0, end).toString("utf8");
};

const sliceUtf8Tail = (value: string, maxBytes: number): string => {
  if (maxBytes <= 0) return "";
  const buf = Buffer.from(value, "utf8");
  if (buf.length <= maxBytes) return value;
  let start = buf.length - maxBytes;
  while (start < buf.length && (buf[start] & 0xc0) === 0x80) start++;
  return buf.subarray(start).toString("utf8");
};

const collapseCarriageReturns = (value: string): string => {
  const normalized = value.replace(/\r\n/g, "\n");
  if (!normalized.includes("\r")) return normalized;
  return normalized
    .split("\n")
    .map((line) => {
      if (!line.includes("\r")) return line;
      const parts = line.split("\r");
      for (let i = parts.length - 1; i >= 0; i--) {
        if (parts[i].length > 0) return parts[i];
      }
      return "";
    })
    .join("\n");
};

const takeHeadLines = (lines: string[], byteBudget: number, lineLimit: number): string[] => {
  const out: string[] = [];
  let used = 0;
  for (let i = 0; i < lines.length && out.length < lineLimit; i++) {
    const line = lines[i];
    const sep = out.length ? 1 : 0;
    const size = Buffer.byteLength(line, "utf8");
    if (used + sep + size <= byteBudget) {
      out.push(line);
      used += sep + size;
    } else {
      if (out.every((entry) => entry.length === 0)) {
        const room = byteBudget - used - sep;
        if (room > 0) out.push(sliceUtf8Head(line, room));
      }
      break;
    }
  }
  return out;
};

const takeTailLines = (lines: string[], startIndex: number, byteBudget: number, lineLimit: number): string[] => {
  const out: string[] = [];
  let used = 0;
  for (let i = lines.length - 1; i >= startIndex && out.length < lineLimit; i--) {
    const line = lines[i];
    const sep = out.length ? 1 : 0;
    const size = Buffer.byteLength(line, "utf8");
    if (used + sep + size <= byteBudget) {
      out.unshift(line);
      used += sep + size;
    } else {
      if (out.every((entry) => entry.length === 0)) {
        const room = byteBudget - used - sep;
        if (room > 0) out.unshift(sliceUtf8Tail(line, room));
      }
      break;
    }
  }
  return out;
};

const bounded = (value: string, bytes = MAX_OUTPUT_BYTES, maxLines = MAX_OUTPUT_LINES): string => {
  if (bytes <= 0 || maxLines <= 0) return "";
  const clean = collapseCarriageReturns(value);
  const lines = clean.split("\n");
  if (Buffer.byteLength(clean, "utf8") <= bytes && lines.length <= maxLines) return clean;
  const marker = "\n[... omitted ...]\n";
  const markerBytes = Buffer.byteLength(marker, "utf8");
  if (bytes < markerBytes + 24 || maxLines < 3) {
    return sliceUtf8Tail(clean, bytes).split("\n").slice(-maxLines).join("\n");
  }
  const availBytes = bytes - markerBytes;
  const headBudget = Math.floor(availBytes / 3);
  const tailBudget = availBytes - headBudget;
  const availLines = maxLines - 1;
  const headLineLimit = Math.max(1, Math.floor(availLines / 3));
  const tailLineLimit = Math.max(1, availLines - headLineLimit);
  const headLines = takeHeadLines(lines, headBudget, headLineLimit);
  const tailLines = takeTailLines(lines, headLines.length, tailBudget, tailLineLimit);
  if (!headLines.length) return sliceUtf8Tail(clean, bytes).split("\n").slice(-maxLines).join("\n");
  if (!tailLines.length) return sliceUtf8Head(clean, bytes).split("\n").slice(0, maxLines).join("\n");
  return `${headLines.join("\n")}${marker}${tailLines.join("\n")}`;
};

const boundedCaptured = (
  head: Buffer,
  tail: Buffer,
  total: number,
  bytes = MAX_OUTPUT_BYTES,
  maxLines = MAX_OUTPUT_LINES,
): string => {
  if (total <= tail.length) return bounded(decodeUtf8Tail(tail), bytes, maxLines);
  if (total <= head.length + tail.length) {
    return bounded(Buffer.concat([head.subarray(0, total - tail.length), tail]).toString("utf8"), bytes, maxLines);
  }
  if (bytes <= 0 || maxLines <= 0) return "";
  const cleanHead = collapseCarriageReturns(decodeUtf8Head(head));
  const cleanTail = collapseCarriageReturns(decodeUtf8Tail(tail));
  const marker = `\n[... ${total - head.length - tail.length} bytes omitted ...]\n`;
  const markerBytes = Buffer.byteLength(marker, "utf8");
  if (bytes < markerBytes + 24 || maxLines < 3) {
    return sliceUtf8Tail(cleanTail, bytes).split("\n").slice(-maxLines).join("\n");
  }
  const availBytes = bytes - markerBytes;
  const headBudget = Math.floor(availBytes / 3);
  const tailBudget = availBytes - headBudget;
  const availLines = maxLines - 1;
  const headLineLimit = Math.max(1, Math.floor(availLines / 3));
  const tailLineLimit = Math.max(1, availLines - headLineLimit);
  const headLines = takeHeadLines(cleanHead.split("\n"), headBudget, headLineLimit);
  const tailLines = takeTailLines(cleanTail.split("\n"), 0, tailBudget, tailLineLimit);
  if (!headLines.length) return sliceUtf8Tail(cleanTail, bytes).split("\n").slice(-maxLines).join("\n");
  if (!tailLines.length) return sliceUtf8Head(cleanHead, bytes).split("\n").slice(0, maxLines).join("\n");
  return `${headLines.join("\n")}${marker}${tailLines.join("\n")}`;
};

export default function (pi: ExtensionAPI) {
  let jobs = new Map<string, Job>();
  let unconfirmedRecoveryIds = new Set<string>();
  const foreground = new Map<string, (reason: "steer" | "yield") => void>();
  let owner = "";
  let shuttingDown = false;
  let runActive = false;
  let paused = false;
  let sequence = 0;
  let batchSequence = 0;
  let notificationTimer: ReturnType<typeof setTimeout> | undefined;

  const identity = (ctx: ExtensionContext) => ctx.sessionManager.getSessionId();
  const text = (value: string) => ({ content: [{ type: "text" as const, text: value }], details: {} });
  const nextBatchId = () => `exec-batch-${++batchSequence}`;
  const stateFile = (sessionOwner: string) =>
    join(resolveStateDir(), `${sessionOwner.replace(/[^a-zA-Z0-9._-]/g, "_")}.json`);

  const metadata = (job: Job) =>
    `Task ${job.id}: ${job.state}\nBytes: ${job.bytes}; logged: ${job.logged}\nOutput: ${job.path}${
      job.delivery.status === "pending" && job.delivery.error ? `\nDelivery failed: ${job.delivery.error}` : ""
    }`;

  const summary = (job: Job) => `${metadata(job)}\n${job.result}`;

  const pendingJobs = () =>
    [...jobs.values()].filter((job) => job.owner === owner && job.delivery.status === "pending");

  const hasSentBatch = () =>
    [...jobs.values()].some((job) => job.owner === owner && job.delivery.status === "sent");

  const clearTimer = () => {
    clearTimeout(notificationTimer);
    notificationTimer = undefined;
  };

  const persist = () => {
    if (!owner) return;
    try {
      const dir = resolveStateDir();
      mkdirSync(dir, { recursive: true, mode: 0o700 });
      const owned = [...jobs.values()].filter((job) => job.owner === owner);
      const running = owned.filter((job) => job.state === "running");
      const terminal = owned.filter((job) => job.state !== "running").slice(-100);
      const payload: PersistedSession = {
        sequence,
        jobs: [...running, ...terminal].map((job) => ({
          id: job.id,
          owner: job.owner,
          command: job.command,
          path: job.path,
          state: job.state,
          startedAt: job.startedAt,
          ...(job.endedAt !== undefined ? { endedAt: job.endedAt } : {}),
          bytes: job.bytes,
          logged: job.logged,
          delivered:
            job.state !== "running" &&
            !unconfirmedRecoveryIds.has(job.id) &&
            (job.delivery.status === "observed" || job.delivery.status === "none"),
        })),
      };
      const file = stateFile(owner);
      const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
      writeFileSync(tmp, JSON.stringify(payload), { mode: 0o600 });
      renameSync(tmp, file);
    } catch (error) {
      console.error(`pi-exec state persist failed: ${error}`);
    }
  };

  const loadPersisted = (sessionOwner: string): PersistedSession | undefined => {
    try {
      const raw = readFileSync(stateFile(sessionOwner), "utf8");
      const parsed = JSON.parse(raw) as Partial<PersistedSession>;
      if (typeof parsed.sequence !== "number" || !Array.isArray(parsed.jobs)) return undefined;
      return { sequence: parsed.sequence, jobs: parsed.jobs as PersistedJob[] };
    } catch {
      return undefined;
    }
  };

  const formatBatchContent = (batch: Job[]): string => {
    const metas = batch.map(metadata);
    const sepBytes = Math.max(0, batch.length - 1) * 2;
    const metaBytes = metas.reduce((sum, entry) => sum + Buffer.byteLength(entry, "utf8"), 0);
    if (metaBytes + sepBytes >= MAX_COMPLETION_BYTES) {
      const footer = "\n[... additional tasks omitted; call exec_status ...]";
      const limit = MAX_COMPLETION_BYTES - Buffer.byteLength(footer, "utf8");
      const kept: string[] = [];
      let used = 0;
      for (const entry of metas) {
        const sep = kept.length ? 2 : 0;
        const size = Buffer.byteLength(entry, "utf8");
        if (used + sep + size > limit) break;
        kept.push(entry);
        used += sep + size;
      }
      const joined = kept.length ? `${kept.join("\n\n")}${footer}` : sliceUtf8Head(metas[0], MAX_COMPLETION_BYTES);
      return sliceUtf8Head(joined, MAX_COMPLETION_BYTES);
    }
    const remaining = MAX_COMPLETION_BYTES - metaBytes - sepBytes - batch.length;
    const perJobBudget = Math.min(MAX_OUTPUT_BYTES, Math.max(0, Math.floor(remaining / batch.length)));
    const shortenedNote = "\n[Shortened; read log for details.]";
    const noteBytes = Buffer.byteLength(shortenedNote, "utf8");
    const content = batch
      .map((job, index) => {
        const meta = metas[index];
        if (!job.result || perJobBudget <= 0) return meta;
        if (Buffer.byteLength(job.result, "utf8") <= perJobBudget && job.result.split("\n").length <= MAX_OUTPUT_LINES) {
          return `${meta}\n${job.result}`;
        }
        if (perJobBudget > noteBytes) {
          const body = bounded(job.result, perJobBudget - noteBytes, MAX_OUTPUT_LINES - 1);
          return `${meta}\n${body}${shortenedNote}`;
        }
        const body = bounded(job.result, perJobBudget, MAX_OUTPUT_LINES);
        return body ? `${meta}\n${body}` : meta;
      })
      .join("\n\n");
    return Buffer.byteLength(content, "utf8") <= MAX_COMPLETION_BYTES
      ? content
      : sliceUtf8Head(content, MAX_COMPLETION_BYTES);
  };

  const completion = (batch: Job[], batchId: string) => ({
    customType: "exec-completion",
    content: formatBatchContent(batch),
    display: false,
    details: {
      batchId,
      tasks: batch.map((job) => ({ taskId: job.id, state: job.state, outputPath: job.path })),
    },
  });

  const flushNotifications = (force = false) => {
    clearTimer();
    if (shuttingDown || paused || (!force && runActive) || hasSentBatch()) return;
    const batch = pendingJobs();
    if (!batch.length) return;
    const batchId = nextBatchId();
    for (const job of batch) job.delivery = { status: "sent", batchId };
    try {
      pi.sendMessage(completion(batch, batchId), { deliverAs: "steer", triggerTurn: true });
      persist();
    } catch (error) {
      const errorText = bounded(String(error), 256, 4);
      for (const job of batch) job.delivery = { status: "pending", error: errorText };
      persist();
      console.error(`exec completion delivery failed for ${batch.map((job) => job.id).join(", ")}: ${error}`);
    }
  };

  const scheduleNotification = () => {
    if (shuttingDown || paused || runActive || hasSentBatch()) return;
    if (!pendingJobs().length) return;
    notificationTimer ??= setTimeout(() => flushNotifications(false), 250);
  };

  const handleJobFinished = (job: Job) => {
    if (job.background && !shuttingDown && owner === job.owner) {
      job.delivery = { status: "pending" };
    }
    const completed = [...jobs.values()].filter((entry) => entry.state !== "running");
    for (const entry of completed.slice(0, -100)) jobs.delete(entry.id);
    persist();
    if (job.delivery.status === "pending") scheduleNotification();
  };

  let activeHooks: RuntimeHooks = { onJobFinished: handleJobFinished };

  const stopAll = async () => {
    shuttingDown = true;
    clearTimer();
    for (const yieldNow of foreground.values()) yieldNow("yield");
    foreground.clear();
    runActive = false;
    for (const job of jobs.values()) job.controller.abort();
    await Promise.all([...jobs.values()].map((job) => job.done));
    jobs.clear();
    unconfirmedRecoveryIds.clear();
  };

  pi.on("input", (event) => {
    if (event.streamingBehavior === "steer") {
      for (const yieldNow of foreground.values()) yieldNow("steer");
      foreground.clear();
    }
  });

  pi.on("session_start", async (_event, ctx) => {
    const newOwner = identity(ctx);
    const carriedMap = getCarriedMap();
    const carried = carriedMap.get(newOwner);
    if (carried) {
      carriedMap.delete(newOwner);
      jobs = carried.jobs;
      sequence = carried.sequence;
      paused = carried.paused;
      activeHooks = carried.hooks;
      unconfirmedRecoveryIds = carried.unconfirmedRecoveryIds;
      activeHooks.onJobFinished = handleJobFinished;
      owner = newOwner;
      shuttingDown = false;
      runActive = false;
      persist();
      scheduleNotification();
      return;
    }

    await stopAll();
    owner = newOwner;
    shuttingDown = false;
    paused = false;
    runActive = false;
    sequence = 0;
    activeHooks = { onJobFinished: handleJobFinished };

    const persisted = loadPersisted(owner);
    if (!persisted) return;
    sequence = Math.max(sequence, persisted.sequence);
    const recovered: Job[] = [];
    for (const entry of persisted.jobs) {
      if (entry.owner !== owner) continue;
      const wasRunning = entry.state === "running";
      const needsReport = wasRunning || !entry.delivered;
      const job: Job = {
        id: entry.id,
        owner: entry.owner,
        command: entry.command,
        path: entry.path,
        controller: new AbortController(),
        state: wasRunning ? "lost" : entry.state,
        result: wasRunning
          ? "Previous Pi process exited or restarted before completion; check log or process table before rerunning."
          : "Completed in a previous Pi process before delivery; read log for details.",
        background: true,
        done: Promise.resolve(),
        startedAt: entry.startedAt,
        endedAt: wasRunning ? Date.now() : entry.endedAt,
        bytes: entry.bytes,
        logged: entry.logged,
        delivery: { status: "observed" },
      };
      jobs.set(job.id, job);
      if (needsReport) {
        recovered.push(job);
        unconfirmedRecoveryIds.add(job.id);
      }
    }
    if (recovered.length) {
      persist();
      pi.sendMessage(
        {
          customType: "exec-recovery",
          content: formatBatchContent(recovered),
          display: false,
          details: {
            tasks: recovered.map((job) => ({ taskId: job.id, state: job.state, outputPath: job.path })),
          },
        },
        { deliverAs: "nextTurn" },
      );
    }
  });

  pi.on("session_shutdown", async (event) => {
    if (event.reason === "reload" && owner) {
      clearTimer();
      foreground.clear();
      const carriedOwner = owner;
      activeHooks.onJobFinished = (job: Job) => {
        if (job.background && job.owner === carriedOwner) job.delivery = { status: "pending" };
      };
      getCarriedMap().set(carriedOwner, {
        jobs,
        sequence,
        paused,
        hooks: activeHooks,
        unconfirmedRecoveryIds,
      });
      return;
    }
    await stopAll();
  });

  pi.on("agent_start", () => {
    runActive = true;
    clearTimer();
  });

  pi.on("before_agent_start", (event) => {
    if (
      event.messageType === "user" ||
      (event.messageType === "custom" && event.message.customType !== "exec-completion")
    ) {
      paused = false;
      if (shuttingDown) return;
      const batch = pendingJobs();
      if (!batch.length) return;
      const batchId = nextBatchId();
      const msg = completion(batch, batchId);
      for (const job of batch) job.delivery = { status: "sent", batchId };
      persist();
      return { message: msg };
    }
  });

  pi.on("turn_end", (event) => {
    if (event.outcome === "error" || event.outcome === "aborted") {
      paused = true;
      clearTimer();
      return;
    }
    if (paused || shuttingDown) return;
    const batch = pendingJobs();
    if (!batch.length) return;
    const batchId = nextBatchId();
    const msg = completion(batch, batchId);
    for (const job of batch) job.delivery = { status: "observed" };
    persist();
    return { entries: [{ type: "custom_message" as const, ...msg }], continue: true };
  });

  pi.on("message_end", (event) => {
    if (event.message.role !== "custom") return;
    if (event.message.customType === "exec-completion") {
      const batchId = (event.message.details as { batchId?: string } | undefined)?.batchId;
      if (!batchId) return;
      let changed = false;
      for (const job of jobs.values()) {
        if (job.owner === owner && job.delivery.status === "sent" && job.delivery.batchId === batchId) {
          job.delivery = { status: "observed" };
          changed = true;
        }
      }
      if (changed) persist();
      if (!runActive && !paused && !shuttingDown) scheduleNotification();
    } else if (event.message.customType === "exec-recovery") {
      const tasks = (event.message.details as { tasks?: Array<{ taskId?: string }> } | undefined)?.tasks;
      if (!tasks?.length) return;
      let changed = false;
      for (const task of tasks) {
        if (task.taskId && unconfirmedRecoveryIds.delete(task.taskId)) changed = true;
      }
      if (changed) persist();
    }
  });

  pi.on("agent_settled", (event) => {
    runActive = false;
    if (event.aborted) paused = true;
    let rearmed = false;
    for (const job of jobs.values()) {
      if (job.owner === owner && job.delivery.status === "sent") {
        job.delivery = { status: "pending" };
        rearmed = true;
      }
    }
    if (rearmed) persist();
    scheduleNotification();
  });

  pi.on("agent_end", async (event, ctx) => {
    const last = event.messages.at(-1);
    if (last?.role === "assistant" && ["error", "aborted"].includes(last.stopReason)) {
      paused = true;
      clearTimer();
      return;
    }
    if (ctx.mode !== "print" && ctx.mode !== "json") return;
    const sessionId = identity(ctx);
    await Promise.all(
      [...jobs.values()]
        .filter((job) => job.owner === sessionId && job.state === "running")
        .map((job) => job.done),
    );
    let rearmed = false;
    for (const job of jobs.values()) {
      if (job.owner === owner && job.delivery.status === "sent") {
        job.delivery = { status: "pending" };
        rearmed = true;
      }
    }
    if (rearmed) persist();
    clearTimer();
    flushNotifications(true);
  });

  const yieldSeconds = Math.round(DEFAULT_YIELD_MS / 1000);

  pi.registerTool({
    name: "bash",
    label: "bash",
    promptSnippet: "Execute bash with automatic background yield and completion notifications",
    description: `Execute bash. Returns output if done within ${yieldSeconds} seconds; otherwise automatically moves to background, returns a task ID, and delivers completion (or yields immediately if the user steers mid-command). background:true returns immediately. timeout is an optional hard limit in seconds with no default limit, NOT a yield interval. Omit timeout for long builds unless a deadline is intended. Output is shaped with carriage-return collapsing and a 4 KiB/80-line head+tail cap; read the log for details (64 MiB log limit). Completions are delivered at turn boundaries during a run or coalesced as a steer turn when idle.`,
    promptGuidelines: [
      "After bash returns a running task, do independent work or end the turn with no tool calls. Completion wakes you automatically; do not poll or sleep merely to wait. Use exec_status only for a requested progress update or troubleshooting; exec_cancel stops a task.",
    ],
    parameters: Type.Object({
      command: Type.String(),
      timeout: Type.Optional(Type.Number()),
      background: Type.Optional(Type.Boolean()),
    }),
    async execute(_id, args, signal, onUpdate, ctx) {
      if (shuttingDown || identity(ctx) !== owner) throw new Error("Session changed; retry in the active session");
      if (signal?.aborted) throw new Error("Command aborted");
      const directory = mkdtempSync(join(tmpdir(), "pi-exec-"));
      const path = join(directory, "output.log");
      const fd = openSync(path, "wx", 0o600);
      const sessionHooks = activeHooks;
      const job: Job = {
        id: `exec-${++sequence}`,
        owner,
        command: args.command,
        path,
        controller: new AbortController(),
        state: "running",
        result: "",
        background: false,
        done: Promise.resolve(),
        startedAt: Date.now(),
        bytes: 0,
        logged: 0,
        delivery: { status: "none" },
      };
      jobs.set(job.id, job);
      persist();

      const abort = () => job.controller.abort();
      signal?.addEventListener("abort", abort, { once: true });
      const operations = createLocalBashOperations();
      const env: NodeJS.ProcessEnv = { ...process.env };
      delete env.PI_SESSION_ID;
      delete env.PI_SESSION_FILE;
      delete env.PI_PROVIDER;
      delete env.PI_MODEL;
      delete env.PI_REASONING_LEVEL;
      env.PI_SESSION_ID = owner;
      const sessionFile = ctx.sessionManager.getSessionFile();
      if (sessionFile) env.PI_SESSION_FILE = sessionFile;
      if (ctx.model) {
        env.PI_PROVIDER = ctx.model.provider;
        env.PI_MODEL = ctx.model.id;
      }
      let logged = 0;
      let total = 0;
      let head = Buffer.alloc(0);
      let tail = Buffer.alloc(0);
      let logError = "";
      let lastUpdate = 0;

      job.done = (async () => {
        let statusLine = "";
        try {
          const result = await operations.exec(args.command, ctx.cwd, {
            signal: job.controller.signal,
            timeout: args.timeout,
            env,
            onData(data) {
              total += data.length;
              job.bytes = total;
              if (head.length < MAX_HEAD_CAPTURE) {
                head = Buffer.concat([head, data.subarray(0, MAX_HEAD_CAPTURE - head.length)]);
              }
              tail = Buffer.concat([tail, data.subarray(-MAX_OUTPUT_BYTES)]).subarray(-MAX_OUTPUT_BYTES);
              const remaining = data.subarray(0, Math.max(0, MAX_LOG_BYTES - logged));
              try {
                let offset = 0;
                while (offset < remaining.length) offset += writeSync(fd, remaining, offset);
                logged += remaining.length;
                job.logged = logged;
              } catch (error) {
                logError = String(error);
                job.controller.abort();
              }
              if (!job.background && Date.now() - lastUpdate > 250) {
                lastUpdate = Date.now();
                onUpdate?.(text(boundedCaptured(head, tail, total)));
              }
            },
          });
          job.state = result.exitCode === 0 ? "completed" : "failed";
          if (result.exitCode !== 0) statusLine = `Command exited with code ${result.exitCode ?? "unknown"}`;
        } catch (error) {
          const message = error instanceof Error ? error.message : String(error);
          job.state = message.startsWith("timeout:")
            ? "timed_out"
            : job.controller.signal.aborted
              ? "cancelled"
              : "failed";
          statusLine = message;
        } finally {
          job.endedAt = Date.now();
          try {
            closeSync(fd);
          } catch (error) {
            job.state = "failed";
            statusLine = statusLine ? `${statusLine}\nLog close failed: ${error}` : `Log close failed: ${error}`;
          }
          signal?.removeEventListener("abort", abort);
        }
        const notes: string[] = [];
        if (statusLine) notes.push(statusLine);
        if (total > MAX_OUTPUT_BYTES) notes.push("[Output shortened; read the log for details.]");
        if (total > logged) notes.push(`[Log truncated: saved first ${logged} of ${total} bytes; 64 MiB limit.]`);
        if (logError) {
          job.state = "failed";
          notes.push(`Log write failed: ${logError}`);
        }
        if (notes.length) {
          const suffix = notes.join("\n");
          const suffixBytes = Buffer.byteLength(suffix, "utf8") + 1;
          const body = boundedCaptured(
            head,
            tail,
            total,
            Math.max(0, MAX_OUTPUT_BYTES - suffixBytes),
            Math.max(1, MAX_OUTPUT_LINES - notes.length),
          );
          job.result = body ? `${body}\n${suffix}` : suffix;
        } else {
          job.result = boundedCaptured(head, tail, total);
        }
        sessionHooks.onJobFinished(job);
      })();

      let backgroundReason: "explicit" | "yield" | "steer" = "explicit";
      if (!args.background) {
        let timer: ReturnType<typeof setTimeout> | undefined;
        await Promise.race([
          job.done,
          new Promise<void>((resolve) => {
            const finish = (reason: "yield" | "steer") => {
              backgroundReason = reason;
              clearTimeout(timer);
              foreground.delete(job.id);
              resolve();
            };
            foreground.set(job.id, finish);
            timer = setTimeout(() => finish("yield"), DEFAULT_YIELD_MS);
          }),
        ]);
        clearTimeout(timer);
        foreground.delete(job.id);
      }

      if (job.state !== "running") {
        await job.done;
        if (job.state !== "completed") throw new Error(summary(job));
        return text(summary(job));
      }
      job.background = true;
      signal?.removeEventListener("abort", abort);
      const reasonText =
        backgroundReason === "explicit"
          ? "started in background"
          : backgroundReason === "steer"
            ? "moved to background after user steer"
            : `did not finish within ${yieldSeconds}s; automatically moved to background`;
      return text(
        `Task ${job.id}: running (${reasonText})\nOutput: ${path}\nCompletion will arrive automatically. Do independent work, or end this turn with no tool calls to wait.`,
      );
    },
  });

  pi.registerTool({
    name: "exec_status",
    label: "Exec status",
    description:
      "Inspect task state, byte counts and log path, without output. No waiting; completion is delivered automatically. Read the log only when details are needed.",
    parameters: Type.Object({ taskId: Type.Optional(Type.String()) }),
    async execute(_id, args) {
      const selected = [...jobs.values()].filter(
        (job) => job.owner === owner && (!args.taskId || job.id === args.taskId),
      );
      const visible = args.taskId ? selected : selected.slice(-20);
      let changed = false;
      for (const job of visible) {
        if (job.delivery.status === "pending") {
          job.delivery = { status: "observed" };
          changed = true;
        }
      }
      if (changed) persist();
      return text(
        (args.taskId ? "" : `${selected.length} tasks; showing latest ${visible.length}.\n`) +
          (visible.map(metadata).join("\n\n") || "No matching tasks"),
      );
    },
  });

  pi.registerTool({
    name: "exec_cancel",
    label: "Cancel exec",
    description: "Stop a task and its process tree; wait for cleanup. Completed output remains on disk.",
    parameters: Type.Object({ taskId: Type.String() }),
    async execute(_id, args) {
      const job = jobs.get(args.taskId);
      if (!job || job.owner !== owner) throw new Error("Unknown task");
      if (job.state !== "running") {
        if (job.delivery.status === "pending") {
          job.delivery = { status: "observed" };
          persist();
        }
        return text(summary(job));
      }
      job.controller.abort();
      await job.done;
      job.delivery = { status: "observed" };
      persist();
      return text(summary(job));
    },
  });
}
