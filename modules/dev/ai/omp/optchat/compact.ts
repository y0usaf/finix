import * as fs from "node:fs";
import * as path from "node:path";
import { getLegacyWatermarks, isLegacyCutoverComplete, syncIndex } from "./index.ts";
import {
	type Checkpoint,
	type Epoch,
	type Store,
	openContainedFile,
	parseEventRow,
	readCheckpoint,
	readLegacyViewExcerpt,
	redact,
	safeAppend,
	safeMkdir,
	when,
	writeCheckpoint,
} from "./store.ts";

const CHUNK_CHARS = 48_000;
const MIN_COMPACT_CHARS = 12_000;
const FORCE_MIN_CHARS = 2_000;
const MAX_STANDING_CHARS = 3_500;
const MAX_EPOCH_LABEL_CHARS = 80;
const MAX_EPOCH_SUMMARY_CHARS = 900;
const MAX_EPOCHS = 16;
const LOCK_STALE_MS = 5 * 60_000;
const BACKOFF_MS = [60_000, 300_000, 900_000];

const COMPACT_SYSTEM_PROMPT = [
	"You update a compact long-term memory checkpoint for an AI assistant.",
	"Given the previous Standing context and a chronological chunk of new conversation events, return ONLY a valid JSON object with exact shape:",
	'{"standing":"...","epoch":{"label":"short topic label","summary":"concise factual summary of this chunk"}}',
	"Rules:",
	"- Preserve durable user preferences, constraints, active projects, decisions, file paths, commit hashes, and unresolved tasks in standing.",
	"- Do NOT drop established facts from previous standing unless explicitly superseded in the new chunk.",
	"- Keep standing concise (under 3000 chars) and epoch.summary concise (under 800 chars).",
	"- Never include secrets, tokens, or markdown code fences around the JSON.",
].join("\n");

export interface CompactReply {
	provider?: string;
	model?: string;
	stopReason?: string;
	errorMessage?: string;
	content: { type: string; text?: string }[];
	usage?: {
		input?: number;
		cacheRead?: number;
		cacheWrite?: number;
		output?: number;
		cost?: { total?: number };
	};
}

export type CompleteFn = (
	model: unknown,
	input: {
		systemPrompt: string;
		messages: { role: "user"; content: { type: "text"; text: string }[]; timestamp: number }[];
	},
	options: { apiKey?: string; sessionId: string },
) => Promise<CompactReply>;

export interface CompactContext {
	model?: { provider?: string; id?: string };
	modelRegistry?: {
		getAvailable?: () => { provider: string; id: string }[] | Promise<{ provider: string; id: string }[]>;
		getAll?: () => { provider: string; id: string }[];
		getApiKey?: (model: unknown) => Promise<string | undefined>;
	};
}

interface BreakerState {
	failures: number;
	blockedUntil: number;
}

const inFlight = new Map<string, Promise<void>>();
const breakers = new Map<string, BreakerState>();

export function waitInFlight(store: Store, timeoutMs: number): Promise<void> {
	const p = inFlight.get(store.dbPath);
	if (!p) return Promise.resolve();
	return Promise.race([
		p.catch(() => {}),
		new Promise<void>((resolve) => setTimeout(resolve, Math.max(0, timeoutMs))),
	]);
}

function isPidAlive(pid: number): boolean {
	if (!Number.isInteger(pid) || pid <= 0) return false;
	try {
		process.kill(pid, 0);
		return true;
	} catch (err) {
		return (err as { code?: string } | null)?.code === "EPERM";
	}
}

