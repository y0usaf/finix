from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
from typing import Any

FINIX_DIR = Path(os.environ.get("FINIX_DIR", "/home/y0usaf/finix"))
CACHE_DIR = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "luinos-validate-cache"

NIX_EXTRACT_EXPR = r"""
cfg: let
  safeStr = v: if v == null then null else builtins.unsafeDiscardStringContext (toString v);
  shellStr = sh:
    if sh == null then null
    else if builtins.isAttrs sh && (sh ? shellPath) then "${safeStr sh}${sh.shellPath}"
    else safeStr sh;
in {
  identity = {
    hostname = cfg.networking.hostName;
    timeZone = cfg.time.timeZone or null;
    locale = cfg.i18n.defaultLocale or null;
  };
  packages = map (p: {
    name = p.name or (builtins.baseNameOf (safeStr p));
    pname = p.pname or null;
    version = p.version or null;
    storePath = safeStr p;
  }) (cfg.environment.systemPackages or []);
  services = {
    services = builtins.mapAttrs (_: v: {
      enable = v.enable or true;
      command = safeStr (v.command or null);
      user = v.user or null;
      group = v.group or null;
      conditions = v.conditions or [];
      description = v.description or null;
    }) (cfg.finit.services or {});
    tasks = builtins.mapAttrs (_: v: {
      enable = v.enable or true;
      command = safeStr (v.command or null);
      user = v.user or null;
      group = v.group or null;
      conditions = v.conditions or [];
      description = v.description or null;
    }) (cfg.finit.tasks or {});
    run = builtins.mapAttrs (_: v: {
      enable = v.enable or true;
      command = safeStr (v.command or null);
      user = v.user or null;
      group = v.group or null;
      conditions = v.conditions or [];
      description = v.description or null;
    }) (cfg.finit.run or {});
    ttys = builtins.mapAttrs (_: v: {
      enable = v.enable or true;
      device = v.device or null;
      command = safeStr (v.command or null);
    }) (cfg.finit.ttys or {});
  };
  etc = builtins.mapAttrs (k: v: {
    enable = v.enable or true;
    target = v.target or k;
    mode = v.mode or "symlink";
    uid = v.uid or 0;
    gid = v.gid or 0;
    user = v.user or "+0";
    group = v.group or "+0";
    text = if (v.enable or true) && (v.text or null) != null then safeStr v.text else null;
    source = if (v.enable or true) then safeStr (v.source or null) else null;
  }) (cfg.environment.etc or {});
  home = builtins.mapAttrs (_: uc:
    builtins.mapAttrs (k: v: {
      enable = v.enable or true;
      target = v.target or k;
      clobber = v.clobber or null;
      executable = v.executable or false;
      text = if (v.enable or true) && (v.text or null) != null then safeStr v.text else null;
      source = if (v.enable or true) then safeStr (v.source or null) else null;
    }) (uc.files or {})
  ) (cfg.manzil.users or {});
  users = builtins.mapAttrs (_: u: {
    uid = u.uid or null;
    group = u.group or null;
    home = u.home or null;
    shell = shellStr (u.shell or null);
    extraGroups = u.extraGroups or [];
    isSystemUser = u.isSystemUser or false;
    isNormalUser = u.isNormalUser or false;
  }) (cfg.users.users or {});
  groups = builtins.mapAttrs (_: g: {
    gid = g.gid or null;
    members = g.members or [];
  }) (cfg.users.groups or {});
  kernel = {
    version = cfg.boot.kernelPackages.kernel.version or null;
    params = cfg.boot.kernelParams or [];
    modules = cfg.boot.kernelModules or [];
    extraModulePackages = map (p: p.name or (builtins.baseNameOf (safeStr p))) (cfg.boot.extraModulePackages or []);
    initrdAvailable = cfg.boot.initrd.availableKernelModules or [];
    initrdKernel = cfg.boot.initrd.kernelModules or [];
    firmware =
      if builtins.isList (cfg.hardware.firmware or null)
      then map (p: p.name or (builtins.baseNameOf (safeStr p))) cfg.hardware.firmware
      else if (cfg.hardware.firmware or null) != null
      then [ (cfg.hardware.firmware.name or (builtins.baseNameOf (safeStr cfg.hardware.firmware))) ]
      else [];
    firmwareStorePath =
      if !(builtins.isList (cfg.hardware.firmware or null)) && (cfg.hardware.firmware or null) != null
      then safeStr cfg.hardware.firmware
      else null;
  };
  filesystems = {
    mounts = builtins.mapAttrs (_: fs: {
      device = safeStr (fs.device or null);
      fsType = fs.fsType or null;
      options = fs.options or [];
      neededForBoot = fs.neededForBoot or false;
    }) (cfg.fileSystems or {});
    swapDevices = map (s: {
      device = safeStr (s.device or null);
      size = s.size or null;
    }) (cfg.swapDevices or []);
    zramSwap = cfg.zramSwap or {};
  };
  sysctl = cfg.boot.kernel.sysctl or {};
  udev = {
    enable = cfg.services.udev.enable or false;
    extraRules = safeStr (cfg.services.udev.extraRules or "");
    packages = map (p: {
      name = p.name or (builtins.baseNameOf (safeStr p));
      storePath = safeStr p;
    }) (cfg.services.udev.packages or []);
    rulesDirSource = safeStr ((cfg.environment.etc."udev/rules.d" or {}).source or null);
  };
  tmpfiles = {
    rules = (cfg.finit.tmpfiles or {}).rules or [];
  };
  wrappers = builtins.mapAttrs (_: w: {
    program = w.program or null;
    owner = w.owner or null;
    group = w.group or null;
    setuid = w.setuid or false;
    setgid = w.setgid or false;
    capabilities = w.capabilities or "";
    permissions = w.permissions or null;
  }) (cfg.security.wrappers or {});
  networking = {
    hostName = cfg.networking.hostName;
    hosts = cfg.networking.hosts or {};
    nameservers = cfg.networking.nameservers or [];
    staticFallback = cfg.networking.staticFallback or null;
    sshPorts = (cfg.services.openssh.settings or {}).Port or [];
    nftablesEnable = cfg.services.nftables.enable or false;
    nftablesTables = builtins.mapAttrs (_: t: {
      enable = t.enable or true;
      family = t.family or null;
      content = safeStr (t.content or null);
    }) (cfg.services.nftables.tables or {});
  };
}
"""

