import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const ext = process.argv[2];
if (!ext) throw new Error("usage: bun optchat.e2e.ts <ext-dir>");

const root = fs.mkdtempSync(path.join(os.tmpdir(), "grepmem-e2e-"));
const cacheRoot = path.join(root, "cache");
process.env.OPTCHAT_CACHE_DIR = cacheRoot;

function want(ok: boolean, label: string, detail?: unknown): void {
	if (!ok) throw new Error(`FAIL: ${label}${detail !== undefined ? `\n${typeof detail === "string" ? detail : JSON.stringify(detail, null, 2)}` : ""}`);
}

want(!fs.existsSync(path.join(ext, "compact.ts")), "compact.ts has been removed");

const any: Record<string, unknown> = new Proxy(() => any, { get: () => () => any });

const storeMod = await import(path.join(ext, "store.ts"));
const indexMod = await import(path.join(ext, "index.ts"));
const extMod = await import(path.join(ext, "extension.ts"));
const optchat = extMod.default;
const CACHE_TTL_MS: number = extMod.CACHE_TTL_MS;

want(CACHE_TTL_MS === 5 * 60_000, "CACHE_TTL_MS constant is 5 minutes", CACHE_TTL_MS);

type Handler = (event: any, ctx: any) => Promise<any> | any;
type Tool = {
	name: string;
	loadMode?: string;
	execute: (id: string, params: Record<string, unknown>) => Promise<{ content: { type: string; text?: string; data?: string; mimeType?: string }[] }>;
};

function mountExt(env: Record<string, string | undefined>) {
	const saved: Record<string, string | undefined> = {};
	for (const [k, v] of Object.entries(env)) {
		saved[k] = process.env[k];
		if (v === undefined) delete process.env[k];
		else process.env[k] = v;
	}
	const tools: Record<string, Tool> = {};
	const handlers: Record<string, Handler[]> = {};
	const busHandlers: Record<string, ((data: any) => void)[]> = {};
	const customEntries: { type: string; customType: string; data: unknown }[] = [];
	optchat({
		zod: any,
		registerTool: (t: Tool) => {
			tools[t.name] = t;
		},
		on: (name: string, fn: Handler) => {
			(handlers[name] ??= []).push(fn);
		},
		events: {
			on: (name: string, fn: (data: any) => void) => {
				(busHandlers[name] ??= []).push(fn);
			},
		},
		appendEntry: (customType: string, data: unknown) => {
			customEntries.push({ type: "custom", customType, data });
		},
		getSessionName: () => "E2E Session",
	} as any);
	for (const [k, v] of Object.entries(saved)) {
		if (v === undefined) delete process.env[k];
		else process.env[k] = v;
	}
	const emit = async (name: string, event: any, ctx: any) => {
		let out: any;
		for (const fn of handlers[name] ?? []) out = await fn(event, ctx);
		return out;
	};
	return { tools, emit, handlers, busHandlers, customEntries };
}

function makeCtx(opts: {
	sessionId: string;
	sessionFile: string;
	mode?: string;
	kind?: string;
	provider?: string;
	modelId?: string;
	contextWindow?: number;
	maxTokens?: number;
	branch?: any[];
	parentSession?: string;
	modelRegistry?: unknown;
}) {
	let aborted = false;
	return {
		aborted: () => aborted,
		mode: opts.mode ?? "tui",
		agent: { kind: opts.kind ?? "main", name: "main" },
		model: {
			provider: opts.provider ?? "anthropic",
			id: opts.modelId ?? "claude-sonnet",
			contextWindow: opts.contextWindow ?? 200_000,
			maxTokens: opts.maxTokens ?? 16_000,
		},
		modelRegistry: opts.modelRegistry,
		getSystemPrompt: () => "system prompt",
		abort: () => {
			aborted = true;
		},
		sessionManager: {
			getSessionId: () => opts.sessionId,
			getSessionFile: () => opts.sessionFile,
			getBranch: () => opts.branch ?? [],
			getHeader: () => (opts.parentSession ? { parentSession: opts.parentSession } : undefined),
		},
	};
}

