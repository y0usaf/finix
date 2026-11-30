import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import {
	batch,
	computed,
	createRoot,
	effect,
	isSettled,
	jsx,
	settle,
	signal,
	UiNode,
	untrack,
} from "@oh-my-pi/pi-tui";

const STATE = Symbol.for("finix.omp-work-fold.state");
const HOOKS = Symbol.for("finix.omp.nativeSurfaceHooks");
const VOICE_MODE = Symbol.for("finix.omp-work-fold.voiceMode");
const WORK_BLOCKS = Symbol.for("finix.omp-work-fold.blocks");

const LIVE_TAIL = 6;
const INITIATOR_ROLES = new Set([
	"omp.user",
	"omp.user.synthetic",
	"omp.skill",
	"omp.user.collab",
	"omp.bash",
	"omp.eval",
	"omp.compaction",
	"omp.handoff",
	"omp.branch",
]);
const ASSISTANT_ROLES = new Set(["omp.assistant", "omp.assistant.rewound"]);

type NativeNodesTransform = (nodes: readonly UiNode[]) => readonly UiNode[];
interface NativeSurfaceHook {
	readonly key: string;
	readonly order?: number;
	readonly main?: NativeNodesTransform;
	readonly dock?: NativeNodesTransform;
}
interface NativeSurfaceHookRegistry {
	list: readonly NativeSurfaceHook[];
	readonly listeners: Set<() => void>;
	register(hook: NativeSurfaceHook): () => void;
}

function registry(): NativeSurfaceHookRegistry {
	const g = globalThis as Record<symbol, NativeSurfaceHookRegistry | undefined>;
	return (g[HOOKS] ??= {
		list: [],
		listeners: new Set(),
		register(hook: NativeSurfaceHook) {
			this.list = [...this.list.filter(h => h.key !== hook.key), hook].sort(
				(a, b) => (a.order ?? 0) - (b.order ?? 0),
			);
			for (const fn of this.listeners) fn();
			return () => {
				this.list = this.list.filter(h => h !== hook);
				for (const fn of this.listeners) fn();
			};
		},
	});
}

function parseBool(raw: unknown): boolean | undefined {
	if (typeof raw === "boolean") return raw;
	if (typeof raw !== "string") return undefined;
	const v = raw.trim().toLowerCase();
	if (v === "1" || v === "true" || v === "yes" || v === "on") return true;
	if (v === "0" || v === "false" || v === "no" || v === "off") return false;
	return undefined;
}

function resolveLazyUnmount(): boolean {
	const env = parseBool(process.env.OMP_WORK_FOLD_LAZY_UNMOUNT);
	if (env !== undefined) return env;
	const dir = process.env.OMP_AGENT_DIR || join(homedir(), ".omp", "agent");
	try {
		const raw = JSON.parse(readFileSync(join(dir, "work-fold.json"), "utf8"));
		const cfg = parseBool(raw?.lazyUnmount);
		if (cfg !== undefined) return cfg;
	} catch {}
	return true;
}

function propsOf(node: UiNode): Record<string, unknown> {
	return node.props() as Record<string, unknown>;
}

function roleOf(node: UiNode): string {
	return String(propsOf(node).role ?? "");
}

function isTool(node: UiNode): boolean {
	return node.kind === "tool" || roleOf(node) === "omp.tool.read";
}

function isInitiator(node: UiNode): boolean {
	return INITIATOR_ROLES.has(roleOf(node));
}

function isAssistant(node: UiNode): boolean {
	return ASSISTANT_ROLES.has(roleOf(node));
}

function isThinking(child: UiNode): boolean {
	return child.kind === "section" && roleOf(child).startsWith("omp.thinking");
}

function speaks(node: UiNode): boolean {
	if (!isAssistant(node)) return false;
	return node.children().some(child => child.kind === "md" || child.key() === "error" || roleOf(child) === "omp.error");
}

function thinks(node: UiNode): boolean {
	if (!isAssistant(node)) return false;
	return node.children().some(isThinking);
}

