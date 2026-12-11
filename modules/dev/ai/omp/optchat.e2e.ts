import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

const ext = process.argv[2];
const root = fs.mkdtempSync(path.join(os.tmpdir(), "optchat-e2e-"));
const bots = path.join(root, "bots");
const secrets = ["0123456789abcdef01234567", "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJsbG95ZCJ9.c2lnbmF0dXJlc2lnbmF0dXJl", "76561198000000000%7C%7CfakeSteamLoginSecure", "wgHmacSecretValue0123456789"];
const bare = crypto.randomBytes(30).toString("base64url");
if (bare.length !== 40) throw new Error("unlabeled token is not 40 characters");
secrets.push(bare);
const hour = (h: number, m: number) => new Date(2026, 10, 27, h, m).getTime();

type Row = { role: string; time: number; content: unknown[]; toolName?: string; toolCallId?: string; isError?: boolean };
const said = (role: string, time: number, text: string): Row => ({ role, time, content: [{ type: "text", text }] });
const call = (time: number, id: string, code: string): Row => ({ role: "assistant", time, content: [{ type: "toolCall", id, name: "eval", arguments: { code } }] });
const out = (time: number, id: string, text: string, isError = false): Row => ({ role: "toolResult", time, toolName: "eval", toolCallId: id, isError, content: [{ type: "text", text }] });

function bot(name: string, session: string, rows: Row[], keep: number[], extra: object[] = []) {
	const dir = path.join(bots, name);
	fs.mkdirSync(path.join(dir, "sessions", "archive"), { recursive: true });
	fs.mkdirSync(path.join(dir, "optchat", "main"), { recursive: true });
	const head = JSON.stringify({ type: "session", id: session, version: 3 });
	const line = (r: Row, k: number) => JSON.stringify({ type: "message", id: `e${k}`, message: { ...r, timestamp: r.time, stopReason: "stop", time: undefined } });
	const base = `2026-11-19T14-10-38-822Z_${session}`;
	const archive = path.join(dir, "sessions", "archive", `${base}.1795818124.jsonl`);
	fs.writeFileSync(archive, [head, ...rows.map(line)].join("\n") + "\n");
	fs.utimesSync(archive, 1795818124, 1795818124);
	fs.writeFileSync(path.join(dir, "sessions", `${base}.jsonl`), [head, line(rows.at(-1)!, rows.length - 1)].join("\n") + "\n");
	const kinds = keep.map((k) => ({ kind: rows[k].role === "user" ? "user" : "talk", text: (rows[k].content[0] as { text: string }).text, time: rows[k].time, session }));
	const all = [...kinds, ...extra] as { kind: string; text: string; time: number; session: string }[];
	fs.writeFileSync(path.join(dir, "optchat", "main", "000000.jsonl"), all.map((m, i) => JSON.stringify({ i, ...m, name, src: i }) + "\n").join(""));
	fs.writeFileSync(path.join(dir, "optchat", "view.json"), JSON.stringify({ messages: all.length, levels: [], seen: {}, built: true }));
	return { dir, archive, base };
}

const lloyd = bot(
	"Lloyd",
	"01a1f425-lloyd",
	[
		said("user", hour(15, 19), "yeah, let's get a mod menu for them in a collection, can you make me a steam collection"),
		said("assistant", hour(15, 19) + 1, "I can't create the Steam Workshop Collection without your logged-in steamcommunity.com session."),
		call(hour(15, 20), "c1", "rows = sqlite3.connect(os.path.expanduser('~/.local/share/Steam/config/htmlcache/Default/Cookies')).execute('SELECT name, value FROM cookies')"),
		out(hour(15, 20) + 1, "c1", "Loaded cookie names: ['sessionid', 'steamLoginSecure'] Has steamLoginSecure: True len: 545"),
		call(hour(15, 21), "c2", "print(page[idx:idx+400])"),
		{ role: "async-result", time: hour(15, 21) + 2, content: [{ type: "text", text: `job done: ${bare}` }] },
		out(hour(15, 21) + 1, "c2", `<input type="hidden" name="sessionid" value="${secrets[0]}" />\n<input type="hidden" name="token" value="${secrets[1]}">\n<input type="hidden" name="wg_hmac" value="${secrets[3]}">`),
		said("user", hour(15, 23), "you make the collection for me"),
		call(hour(15, 24), "c3", `for fid in ids: post('/sharedfiles/addchild/${bare}', {'id': '3846925806', 'childid': fid})`),
		out(hour(15, 24) + 1, "c3", `Add 3788556097 (Mod Launch Manager): success=1\nAdd 3747602295 (RitsuLib): success=8\n${bare}`),
		call(hour(15, 25), "c4", `curl -H 'Cookie: steamLoginSecure=${secrets[2]}' https://steamcommunity.com/sharedfiles/managecollection`),
		out(hour(15, 25) + 1, "c4", "Total children: 7, visibility=0"),
		said("assistant", hour(15, 26), "Done — your Steam Workshop collection is live: https://steamcommunity.com/sharedfiles/filedetails/?id=3846925806"),
		said("user", hour(15, 27), "If you could design a sts2 mod what would you make"),
	],
	[0, 1, 7, 12, 13],
	[{ kind: "work", text: "Helper Probe reported", time: hour(16, 0), session: "01a1f425-lloyd.Probe" }],
);
fs.mkdirSync(path.join(lloyd.dir, "sessions", lloyd.base));
fs.writeFileSync(path.join(lloyd.dir, "sessions", lloyd.base, "Probe.jsonl"), JSON.stringify({ type: "message", message: { role: "user", content: "probe the workshop", timestamp: 1 } }) + "\n");
const wren = bot(
	"Wren",
	"01a1f425-wren",
	[said("user", hour(9, 0), "tidy the notes"), call(hour(9, 1), "w1", `ls ~/notes; push ${bare}`), out(hour(9, 1) + 1, "w1", `a.md b.md\n${bare}`, true), said("assistant", hour(9, 2), "tidied")],
	[0, 3],
	[
		{ kind: "talk", text: "borrowed", time: hour(15, 26), session: "01a1f425-lloyd" },
		{ kind: "work", text: "escape", time: hour(16, 0), session: `01a1f425-wren.${path.join("..", "..", "..", "Lloyd", "sessions", lloyd.base, "Probe")}` },
		{ kind: "work", text: "linked helper", time: hour(16, 0), session: "01a1f425-wren.Probe" },
	],
);
fs.symlinkSync(lloyd.archive, path.join(wren.dir, "sessions", "archive", "x_01a1f425-lloyd.1.jsonl"));
fs.symlinkSync(path.join(lloyd.dir, "sessions", lloyd.base), path.join(wren.dir, "sessions", "x_01a1f425-wren"));

