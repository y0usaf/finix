from __future__ import annotations

import configparser
import fnmatch
import json
import os
import re
from pathlib import Path
from typing import Any

try:
    import yaml  # type: ignore
except ImportError:
    yaml = None

CATEGORIES = [
    "identity",
    "packages",
    "services",
    "etc",
    "home",
    "users",
    "groups",
    "kernel",
    "filesystems",
    "sysctl",
    "udev",
    "tmpfiles",
    "wrappers",
    "networking",
    "nix-deps",
]

_NIX_STORE_RE = re.compile(r"/nix/store/[0-9a-z]{32}-[^/\s\"':;),]+")
_LUIN_STORE_RE = re.compile(r"(?:/luin/(?:profiles/[^/\s\"':;),]+(?:/pkgs/[^/\s\"':;),]+)?|pkgs/[0-9a-z]{32}-[^/\s\"':;),]+)|/var/lib/luin(?:/pkgs/[^/\s\"':;),]+)?)")
_LUIN_ETC_BIN_RE = re.compile(r"/etc/luinos/(?:bin|omp-bot-guards|omp-bot|omp-box)(?:/[^/\s\"':;),]+)?")
_SW_PATH_RE = re.compile(r"/run/current-system/sw")
_SHELL_NIX_RE = re.compile(r"/nix/store/[0-9a-z]{32}-[^/\s]+/bin/([A-Za-z0-9._+-]+)")
_SHELL_LUIN_RE = re.compile(r"(?:/luin/profiles/[^/\s]+|/luin/pkgs/[0-9a-z]{32}-[^/\s]+|/var/lib/luin|/run/current-system/sw|/usr|/bin)(?:/bin)?/([A-Za-z0-9._+-]+)")

_NIX_DEP_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("nix-store", re.compile(r"/nix/store")),
    ("nix-var", re.compile(r"/nix/var")),
    ("nix-ro-bridge", re.compile(r"nix-ro-bridge")),
    ("pkg-import-nix", re.compile(r"pkg-import-nix")),
    ("nix-daemon", re.compile(r"\bnix-daemon\b|\bNIX_REMOTE\b")),
    ("nix-profile", re.compile(r"\.nix-profile")),
    ("nixos-runtime", re.compile(r"/var/lib/nixos|/run/booted-system|/nix/profiles")),
]

SERVICE_EQUIV: dict[str, list[str]] = {
    "rtkit-daemon": ["rtkit"],
    "wireguard": ["wireguard-wg0"],
    "tmpfiles-setup": ["tmpfiles-wrappers", "tmpfiles-files"],
    "suid-sgid-wrappers": ["tmpfiles-wrappers"],
    "persist-user-binds": ["persist-binds"],
    "manzil": ["luin-home-*"],
    "sysctl": ["sysctl-*"],
    "modprobe": ["mod-*"],
}


def load_allowlist(path: Path) -> list[tuple[str, str, str]]:
    entries: list[tuple[str, str, str]] = []
    if not path.exists():
        return entries
    for lineno, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = raw.split("\t")
        if len(parts) < 3:
            raise ValueError(f"{path}:{lineno}: expected 'category<TAB>item<TAB>reason', got: {raw!r}")
        cat = parts[0].strip()
        item = parts[1].strip()
        reason = "\t".join(parts[2:]).strip()
        if not reason:
            raise ValueError(f"{path}:{lineno}: allowlist reason cannot be empty")
        entries.append((cat, item, reason))
    return entries


class CategoryResult:
    def __init__(self, name: str) -> None:
        self.name = name
        self.exact: list[dict[str, Any]] = []
        self.semantic: list[dict[str, Any]] = []
        self.missing: list[dict[str, Any]] = []
        self.extra: list[dict[str, Any]] = []
        self.mismatch: list[dict[str, Any]] = []
        self.allowlisted: list[dict[str, Any]] = []
        self.meta: dict[str, Any] = {}

    def record_exact(self, item: str, detail: str = "") -> None:
        self.exact.append({"item": item, "detail": detail})

    def record_semantic(self, item: str, rule: str, detail: str = "") -> None:
        self.semantic.append({"item": item, "rule": rule, "detail": detail})

    def record_diff(
        self,
        kind: str,
        item: str,
        detail: str,
        allowlist: list[tuple[str, str, str]],
        used_rules: set[int],
    ) -> None:
        for idx, (cat, pat, reason) in enumerate(allowlist):
            if cat == self.name and (pat == item or fnmatch.fnmatchcase(item, pat)):
                used_rules.add(idx)
                self.allowlisted.append({
                    "kind": kind,
                    "item": item,
                    "detail": detail,
                    "rule": pat,
                    "reason": reason,
                })
                return
        entry = {"kind": kind, "item": item, "detail": detail}
        if kind == "missing":
            self.missing.append(entry)
        elif kind == "extra":
            self.extra.append(entry)
        else:
            self.mismatch.append(entry)

    def unexplained_count(self) -> int:
        return len(self.missing) + len(self.extra) + len(self.mismatch)

    def to_dict(self) -> dict[str, Any]:
        return {
            "category": self.name,
            "counts": {
                "exact": len(self.exact),
                "semantic": len(self.semantic),
                "missing": len(self.missing),
                "extra": len(self.extra),
                "mismatch": len(self.mismatch),
                "allowlisted": len(self.allowlisted),
                "unexplained": self.unexplained_count(),
            },
            "meta": self.meta,
            "unexplained_items": self.missing + self.extra + self.mismatch,
            "semantic_items": self.semantic,
            "allowlisted_items": self.allowlisted,
        }


def _norm_store(text: str) -> str:
    s = _NIX_STORE_RE.sub("<STORE>", text)
    s = _SW_PATH_RE.sub("<STORE>", s)
    s = _LUIN_STORE_RE.sub("<STORE>", s)
    s = _LUIN_ETC_BIN_RE.sub("<STORE>", s)
    s = re.sub(r"/etc/profiles/per-user/[^/\s:]+", "<USER_PROFILE>", s)
    return s