function acquireLock(store: Store): boolean {
	if (!safeMkdir(store.cacheDir)) return false;
	for (let attempt = 0; attempt < 2; attempt++) {
		try {
			const fd = fs.openSync(store.lockPath, "wx", 0o600);
			try {
				fs.writeFileSync(fd, JSON.stringify({ pid: process.pid, ts: Date.now() }));
			} finally {
				fs.closeSync(fd);
			}
			return true;
		} catch (err) {
			if ((err as { code?: string } | null)?.code !== "EEXIST") return false;
			if (attempt === 1) return false;
			let stale = false;
			try {
				const raw = JSON.parse(fs.readFileSync(store.lockPath, "utf8")) as { pid?: number; ts?: number };
				const age = typeof raw.ts === "number" ? Date.now() - raw.ts : LOCK_STALE_MS + 1;
				if (age > LOCK_STALE_MS || (typeof raw.pid === "number" && !isPidAlive(raw.pid))) stale = true;
			} catch {
				try {
					const st = fs.statSync(store.lockPath);
					if (Date.now() - st.mtimeMs > LOCK_STALE_MS) stale = true;
				} catch {
					stale = true;
				}
			}
			if (!stale) return false;
			try {
				fs.unlinkSync(store.lockPath);
			} catch {}
		}
	}
	return false;
}

function releaseLock(store: Store): void {
	try {
		fs.unlinkSync(store.lockPath);
	} catch {}
}

export function ensureSeededCheckpoint(store: Store): Checkpoint | undefined {
	const existing = readCheckpoint(store);
	if (existing) return existing;
	syncIndex(store, 8);
	if (!isLegacyCutoverComplete(store)) return undefined;
	const standing = readLegacyViewExcerpt(store);
	const now = Date.now();
	const seed: Checkpoint = {
		v: 2,
		epoch: 0,
		throughTs: now,
		updatedAt: now,
		watermarkBySession: getLegacyWatermarks(store),
		...(standing ? { legacySeed: true } : {}),
		standing,
		epochs: [],
	};
	if (!readCheckpoint(store)) {
		const wrote = writeCheckpoint(store, seed);
		if (!wrote) return readCheckpoint(store);
	}
	return readCheckpoint(store);
}

interface CollectedChunk {
	text: string;
	chars: number;
	fromTs: number;
	toTs: number;
	nextWatermarks: Record<string, number>;
}

function listLogFiles(store: Store): string[] {
	let entries: fs.Dirent[];
	try {
		entries = fs.readdirSync(store.log, { withFileTypes: true });
	} catch {
		return [];
	}
	return entries
		.filter((e) => !e.isSymbolicLink() && e.isFile() && e.name.endsWith(".jsonl"))
		.map((e) => `log/${e.name}`)
		.sort();
}