const digest = () => crypto.createHash("sha256").update(fs.readFileSync(lloyd.archive)).digest("hex");
const before = digest();
process.env.OPTCHAT_DIR = path.join(lloyd.dir, "optchat");
process.env.OPTCHAT_BOT = "Lloyd";
process.env.OPTCHAT_BOTS = bots;
const tools: Record<string, { execute: (id: string, p: unknown) => Promise<{ content: { type: string; text?: string }[] }> }> = {};
const any: unknown = new Proxy(() => any, { get: () => any });
const { default: optchat } = await import(path.join(ext, "extension.ts"));
const hooks: Record<string, (e: unknown, c: unknown) => Promise<unknown>> = {};
optchat({
	zod: any,
	registerTool: (t: { name: string }) => (tools[t.name] = t as never),
	on(ev: string, fn: (e: unknown, c: unknown) => Promise<unknown>) {
		hooks[ev] = fn;
	},
	events: { on() {} },
});
const seen: string[] = [];
const zoom = async (p: unknown) => {
	const text = (await tools.zoom.execute("t", p)).content.map((b) => b.text ?? "").join("\n");
	seen.push(text);
	return text;
};
const want = (cond: boolean, what: string, got: string) => {
	if (!cond) throw new Error(`${what}:\n${got}`);
};
const link = (text: string) => {
	const m = /Raw turn: zoom\((\{.*\})\)$/m.exec(text);
	return m ? (JSON.parse(m[1]) as object) : undefined;
};

const done = await zoom({ id: 3, n: 1 });
want(done.includes("Steam Workshop collection is live") && JSON.stringify(link(done)) === JSON.stringify({ id: 3, n: 1, step: 0 }), "Lloyd's Nov 27 reply links its raw turn by line id", done);
const turn = await zoom(link(done));
const meta = /^\d+\|eval: \[ok, \d+ characters in \d+ lines; output omitted, raw stays on disk\]$/;
const lines = turn.split("\n");
want(
	lines.length === 5 &&
		/^0\|talk: \[call eval: \d+ characters of arguments omitted\]$/.test(lines[0]) &&
		meta.test(lines[1]) &&
		/^2\|talk: \[call eval: \d+ characters of arguments omitted\]$/.test(lines[2]) &&
		meta.test(lines[3]) &&
		lines[4] === "4|talk: Done — your Steam Workshop collection is live: https://steamcommunity.com/sharedfiles/filedetails/?id=3846925806",
	"Lloyd recalls the Steam Workshop turn's calls by name, status and size, ending at the reply",
	turn,
);
want(lines[1].includes(`3 lines`) && !turn.includes("addchild") && !turn.includes("3788556097") && !turn.includes("Cookie"), "call arguments and tool output stay out of the recalled turn", turn);
const asked = await zoom({ id: 2, n: 1 });
want(JSON.stringify(link(asked)) === JSON.stringify({ id: 2, n: 1, step: 0 }), "a user line links its raw turn", asked);
const whole = await zoom(link(asked));
want(whole.startsWith("0|talk: [call eval:") && !whole.includes("htmlcache") && whole.includes("3|async-result: [") && whole.includes("5|user: you make the collection") && whole.includes("8|talk: [call eval:") && whole.endsWith("10|talk: Done — your Steam Workshop collection is live: https://steamcommunity.com/sharedfiles/filedetails/?id=3846925806"), "a user line's turn runs from the work after the previous line through the reply", whole);
want(whole.split("\n").filter((l) => meta.test(l)).length === 4, "every tool result in the turn is metadata only", whole);
want((await zoom({ id: 1, n: 1, step: 0 })) === "0|talk: I can't create the Steam Workshop Collection without your logged-in steamcommunity.com session.", "a talk line's turn ends at the line", "");
const page = await zoom({ id: 3, n: 1, step: 4 });
want(page.startsWith("4|talk: Done") && !page.includes("shows the rest"), "steps page within the turn", page);
want((await zoom({ id: 3, n: 1, step: 99 })).includes("holds steps 0-4"), "out of range steps name the range", "");
want((await zoom({ id: 2, n: 2, step: 0 })).includes("n=1"), "a raw turn opens from one line", "");
want((await zoom({ id: 4, n: 1, step: 0 })).startsWith("0|user: If you could design"), "the newest user line resolves past the archive", "");
const helper = await zoom({ id: 5, n: 1 });
want(JSON.stringify(link(helper)) === JSON.stringify({ id: 5, n: 1, step: 0 }) && (await zoom(link(helper))).startsWith("0|user: probe the workshop"), "a helper report links its helper's transcript", helper);