def _norm_ws(text: str) -> str:
    lines = [re.sub(r"[ \t]+", " ", ln.strip()) for ln in text.splitlines()]
    return "\n".join(ln for ln in lines if ln and not ln.startswith("#"))


def _strip_css_comments(text: str) -> str:
    s = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return _norm_ws(s)


def _norm_ini(text: str) -> dict[str, dict[str, str]] | None:
    cp = configparser.RawConfigParser(strict=False, interpolation=None)
    cp.optionxform = str
    try:
        cp.read_string(text)
    except Exception:
        return None
    if not cp.sections():
        return None
    out: dict[str, dict[str, str]] = {}
    for sec in cp.sections():
        d: dict[str, str] = {}
        for k, v in cp.items(sec):
            d[k.strip()] = v.strip().strip('"')
        out[sec.strip()] = d
    return out


def _parse_yaml_scalar(s: str) -> Any:
    s = s.strip()
    if s == "[]":
        return []
    if s == "{}":
        return {}
    if s in ("true", "True"):
        return True
    if s in ("false", "False"):
        return False
    if s in ("null", "~", ""):
        return None
    if (s.startswith('"') and s.endswith('"')) or (s.startswith("'") and s.endswith("'")):
        try:
            return json.loads(s) if s.startswith('"') else s[1:-1]
        except Exception:
            return s[1:-1]
    if re.match(r"^-?\d+$", s):
        return int(s)
    if re.match(r"^-?\d+\.\d+$", s):
        return float(s)
    return s


def _parse_simple_yaml(text: str) -> Any:
    lines: list[tuple[int, str]] = []
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip(" "))
        lines.append((indent, stripped))
    if not lines:
        return None

    def parse_block(idx: int, min_indent: int) -> tuple[Any, int]:
        if idx >= len(lines):
            return None, idx
        ind0, s0 = lines[idx]
        if s0.startswith("- ") or s0 == "-":
            arr: list[Any] = []
            while idx < len(lines) and lines[idx][0] == ind0 and (lines[idx][1].startswith("- ") or lines[idx][1] == "-"):
                rest = lines[idx][1][2:].strip() if lines[idx][1].startswith("- ") else ""
                idx += 1
                if not rest:
                    val, idx = parse_block(idx, ind0 + 1)
                    arr.append(val)
                elif ":" in rest and not rest.startswith(('"', "'")) and (rest.endswith(":") or ": " in rest):
                    k, v = rest.split(":", 1)
                    item: dict[str, Any] = {}
                    k = k.strip().strip('"').strip("'")
                    v = v.strip()
                    if v == "":
                        item[k], idx = parse_block(idx, ind0 + 2)
                    else:
                        item[k] = _parse_yaml_scalar(v)
                    if idx < len(lines) and lines[idx][0] > ind0:
                        sub, idx = parse_block(idx, lines[idx][0])
                        if isinstance(sub, dict):
                            item.update(sub)
                    arr.append(item)
                else:
                    arr.append(_parse_yaml_scalar(rest))
            return arr, idx
        obj: dict[str, Any] = {}
        while idx < len(lines) and lines[idx][0] == ind0:
            ln = lines[idx][1]
            if ":" not in ln:
                return None, idx
            k, v = ln.split(":", 1)
            k = k.strip().strip('"').strip("'")
            v = v.strip()
            idx += 1
            if v == "":
                if idx < len(lines) and lines[idx][0] > ind0:
                    obj[k], idx = parse_block(idx, lines[idx][0])
                else:
                    obj[k] = None
            else:
                obj[k] = _parse_yaml_scalar(v)
        return obj, idx

    val, end_idx = parse_block(0, 0)
    return val if end_idx == len(lines) else None


def _norm_json_or_yaml(text: str, relpath: str) -> Any:
    try:
        return json.loads(text)
    except Exception:
        pass
    if relpath.endswith(".yml") or relpath.endswith(".yaml"):
        if yaml is not None:
            try:
                return yaml.safe_load(text)
            except Exception:
                pass
        try:
            return _parse_simple_yaml(text)
        except Exception:
            pass
    return None


def _norm_obj(obj: Any) -> Any:
    if isinstance(obj, str):
        return _norm_store(obj)
    if isinstance(obj, list):
        return [_norm_obj(x) for x in obj]
    if isinstance(obj, dict):
        return {k: _norm_obj(v) for k, v in obj.items()}
    return obj


def _compare_text_content(
    ftext: str | None,
    ltext: str | None,
    fhash: str | None,
    lhash: str | None,
    relpath: str,
) -> tuple[str, str]:
    if fhash and lhash and fhash == lhash:
        return ("exact", "sha256")
    if ftext is None or ltext is None:
        return ("mismatch", f"binary/unreadable sha256 finix={fhash} luinos={lhash}")
    if ftext.rstrip("\n") == ltext.rstrip("\n"):
        return ("semantic", "trailing-newline")
    fn = _norm_store(ftext)
    ln = _norm_store(ltext)
    if fn == ln or fn.rstrip("\n") == ln.rstrip("\n"):
        return ("semantic", "nix-store-path")
    fo = _norm_json_or_yaml(ftext, relpath)
    lo = _norm_json_or_yaml(ltext, relpath)
    if fo is not None and lo is not None:
        if fo == lo:
            return ("semantic", "json-yaml-canonical")
        if _norm_obj(fo) == _norm_obj(lo):
            return ("semantic", "json-yaml-canonical+nix-store-path")
    if relpath.endswith((".ini", ".desktop", "git/config", ".conf")):
        fi = _norm_ini(fn)
        li = _norm_ini(ln)
        if fi is not None and li is not None and fi == li:
            return ("semantic", "ini-canonical+nix-store-path")
    if relpath.endswith(".css"):
        if _strip_css_comments(fn) == _strip_css_comments(ln):
            return ("semantic", "css-comments+whitespace")
    if _norm_ws(fn) == _norm_ws(ln):
        return ("semantic", "nix-store-path+whitespace")
    return ("mismatch", f"content differs (finix_sha={str(fhash)[:12]} luinos_sha={str(lhash)[:12]})")