_SOURCE_STORE_RE = re.compile(r"^/nix/store/[0-9a-z]{32}-source/(.+)$")


def _finix_fingerprint() -> str:
    h = hashlib.sha256()
    h.update(b"v2\n")
    h.update(NIX_EXTRACT_EXPR.encode())
    for cmd in (["git", "-C", str(FINIX_DIR), "rev-parse", "HEAD"],
                ["git", "-C", str(FINIX_DIR), "status", "--porcelain"]):
        r = subprocess.run(cmd, capture_output=True, text=True)
        h.update(r.stdout.encode())
    r = subprocess.run(["git", "-C", str(FINIX_DIR), "status", "--porcelain"], capture_output=True, text=True)
    for line in r.stdout.splitlines():
        rel = line[3:].strip().split(" -> ")[-1]
        p = FINIX_DIR / rel
        if p.exists():
            st = p.stat()
            h.update(f"{rel}:{st.st_mtime_ns}:{st.st_size}\n".encode())
    return h.hexdigest()[:16]


def _resolve_store_path(src: str | None) -> Path | None:
    if not src:
        return None
    p = Path(src)
    if p.exists() or p.is_symlink():
        return p
    m = _SOURCE_STORE_RE.match(src)
    if m:
        local = FINIX_DIR / m.group(1)
        if local.exists() or local.is_symlink():
            return local
    return None