function duration(ms: number): string {
	const seconds = ms / 1000;
	if (seconds < 10) return `${Math.max(0, seconds).toFixed(1)}s`;
	if (seconds < 60) return `${Math.round(seconds)}s`;
	const minutes = Math.floor(seconds / 60);
	if (minutes < 60) return `${minutes}m ${String(Math.round(seconds % 60)).padStart(2, "0")}s`;
	return `${Math.floor(minutes / 60)}h ${String(minutes % 60).padStart(2, "0")}m`;
}

function spent(blocks: readonly UiNode[]): number | undefined {
	let total = 0;
	for (const block of blocks) {
		if (isTool(block)) total += Number(propsOf(block).took ?? 0);
		else for (const child of block.children()) if (isThinking(child)) total += Number(propsOf(child).took ?? 0);
	}
	return total >= 1000 ? total : undefined;
}

interface State {
	readonly running: ReturnType<typeof signal<boolean>>;
	readonly lazyUnmount: ReturnType<typeof signal<boolean>>;
}

function createVoice(source: UiNode, mode: "thinking" | "prose"): UiNode {
	return createRoot(dispose => {
		const wantThinking = mode === "thinking";
		const children = computed(() => source.children().filter(child => isThinking(child) === wantThinking));
		const wrapped = new UiNode(source.kind, source.handlers as Record<string, unknown>, undefined, {
			props: source.props,
			children,
			key: source.key,
			reveal: source.reveal,
			scroll: source.scroll,
		});
		(wrapped as unknown as Record<symbol, unknown>)[VOICE_MODE] = mode;
		effect(() => {
			if (isSettled(source)) settle(wrapped);
		});
		source.onDispose(dispose);
		return wrapped;
	});
}

function createFolded(source: UiNode, state: State): UiNode {
	return createRoot(dispose => {
		const opened = signal(false);
		const props = computed(() => {
			const p = propsOf(source);
			if (opened() || p.collapsible !== true) return p;
			return { ...p, collapsed: true };
		});
		const children = computed(() => {
			const p = propsOf(source);
			if (opened() || p.collapsible !== true || !state.lazyUnmount()) return source.children();
			return source.kind === "tool" ? [] : source.children().filter(child => child.key() === "head");
		});
		const handlers = {
			...source.handlers,
			onToggle(collapsed: boolean, event: never) {
				opened.set(!collapsed);
				source.handlers.onToggle?.(collapsed, event);
			},
		};
		const wrapped = new UiNode(source.kind, handlers as Record<string, unknown>, undefined, {
			props: props as never,
			children,
			key: source.key,
			reveal: source.reveal,
			scroll: source.scroll,
		});
		source.onDispose(dispose);
		return wrapped;
	});
}

interface WorkEntry {
	readonly node: UiNode;
	update(blocks: readonly UiNode[], live: boolean, ended: boolean): void;
}

