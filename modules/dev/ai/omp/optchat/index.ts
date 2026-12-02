import { Database } from "bun:sqlite";
import * as fs from "node:fs";
import * as path from "node:path";
import {
	type ImageRef,
	type Store,
	bytes,
	openContainedFile,
	parseEventRow,
	readImage,
	readSpill,
	redact,
	safeMkdir,
	when,
} from "./store.ts";

const SCHEMA_VERSION = 2;
const SKIP_BUF_BYTES = 64 * 1024;

function syncChunkBytes(): number {
	const env = Number(process.env.OPTCHAT_SYNC_CHUNK_BYTES);
	return Number.isFinite(env) && env >= 256 ? Math.floor(env) : 16 * 1024 * 1024;
}

const dbs = new Map<string, Database>();

const SCHEMA_SQL = `
CREATE TABLE IF NOT EXISTS files (
	rel_path TEXT PRIMARY KEY,
	inode    TEXT NOT NULL,
	offset   INTEGER NOT NULL,
	line_no  INTEGER NOT NULL DEFAULT 0,
	mtime_ms INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS legacy_state (
	key   TEXT PRIMARY KEY,
	value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS legacy_seen (
	session            TEXT PRIMARY KEY,
	seen_lines         INTEGER NOT NULL,
	lines_skipped      INTEGER NOT NULL DEFAULT 0,
	legacy_skip_offset INTEGER NOT NULL DEFAULT 0,
	skip_done          INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS events (
	id          INTEGER PRIMARY KEY,
	rel_path    TEXT NOT NULL,
	line_no     INTEGER NOT NULL,
	ts          INTEGER NOT NULL,
	session     TEXT NOT NULL,
	role        TEXT NOT NULL,
	name        TEXT NOT NULL,
	tool        TEXT,
	spill_id    TEXT,
	body        TEXT NOT NULL,
	images_json TEXT
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_events_rel_line ON events(rel_path, line_no);
CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts);
CREATE INDEX IF NOT EXISTS idx_events_session_ts ON events(session, ts);

CREATE VIRTUAL TABLE IF NOT EXISTS events_fts USING fts5(
	body,
	content='events',
	content_rowid='id',
	tokenize='unicode61'
);

CREATE VIRTUAL TABLE IF NOT EXISTS events_tri USING fts5(
	body,
	content='events',
	content_rowid='id',
	tokenize='trigram'
);

CREATE TRIGGER IF NOT EXISTS events_ai AFTER INSERT ON events BEGIN
	INSERT INTO events_fts(rowid, body) VALUES (new.id, new.body);
	INSERT INTO events_tri(rowid, body) VALUES (new.id, new.body);
END;

CREATE TRIGGER IF NOT EXISTS events_ad AFTER DELETE ON events BEGIN
	INSERT INTO events_fts(events_fts, rowid, body) VALUES ('delete', old.id, old.body);
	INSERT INTO events_tri(events_tri, rowid, body) VALUES ('delete', old.id, old.body);
END;
`;

const DROP_SCHEMA_SQL = `
DROP TRIGGER IF EXISTS events_ai;
DROP TRIGGER IF EXISTS events_ad;
DROP TABLE IF EXISTS events_fts;
DROP TABLE IF EXISTS events_tri;
DROP TABLE IF EXISTS events;
DROP TABLE IF EXISTS files;
DROP TABLE IF EXISTS legacy_seen;
DROP TABLE IF EXISTS legacy_state;
`;

const SLEEP_BUF = new Int32Array(new SharedArrayBuffer(4));

function isSqliteBusyError(err: unknown): boolean {
	if (!err || typeof err !== "object") return false;
	const rec = err as { code?: unknown; errno?: unknown; message?: unknown };
	const code = typeof rec.code === "string" ? rec.code : "";
	if (code.startsWith("SQLITE_BUSY") || code.startsWith("SQLITE_LOCKED")) return true;
	if (typeof rec.errno === "number") {
		const primary = rec.errno & 0xff;
		if (primary === 5 || primary === 6) return true;
	}
	const msg = typeof rec.message === "string" ? rec.message.toLowerCase() : "";
	return msg.includes("database is locked") || msg.includes("database table is locked");
}

