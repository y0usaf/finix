import { randomUUID } from "node:crypto";
import { appendFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { type AgentDefinition, type ExtensionAPI, type ExtensionContext, runSubprocess } from "@oh-my-pi/pi-coding-agent";

type Option = { label: string; detail?: string };
type AskKind = "decision" | "approval";
type Answer = { by: "user" | "goldfish"; choice: number | null; label?: string; text?: string; reason?: string; ts: string };
type Item = {
	v: 1;
	id: string;
	bot: string;
	created: string;
	ts: string;
	kind: "question" | "report";
	ask?: AskKind;
	question: string;
	options: Option[];
	recommended: number | null;
	context?: string;
	status: "pending" | "explaining" | "answered" | "unread";
	explain_rounds?: number;
	answer?: Answer;
	advice?: Answer;
	ref?: string[];
};
type Params = { kind: AskKind; question: string; options: Option[]; recommended: number; context?: string };

const GOLDFISH = "Ask a Goldfish instead";
const EXPLAIN = "Explain with more context";
const EXPLAIN_CAP = 2;

const SCHEMA = {
	type: "object",
	additionalProperties: false,
	required: ["kind", "question", "options", "recommended"],
	properties: {
		kind: { type: "string", enum: ["decision", "approval"], description: "approval: permission for an action; decision: anything else" },
		question: { type: "string", minLength: 1, description: "exactly one question" },
		options: {
			type: "array",
			minItems: 2,
			maxItems: 8,
			items: {
				type: "object",
				additionalProperties: false,
				required: ["label"],
				properties: { label: { type: "string", minLength: 1 }, detail: { type: "string" } },
			},
		},
		recommended: { type: "integer", minimum: 0, description: "0-based index into options" },
		context: { type: "string", description: "what the user needs to answer without the chat" },
	},
};

const GOLDFISH_OUTPUT = {
	type: "object",
	additionalProperties: false,
	required: ["choice", "reason"],
	properties: { choice: { type: "integer", minimum: -1 }, reason: { type: "string" } },
};

const GOLDFISH_PROMPT = [
	"You are Goldfish, a blind, zero-history advisor. You see one question, its numbered options and the asker's context; nothing else.",
	"Use read and grep only to check facts the context points at. You cannot act and your answer authorizes nothing.",
	"Return the 0-based index of the option you would pick (-1 if none is sound) and the reason in at most three sentences.",
].join("\n");

const escape = (s: string) => Bun.escapeHTML(s);
const text = (s: string): { content: { type: "text"; text: string }[] } => ({ content: [{ type: "text", text: s }] });
type Details = { answers?: unknown; timedOut?: boolean; detached?: boolean };
type Result = { content: { type: string; text?: string }[]; details?: Details };
const bodyOf = (result: Result) => result.content.find(c => c.type === "text")?.text ?? "";

function formHtml(item: Item): string {
	const radios = [
		...item.options.map((o, i) => [`opt:${i}`, `${o.label}${i === item.recommended ? " (recommended)" : ""}${o.detail ? ` — ${o.detail}` : ""}`, i === item.recommended && item.ask !== "approval"]),
		["ask:goldfish", GOLDFISH, false],
		["ask:explain", EXPLAIN, false],
	] as [string, string, boolean][];
	const intro = [item.ask === "approval" ? "Approval needed." : "", item.context ?? ""].filter(Boolean).map(p => `<p>${escape(p)}</p>`).join("");
	const inputs = radios.map(([v, l, c]) => `<label><input type="radio" name="choice" value="${v}"${c ? " checked" : ""}> ${escape(l)}</label>`).join("");
	return `<form>${intro}<fieldset><legend>${escape(item.question)}</legend>${inputs}</fieldset></form>`;
}

export default function askInbox(pi: ExtensionAPI): void {
	const bot = process.env.OMP_BOT_NAME;
	const state = process.env.OMP_BOT_STATE;
	if (!bot || !state) return;
	const file = join(state, "bots", bot, "inbox.jsonl");
	const items = new Map<string, Item>();
	const turnAsks = new Set<string>();
	const capped = new Map<string, string>();
	let explaining: string | undefined;
	let lastCaptured = "";
	let queue: Promise<unknown> = Promise.resolve();

	const write = (item: Item) => {
		item.ts = new Date().toISOString();
		items.set(item.id, item);
		mkdirSync(dirname(file), { recursive: true });
		appendFileSync(file, `${JSON.stringify(item)}\n`);
	};
	const create = (fields: Omit<Item, "v" | "id" | "bot" | "created" | "ts">): Item => {
		const now = new Date().toISOString();
		const item = { v: 1, id: randomUUID(), bot, created: now, ts: now, ...fields } as Item;
		write(item);
		return item;
	};

	async function goldfish(item: Item, ctx: ExtensionContext, signal?: AbortSignal): Promise<{ choice: number; reason: string }> {
		const agent: AgentDefinition = {
			name: "goldfish",
			description: "Blind zero-history advisor",
			systemPrompt: GOLDFISH_PROMPT,
			tools: ["read", "grep"],
			model: ["@advisor"],
			thinkingLevel: "auto",
			structured: true,
			readSummarize: false,
			advisor: false,
			source: "user",
		};
		const task = JSON.stringify({ kind: item.ask, question: item.question, options: item.options.map((o, index) => ({ index, ...o })), context: item.context ?? "" }, null, 2);
		const result = await runSubprocess({
			cwd: ctx.cwd,
			agent,
			task,
			index: 0,
			id: `ask-goldfish-${item.id.slice(0, 8)}`,
			structured: true,
			outputSchema: GOLDFISH_OUTPUT,
			outputSchemaMode: "strict",
			outputSchemaSource: "caller",
			outputSchemaOverridesAgent: true,
			restrictToolNames: true,
			enableMCP: false,
			enableLsp: false,
			enableIrc: false,
			noContextFiles: true,
			sessionFile: null,
			persistArtifacts: false,
			modelRegistry: ctx.modelRegistry,
			signal,
		} as Parameters<typeof runSubprocess>[0]);
		const data = result.structuredOutput?.data as { choice?: unknown; reason?: unknown } | undefined;
		const choice = Number.isInteger(data?.choice) && (data!.choice as number) < item.options.length ? (data!.choice as number) : -1;
		if (typeof data?.reason !== "string") throw new Error(result.structuredOutput?.error || result.stderr || `exit ${result.exitCode}`);
		return { choice: Math.max(-1, choice), reason: data.reason.trim() };
	}

	async function execute(params: Params, signal: AbortSignal | undefined, ctx: ExtensionContext) {
		if (params.recommended >= params.options.length) {
			return { ...text(`recommended must index options (0..${params.options.length - 1}); nothing was asked.`), isError: true };
		}
		const cappedId = capped.get(params.question);
		if (cappedId) return text(`Ask ${cappedId} already used its ${EXPLAIN_CAP} explain rounds; it waits in the inbox and was not shown again.`);
		const fields = { ask: params.kind, question: params.question, options: params.options, recommended: params.recommended, context: params.context };
		const explained = explaining ? items.get(explaining) : undefined;
		explaining = undefined;
		const sameChoices = (o: Item) => JSON.stringify([o.ask, o.question, o.recommended, o.options.map(x => [x.label, x.detail ?? ""])]) === JSON.stringify([params.kind, params.question, params.recommended, params.options.map(x => [x.label, x.detail ?? ""])]);
		const prior = explained && sameChoices(explained) ? explained : undefined;
		if (explained && !prior) write({ ...explained, status: "pending" });
		const item = prior ? { ...prior, context: params.context, status: "pending" as const } : create({ kind: "question", status: "pending", explain_rounds: 0, ...fields });
		if (prior) write(item);
		turnAsks.add(item.id);
		if (!ctx.invokeTool) return text(`No user is attached; ask ${item.id} waits in the inbox.`);
		const result = await ctx.invokeTool<Details>(
			{ html: formHtml(item) },
			{ signal, onLateAnswer: (late, stale) => settle(items.get(item.id) ?? item, late as Result, ctx, undefined, stale) },
		);
		if (result.details?.detached) {
			turnAsks.delete(item.id);
			return text(`${bodyOf(result)} Ask ${item.id} stays pending in the inbox meanwhile.`);
		}
		const chat = ctx.sessionManager?.getSessionId?.();
		const left = () => signal?.aborted === true || ctx.sessionManager?.getSessionId?.() !== chat;
		return (await settle(item, result, ctx, signal, undefined, left)) ?? text(`No answer from the user; ask ${item.id} waits in the inbox.`);
	}

	async function settle(item: Item, result: Result, ctx: ExtensionContext, signal: AbortSignal | undefined, late?: () => boolean, left: () => boolean = late ?? (() => false)) {
		if (left()) return undefined;
		const body = bodyOf(result);
		const start = body.indexOf("{");
		const raw = body.slice(start, body.indexOf("\n}", start) + 2);
		let choice: unknown;
		try {
			choice = (JSON.parse(raw) as { choice?: unknown }).choice;
		} catch {}
		if (result.details?.timedOut || typeof choice !== "string" || choice === "") return undefined;
		const now = () => new Date().toISOString();
		if (choice === "ask:explain") {
			const rounds = item.explain_rounds ?? 0;
			if (rounds >= EXPLAIN_CAP) {
				capped.set(item.question, item.id);
				return text(`The user asked for more context, but ask ${item.id} already had ${EXPLAIN_CAP} explain rounds. It waits in the inbox; do not ask it again this turn.`);
			}
			if (left()) return undefined;
			write({ ...item, status: "explaining", explain_rounds: rounds + 1 });
			explaining = item.id;
			return text(`The user wants more context before answering (explain round ${rounds + 1} of ${EXPLAIN_CAP}). Call ask again with the same question and fuller context; it keeps id ${item.id}.`);
		}
		if (choice === "ask:goldfish") {
			let verdict: { choice: number; reason: string };
			try {
				verdict = await goldfish(item, ctx, signal);
			} catch (error) {
				if (late) return text(`The user asked a Goldfish about ask ${item.id}, but it failed; ask ${item.id} waits in the inbox.`);
				return text(`Goldfish failed (${error instanceof Error ? error.message : String(error)}); ask ${item.id} waits in the inbox.`);
			}
			const label = verdict.choice >= 0 ? item.options[verdict.choice]!.label : undefined;
			const advice: Answer = { by: "goldfish", choice: verdict.choice >= 0 ? verdict.choice : null, label, reason: verdict.reason, ts: now() };
			const picked = label === undefined ? "none of the options" : `option ${verdict.choice} "${label}"`;
			if (left()) return undefined;
			write({ ...item, status: "pending", advice });
			if (late) return text(`The user asked a Goldfish about ask ${item.id}; its advice is filed in the inbox. Ask ${item.id} stays pending for the user.`);
			return text(`Goldfish advice for ask ${item.id}: ${picked}. ${verdict.reason}\nAdvice only: it answers nothing, grants no approval and authorizes no action. Ask ${item.id} stays pending for the user.`);
		}
		const index = choice.startsWith("opt:") ? Number(choice.slice(4)) : -1;
		const label = item.options[index]?.label;
		const answer: Answer = label === undefined ? { by: "user", choice: null, text: choice, ts: now() } : { by: "user", choice: index, label, ts: now() };
		if (left()) return undefined;
		write({ ...item, status: "answered", answer });
		return text(label === undefined ? `The user answered ask ${item.id} in their own words: ${choice}` : `The user chose option ${index} "${label}" for ask ${item.id}.`);
	}

	pi.on("session_start", (_event, ctx) => {
		if (ctx.agent?.kind !== "main") return;
		pi.registerTool({
			name: "ask",
			label: "Ask",
			description: "Ask the user one question with options. The harness renders it, adds standard choices and files it in the inbox.",
			parameters: SCHEMA as never,
			approval: "read",
			exactArgs: true,
			async execute(_id, params, signal, _onUpdate, toolCtx) {
				const run = queue.then(() => {
					if (signal?.aborted) throw new Error("The ask was cancelled before it was shown.");
					return execute(params as unknown as Params, signal, toolCtx);
				});
				queue = run.catch(() => {});
				return run;
			},
		});
	});

	pi.on("agent_start", () => {
		turnAsks.clear();
		capped.clear();
	});

	pi.on("agent_end", (event, ctx) => {
		if (ctx.agent?.kind !== "main" || (event.willContinue && !event.awaitingAsyncWork)) return;
		if (explaining) {
			const item = items.get(explaining);
			explaining = undefined;
			if (item) write({ ...item, status: "pending" });
		}
		const last = [...event.messages].reverse().find(m => m.role === "assistant") as { content?: unknown; timestamp?: number } | undefined;
		if (!last || !Array.isArray(last.content)) return;
		const body = last.content.flatMap(c => (c?.type === "text" && typeof c.text === "string" ? [c.text] : [])).join("\n").trim();
		const key = `${last.timestamp}:${body}`;
		if (!body || key === lastCaptured) return;
		lastCaptured = key;
		const open = [...turnAsks].filter(id => items.get(id)?.status !== "answered");
		create({ kind: open.length > 0 ? "question" : "report", question: body, options: [], recommended: null, status: open.length > 0 ? "pending" : "unread", ...(open.length > 0 ? { ref: open } : {}) });
	});
}
