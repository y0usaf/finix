import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const TOOL_CALL = /tool\.(\w+)\(\s*\{?\s*(?:["']?\w+["']?\s*[:=]\s*)?["'`]([^"'`\n]+)/;

interface CellLike {
	readonly title?: unknown;
	readonly code?: unknown;
	readonly status?: unknown;
}

function cellsOf(args: unknown): readonly CellLike[] {
	const record = args as { cells?: unknown; code?: unknown; title?: unknown } | undefined;
	if (Array.isArray(record?.cells)) return record.cells as CellLike[];
	return typeof record?.code === "string" ? [record as CellLike] : [];
}

function failed(block: { readonly isError: boolean; readonly result?: { readonly details?: unknown } }): boolean {
	const details = block.result?.details as { isError?: unknown; cells?: readonly CellLike[] } | undefined;
	if (block.isError || details?.isError) return true;
	return (details?.cells ?? []).some(cell => cell.status === "error");
}

function labelFor(cells: readonly CellLike[]) {
	for (const cell of cells) {
		if (typeof cell?.title === "string" && cell.title.trim()) return [{ t: cell.title.trim() }];
	}
	for (const cell of cells) {
		const code = String(cell?.code ?? "");
		const call = TOOL_CALL.exec(code);
		if (call) return [{ t: call[1]! }, { t: ` ${call[2]!.trim()}`, s: "code" }];
		const line = code
			.split("\n")
			.map(row => row.trim())
			.find(row => row.length > 0 && !row.startsWith("#") && !row.startsWith("//"));
		if (line) return [{ t: line, s: "code" }];
	}
	return undefined;
}

export default function compactEval(pi: ExtensionAPI): void {
	pi.registerTranscriptPresenter(block => {
		if (block.type !== "toolCall" || block.toolName !== "eval") return undefined;
		if (failed(block)) return "full";
		const details = block.result?.details as { cells?: readonly CellLike[] } | undefined;
		const cells = details?.cells?.length ? details.cells : cellsOf(block.args);
		const label = labelFor(cells);
		return label ? { compact: { label } } : "compact";
	});
}