function isSqliteCorruptionError(err: unknown): boolean {
	if (!err || typeof err !== "object") return false;
	const rec = err as { code?: unknown; errno?: unknown; message?: unknown };
	const code = typeof rec.code === "string" ? rec.code : "";
	if (code.startsWith("SQLITE_CORRUPT") || code.startsWith("SQLITE_NOTADB") || code.startsWith("SQLITE_FORMAT")) {
		return true;
	}
	if (typeof rec.errno === "number") {
		const primary = rec.errno & 0xff;
		if (primary === 11 || primary === 24 || primary === 26) return true;
	}
	const msg = typeof rec.message === "string" ? rec.message.toLowerCase() : "";
	return msg.includes("database disk image is malformed") || msg.includes("file is not a database");
}

function unlinkDbFiles(dbPath: string): void {
	for (const suffix of ["", "-wal", "-shm"]) {
		try {
			fs.unlinkSync(`${dbPath}${suffix}`);
		} catch {}
	}
}

export function closeDb(store: Store): void {
	const existing = dbs.get(store.dbPath);
	if (existing) {
		try {
			existing.close();
		} catch {}
		dbs.delete(store.dbPath);
	}
}

export function openDb(store: Store): Database {
	const cached = dbs.get(store.dbPath);
	if (cached) return cached;
	safeMkdir(store.cacheDir);
	for (let attempt = 0; attempt < 2; attempt++) {
		let db: Database | undefined;
		try {
			db = new Database(store.dbPath);
			db.exec("PRAGMA busy_timeout = 5000;");
			const walDeadline = Date.now() + 5000;
			for (;;) {
				try {
					const modeRow = db.query("PRAGMA journal_mode").get() as { journal_mode?: string } | null;
					if ((modeRow?.journal_mode ?? "").toLowerCase() !== "wal") {
						db.exec("PRAGMA journal_mode = WAL;");
					}
					break;
				} catch (walErr) {
					if (!isSqliteBusyError(walErr) || Date.now() >= walDeadline) throw walErr;
					Atomics.wait(SLEEP_BUF, 0, 0, 20 + Math.floor(Math.random() * 30));
				}
			}
			db.exec("PRAGMA synchronous = NORMAL;");
			const verRow = db.query("PRAGMA user_version").get() as { user_version?: number } | null;
			const ver = verRow?.user_version ?? 0;
			if (ver !== SCHEMA_VERSION) {
				db.exec("BEGIN IMMEDIATE");
				try {
					const curVerRow = db.query("PRAGMA user_version").get() as { user_version?: number } | null;
					const curVer = curVerRow?.user_version ?? 0;
					if (curVer !== SCHEMA_VERSION) {
						if (curVer !== 0) db.exec(DROP_SCHEMA_SQL);
						db.exec(SCHEMA_SQL);
						db.exec(`PRAGMA user_version = ${SCHEMA_VERSION};`);
					}
					db.exec("COMMIT");
				} catch (txErr) {
					try {
					db.exec("ROLLBACK");
				} catch {}
					throw txErr;
				}
			}
			dbs.set(store.dbPath, db);
			return db;
		} catch (err) {
			if (db) {
				try {
					db.close();
				} catch {}
			}
			if (attempt === 0 && isSqliteCorruptionError(err)) {
				unlinkDbFiles(store.dbPath);
				continue;
			}
			throw err;
		}
	}
	throw new Error(`optchat: failed to open sqlite cache at ${store.dbPath}`);
}

function listJsonlFiles(dir: string, prefix: string): string[] {
	let entries: fs.Dirent[];
	try {
		entries = fs.readdirSync(dir, { withFileTypes: true });
	} catch {
		return [];
	}
	return entries
		.filter((e) => !e.isSymbolicLink() && e.isFile() && e.name.endsWith(".jsonl"))
		.map((e) => `${prefix}/${e.name}`)
		.sort();
}

function readExactChunk(fd: number, offset: number, length: number): Buffer {
	const buf = Buffer.allocUnsafe(length);
	let pos = 0;
	while (pos < length) {
		const n = fs.readSync(fd, buf, pos, length - pos, offset + pos);
		if (n <= 0) break;
		pos += n;
	}
	return buf.subarray(0, pos);
}

function readLegacyViewSeen(store: Store): Record<string, number> {
	const opened = openContainedFile(store.dir, "view.json");
	if (!opened) return {};
	try {
		const buf = readExactChunk(opened.fd, 0, Math.min(opened.size, 4 * 1024 * 1024));
		const parsed = JSON.parse(buf.toString("utf8")) as { seen?: Record<string, unknown> };
		const out: Record<string, number> = {};
		if (parsed && parsed.seen && typeof parsed.seen === "object") {
			for (const [k, v] of Object.entries(parsed.seen)) {
				if (typeof v === "number" && Number.isInteger(v) && v > 0) out[k] = v;
			}
		}
		return out;
	} catch {
		return {};
	} finally {
		try {
			fs.closeSync(opened.fd);
		} catch {}
	}
}