function collectChunk(store: Store, watermarks: Record<string, number>, maxChars = CHUNK_CHARS): CollectedChunk {
	const nextWatermarks: Record<string, number> = { ...watermarks };
	const lines: string[] = [];
	let chars = 0;
	let fromTs = Number.POSITIVE_INFINITY;
	let toTs = 0;

	for (const relPath of listLogFiles(store)) {
		if (chars >= maxChars) break;
		const opened = openContainedFile(store.dir, relPath);
		if (!opened) continue;
		try {
			const startOffset = Math.max(0, watermarks[relPath] ?? 0);
			const effectiveStart = startOffset > opened.size ? 0 : startOffset;
			if (effectiveStart >= opened.size) continue;

			const toRead = Math.min(opened.size - effectiveStart, 512 * 1024);
			const buf = Buffer.allocUnsafe(toRead);
			let pos = 0;
			while (pos < toRead) {
				const n = fs.readSync(opened.fd, buf, pos, toRead - pos, effectiveStart + pos);
				if (n <= 0) break;
				pos += n;
			}
			const data = buf.subarray(0, pos);
			const lastNl = data.lastIndexOf(10);
			if (lastNl < 0) continue;

			const fallbackSession = path.basename(relPath, ".jsonl");
			let consumedBytes = 0;
			let lineStart = 0;
			while (lineStart <= lastNl) {
				const nl = data.indexOf(10, lineStart);
				if (nl < 0) break;
				const raw = data.subarray(lineStart, nl).toString("utf8");
				const lineEndByte = nl + 1;
				lineStart = lineEndByte;
				if (!raw) {
					consumedBytes = lineEndByte;
					continue;
				}
				const rec = parseEventRow(raw, fallbackSession);
				if (!rec) {
					consumedBytes = lineEndByte;
					continue;
				}
				const who = rec.name ? `${rec.role}[${rec.name}]` : rec.role;
				const tool = rec.tool ? `(${rec.tool})` : "";
				const body = redact(rec.text).slice(0, 2_000);
				const formatted = `[${when(rec.ts)}] ${who}${tool}: ${body}`;
				if (chars > 0 && chars + formatted.length + 1 > maxChars) break;
				lines.push(formatted);
				chars += formatted.length + 1;
				consumedBytes = lineEndByte;
				if (rec.ts > 0) {
					if (rec.ts < fromTs) fromTs = rec.ts;
					if (rec.ts > toTs) toTs = rec.ts;
				}
				if (chars >= maxChars) break;
			}
			if (consumedBytes > 0) {
				nextWatermarks[relPath] = effectiveStart + consumedBytes;
			}
		} finally {
			try {
				fs.closeSync(opened.fd);
			} catch {}
		}
	}

	const now = Date.now();
	return {
		text: lines.join("\n"),
		chars,
		fromTs: Number.isFinite(fromTs) ? fromTs : now,
		toTs: toTs > 0 ? toTs : now,
		nextWatermarks,
	};
}

async function resolveCompactionModel(
	ctx: CompactContext,
): Promise<{ model: unknown; apiKey?: string } | undefined> {
	const registry = ctx.modelRegistry;
	const hasApiKeyLookup = typeof registry?.getApiKey === "function";
	const fetchApiKey = async (model: unknown): Promise<string | undefined> => {
		if (!registry || typeof registry.getApiKey !== "function") return undefined;
		try {
			return await registry.getApiKey(model);
		} catch {
			return undefined;
		}
	};
	let pool: { provider: string; id: string }[] = [];
	if (typeof registry?.getAvailable === "function") {
		try {
			pool = (await registry.getAvailable()) ?? [];
		} catch {
			pool = [];
		}
	} else if (typeof registry?.getAll === "function") {
		try {
			pool = registry.getAll() ?? [];
		} catch {
			pool = [];
		}
	}

	const pickAuthenticated = async (
		candidates: { provider: string; id: string }[],
	): Promise<{ model: unknown; apiKey?: string } | undefined> => {
		for (const candidate of candidates) {
			if (!hasApiKeyLookup) return { model: candidate };
			const key = await fetchApiKey(candidate);
			if (key && key.trim().length > 0) return { model: candidate, apiKey: key };
		}
		return undefined;
	};

	const override = process.env.OPTCHAT_MODEL?.trim() || "vercel-ai-gateway/deepseek/deepseek-v4.1-flash-1017";
	if (override) {
		const slash = override.indexOf("/");
		const matchFn =
			slash > 0
				? (m: { provider: string; id: string }) =>
						m.provider === override.slice(0, slash) && m.id === override.slice(slash + 1)
				: (m: { provider: string; id: string }) => m.id === override;
		const fromPool = await pickAuthenticated(pool.filter(matchFn));
		if (fromPool) return fromPool;
		if (hasApiKeyLookup && typeof registry?.getAll === "function") {
			let allModels: { provider: string; id: string }[] = [];
			try {
				allModels = registry.getAll() ?? [];
			} catch {
				allModels = [];
			}
			const fromAll = await pickAuthenticated(allModels.filter(matchFn));
			if (fromAll) return fromAll;
		}
	}

	const preferred = ["gpt-6-luna", "gemini-2.5-flash", "claude-haiku-4-5", "gpt-4o-mini"];
	for (const needle of preferred) {
		const chosen = await pickAuthenticated(pool.filter((m) => m.id.includes(needle)));
		if (chosen) return chosen;
	}

	if (ctx.model) {
		const apiKey = hasApiKeyLookup ? await fetchApiKey(ctx.model) : undefined;
		return { model: ctx.model, apiKey };
	}
	return undefined;
}

