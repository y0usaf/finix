from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
BUILD_SH = REPO_ROOT / "luinos" / "build.sh"


def _walk_tree(root: Path, store_prefix: str) -> dict[str, dict[str, Any]]:
    out: dict[str, dict[str, Any]] = {}
    if not root.exists():
        return out
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        dirnames.sort()
        filenames.sort()
        dp = Path(dirpath)
        for name in filenames + [d for d in dirnames if (dp / d).is_symlink()]:
            p = dp / name
            rel = p.relative_to(root).as_posix()
            is_link = p.is_symlink()
            raw_target = os.readlink(p) if is_link else None
            if is_link and raw_target and raw_target.startswith(store_prefix):
                gen_link = Path(raw_target)
                if gen_link.is_symlink():
                    gt = os.readlink(gen_link)
                    if not gt.startswith(store_prefix) and not gt.startswith("../../objects/") and not gt.startswith("../objects/"):
                        out[rel] = {
                            "kind": "symlink",
                            "link_target": gt,
                            "mode": "symlink",
                            "sha256": None,
                            "text": None,
                        }
                        continue
                resolved = p.resolve()
                if resolved.is_symlink():
                    out[rel] = {
                        "kind": "symlink",
                        "link_target": os.readlink(resolved),
                        "mode": "symlink",
                        "sha256": None,
                        "text": None,
                    }
                    continue
                if resolved.is_file():
                    raw = resolved.read_bytes()
                    st = resolved.stat()
                    text: str | None
                    binary = False
                    try:
                        text = raw.decode("utf-8")
                    except UnicodeDecodeError:
                        text = None
                        binary = True
                    out[rel] = {
                        "kind": "file",
                        "mode": oct(st.st_mode & 0o7777)[2:].zfill(4),
                        "sha256": hashlib.sha256(raw).hexdigest(),
                        "size": len(raw),
                        "text": text,
                        "binary": binary,
                        "managed_via": "store-symlink",
                    }
                elif resolved.is_dir():
                    out[rel] = {"kind": "dir", "mode": "dir", "sha256": None, "text": None}
                else:
                    gt = os.readlink(gen_link) if gen_link.is_symlink() else raw_target
                    out[rel] = {
                        "kind": "symlink",
                        "link_target": gt,
                        "mode": "symlink",
                        "sha256": None,
                        "text": None,
                    }
            elif is_link:
                out[rel] = {
                    "kind": "symlink",
                    "link_target": raw_target,
                    "mode": "symlink",
                    "sha256": None,
                    "text": None,
                }
            elif p.is_file():
                raw = p.read_bytes()
                st = p.stat()
                text = None
                binary = False
                try:
                    text = raw.decode("utf-8")
                except UnicodeDecodeError:
                    binary = True
                out[rel] = {
                    "kind": "file",
                    "mode": oct(st.st_mode & 0o7777)[2:].zfill(4),
                    "sha256": hashlib.sha256(raw).hexdigest(),
                    "size": len(raw),
                    "text": text,
                    "binary": binary,
                    "managed_via": "copy",
                }
    return out