function createWork(
	first: UiNode,
	initialBlocks: readonly UiNode[],
	initialLive: boolean,
	initialEnded: boolean,
	state: State,
	foldOf: (node: UiNode, cache: WeakMap<UiNode, UiNode>) => UiNode,
	failures: WeakMap<UiNode, UiNode>,
	earlierFolds: WeakMap<UiNode, UiNode>,
): WorkEntry {
	return createRoot(dispose => {
		const blocks = signal<readonly UiNode[]>(initialBlocks);
		const live = signal(initialLive);
		const ended = signal(initialEnded);
		const toggled = signal<boolean | undefined>(undefined);
		const all = signal(false);
		let startedAt: number | undefined = initialLive ? performance.now() : undefined;
		let endedAt: number | undefined;
		const wall = signal<number | undefined>(undefined);
		let disposed = false;
		let pending: { blocks: readonly UiNode[]; live: boolean; ended: boolean } | undefined;
		let scheduled = false;

		const failed = computed(() => blocks().filter(block => isTool(block) && propsOf(block).status === "error"));
		const collapsed = computed(() => toggled() ?? !live());
		const hidden = computed(() => {
			const tools = blocks().filter(isTool);
			return tools.length > 0 && tools.every(tool => propsOf(tool).hidden === true);
		});
		const shown = computed(() => {
			if (!(collapsed() && ended())) return [] as readonly UiNode[];
			if (hidden() && state.lazyUnmount()) return [] as readonly UiNode[];
			return failed();
		});
		const headChildren = computed(() => {
			const list = blocks();
			const isLive = live();
			const time = isLive ? undefined : (wall() ?? spent(list));
			const steps = list.filter(isTool).length;
			const count = `${steps} ${steps === 1 ? "step" : "steps"}`;
			const work = isLive ? "Working" : time === undefined ? "Worked" : `Worked for ${duration(time)}`;
			const items: unknown[] = [jsx("text", { spans: [{ t: work }], truncate: "end", shrink: 1 })];
			if (isLive && startedAt !== undefined) {
				items.push(jsx("elapsed", { age: Math.max(0, performance.now() - startedAt) }));
			}
			items.push(jsx("text", { spans: [{ t: count, s: "dim" }], basis: "content" }));
			const errs = failed();
			if (errs.length > 0) items.push(jsx("badge", { text: `${errs.length} failed`, tone: "error" }));
			return items;
		});
		const head = jsx(
			"row",
			{
				gap: "sm",
				align: () => (collapsed() ? "center" : "baseline"),
				children: headChildren,
			},
			"head",
		);
		const earlierNode = (count: number) =>
			jsx(
				"section",
				{
					role: "omp.notice.work.earlier",
					collapsible: true,
					collapsed: true,
					onToggle: (c: boolean) => {
						if (!c) all.set(true);
					},
					children: [
						jsx(
							"row",
							{
								gap: "sm",
								align: "center",
								children: [jsx("text", { spans: [{ t: `${count} earlier ${count === 1 ? "step" : "steps"}`, s: "dim" }] })],
							},
							"head",
						),
					],
				},
				"earlier",
			);
		const body = computed(() => {
			const lazy = state.lazyUnmount();
			if (lazy && (collapsed() || hidden())) return [];
			const shownSet = new Set(shown());
			const rest = blocks().filter(block => !shownSet.has(block));
			const tools = rest.filter(isTool);
			const earlier = tools.length - LIVE_TAIL;
			if (!lazy || earlier <= 0) return rest;
			const cut = rest.indexOf(tools[earlier]!);
			const tail = rest.slice(cut);
			if (live() && toggled() === undefined && !all()) {
				return [earlierNode(earlier), ...tail];
			}
			return [...rest.slice(0, cut).map(block => (isTool(block) ? foldOf(block, earlierFolds) : block)), ...tail];
		});
		const section = jsx(
			"section",
			{
				role: "omp.notice.work",
				collapsible: true,
				collapsed,
				onToggle: (c: boolean) => toggled.set(c),
				children: [head, body],
			},
			"work",
		);
		const root = jsx("col", {
			gap: "sm",
			hidden: () => (hidden() ? true : undefined),
			children: () => [section, ...shown().map(block => foldOf(block, failures))],
		}) as UiNode;

		(root as unknown as Record<symbol, unknown>)[WORK_BLOCKS] = blocks;
		first.onDispose(() => {
			disposed = true;
			pending = undefined;
			dispose();
		});

		const apply = (nextBlocks: readonly UiNode[], nextLive: boolean, nextEnded: boolean): void => {
			const wasLive = untrack(live);
			if (nextLive && startedAt === undefined) startedAt = performance.now();
			if (!nextLive && wasLive) {
				endedAt = performance.now();
				if (startedAt !== undefined) wall.set(endedAt - startedAt);
			}
			const prev = untrack(blocks);
			if (prev.length !== nextBlocks.length || prev.some((item, i) => item !== nextBlocks[i])) {
				blocks.set(nextBlocks);
			}
			if (wasLive !== nextLive) live.set(nextLive);
			if (untrack(ended) !== nextEnded) ended.set(nextEnded);
		};

		return {
			node: root,
			update(nextBlocks, nextLive, nextEnded) {
				if (disposed) return;
				const prev = pending?.blocks ?? untrack(blocks);
				const prevLive = pending?.live ?? untrack(live);
				const prevEnded = pending?.ended ?? untrack(ended);
				const sameBlocks = prev.length === nextBlocks.length && prev.every((item, i) => item === nextBlocks[i]);
				if (sameBlocks && prevLive === nextLive && prevEnded === nextEnded) return;
				pending = { blocks: nextBlocks, live: nextLive, ended: nextEnded };
				if (scheduled) return;
				scheduled = true;
				queueMicrotask(() => {
					scheduled = false;
					if (disposed || !pending) return;
					const next = pending;
					pending = undefined;
					batch(() => apply(next.blocks, next.live, next.ended));
				});
			},
		};
	});
}