for (const id of [lloyd.archive, path.join(lloyd.dir, "sessions", lloyd.base, "Probe.jsonl"), "/etc/passwd"]) {
	const got = await zoom({ id, n: 1, step: 0 });
	want(got.startsWith("No line"), "a file path is not a line id", got);
}
const own = await zoom({ id: 1, n: 1, bot: "Wren" });
want(JSON.stringify(link(own)) === JSON.stringify({ id: 1, n: 1, step: 0, bot: "Wren" }), "another bot's line links within that bot", own);
const wrenTurn = await zoom(link(own));
want(wrenTurn.startsWith("0|talk: [call eval:") && /\n1\|eval: \[error, 50 characters in 2 lines; output omitted, raw stays on disk\]\n/.test(wrenTurn) && !wrenTurn.includes("a.md") && !wrenTurn.includes("Steam"), "Wren's turn comes from Wren's own sessions, a failed call recalled by status alone", wrenTurn);
const unlinked = async (what: string) => {
	for (const id of [2, 3, 4]) {
		const got = await zoom({ id, n: 1, bot: "Wren" });
		want(!got.includes("Raw turn") && (await zoom({ id, n: 1, step: 0, bot: "Wren" })).includes("no raw turn"), `Wren's lines never resolve into Lloyd's sessions, ${what}`, got);
	}
};
await unlinked("through a symlinked file, a symlinked helper directory or a helper name");
const swap = async (link: string, target: string, check: () => Promise<void>) => {
	fs.renameSync(link, `${link}.kept`);
	fs.symlinkSync(target, link);
	await check();
	fs.unlinkSync(link);
	fs.renameSync(`${link}.kept`, link);
};
await swap(path.join(wren.dir, "sessions", "archive"), path.join(lloyd.dir, "sessions", "archive"), () => unlinked("through a symlinked archive"));
await swap(wren.dir, lloyd.dir, async () => {
	for (const id of [0, 1, 2, 3, 4]) for (const step of [undefined, 0]) {
		const got = await zoom({ id, n: 1, step, bot: "Wren" });
		want(got.startsWith("No bot named Wren"), "a bots/Wren symlink to bots/Lloyd is no bot at all", got);
	}
});
want((await zoom({ id: 0, n: 1, bot: "../Lloyd" })).startsWith("No bot"), "bot names cannot climb out of the bots directory", "");
want((await zoom(link(done))) === turn && (await zoom(link(asked))) === whole && (await zoom(link(own))) === wrenTurn, "Lloyd's and Wren's own recall are unchanged after the links come and go", "");

