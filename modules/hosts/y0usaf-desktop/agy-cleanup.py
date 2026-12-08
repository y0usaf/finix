import argparse
import fcntl
import os
import re
import shutil
import stat
import sys
import time

UUID = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"
)
ACCOUNT = re.compile(r"^[0-9a-f]{64}$")
AGY_NAMES = {"agy", "antigravity", "agy.exe"}
DB_SUFFIXES = (".db.checkpoints", ".db-wal", ".db-shm", ".db")


def log(out, line):
    text = time.strftime("%Y-%m-%dT%H:%M:%S") + " " + line
    if out:
        out.write(text + "\n")
        out.flush()
    else:
        print(text, flush=True)


def lstat(path):
    try:
        return os.lstat(path)
    except FileNotFoundError:
        return None


def is_dir(st):
    return st is not None and stat.S_ISDIR(st.st_mode)


def is_file(st):
    return st is not None and stat.S_ISREG(st.st_mode)


def disk(st):
    return st.st_blocks * 512


def tree_size(path):
    total = 0
    files = 0
    for top, dirs, names in os.walk(path, followlinks=False):
        for name in dirs + names:
            st = lstat(os.path.join(top, name))
            if st is not None:
                total += disk(st)
                files += 0 if stat.S_ISDIR(st.st_mode) else 1
    return total, files


def agy_processes(root, deep):
    hits = []
    me = str(os.getpid())
    for pid in os.listdir("/proc"):
        if not pid.isdigit() or pid == me:
            continue
        base = "/proc/" + pid
        names = set()
        try:
            with open(base + "/comm") as f:
                names.add(f.read().strip())
        except OSError:
            continue
        try:
            names.add(os.path.basename(os.readlink(base + "/exe")))
        except OSError:
            pass
        try:
            with open(base + "/cmdline", "rb") as f:
                argv0 = f.read().split(b"\0")[0].decode(errors="replace")
            names.add(os.path.basename(argv0))
        except OSError:
            pass
        if names & AGY_NAMES:
            hits.append(pid + " " + "/".join(sorted(names)))
            continue
        if not deep:
            continue
        links = []
        try:
            links.append(os.readlink(base + "/cwd"))
        except OSError:
            pass
        try:
            for fd in os.listdir(base + "/fd"):
                try:
                    links.append(os.readlink(base + "/fd/" + fd))
                except OSError:
                    pass
        except OSError:
            pass
        for link in links:
            if link == root or link.startswith(root + "/"):
                hits.append(pid + " holds " + link)
                break
    return hits


def members(app, cid):
    conv = os.path.join(app, "conversations", cid)
    return [
        os.path.join(app, "brain", cid),
        os.path.join(app, "annotations", cid + ".pbtxt"),
    ] + [conv + suffix for suffix in DB_SUFFIXES]


def measure(app, cid):
    newest = 0.0
    size = 0
    files = 0
    present = []
    for path in members(app, cid):
        st = lstat(path)
        if st is None:
            continue
        if path.endswith(os.sep + cid):
            if not is_dir(st):
                return None
            newest = max(newest, st.st_mtime)
            size += disk(st)
            for top, dirs, names in os.walk(path, followlinks=False):
                for name in dirs + names:
                    sub = lstat(os.path.join(top, name))
                    if sub is None:
                        continue
                    newest = max(newest, sub.st_mtime)
                    size += disk(sub)
                    if not stat.S_ISDIR(sub.st_mode):
                        files += 1
        else:
            if not is_file(st):
                return None
            newest = max(newest, st.st_mtime)
            size += disk(st)
            files += 1
        present.append(path)
    return newest, size, files, present


def accounts(root):
    gemini = os.path.join(root, "gemini")
    if not is_dir(lstat(gemini)):
        return []
    found = []
    for name in sorted(os.listdir(gemini)):
        if not ACCOUNT.match(name):
            continue
        acct = os.path.join(gemini, name)
        app = os.path.join(acct, "antigravity-cli")
        conv = os.path.join(app, "conversations")
        if all(is_dir(lstat(p)) for p in (acct, app, conv)):
            found.append((name, app))
    return found


def conversation_ids(app):
    conv = os.path.join(app, "conversations")
    ids = []
    for name in sorted(os.listdir(conv)):
        if not name.endswith(".db"):
            continue
        cid = name[:-3]
        if UUID.match(cid) and is_file(lstat(os.path.join(conv, name))):
            ids.append(cid)
    return ids


def remove(path):
    st = lstat(path)
    if st is None:
        return
    if is_dir(st):
        shutil.rmtree(path)
    elif is_file(st):
        os.unlink(path)


def main():
    default_root = os.path.join(
        os.environ.get("XDG_DATA_HOME")
        or os.path.expanduser("~/.local/share"),
        "omp",
        "antigravity-cli",
    )
    parser = argparse.ArgumentParser(
        description="Delete idle per-conversation agy file sets."
    )
    parser.add_argument("--root", default=default_root)
    parser.add_argument("--days", type=float, default=3.0)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--log")
    args = parser.parse_args()

    out = None
    if args.log:
        os.makedirs(os.path.dirname(os.path.abspath(args.log)), exist_ok=True)
        out = open(args.log, "a")
        try:
            fcntl.flock(out, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print("another agy-cleanup run holds " + args.log)
            return 0

    mode = "dry-run" if args.dry_run else "delete"
    root_st = lstat(args.root)
    if not is_dir(root_st):
        log(out, mode + " skip: " + args.root + " is not a real directory")
        return 0
    root = os.path.realpath(args.root)

    busy = agy_processes(root, deep=True)
    if busy:
        log(out, mode + " skip: agy running or folder in use: "
            + "; ".join(busy))
        return 0

    before, before_files = tree_size(root)
    log(out, mode + " start root=" + root + " days=" + str(args.days)
        + " size_before=" + str(before) + " files_before="
        + str(before_files))

    cutoff = time.time() - args.days * 86400
    count = 0
    freed = 0
    stopped = False
    for acct, app in accounts(root):
        if stopped:
            break
        for cid in conversation_ids(app):
            got = measure(app, cid)
            if got is None:
                log(out, "keep " + acct[:8] + "/" + cid
                    + " member is not a plain file or directory")
                continue
            newest, size, files, present = got
            if newest > cutoff:
                continue
            idle = (time.time() - newest) / 86400
            line = (acct[:8] + "/" + cid + " idle_days=%.2f files=%d"
                    " bytes=%d members=%s") % (
                idle, files, size,
                ",".join(os.path.relpath(p, app) for p in present))
            if args.dry_run:
                log(out, "would-remove " + line)
                count += 1
                freed += size
                continue
            busy = agy_processes(root, deep=False)
            if busy:
                log(out, "stop: agy started: " + "; ".join(busy))
                stopped = True
                break
            again = measure(app, cid)
            if again is None or again[0] > cutoff:
                log(out, "keep " + acct[:8] + "/" + cid + " changed")
                continue
            for path in present:
                remove(path)
            log(out, "removed " + line)
            count += 1
            freed += size

    after, after_files = tree_size(root)
    verb = "would_free" if args.dry_run else "freed"
    log(out, mode + " done sets=" + str(count) + " " + verb + "="
        + str(freed) + " size_before=" + str(before) + " size_after="
        + str(after) + " files_after=" + str(after_files))
    return 0


sys.exit(main())