async function defaultComplete(
	model: unknown,
	input: {
		systemPrompt: string;
		messages: { role: "user"; content: { type: "text"; text: string }[]; timestamp: number }[];
	},
	options: { apiKey?: string; sessionId: string },
): Promise<CompactReply> {
	const piAi = (await import("@oh-my-pi/pi-ai")) as unknown as {
		completeSimple: (
			model: unknown,
			context: { systemPrompt?: string[]; messages: typeof input.messages },
			options: { apiKey?: string; sessionId: string },
		) => Promise<CompactReply>;
	};
	return piAi.completeSimple(model, { ...input, systemPrompt: [input.systemPrompt] }, options);
}

function parseCompactionOutput(raw: string): { standing: string; label: string; summary: string } | undefined {
	let cleaned = raw.trim();
	if (cleaned.startsWith("```")) {
		cleaned = cleaned.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, "").trim();
	}
	const start = cleaned.indexOf("{");
	const end = cleaned.lastIndexOf("}");
	if (start < 0 || end <= start) return undefined;
	try {
		const parsed = JSON.parse(cleaned.slice(start, end + 1)) as {
			standing?: unknown;
			epoch?: { label?: unknown; summary?: unknown };
		};
		if (typeof parsed.standing !== "string") return undefined;
		const label = typeof parsed.epoch?.label === "string" ? parsed.epoch.label.trim() : "update";
		const summary = typeof parsed.epoch?.summary === "string" ? parsed.epoch.summary.trim() : "";
		if (!summary) return undefined;
		return {
			standing: redact(parsed.standing.trim()),
			label: redact(label).slice(0, MAX_EPOCH_LABEL_CHARS),
			summary: redact(summary).slice(0, MAX_EPOCH_SUMMARY_CHARS),
		};
	} catch {
		return undefined;
	}
}

function capEpochs(epochs: Epoch[]): Epoch[] {
	const out = [...epochs];
	while (out.length > MAX_EPOCHS && out.length >= 2) {
		const a = out.shift()!;
		const b = out.shift()!;
		const mergedSummary = `${a.summary} | ${b.summary}`.slice(0, MAX_EPOCH_SUMMARY_CHARS);
		const mergedLabel = `${a.label} + ${b.label}`.slice(0, MAX_EPOCH_LABEL_CHARS);
		out.unshift({
			id: b.id,
			fromTs: Math.min(a.fromTs, b.fromTs),
			toTs: Math.max(a.toTs, b.toTs),
			label: mergedLabel,
			summary: mergedSummary,
		});
	}
	return out;
}

function recordSpend(store: Store, epochId: number, reply: CompactReply): void {
	const usage = reply.usage;
	if (!usage) return;
	const row = {
		time: Date.now(),
		model: `${reply.provider ?? "unknown"}/${reply.model ?? "unknown"}`,
		line: `E${epochId}`,
		input: usage.input ?? 0,
		cacheRead: usage.cacheRead ?? 0,
		cacheWrite: usage.cacheWrite ?? 0,
		output: usage.output ?? 0,
		cost: usage.cost?.total ?? 0,
		stop: reply.stopReason ?? "stop",
	};
	safeAppend(store.spend, `${JSON.stringify(row)}\n`);
}

export interface CompactOptions {
	force?: boolean;
	minChars?: number;
	maxChars?: number;
	complete?: CompleteFn;
}

