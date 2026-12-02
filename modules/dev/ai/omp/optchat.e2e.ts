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

const any: Record<string, unknown> = new Proxy(() => any, { get: () => () => any });

const storeMod = await import(path.join(ext, "store.ts"));
const indexMod = await import(path.join(ext, "index.ts"));
const compactMod = await import(path.join(ext, "compact.ts"));
const { default: optchat } = await import(path.join(ext, "extension.ts"));

type Handler = (event: any, ctx: any) => Promise<any> | any;
type Tool = { name: string; execute: (id: string, params: Record<string, unknown>) => Promise<{ content: { type: string; text?: string; data?: string; mimeType?: string }[] }> };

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
	return { tools, emit, busHandlers, customEntries };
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
	fs.writeFileSync(path.join(lloydDir, "view.txt"), `<chat>\n${"Legacy standing summary line about Tomoe Vulkan compositor. ".repeat(70)}\n</chat>`);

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
	want(indexMod.isLegacyCutoverComplete(lloydStore), "legacy cutover reports complete");

	const db = indexMod.openDb(lloydStore);
	const countRow = db.query("SELECT COUNT(*) as c FROM events").get() as { c: number };
	want(countRow.c === 4, "zero duplicate events between main/*.jsonl and log/s-leg.jsonl", countRow);

	const seeded = compactMod.ensureSeededCheckpoint(lloydStore);
	want(seeded !== undefined && seeded.legacySeed === true, "checkpoint seeded from legacy view.txt with legacySeed=true", seeded);
	want((seeded!.watermarkBySession["log/s-leg.jsonl"] ?? 0) > 0, "legacy log watermark set past skipped seen lines", seeded!.watermarkBySession);
	delete process.env.OPTCHAT_SYNC_CHUNK_BYTES;

	const env = {
		OPTCHAT_DIR: lloydDir,
		OPTCHAT_BOT: "Lloyd",
		OPTCHAT_BOTS: botsDir,
		OPTCHAT_IDLE_TTL_MS: "60000",
		OPTCHAT_SOFT_CHARS: "500",
		OPTCHAT_HARD_CHARS: "4000",
		OPTCHAT_KEEP_CHARS: "300",
		OPTCHAT_SPILL_THRESHOLD: "1000",
	};
	const { tools, emit } = mountExt(env);
	for (const [k, v] of Object.entries(env)) process.env[k] = v;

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

	const ctx = makeCtx({ sessionId: "sess-live", sessionFile: path.join(root, "sess-live.jsonl") });
	await emit("session_start", {}, ctx);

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
	const r1 = await emit("context", { messages: msgs }, ctx);
	const firstView = r1.messages[0].content[0].text;
	want(firstView.startsWith("<memory "), "first bot context prepends <memory> view", firstView.slice(0, 120));

	msgs.push(
		{ role: "assistant", content: [{ type: "text", text: "calling tool" }, { type: "toolCall", id: "c1", name: "bash", arguments: { cmd: "ls" } }], stopReason: "toolUse", timestamp: now - 4_000 },
		{ role: "toolResult", toolCallId: "c1", toolName: "bash", content: [{ type: "text", text: "ok" }], timestamp: now - 3_000 },
	);
	const r2 = await emit("context", { messages: msgs }, ctx);
	want(r2.messages[0].content[0].text === firstView, "warm mid-tool-loop keeps byte-identical <memory> prefix");

	const pinBefore = storeMod.readPin(lloydStore, "sess-live")!;
	storeMod.writePin(lloydStore, "sess-live", { ...pinBefore, lastActivityAt: now - 120_000 });
	const restarted = mountExt(env);
	await restarted.emit("session_start", {}, ctx);
	const rMidRestart = await restarted.emit("context", { messages: msgs }, ctx);
	want(rMidRestart.messages[0].content[0].text === firstView, "mid-tool-loop after restart NEVER rolls even when idleMs >= IDLE_TTL_MS");

	const errMsgs = [
		{ role: "user", content: "Old turn ".repeat(40), timestamp: now - 20_000 },
		{ role: "assistant", content: [{ type: "text", text: "Old reply ".repeat(40) }], stopReason: "stop", timestamp: now - 19_000 },
		{ role: "user", content: "Retry prompt", timestamp: now - 2_000 },
		{ role: "assistant", content: [], stopReason: "error", errorMessage: "rate limit", timestamp: now - 1_000 },
	];
	const errCtx = makeCtx({ sessionId: "sess-err", sessionFile: path.join(root, "sess-err.jsonl") });
	const errInst = mountExt(env);
	await errInst.emit("session_start", {}, errCtx);
	await errInst.emit("context", { messages: errMsgs.slice(0, 3) }, errCtx);
	const errPin = storeMod.readPin(lloydStore, "sess-err")!;
	storeMod.writePin(lloydStore, "sess-err", { ...errPin, anchorTs: errMsgs[0]!.timestamp, lastActivityAt: now - 120_000 });
	const errInst2 = mountExt(env);
	await errInst2.emit("session_start", {}, errCtx);
	const errRoll = await errInst2.emit("context", { messages: errMsgs }, errCtx);
	const errPinAfter = storeMod.readPin(lloydStore, "sess-err")!;
	want(errPinAfter.anchorTs > errMsgs[0]!.timestamp, "errored assistant stopReason does NOT block rolling on retry", errPinAfter);
	want(errRoll.messages.some((m: any) => JSON.stringify(m).includes("Retry prompt")), "retry prompt preserved after roll");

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
	want(trimOut.messages[0].content[0].text.includes("TRIMMED_FACT_ALPHA"), "extractive delta recovers trimmed messages directly from log/<session>.jsonl", trimOut.messages[0].content[0].text);

	const agyEnv = { ...env, OPTCHAT_AGY_LIMIT_BYTES: "26000", OPTCHAT_KEEP_CHARS: "20000" };
	const agyCtx = makeCtx({ sessionId: "sess-agy", sessionFile: path.join(root, "sess-agy.jsonl"), provider: "antigravity-cli", modelId: "gemini-4" });
	const agyInst = mountExt(agyEnv);
	for (const [k, v] of Object.entries(agyEnv)) process.env[k] = v;
	await agyInst.emit("session_start", {}, agyCtx);
	const agyMsgs = [
		{ role: "user", content: "A".repeat(4000), timestamp: now - 30_000 },
		{ role: "assistant", content: [{ type: "text", text: "B".repeat(4000) }], stopReason: "stop", timestamp: now - 25_000 },
		{ role: "user", content: "C".repeat(4000), timestamp: now - 20_000 },
		{ role: "assistant", content: [{ type: "text", text: "D".repeat(4000) }], stopReason: "stop", timestamp: now - 15_000 },
		{ role: "user", content: "Current agy turn", timestamp: now },
	];
	const agyOut = await agyInst.emit("context", { messages: agyMsgs }, agyCtx);
	const agyPin = storeMod.readPin(lloydStore, "sess-agy")!;
	want(agyPin.anchorTs >= agyMsgs[2]!.timestamp, "antigravity-cli cold start tightens anchor to fit replay byte budget", { anchorTs: agyPin.anchorTs, expectedAtLeast: agyMsgs[2]!.timestamp, outLen: agyOut.messages.length });

	const emgCtx = makeCtx({ sessionId: "sess-emg", sessionFile: path.join(root, "sess-emg.jsonl"), contextWindow: 1600, maxTokens: 400 });
	const emgInst = mountExt(env);
	for (const [k, v] of Object.entries(env)) process.env[k] = v;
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
	want(emgDump.includes("URGENT_TURN_PROMPT") && emgDump.includes("ASK_ANSWER_KEEP"), "emergencyGuard folds mid-turn AND reattaches current user prompt + ask answer", emgDump.slice(0, 600));
	want(!emgCtx.aborted(), "emergencyGuard fits without aborting");

	await compactMod.triggerBackgroundCompaction(lloydStore, { model: { provider: "mock", id: "m" } }, {
		minChars: 50,
		complete: async () => ({
			provider: "mock",
			model: "compact-1",
			stopReason: "stop",
			content: [{ type: "text", text: JSON.stringify({ standing: "Normalized standing context covering Tomoe Vulkan, GrepMem, and finix architecture details for long-term durability across all sessions.", epoch: { label: "cutover", summary: "Migrated from OptChat to GrepMem." } }) }],
			usage: { input: 100, cacheRead: 20, cacheWrite: 0, output: 40, cost: { total: 0.001 } },
		}),
	});
	const cp1 = storeMod.readCheckpoint(lloydStore)!;
	want(cp1.epoch === 1 && cp1.legacySeed === undefined && cp1.standing.includes("Normalized standing"), "first compaction normalizes legacySeed without tripping anti-drift", cp1);
	want(fs.existsSync(lloydStore.spend) && fs.readFileSync(lloydStore.spend, "utf8").includes('"line":"E1"'), "spend.jsonl logs compaction usage");

	const prevStanding = "Durable standing facts: ".repeat(15);
	storeMod.writeCheckpoint(lloydStore, { ...cp1, standing: prevStanding, updatedAt: cp1.updatedAt + 1 }, cp1.updatedAt);
	fs.appendFileSync(path.join(lloydDir, "log", "s-leg.jsonl"), `${JSON.stringify({ v: 2, ts: now, role: "user", session: "s-leg", name: "Lloyd", text: "More events ".repeat(20) })}\n`);
	await compactMod.triggerBackgroundCompaction(lloydStore, { model: { provider: "mock", id: "m" } }, {
		minChars: 50,
		complete: async () => ({
			provider: "mock",
			model: "compact-1",
			stopReason: "stop",
			content: [{ type: "text", text: JSON.stringify({ standing: "too short", epoch: { label: "drift", summary: "Attempted standing shrink." } }) }],
			usage: { input: 80, cacheRead: 0, cacheWrite: 0, output: 20, cost: { total: 0.0005 } },
		}),
	});
	const cp2 = storeMod.readCheckpoint(lloydStore)!;
	want(cp2.epoch === 2 && cp2.standing === prevStanding, "anti-drift guard prevents >50% standing shrinkage after legacySeed cleared", cp2);

	const intDir = path.join(root, "interactive-optchat");
	fs.mkdirSync(intDir, { recursive: true });
	const intStore = storeMod.open(intDir);
	storeMod.writeCheckpoint(intStore, {
		v: 2,
		epoch: 3,
		throughTs: now,
		updatedAt: now,
		watermarkBySession: {},
		standing: "Interactive standing fact",
		epochs: [],
	});
	const intInst = mountExt({ OPTCHAT_DIR: intDir, OPTCHAT_BOT: undefined, OPTCHAT_BOTS: undefined });
	const intCtx = makeCtx({ sessionId: "int-1", sessionFile: path.join(root, "int-1.jsonl"), branch: intInst.customEntries });
	await intInst.emit("session_start", {}, intCtx);
	const intRes = await intInst.emit("context", { messages: [{ role: "user", content: "Hello interactive", timestamp: now }] }, intCtx);
	want(intRes && intRes.messages[0].content[0].text.includes("Interactive standing fact"), "interactive mode activates without STORE.main and injects <memory>", intRes);
	storeMod.writeCheckpoint(intStore, {
		v: 2,
		epoch: 4,
		throughTs: now + 1000,
		updatedAt: now + 1000,
		watermarkBySession: {},
		standing: "Refreshed interactive fact",
		epochs: [],
	});
	await intInst.emit("session_compact", {}, intCtx);
	const intRes2 = await intInst.emit("context", { messages: [{ role: "user", content: "After compact", timestamp: now + 2000 }] }, intCtx);
	want(intRes2.messages[0].content[0].text.includes("Refreshed interactive fact"), "interactive mode refreshes pin on session_compact", intRes2);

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

	const modelDir = path.join(root, "model-store");
	fs.mkdirSync(path.join(modelDir, "log"), { recursive: true });
	fs.writeFileSync(
		path.join(modelDir, "log", "m1.jsonl"),
		`${JSON.stringify({ v: 2, ts: now, role: "user", session: "m1", name: "Lloyd", text: "Model selection event ".repeat(20) })}\n`,
	);
	class BoundModelRegistry {
		#models: { provider: string; id: string }[];
		#keys: Record<string, string>;
		#availableMode: boolean;
		constructor(models: { provider: string; id: string }[], keys: Record<string, string>, availableMode = false) {
			this.#models = models;
			this.#keys = keys;
			this.#availableMode = availableMode;
		}
		getAll() {
			return this.#models;
		}
		getAvailable() {
			return this.#availableMode ? this.#models : this.#models;
		}
		async getApiKey(m: any) {
			return this.#keys[m?.provider ?? ""];
		}
	}
	class GetAllOnlyRegistry {
		#models: { provider: string; id: string }[];
		#keys: Record<string, string>;
		constructor(models: { provider: string; id: string }[], keys: Record<string, string>) {
			this.#models = models;
			this.#keys = keys;
		}
		getAll() {
			return this.#models;
		}
		async getApiKey(m: any) {
			return this.#keys[m?.provider ?? ""];
		}
	}
	const modelStore = storeMod.open(modelDir);
	let pickedModel: any = null;
	let pickedKey: string | undefined;
	await compactMod.triggerBackgroundCompaction(
		modelStore,
		{
			model: { provider: "fallback-prov", id: "fallback-model" },
			modelRegistry: new GetAllOnlyRegistry(
				[
					{ provider: "google", id: "gemini-2.5-flash" },
					{ provider: "anthropic", id: "claude-haiku-4-5" },
				],
				{ anthropic: "sk-ant-valid" },
			),
		},
		{
			minChars: 50,
			complete: async (m, _input, opts) => {
				pickedModel = m;
				pickedKey = opts.apiKey;
				return {
					provider: "anthropic",
					model: "claude-haiku-4-5",
					stopReason: "stop",
					content: [{ type: "text", text: JSON.stringify({ standing: "Model selection standing.", epoch: { label: "auth", summary: "Picked authenticated model." } }) }],
				};
			},
		},
	);
	want(pickedModel?.provider === "anthropic" && pickedKey === "sk-ant-valid", "resolveCompactionModel skips unauthenticated preferred model from getAll()", { pickedModel, pickedKey });

	fs.appendFileSync(
		path.join(modelDir, "log", "m1.jsonl"),
		`${JSON.stringify({ v: 2, ts: now + 10, role: "user", session: "m1", name: "Lloyd", text: "Fallback model event ".repeat(20) })}\n`,
	);
	pickedModel = null;
	await compactMod.triggerBackgroundCompaction(
		modelStore,
		{
			model: { provider: "active-prov", id: "active-model" },
			modelRegistry: new BoundModelRegistry(
				[{ provider: "google", id: "gemini-2.5-flash" }],
				{ "active-prov": "active-key" },
				true,
			),
		},
		{
			minChars: 50,
			complete: async (m, _input, opts) => {
				pickedModel = m;
				pickedKey = opts.apiKey;
				return {
					provider: "active-prov",
					model: "active-model",
					stopReason: "stop",
					content: [{ type: "text", text: JSON.stringify({ standing: "Fallback standing.", epoch: { label: "fallback", summary: "Fell back to ctx.model." } }) }],
				};
			},
		},
	);
	want(pickedModel?.provider === "active-prov" && pickedKey === "active-key", "resolveCompactionModel falls back to ctx.model when no preferred model has credentials", { pickedModel, pickedKey });
	indexMod.closeDb(modelStore);

	if (process.getuid?.() !== 0) {
		const roDir = path.join(root, "ro-store");
		fs.mkdirSync(path.join(roDir, "log"), { recursive: true });
		fs.mkdirSync(path.join(roDir, "cache"), { recursive: true });
		fs.writeFileSync(
			path.join(roDir, "log", "ro1.jsonl"),
			`${JSON.stringify({ v: 2, ts: now, role: "user", session: "ro1", name: "Lloyd", text: "Read only store test ".repeat(20) })}\n`,
		);
		const roStore = storeMod.open(roDir);
		indexMod.syncIndex(roStore, 8);
		fs.chmodSync(roDir, 0o500);
		try {
			const seeded = compactMod.ensureSeededCheckpoint(roStore);
			want(seeded === undefined, "ensureSeededCheckpoint returns undefined when checkpoint write fails on read-only store", seeded);
		} finally {
			fs.chmodSync(roDir, 0o700);
		}
		const seededOk = compactMod.ensureSeededCheckpoint(roStore);
		want(seededOk !== undefined, "ensureSeededCheckpoint succeeds once writable");
		fs.chmodSync(roDir, 0o500);
		let roCalls = 0;
		try {
			for (let i = 0; i < 4; i++) {
				await compactMod.triggerBackgroundCompaction(
					roStore,
					{ model: { provider: "mock", id: "m" } },
					{
						minChars: 50,
						complete: async () => {
							roCalls++;
							return {
								provider: "mock",
								model: "m",
								stopReason: "stop",
								content: [{ type: "text", text: JSON.stringify({ standing: "Unwritable standing.", epoch: { label: "ro", summary: "Cannot persist." } }) }],
							};
						},
					},
				);
			}
			want(roCalls === 3, "writeCheckpoint failure triggers circuit breaker backoff after 3 failures instead of unbounded retries", { roCalls });
		} finally {
			fs.chmodSync(roDir, 0o700);
			indexMod.closeDb(roStore);
		}
	}

	indexMod.closeDb(lloydStore);
	indexMod.closeDb(storeMod.open(wrenDir));
	indexMod.closeDb(intStore);
	console.log("grepmem e2e: ok");
} finally {
	fs.rmSync(root, { recursive: true, force: true });
}