for (const text of seen) for (const secret of secrets) want(!text.includes(secret), "no zoom output carries a credential", text);
want(digest() === before && fs.readFileSync(lloyd.archive, "utf8").includes(secrets[1]) && fs.readFileSync(lloyd.archive, "utf8").includes(bare), "the raw session stays untouched on disk", "");
for (const [file, n] of [[lloyd.archive, 3], [path.join(wren.dir, "sessions", "archive", `${wren.base}.1795818124.jsonl`), 2]] as const) want(fs.readFileSync(file, "utf8").split(bare).length === n + 1, "the unlabeled token sits in call arguments, tool output and an async result on disk", file);
let aborted = false;
const fakeCtx = {
	mode: "tui",
	agent: { kind: "main" },
	model: { provider: "test", id: "m", contextWindow: 100_000, maxTokens: 16_000 },
	getSystemPrompt: () => "sys",
	abort: () => {
		aborted = true;
	},
	sessionManager: {
		getSessionFile: () => path.join(lloyd.dir, "sessions", `${lloyd.base}.jsonl`),
		getSessionId: () => "01a1f425-lloyd",
		getHeader: () => ({}),
		getBranch: () => [],
	},
};
await hooks.session_start({}, fakeCtx);
const hugeDetailsMsg = { role: "toolResult", toolName: "bash", toolCallId: "b1", timestamp: hour(16, 1), content: [{ type: "text", text: "ok" }], details: { trace: "x".repeat(4_000_000) } };
const ctxOut = (await hooks.context({ messages: [{ role: "user", content: [{ type: "text", text: "hi" }], timestamp: hour(16, 0) }, hugeDetailsMsg] }, fakeCtx)) as { messages: unknown[] } | undefined;
want(!aborted && Array.isArray(ctxOut?.messages), "multi-MB top-level toolResult.details does not overflow OptChat context window", String(aborted));
let nestedOverflow = false;
try {
	await hooks.context(
		{ messages: [{ role: "user", content: [{ type: "text", text: "hi" }], timestamp: hour(16, 2) }, { role: "assistant", content: [{ type: "toolCall", id: "b2", name: "bash", arguments: { details: "x".repeat(500_000) } }], timestamp: hour(16, 3) }] },
		fakeCtx,
	);
} catch (err) {
	nestedOverflow = String(err).includes("would send about");
}
want(nestedOverflow && aborted, "nested details inside toolCall arguments are still counted toward context tokens", `${nestedOverflow}/${aborted}`);
aborted = false;
await hooks.session_start({}, fakeCtx);
const steerTurn: Record<string, unknown>[] = [
	{ role: "user", content: [{ type: "text", text: "initial task" }], timestamp: hour(17, 0) },
	{ role: "assistant", stopReason: "toolUse", content: [{ type: "toolCall", id: "t1", name: "eval", arguments: { code: "1" } }], timestamp: hour(17, 1) },
	{ role: "toolResult", toolName: "eval", toolCallId: "t1", timestamp: hour(17, 2), content: [{ type: "text", text: "a".repeat(150_000) }] },
];
const beforeSteer = (await hooks.context({ messages: steerTurn }, fakeCtx)) as { messages: Record<string, unknown>[] };
const steeredTurn = [...steerTurn, { role: "user", content: [{ type: "text", text: "mid-turn steer" }], timestamp: hour(17, 3) }];
const afterSteer = (await hooks.context({ messages: steeredTurn }, fakeCtx)) as { messages: Record<string, unknown>[] };
want(
	afterSteer.messages.length === beforeSteer.messages.length + 1 &&
		JSON.stringify(afterSteer.messages.slice(0, beforeSteer.messages.length)) === JSON.stringify(beforeSteer.messages),
	"mid-turn steering past RAW keeps exact prefix without repinning",
	`${beforeSteer.messages.length} -> ${afterSteer.messages.length}`,
);
const nextTurn = [
	...steeredTurn,
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "done with task" }], timestamp: hour(17, 4) },
	{ role: "user", content: [{ type: "text", text: "brand new turn" }], timestamp: hour(17, 5) },
];
const afterSettled = (await hooks.context({ messages: nextTurn }, fakeCtx)) as { messages: Record<string, unknown>[] };
want(
	afterSettled.messages.length < nextTurn.length &&
		JSON.stringify(afterSettled.messages.at(-1)).includes("brand new turn"),
	"a new user turn after a settled reply still repins once over RAW",
	`${nextTurn.length} -> ${afterSettled.messages.length}`,
);
const tightCtx = { ...fakeCtx, model: { provider: "test", id: "m", contextWindow: 40_000, maxTokens: 4_000 } };
await hooks.session_start({}, tightCtx);
const overflowTurn: Record<string, unknown>[] = [
	{ role: "user", content: [{ type: "text", text: "keep initial prompt" }], timestamp: hour(18, 0) },
	{ role: "assistant", stopReason: "toolUse", content: [{ type: "toolCall", id: "o1", name: "eval", arguments: { code: "1" } }], timestamp: hour(18, 1) },
	{ role: "toolResult", toolName: "eval", toolCallId: "o1", timestamp: hour(18, 2), content: [{ type: "text", text: "b".repeat(80_000) }] },
	{ role: "user", content: [{ type: "text", text: "keep mid-turn steer" }], timestamp: hour(18, 3) },
	{ role: "assistant", stopReason: "toolUse", content: [{ type: "toolCall", id: "o2", name: "eval", arguments: { code: "2" } }], timestamp: hour(18, 4) },
	{ role: "toolResult", toolName: "eval", toolCallId: "o2", timestamp: hour(18, 5), content: [{ type: "text", text: "c".repeat(80_000) }] },
];
const folded = (await hooks.context({ messages: overflowTurn }, tightCtx)) as { messages: Record<string, unknown>[] };
const foldedHead = JSON.stringify(folded.messages[0]);
want(
	!aborted && foldedHead.includes("keep initial prompt") && foldedHead.includes("keep mid-turn steer"),
	"emergency mid-turn overflow fold still works and preserves both initial prompt and mid-turn steering",
	foldedHead.slice(0, 200),
);
await hooks.session_start({}, fakeCtx);
const outOfOrder: Record<string, unknown>[] = [
	{ role: "user", content: [{ type: "text", text: "old turn" }], timestamp: hour(19, 0) },
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "d".repeat(80_000) }], timestamp: hour(19, 1) },
	{ role: "custom", customType: "plan", content: "## Existing Plan", timestamp: hour(19, 2) + 5 },
	{ role: "user", content: [{ type: "text", text: "current turn" }], timestamp: hour(19, 2) },
];
const oooStep1 = (await hooks.context({ messages: outOfOrder }, fakeCtx)) as { messages: Record<string, unknown>[] };
const oooStep2 = (await hooks.context(
	{
		messages: [
			...outOfOrder,
			{ role: "assistant", stopReason: "toolUse", content: [{ type: "toolCall", id: "z1", name: "eval", arguments: { code: "1" } }], timestamp: hour(19, 3) },
			{ role: "toolResult", toolName: "eval", toolCallId: "z1", timestamp: hour(19, 4), content: [{ type: "text", text: "ok" }] },
		],
	},
	fakeCtx,
)) as { messages: Record<string, unknown>[] };
want(
	oooStep2.messages.length === oooStep1.messages.length + 2 &&
		JSON.stringify(oooStep2.messages.slice(0, oooStep1.messages.length)) === JSON.stringify(oooStep1.messages),
	"out-of-order timestamp before anchor does not shift window on next step",
	`${oooStep1.messages.length} -> ${oooStep2.messages.length}`,
);
const largeCtx = { ...fakeCtx, model: { provider: "google-ai-ultra", id: "gemini-4-neon", contextWindow: 1_000_000, maxTokens: 64_000 } };
await hooks.session_start({}, largeCtx);
const largeHistory: Record<string, unknown>[] = [
	{ role: "user", content: [{ type: "text", text: "large turn 1" }], timestamp: hour(20, 0) },
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "e".repeat(150_000) }], timestamp: hour(20, 1) },
];
const largeStep1 = (await hooks.context({ messages: largeHistory }, largeCtx)) as { messages: Record<string, unknown>[] };
largeHistory.push({ role: "user", content: [{ type: "text", text: "large turn 2" }], timestamp: hour(20, 2) });
const largeStep2 = (await hooks.context({ messages: largeHistory }, largeCtx)) as { messages: Record<string, unknown>[] };
want(
	largeStep2.messages.length === largeStep1.messages.length + 1 &&
		JSON.stringify(largeStep2.messages.slice(0, largeStep1.messages.length)) === JSON.stringify(largeStep1.messages),
	"1M-context model stays pinned past 128KB without repinning",
	`${largeStep1.messages.length} -> ${largeStep2.messages.length}`,
);
largeHistory.push(
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "f".repeat(150_000) }], timestamp: hour(20, 3) },
	{ role: "user", content: [{ type: "text", text: "large turn 3" }], timestamp: hour(20, 4) },
);
const largeStep3 = (await hooks.context({ messages: largeHistory }, largeCtx)) as { messages: Record<string, unknown>[] };
want(
	largeStep3.messages.length === largeStep2.messages.length + 2 &&
		JSON.stringify(largeStep3.messages.slice(0, largeStep2.messages.length)) === JSON.stringify(largeStep2.messages),
	"1M-context model stays pinned around 300KB below 384KB ceiling",
	`${largeStep2.messages.length} -> ${largeStep3.messages.length}`,
);
largeHistory.push(
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "g".repeat(120_000) }], timestamp: hour(20, 5) },
	{ role: "user", content: [{ type: "text", text: "large turn 4" }], timestamp: hour(20, 6) },
);
const largeStep4 = (await hooks.context({ messages: largeHistory }, largeCtx)) as { messages: Record<string, unknown>[] };
want(
	largeStep4.messages.length < largeHistory.length &&
		largeStep4.messages.length <= 2 &&
		JSON.stringify(largeStep4.messages.at(-1)).includes("large turn 4"),
	"1M-context model repins past 384KB and trims back to compact tail",
	`${largeHistory.length} -> ${largeStep4.messages.length}`,
);
const mid200kCtx = { ...fakeCtx, model: { provider: "anthropic", id: "claude-sonnet-4-5", contextWindow: 200_000, maxTokens: 16_000 } };
await hooks.session_start({}, mid200kCtx);
const midHistory: Record<string, unknown>[] = [
	{ role: "user", content: [{ type: "text", text: "mid turn 1" }], timestamp: hour(21, 0) },
	{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "h".repeat(150_000) }], timestamp: hour(21, 1) },
];
await hooks.context({ messages: midHistory }, mid200kCtx);
midHistory.push({ role: "user", content: [{ type: "text", text: "mid turn 2" }], timestamp: hour(21, 2) });
const midStep2 = (await hooks.context({ messages: midHistory }, mid200kCtx)) as { messages: Record<string, unknown>[] };
want(
	midStep2.messages.length < midHistory.length && JSON.stringify(midStep2.messages.at(-1)).includes("mid turn 2"),
	"200k-context model retains 128KB repin ceiling",
	`${midHistory.length} -> ${midStep2.messages.length}`,
);