interface FileRow {
	rel_path: string;
	inode: string;
	offset: number;
	line_no: number;
	mtime_ms: number;
}

interface LegacySeenRow {
	session: string;
	seen_lines: number;
	lines_skipped: number;
	legacy_skip_offset: number;
	skip_done: number;
}

function sameFileRow(a: FileRow | null, b: FileRow | null): boolean {
	if (a === null || b === null) return a === b;
	return a.inode === b.inode && a.offset === b.offset && a.line_no === b.line_no;
}

function sameSeenRow(a: LegacySeenRow | null, b: LegacySeenRow | null): boolean {
	if (a === null || b === null) return a === b;
	return (
		a.seen_lines === b.seen_lines &&
		a.lines_skipped === b.lines_skipped &&
		a.legacy_skip_offset === b.legacy_skip_offset &&
		a.skip_done === b.skip_done
	);
}

function getLegacyState(db: Database, key: string): string | undefined {
	const row = db.query("SELECT value FROM legacy_state WHERE key = ?").get(key) as { value?: string } | null;
	return row?.value;
}

function syncOnePass(store: Store, db: Database): boolean {
	const maxBytes = syncChunkBytes();
	const getFile = db.query("SELECT rel_path, inode, offset, line_no, mtime_ms FROM files WHERE rel_path = ?");
	const upsertFile = db.query(
		"INSERT INTO files(rel_path, inode, offset, line_no, mtime_ms) VALUES (?, ?, ?, ?, ?) ON CONFLICT(rel_path) DO UPDATE SET inode=excluded.inode, offset=excluded.offset, line_no=excluded.line_no, mtime_ms=excluded.mtime_ms",
	);
	const deleteEventsForFile = db.query("DELETE FROM events WHERE rel_path = ?");
	const insertEvent = db.query(
		"INSERT OR IGNORE INTO events(rel_path, line_no, ts, session, role, name, tool, spill_id, body, images_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
	);
	const upsertSeen = db.query(
		"INSERT INTO legacy_seen(session, seen_lines) VALUES (?, ?) ON CONFLICT(session) DO UPDATE SET seen_lines = MAX(legacy_seen.seen_lines, excluded.seen_lines)",
	);
	const getSeen = db.query(
		"SELECT session, seen_lines, lines_skipped, legacy_skip_offset, skip_done FROM legacy_seen WHERE session = ?",
	);
	const updateSkip = db.query(
		"UPDATE legacy_seen SET lines_skipped = ?, legacy_skip_offset = ?, skip_done = ? WHERE session = ?",
	);
	const resetSkip = db.query("UPDATE legacy_seen SET lines_skipped = 0, legacy_skip_offset = 0, skip_done = 0 WHERE session = ?");
	const setState = db.query(
		"INSERT INTO legacy_state(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
	);

	let moreWork = false;
	const mainComplete = getLegacyState(db, "main_complete") === "1";

	if (!mainComplete) {
		const mainFiles = listJsonlFiles(store.main, "main");
		let allMainAtEof = true;
		for (const relPath of mainFiles) {
			const opened = openContainedFile(store.dir, relPath);
			if (!opened) continue;
			try {
				const prev = getFile.get(relPath) as FileRow | null;
				const needsReset = prev !== null && (prev.inode !== opened.inode || prev.offset > opened.size);
				let offset = !prev || needsReset ? 0 : prev.offset;
				let lineNo = !prev || needsReset ? 0 : prev.line_no;
				if (offset >= opened.size) continue;

				const toRead = Math.min(maxBytes, opened.size - offset);
				const chunk = readExactChunk(opened.fd, offset, toRead);
				const reachedEof = offset + chunk.length >= opened.size;

				let slice: Buffer;
				let nextOffset: number;
				if (reachedEof) {
					slice = chunk;
					nextOffset = opened.size;
				} else {
					const lastNl = chunk.lastIndexOf(10);
					if (lastNl >= 0) {
						slice = chunk.subarray(0, lastNl);
						nextOffset = offset + lastNl + 1;
					} else {
						let scanOff = offset + chunk.length;
						while (scanOff < opened.size) {
							const probe = readExactChunk(opened.fd, scanOff, Math.min(SKIP_BUF_BYTES, opened.size - scanOff));
							if (probe.length === 0) break;
							const nl = probe.indexOf(10);
							if (nl >= 0) {
								scanOff += nl + 1;
								break;
							}
							scanOff += probe.length;
						}
						slice = Buffer.alloc(0);
						nextOffset = scanOff;
					}
				}

				const text = slice.toString("utf8");
				const lines = text.length > 0 ? text.split("\n") : [];

				let applied = false;
				db.exec("BEGIN IMMEDIATE");
				try {
					const cur = getFile.get(relPath) as FileRow | null;
					if (sameFileRow(cur, prev)) {
						if (needsReset) deleteEventsForFile.run(relPath);
						for (const raw of lines) {
							if (!raw) continue;
							lineNo++;
							const rec = parseEventRow(raw, "main");
							if (!rec) continue;
							insertEvent.run(
								relPath,
								lineNo,
								rec.ts,
								rec.session,
								rec.role,
								rec.name,
								rec.tool ?? null,
								rec.spill ?? null,
								rec.text,
								rec.images ? JSON.stringify(rec.images) : null,
							);
							if (rec.src !== undefined && rec.session) {
								upsertSeen.run(rec.session, rec.src + 1);
							}
						}
						upsertFile.run(relPath, opened.inode, nextOffset, lineNo, opened.mtimeMs);
						applied = true;
					}
					db.exec("COMMIT");
				} catch (err) {
					try {
					db.exec("ROLLBACK");
				} catch {}
					throw err;
				}

				if (!applied || nextOffset < opened.size) {
					allMainAtEof = false;
					moreWork = true;
				}
			} finally {
				try {
					fs.closeSync(opened.fd);
				} catch {}
			}
		}

		if (allMainAtEof) {
			const viewSeen = readLegacyViewSeen(store);
			db.exec("BEGIN IMMEDIATE");
			try {
				if (getLegacyState(db, "main_complete") !== "1") {
					for (const [sess, count] of Object.entries(viewSeen)) {
						upsertSeen.run(sess, count);
					}
					setState.run("main_complete", "1");
				}
				db.exec("COMMIT");
			} catch (err) {
				try {
					db.exec("ROLLBACK");
				} catch {}
				throw err;
			}
			const logFiles = listJsonlFiles(store.log, "log");
			if (logFiles.length > 0) moreWork = true;
		}
		return moreWork;
	}

	const logFiles = listJsonlFiles(store.log, "log");
	for (const relPath of logFiles) {
		const fallbackSession = path.basename(relPath, ".jsonl");
		const opened = openContainedFile(store.dir, relPath);
		if (!opened) continue;
		try {
			const prev = getFile.get(relPath) as FileRow | null;
			const needsReset = prev !== null && (prev.inode !== opened.inode || prev.offset > opened.size);
			let offset = !prev || needsReset ? 0 : prev.offset;
			let lineNo = !prev || needsReset ? 0 : prev.line_no;
			let expectedFile: FileRow | null = prev;

			if (needsReset) {
				let resetApplied = false;
				db.exec("BEGIN IMMEDIATE");
				try {
					const cur = getFile.get(relPath) as FileRow | null;
					if (sameFileRow(cur, prev)) {
						deleteEventsForFile.run(relPath);
						resetSkip.run(fallbackSession);
						upsertFile.run(relPath, opened.inode, 0, 0, opened.mtimeMs);
						expectedFile = { rel_path: relPath, inode: opened.inode, offset: 0, line_no: 0, mtime_ms: opened.mtimeMs };
						resetApplied = true;
					}
					db.exec("COMMIT");
				} catch (err) {
					try {
					db.exec("ROLLBACK");
				} catch {}
					throw err;
				}
				if (!resetApplied) {
					moreWork = true;
					continue;
				}
			}

			const seenRow = getSeen.get(fallbackSession) as LegacySeenRow | null;
			if (seenRow && seenRow.skip_done === 0) {
				let skipped = seenRow.lines_skipped;
				let cur = offset;
				let budget = maxBytes;
				while (budget > 0 && cur < opened.size && skipped < seenRow.seen_lines) {
					const step = Math.min(SKIP_BUF_BYTES, budget, opened.size - cur);
					const buf = readExactChunk(opened.fd, cur, step);
					if (buf.length === 0) break;
					let consumed = 0;
					for (let i = 0; i < buf.length; i++) {
						if (buf[i] === 10) {
							skipped++;
							consumed = i + 1;
							if (skipped >= seenRow.seen_lines) break;
						}
					}
					if (skipped >= seenRow.seen_lines) {
						cur += consumed;
						break;
					}
					cur += buf.length;
					budget -= buf.length;
				}
				const done = skipped >= seenRow.seen_lines || cur >= opened.size ? 1 : 0;
				let skipApplied = false;
				db.exec("BEGIN IMMEDIATE");
				try {
					const curFile = getFile.get(relPath) as FileRow | null;
					const curSeen = getSeen.get(fallbackSession) as LegacySeenRow | null;
					if (sameFileRow(curFile, expectedFile) && sameSeenRow(curSeen, seenRow)) {
						updateSkip.run(skipped, cur, done, fallbackSession);
						upsertFile.run(relPath, opened.inode, cur, skipped, opened.mtimeMs);
						expectedFile = { rel_path: relPath, inode: opened.inode, offset: cur, line_no: skipped, mtime_ms: opened.mtimeMs };
						skipApplied = true;
					}
					db.exec("COMMIT");
				} catch (err) {
					try {
					db.exec("ROLLBACK");
				} catch {}
					throw err;
				}
				if (!skipApplied || done === 0) {
					moreWork = true;
					continue;
				}
				offset = cur;
				lineNo = skipped;
			}

			if (offset >= opened.size) continue;

			const toRead = Math.min(maxBytes, opened.size - offset);
			const chunk = readExactChunk(opened.fd, offset, toRead);
			const lastNl = chunk.lastIndexOf(10);
			if (lastNl < 0) {
				if (chunk.length >= maxBytes && offset + chunk.length < opened.size) {
					let scanOff = offset + chunk.length;
					while (scanOff < opened.size) {
						const probe = readExactChunk(opened.fd, scanOff, Math.min(SKIP_BUF_BYTES, opened.size - scanOff));
						if (probe.length === 0) break;
						const nl = probe.indexOf(10);
						if (nl >= 0) {
							scanOff += nl + 1;
							break;
						}
						scanOff += probe.length;
					}
					let applied = false;
					db.exec("BEGIN IMMEDIATE");
					try {
						const cur = getFile.get(relPath) as FileRow | null;
						if (sameFileRow(cur, expectedFile)) {
							upsertFile.run(relPath, opened.inode, scanOff, lineNo + 1, opened.mtimeMs);
							applied = true;
						}
						db.exec("COMMIT");
					} catch (err) {
						try {
					db.exec("ROLLBACK");
				} catch {}
						throw err;
					}
					if (!applied || scanOff < opened.size) moreWork = true;
				}
				continue;
			}

			const slice = chunk.subarray(0, lastNl);
			const nextOffset = offset + lastNl + 1;
			const lines = slice.toString("utf8").split("\n");

			let applied = false;
			db.exec("BEGIN IMMEDIATE");
			try {
				const cur = getFile.get(relPath) as FileRow | null;
				if (sameFileRow(cur, expectedFile)) {
					for (const raw of lines) {
						lineNo++;
						if (!raw) continue;
						const rec = parseEventRow(raw, fallbackSession);
						if (!rec) continue;
						insertEvent.run(
							relPath,
							lineNo,
							rec.ts,
							rec.session,
							rec.role,
							rec.name,
							rec.tool ?? null,
							rec.spill ?? null,
							rec.text,
							rec.images ? JSON.stringify(rec.images) : null,
						);
					}
					upsertFile.run(relPath, opened.inode, nextOffset, lineNo, opened.mtimeMs);
					applied = true;
				}
				db.exec("COMMIT");
			} catch (err) {
				try {
					db.exec("ROLLBACK");
				} catch {}
				throw err;
			}

			if (!applied || nextOffset < opened.size) moreWork = true;
		} finally {
			try {
				fs.closeSync(opened.fd);
			} catch {}
		}
	}

	return moreWork;
}

