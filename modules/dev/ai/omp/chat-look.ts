import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { createRoot, effect, isSettled, jsx, settle, signal, type UiNode, untrack } from "@oh-my-pi/pi-tui";

const STATE = Symbol.for("finix.omp-chat-look.state");
const HOOKS = Symbol.for("finix.omp.nativeSurfaceHooks");
const VOICE_MODE = Symbol.for("finix.omp-work-fold.voiceMode");

const MSG_ROLES = new Set(["omp.user", "omp.assistant", "omp.assistant.rewound"]);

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

function roleFor(block: UiNode): string | undefined {
	if ((block as unknown as Record<symbol, unknown>)[VOICE_MODE] === "thinking") return undefined;
	const role = String((block.props() as { role?: unknown }).role ?? "");
	if (MSG_ROLES.has(role)) return "omp.chat.msg";
	if (role === "omp.advisor") return "omp.chat.advice";
	return undefined;
}

function install(): void {
	const marked = new WeakMap<UiNode, UiNode>();
	let dockItems: ReturnType<typeof signal<readonly UiNode[]>> | undefined;
	let dockWrapper: UiNode | undefined;
	let pendingDock: readonly UiNode[] | undefined;
	let dockScheduled = false;

	function wrap(block: UiNode): UiNode {
		const role = roleFor(block);
		if (!role) return block;
		let wrapped = marked.get(block);
		if (!wrapped) {
			wrapped = createRoot(dispose => {
				const node = jsx("col", { role, children: [block] }) as UiNode;
				effect(() => {
					if (isSettled(block)) settle(node);
				});
				block.onDispose(dispose);
				return node;
			});
			marked.set(block, wrapped);
		}
		return wrapped;
	}

	registry().register({
		key: "chat-look",
		order: 20,
		main(nodes) {
			return nodes.map(wrap);
		},
		dock(nodes) {
			if (!dockItems || !dockWrapper) {
				const items = signal<readonly UiNode[]>(nodes);
				dockItems = items;
				dockWrapper = createRoot(() => jsx("col", { role: "omp.chat.dock", children: items }) as UiNode);
				return [dockWrapper];
			}
			const prev = pendingDock ?? untrack(dockItems);
			if (prev.length !== nodes.length || prev.some((item, i) => item !== nodes[i])) {
				pendingDock = nodes;
				if (!dockScheduled) {
					dockScheduled = true;
					queueMicrotask(() => {
						dockScheduled = false;
						if (!pendingDock || !dockItems) return;
						const next = pendingDock;
						pendingDock = undefined;
						dockItems.set(next);
					});
				}
			}
			return [dockWrapper];
		},
	});
}

export default function chatLook(pi: ExtensionAPI): void {
	pi.setLabel("Chat look");
	const g = globalThis as Record<symbol, boolean | undefined>;
	if (!g[STATE]) {
		g[STATE] = true;
		install();
	}
}
