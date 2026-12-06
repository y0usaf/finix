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
fs.rmSync(root, { recursive: true, force: true });
console.log("optchat zoom e2e: ok");