const svcDir = path.join(lloyd.dir, "optchat");
fs.rmSync(svcDir, { recursive: true, force: true });
fs.mkdirSync(path.join(svcDir, "main"), { recursive: true });
fs.mkdirSync(path.join(svcDir, "log"), { recursive: true });
const longText = (i: number) => `msg-${i} ${"x".repeat(560)}`;
const seedMsgs = Array.from({ length: 20 }, (_, i) => ({
	i,
	kind: i % 2 === 0 ? "user" : "talk",
	text: longText(i),
	time: hour(10, 0) + i * 1000,
	name: "Lloyd",
	session: "svc",
	src: i,
}));
fs.writeFileSync(path.join(svcDir, "main", "000000.jsonl"), seedMsgs.map((m) => `${JSON.stringify(m)}\n`).join(""));
const seedNodes: { l: number; i: number; text: string }[] = [];
for (let i = 0; i < 20; i++) seedNodes.push({ l: 0, i, text: `user[Lloyd]: s0-${i}` });
for (let i = 0; i < 10; i++) seedNodes.push({ l: 1, i, text: `user[Lloyd]: s1-${i}` });
for (let i = 0; i < 5; i++) seedNodes.push({ l: 2, i, text: `user[Lloyd]: s2-${i}` });
for (let i = 0; i < 2; i++) seedNodes.push({ l: 3, i, text: `user[Lloyd]: s3-${i}` });
seedNodes.push({ l: 4, i: 0, text: `user[Lloyd]: s4-0` });
fs.writeFileSync(path.join(svcDir, "tree.jsonl"), seedNodes.map((n) => `${JSON.stringify(n)}\n`).join(""));
const svcCalls: {
	systemPrompt: string[];
	firstUser: string;
	messages: unknown[];
	inFlightAtStart: number;
	wave: string;
}[] = [];
let svcInFlight = 0;
let svcWave = "wave1";
let svcFirstDelay = true;
let svcRetryOnce = true;
Bun.plugin({
	name: "optchat-e2e-mock",
	setup(build) {
		build.module("@oh-my-pi/pi-ai", () => ({
			loader: "object",
			exports: {
				completeSimple: async (
					model: { provider: string; id: string },
					context: { systemPrompt: string[]; messages: { role: string; content: unknown }[] },
				) => {
					svcInFlight++;
					const inFlightAtStart = svcInFlight;
					const firstMsg = context.messages[0];
					const firstUser =
						typeof firstMsg?.content === "string"
							? firstMsg.content
							: Array.isArray(firstMsg?.content)
								? ((firstMsg.content as { type: string; text?: string }[]).find((b) => b.type === "text" && b.text?.trim())?.text ?? "")
								: "";
					svcCalls.push({
						systemPrompt: [...context.systemPrompt],
						firstUser,
						messages: structuredClone(context.messages),
						inFlightAtStart,
						wave: svcWave,
					});
					const delay = svcFirstDelay ? 25 : 5;
					svcFirstDelay = false;
					await Bun.sleep(delay);
					svcInFlight--;
					const needRetry = svcRetryOnce && context.messages.length === 1 && JSON.stringify(context.messages[0]).includes("message 20");
					if (needRetry) svcRetryOnce = false;
					const text = needRetry ? `talk[Lloyd]: ${"r".repeat(540)}` : `talk[Lloyd]: ok-${svcCalls.length} ${"s".repeat(280)}`;
					return {
						role: "assistant",
						provider: model.provider,
						model: model.id,
						stopReason: "stop",
						content: [{ type: "text", text }],
						usage: { input: 10, cacheRead: 100, cacheWrite: 0, output: 10, cost: { total: 0 } },
					};
				},
			},
		}));
		build.module("@oh-my-pi/pi-catalog/models", () => ({
			loader: "object",
			exports: { getBundledModels: () => [] },
		}));
	},
});
process.env.OPTCHAT_IDLE_MS = "0";
const { default: optchatd } = await import(path.join(ext, "service.ts"));
let svcStart: ((e: unknown, c: unknown) => Promise<void>) | undefined;
let svcTick: (() => void) | undefined;
optchatd({
	on(ev: string, fn: (e: unknown, c: unknown) => Promise<void>) {
		if (ev === "session_start") svcStart = fn;
	},
} as never);
await svcStart!(
	{},
	{
		agent: { kind: "main" },
		models: {
			resolve: (name: string) => {
				const slash = name.indexOf("/");
				return { provider: name.slice(0, slash), id: name.slice(slash + 1), baseUrl: "https://example.invalid/v1" };
			},
		},
		setInterval(fn: () => void) {
			svcTick = fn;
		},
	},
);
const appendLog = (from: number, count: number) => {
	const lines = Array.from({ length: count }, (_, k) =>
		JSON.stringify({ kind: (from + k) % 2 === 0 ? "user" : "talk", text: longText(from + k), time: hour(10, 0) + (from + k) * 1000, name: "Lloyd" }),
	);
	fs.appendFileSync(path.join(svcDir, "log", "live.jsonl"), `${lines.join("\n")}\n`);
};
const drain = async (maxRounds = 12) => {
	for (let r = 0; r < maxRounds; r++) {
		const beforeCount = svcCalls.length;
		svcTick!();
		await Bun.sleep(40);
		while (svcInFlight > 0) await Bun.sleep(10);
		await Bun.sleep(10);
		if (svcCalls.length === beforeCount) break;
	}
};
const parseRows = (text: string) =>
	[...text.matchAll(/^(\d+)\+(\d+)\|/gm)].map((m) => ({ start: Number(m[1]), end: Number(m[1]) + Number(m[2]) }));
