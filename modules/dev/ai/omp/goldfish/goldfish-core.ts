import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";

export type GoldfishKind = "design" | "code" | "repo";
export type GoldfishVerdict = "SHIP" | "FIX_FIRST" | "RETHINK";

export interface GoldfishFinding {
	severity: "blocking" | "note";
	file: string;
	line: number;
	issue: string;
	scenario: string;
	fix: string;
}

export interface GoldfishCheckOutput {
	command: string;
	code: number;
	output: string;
}

export interface GoldfishAuditOptions {
	kind: GoldfishKind;
	targets: string[];
	base_ref?: string;
	check?: string;
	check_output?: GoldfishCheckOutput;
	check_file?: string;
}

export interface GoldfishAuditResult {
	verdict: GoldfishVerdict;
	summary: string;
	findings: GoldfishFinding[];
	model: string;
	raw: string;
}

export interface AuditSnapshots {
	snapDir: string;
	resolvedTargets: string[];
	targetDirs: string[];
	snapFiles: string[];
	prompt: string;
	cleanup: () => void;
}

export const MAX_DIFF_BYTES = 200000;
export const MAX_CHECK_CHARS = 40000;
export const CHECK_TIMEOUT_MS = 300000;

export const OUTPUT_SCHEMA = {
	type: "object",
	additionalProperties: false,
	required: ["verdict", "summary", "findings"],
	properties: {
		verdict: { type: "string", enum: ["SHIP", "FIX_FIRST", "RETHINK"] },
		summary: { type: "string" },
		findings: {
			type: "array",
			items: {
				type: "object",
				additionalProperties: false,
				required: ["severity", "file", "line", "issue", "scenario", "fix"],
				properties: {
					severity: { type: "string", enum: ["blocking", "note"] },
					file: { type: "string" },
					line: { type: "integer", minimum: 0 },
					issue: { type: "string" },
					scenario: { type: "string" },
					fix: { type: "string" },
				},
			},
		},
	},
};

export const DEFAULT_PROMPT = [
	"You are Goldfish, a blind, zero-history adversarial auditor. You have no conversation history and no allegiance to the author.",
	"",
	"Rules:",
	"- Inspect only the provided target paths and snapshot files using `read`, `grep`, and `find`.",
	"- Default verdict is `SHIP`. Returning `SHIP` with zero blocking findings when the artifact is sound is a successful audit. Never invent defects to justify running.",
	"- Use `FIX_FIRST` only when there is at least one concrete `blocking` finding with an exact `file:line`, a reproducible failure scenario (logic bug, race condition, security flaw, resource leak, broken contract, or wrong runtime behavior), and a minimal fix.",
	"- Style nits, hypothetical refactors, unverified speculation, and missing tests (unless a test is broken or explicitly required by the target contract) MUST NOT trigger `FIX_FIRST`. Either omit them or record them with `severity: \"note\"`.",
	"- Reserve `RETHINK` for fundamental architectural or design mismatches where local patches cannot fix the problem.",
	"- Verify every file path and line number directly against the files before reporting.",
	"",
	"Return a JSON object strictly matching:",
	"{",
	"  \"verdict\": \"SHIP\" | \"FIX_FIRST\" | \"RETHINK\",",
	"  \"summary\": string,",
	"  \"findings\": [",
	"    {",
	"      \"severity\": \"blocking\" | \"note\",",
	"      \"file\": string,",
	"      \"line\": number,",
	"      \"issue\": string,",
	"      \"scenario\": string,",
	"      \"fix\": string",
	"    }",
	"  ]",
	"}",
].join("\n");

export function makeSnapDir(): string {
	const rand = randomBytes(6).toString("hex");
	const dir = process.env.XDG_RUNTIME_DIR
		? join(process.env.XDG_RUNTIME_DIR, "agent", `goldfish-${rand}`)
		: join("/tmp", `goldfish-${process.getuid?.() ?? 0}-${rand}`);
	mkdirSync(dir, { recursive: true, mode: 0o700 });
	return dir;
}

export function capText(text: string, max: number): string {
	if (text.length <= max) return text;
	return `${text.slice(0, max)}\n...[truncated]`;
}

export function tailText(text: string, max: number): string {
	if (text.length <= max) return text;
	return `...[truncated]\n${text.slice(-max)}`;
}