def _hash_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _read_file_meta(p: Path) -> dict[str, Any]:
    raw = p.read_bytes()
    text: str | None = None
    binary = False
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        binary = True
    return {
        "kind": "file",
        "sha256": _hash_bytes(raw),
        "size": len(raw),
        "text": text,
        "binary": binary,
        "content_available": True,
    }


def _hydrate_file_entry(entry: dict[str, Any], walk_dir: bool = True) -> dict[str, Any]:
    out = dict(entry)
    if out.get("text") is not None:
        raw = out["text"].encode("utf-8")
        out["kind"] = "file"
        out["sha256"] = _hash_bytes(raw)
        out["size"] = len(raw)
        out["content_available"] = True
        return out
    src = out.get("source")
    p = _resolve_store_path(src)
    if p is None:
        out["kind"] = "unbuilt"
        out["content_available"] = False
        return out
    if p.is_dir():
        out["kind"] = "dir"
        out["content_available"] = True
        dir_files: dict[str, dict[str, Any]] = {}
        if walk_dir:
            count = 0
            too_large = False
            for dp, dnames, fnames in os.walk(p, followlinks=True):
                dnames.sort()
                fnames.sort()
                for fn in fnames:
                    count += 1
                    if count > 200:
                        too_large = True
                        break
                    fp = Path(dp) / fn
                    rel = fp.relative_to(p).as_posix()
                    try:
                        dir_files[rel] = _read_file_meta(fp)
                    except OSError:
                        dir_files[rel] = {"kind": "unreadable", "content_available": False}
                if too_large:
                    break
            if not too_large:
                out["dir_files"] = dir_files
        return out
    try:
        out.update(_read_file_meta(p))
    except OSError:
        out["kind"] = "unreadable"
        out["content_available"] = False
    return out


def _collect_closure(host: str, pkgs: list[dict[str, Any]]) -> dict[str, Any]:
    roots: list[str] = []
    source = "systemPackages-present"
    if host == "y0usaf-desktop" and Path("/run/current-system/sw").exists():
        roots = ["/run/current-system/sw"]
        source = "live:/run/current-system/sw"
    else:
        for p in pkgs:
            sp = p.get("storePath")
            if sp and Path(sp).exists():
                roots.append(sp)
    if not roots:
        return {"source": "none-built", "store_paths": 0, "unique_names": []}
    r = subprocess.run(["nix", "path-info", "-r", *roots], capture_output=True, text=True)
    if r.returncode != 0:
        return {"source": source, "store_paths": 0, "unique_names": [], "error": r.stderr.strip()}
    paths = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
    names = sorted({re.sub(r"^/nix/store/[0-9a-z]{32}-", "", p) for p in paths})
    return {
        "source": source,
        "store_paths": len(paths),
        "unique_names": names,
    }


def _collect_udev_rules(udev: dict[str, Any]) -> dict[str, Any]:
    out = dict(udev)
    pkg_rules: dict[str, list[str]] = {}
    all_rules: dict[str, str] = {}
    rules_dir = _resolve_store_path(udev.get("rulesDirSource"))
    if rules_dir and rules_dir.is_dir():
        for fn in sorted(os.listdir(rules_dir)):
            if fn.endswith(".rules"):
                fp = rules_dir / fn
                try:
                    all_rules[fn] = _hash_bytes(fp.read_bytes())
                except OSError:
                    all_rules[fn] = ""
    for pkg in udev.get("packages", []):
        p = _resolve_store_path(pkg.get("storePath"))
        found: list[str] = []
        if p and p.is_dir():
            for sub in ("etc/udev/rules.d", "lib/udev/rules.d", "var/lib/udev/rules.d"):
                sd = p / sub
                if sd.is_dir():
                    for fn in sorted(os.listdir(sd)):
                        if fn.endswith(".rules"):
                            found.append(fn)
        elif p and p.is_file() and p.name.endswith(".rules"):
            found.append(p.name)
        else:
            nm = pkg["name"]
            known = {
                "eno1-wol-rules": ["99-eno1-wol.rules"],
                "ntsync-udev": ["70-ntsync.rules"],
                "i2c-udev-rules": ["70-i2c.rules"],
                "bolo-uinput-rules": ["99-bolo-uinput.rules"],
                "vial": ["99-vial.rules"],
                "steam-devices-udev-rules-definit": ["60-steam-input.rules", "60-steam-vr.rules"],
            }
            if nm.endswith(".rules"):
                found.append(nm)
            elif nm in known:
                found.extend(known[nm])
        pkg_rules[pkg["name"]] = found
    out["rules_dir_files"] = all_rules
    out["package_rules"] = pkg_rules
    return out