def _strip_pkg_ver(name: str) -> str:
    m = re.match(r"^(.+?)-[0-9][0-9A-Za-z._+-]*$", name)
    return m.group(1) if m else name


def _pkg_keys(p: dict[str, Any]) -> set[str]:
    keys: set[str] = set()
    for field in ("pname", "name", "drv_name"):
        v = p.get(field)
        if v:
            keys.add(v)
            keys.add(_strip_pkg_ver(v))
            base = re.sub(r"-(?:bin|lib|dev|man|out|doc|dnsutils|host|xxd|wrapper)$", "", v)
            keys.add(base)
            keys.add(_strip_pkg_ver(base))
    return keys


def _shell_base(sh: str | None) -> str:
    if not sh:
        return ""
    m = _SHELL_NIX_RE.search(sh)
    if m:
        return m.group(1)
    m = _SHELL_LUIN_RE.search(sh)
    if m:
        return m.group(1)
    return os.path.basename(sh)


def _expand_finix_tree(raw_tree: dict[str, dict[str, Any]], luinos_tree: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
    expanded: dict[str, dict[str, Any]] = {}
    for path, entry in raw_tree.items():
        prefix = path.rstrip("/") + "/"
        l_has_children = any(k.startswith(prefix) for k in luinos_tree)
        if entry.get("kind") == "dir" and entry.get("dir_files") and l_has_children:
            for subrel, meta in entry["dir_files"].items():
                expanded[f"{path.rstrip('/')}/{subrel}"] = meta
        else:
            expanded[path] = entry
    return expanded


def _compare_file_trees(
    r: CategoryResult,
    f_raw: dict[str, dict[str, Any]],
    l_tree: dict[str, dict[str, Any]],
    allowlist: list[tuple[str, str, str]],
    used_rules: set[int],
) -> None:
    f_tree = _expand_finix_tree(f_raw, l_tree)
    for path in sorted(set(f_tree) | set(l_tree)):
        fe = f_tree.get(path)
        le = l_tree.get(path)
        if fe is None:
            r.record_diff("extra", path, f"kind={le['kind']} mode={le.get('mode')}", allowlist, used_rules)
            continue
        if le is None:
            prefix = path.rstrip("/") + "/"
            if fe.get("kind") == "dir" and any(k.startswith(prefix) for k in l_tree):
                sub_count = sum(1 for k in l_tree if k.startswith(prefix))
                r.record_semantic(path, "dir-expanded", f"luinos has {sub_count} files under {prefix}")
                continue
            r.record_diff("missing", path, f"mode={fe.get('mode')} src={fe.get('source')}", allowlist, used_rules)
            continue
        if fe.get("kind") == "unbuilt":
            r.record_semantic(path, "finix-unbuilt-source", f"luinos present (sha={str(le.get('sha256'))[:12]})")
            continue
        if le["kind"] == "symlink":
            lt = le.get("link_target") or ""
            fs = fe.get("source") or ""
            if path == "mtab" and lt == "/proc/mounts":
                r.record_exact(path, lt)
                continue
            if lt == fs:
                r.record_exact(path, lt)
                continue
            if fe.get("kind") in ("dir", "file") and (
                _norm_store(lt) == _norm_store(fs)
                or (os.path.basename(lt) and os.path.basename(lt) == os.path.basename(fs))
                or lt.startswith("/luin/")
                or lt.startswith("/var/lib/luin/")
            ):
                r.record_semantic(path, "symlink-store-path", f"finix={fs} luinos={lt}")
                continue
        status, info = _compare_text_content(fe.get("text"), le.get("text"), fe.get("sha256"), le.get("sha256"), path)
        if status == "exact":
            r.record_exact(path, info)
        elif status == "semantic":
            r.record_semantic(path, info)
        else:
            r.record_diff("mismatch", path, info, allowlist, used_rules)


def _scan_nix_patterns(text: str) -> list[str]:
    return [name for name, rx in _NIX_DEP_PATTERNS if rx.search(text)]


def _luin_closure_from_db(roots: list[str], db_dir: Path) -> tuple[set[str], list[str]]:
    visited: set[str] = set()
    nixref_hits: list[str] = []
    stack = list(roots)
    while stack:
        cur = stack.pop()
        if cur in visited:
            continue
        visited.add(cur)
        df = db_dir / cur
        if not df.is_file():
            continue
        for ln in df.read_text(errors="replace").splitlines():
            if ln.startswith("ref "):
                ref = ln[4:].strip()
                if ref and ref not in visited:
                    stack.append(ref)
            elif ln.startswith("nixref "):
                nixref_hits.append(f"{cur}:{ln}")
    return visited, nixref_hits


def _spot_check_luin_pkgs(closure: set[str], roots: list[str], pkgs_dir: Path) -> tuple[int, int, list[str]]:
    key_prefixes = (
        "bash-interactive-", "openssh-", "chrony-", "util-linux-", "coreutils-",
        "luin-0.2", "luin-pkgs", "luinc-", "luinit-ctl", "nftables-", "tailscale-",
        "sudo-", "shadow-", "git-", "jq-", "curl-", "python3-", "nginx-", "forgejo-",
        "mdevd-", "docker-", "elogind-", "tomoe-", "tern-",
    )
    selected: list[str] = []
    seen: set[str] = set()
    for bn in roots:
        drv = bn[33:] if len(bn) > 33 else bn
        if any(drv.startswith(p) for p in key_prefixes) and bn not in seen:
            seen.add(bn)
            selected.append(bn)
    for bn in sorted(closure):
        if len(selected) >= 32:
            break
        if bn not in seen:
            seen.add(bn)
            selected.append(bn)
    files_checked = 0
    hits: list[str] = []
    skip_ext = (".gz", ".xz", ".zst", ".bz2", ".zip", ".jar", ".whl", ".asar", ".ko")
    for bn in selected:
        pdir = pkgs_dir / bn
        if not pdir.is_dir():
            continue
        pkg_files = 0
        for dp, dnames, fnames in os.walk(pdir, followlinks=False):
            dnames.sort()
            fnames.sort()
            for fn in fnames:
                if pkg_files >= 40:
                    break
                if fn.endswith(skip_ext):
                    continue
                fp = Path(dp) / fn
                if fp.is_symlink() or not fp.is_file():
                    continue
                try:
                    st = fp.stat()
                    if st.st_size > 16 * 1024 * 1024:
                        continue
                    data = fp.read_bytes()
                except OSError:
                    continue
                files_checked += 1
                pkg_files += 1
                if b"/nix/store/" in data:
                    hits.append(f"{bn}/{fp.relative_to(pdir).as_posix()}")
            if pkg_files >= 40:
                break
    return len(selected), files_checked, hits


def _check_nix_deps(
    r: CategoryResult,
    luinos: dict[str, Any],
    allowlist: list[tuple[str, str, str]],
    used_rules: set[int],
) -> None:
    host = luinos["meta"]["host"]
    bad_cells = [
        c for c in sorted(luinos.get("services", {}))
        if c == "nix-daemon" or c.startswith("nix-") or "nix-ro-bridge" in c
    ]
    if bad_cells:
        for c in bad_cells:
            r.record_diff("mismatch", f"cell:{c}", "Nix cell present in LuinOS plan", allowlist, used_rules)
    else:
        r.record_exact("cells:no-nix-daemon", f"checked {len(luinos.get('services', {}))} cells")

    mounts = luinos.get("filesystems", {}).get("mounts", {})
    nix_mounts = [
        m for m, info in sorted(mounts.items())
        if m == "/nix" or m.startswith("/nix/") or any("@nix" in o for o in info.get("options", []))
    ]
    if nix_mounts:
        for m in nix_mounts:
            r.record_diff("mismatch", f"mount:{m}", f"Nix mount present: {mounts[m]}", allowlist, used_rules)
    else:
        r.record_exact("mounts:no-nix-mount", f"checked {len(mounts)} mounts")

    luin_mnt = mounts.get("/luin")
    if luin_mnt and any("subvol=@luin" in o for o in luin_mnt.get("options", [])):
        r.record_exact("mounts:luin-store", f"{luin_mnt.get('fsType')} subvol=@luin")
    else:
        r.record_diff("missing", "mounts:luin-store", "missing /luin btrfs @luin mount via (luin-store ...)", allowlist, used_rules)

    etc_tree = luinos.get("etc", {})
    etc_hits = 0
    for rel, info in sorted(etc_tree.items()):
        hay = (info.get("text") or "") + "\n" + (info.get("link_target") or "")
        found = _scan_nix_patterns(hay)
        if rel in ("luinos/stage1.conf", "luinos/stage1-mounts.list") and ("/sysroot/nix" in hay or "@nix" in hay):
            found.append("stage1-nix-mount")
        if found:
            etc_hits += 1
            r.record_diff("mismatch", f"etc:{rel}", f"patterns={','.join(sorted(set(found)))}", allowlist, used_rules)
    if etc_hits == 0:
        r.record_exact("etc:no-nix-deps", f"scanned {len(etc_tree)} etc entries")

    home_tree = luinos.get("home", {})
    home_hits = 0
    for rel, info in sorted(home_tree.items()):
        hay = (info.get("text") or "") + "\n" + (info.get("link_target") or "")
        found = _scan_nix_patterns(hay)
        if found:
            home_hits += 1
            r.record_diff("mismatch", f"home:{rel}", f"patterns={','.join(sorted(set(found)))}", allowlist, used_rules)
    if home_hits == 0:
        r.record_exact("home:no-nix-deps", f"scanned {len(home_tree)} home entries")

    tf_map = {t["path"]: t for t in luinos.get("tmpfiles", [])}
    sw = tf_map.get("/run/current-system/sw")
    if sw and sw.get("type") == "L+" and sw.get("arg") == "/luin/profiles/system":
        r.record_exact("compat:/run/current-system/sw", "-> /luin/profiles/system")
    else:
        r.record_diff("missing", "compat:/run/current-system/sw", "missing symlink /run/current-system/sw -> /luin/profiles/system", allowlist, used_rules)

    if "/run/wrappers" in mounts:
        r.record_exact("compat:/run/wrappers", "tmpfs mount present")
    else:
        r.record_diff("missing", "compat:/run/wrappers", "missing /run/wrappers mount", allowlist, used_rules)

    per_user = [p for p, t in tf_map.items() if p.startswith("/etc/profiles/per-user/") and t.get("type") == "L+"]
    if per_user:
        r.record_exact("compat:/etc/profiles/per-user", f"{len(per_user)} user profile links")
    else:
        r.record_diff("missing", "compat:/etc/profiles/per-user", "missing /etc/profiles/per-user/* compat symlinks", allowlist, used_rules)

    ca_link = tf_map.get("/etc/ssl/certs/ca-certificates.crt")
    if ca_link and ca_link.get("arg", "").startswith("/luin/profiles/system/"):
        r.record_exact("compat:ca-certificates", ca_link["arg"])
    else:
        r.record_diff("missing", "compat:ca-certificates", "missing /etc/ssl/certs/ca-certificates.crt -> /luin/profiles/system/...", allowlist, used_rules)

    nix_var_tfs = [p for p in sorted(tf_map) if p.startswith("/nix/")]
    if nix_var_tfs:
        for p in nix_var_tfs:
            r.record_diff("mismatch", f"tmpfile:{p}", "Nix tmpfile present", allowlist, used_rules)
    else:
        r.record_exact("compat:no-nix-var-tmpfiles", "0 /nix/* tmpfiles")

    sprof = luinos.get("store_profiles", {})
    sys_prof = sprof.get("system", [])
    if not sys_prof:
        r.record_diff("missing", "profile:system", "no (store-profile \"system\" ...) declared", allowlist, used_rules)
        return
    r.record_exact("profile:system-declared", f"{len(sys_prof)} roots")

    bad_prof = [
        e["name"] for e in sys_prof
        if "/nix/store" in e.get("store_path", "")
        or e["name"] in ("nix", "nix-daemon", "nh-wrapped")
        or e.get("drv_name", "").startswith("nix-2.")
    ]
    if bad_prof:
        for b in bad_prof:
            r.record_diff("mismatch", f"profile-pkg:{b}", "Nix package in system store-profile", allowlist, used_rules)
    else:
        r.record_exact("profile:no-nix-pkgs", f"checked {len(sys_prof)} profile entries")

    luin_root = Path(os.environ.get("LUIN_STORE_ROOT", "/luin"))
    db_dir = luin_root / "db"
    pkgs_dir = luin_root / "pkgs"
    prof_dir = luin_root / "profiles"
    prof_name = f"system-{host}" if (prof_dir / f"system-{host}").exists() else "system"
    if db_dir.is_dir() and pkgs_dir.is_dir():
        roots = [e["store_basename"] for e in sys_prof]
        missing_db = [bn for bn in roots if not (db_dir / bn).is_file() or not (pkgs_dir / bn).exists()]
        if missing_db:
            for bn in missing_db[:20]:
                r.record_diff("missing", f"store-path:{bn}", "not imported into /luin/pkgs", allowlist, used_rules)
        else:
            r.record_exact("store:all-roots-present", f"{len(roots)}/{len(roots)} in /luin/db")
        closure, nixref_hits = _luin_closure_from_db(roots, db_dir)
        if nixref_hits:
            for nh in nixref_hits[:20]:
                r.record_diff("mismatch", f"closure-nixref:{nh}", "db recorded nixref", allowlist, used_rules)
        else:
            r.record_exact("closure:db-zero-nixref", f"{len(closure)} closure paths")
        n_pkgs, n_files, spot_hits = _spot_check_luin_pkgs(closure, roots, pkgs_dir)
        if spot_hits:
            for sh_hit in spot_hits[:20]:
                r.record_diff("mismatch", f"closure-spot:{sh_hit}", "/nix/store string in uncompressed file", allowlist, used_rules)
        else:
            r.record_exact("closure:spot-check-clean", f"{n_files} files across {n_pkgs} pkgs")
        r.meta = {
            "profile_name": prof_name,
            "profile_roots": len(roots),
            "luin_closure_paths": len(closure),
            "spot_checked_pkgs": n_pkgs,
            "spot_checked_files": n_files,
            "spot_hits": len(spot_hits),
        }


def compare_host(
    finix: dict[str, Any],
    luinos: dict[str, Any],
    allowlist: list[tuple[str, str, str]],
) -> dict[str, Any]:
    used_rules: set[int] = set()
    results: dict[str, CategoryResult] = {c: CategoryResult(c) for c in CATEGORIES}

    r = results["identity"]
    for key in ("hostname", "timeZone", "locale"):
        fv = finix["identity"].get(key) or ""
        lv = luinos["identity"].get(key) or ""
        if fv == lv:
            r.record_exact(key, lv)
        else:
            r.record_diff("mismatch", key, f"finix={fv!r} luinos={lv!r}", allowlist, used_rules)

    r = results["packages"]
    f_pkgs = finix.get("packages", [])
    l_pkgs = luinos.get("packages", [])
    closure = finix.get("closure", {})
    r.meta = {
        "finix_system_packages": len(f_pkgs),
        "luinos_catalog_entries": len(l_pkgs),
        "closure_source": closure.get("source"),
        "closure_store_paths": closure.get("store_paths", 0),
        "closure_unique_names": len(closure.get("unique_names", [])),
        "strategies": {},
    }
    for lp in l_pkgs:
        st = lp.get("strategy", "unknown")
        r.meta["strategies"][st] = r.meta["strategies"].get(st, 0) + 1

    l_by_drv: dict[str, list[tuple[int, dict[str, Any]]]] = {}
    l_by_key: dict[str, list[tuple[int, dict[str, Any]]]] = {}
    l_matched: set[int] = set()
    for i, lp in enumerate(l_pkgs):
        l_by_drv.setdefault(lp["drv_name"], []).append((i, lp))
        for k in _pkg_keys(lp):
            l_by_key.setdefault(k, []).append((i, lp))

    seen_f_names: set[str] = set()
    for fp in f_pkgs:
        fname = fp.get("name") or fp.get("pname") or ""
        if fname in seen_f_names:
            continue
        seen_f_names.add(fname)
        if fname in l_by_drv:
            for idx, lp in l_by_drv[fname]:
                l_matched.add(idx)
            _, lp = l_by_drv[fname][0]
            r.record_exact(fname, f"strategy={lp['strategy']}")
            continue
        matched_list: list[tuple[int, dict[str, Any]]] = []
        for k in _pkg_keys(fp):
            if k in l_by_key:
                matched_list.extend(l_by_key[k])
        if matched_list:
            for idx, _ in matched_list:
                l_matched.add(idx)
            _, lp = matched_list[0]
            r.record_semantic(fname, "pkg-name-match", f"catalog={lp['name']} ({lp['drv_name']}, strategy={lp['strategy']})")
        else:
            r.record_diff("missing", fname, f"pname={fp.get('pname')} version={fp.get('version')}", allowlist, used_rules)

    for i, lp in enumerate(l_pkgs):
        if i not in l_matched:
            r.record_diff("extra", lp["name"], f"drv={lp['drv_name']} strategy={lp['strategy']}", allowlist, used_rules)

    r = results["services"]
    l_cells = luinos.get("services", {})
    matched_cells: set[str] = set()
    f_units: dict[str, dict[str, Any]] = {}
    for kind_key in ("services", "tasks", "run", "ttys"):
        for uname, uval in finix.get("services", {}).get(kind_key, {}).items():
            if not uval.get("enable", True):
                continue
            item_name = uname if kind_key != "ttys" else f"tty-{uname}"
            f_units[item_name] = {"kind": kind_key, "raw_name": uname, **uval}

    for uname, uinfo in sorted(f_units.items()):
        norm_name = uname.replace("@", "-")
        if uname in l_cells:
            matched_cells.add(uname)
            r.record_exact(uname, f"kind={uinfo['kind']}")
        elif norm_name in l_cells:
            matched_cells.add(norm_name)
            r.record_semantic(uname, "at-to-dash", f"cell={norm_name}")
        elif uname in SERVICE_EQUIV:
            found_cells: list[str] = []
            for pat in SERVICE_EQUIV[uname]:
                for cname in l_cells:
                    if fnmatch.fnmatchcase(cname, pat):
                        found_cells.append(cname)
                        matched_cells.add(cname)
            if found_cells:
                r.record_semantic(uname, "structural-equiv", f"cells={','.join(sorted(found_cells)[:5])}")
            else:
                r.record_diff("missing", uname, f"kind={uinfo['kind']} cmd={uinfo.get('command')}", allowlist, used_rules)
        else:
            r.record_diff("missing", uname, f"kind={uinfo['kind']} user={uinfo.get('user')}", allowlist, used_rules)

    for cname in sorted(l_cells):
        if cname not in matched_cells:
            r.record_diff("extra", cname, f"plan_hash={l_cells[cname]['hash']}", allowlist, used_rules)

    _compare_file_trees(results["etc"], finix.get("etc", {}), luinos.get("etc", {}), allowlist, used_rules)

    f_home_all = finix.get("home", {})
    f_home: dict[str, dict[str, Any]] = {}
    if len(f_home_all) == 1:
        f_home = next(iter(f_home_all.values()))
    else:
        for _, files in f_home_all.items():
            for k, v in files.items():
                f_home[k] = v
    _compare_file_trees(results["home"], f_home, luinos.get("home", {}), allowlist, used_rules)

    r = results["users"]
    f_users = finix.get("users", {})
    l_users = luinos.get("users", {})
    for uname in sorted(set(f_users) | set(l_users)):
        fu = f_users.get(uname)
        lu = l_users.get(uname)
        if fu is None:
            r.record_diff("extra", uname, f"uid={lu['uid']}", allowlist, used_rules)
            continue
        if lu is None:
            r.record_diff("missing", uname, f"uid={fu.get('uid')} home={fu.get('home')}", allowlist, used_rules)
            continue
        diffs: list[str] = []
        sem_rules: list[str] = []
        if fu.get("uid") is not None and fu["uid"] != lu["uid"]:
            diffs.append(f"uid finix={fu['uid']} luinos={lu['uid']}")
        if fu.get("home") and fu["home"] != lu["home"]:
            diffs.append(f"home finix={fu['home']} luinos={lu['home']}")
        if fu.get("group") and fu["group"] != lu["group"]:
            diffs.append(f"group finix={fu['group']} luinos={lu['group']}")
        f_sh, l_sh = fu.get("shell") or "", lu.get("shell") or ""
        if f_sh != l_sh:
            fb, lb = _shell_base(f_sh), _shell_base(l_sh)
            if fb == lb or (fb in ("nologin", "false") and lb in ("nologin", "false")):
                sem_rules.append("shell-path")
            else:
                diffs.append(f"shell finix={f_sh} luinos={l_sh}")
        f_eg = sorted(g for g in set(fu.get("extraGroups") or []) if g != fu.get("group"))
        l_eg = sorted(g for g in set(lu.get("extraGroups") or []) if g != lu.get("group"))
        if f_eg != l_eg:
            diffs.append(f"extraGroups finix={f_eg} luinos={l_eg}")
        if diffs:
            r.record_diff("mismatch", uname, "; ".join(diffs), allowlist, used_rules)
        elif sem_rules:
            r.record_semantic(uname, "+".join(sem_rules), f"uid={lu['uid']} shell={_shell_base(l_sh)}")
        else:
            r.record_exact(uname, f"uid={lu['uid']}")

    r = results["groups"]
    f_groups = finix.get("groups", {})
    l_groups = luinos.get("groups", {})
    for gname in sorted(set(f_groups) | set(l_groups)):
        fg = f_groups.get(gname)
        lg = l_groups.get(gname)
        if fg is None:
            r.record_diff("extra", gname, f"gid={lg['gid']}", allowlist, used_rules)
            continue
        if lg is None:
            r.record_diff("missing", gname, f"gid={fg.get('gid')}", allowlist, used_rules)
            continue
        diffs = []
        if fg.get("gid") is not None and fg["gid"] != lg["gid"]:
            diffs.append(f"gid finix={fg['gid']} luinos={lg['gid']}")
        f_mems = set(fg.get("members") or [])
        for un, uu in f_users.items():
            if gname in (uu.get("extraGroups") or []):
                f_mems.add(un)
        l_mems = set(lg.get("members") or [])
        if f_mems != l_mems:
            diffs.append(f"members finix={sorted(f_mems)} luinos={sorted(l_mems)}")
        if diffs:
            r.record_diff("mismatch", gname, "; ".join(diffs), allowlist, used_rules)
        else:
            r.record_exact(gname, f"gid={lg['gid']}")

    r = results["kernel"]
    fk = finix.get("kernel", {})
    lk = luinos.get("kernel", {})
    if fk.get("version") == lk.get("version"):
        r.record_exact("version", lk.get("version", ""))
    else:
        r.record_diff("mismatch", "version", f"finix={fk.get('version')} luinos={lk.get('version')}", allowlist, used_rules)
    for p in fk.get("params", []):
        if p in lk.get("params", []):
            r.record_exact(f"param:{p}")
        else:
            r.record_diff("missing", f"param:{p}", "kernel param missing in luinos/kernel.params", allowlist, used_rules)
    for p in lk.get("params", []):
        if p not in fk.get("params", []):
            r.record_diff("extra", f"param:{p}", "extra kernel param in luinos/kernel.params", allowlist, used_rules)
    f_mods = set(fk.get("modules", []))
    l_mods = set(lk.get("modules", []))
    for m in sorted(f_mods | l_mods):
        if m in f_mods and m in l_mods:
            r.record_exact(f"module:{m}")
        elif m in f_mods:
            r.record_diff("missing", f"module:{m}", "kernel module not loaded via mod-* cell", allowlist, used_rules)
        else:
            r.record_diff("extra", f"module:{m}", "extra kernel module cell in luinos", allowlist, used_rules)
    l_initrd = set(lk.get("initrd_modules", []))
    f_initrd_core = set(fk.get("initrdKernel", []))
    for m in sorted(f_initrd_core):
        if m in l_initrd:
            r.record_exact(f"initrd:{m}")
        else:
            r.record_diff("missing", f"initrd:{m}", "initrd.kernelModules entry missing in boot.conf/stage1.conf", allowlist, used_rules)
    for m in sorted(l_initrd - f_initrd_core):
        if m in set(fk.get("initrdAvailable", [])):
            r.record_exact(f"initrd:{m}")
        else:
            r.record_diff("extra", f"initrd:{m}", "extra initrd module in luinos", allowlist, used_rules)
    f_fw = fk.get("firmware", [])
    l_fw = lk.get("firmware", "")
    if f_fw:
        if l_fw:
            r.record_semantic("firmware", "firmware-decl", f"finix={f_fw} luinos={l_fw}")
        else:
            r.record_diff("missing", "firmware", f"finix={f_fw} (no firmware= in luinos/boot.conf)", allowlist, used_rules)

    r = results["filesystems"]
    f_fs = finix.get("filesystems", {}).get("mounts", {})
    l_fs = luinos.get("filesystems", {}).get("mounts", {})
    for mnt in sorted(set(f_fs) | set(l_fs)):
        ff = f_fs.get(mnt)
        lf = l_fs.get(mnt)
        if ff is None:
            r.record_diff("extra", mnt, f"fstype={lf.get('fsType')} dev={lf.get('device')}", allowlist, used_rules)
            continue
        if lf is None:
            r.record_diff("missing", mnt, f"fstype={ff.get('fsType')} dev={ff.get('device')}", allowlist, used_rules)
            continue
        if "bind" in ff.get("options", []) and "bind" in lf.get("options", []) and ff.get("device") == lf.get("device"):
            r.record_semantic(mnt, "persist-bind", f"dev={lf.get('device')}")
        elif ff.get("fsType") == lf.get("fsType") and ff.get("device") == lf.get("device"):
            if set(ff.get("options", [])) == set(lf.get("options", [])):
                r.record_exact(mnt, ff.get("fsType", ""))
            else:
                r.record_semantic(mnt, "mount-options", f"finix={ff.get('options')} luinos={lf.get('options')}")
        else:
            r.record_diff(
                "mismatch", mnt,
                f"finix=({ff.get('fsType')},{ff.get('device')}) luinos=({lf.get('fsType')},{lf.get('device')})",
                allowlist, used_rules,
            )
    f_has_zram = "zram-swap" in finix.get("services", {}).get("tasks", {}) or bool(finix.get("filesystems", {}).get("zramSwap", {}).get("enable"))
    l_has_zram = luinos.get("filesystems", {}).get("has_zram", False)
    if f_has_zram == l_has_zram:
        r.record_exact("zram-swap", f"enabled={l_has_zram}")
    else:
        r.record_diff("mismatch", "zram-swap", f"finix={f_has_zram} luinos={l_has_zram}", allowlist, used_rules)

    r = results["sysctl"]
    f_sc = {k: ("1" if v is True else "0" if v is False else str(v)) for k, v in finix.get("sysctl", {}).items() if v is not None}
    l_sc = luinos.get("sysctl", {})
    for k in sorted(set(f_sc) | set(l_sc)):
        if k not in l_sc:
            r.record_diff("missing", k, f"finix={f_sc[k]}", allowlist, used_rules)
        elif k not in f_sc:
            r.record_diff("extra", k, f"luinos={l_sc[k]}", allowlist, used_rules)
        elif f_sc[k] == l_sc[k]:
            r.record_exact(k, l_sc[k])
        else:
            r.record_diff("mismatch", k, f"finix={f_sc[k]} luinos={l_sc[k]}", allowlist, used_rules)

    r = results["udev"]
    f_udev = finix.get("udev", {})
    l_udev = luinos.get("udev", {})
    if f_udev.get("enable", False):
        stock_prefixes = ("upower-", "udisks-", "bluez-", "networkmanager-", "wpa_supplicant-", "eudev-", "systemd-", "lvm2-", "btrfs-progs-", "mdadm-", "fwupd-", "power-profiles-daemon-", "libinput-", "pipewire-", "alsa-", "elogind-", "brightnessctl-")
        f_custom_rules: dict[str, str] = {}
        for pname, rfiles in f_udev.get("package_rules", {}).items():
            if any(pname.startswith(sp) for sp in stock_prefixes):
                continue
            for rf in rfiles:
                f_custom_rules[rf] = pname
        l_rules = l_udev.get("rules", {})
        for rf in sorted(set(f_custom_rules) | set(l_rules)):
            if rf in f_custom_rules and rf in l_rules:
                fhash = f_udev.get("rules_dir_files", {}).get(rf)
                lhash = l_rules[rf].get("sha256")
                if fhash and lhash and fhash == lhash:
                    r.record_exact(rf, f"pkg={f_custom_rules[rf]}")
                else:
                    r.record_semantic(rf, "udev-rule-present", f"pkg={f_custom_rules[rf]}")
            elif rf in f_custom_rules:
                r.record_diff("missing", rf, f"from udev package {f_custom_rules[rf]}", allowlist, used_rules)
            else:
                r.record_diff("extra", rf, "extra custom udev rule in luinos", allowlist, used_rules)
    else:
        if not l_udev.get("rules"):
            r.record_exact("udev-disabled", "mdevd/no udev")
        else:
            for rf in sorted(l_udev["rules"]):
                r.record_diff("extra", rf, "udev disabled in finix", allowlist, used_rules)

    r = results["tmpfiles"]
    f_tf_map: dict[str, dict[str, str]] = {}
    for line in finix.get("tmpfiles", {}).get("rules", []):
        parts = line.split()
        if len(parts) >= 2:
            f_tf_map[parts[1]] = {
                "type": parts[0],
                "path": parts[1],
                "mode": parts[2] if len(parts) > 2 else "-",
                "user": parts[3] if len(parts) > 3 else "-",
                "group": parts[4] if len(parts) > 4 else "-",
                "arg": parts[6] if len(parts) > 6 else "",
            }
    l_tf_map = {t["path"]: t for t in luinos.get("tmpfiles", [])}
    for path in sorted(set(f_tf_map) | set(l_tf_map)):
        ft = f_tf_map.get(path)
        lt = l_tf_map.get(path)
        if ft is None:
            r.record_diff("extra", path, f"type={lt['type']} mode={lt['mode']}", allowlist, used_rules)
        elif lt is None:
            r.record_diff("missing", path, f"type={ft['type']} mode={ft['mode']}", allowlist, used_rules)
        else:
            if ft["type"].rstrip("+") == lt["type"].rstrip("+"):
                if ft["arg"] and lt["arg"] and _norm_store(ft["arg"]) == _norm_store(lt["arg"]):
                    if ft["arg"] == lt["arg"]:
                        r.record_exact(path, f"{lt['type']} -> {lt['arg']}")
                    else:
                        r.record_semantic(path, "nix-store-path", f"finix={ft['arg']} luinos={lt['arg']}")
                else:
                    r.record_exact(path, f"{lt['type']} {lt['mode']}")
            else:
                r.record_diff("mismatch", path, f"type finix={ft['type']} luinos={lt['type']}", allowlist, used_rules)

    r = results["wrappers"]
    f_wrap = finix.get("wrappers", {})
    l_wrap = luinos.get("wrappers", {})
    for prog in sorted(set(f_wrap) | set(l_wrap)):
        fw = f_wrap.get(prog)
        lw = l_wrap.get(prog)
        if fw is None:
            r.record_diff("extra", prog, f"mode={lw['mode']}", allowlist, used_rules)
        elif lw is None:
            r.record_diff("missing", prog, f"setuid={fw['setuid']} owner={fw['owner']}:{fw['group']}", allowlist, used_rules)
        else:
            diffs = []
            if bool(fw.get("setuid")) != bool(lw.get("setuid")):
                diffs.append(f"setuid finix={fw['setuid']} luinos={lw['setuid']}")
            if bool(fw.get("setgid")) != bool(lw.get("setgid")):
                diffs.append(f"setgid finix={fw['setgid']} luinos={lw['setgid']}")
            if diffs:
                r.record_diff("mismatch", prog, "; ".join(diffs), allowlist, used_rules)
            else:
                r.record_exact(prog, f"mode={lw['mode']} {lw['owner']}:{lw['group']}")

    r = results["networking"]
    fn = finix.get("networking", {})
    ln = luinos.get("networking", {})
    f_ports = sorted(fn.get("sshPorts") or [])
    l_ports = sorted(ln.get("sshPorts") or [])
    if f_ports == l_ports:
        r.record_exact("sshd.ports", str(l_ports))
    else:
        r.record_diff("mismatch", "sshd.ports", f"finix={f_ports} luinos={l_ports}", allowlist, used_rules)
    f_hosts = {ip: sorted(set(names)) for ip, names in fn.get("hosts", {}).items()}
    l_hosts = {ip: sorted(set(names)) for ip, names in ln.get("hosts", {}).items()}
    for ip in sorted(set(f_hosts) | set(l_hosts)):
        if ip not in l_hosts:
            r.record_diff("missing", f"host:{ip}", f"finix={f_hosts[ip]}", allowlist, used_rules)
        elif ip not in f_hosts:
            r.record_diff("extra", f"host:{ip}", f"luinos={l_hosts[ip]}", allowlist, used_rules)
        elif f_hosts[ip] == l_hosts[ip]:
            r.record_exact(f"host:{ip}", ",".join(l_hosts[ip]))
        else:
            r.record_diff("mismatch", f"host:{ip}", f"finix={f_hosts[ip]} luinos={l_hosts[ip]}", allowlist, used_rules)
    if fn.get("nftablesEnable"):
        enabled_tables = {k: v for k, v in fn.get("nftablesTables", {}).items() if v.get("enable", True)}
        for tname, tval in sorted(enabled_tables.items()):
            f_body = _norm_ws(tval.get("content") or "")
            l_conf = ln.get("nftables_conf") or ""
            l_norm = _norm_ws(l_conf)
            if f_body and f_body in l_norm:
                r.record_exact(f"nftables:{tname}", "rules match")
            elif f_body:
                strip_c = lambda s: re.sub(r'\s+comment\s+"[^"]*"', "", s)
                f_lines = [x for x in f_body.splitlines() if x not in ("{", "}")]
                l_lines = [
                    x for x in l_norm.splitlines()
                    if not x.startswith("table ") and not x.startswith("flush table ") and x not in ("{", "}")
                ]
                if l_lines and l_lines[-1] == "}":
                    l_lines = l_lines[:-1]
                if f_lines == l_lines:
                    r.record_semantic(f"nftables:{tname}", "nft-whitespace")
                elif [strip_c(x) for x in f_lines] == [strip_c(x) for x in l_lines]:
                    r.record_semantic(f"nftables:{tname}", "nft-comments")
                else:
                    missing_r = [x for x in f_lines if x not in l_lines]
                    extra_r = [x for x in l_lines if x not in f_lines]
                    r.record_diff(
                        "mismatch", f"nftables:{tname}",
                        f"missing={missing_r[:3]} extra={extra_r[:3]}",
                        allowlist, used_rules,
                    )
    _check_nix_deps(results["nix-deps"], luinos, allowlist, used_rules)

    unused_allowlist = [
        {"category": cat, "item": pat, "reason": reason}
        for idx, (cat, pat, reason) in enumerate(allowlist)
        if idx not in used_rules
    ]

    totals = {
        k: sum(results[c].to_dict()["counts"][k] for c in CATEGORIES)
        for k in ("exact", "semantic", "missing", "extra", "mismatch", "allowlisted", "unexplained")
    }

    return {
        "host": luinos["meta"]["host"],
        "passed": totals["unexplained"] == 0,
        "luinos_meta": luinos["meta"],
        "live_crosscheck": finix.get("live_crosscheck"),
        "totals": totals,
        "categories": {c: results[c].to_dict() for c in CATEGORIES},
        "unused_allowlist": unused_allowlist,
    }