export function runGit(cwd: string, args: string[]): string {
	const res = spawnSync("git", ["-C", cwd, ...args], {
		encoding: "utf8",
		timeout: 15000,
		maxBuffer: 4 * 1024 * 1024,
	});
	if (res.status !== 0) return "";
	return (res.stdout ?? "").trimEnd();
}

export function buildAuditSnapshots(opts: GoldfishAuditOptions, cwd: string): AuditSnapshots {
	if (opts.kind !== "design" && opts.kind !== "code" && opts.kind !== "repo") {
		throw new Error(`goldfish invalid kind: ${String(opts.kind)}`);
	}
	if (!Array.isArray(opts.targets) || opts.targets.length === 0) {
		throw new Error("goldfish requires at least one target path");
	}
	const baseRef = opts.base_ref?.trim();
	if (baseRef && baseRef.startsWith("-")) {
		throw new Error("goldfish base_ref must not start with '-'");
	}

	const resolvedTargets: string[] = [];
	const targetDirs = new Set<string>();
	for (const rawTarget of opts.targets) {
		const target = isAbsolute(rawTarget) ? resolve(rawTarget) : resolve(cwd, rawTarget);
		if (!existsSync(target)) {
			throw new Error(`goldfish target does not exist: ${rawTarget}`);
		}
		resolvedTargets.push(target);
		targetDirs.add(statSync(target).isDirectory() ? target : dirname(target));
	}

	let checkFileSource: string | undefined;
	if (!opts.check_output && opts.check_file?.trim()) {
		const rawCheckFile = opts.check_file.trim();
		const resolvedCheckFile = isAbsolute(rawCheckFile) ? resolve(rawCheckFile) : resolve(cwd, rawCheckFile);
		if (!existsSync(resolvedCheckFile) || statSync(resolvedCheckFile).isDirectory()) {
			throw new Error(`goldfish check_file does not exist: ${rawCheckFile}`);
		}
		checkFileSource = resolvedCheckFile;
	}

	const snapDir = makeSnapDir();
	try {
		const snapFiles: string[] = [];
		const repoRoots = new Set<string>();
		for (const dir of targetDirs) {
			const root = runGit(dir, ["rev-parse", "--show-toplevel"]);
			if (root) repoRoots.add(root);
		}

		let repoIdx = 0;
		for (const root of repoRoots) {
			const status = runGit(root, ["status", "--short", "--branch"]);
			if (status) {
				const p = join(snapDir, `git-status-${repoIdx}.txt`);
				writeFileSync(p, `repo: ${root}\n${status}\n`, "utf8");
				snapFiles.push(p);
			}
			const diffArgs = baseRef ? ["diff", "--stat", baseRef] : ["diff", "--stat", "HEAD"];
			const stat = runGit(root, diffArgs) || runGit(root, ["diff", "--stat"]);
			if (stat) {
				const p = join(snapDir, `git-diff-stat-${repoIdx}.txt`);
				writeFileSync(p, `repo: ${root}\n${stat}\n`, "utf8");
				snapFiles.push(p);
			}
			const patchArgs = baseRef ? ["diff", baseRef] : ["diff", "HEAD"];
			const patch = runGit(root, patchArgs) || runGit(root, ["diff"]);
			if (patch) {
				const p = join(snapDir, `git-diff-${repoIdx}.patch`);
				writeFileSync(p, `repo: ${root}\n${capText(patch, MAX_DIFF_BYTES)}\n`, "utf8");
				snapFiles.push(p);
			}
			repoIdx += 1;
		}

		let checkInfo: GoldfishCheckOutput | undefined = opts.check_output;
		if (!checkInfo && !checkFileSource && opts.check?.trim()) {
			const command = opts.check.trim();
			const res = spawnSync("sh", ["-c", command], {
				cwd,
				encoding: "utf8",
				timeout: CHECK_TIMEOUT_MS,
				maxBuffer: 4 * 1024 * 1024,
			});
			const combined = `${res.stdout ?? ""}\n${res.stderr ?? ""}`.trim();
			checkInfo = {
				command,
				code: res.status ?? 1,
				output: tailText(combined, MAX_CHECK_CHARS),
			};
		}

		let checkFile: string | undefined;
		if (checkInfo) {
			checkFile = join(snapDir, "check.txt");
			writeFileSync(
				checkFile,
				`command: ${checkInfo.command}\nexit_code: ${checkInfo.code}\n\n${tailText(checkInfo.output, MAX_CHECK_CHARS)}\n`,
				"utf8",
			);
			snapFiles.push(checkFile);
		} else if (checkFileSource) {
			checkFile = join(snapDir, "check.txt");
			const rawContent = readFileSync(checkFileSource, "utf8");
			writeFileSync(checkFile, `${tailText(rawContent.trimEnd(), MAX_CHECK_CHARS)}\n`, "utf8");
			snapFiles.push(checkFile);
		}

		const promptLines: string[] = [
			`Audit kind: ${opts.kind}`,
			"Targets:",
			...resolvedTargets.map(t => `- ${t}`),
		];
		if (snapFiles.length > 0) {
			promptLines.push("Snapshots:", ...snapFiles.map(s => `- ${s}`));
		}
		if (checkInfo && checkFile) {
			promptLines.push(`Check: ${checkInfo.command} (exit ${checkInfo.code}, output in ${checkFile})`);
		} else if (checkFileSource && checkFile) {
			promptLines.push(`Check output: ${checkFile}`);
		}

		return {
			snapDir,
			resolvedTargets,
			targetDirs: [...targetDirs],
			snapFiles,
			prompt: promptLines.join("\n"),
			cleanup: () => rmSync(snapDir, { recursive: true, force: true }),
		};
	} catch (err) {
		rmSync(snapDir, { recursive: true, force: true });
		throw err;
	}
}