export function syncIndex(store: Store, maxPasses = 1): { complete: boolean; passes: number } {
	const db = openDb(store);
	let passes = 0;
	let more = true;
	while (passes < maxPasses && more) {
		passes++;
		more = syncOnePass(store, db);
	}
	return { complete: !more, passes };
}

export function isLegacyCutoverComplete(store: Store): boolean {
	const db = openDb(store);
	if (getLegacyState(db, "main_complete") !== "1") return false;
	const logFiles = listJsonlFiles(store.log, "log");
	const check = db.query("SELECT skip_done FROM legacy_seen WHERE session = ?");
	for (const relPath of logFiles) {
		const sess = path.basename(relPath, ".jsonl");
		const row = check.get(sess) as { skip_done?: number } | null;
		if (row && row.skip_done !== 1) return false;
	}
	return true;
}

export function getLegacyWatermarks(store: Store): Record<string, number> {
	const db = openDb(store);
	const out: Record<string, number> = {};
	for (const relPath of listJsonlFiles(store.main, "main")) {
		const opened = openContainedFile(store.dir, relPath);
		if (!opened) continue;
		out[relPath] = opened.size;
		try {
			fs.closeSync(opened.fd);
		} catch {}
	}
	const rows = db.query("SELECT session, legacy_skip_offset, skip_done FROM legacy_seen").all() as {
		session: string;
		legacy_skip_offset: number;
		skip_done: number;
	}[];
	for (const row of rows) {
		if (row.skip_done === 1) {
			out[`log/${row.session}.jsonl`] = row.legacy_skip_offset;
		}
	}
	return out;
}