function flattenCompactTools(nodes: readonly UiNode[]): readonly UiNode[] {
	const out: UiNode[] = [];
	for (const node of nodes) {
		if (node.kind === "col" && roleOf(node) === "omp.compact" && node.children().some(isTool)) {
			out.push(...node.children());
		} else {
			out.push(node);
		}
	}
	return out;
}

function install(state: State): void {
	const groups = new WeakMap<UiNode, WorkEntry>();
	const voices = new WeakMap<UiNode, { thinking?: UiNode; prose?: UiNode }>();
	const failures = new WeakMap<UiNode, UiNode>();
	const earlierFolds = new WeakMap<UiNode, UiNode>();

	function voice(source: UiNode, mode: "thinking" | "prose"): UiNode {
		let modes = voices.get(source);
		if (!modes) {
			modes = {};
			voices.set(source, modes);
		}
		return (modes[mode] ??= createVoice(source, mode));
	}

	function foldOf(source: UiNode, cache: WeakMap<UiNode, UiNode>): UiNode {
		let wrapped = cache.get(source);
		if (!wrapped) {
			wrapped = createFolded(source, state);
			cache.set(source, wrapped);
		}
		return wrapped;
	}

	function groupOf(first: UiNode, initialBlocks: readonly UiNode[], initialLive: boolean, initialEnded: boolean): WorkEntry {
		let entry = groups.get(first);
		if (!entry) {
			entry = createWork(first, initialBlocks, initialLive, initialEnded, state, foldOf, failures, earlierFolds);
			groups.set(first, entry);
		} else {
			entry.update(initialBlocks, initialLive, initialEnded);
		}
		return entry;
	}

	registry().register({
		key: "work-fold",
		order: 10,
		main(rawNodes) {
			const blocks = flattenCompactTools(rawNodes);
			const shown: UiNode[] = [];
			let open: UiNode[] = [];
			const flush = (ended: boolean, live: boolean) => {
				if (open.length === 0) return;
				if (open.some(isTool)) {
					const work = groupOf(open[0]!, open, live, ended);
					shown.push(work.node);
				} else {
					shown.push(...open);
				}
				open = [];
			};
			for (const block of blocks) {
				if (isInitiator(block)) {
					flush(true, false);
					shown.push(block);
				} else if (speaks(block)) {
					if (thinks(block)) open.push(voice(block, "thinking"));
					flush(true, false);
					shown.push(thinks(block) ? voice(block, "prose") : block);
				} else if (isTool(block) || isAssistant(block) || open.length > 0) {
					open.push(block);
				} else {
					shown.push(block);
				}
			}
			const isRunning = state.running();
			flush(!isRunning, isRunning);
			return shown;
		},
	});
}

export default function workFold(pi: ExtensionAPI): void {
	const g = globalThis as Record<symbol, State | undefined>;
	let state = g[STATE];
	if (!state) {
		state = { running: signal(false), lazyUnmount: signal(resolveLazyUnmount()) };
		g[STATE] = state;
		install(state);
	} else {
		state.lazyUnmount.set(resolveLazyUnmount());
	}
	pi.on("agent_start", async (_event, ctx) => {
		if (ctx.hasUI) state!.running.set(true);
	});
	pi.on("agent_end", async (_event, ctx) => {
		if (ctx.hasUI) state!.running.set(false);
	});
}