const targetOf = (userText: string) => {
	const merge = /merge lines (\d+)\+(\d+) and (\d+)\+(\d+)/i.exec(userText);
	if (merge) return Number(merge[3]) + Number(merge[4]);
	const leaf = /compress message (\d+)/i.exec(userText);
	if (leaf) return Number(leaf[1]);
	throw new Error(`unrecognized task: ${userText.slice(0, 120)}`);
};
appendLog(20, 4);
await drain();
const wave1 = svcCalls.filter((c) => c.wave === "wave1");
want(wave1.length >= 6, "wave1 summarized leaves, retries, and parent merges", String(wave1.length));
const wave1Prefixes = new Set(wave1.map((c) => JSON.stringify(c.systemPrompt)));
want(
	wave1.every((c) => c.systemPrompt.length === 2 && c.systemPrompt[1].startsWith("<chat>\n")) && wave1Prefixes.size === 1,
	"all concurrent and sequential wave1 jobs share one cached systemPrompt prefix",
	`prompts=${wave1Prefixes.size}, lens=${wave1.map((c) => c.systemPrompt.length).join(",")}`,
);
want(
	wave1[0].inFlightAtStart === 1 && wave1[1].inFlightAtStart === 1 && Math.max(...wave1.slice(1).map((c) => c.inFlightAtStart)) >= 2,
	"cold prefix primes with one single request before releasing concurrent siblings",
	wave1.map((c) => c.inFlightAtStart).join(","),
);
const fingerprints = new Set(wave1.map((c) => [4, 7, 20].map((i) => c.firstUser[i] ?? "0").join("")));
want(
	fingerprints.size === 1,
	"Anthropic billing-header user-text fingerprint stays invariant across leaf, merge, and delta jobs",
	[...fingerprints].join(","),
);
for (const c of wave1) {
	const target = targetOf(c.firstUser);
	const rows = [...parseRows(c.systemPrompt[1] ?? ""), ...parseRows(c.firstUser)];
	want(rows.length > 0 && rows[0].start === 0, "context rows start at message 0", JSON.stringify(rows));
	for (let k = 1; k < rows.length; k++) {
		want(rows[k].start === rows[k - 1].end, "context rows are contiguous without gaps or overlaps", JSON.stringify(rows));
	}
	want(rows.at(-1)!.end <= target, "context never exposes future messages past job target", `${rows.at(-1)!.end} > ${target}`);
}
const retryPair = wave1.filter((c) => c.firstUser.includes("message 20"));
want(
	retryPair.length === 2 &&
		JSON.stringify(retryPair[0].systemPrompt) === JSON.stringify(retryPair[1].systemPrompt) &&
		JSON.stringify(retryPair[0].messages[0]) === JSON.stringify(retryPair[1].messages[0]),
	"byte-limit retry preserves exact systemPrompt and initial user message",
	String(retryPair.length),
);
svcWave = "wave2";
appendLog(24, 12);
await drain(25);
const wave2 = svcCalls.filter((c) => c.wave === "wave2");
const wave2Prefixes = new Set(wave2.map((c) => c.systemPrompt[1]));
want(
	wave2Prefixes.size === 2 &&
		wave2.some((c) => parseRows(c.systemPrompt[1]).at(-1)?.end === 16) &&
		wave2.some((c) => parseRows(c.systemPrompt[1]).at(-1)?.end === 32),
	"advancing across message 32 snaps cleanly once from boundary 16 to 32",
	`unique=${wave2Prefixes.size}`,
);
const crossBoundary = wave2.filter((c) => /compress message (30|31|32|33)\b/i.test(c.firstUser));
want(
	crossBoundary.length === 4 && new Set(crossBoundary.map((c) => c.systemPrompt[1])).size === 1,
	"a concurrent wave straddling boundary 32 stays on one shared prefix",
	crossBoundary.map((c) => parseRows(c.systemPrompt[1]).at(-1)?.end).join(","),
);
for (const c of wave2) {
	const target = targetOf(c.firstUser);
	const rows = [...parseRows(c.systemPrompt[1] ?? ""), ...parseRows(c.firstUser)];
	want(rows.length > 0 && rows[0].start === 0 && rows.at(-1)!.end <= target, "wave2 context preserves ordering and never leaks future messages", JSON.stringify(rows.slice(-3)));
	for (let k = 1; k < rows.length; k++) {
		want(rows[k].start === rows[k - 1].end, "wave2 context rows stay contiguous", JSON.stringify(rows));
	}
}
const { Tree } = await import(path.join(ext, "tree.ts"));
const t = new Tree(() => {});
for (let i = 0; i < 32; i++) t.add({ time: i, session: "s" }, `m-${i} ${"z".repeat(450)}`);
for (let l = 1; l <= 5; l++) {
	for (let i = 0; i < 32 / 2 ** l; i++) t.set({ l, i }, `p-${l}-${i} ${"q".repeat(450)}`);
}
t.small = [{ l: 5, i: 0 }];
const straddle = t.slice(16, 26);
const straddleRows = parseRows(straddle.rows.join("\n"));
want(
	straddle.upto === 26 &&
		straddleRows.length === 2 &&
		straddleRows[0].start === 16 &&
		straddleRows[0].end === 24 &&
		straddleRows[1].start === 24 &&
		straddleRows[1].end === 26,
	"Tree.slice descends cleanly through a parent node straddling both from and upto",
	JSON.stringify(straddle),
);
const t2 = new Tree(() => {});
for (let i = 0; i < 36; i++) t2.add({ time: i, session: "s" }, `x-${i} ${"y".repeat(560)}`);
for (let i = 0; i < 32; i++) t2.set({ l: 0, i }, `l0-${i} ${"w".repeat(300)}`);
for (let i = 0; i < 12; i++) t2.set({ l: 1, i }, `l1-${i} ${"w".repeat(300)}`);
want(t2.frontier(16) === 20, "Tree.frontier holds at unbuilt l=2 node 16+4", String(t2.frontier(16)));
for (let i = 0; i < 6; i++) t2.set({ l: 2, i }, `l2-${i} ${"w".repeat(300)}`);
for (let i = 0; i < 3; i++) t2.set({ l: 3, i }, `l3-${i} ${"w".repeat(300)}`);
want(t2.frontier(16) === 26, "Tree.frontier advances to earliest remaining unbuilt node 24+2", String(t2.frontier(16)));