try {
	const botsDir = path.join(root, "bots");
	const lloydDir = path.join(botsDir, "Lloyd", "optchat");
	const wrenDir = path.join(botsDir, "Wren", "optchat");
	fs.mkdirSync(path.join(lloydDir, "main"), { recursive: true });
	fs.mkdirSync(path.join(lloydDir, "log"), { recursive: true });
	fs.mkdirSync(path.join(wrenDir, "log"), { recursive: true });

	const existingCheckpoint = JSON.stringify({ v: 2, epoch: 99, standing: "OLD_UNTOUCHED_CHECKPOINT", epochs: [] });
	const checkpointFile = path.join(lloydDir, "checkpoint.json");
	fs.writeFileSync(checkpointFile, existingCheckpoint);

	const secretToken = "sk-live-secret99887766554433221100";
	const bearerToken = "Bearer abcdefghijklmnop123456";
	const ageKey = "AGE-SECRET-KEY-1QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ";

	const legacyMainRows = [
		JSON.stringify({ i: 0, kind: "user", text: "Fix native/gfx_vk.c:3428 blur bug commit af06550", time: 1_700_000_001_000, name: "Lloyd", session: "s-leg", src: 0 }),
		JSON.stringify({ i: 1, kind: "talk", text: `Patched gfx_vk.c with ${secretToken} and ${bearerToken}`, time: 1_700_000_002_000, name: "Lloyd", session: "s-leg", src: 1 }),
		JSON.stringify({ i: 2, kind: "user", text: "Ship v2 ok", time: 1_700_000_003_000, name: "Lloyd", session: "s-leg", src: 2 }),
	];
	fs.writeFileSync(path.join(lloydDir, "main", "000000.jsonl"), `${legacyMainRows.join("\n")}\n{"torn":true,"incomplete":`);
	fs.writeFileSync(path.join(lloydDir, "view.json"), JSON.stringify({ messages: 3, levels: [], seen: { "s-leg": 3 }, built: true }));

	const legacyLogRows = [
		JSON.stringify({ kind: "user", text: "Fix native/gfx_vk.c:3428 blur bug commit af06550", time: 1_700_000_001_000, name: "Lloyd" }),
		JSON.stringify({ kind: "talk", text: `Patched gfx_vk.c with ${secretToken}`, time: 1_700_000_002_000, name: "Lloyd" }),
		JSON.stringify({ kind: "user", text: "Ship v2 ok", time: 1_700_000_003_000, name: "Lloyd" }),
		JSON.stringify({ kind: "user", text: "Post-cutover tail event about steam-frame-nixos 0.5.9 bump", time: 1_700_000_004_000, name: "Lloyd" }),
	];
	fs.writeFileSync(path.join(lloydDir, "log", "s-leg.jsonl"), `${legacyLogRows.join("\n")}\n`);

	const pngB64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
	const lloydStore = storeMod.open(lloydDir);
	const savedImg = storeMod.saveImage(lloydStore, pngB64, "image/png");
	want(savedImg !== undefined, "saveImage stores content-addressed image");

	fs.writeFileSync(
		path.join(wrenDir, "log", "wren-1.jsonl"),
		`${JSON.stringify({ v: 2, ts: 1_700_000_010_000, role: "assistant", session: "wren-1", name: "Wren", text: `Wren report on audio pipeline (${ageKey})` })}\n`,
	);

	process.env.OPTCHAT_SYNC_CHUNK_BYTES = "300";
	const syncRes = indexMod.syncIndex(lloydStore, 20);
	want(syncRes.complete, "multi-pass legacy cutover completes despite torn main/000000.jsonl EOF", syncRes);
	want(syncRes.passes >= 2, "actually exercised multi-pass sync", syncRes);
	delete process.env.OPTCHAT_SYNC_CHUNK_BYTES;

	const db = indexMod.openDb(lloydStore);
	const countRow = db.query("SELECT COUNT(*) as c FROM events").get() as { c: number };
	want(countRow.c === 4, "zero duplicate events between main/*.jsonl and log/s-leg.jsonl", countRow);

	const env = {
		OPTCHAT_DIR: lloydDir,
		OPTCHAT_BOT: "Lloyd",
		OPTCHAT_BOTS: botsDir,
		OPTCHAT_SPILL_THRESHOLD: "1000",
	};
	const { tools, emit, handlers } = mountExt(env);
	for (const [k, v] of Object.entries(env)) process.env[k] = v;

	want((handlers.agent_end ?? []).length === 0, "no agent_end compaction handler is registered");

	const ftsHit = (await tools.memory_search.execute("1", { query: "steam-frame-nixos 0.5.9" })).content[0]!.text!;
	want(ftsHit.includes("Post-cutover tail event"), "FTS5 finds un-ingested post-cutover tail", ftsHit);

	const litHit = (await tools.memory_search.execute("2", { query: "gfx_vk.c:3428", mode: "literal" })).content[0]!.text!;
	want(litHit.includes("af06550"), "FTS5 trigram literal search finds exact path:line", litHit);

	const shortLit = (await tools.memory_search.execute("3", { query: "v2", mode: "literal" })).content[0]!.text!;
	want(shortLit.includes("Ship v2 ok"), "<3-char literal search works via INSTR fallback", shortLit);

	const badFts = (await tools.memory_search.execute("4", { query: 'gfx_vk.c" (OR * ))' })).content[0]!.text!;
	want(typeof badFts === "string" && badFts.length > 0, "malformed FTS5 query never throws", badFts);

	const secretSearch = (await tools.memory_search.execute("5", { query: "Patched gfx_vk.c" })).content[0]!.text!;
	want(!secretSearch.includes(secretToken) && !secretSearch.includes(bearerToken), "secrets redacted in search output", secretSearch);

	const idMatch = /\[#(\d+)\]/.exec(secretSearch);
	want(idMatch !== null, "search hit contains eventId", secretSearch);
	const readEvent = await tools.memory_read.execute("6", { eventId: Number(idMatch![1]), before: 1, after: 1 });
	want(!readEvent.content[0]!.text!.includes(secretToken) && readEvent.content[0]!.text!.includes("af06550"), "memory_read expands neighbors and redacts secrets", readEvent.content[0]!.text);

	const wrenSearch = (await tools.memory_search.execute("7", { query: "audio pipeline", bot: "Wren" })).content[0]!.text!;
	want(wrenSearch.includes("Wren report") && !wrenSearch.includes(ageKey), "cross-bot search reads Wren read-only and redacts secrets", wrenSearch);
	want(fs.readdirSync(wrenDir).every((f) => !f.endsWith(".sqlite")), "cross-bot search never writes sqlite into target bot dir");

	const trav = (await tools.memory_search.execute("8", { query: "audio", bot: "../Lloyd" })).content[0]!.text!;
	want(trav.startsWith("No bot named"), "bot traversal blocked", trav);

	fs.symlinkSync(path.join(botsDir, "Lloyd"), path.join(botsDir, "EvilBot"));
	const symBot = (await tools.memory_search.execute("9", { query: "af06550", bot: "EvilBot" })).content[0]!.text!;
	want(symBot.startsWith("No bot named"), "symlinked bot directory rejected", symBot);

	fs.mkdirSync(path.join(botsDir, "EvilOpt"), { recursive: true });
	fs.symlinkSync(lloydDir, path.join(botsDir, "EvilOpt", "optchat"));
	const symOpt = (await tools.memory_search.execute("10", { query: "af06550", bot: "EvilOpt" })).content[0]!.text!;
	want(symOpt.startsWith("No bot named"), "symlinked optchat directory rejected", symOpt);

	let registryTouched = 0;
	const poisonedRegistry = new Proxy(
		{},
		{
			get() {
				registryTouched++;
				throw new Error("modelRegistry must never be called for compaction");
			},
		},
	);
	const ctx = makeCtx({ sessionId: "sess-live", sessionFile: path.join(root, "sess-live.jsonl"), modelRegistry: poisonedRegistry });
	await emit("session_start", {}, ctx);
	want(
		tools.memory_search?.loadMode === "essential" && tools.memory_read?.loadMode === "essential",
		"memory tools register with loadMode essential so omp declares them top-level instead of demoting them to bash tool commands",
		{ search: tools.memory_search?.loadMode, read: tools.memory_read?.loadMode },
	);

	const bigOut = `HEAD_MARKER ${secretToken} ` + "x".repeat(2500) + " TAIL_MARKER";
	const spilled = await emit("tool_result", { toolName: "bash", toolCallId: "tc-1", content: [{ type: "text", text: bigOut }] }, ctx);
	want(spilled && spilled.content[0].text.includes("spilled to spill:"), "tool_result spills oversized output", spilled);
	want(!spilled.content[0].text.includes(secretToken), "spilled preview redacts secret", spilled);
	const spillIdMatch = /spill:([A-Za-z0-9._-]+)/.exec(spilled.content[0].text);
	want(spillIdMatch !== null, "spillId present in preview");
	const spillPage1 = (await tools.memory_read.execute("11", { spillId: spillIdMatch![1], offset: 0, limit: 500 })).content[0]!.text!;
	want(spillPage1.includes("HEAD_MARKER") && !spillPage1.includes(secretToken) && spillPage1.includes("pass offset="), "memory_read paginates spill safely", spillPage1);

	const skipRead = await emit("tool_result", { toolName: "memory_read", toolCallId: "tc-2", content: [{ type: "text", text: "z".repeat(2500) }] }, ctx);
	want(skipRead === undefined, "memory_read output is never re-spilled");

	fs.chmodSync(path.join(lloydDir, "spills"), 0o500);
	try {
		const roSpill = await emit("tool_result", { toolName: "bash", toolCallId: "tc-ro", content: [{ type: "text", text: "y".repeat(2500) }] }, ctx);
		want(roSpill === undefined, "EROFS/EACCES on spills degrades gracefully without throwing");
	} finally {
		fs.chmodSync(path.join(lloydDir, "spills"), 0o700);
	}

	const now = Date.now();
	const msgs: any[] = [
		{ role: "user", content: "Turn 1 prompt", timestamp: now - 10_000 },
		{ role: "assistant", content: [{ type: "text", text: "Turn 1 reply" }], stopReason: "stop", timestamp: now - 9_000 },
		{ role: "user", content: "Turn 2 prompt", timestamp: now - 5_000 },
	];
	for (const m of msgs) await emit("message_end", { message: m }, ctx);
	await emit("agent_end", {}, ctx);
	want(registryTouched === 0, "agent_end makes zero model calls", { registryTouched });
	want(!fs.existsSync(path.join(lloydDir, "spend.jsonl")), "spend.jsonl is never created");
	want(fs.readFileSync(checkpointFile, "utf8") === existingCheckpoint, "existing checkpoint.json is left untouched");

	const r1 = await emit("context", { messages: msgs }, ctx);
	const firstView = r1.messages[0].content[0].text;
	want(firstView.startsWith("<memory>\n"), "first bot context prepends plain <memory> without epoch or timestamp attributes", firstView);
	want(!firstView.includes("OLD_UNTOUCHED_CHECKPOINT"), "existing checkpoint.json is ignored by view rendering", firstView);
	want(firstView.includes("memory_search") && firstView.includes("memory_read"), "view includes pointer to memory_search/memory_read", firstView);

	msgs.push(
		{ role: "assistant", content: [{ type: "text", text: "calling tool" }, { type: "toolCall", id: "c1", name: "bash", arguments: { cmd: "ls" } }], stopReason: "toolUse", timestamp: now - 4_000 },
		{ role: "toolResult", toolCallId: "c1", toolName: "bash", content: [{ type: "text", text: "ok" }], timestamp: now - 3_000 },
	);
	const r2 = await emit("context", { messages: msgs }, ctx);
	want(r2.messages[0].content[0].text === firstView, "warm mid-tool-loop keeps byte-identical <memory> prefix");

	const pinBefore = storeMod.readPin(lloydStore, "sess-live")!;
	storeMod.writePin(lloydStore, "sess-live", { ...pinBefore, lastRequestAt: now - CACHE_TTL_MS - 10_000 });
	const restarted = mountExt(env);
	await restarted.emit("session_start", {}, ctx);
	const rMidRestart = await restarted.emit("context", { messages: msgs }, ctx);
	want(rMidRestart.messages[0].content[0].text === firstView, "mid-tool-loop after restart NEVER rolls even when idleMs > CACHE_TTL_MS");

	msgs.push(
		{ role: "assistant", content: [{ type: "text", text: "Turn 2 done" }], stopReason: "stop", timestamp: now - 2_000 },
		{ role: "user", content: "Turn 3 warm follow-up", timestamp: now - 1_000 },
	);
	const r3 = await restarted.emit("context", { messages: msgs }, ctx);
	want(r3.messages[0].content[0].text === firstView, "warm subsequent turn keeps byte-identical <memory> prefix");

	const idleSess = "sess-idle";
	const idleCtx = makeCtx({ sessionId: idleSess, sessionFile: path.join(root, `${idleSess}.jsonl`), contextWindow: 4_000, maxTokens: 1_000 });
	const idleInst = mountExt(env);
	await idleInst.emit("session_start", {}, idleCtx);
	const idleMsgs: any[] = [];
	for (let i = 0; i < 6; i++) {
		const u = { role: "user", content: `IDLE_USER_${i} ` + "u".repeat(1200), timestamp: now - (20 - i * 2) * 1_000 };
		const a = { role: "assistant", content: [{ type: "text", text: `IDLE_ASSISTANT_${i} ` + "a".repeat(1200) }], stopReason: "stop", timestamp: now - (19 - i * 2) * 1_000 };
		idleMsgs.push(u, a);
		await idleInst.emit("message_end", { message: u }, idleCtx);
		await idleInst.emit("message_end", { message: a }, idleCtx);
	}
	const idleTurn1 = [...idleMsgs.slice(0, 6), { role: "user", content: "Warm turn before gap", timestamp: now - 5_000 }];
	const idleOut1 = await idleInst.emit("context", { messages: idleTurn1 }, idleCtx);
	const idlePin1 = storeMod.readPin(lloydStore, idleSess)!;

	const idleTurn2 = [...idleTurn1, { role: "assistant", content: [{ type: "text", text: "Reply before gap" }], stopReason: "stop", timestamp: now - 4_000 }, { role: "user", content: "Still warm under TTL", timestamp: now - 2_000 }];
	storeMod.writePin(lloydStore, idleSess, { ...idlePin1, lastRequestAt: now - (CACHE_TTL_MS - 30_000) });
	const idleInstWarm = mountExt(env);
	await idleInstWarm.emit("session_start", {}, idleCtx);
	const idleOutWarm = await idleInstWarm.emit("context", { messages: idleTurn2 }, idleCtx);
	want(idleOutWarm.messages[0].content[0].text === idleOut1.messages[0].content[0].text, "no idle roll while idleMs <= CACHE_TTL_MS");
	want(storeMod.readPin(lloydStore, idleSess)!.anchorTs === idlePin1.anchorTs, "anchor unchanged while within CACHE_TTL_MS");

	storeMod.writePin(lloydStore, idleSess, { ...storeMod.readPin(lloydStore, idleSess)!, lastRequestAt: now - CACHE_TTL_MS - 5_000 });
	const idleInstCold = mountExt(env);
	await idleInstCold.emit("session_start", {}, idleCtx);
	const idleTurn3 = [...idleTurn2, { role: "assistant", content: [{ type: "text", text: "Reply 2" }], stopReason: "stop", timestamp: now - 1_500 }, { role: "user", content: "After cold idle gap", timestamp: now }];
	const idleOutCold = await idleInstCold.emit("context", { messages: idleTurn3 }, idleCtx);
	const idlePinCold = storeMod.readPin(lloydStore, idleSess)!;
	want(idlePinCold.anchorTs > idlePin1.anchorTs, "idle gap > CACHE_TTL_MS rolls deep on next turn", { before: idlePin1.anchorTs, after: idlePinCold.anchorTs });
	const idleColdView = idleOutCold.messages[0].content[0].text;
	want(
		idleColdView.includes("IDLE_USER_5") && idleColdView.includes("IDLE_ASSISTANT_5") && idleColdView.includes("memory_search"),
		"cold idle roll pins the newest turns in full instead of the oldest",
		idleColdView,
	);
	want(storeMod.bytes(idleColdView) <= 4_400, "cold idle roll view stays capped", { bytes: storeMod.bytes(idleColdView) });

	const errMsgs = [
		{ role: "user", content: "Old turn " + "o".repeat(1800), timestamp: now - 20_000 },
		{ role: "assistant", content: [{ type: "text", text: "Old reply " + "r".repeat(1800) }], stopReason: "stop", timestamp: now - 19_000 },
		{ role: "user", content: "Retry prompt", timestamp: now - 2_000 },
		{ role: "assistant", content: [], stopReason: "error", errorMessage: "rate limit", timestamp: now - 1_000 },
	];
	const errCtx = makeCtx({ sessionId: "sess-err", sessionFile: path.join(root, "sess-err.jsonl"), contextWindow: 4_000, maxTokens: 1_000 });
	const errInst = mountExt(env);
	await errInst.emit("session_start", {}, errCtx);
	await errInst.emit("context", { messages: errMsgs.slice(0, 3) }, errCtx);
	const errPin = storeMod.readPin(lloydStore, "sess-err")!;
	storeMod.writePin(lloydStore, "sess-err", { ...errPin, anchorTs: errMsgs[0]!.timestamp, lastRequestAt: now - CACHE_TTL_MS - 10_000 });
	const errInst2 = mountExt(env);
	await errInst2.emit("session_start", {}, errCtx);
	const errRoll = await errInst2.emit("context", { messages: errMsgs }, errCtx);
	const errPinAfter = storeMod.readPin(lloydStore, "sess-err")!;
	want(errPinAfter.anchorTs > errMsgs[0]!.timestamp, "errored assistant stopReason does NOT block rolling on retry", errPinAfter);
	want(errRoll.messages.some((m: any) => JSON.stringify(m).includes("Retry prompt")), "retry prompt preserved after roll");

	const hardSess = "sess-hard";
	const hardCtx = makeCtx({ sessionId: hardSess, sessionFile: path.join(root, `${hardSess}.jsonl`), contextWindow: 8_000, maxTokens: 2_000 });
	const hardInst = mountExt(env);
	await hardInst.emit("session_start", {}, hardCtx);
	const hardMsgs: any[] = [];
	const appendTurn = async (idx: number, size: number) => {
		const u = { role: "user", content: `HARD_TURN_${idx} ` + "h".repeat(size), timestamp: now - 100_000 + idx * 2_000 };
		const a = { role: "assistant", content: [{ type: "text", text: `HARD_REPLY_${idx} ` + "k".repeat(size) }], stopReason: "stop", timestamp: now - 99_000 + idx * 2_000 };
		hardMsgs.push(u, a);
		await hardInst.emit("message_end", { message: u }, hardCtx);
		await hardInst.emit("message_end", { message: a }, hardCtx);
	};
	await appendTurn(0, 800);
	const hardProbe0 = [...hardMsgs, { role: "user", content: "Initial warm turn", timestamp: now - 95_000 }];
	const hardOut0 = await hardInst.emit("context", { messages: hardProbe0 }, hardCtx);
	const hardPin0 = storeMod.readPin(lloydStore, hardSess)!;
	want(hardPin0.anchorTs === hardMsgs[0]!.timestamp, "initial turn pins at start of session", hardPin0);

	for (let i = 1; i < 7; i++) await appendTurn(i, 800);
	const hardProbe1 = [...hardMsgs, { role: "user", content: "Warm turn around 60% (above 45%, below 85%)", timestamp: now - 50_000 }];
	const hardOut1 = await hardInst.emit("context", { messages: hardProbe1 }, hardCtx);
	const hardPin1 = storeMod.readPin(lloydStore, hardSess)!;
	want(hardPin1.anchorTs === hardPin0.anchorTs, "warm session below 85% keeps initial anchor without rolling", hardPin1);
	want(hardOut1.messages[0].content[0].text === hardOut0.messages[0].content[0].text, "warm session below 85% keeps byte-identical view");

	for (let i = 6; i < 16; i++) await appendTurn(i, 800);
	const hardProbe2 = [...hardMsgs, { role: "user", content: "Warm turn past 85% hard trigger", timestamp: now - 10_000 }];
	const hardOut2 = await hardInst.emit("context", { messages: hardProbe2 }, hardCtx);
	const hardPin2 = storeMod.readPin(lloydStore, hardSess)!;
	want(hardPin2.anchorTs > hardPin1.anchorTs, "warm session past 85% of limit triggers hard roll", { before: hardPin1.anchorTs, after: hardPin2.anchorTs });
	want(hardOut2.messages.length < hardProbe2.length && hardOut2.messages.length >= 3, "hard roll cuts deep with hysteresis (~45% kept, not per-turn 1-message drop)", { kept: hardOut2.messages.length, total: hardProbe2.length });
	const hardView2 = hardOut2.messages[0].content[0].text;
	want(hardView2.includes("HARD_TURN_") && hardView2.includes("memory_search"), "hard roll view contains raw tail from log + pointer", hardView2.slice(0, 300));
	want(storeMod.bytes(hardView2) <= 4_400, "hard roll tail view is strictly capped", { bytes: storeMod.bytes(hardView2) });

	const hardProbe3 = [
		...hardProbe2,
		{ role: "assistant", content: [{ type: "text", text: "Post-roll reply" }], stopReason: "stop", timestamp: now - 5_000 },
		{ role: "user", content: "Next warm turn after deep cut", timestamp: now - 1_000 },
	];
	const hardOut3 = await hardInst.emit("context", { messages: hardProbe3 }, hardCtx);
	want(hardOut3.messages[0].content[0].text === hardView2, "turns after deep hard roll stay warm and byte-identical (no sliding window)");
	want(storeMod.readPin(lloydStore, hardSess)!.anchorTs === hardPin2.anchorTs, "anchor stays pinned after deep hard roll");

	const denseSess = "sess-dense";
	const denseCtx = makeCtx({ sessionId: denseSess, sessionFile: path.join(root, `${denseSess}.jsonl`), contextWindow: 8_000, maxTokens: 2_000 });
	const denseInst = mountExt(env);
	await denseInst.emit("session_start", {}, denseCtx);
	const denseMsgs: any[] = [
		{ role: "user", content: "Dense turn 1 " + "d".repeat(600), timestamp: now - 10_000 },
		{ role: "assistant", content: [{ type: "text", text: "Dense reply 1 " + "e".repeat(600) }], stopReason: "stop", timestamp: now - 9_000 },
		{ role: "user", content: "Dense turn 2 " + "f".repeat(600), timestamp: now - 8_000 },
	];
	await denseInst.emit("context", { messages: denseMsgs }, denseCtx);
	const densePin1 = storeMod.readPin(lloydStore, denseSess)!;
	denseMsgs.push(
		{ role: "assistant", content: [{ type: "text", text: "Dense reply 2 " + "g".repeat(600) }], stopReason: "stop", usage: { totalTokens: 5_500 }, timestamp: densePin1.pinnedAt + 500 },
		{ role: "user", content: "Dense turn 3", timestamp: densePin1.pinnedAt + 1_000 },
	);
	await denseInst.emit("context", { messages: denseMsgs }, denseCtx);
	const densePin2 = storeMod.readPin(lloydStore, denseSess)!;
	want(densePin2.anchorTs > densePin1.anchorTs, "provider usage.totalTokens scaling advances anchor even when chars/4 underestimates", { before: densePin1.anchorTs, after: densePin2.anchorTs });

	const trimSess = "sess-trim";
	fs.writeFileSync(
		path.join(lloydDir, "log", `${trimSess}.jsonl`),
		[
			JSON.stringify({ v: 2, ts: now - 50_000, role: "user", session: trimSess, name: "Lloyd", text: "TRIMMED_FACT_ALPHA about finix bootloader" }),
			JSON.stringify({ v: 2, ts: now - 40_000, role: "assistant", session: trimSess, name: "Lloyd", text: "Recorded TRIMMED_FACT_ALPHA" }),
		].join("\n") + "\n",
	);
	const trimCtx = makeCtx({ sessionId: trimSess, sessionFile: path.join(root, `${trimSess}.jsonl`) });
	const trimInst = mountExt(env);
	await trimInst.emit("session_start", {}, trimCtx);
	const trimOut = await trimInst.emit("context", { messages: [{ role: "user", content: "Continue after trim", timestamp: now }] }, trimCtx);
	want(trimOut.messages[0].content[0].text.includes("TRIMMED_FACT_ALPHA"), "raw log tail recovers trimmed messages directly from log/<session>.jsonl", trimOut.messages[0].content[0].text);

	const pinSess = "sess-pin-priority";
	const pinRec = (ts: number, role: string, text: string, extra: Record<string, unknown> = {}) =>
		JSON.stringify({ v: 2, ts, role, session: pinSess, name: "Lloyd", text, ...extra });
	const pinRows: string[] = [
		pinRec(now - 400_000, "user", "ANCIENT_USER_FACT"),
		pinRec(now - 399_000, "assistant", "ANCIENT_REPLY_FACT", { final: true }),
	];
	for (let i = 0; i < 12; i++) {
		pinRows.push(
			pinRec(now - 390_000 + i * 10_000, "user", `PAD_USER_${i} ` + "p".repeat(300)),
			pinRec(now - 389_000 + i * 10_000, "assistant", `PAD_REPLY_${i} ` + "q".repeat(300), { final: true }),
			pinRec(now - 388_500 + i * 10_000, "tool", `TOOLHEAD_ALPHA_${i} ` + "t".repeat(400), { tool: "py" }),
		);
	}
	pinRows.push(
		pinRec(now - 60_000, "user", "USER_REQUEST_KEEP about the wallpaper llamas following the cursor"),
		pinRec(now - 50_000, "assistant", "FINAL_DECISION_KEEP " + "d".repeat(300) + " DECISION_TAIL_MARK", { final: true }),
		pinRec(now - 45_000, "assistant", "CHATTER_NOT_A_DECISION I will grep the shader sources next.", { final: false }),
		pinRec(now - 40_000, "tool", `TOOLHEAD_BETA ` + "t".repeat(400), { tool: "bash" }),
		pinRec(now - 20_000, "user", "LATEST_USER_KEEP ship it"),
		pinRec(now - 10_000, "assistant", "LATEST_REPLY_KEEP pushed 19ebe046 and switched", { final: true }),
	);
	fs.writeFileSync(path.join(lloydDir, "log", `${pinSess}.jsonl`), `${pinRows.join("\n")}\n`);
	const pinCtx = makeCtx({ sessionId: pinSess, sessionFile: path.join(root, `${pinSess}.jsonl`) });
	const pinInst = mountExt(env);
	await pinInst.emit("session_start", {}, pinCtx);
	const pinOut = await pinInst.emit("context", { messages: [{ role: "user", content: "Continue", timestamp: now }] }, pinCtx);
	const pinView = pinOut.messages[0].content[0].text;
	want(pinView.includes("USER_REQUEST_KEEP") && pinView.includes("LATEST_USER_KEEP"), "pinned view keeps user requests", pinView);
	want(
		pinView.includes("FINAL_DECISION_KEEP") && pinView.includes("DECISION_TAIL_MARK") && pinView.includes("LATEST_REPLY_KEEP"),
		"pinned view keeps assistant decisions well past the old 180-char head",
		pinView,
	);
	want(!pinView.includes("TOOLHEAD_ALPHA") && !pinView.includes("TOOLHEAD_BETA"), "raw tool-output heads never reach the pinned view", pinView);
	want(
		/tool: \d+ results? elided/.test(pinView) && pinView.includes("memory_search"),
		"elided tool outputs collapse to one memory_search pointer line",
		pinView,
	);
	want(!pinView.includes("CHATTER_NOT_A_DECISION"), "non-final assistant chatter is not pinned", pinView);
	want(
		!pinView.includes("ANCIENT_USER_FACT") && !pinView.includes("ANCIENT_REPLY_FACT"),
		"oldest turns fall out of the budget instead of crowding out decisions",
		pinView,
	);
	want(storeMod.bytes(pinView) <= 4_400, "priority pin view stays inside the existing byte budget", { bytes: storeMod.bytes(pinView) });
	const pinAgain = await pinInst.emit(
		"context",
		{
			messages: [
				{ role: "user", content: "Continue", timestamp: now },
				{ role: "assistant", content: [{ type: "text", text: "Working" }], stopReason: "toolUse", timestamp: now + 500 },
				{ role: "toolResult", toolCallId: "z1", toolName: "bash", content: [{ type: "text", text: "ok" }], timestamp: now + 600 },
			],
		},
		pinCtx,
	);
	want(pinAgain.messages[0].content[0].text === pinView, "priority view stays byte-identical mid-turn");

	const agyCtx = makeCtx({ sessionId: "sess-agy", sessionFile: path.join(root, "sess-agy.jsonl"), provider: "antigravity-cli", modelId: "gemini-4" });
	const agyInst = mountExt(env);
	await agyInst.emit("session_start", {}, agyCtx);
	const agyMsgs = [
		{ role: "user", content: "A".repeat(16_000), timestamp: now - 50_000 },
		{ role: "assistant", content: [{ type: "text", text: "B".repeat(16_000) }], stopReason: "stop", timestamp: now - 45_000 },
		{ role: "user", content: "C".repeat(16_000), timestamp: now - 40_000 },
		{ role: "assistant", content: [{ type: "text", text: "D".repeat(16_000) }], stopReason: "stop", timestamp: now - 35_000 },
		{ role: "user", content: "E".repeat(16_000), timestamp: now - 30_000 },
		{ role: "assistant", content: [{ type: "text", text: "F".repeat(16_000) }], stopReason: "stop", timestamp: now - 25_000 },
		{ role: "user", content: "G".repeat(16_000), timestamp: now - 20_000 },
		{ role: "assistant", content: [{ type: "text", text: "H".repeat(16_000) }], stopReason: "stop", timestamp: now - 15_000 },
		{ role: "user", content: "Current agy turn", timestamp: now },
	];
	const agyOut = await agyInst.emit("context", { messages: agyMsgs }, agyCtx);
	const agyPin = storeMod.readPin(lloydStore, "sess-agy")!;
	want(agyPin.anchorTs >= agyMsgs[2]!.timestamp, "antigravity-cli cold start tightens anchor to fit replay byte budget", { anchorTs: agyPin.anchorTs, expectedAtLeast: agyMsgs[2]!.timestamp, outLen: agyOut.messages.length });

	const emgCtx = makeCtx({ sessionId: "sess-emg", sessionFile: path.join(root, "sess-emg.jsonl"), contextWindow: 1600, maxTokens: 400 });
	const emgInst = mountExt(env);
	await emgInst.emit("session_start", {}, emgCtx);
	const emgMsgs = [
		{ role: "user", content: "URGENT_TURN_PROMPT", timestamp: now - 10_000 },
		{ role: "assistant", content: [{ type: "text", text: "step 1 " + "p".repeat(2400) }], stopReason: "toolUse", timestamp: now - 8_000 },
		{ role: "toolResult", toolCallId: "a1", toolName: "ask", details: { question: "Which target?" }, content: [{ type: "text", text: "ASK_ANSWER_KEEP" }], timestamp: now - 7_000 },
		{ role: "assistant", content: [{ type: "text", text: "step 2 " + "q".repeat(2400) }], stopReason: "toolUse", timestamp: now - 6_000 },
		{ role: "toolResult", toolCallId: "t2", toolName: "bash", content: [{ type: "text", text: "final tool result" }], timestamp: now - 5_000 },
		{ role: "assistant", content: [{ type: "text", text: "latest step" }], stopReason: "stop", timestamp: now - 4_000 },
	];
	const emgOut = await emgInst.emit("context", { messages: emgMsgs }, emgCtx);
	const emgDump = JSON.stringify(emgOut.messages);
	want(emgDump.includes("URGENT_TURN_PROMPT") && emgDump.includes("ASK_ANSWER_KEEP"), "emergencyRoll folds mid-turn AND reattaches current user prompt + ask answer", emgDump.slice(0, 600));
	want(!emgCtx.aborted(), "emergencyRoll fits without aborting");

	const intDir = path.join(root, "interactive-optchat");
	fs.mkdirSync(intDir, { recursive: true });
	const intStore = storeMod.open(intDir);
	const intInst = mountExt({ OPTCHAT_DIR: intDir, OPTCHAT_BOT: undefined, OPTCHAT_BOTS: undefined });
	const intCtx = makeCtx({ sessionId: "int-1", sessionFile: path.join(root, "int-1.jsonl"), branch: intInst.customEntries });
	await intInst.emit("session_start", {}, intCtx);
	const intRes1 = await intInst.emit("context", { messages: [{ role: "user", content: "Hello interactive", timestamp: now }] }, intCtx);
	const intView1 = intRes1.messages[0].content[0].text;
	want(intView1.startsWith("<memory>\n") && intView1.includes("memory_search"), "interactive mode injects static <memory> pointer without checkpoint.json", intView1);
	const intRes1b = await intInst.emit(
		"context",
		{
			messages: [
				{ role: "user", content: "Hello interactive", timestamp: now },
				{ role: "assistant", content: [{ type: "text", text: "Hi!" }], stopReason: "stop", timestamp: now + 500 },
				{ role: "user", content: "Second interactive turn", timestamp: now + 1000 },
			],
		},
		intCtx,
	);
	want(intRes1b.messages[0].content[0].text === intView1, "interactive mode view stays byte-identical across turns");
	await intInst.emit("message_end", { message: { role: "user", content: "INTERACTIVE_LOG_FACT_77", timestamp: now + 1200 } }, intCtx);
	await intInst.emit("session_compact", {}, intCtx);
	const intRes2 = await intInst.emit("context", { messages: [{ role: "user", content: "After compact", timestamp: now + 2000 }] }, intCtx);
	want(intRes2.messages[0].content[0].text.includes("INTERACTIVE_LOG_FACT_77"), "interactive mode refreshes pin with raw log tail on session_compact", intRes2);

	const busyDir = path.join(root, "busy-store");
	fs.mkdirSync(path.join(busyDir, "log"), { recursive: true });
	fs.writeFileSync(
		path.join(busyDir, "log", "b1.jsonl"),
		`${JSON.stringify({ v: 2, ts: now, role: "user", session: "b1", name: "Lloyd", text: "BUSY_SURVIVE_TOKEN" })}\n`,
	);
	const busyStore = storeMod.open(busyDir);
	indexMod.syncIndex(busyStore, 8);
	indexMod.closeDb(busyStore);
	const { Database } = await import("bun:sqlite");
	const holder = new Database(busyStore.dbPath);
	holder.exec("PRAGMA busy_timeout = 50; PRAGMA journal_mode = DELETE; BEGIN EXCLUSIVE;");
	let busyThrew = false;
	try {
		const probeDb = new Database(busyStore.dbPath);
		probeDb.exec("PRAGMA busy_timeout = 10;");
		try {
			probeDb.exec("BEGIN IMMEDIATE;");
		} finally {
			probeDb.close();
		}
	} catch {
		busyThrew = true;
	}
	want(busyThrew, "sanity: exclusive lock triggers SQLITE_BUSY");
	const workerOpen = Bun.spawnSync(
		[
			process.execPath,
			"-e",
			`import { open } from ${JSON.stringify(path.join(ext, "store.ts"))}; import { openDb } from ${JSON.stringify(path.join(ext, "index.ts"))}; const s = open(${JSON.stringify(busyDir)}); try { openDb(s); } catch (e) { console.log(e?.code ?? e?.message ?? "err"); }`,
		],
		{ env: { ...process.env } },
	);
	const busyOut = workerOpen.stdout.toString("utf8").trim();
	want(busyOut === "SQLITE_BUSY" && fs.existsSync(busyStore.dbPath), "openDb throws SQLITE_BUSY without unlinking live SQLite DB", { busyOut });
	holder.exec("COMMIT;");
	holder.close();
	const afterBusy = indexMod.searchMemory(busyStore, { query: "BUSY_SURVIVE_TOKEN", mode: "literal" });
	want(afterBusy.includes("BUSY_SURVIVE_TOKEN"), "existing DB data survives transient SQLITE_BUSY without unlink", afterBusy);
	indexMod.closeDb(busyStore);

	const corruptDir = path.join(root, "corrupt-store");
	fs.mkdirSync(path.join(corruptDir, "log"), { recursive: true });
	const corruptStore = storeMod.open(corruptDir);
	fs.mkdirSync(corruptStore.cacheDir, { recursive: true });
	fs.writeFileSync(corruptStore.dbPath, "not a valid sqlite file at all");
	fs.writeFileSync(
		path.join(corruptDir, "log", "c1.jsonl"),
		`${JSON.stringify({ v: 2, ts: now, role: "user", session: "c1", name: "Lloyd", text: "CORRUPT_RECOVER_TOKEN" })}\n`,
	);
	indexMod.syncIndex(corruptStore, 8);
	const afterCorrupt = indexMod.searchMemory(corruptStore, { query: "CORRUPT_RECOVER_TOKEN", mode: "literal" });
	want(afterCorrupt.includes("CORRUPT_RECOVER_TOKEN"), "openDb recovers from SQLITE_NOTADB corruption by rebuilding cache", afterCorrupt);
	indexMod.closeDb(corruptStore);

	const raceDir = path.join(root, "race-store");
	fs.mkdirSync(path.join(raceDir, "log"), { recursive: true });
	const raceLines: string[] = [];
	for (let i = 0; i < 40; i++) {
		raceLines.push(
			JSON.stringify({ v: 2, ts: now + i, role: "user", session: "r1", name: "Lloyd", text: `RACE_UNIQUE_ITEM_${i} ` + "x".repeat(120) }),
		);
	}
	fs.writeFileSync(path.join(raceDir, "log", "r1.jsonl"), `${raceLines.join("\n")}\n`);
	const raceScript = `import { open } from ${JSON.stringify(path.join(ext, "store.ts"))}; import { syncIndex, closeDb } from ${JSON.stringify(path.join(ext, "index.ts"))}; const s = open(${JSON.stringify(raceDir)}); syncIndex(s, 32); closeDb(s);`;
	const p1 = Bun.spawn([process.execPath, "-e", raceScript], { env: { ...process.env, OPTCHAT_SYNC_CHUNK_BYTES: "512" } });
	const p2 = Bun.spawn([process.execPath, "-e", raceScript], { env: { ...process.env, OPTCHAT_SYNC_CHUNK_BYTES: "768" } });
	const [rc1, rc2] = await Promise.all([p1.exited, p2.exited]);
	want(rc1 === 0 && rc2 === 0, "both concurrent syncIndex workers exit cleanly without SQLITE_BUSY crash", { rc1, rc2 });
	const raceStore = storeMod.open(raceDir);
	indexMod.syncIndex(raceStore, 32);
	const raceDb = indexMod.openDb(raceStore);
	const raceCount = (raceDb.query("SELECT COUNT(*) AS n FROM events").get() as { n: number }).n;
	want(raceCount === 40, "concurrent syncIndex processes produce zero duplicate events and do not regress offsets", { raceCount });
	indexMod.closeDb(raceStore);

	indexMod.closeDb(lloydStore);
	indexMod.closeDb(storeMod.open(wrenDir));
	indexMod.closeDb(intStore);
	console.log("grepmem e2e: ok");
} finally {
	fs.rmSync(root, { recursive: true, force: true });
}