def _cross_check_live_desktop(data: dict[str, Any]) -> dict[str, Any]:
    checks: list[dict[str, Any]] = []
    boot_json = Path("/run/current-system/boot.json")
    if not boot_json.exists():
        return {"available": False, "checks": []}
    bj = json.loads(boot_json.read_text()).get("org.nixos.bootspec.v1", {})
    live_params = bj.get("kernelParams", [])
    eval_params = data["kernel"]["params"]
    checks.append({
        "check": "kernelParams",
        "match": live_params == eval_params,
        "live_count": len(live_params),
        "eval_count": len(eval_params),
    })
    live_kernel = os.path.basename(os.path.dirname(bj.get("kernel", "")))
    eval_kver = data["kernel"]["version"]
    checks.append({
        "check": "kernelVersion",
        "match": eval_kver in live_kernel,
        "live": live_kernel,
        "eval": eval_kver,
    })
    live_host = Path("/etc/hostname").read_text().strip() if Path("/etc/hostname").exists() else None
    checks.append({
        "check": "hostname",
        "match": live_host == data["identity"]["hostname"],
        "live": live_host,
        "eval": data["identity"]["hostname"],
    })
    live_wrappers = sorted(os.listdir("/run/wrappers/bin")) if Path("/run/wrappers/bin").is_dir() else []
    eval_wrappers = sorted(data["wrappers"].keys())
    checks.append({
        "check": "securityWrappers",
        "match": live_wrappers == eval_wrappers,
        "live_count": len(live_wrappers),
        "eval_count": len(eval_wrappers),
    })
    return {
        "available": True,
        "all_match": all(c["match"] for c in checks),
        "checks": checks,
    }


def extract_finix_host(host: str, refresh: bool = False, include_live: bool = True) -> dict[str, Any]:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    fp = _finix_fingerprint()
    cache_file = CACHE_DIR / f"finix-{host}-{fp}.json"
    if cache_file.exists() and not refresh:
        data = json.loads(cache_file.read_text())
    else:
        cmd = [
            "nix", "eval", "--json",
            f"{FINIX_DIR}#nixosConfigurations.{host}.config",
            "--apply", NIX_EXTRACT_EXPR,
        ]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"nix eval failed for {host}:\n{res.stderr}")
        raw = json.loads(res.stdout)
        skip_walk = {"zoneinfo", "ssl/trust-source", "udev/rules.d", "egl/egl_external_platform.d"}
        raw["etc"] = {
            k: _hydrate_file_entry(v, walk_dir=(k not in skip_walk))
            for k, v in raw.get("etc", {}).items()
            if v.get("enable", True)
        }
        hydrated_home: dict[str, dict[str, Any]] = {}
        for user, files in raw.get("home", {}).items():
            hydrated_home[user] = {
                k: _hydrate_file_entry(v, walk_dir=True)
                for k, v in files.items()
                if v.get("enable", True)
            }
        raw["home"] = hydrated_home
        raw["udev"] = _collect_udev_rules(raw.get("udev", {}))
        raw["closure"] = _collect_closure(host, raw.get("packages", []))
        data = raw
        tmp = cache_file.with_suffix(".tmp")
        tmp.write_text(json.dumps(data))
        tmp.replace(cache_file)

    if host == "y0usaf-desktop" and include_live:
        data["live_crosscheck"] = _cross_check_live_desktop(data)
    return data