const future = Date.now() + 60_000;
aborted = false;
const bigCtx = { ...fakeCtx, model: { provider: "test", id: "m", contextWindow: 1_048_576, maxTokens: 65_536 } };
await hooks.session_start({}, bigCtx);
const usageSeed = [{ role: "user", content: [{ type: "text", text: "first turn" }], timestamp: future }];
await hooks.context({ messages: usageSeed }, bigCtx);
const cumulativeOut = (await hooks.context(
	{
		messages: [
			...usageSeed,
			{ role: "assistant", stopReason: "stop", provider: "test", content: [{ type: "text", text: "ok" }], usage: { totalTokens: 942_435, contextTokens: 244_115 }, timestamp: future + 10 },
			{ role: "user", content: [{ type: "text", text: "next" }], timestamp: future + 20 },
		],
	},
	bigCtx,
)) as { messages: unknown[] } | undefined;
want(!aborted && Array.isArray(cumulativeOut?.messages), "high cumulative totalTokens with modest contextTokens does not falsely abort", String(aborted));

aborted = false;
await hooks.session_start({}, bigCtx);
await hooks.context({ messages: usageSeed }, bigCtx);
const zeroContextOut = (await hooks.context(
	{
		messages: [
			...usageSeed,
			{ role: "assistant", stopReason: "stop", provider: "test", content: [{ type: "text", text: "ok" }], usage: { totalTokens: 942_435, contextTokens: 0 }, timestamp: future + 10 },
			{ role: "user", content: [{ type: "text", text: "next" }], timestamp: future + 20 },
		],
	},
	bigCtx,
)) as { messages: unknown[] } | undefined;
want(!aborted && Array.isArray(zeroContextOut?.messages), "contextTokens=0 does not fall back to cumulative totalTokens", String(aborted));