function parseTimeFilter(value: string | number | undefined): number | undefined {
	if (value === undefined || value === null || value === "") return undefined;
	if (typeof value === "number" && Number.isFinite(value)) return value;
	const str = String(value).trim();
	if (/^\d+$/.test(str)) return Number(str);
	const parsed = Date.parse(str);
	return Number.isNaN(parsed) ? undefined : parsed;
}

function quoteFtsTerms(raw: string): string {
	const tokens = raw.match(/"[^"]+"|\S+/g) ?? [];
	const parts: string[] = [];
	for (const tok of tokens) {
		const unquoted = tok.startsWith('"') && tok.endsWith('"') && tok.length >= 2 ? tok.slice(1, -1) : tok;
		const cleaned = unquoted.replaceAll('"', '""').trim();
		if (cleaned) parts.push(`"${cleaned}"`);
	}
	return parts.join(" ");
}

function escapeTrigram(raw: string): string {
	return `"${raw.replaceAll('"', '""')}"`;
}

function makeSnippet(body: string, query: string, maxLen = 240): string {
	const clean = redact(body).replace(/\s+/g, " ").trim();
	if (clean.length <= maxLen) return clean;
	const needle = query.trim().toLowerCase().split(/\s+/).find((w) => w.length >= 2) ?? "";
	const idx = needle ? clean.toLowerCase().indexOf(needle) : -1;
	if (idx < 0) return `${clean.slice(0, maxLen)}…`;
	const start = Math.max(0, idx - Math.floor(maxLen / 3));
	const end = Math.min(clean.length, start + maxLen);
	return `${start > 0 ? "…" : ""}${clean.slice(start, end)}${end < clean.length ? "…" : ""}`;
}

