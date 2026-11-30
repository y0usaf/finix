import { randomUUID } from "node:crypto";
import { appendFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { type AgentDefinition, type ExtensionAPI, type ExtensionContext, runSubprocess } from "@oh-my-pi/pi-coding-agent";
import type { AgentMessage } from "@oh-my-pi/pi-agent-core";

type Option = { label: string; detail?: string };
type AskKind = "decision" | "approval";
type Answer = { by: "user" | "goldfish"; choice: number | null; label?: string; text?: string; reason?: string; ts: string };
type Item = {
	v: 1;
	id: string;
	bot: string;
	created: string;
	ts: string;
	kind: "question";
	ask?: AskKind;
	question: string;
	options: Option[];
	recommended: number | null;
	context?: string;
	status: "pending" | "explaining" | "answered" | "closed";
	explain_rounds?: number;
	answer?: Answer;
	advice?: Answer;
};
type Params = { kind: AskKind; question: string; options: Option[]; recommended: number; context?: string };

const GOLDFISH = "Ask a Goldfish instead";
const EXPLAIN = "Explain with more context";
const EXPLAIN_CAP = 2;
const QUESTION_MAX = 500;
const HARNESS = [{ label: "Continue", detail: "keep working; approves no push, switch or external action" }, { label: "Stop" }];
const REDIRECT = "Redirect";
const REDIRECT_HINT = "Other… sends what you type as your next message instead.";
const NUDGE = "You ended this turn without asking the user anything. End it now with exactly one ask call (kind decision or approval) that puts the next decision to the user; text alone does not end the turn.";
const CONTINUE_NOTE = "The user picked Continue on the harness form. It approves no push, switch or external action; ask for those with an approval ask first.";
const EXPLAIN_PROMPT = "Explain your last message with more context, then end with exactly one ask.";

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

const said = (message: AgentMessage | undefined): string => {
	const content = (message as { content?: unknown } | undefined)?.content;
	return Array.isArray(content) ? content.flatMap(c => (c?.type === "text" && typeof c.text === "string" ? [c.text] : [])).join("\n").trim() : "";
};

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
	const capped = new Map<string, string>();
	let explaining: string | undefined;
	let queue: Promise<unknown> = Promise.resolve();
	type Turn = { origin: "user" | "note" | "mail"; asked: boolean; nudged: boolean };
	let turn: Turn = { origin: "note", asked: false, nudged: false };
	const begin = (origin: Turn["origin"]) => {
		turn = { origin, asked: false, nudged: false };
	};
	let stranded: string | undefined;
	let form: AbortController | undefined;
	let continuing = false;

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
		const presented = turn;
		if (!ctx.invokeTool) {
			presented.asked = true;
			return text(`No user is attached; ask ${item.id} waits in the inbox.`);
		}
		const result = await ctx.invokeTool<Details>(
			{ html: formHtml(item) },
			{ signal, onLateAnswer: (late, stale) => settle(items.get(item.id) ?? item, late as Result, ctx, undefined, stale) },
		);
		if (result.isError) {
			const reason = result.content.find(c => c.type === "text")?.text ?? "unknown error";
			return { ...text(`The form returned an error (${reason}); ask ${item.id} got no answer and waits in the inbox.`), isError: true };
		}
		presented.asked = true;
		if (result.details?.detached) return text(`${bodyOf(result)} Ask ${item.id} stays pending in the inbox meanwhile.`);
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

	async function harness(question: string, ctx: ExtensionContext) {
		form?.abort();
		const controller = new AbortController();
		form = controller;
		let item = create({ kind: "question", status: "pending", ask: "decision", question, options: HARNESS, recommended: null, context: REDIRECT_HINT });
		const now = () => new Date().toISOString();
		const answer = (choice: number | null, label: string | undefined, more?: string) => write({ ...item, status: "answered", answer: { by: "user", choice, ...(label ? { label } : {}), ...(more ? { text: more } : {}), ts: now() } });
		let note: string | undefined;
		while (!controller.signal.aborted) {
			const shown = note ? { ...item, context: `${REDIRECT_HINT} ${note}` } : item;
			const result = await ctx.ui.formDialog!(formHtml(shown), { signal: controller.signal }).catch(() => undefined);
			if (!result || result.timedOut || controller.signal.aborted) break;
			const choice = typeof result.data.choice === "string" ? result.data.choice.trim() : "";
			if (choice === "ask:goldfish") {
				try {
					const verdict = await goldfish(item, ctx, controller.signal);
					const label = verdict.choice >= 0 ? item.options[verdict.choice]!.label : undefined;
					item = { ...item, advice: { by: "goldfish", choice: label === undefined ? null : verdict.choice, label, reason: verdict.reason, ts: now() } };
					write(item);
					note = `Goldfish (advice only): ${label ?? "none of the options"}. ${verdict.reason}`;
				} catch (error) {
					note = `Goldfish failed: ${error instanceof Error ? error.message : String(error)}`;
				}
				continue;
			}
			if (choice === "ask:explain") {
				answer(null, EXPLAIN);
				await pi.sendUserMessage(EXPLAIN_PROMPT, { deliverAs: "followUp" });
				break;
			}
			if (choice === "opt:0") {
				answer(0, HARNESS[0]!.label);
				continuing = true;
				await pi.sendUserMessage("continue", { deliverAs: "followUp" }).catch(error => {
					continuing = false;
					throw error;
				});
			} else if (choice === "opt:1") {
				answer(1, HARNESS[1]!.label);
			} else if (choice && !choice.startsWith("opt:")) {
				answer(null, REDIRECT, choice);
				await pi.sendUserMessage(choice, { deliverAs: "followUp" });
			} else {
				note = "Pick an option or type instructions under Other….";
				continue;
			}
			break;
		}
		if (items.get(item.id)?.status === "pending") {
			const typed = controller.signal.reason;
			if (typeof typed === "string") answer(null, undefined, typed);
			else write({ ...item, status: "closed" });
		}
		if (form === controller) form = undefined;
	}

	pi.on("agent_start", () => {
		capped.clear();
	});

	pi.on("message_end", (event, ctx) => {
		if (ctx.agent?.kind !== "main") return;
		const message = event.message as { role: string; customType?: string; details?: { from?: unknown } };
		if (message.role === "custom" && message.customType === "bot-message" && message.details?.from !== bot && turn.origin !== "user") begin("mail");
		if (message.role !== "user") return;
		begin("user");
		stranded = undefined;
		continuing = false;
	});

	pi.on("before_agent_start", (event, ctx) => {
		if (ctx.agent?.kind !== "main" || !continuing || event.prompt.trim() !== "continue") return;
		return { message: { customType: "ask-gate", content: CONTINUE_NOTE, display: false } };
	});

	pi.on("input", event => {
		if (!/^[/!]/.test(event.text.trimStart())) form?.abort(event.text);
	});

	pi.on("session_switch", () => {
		form?.abort();
		continuing = false;
		stranded = undefined;
	});

	pi.on("session_shutdown", () => {
		form?.abort();
	});

	pi.on("session_stop", (event, ctx) => {
		if (ctx.agent?.kind !== "main" || !ctx.hasUI) return;
		const last = event.last_assistant_message as (AgentMessage & { stopReason?: string }) | undefined;
		const body = said(last);
		if (last?.stopReason === "error" || last?.stopReason === "aborted" || turn.asked || turn.origin === "mail" || (turn.origin === "note" && !body)) {
			begin("note");
			return;
		}
		if (!turn.nudged) {
			turn.nudged = true;
			return { continue: true, additionalContext: NUDGE };
		}
		begin("note");
		stranded = body.length > QUESTION_MAX ? `${body.slice(0, QUESTION_MAX)}…` : body || "The turn ended without a message.";
	});

	pi.on("agent_end", (event, ctx) => {
		if (ctx.agent?.kind !== "main" || (event.willContinue && !event.awaitingAsyncWork)) return;
		if (explaining) {
			const item = items.get(explaining);
			explaining = undefined;
			if (item) write({ ...item, status: "pending" });
		}
		if (event.willContinue) return;
		begin("note");
		const question = stranded;
		stranded = undefined;
		if (question && ctx.hasUI && ctx.ui.formDialog) void harness(question, ctx).catch(error => ctx.ui.notify(`ask gate: ${error instanceof Error ? error.message : String(error)}`, "error"));
	});
}