export function triggerBackgroundCompaction(store: Store, ctx: CompactContext, options: CompactOptions = {}): Promise<void> {
	const existing = inFlight.get(store.dbPath);
	if (existing) return existing;
	const state = breakers.get(store.dbPath);
	if (state && Date.now() < state.blockedUntil) return Promise.resolve();

	const task = (async () => {
		if (!acquireLock(store)) return;
		try {
			const checkpoint = ensureSeededCheckpoint(store);
			if (!checkpoint) return;
			const minThreshold = options.minChars ?? (options.force ? FORCE_MIN_CHARS : MIN_COMPACT_CHARS);
			const chunk = collectChunk(store, checkpoint.watermarkBySession, options.maxChars ?? CHUNK_CHARS);
			if (chunk.chars < minThreshold) return;

			const resolved = await resolveCompactionModel(ctx);
			if (!resolved && !options.complete) return;
			const model = resolved?.model;
			const apiKey = resolved?.apiKey;

			const userText = [
				"<previous_standing>",
				checkpoint.standing || "(empty)",
				"</previous_standing>",
				"<new_events>",
				chunk.text,
				"</new_events>",
			].join("\n");

			const fn = options.complete ?? defaultComplete;
			const reply = await fn(
				model,
				{
					systemPrompt: COMPACT_SYSTEM_PROMPT,
					messages: [{ role: "user", content: [{ type: "text", text: userText }], timestamp: Date.now() }],
				},
				{ apiKey, sessionId: "optchat-compact" },
			);

			const nextEpochId = checkpoint.epoch + 1;
			recordSpend(store, nextEpochId, reply);

			if (reply.stopReason === "error" || reply.stopReason === "aborted") {
				throw new Error(reply.errorMessage ?? reply.stopReason);
			}
			const rawText = reply.content
				.map((b) => (b.type === "text" ? (b.text ?? "") : ""))
				.join("")
				.trim();
			const parsed = parseCompactionOutput(rawText);
			if (!parsed) throw new Error("invalid compaction JSON");

			let standing = parsed.standing;
			if (!standing && checkpoint.standing) {
				standing = checkpoint.standing;
			} else if (!checkpoint.legacySeed && checkpoint.standing.length >= 200 && standing.length < checkpoint.standing.length * 0.5) {
				standing = checkpoint.standing;
			}
			standing = standing.slice(0, MAX_STANDING_CHARS);

			const nextEpochs = capEpochs([
				...checkpoint.epochs,
				{
					id: nextEpochId,
					fromTs: chunk.fromTs,
					toTs: chunk.toTs,
					label: parsed.label,
					summary: parsed.summary,
				},
			]);

			const nextCheckpoint: Checkpoint = {
				v: 2,
				epoch: nextEpochId,
				throughTs: Math.max(checkpoint.throughTs, chunk.toTs),
				updatedAt: Date.now(),
				watermarkBySession: chunk.nextWatermarks,
				standing,
				epochs: nextEpochs,
			};

			const wrote = writeCheckpoint(store, nextCheckpoint, checkpoint.updatedAt);
			if (!wrote) {
				const latest = readCheckpoint(store);
				if (latest && latest.updatedAt !== checkpoint.updatedAt) {
					breakers.delete(store.dbPath);
					return;
				}
				throw new Error("failed to persist compaction checkpoint");
			}
			breakers.delete(store.dbPath);
		} catch (err) {
			const prev = breakers.get(store.dbPath) ?? { failures: 0, blockedUntil: 0 };
			const failures = prev.failures + 1;
			const delay = failures >= 3 ? BACKOFF_MS[Math.min(failures - 3, BACKOFF_MS.length - 1)]! : 0;
			breakers.set(store.dbPath, { failures, blockedUntil: delay ? Date.now() + delay : 0 });
			const msg = err instanceof Error ? err.message : String(err);
			process.stderr.write(`optchat: background compaction failed (${failures}): ${msg}\n`);
		} finally {
			releaseLock(store);
		}
	})().finally(() => {
		inFlight.delete(store.dbPath);
	});

	inFlight.set(store.dbPath, task);
	return task;
}