export interface SearchParams {
	query: string;
	mode?: "fts" | "literal";
	role?: string;
	session?: string;
	since?: string | number;
	until?: string | number;
	sort?: "relevance" | "recent";
	limit?: number;
}

interface EventDbRow {
	id: number;
	rel_path: string;
	line_no: number;
	ts: number;
	session: string;
	role: string;
	name: string;
	tool: string | null;
	spill_id: string | null;
	body: string;
	images_json: string | null;
}

export function searchMemory(store: Store, params: SearchParams): string {
	const query = (params.query ?? "").trim();
	if (!query) return "Empty query.";
	const synced = syncIndex(store, 4);
	const db = openDb(store);
	const mode = params.mode === "literal" ? "literal" : "fts";
	const limit = Math.max(1, Math.min(50, Math.floor(params.limit ?? 10)));
	const since = parseTimeFilter(params.since);
	const until = parseTimeFilter(params.until);

	const where: string[] = [];
	const binds: (string | number)[] = [];
	if (params.role) {
		where.push("e.role = ?");
		binds.push(params.role);
	}
	if (params.session) {
		where.push("e.session = ?");
		binds.push(params.session);
	}
	if (since !== undefined) {
		where.push("e.ts >= ?");
		binds.push(since);
	}
	if (until !== undefined) {
		where.push("e.ts <= ?");
		binds.push(until);
	}

	const filterSql = where.length > 0 ? ` AND ${where.join(" AND ")}` : "";
	let rows: EventDbRow[] = [];

	if (mode === "literal") {
		if (query.length >= 3) {
			const orderSql = params.sort === "recent" ? "ORDER BY e.ts DESC, e.id DESC" : "ORDER BY bm25(events_tri), e.ts DESC";
			const sql = `SELECT e.id, e.rel_path, e.line_no, e.ts, e.session, e.role, e.name, e.tool, e.spill_id, e.body, e.images_json FROM events_tri JOIN events e ON e.id = events_tri.rowid WHERE events_tri MATCH ?${filterSql} ${orderSql} LIMIT ?`;
			rows = db.query(sql).all(escapeTrigram(query), ...binds, limit) as EventDbRow[];
		} else {
			const sql = `SELECT e.id, e.rel_path, e.line_no, e.ts, e.session, e.role, e.name, e.tool, e.spill_id, e.body, e.images_json FROM events e WHERE instr(lower(e.body), lower(?)) > 0${filterSql} ORDER BY e.ts DESC, e.id DESC LIMIT ?`;
			rows = db.query(sql).all(query, ...binds, limit) as EventDbRow[];
		}
	} else {
		const orderSql = params.sort === "recent" ? "ORDER BY e.ts DESC, e.id DESC" : "ORDER BY bm25(events_fts), e.ts DESC";
		const sql = `SELECT e.id, e.rel_path, e.line_no, e.ts, e.session, e.role, e.name, e.tool, e.spill_id, e.body, e.images_json FROM events_fts JOIN events e ON e.id = events_fts.rowid WHERE events_fts MATCH ?${filterSql} ${orderSql} LIMIT ?`;
		const quoted = quoteFtsTerms(query);
		if (quoted) {
			try {
				rows = db.query(sql).all(quoted, ...binds, limit) as EventDbRow[];
			} catch {
				const fallback = `"${query.replaceAll('"', '""')}"`;
				try {
					rows = db.query(sql).all(fallback, ...binds, limit) as EventDbRow[];
				} catch {
					rows = [];
				}
			}
		}
		if (rows.length === 0 && query.length >= 3) {
			const triSql = `SELECT e.id, e.rel_path, e.line_no, e.ts, e.session, e.role, e.name, e.tool, e.spill_id, e.body, e.images_json FROM events_tri JOIN events e ON e.id = events_tri.rowid WHERE events_tri MATCH ?${filterSql} ORDER BY e.ts DESC, e.id DESC LIMIT ?`;
			try {
				rows = db.query(triSql).all(escapeTrigram(query), ...binds, limit) as EventDbRow[];
			} catch {}
		}
	}

	if (rows.length === 0) {
		return synced.complete
			? `No memory hits for ${JSON.stringify(query)}.`
			: `No memory hits yet for ${JSON.stringify(query)} (index still catching up; retry).`;
	}

	const lines = rows.map((r) => {
		const who = r.name ? `${r.role}[${r.name}]` : r.role;
		const tool = r.tool ? ` tool=${r.tool}` : "";
		const spill = r.spill_id ? ` spill=${r.spill_id}` : "";
		return `[#${r.id}] ${when(r.ts)} ${who} (session=${r.session}${tool}${spill}): ${makeSnippet(r.body, query)}`;
	});
	if (!synced.complete) lines.push("(index still catching up; retry for full history)");
	return lines.join("\n");
}