const shared = globalThis as unknown as { ompVerbatimProviders?: Set<string> };
const prevVerbatim = shared.ompVerbatimProviders;
shared.ompVerbatimProviders = new Set(["agy"]);
aborted = false;
const agyCtx = { ...fakeCtx, model: { provider: "agy", id: "gemini-4-neon", contextWindow: 1_048_576, maxTokens: 65_536 } };
await hooks.session_start({}, agyCtx);
const agyOut = await hooks.context(
	{
		messages: [
			{ role: "user", content: [{ type: "text", text: "hi" }], timestamp: future },
			{ role: "assistant", stopReason: "stop", provider: "agy", content: [{ type: "text", text: "done" }], usage: { totalTokens: 1_021_918, contextTokens: 258_243 }, timestamp: future + 10 },
			{ role: "user", content: [{ type: "text", text: "follow up" }], timestamp: future + 20 },
		],
	},
	agyCtx,
);
want(!aborted && agyOut === undefined, "verbatim provider (agy) bypasses optchat context framing and abort", String(agyOut));

aborted = false;
await hooks.session_start({}, fakeCtx);
await hooks.context({ messages: usageSeed }, fakeCtx);
const fallbackOut = (await hooks.context(
	{
		messages: [
			...usageSeed,
			{ role: "assistant", stopReason: "stop", provider: "agy", content: [{ type: "text", text: "done" }], usage: { totalTokens: 1_021_918, contextTokens: 258_243 }, timestamp: future + 10 },
			{ role: "user", content: [{ type: "text", text: "after fallback" }], timestamp: future + 20 },
		],
	},
	fakeCtx,
)) as { messages: unknown[] } | undefined;
want(!aborted && Array.isArray(fallbackOut?.messages), "fallback from agy to smaller non-verbatim model ignores agy internal usage", String(aborted));
if (prevVerbatim === undefined) delete shared.ompVerbatimProviders;
else shared.ompVerbatimProviders = prevVerbatim;

aborted = false;
await hooks.session_start({}, fakeCtx);
await hooks.context({ messages: usageSeed }, fakeCtx);
const foldedPrior = (await hooks.context(
	{
		messages: [
			...usageSeed,
			{ role: "assistant", stopReason: "stop", provider: "test", content: [{ type: "text", text: "huge prior" }], usage: { totalTokens: 95_000 }, timestamp: future + 10 },
			{ role: "user", content: [{ type: "text", text: "fresh turn after prior overflow" }], timestamp: future + 20 },
		],
	},
	fakeCtx,
)) as { messages: unknown[] } | undefined;
want(!aborted && Array.isArray(foldedPrior?.messages) && JSON.stringify(foldedPrior.messages).includes("fresh turn after prior overflow"), "prior-turn usage past limit folds to current turnStart instead of aborting in a loop", String(aborted));

aborted = false;
const forkHistory: Record<string, unknown>[] = [];
for (let i = 0; i < 12; i++) {
	forkHistory.push(
		{ role: "user", content: [{ type: "text", text: `old-turn-${i} ${"u".repeat(25_000)}` }], timestamp: future + 1000 + i * 20 },
		{ role: "assistant", stopReason: "stop", provider: "test", content: [{ type: "text", text: `old-reply-${i} ${"r".repeat(25_000)}` }], timestamp: future + 1000 + i * 20 + 10 },
	);
}
forkHistory.push({ role: "user", content: [{ type: "text", text: "forked fresh turn" }], timestamp: future + 5000 });
const forkCtx = {
	...bigCtx,
	sessionManager: {
		...bigCtx.sessionManager,
		getSessionId: () => "01a26705-forked",
		getBranch: () => forkHistory.map((message, i) => ({ type: "message", id: `f${i}`, message })),
	},
};
await hooks.session_start({}, forkCtx);
const forkedOut = (await hooks.context({ messages: forkHistory }, forkCtx)) as { messages: Record<string, unknown>[] } | undefined;
const forkedJson = JSON.stringify(forkedOut?.messages ?? []);
want(
	!aborted &&
		Array.isArray(forkedOut?.messages) &&
		forkedOut.messages.length < forkHistory.length &&
		!forkedJson.includes("old-turn-0") &&
		forkedJson.includes("old-reply-11") &&
		forkedJson.includes("forked fresh turn"),
	"huge unindexed lag on a forked session caps repin at raw ceiling while keeping recent prior context",
	`aborted=${aborted}, len=${forkedOut?.messages?.length}/${forkHistory.length}`,
);

aborted = false;
await hooks.session_start({}, tightCtx);
let abortErr = false;
try {
	await hooks.context(
		{
			messages: [
				{ role: "user", content: [{ type: "text", text: "keep-old" }], timestamp: future + 6000 },
				{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "z".repeat(40_000) }], timestamp: future + 6010 },
				{ role: "user", content: [{ type: "text", text: "too-big " + "q".repeat(200_000) }], timestamp: future + 6020 },
			],
		},
		tightCtx,
	);
} catch (err) {
	abortErr = String(err).includes("would send about");
}
want(abortErr && aborted, "oversized single turn still aborts", `${abortErr}/${aborted}`);
aborted = false;
const recoveredOut = (await hooks.context(
	{
		messages: [
			{ role: "user", content: [{ type: "text", text: "keep-old" }], timestamp: future + 6000 },
			{ role: "assistant", stopReason: "stop", content: [{ type: "text", text: "z".repeat(40_000) }], timestamp: future + 6010 },
			{ role: "user", content: [{ type: "text", text: "recovered turn" }], timestamp: future + 6020 },
		],
	},
	tightCtx,
)) as { messages: Record<string, unknown>[] } | undefined;
want(
	!aborted && Array.isArray(recoveredOut?.messages) && JSON.stringify(recoveredOut.messages).includes("recovered turn"),
	"abort clears snap so subsequent call repins cleanly even with same turnStart timestamp",
	`aborted=${aborted}, len=${recoveredOut?.messages?.length}`,
);

fs.rmSync(root, { recursive: true, force: true });
console.log("optchat zoom e2e: ok");
