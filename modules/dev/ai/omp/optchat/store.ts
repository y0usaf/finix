import * as crypto from "node:crypto";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

export const DIR = process.env.OPTCHAT_DIR || path.join(os.homedir(), ".local/state/optchat");
export const CAP = 30_000;
export const LEGACY_EXCERPT_CHARS = 6_000;
export const NAME = /^[\w-][\w.-]*$/;

const IMAGE_FILE = /^[0-9a-f]{64}\.[a-z0-9]+$/;
const SPILL_ID = /^[A-Za-z0-9._-]{1,128}$/;
const IMAGE_EXT: Record<string, string> = {
	"image/png": "png",
	"image/jpeg": "jpg",
	"image/jpg": "jpg",
	"image/webp": "webp",
	"image/gif": "gif",
	"image/bmp": "bmp",
	"image/avif": "avif",
	"image/tiff": "tiff",
	"image/svg+xml": "svg",
};

const SECRETS: [RegExp, string][] = [
	[/-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g, "[redacted private key]"],
	[/\b((?:set-)?cookie|(?:proxy-)?authorization)(\\?["']?\s*[:=]\s*\\?["']?)[^"'\\\r\n]+/gi, "$1$2[redacted]"],
	[/\bBearer\s+[\w.~+/=-]{8,}/g, "Bearer [redacted]"],
	[
		/\b([\w.-]*(?:token|secret|passw(?:or)?d|api[_-]?key|access[_-]?key|private[_-]?key|session[_-]?id|credential|cookie|csrf|jwt|auth|hmac|steamLogin)[\w.-]*)(\\?["']?\s*(?:[:=,]|value\s*=)\s*\\?["']?)(?!\d+\b)[\w.~+/=%|-]{12,}/gi,
		"$1$2[redacted]",
	],
	[/(\w+:\/\/)[^\s/:@"'\\]+:[^\s/@"'\\]+@/g, "$1[redacted]@"],
	[
		/\b(?:sk-[\w-]{16,}|gh[pousr]_\w{20,}|github_pat_\w{20,}|glpat-[\w-]{16,}|xox[abprs]-[\w-]{10,}|AKIA[0-9A-Z]{16}|AIza[\w-]{35}|AGE-SECRET-KEY-1[0-9A-Z]{58}|eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,})/g,
		"[redacted]",
	],
];

let warnedReadOnly = false;

function isReadOnlyError(err: unknown): boolean {
	const code = (err as { code?: string } | null)?.code;
	return code === "EROFS" || code === "EACCES" || code === "EPERM";
}

function warnReadOnly(op: string, target: string, err: unknown): void {
	if (warnedReadOnly) return;
	warnedReadOnly = true;
	const code = (err as { code?: string } | null)?.code ?? "ERR";
	process.stderr.write(`optchat: read-only/permission degradation on ${op} (${target}: ${code})\n`);
}

export interface ImageRef {
	file: string;
	mimeType: string;
}

export interface EventRecord {
	v: 2;
	ts: number;
	role: string;
	session: string;
	name: string;
	text: string;
	tool?: string;
	ok?: boolean;
	spill?: string;
	images?: ImageRef[];
	src?: number;
}

export interface Epoch {
	id: number;
	fromTs: number;
	toTs: number;
	label: string;
	summary: string;
}

export interface Checkpoint {
	v: 2;
	epoch: number;
	throughTs: number;
	updatedAt: number;
	watermarkBySession: Record<string, number>;
	legacySeed?: boolean;
	standing: string;
	epochs: Epoch[];
}

export interface PinState {
	v: 2;
	sessionId: string;
	epoch: number;
	anchorTs: number;
	pinnedAt: number;
	lastActivityAt: number;
	view: string;
}

export interface Store {
	dir: string;
	log: string;
	main: string;
	images: string;
	spills: string;
	checkpoint: string;
	viewJson: string;
	viewText: string;
	spend: string;
	cacheDir: string;
	dbPath: string;
	lockPath: string;
}

export function resolveCacheDir(): string {
	if (process.env.OPTCHAT_CACHE_DIR) return process.env.OPTCHAT_CACHE_DIR;
	if (process.env.XDG_CACHE_HOME) return path.join(process.env.XDG_CACHE_HOME, "optchat");
	const home = os.homedir();
	if (home) return path.join(home, ".cache", "optchat");
	const uid = typeof process.getuid === "function" ? process.getuid() : 0;
	return path.join(os.tmpdir(), `optchat-cache-${uid}`);
}

function storeKey(dir: string): string {
	let canonical = path.resolve(dir);
	try {
		canonical = fs.realpathSync(dir);
	} catch {}
	return crypto.createHash("sha256").update(canonical).digest("hex").slice(0, 16);
}

export function open(dir: string): Store {
	const cacheDir = resolveCacheDir();
	const hash = storeKey(dir);
	return {
		dir,
		log: path.join(dir, "log"),
		main: path.join(dir, "main"),
		images: path.join(dir, "images"),
		spills: path.join(dir, "spills"),
		checkpoint: path.join(dir, "checkpoint.json"),
		viewJson: path.join(dir, "view.json"),
		viewText: path.join(dir, "view.txt"),
		spend: path.join(dir, "spend.jsonl"),
		cacheDir,
		dbPath: path.join(cacheDir, `${hash}.sqlite`),
		lockPath: path.join(cacheDir, `${hash}.compact.lock`),
	};
}

export const STORE = open(DIR);

export function bytes(text: string): number {
	return Buffer.byteLength(text, "utf8");
}

export function redact(text: string): string {
	return SECRETS.reduce((out, [pattern, to]) => out.replace(pattern, to), text);
}

export function capText(text: string, cap = CAP): string {
	const chars = [...text];
	if (chars.length <= cap) return text;
	const half = Math.floor(cap / 2);
	return `${chars.slice(0, half).join("")}\n\n[${chars.length - cap} characters cut]\n\n${chars.slice(chars.length - half).join("")}`;
}

export function when(ms: number): string {
	const d = new Date(ms);
	if (Number.isNaN(d.getTime())) return "1970-01-01T00:00:00Z";
	return d.toISOString().replace(/\.\d{3}Z$/, "Z");
}

export function safeMkdir(dir: string): boolean {
	try {
		fs.mkdirSync(dir, { recursive: true });
		return true;
	} catch (err) {
		if (isReadOnlyError(err)) {
			warnReadOnly("mkdir", dir, err);
			return false;
		}
		throw err;
	}
}

export function safeWriteAtomic(target: string, data: string | Buffer): boolean {
	const parent = path.dirname(target);
	if (!safeMkdir(parent)) return false;
	const tmp = `${target}.${process.pid}.${crypto.randomBytes(6).toString("hex")}.tmp`;
	let fd: number | undefined;
	try {
		fd = fs.openSync(tmp, "wx", 0o600);
		fs.writeFileSync(fd, data);
		fs.fsyncSync(fd);
		fs.closeSync(fd);
		fd = undefined;
		fs.renameSync(tmp, target);
		return true;
	} catch (err) {
		if (fd !== undefined) {
			try {
				fs.closeSync(fd);
			} catch {}
		}
		try {
			fs.unlinkSync(tmp);
		} catch {}
		if (isReadOnlyError(err)) {
			warnReadOnly("write", target, err);
			return false;
		}
		throw err;
	}
}

export function safeAppend(target: string, data: string): boolean {
	const parent = path.dirname(target);
	if (!safeMkdir(parent)) return false;
	try {
		fs.appendFileSync(target, data, "utf8");
		return true;
	} catch (err) {
		if (isReadOnlyError(err)) {
			warnReadOnly("append", target, err);
			return false;
		}
		throw err;
	}
}

export function openContainedFile(baseDir: string, relPath: string): { fd: number; size: number; inode: string; mtimeMs: number } | undefined {
	if (!relPath || relPath.includes("\0") || path.isAbsolute(relPath)) return undefined;
	const segments = relPath.split("/").filter((s) => s.length > 0);
	if (segments.length === 0 || segments.some((s) => s === "." || s === "..")) return undefined;
	let baseReal: string;
	try {
		const baseSt = fs.lstatSync(baseDir);
		if (baseSt.isSymbolicLink() || !baseSt.isDirectory()) return undefined;
		baseReal = fs.realpathSync(baseDir);
	} catch {
		return undefined;
	}
	let cursor = baseReal;
	for (const seg of segments) {
		cursor = path.join(cursor, seg);
		try {
			if (fs.lstatSync(cursor).isSymbolicLink()) return undefined;
		} catch {
			return undefined;
		}
	}
	let resolved: string;
	try {
		resolved = fs.realpathSync(cursor);
	} catch {
		return undefined;
	}
	if (resolved !== baseReal && !resolved.startsWith(`${baseReal}${path.sep}`)) return undefined;
	const flags = fs.constants.O_RDONLY | (fs.constants.O_NOFOLLOW ?? 0);
	let fd: number;
	try {
		fd = fs.openSync(resolved, flags);
	} catch {
		return undefined;
	}
	try {
		const st = fs.fstatSync(fd, { bigint: true });
		if (!st.isFile()) {
			fs.closeSync(fd);
			return undefined;
		}
		return {
			fd,
			size: Number(st.size),
			inode: st.ino.toString(),
			mtimeMs: Number(st.mtimeMs),
		};
	} catch {
		try {
			fs.closeSync(fd);
		} catch {}
		return undefined;
	}
}

export function resolveBotDir(bot: string, botsRoot: string | undefined): string | undefined {
	if (!botsRoot || !NAME.test(bot)) return undefined;
	let botsReal: string;
	try {
		botsReal = fs.realpathSync(botsRoot);
	} catch {
		return undefined;
	}
	const botDir = path.join(botsReal, bot);
	try {
		const st = fs.lstatSync(botDir);
		if (st.isSymbolicLink() || !st.isDirectory()) return undefined;
		if (fs.realpathSync(botDir) !== botDir) return undefined;
	} catch {
		return undefined;
	}
	const optchatDir = path.join(botDir, "optchat");
	try {
		const st = fs.lstatSync(optchatDir);
		if (st.isSymbolicLink() || !st.isDirectory()) return undefined;
		if (fs.realpathSync(optchatDir) !== optchatDir) return undefined;
		return optchatDir;
	} catch {
		return undefined;
	}
}

export function saveImage(store: Store, data: string, mimeType: string): ImageRef | undefined {
	const ext = IMAGE_EXT[mimeType.toLowerCase()];
	if (!ext) return undefined;
	const raw = Buffer.from(data, "base64");
	if (raw.length === 0) return undefined;
	const file = `${crypto.createHash("sha256").update(raw).digest("hex")}.${ext}`;
	const target = path.join(store.images, file);
	if (!fs.existsSync(target)) {
		if (!safeWriteAtomic(target, raw)) return undefined;
	}
	return { file, mimeType };
}

export function readImage(store: Store, ref: ImageRef): { type: "image"; data: string; mimeType: string } | undefined {
	if (!IMAGE_FILE.test(ref.file)) return undefined;
	const opened = openContainedFile(store.images, ref.file);
	if (!opened) return undefined;
	try {
		const buf = Buffer.allocUnsafe(opened.size);
		let pos = 0;
		while (pos < opened.size) {
			const n = fs.readSync(opened.fd, buf, pos, opened.size - pos, pos);
			if (n <= 0) break;
			pos += n;
		}
		return { type: "image", data: buf.subarray(0, pos).toString("base64"), mimeType: ref.mimeType };
	} catch {
		return undefined;
	} finally {
		try {
			fs.closeSync(opened.fd);
		} catch {}
	}
}

export function makeSpillId(toolCallId?: string): string {
	const clean = (toolCallId ?? "").replace(/[^A-Za-z0-9._-]/g, "").slice(0, 24);
	const rand = crypto.randomBytes(6).toString("hex");
	return clean ? `${Date.now().toString(36)}-${clean}-${rand}` : `${Date.now().toString(36)}-${rand}`;
}

export function writeSpill(store: Store, spillId: string, rawText: string): string | undefined {
	if (!SPILL_ID.test(spillId)) return undefined;
	const target = path.join(store.spills, `${spillId}.txt`);
	if (!safeWriteAtomic(target, redact(rawText))) return undefined;
	return spillId;
}

export function readSpill(
	store: Store,
	spillId: string,
	offset = 0,
	limit = 8_000,
): { text: string; totalBytes: number; offset: number; nextOffset?: number } | undefined {
	if (!SPILL_ID.test(spillId)) return undefined;
	const opened = openContainedFile(store.spills, `${spillId}.txt`);
	if (!opened) return undefined;
	try {
		const start = Math.max(0, Math.min(opened.size, Math.floor(offset)));
		const cap = Math.max(256, Math.min(32_000, Math.floor(limit)));
		const toRead = Math.min(cap, opened.size - start);
		const buf = Buffer.allocUnsafe(toRead);
		let pos = 0;
		while (pos < toRead) {
			const n = fs.readSync(opened.fd, buf, pos, toRead - pos, start + pos);
			if (n <= 0) break;
			pos += n;
		}
		const text = redact(buf.subarray(0, pos).toString("utf8"));
		const nextOffset = start + pos < opened.size ? start + pos : undefined;
		return { text, totalBytes: opened.size, offset: start, nextOffset };
	} finally {
		try {
			fs.closeSync(opened.fd);
		} catch {}
	}
}

export function sanitizeSessionId(sessionId: string): string {
	const cleaned = sessionId.replace(/[^A-Za-z0-9._-]/g, "_").replace(/^\.+/, "");
	if (cleaned && cleaned.length <= 96) return cleaned;
	return crypto.createHash("sha256").update(sessionId || "default").digest("hex").slice(0, 24);
}

export function pinPath(store: Store, sessionId: string): string {
	return path.join(store.dir, `pin.${sanitizeSessionId(sessionId)}.json`);
}

export function readPin(store: Store, sessionId: string): PinState | undefined {
	const file = pinPath(store, sessionId);
	try {
		const parsed = JSON.parse(fs.readFileSync(file, "utf8")) as Partial<PinState>;
		if (
			parsed &&
			parsed.v === 2 &&
			typeof parsed.sessionId === "string" &&
			typeof parsed.epoch === "number" &&
			typeof parsed.anchorTs === "number" &&
			typeof parsed.pinnedAt === "number" &&
			typeof parsed.lastActivityAt === "number" &&
			typeof parsed.view === "string"
		) {
			return parsed as PinState;
		}
	} catch {}
	return undefined;
}

export function writePin(store: Store, sessionId: string, pin: PinState): boolean {
	return safeWriteAtomic(pinPath(store, sessionId), JSON.stringify(pin));
}

export function readCheckpoint(store: Store): Checkpoint | undefined {
	try {
		const parsed = JSON.parse(fs.readFileSync(store.checkpoint, "utf8")) as Partial<Checkpoint>;
		if (
			parsed &&
			parsed.v === 2 &&
			typeof parsed.epoch === "number" &&
			typeof parsed.throughTs === "number" &&
			typeof parsed.updatedAt === "number" &&
			parsed.watermarkBySession &&
			typeof parsed.watermarkBySession === "object" &&
			typeof parsed.standing === "string" &&
			Array.isArray(parsed.epochs)
		) {
			return parsed as Checkpoint;
		}
	} catch {}
	return undefined;
}

export function writeCheckpoint(store: Store, next: Checkpoint, expectedUpdatedAt?: number): boolean {
	if (expectedUpdatedAt !== undefined) {
		const current = readCheckpoint(store);
		if (current && current.updatedAt !== expectedUpdatedAt) return false;
	}
	return safeWriteAtomic(store.checkpoint, JSON.stringify(next));
}

export function readLegacyViewExcerpt(store: Store): string {
	try {
		const raw = fs.readFileSync(store.viewText, "utf8").trim();
		if (!raw) return "";
		const cleaned = redact(raw.replace(/^<chat>\s*/i, "").replace(/\s*<\/chat>$/i, "").trim());
		if (!cleaned) return "";
		if (cleaned.length <= LEGACY_EXCERPT_CHARS) return cleaned;
		return `...\n${cleaned.slice(cleaned.length - LEGACY_EXCERPT_CHARS)}`;
	} catch {
		return "";
	}
}

export function renderMemoryView(checkpoint: Checkpoint | undefined, delta?: string, legacyFallback?: string): string {
	const epoch = checkpoint?.epoch ?? 0;
	const through = checkpoint ? when(checkpoint.throughTs) : when(Date.now());
	const parts: string[] = [];
	const standing = checkpoint?.standing?.trim() || legacyFallback?.trim() || "";
	if (standing) parts.push(`## Standing\n${standing}`);
	if (checkpoint && checkpoint.epochs.length > 0) {
		const lines = checkpoint.epochs.map((ep) => `- [E${ep.id} ${when(ep.fromTs)}..${when(ep.toTs)}] ${ep.label}: ${ep.summary}`);
		parts.push(`## Epochs\n${lines.join("\n")}`);
	}
	if (delta && delta.trim()) {
		parts.push(`## Recent Uncompacted\n${delta.trim()}`);
	}
	if (parts.length === 0) return "";
	parts.push(`Recall exact history or spilled tool output with memory_search / memory_read.`);
	return `<memory epoch="${epoch}" through="${through}">\n${parts.join("\n\n")}\n</memory>`;
}

export function parseEventRow(raw: string, fallbackSession: string): EventRecord | undefined {
	let parsed: Record<string, unknown>;
	try {
		parsed = JSON.parse(raw) as Record<string, unknown>;
	} catch {
		return undefined;
	}
	if (!parsed || typeof parsed !== "object") return undefined;
	if (parsed.v === 2 && typeof parsed.text === "string" && typeof parsed.role === "string") {
		const ts = typeof parsed.ts === "number" && Number.isFinite(parsed.ts) ? parsed.ts : 0;
		const session = typeof parsed.session === "string" && parsed.session ? parsed.session : fallbackSession;
		const name = typeof parsed.name === "string" ? parsed.name : "";
		const images = Array.isArray(parsed.images)
			? (parsed.images.filter(
					(img): img is ImageRef =>
						Boolean(img) && typeof (img as ImageRef).file === "string" && typeof (img as ImageRef).mimeType === "string",
				) as ImageRef[])
			: undefined;
		return {
			v: 2,
			ts,
			role: parsed.role,
			session,
			name,
			text: redact(parsed.text),
			tool: typeof parsed.tool === "string" ? parsed.tool : undefined,
			ok: typeof parsed.ok === "boolean" ? parsed.ok : undefined,
			spill: typeof parsed.spill === "string" ? parsed.spill : undefined,
			images: images && images.length > 0 ? images : undefined,
		};
	}
	if (typeof parsed.kind === "string" && typeof parsed.text === "string") {
		const role = parsed.kind === "talk" ? "assistant" : parsed.kind === "user" ? "user" : parsed.kind === "work" ? "work" : parsed.kind;
		const ts = typeof parsed.time === "number" && Number.isFinite(parsed.time) ? parsed.time : 0;
		const session = typeof parsed.session === "string" && parsed.session ? parsed.session : fallbackSession;
		const name = typeof parsed.name === "string" ? parsed.name : "";
		const images = Array.isArray(parsed.images)
			? (parsed.images.filter(
					(img): img is ImageRef =>
						Boolean(img) && typeof (img as ImageRef).file === "string" && typeof (img as ImageRef).mimeType === "string",
				) as ImageRef[])
			: undefined;
		const src = typeof parsed.src === "number" && Number.isInteger(parsed.src) ? parsed.src : undefined;
		return {
			v: 2,
			ts,
			role,
			session,
			name,
			text: redact(parsed.text),
			images: images && images.length > 0 ? images : undefined,
			src,
		};
	}
	return undefined;
}