export type ToolBlock = { type: "text"; text: string } | { type: "image"; data: string; mimeType: string };

export interface ReadParams {
	eventId?: number;
	spillId?: string;
	before?: number;
	after?: number;
	offset?: number;
	limit?: number;
}

export function readMemory(store: Store, params: ReadParams): ToolBlock[] {
	if (params.spillId) {
		const res = readSpill(store, params.spillId, params.offset ?? 0, params.limit ?? 8_000);
		if (!res) return [{ type: "text", text: `No spill found for id ${params.spillId}.` }];
		const tail =
			res.nextOffset !== undefined
				? `\n[spill ${params.spillId}: bytes ${res.offset}..${res.nextOffset} of ${res.totalBytes}; pass offset=${res.nextOffset} for more]`
				: `\n[spill ${params.spillId}: bytes ${res.offset}..${res.totalBytes} of ${res.totalBytes} (EOF)]`;
		return [{ type: "text", text: `${res.text}${tail}` }];
	}
	if (typeof params.eventId !== "number" || !Number.isSafeInteger(params.eventId) || params.eventId < 1) {
		return [{ type: "text", text: "Provide either eventId (>= 1) or spillId." }];
	}
	syncIndex(store, 4);
	const db = openDb(store);
	const center = db
		.query("SELECT id, rel_path, line_no, ts, session, role, name, tool, spill_id, body, images_json FROM events WHERE id = ?")
		.get(params.eventId) as EventDbRow | null;
	if (!center) return [{ type: "text", text: `No event #${params.eventId}.` }];

	const before = Math.max(0, Math.min(10, Math.floor(params.before ?? 0)));
	const after = Math.max(0, Math.min(10, Math.floor(params.after ?? 0)));
	const prevRows =
		before > 0
			? (db
					.query(
						"SELECT id, rel_path, line_no, ts, session, role, name, tool, spill_id, body, images_json FROM events WHERE session = ? AND id < ? ORDER BY id DESC LIMIT ?",
					)
					.all(center.session, center.id, before) as EventDbRow[]).reverse()
			: [];
	const nextRows =
		after > 0
			? (db
					.query(
						"SELECT id, rel_path, line_no, ts, session, role, name, tool, spill_id, body, images_json FROM events WHERE session = ? AND id > ? ORDER BY id ASC LIMIT ?",
					)
					.all(center.session, center.id, after) as EventDbRow[])
			: [];

	const all = [...prevRows, center, ...nextRows];
	const blocks: ToolBlock[] = [];
	const textParts: string[] = [];
	for (const r of all) {
		const who = r.name ? `${r.role}[${r.name}]` : r.role;
		const tool = r.tool ? ` tool=${r.tool}` : "";
		const spill = r.spill_id ? ` spill=${r.spill_id}` : "";
		let body = redact(r.body);
		if (all.length === 1 && (params.offset !== undefined || params.limit !== undefined)) {
			const start = Math.max(0, Math.floor(params.offset ?? 0));
			const cap = Math.max(256, Math.min(32_000, Math.floor(params.limit ?? 8_000)));
			const total = body.length;
			body = body.slice(start, start + cap);
			if (start + cap < total) body += `\n[chars ${start}..${start + cap} of ${total}; pass offset=${start + cap} for more]`;
		}
		textParts.push(`[#${r.id}] ${when(r.ts)} ${who} (session=${r.session}${tool}${spill}):\n${body}`);
		if (r.images_json) {
			try {
				const refs = JSON.parse(r.images_json) as ImageRef[];
				for (const ref of refs) {
					const img = readImage(store, ref);
					if (img) blocks.push(img);
				}
			} catch {}
		}
	}
	return [{ type: "text", text: textParts.join("\n\n") }, ...blocks];
}