def _parse_passwd(text: str) -> dict[str, dict[str, Any]]:
    users: dict[str, dict[str, Any]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split(":")
        if len(parts) >= 7:
            users[parts[0]] = {
                "uid": int(parts[2]),
                "gid": int(parts[3]),
                "home": parts[5],
                "shell": parts[6],
                "extraGroups": [],
            }
    return users


def _parse_group(text: str) -> dict[str, dict[str, Any]]:
    groups: dict[str, dict[str, Any]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split(":")
        if len(parts) >= 4:
            members = [m for m in parts[3].split(",") if m]
            groups[parts[0]] = {
                "gid": int(parts[2]),
                "members": members,
            }
    return groups


def _parse_packages_catalog(text: str) -> list[dict[str, Any]]:
    pkgs: list[dict[str, Any]] = []
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split("\t")
        if len(parts) >= 4:
            pkgs.append({
                "name": parts[0],
                "bucket": parts[1],
                "strategy": parts[2],
                "drv_name": parts[3],
                "nix_store_path": parts[4] if len(parts) >= 5 else "",
            })
    return pkgs


def _parse_store_profiles(text: str) -> dict[str, list[dict[str, Any]]]:
    profiles: dict[str, list[dict[str, Any]]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split("\t")
        if len(parts) < 2:
            continue
        prof, spec = parts[0].strip(), parts[1].strip()
        if "=" in spec:
            label, bn = spec.split("=", 1)
        else:
            bn = spec.rstrip("/").split("/")[-1]
            label = re.sub(r"^[0-9a-z]{32}-", "", bn)
        drv_name = re.sub(r"^[0-9a-z]{32}-", "", bn)
        profiles.setdefault(prof, []).append({
            "name": label,
            "bucket": "S",
            "strategy": "luin-store",
            "drv_name": drv_name,
            "store_basename": bn,
            "store_path": f"/luin/pkgs/{bn}",
        })
    return profiles


def _parse_kv_conf(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        if "=" in ln:
            k, v = ln.split("=", 1)
            out[k.strip()] = v.strip().strip('"')
    return out


def _parse_fstab(text: str) -> dict[str, dict[str, Any]]:
    mounts: dict[str, dict[str, Any]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split()
        if len(parts) >= 4:
            dev, mnt, fstype, opts = parts[0], parts[1], parts[2], parts[3]
            if dev.startswith("UUID="):
                dev = "/dev/disk/by-uuid/" + dev[5:]
            mounts[mnt] = {
                "device": dev,
                "fsType": fstype,
                "options": [o for o in opts.split(",") if o],
            }
    return mounts


def _parse_tmpfiles(text: str) -> tuple[list[dict[str, Any]], dict[str, dict[str, Any]]]:
    rules: list[dict[str, Any]] = []
    wrappers: dict[str, dict[str, Any]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln:
            continue
        parts = ln.split("\t")
        kind = parts[0]
        if kind == "d" and len(parts) >= 5:
            rules.append({
                "type": "d",
                "path": parts[1],
                "mode": parts[2],
                "user": parts[3],
                "group": parts[4],
                "arg": "",
            })
        elif kind == "L" and len(parts) >= 3:
            rules.append({
                "type": "L+",
                "path": parts[1],
                "mode": "-",
                "user": "-",
                "group": "-",
                "arg": parts[2],
            })
        elif kind == "S" and len(parts) >= 6:
            prog = parts[1]
            mode = parts[3]
            owner = parts[4]
            group = parts[5]
            m_int = int(mode, 8) if re.match(r"^[0-7]+$", mode) else 0
            wrappers[prog] = {
                "program": prog,
                "source": parts[2],
                "mode": mode,
                "owner": owner,
                "group": group,
                "setuid": bool(m_int & 0o4000),
                "setgid": bool(m_int & 0o2000),
            }
    return rules, wrappers


def _parse_hosts(text: str) -> dict[str, list[str]]:
    out: dict[str, list[str]] = {}
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split()
        if len(parts) >= 2:
            out.setdefault(parts[0], []).extend(parts[1:])
    return out


def _parse_sshd_ports(text: str) -> list[int]:
    ports: list[int] = []
    for ln in text.splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        m = re.match(r"^Port\s+(\d+)", ln, re.IGNORECASE)
        if m:
            ports.append(int(m.group(1)))
    return ports


def extract_luinos_host(host: str, bin_path: Path | None = None, data_check: bool = False) -> dict[str, Any]:
    tmp = Path(tempfile.mkdtemp(prefix=f"luinos-val-{host}-"))
    try:
        compile_ms: float | None = None
        if bin_path is None:
            out_bin = tmp / host
            cmd = [str(BUILD_SH)]
            if data_check:
                cmd.append("--data-check")
            cmd.extend([host, str(out_bin)])
            t0 = time.monotonic()
            r = subprocess.run(cmd, capture_output=True, text=True)
            compile_ms = round((time.monotonic() - t0) * 1000.0, 1)
            if r.returncode != 0:
                raise RuntimeError(f"build.sh failed for {host}:\n{r.stderr}\n{r.stdout}")
            bin_path = out_bin
        elf_bytes = bin_path.stat().st_size

        pre = subprocess.run([str(bin_path), "--preflight"], capture_output=True, text=True)
        if pre.returncode != 0:
            raise RuntimeError(f"--preflight failed ({pre.returncode}): {pre.stderr}")

        pl = subprocess.run([str(bin_path), "--plan"], capture_output=True, text=True)
        if pl.returncode != 0:
            raise RuntimeError(f"--plan failed ({pl.returncode}): {pl.stderr}")
        plan_text = pl.stdout
        plan_sha256 = hashlib.sha256(plan_text.encode()).hexdigest()
        cells: dict[str, dict[str, Any]] = {}
        for ln in plan_text.splitlines():
            parts = ln.strip().split()
            if len(parts) >= 2:
                cells[parts[0]] = {
                    "name": parts[0],
                    "hash": parts[1],
                    "flags": int(parts[2]) if len(parts) >= 3 else 0,
                }

        store = tmp / "store"
        home_env = tmp / "home-env"
        etc_dir = tmp / "etc"
        home_only_store = tmp / "store-home"
        home_only = tmp / "home-only"
        for d in (store, home_env, etc_dir, home_only_store, home_only):
            d.mkdir(parents=True, exist_ok=True)

        ae1 = subprocess.run([str(bin_path), "--apply-env", str(store), str(home_env), str(etc_dir)], capture_output=True, text=True)
        if ae1.returncode != 0:
            raise RuntimeError(f"--apply-env (1) failed: {ae1.stderr}")
        man1 = (store / "current" / "manifest.sha256").read_text().strip()
        ae2 = subprocess.run([str(bin_path), "--apply-env", str(store), str(home_env), str(etc_dir)], capture_output=True, text=True)
        if ae2.returncode != 0:
            raise RuntimeError(f"--apply-env (2) failed: {ae2.stderr}")
        man2 = (store / "current" / "manifest.sha256").read_text().strip()
        idempotent = (man1 == man2)

        ah = subprocess.run([str(bin_path), "--apply-home", str(home_only_store), str(home_only)], capture_output=True, text=True)
        if ah.returncode != 0:
            raise RuntimeError(f"--apply-home failed: {ah.stderr}")
        home_man = (home_only_store / "current" / "manifest.sha256").read_text().strip()

        etc_tree = _walk_tree(etc_dir, str(store))
        home_tree = _walk_tree(home_only, str(home_only_store))

        def _etc_text(k: str) -> str:
            e = etc_tree.get(k)
            return (e.get("text") or "") if e else ""

        users = _parse_passwd(_etc_text("passwd"))
        groups = _parse_group(_etc_text("group"))
        gid_to_group = {g["gid"]: gname for gname, g in groups.items()}
        for uname, u in users.items():
            u["group"] = gid_to_group.get(u["gid"], str(u["gid"]))
            u["extraGroups"] = sorted(
                gname for gname, g in groups.items()
                if uname in g["members"] and gname != u["group"]
            )

        store_profiles = _parse_store_profiles(_etc_text("luinos/store-profiles.list"))
        if store_profiles.get("system"):
            packages = store_profiles["system"]
        else:
            packages = _parse_packages_catalog(_etc_text("luinos/packages-catalog.tsv"))
        for p in store_profiles.get("system", []):
            user = p["name"].removeprefix("manzil-manifest-")
            if user == p["name"] or not Path(p["store_path"]).is_file():
                continue
            for f in json.loads(Path(p["store_path"]).read_text()).get("files", []):
                home_tree.setdefault(f["target"].removeprefix(f"/home/{user}/"), {
                    "kind": "symlink", "link_target": f.get("source") or "", "mode": "manzil", "sha256": None, "text": None,
                })

        boot_conf = _parse_kv_conf(_etc_text("luinos/boot.conf"))
        kernel_params = [ln.strip() for ln in _etc_text("luinos/kernel.params").splitlines() if ln.strip()]
        kernel_mods = sorted(name[4:] for name in cells if name.startswith("mod-"))
        initrd_mods = [m for m in boot_conf.get("initrd_modules", "").split() if m]
        oot_mods = [m for m in boot_conf.get("oot_modules", "").split() if m]
        stage1_lines = _etc_text("luinos/stage1.conf").splitlines()
        stage1_mods: list[str] = []
        for ln in stage1_lines:
            if ln.startswith("mods\t"):
                stage1_mods = [m for m in ln.split("\t")[1:] if m]

        fstab = _parse_fstab(_etc_text("fstab"))
        persist_binds = [ln.strip() for ln in _etc_text("luinos/persist-binds.list").splitlines() if ln.strip()]
        for pb in persist_binds:
            if pb not in fstab:
                fstab[pb] = {
                    "device": f"/persist{pb}",
                    "fsType": "none",
                    "options": ["bind"],
                    "source": "persist-binds.list",
                }
        has_zram = "zram-swap" in cells

        sysctl = _parse_kv_conf(_etc_text("sysctl.d/99-luinos.conf"))

        udev_rules = {
            k[len("udev/rules.d/"):]: v
            for k, v in etc_tree.items()
            if k.startswith("udev/rules.d/")
        }

        tmpfiles, wrappers = _parse_tmpfiles(_etc_text("luinos/tmpfiles.list"))

        hosts_map = _parse_hosts(_etc_text("hosts"))
        nameservers = [
            ln.split()[1]
            for ln in _etc_text("resolv.conf").splitlines()
            if ln.strip().startswith("nameserver ")
        ]
        ssh_ports = _parse_sshd_ports(_etc_text("ssh/sshd_config"))
        nftables_conf = _etc_text("nftables.conf")

        hostname = _etc_text("hostname").strip()
        timezone = _etc_text("timezone").strip()
        if not timezone and "localtime" in etc_tree:
            lt = etc_tree["localtime"].get("link_target") or ""
            m = re.search(r"zoneinfo/(.+)$", lt)
            if m:
                timezone = m.group(1)
        locale_conf = _parse_kv_conf(_etc_text("locale.conf"))
        locale = locale_conf.get("LANG", "")

        return {
            "meta": {
                "host": host,
                "compile_ms": compile_ms,
                "elf_bytes": elf_bytes,
                "plan_sha256": plan_sha256,
                "env_manifest_sha256": man1,
                "home_manifest_sha256": home_man,
                "idempotent": idempotent,
                "cell_count": len(cells),
                "etc_count": len(etc_tree),
                "home_count": len(home_tree),
            },
            "identity": {
                "hostname": hostname,
                "timeZone": timezone,
                "locale": locale,
            },
            "packages": packages,
            "store_profiles": store_profiles,
            "services": cells,
            "etc": etc_tree,
            "home": home_tree,
            "users": users,
            "groups": groups,
            "kernel": {
                "version": boot_conf.get("kernel_version", ""),
                "params": kernel_params,
                "modules": kernel_mods,
                "oot_modules": oot_mods,
                "initrd_modules": initrd_mods or stage1_mods,
                "microcode": boot_conf.get("microcode", ""),
                "firmware": boot_conf.get("firmware", ""),
                "arch": boot_conf.get("arch", "x86_64"),
            },
            "filesystems": {
                "mounts": fstab,
                "has_zram": has_zram,
            },
            "sysctl": sysctl,
            "udev": {
                "rules": udev_rules,
                "has_udevd": "udevd" in cells,
            },
            "tmpfiles": tmpfiles,
            "wrappers": wrappers,
            "networking": {
                "hosts": hosts_map,
                "nameservers": nameservers,
                "sshPorts": ssh_ports,
                "nftables_conf": nftables_conf,
            },
        }
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
