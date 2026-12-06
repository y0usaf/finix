from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

from .compare import _parse_simple_yaml
from .luinos_extract import BUILD_SH


def _find_bin(name: str, store_glob: str | None = None) -> str | None:
    luin_p = Path(f"/luin/profiles/system/bin/{name}")
    if luin_p.is_file() and os.access(luin_p, os.X_OK):
        return str(luin_p)
    p = shutil.which(name)
    if p:
        return p
    if store_glob:
        import glob
        hits = sorted(glob.glob(store_glob))
        if hits:
            return hits[-1]
    return None


def validate_artifacts(host: str, data_check: bool = False) -> dict:
    tmp = Path(tempfile.mkdtemp(prefix=f"luinos-art-{host}-"))
    try:
        bin_p = tmp / host
        cmd = [str(BUILD_SH)]
        if data_check:
            cmd.append("--data-check")
        cmd.extend([host, str(bin_p)])
        subprocess.run(cmd, check=True, capture_output=True, text=True)

        store = tmp / "store"
        home = tmp / "home"
        etc = tmp / "etc"
        for d in (store, home, etc):
            d.mkdir()
        subprocess.run([str(bin_p), "--apply-env", str(store), str(home), str(etc)], check=True, capture_output=True, text=True)

        results = {"host": host, "json": [0, 0], "xml": [0, 0], "yaml": [0, 0], "sh": [0, 0], "nft": [0, 0], "visudo": [0, 0], "failures": []}

        def check_file(p: Path, rel: str) -> None:
            if p.is_symlink() and not p.exists():
                return
            if not p.is_file():
                return
            raw = p.read_bytes()
            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError:
                return

            if rel.endswith(".json") or (rel.startswith("etc/pipewire/") and rel.endswith(".conf")):
                results["json"][0] += 1
                try:
                    json.loads(text)
                    results["json"][1] += 1
                except Exception as e:
                    results["failures"].append(f"json:{rel}: {e}")
            elif rel.endswith(".xml") or rel.endswith("fonts.conf") or rel in ("etc/dbus-1/system.conf", "etc/dbus-1/session.conf"):
                results["xml"][0] += 1
                try:
                    ET.fromstring(text)
                    results["xml"][1] += 1
                except Exception as e:
                    results["failures"].append(f"xml:{rel}: {e}")
            elif rel.endswith((".yml", ".yaml")):
                results["yaml"][0] += 1
                try:
                    parsed = None
                    try:
                        parsed = json.loads(text)
                    except Exception:
                        parsed = _parse_simple_yaml(text)
                    if parsed is None and text.strip():
                        raise ValueError("failed to parse YAML")
                    results["yaml"][1] += 1
                except Exception as e:
                    results["failures"].append(f"yaml:{rel}: {e}")

            first_line = text.splitlines()[0] if text.splitlines() else ""
            is_sh = (
                rel.endswith(".sh")
                or first_line.startswith("#!/bin/sh")
                or first_line.startswith("#!/usr/bin/env sh")
                or first_line.startswith("#!/bin/bash")
                or first_line.startswith("#!/usr/bin/env bash")
                or rel in ("home/.bashrc", "home/.bash_profile", "etc/bashrc", "etc/profile")
            )
            if is_sh:
                results["sh"][0] += 1
                interp = "bash" if ("bash" in first_line or rel in ("home/.bashrc", "etc/bashrc")) else "sh"
                r = subprocess.run([interp, "-n", str(p)], capture_output=True, text=True)
                if r.returncode == 0:
                    results["sh"][1] += 1
                else:
                    results["failures"].append(f"sh:{rel}: {r.stderr.strip()}")

        for root, prefix in ((etc, "etc"), (home, "home")):
            for dp, dnames, fnames in os.walk(root):
                dnames.sort()
                fnames.sort()
                for fn in fnames:
                    fp = Path(dp) / fn
                    check_file(fp, f"{prefix}/{fp.relative_to(root).as_posix()}")

        nft_conf = etc / "nftables.conf"
        nft_bin = _find_bin("nft", "/luin/pkgs/*-nftables-*/bin/nft")
        if nft_conf.exists() and nft_bin:
            results["nft"][0] += 1
            r = subprocess.run([nft_bin, "-c", "-f", str(nft_conf)], capture_output=True, text=True)
            if r.returncode == 0 or ("Operation not permitted" in r.stderr and "syntax error" not in r.stderr):
                results["nft"][1] += 1
            else:
                results["failures"].append(f"nft:etc/nftables.conf: {r.stderr.strip()}")

        sudoers = etc / "sudoers"
        visudo_bin = _find_bin("visudo", "/luin/pkgs/*-sudo-*/sbin/visudo")
        if sudoers.exists() and visudo_bin:
            results["visudo"][0] += 1
            r = subprocess.run([visudo_bin, "-c", "-f", str(sudoers)], capture_output=True, text=True)
            if r.returncode == 0:
                results["visudo"][1] += 1
            else:
                results["failures"].append(f"visudo:etc/sudoers: {r.stderr.strip()}")

        return results
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    data_check = "--data-check" in sys.argv
    hosts = [a for a in sys.argv[1:] if a != "--data-check"]
    if not hosts:
        hosts = ["y0usaf-desktop", "y0usaf-server", "y0usaf-framework"]
    any_fail = False
    for h in hosts:
        res = validate_artifacts(h, data_check=(data_check or h == "steam-frame"))
        ok = len(res["failures"]) == 0
        if not ok:
            any_fail = True
        summary = " ".join(f"{k}={res[k][1]}/{res[k][0]}" for k in ("json", "xml", "yaml", "sh", "nft", "visudo"))
        print(f"[{'PASS' if ok else 'FAIL'}] {h:<18} {summary}")
        for f in res["failures"]:
            print(f"  FAIL: {f}")
    return 1 if any_fail else 0


if __name__ == "__main__":
    sys.exit(main())
