from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .compare import CATEGORIES, compare_host, load_allowlist
from .finix_extract import extract_finix_host
from .luinos_extract import REPO_ROOT, extract_luinos_host


def format_table(report: dict) -> str:
    lines: list[str] = []
    meta = report["luinos_meta"]
    lines.append(
        f"LuinOS Closure Validation: {report['host']}  "
        f"(ELF {meta['elf_bytes']:,} B, compile {meta['compile_ms']} ms, "
        f"{meta['cell_count']} cells, {meta['etc_count']} etc, {meta['home_count']} home, "
        f"idempotent={meta['idempotent']})"
    )
    if report.get("live_crosscheck") and report["live_crosscheck"].get("available"):
        lc = report["live_crosscheck"]
        status = "OK" if lc["all_match"] else "DRIFT"
        parts = [f"{c['check']}={'ok' if c['match'] else 'DIFF'}" for c in lc["checks"]]
        lines.append(f"Live /run/current-system cross-check [{status}]: " + ", ".join(parts))

    pkg_meta = report["categories"]["packages"].get("meta", {})
    nd_meta = report["categories"].get("nix-deps", {}).get("meta", {})
    if pkg_meta:
        lines.append(
            f"Packages closure: {pkg_meta.get('finix_system_packages', 0)} systemPackages, "
            f"{pkg_meta.get('closure_store_paths', 0)} Finix store paths "
            f"({pkg_meta.get('closure_unique_names', 0)} unique names, src={pkg_meta.get('closure_source')}) | "
            f"LuinOS store-profile: {pkg_meta.get('luinos_catalog_entries', 0)} roots ({pkg_meta.get('strategies', {})})"
        )
    if nd_meta:
        lines.append(
            f"Pure /luin store: profile={nd_meta.get('profile_name', '-')} "
            f"closure={nd_meta.get('luin_closure_paths', 0)} paths, "
            f"spot-checked={nd_meta.get('spot_checked_files', 0)} files "
            f"({nd_meta.get('spot_checked_pkgs', 0)} pkgs, 0 /nix/store hits)"
        )
    hdr = f"{'Category':<14} {'Exact':>6} {'Seman':>6} {'Miss':>6} {'Extra':>6} {'Mism':>6} {'Allow':>6} {'Unexp':>6}"
    sep = "-" * len(hdr)
    lines.extend(["", hdr, sep])
    for cat in CATEGORIES:
        c = report["categories"][cat]["counts"]
        lines.append(
            f"{cat:<14} {c['exact']:>6} {c['semantic']:>6} {c['missing']:>6} "
            f"{c['extra']:>6} {c['mismatch']:>6} {c['allowlisted']:>6} {c['unexplained']:>6}"
        )
    t = report["totals"]
    lines.append(sep)
    lines.append(
        f"{'TOTAL':<14} {t['exact']:>6} {t['semantic']:>6} {t['missing']:>6} "
        f"{t['extra']:>6} {t['mismatch']:>6} {t['allowlisted']:>6} {t['unexplained']:>6}"
    )

    if t["unexplained"] > 0:
        lines.append("\nUnexplained differences:")
        for cat in CATEGORIES:
            items = report["categories"][cat]["unexplained_items"]
            if not items:
                continue
            lines.append(f"  [{cat}] ({len(items)})")
            for it in items:
                lines.append(f"    - {it['kind']:<8} {it['item']}  ({it['detail']})")

    if report.get("unused_allowlist"):
        lines.append(f"\nWarning: {len(report['unused_allowlist'])} unused allowlist entries:")
        for u in report["unused_allowlist"]:
            lines.append(f"    - {u['category']}\t{u['item']}\t{u['reason']}")

    lines.append(f"\nResult: {'PASS (0 unexplained diffs)' if report['passed'] else 'FAIL (' + str(t['unexplained']) + ' unexplained diffs)'}")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Validate a LuinOS host against Finix NixOS")
    ap.add_argument("host", help="Host name (e.g. y0usaf-desktop, y0usaf-server, y0usaf-framework)")
    ap.add_argument("--refresh", action="store_true", help="Ignore cached nix eval output")
    ap.add_argument("--json", action="store_true", help="Print JSON report to stdout")
    ap.add_argument("--json-out", type=Path, default=None, help="Write JSON report to file")
    ap.add_argument("--bin", type=Path, default=None, help="Prebuilt LuinOS binary path")
    ap.add_argument("--no-live", action="store_true", help="Skip live /run/current-system cross-check")
    ap.add_argument("--data-check", action="store_true", help="Build with --data-check")
    args = ap.parse_args(argv)

    finix = extract_finix_host(args.host, refresh=args.refresh, include_live=not args.no_live)
    luinos = extract_luinos_host(args.host, bin_path=args.bin, data_check=args.data_check)
    allowlist_path = REPO_ROOT / "luinos" / "hosts" / f"{args.host}.diff"
    allowlist = load_allowlist(allowlist_path)
    report = compare_host(finix, luinos, allowlist)

    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(report, indent=2) + "\n")

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(format_table(report))

    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