export function parseJsonPayload(raw: string): unknown {
	const trimmed = raw.trim();
	if (!trimmed) return undefined;
	try {
		return JSON.parse(trimmed);
	} catch {}
	const fenced = /```(?:json)?\s*([\s\S]*?)```/.exec(trimmed);
	if (fenced) {
		try {
			return JSON.parse(fenced[1].trim());
		} catch {}
	}
	const start = trimmed.indexOf("{");
	const end = trimmed.lastIndexOf("}");
	if (start >= 0 && end > start) {
		try {
			return JSON.parse(trimmed.slice(start, end + 1));
		} catch {}
	}
	return undefined;
}

export function normalizeResult(data: unknown, model: string, raw: string): GoldfishAuditResult | undefined {
	if (!data || typeof data !== "object") return undefined;
	const rec = data as Record<string, unknown>;
	const rawVerdict = rec.verdict;
	if (rawVerdict !== "SHIP" && rawVerdict !== "FIX_FIRST" && rawVerdict !== "RETHINK") return undefined;
	const summary = typeof rec.summary === "string" ? rec.summary.trim() : "";
	const rawFindings = Array.isArray(rec.findings) ? rec.findings : [];
	const findings: GoldfishFinding[] = rawFindings
		.filter((item): item is Record<string, unknown> => Boolean(item) && typeof item === "object")
		.map(item => ({
			severity: item.severity === "blocking" ? "blocking" : "note",
			file: typeof item.file === "string" ? item.file.trim() : "",
			line: Number.isFinite(Number(item.line)) ? Math.max(0, Math.floor(Number(item.line))) : 0,
			issue: typeof item.issue === "string" ? item.issue.trim() : "",
			scenario: typeof item.scenario === "string" ? item.scenario.trim() : "",
			fix: typeof item.fix === "string" ? item.fix.trim() : "",
		}));

	let verdict: GoldfishVerdict = rawVerdict;
	if (verdict === "FIX_FIRST") {
		const realBlockers = findings.filter(f => f.severity === "blocking" && f.file.length > 0 && f.scenario.length > 0);
		if (realBlockers.length === 0) verdict = "SHIP";
	}

	return { verdict, summary, findings, model, raw };
}

export function formatGoldfishReport(result: GoldfishAuditResult): string {
	const lines: string[] = [];
	lines.push(`GOLDFISH VERDICT: ${result.verdict}${result.model ? ` (${result.model})` : ""}`);
	if (result.summary) lines.push(`Summary: ${result.summary}`);
	const blocking = result.findings.filter(f => f.severity === "blocking");
	const notes = result.findings.filter(f => f.severity !== "blocking");
	if (blocking.length > 0) {
		lines.push("", "Blocking findings:");
		for (const f of blocking) {
			lines.push(`- ${f.file}:${f.line} — ${f.issue}`);
			if (f.scenario) lines.push(`  Scenario: ${f.scenario}`);
			if (f.fix) lines.push(`  Fix: ${f.fix}`);
		}
	}
	if (notes.length > 0) {
		lines.push("", "Notes:");
		for (const f of notes) {
			lines.push(`- ${f.file}:${f.line} — ${f.issue}`);
		}
	}
	return lines.join("\n");
}