export function readExtractiveDelta(
	store: Store,
	sessionId: string,
	watermarkOffset: number,
	beforeTs: number,
	maxBytes = 4_096,
): string {
	const relPath = `log/${sessionId}.jsonl`;
	const opened = openContainedFile(store.dir, relPath);
	if (!opened) return "";
	try {
		const clampedWatermark = Math.max(0, Math.min(opened.size, watermarkOffset));
		if (clampedWatermark >= opened.size) return "";
		const readCap = 2 * 1024 * 1024;
		const jumped = opened.size - clampedWatermark > readCap;
		let cur = jumped ? opened.size - readCap : clampedWatermark;
		let skipFirstPartial = jumped;
		const entries: string[] = [];
		let carry = Buffer.alloc(0);
		let scanned = 0;
		while (cur < opened.size && scanned < readCap) {
			const step = Math.min(SKIP_BUF_BYTES, opened.size - cur, readCap - scanned);
			const buf = readExactChunk(opened.fd, cur, step);
			if (buf.length === 0) break;
			cur += buf.length;
			scanned += buf.length;
			const combined = carry.length > 0 ? Buffer.concat([carry, buf]) : buf;
			const lastNl = combined.lastIndexOf(10);
			if (lastNl < 0) {
				carry = combined;
				continue;
			}
			carry = combined.subarray(lastNl + 1);
			const rawLines = combined.subarray(0, lastNl).toString("utf8").split("\n");
			if (skipFirstPartial) {
				rawLines.shift();
				skipFirstPartial = false;
			}
			for (const raw of rawLines) {
				if (!raw) continue;
				const rec = parseEventRow(raw, sessionId);
				if (!rec) continue;
				if (rec.ts >= beforeTs) continue;
				const compact = redact(rec.text).replace(/\s+/g, " ").trim().slice(0, 180);
				if (!compact) continue;
				const tool = rec.tool ? `(${rec.tool})` : "";
				entries.push(`- [${when(rec.ts)}] ${rec.role}${tool}: ${compact}`);
			}
		}
		if (entries.length === 0) return "";
		const kept: string[] = [];
		let used = 0;
		for (let i = entries.length - 1; i >= 0; i--) {
			const line = entries[i]!;
			const cost = bytes(line) + 1;
			if (used + cost > maxBytes) break;
			kept.push(line);
			used += cost;
		}
		kept.reverse();
		return kept.join("\n");
	} finally {
		try {
			fs.closeSync(opened.fd);
		} catch {}
	}
}
