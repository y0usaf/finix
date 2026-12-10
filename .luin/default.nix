let
  luinPinManaged = true;
  inherit (builtins) elem fetchTree fetchurl foldl' fromJSON functionArgs head intersectAttrs
    isAttrs isFunction isList isString mapAttrs pathExists readFile removeAttrs substring tail toString;
  err = m: throw "luin-pin: ${m}"; subDir = b: d: if d != null && d != "" then b + "/${d}" else b;
  hasLuinDir = d: pathExists (d + "/.luin/pins.lock.json") && pathExists (d + "/default.nix");
  lockNodes = (fromJSON (readFile ./pins.lock.json)).nodes or {};
  formatEpoch = secs: let
    days = secs / 86400; ds = secs - days * 86400; z = days + 719468; era = z / 146097; doe = z - era * 146097;
    yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365; doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    mp = (5 * doy + 2) / 153; d = doy - (153 * mp + 2) / 5 + 1; m = if mp < 10 then mp + 3 else mp - 9;
    y = yoe + era * 400 + (if m <= 2 then 1 else 0); pad = n: "${if n < 10 then "0" else ""}${toString n}";
  in "${toString y}${pad m}${pad d}${pad (ds / 3600)}${pad (ds / 60 - ds / 3600 * 60)}${pad (ds - ds / 60 * 60)}";
  fetchTreeKeys = { type = 0; owner = 0; repo = 0; host = 0; url = 0; id = 0; ref = 0; rev = 0; narHash = 0;
    lastModified = 0; revCount = 0; submodules = 0; shallow = 0; allRefs = 0; name = 0; lfs = 0; exportIgnore = 0; unpack = 0; };
  mkSrcInfo = locked: tree: let
    g = k: if isAttrs tree && tree ? ${k} then tree.${k} else locked.${k} or null;
    opt = k: v: if v != null then { ${k} = v; } else {}; rev = g "rev"; lm = g "lastModified";
  in { outPath = if isAttrs tree then tree.outPath else tree; } // opt "narHash" (g "narHash") // opt "revCount" (g "revCount")
    // (if rev != null then { inherit rev; shortRev = substring 0 7 rev; } else {})
    // (if lm != null then { lastModified = lm; lastModifiedDate = formatEpoch lm; } else {});
  fetchLocked = baseDir: locked: let
    t = locked.type or "tarball"; pt = locked.pinType or "flake"; raw = locked.path; rawArgs = intersectAttrs fetchTreeKeys locked;
    optH = k: if locked ? narHash then { ${k} = locked.narHash; } else {};
  in mkSrcInfo locked (if t == "path" then { outPath = if substring 0 1 raw == "/" then builtins.toPath raw else baseDir + "/${raw}"; }
    else if pt == "fixed" && !(locked.unpack or true) then fetchurl ({ inherit (locked) url; } // optH "sha256")
    else if pt == "fixed" then fetchTree ({ type = "tarball"; inherit (locked) url; } // optH "narHash")
    else fetchTree (if elem t [ "github" "gitlab" "sourcehut" ] && rawArgs ? rev then removeAttrs rawArgs [ "ref" ] else rawArgs));
  walkSteps = pfx: foldl' (c: k: if isAttrs c && c ? inputs && c.inputs ? ${k} then c.inputs.${k} else if isAttrs c && c ? ${k} then c.${k} else throw "${pfx} '${k}'");
  callFlake = srcInfo: inputs: f: let out = f.outputs (inputs // { self = s; }); s = out // srcInfo // { outputs = out; inherit inputs; sourceInfo = srcInfo; _type = "flake"; }; in s;
  evalTree = { srcInfo, dir ? null, overrides ? {} }: let flakeDir = subDir srcInfo.outPath dir; in
    if hasLuinDir flakeDir then let
      childPins = (import (flakeDir + "/.luin")) { inherit overrides; }; imported = import (flakeDir + "/default.nix");
      out = if isFunction imported then imported (intersectAttrs (functionArgs imported) { pins = childPins; src = srcInfo; }) else imported;
    in out // srcInfo // { inputs = removeAttrs childPins [ "__functor" ]; sourceInfo = srcInfo; }
    else if pathExists (flakeDir + "/flake.nix") then let
      flake = import (flakeDir + "/flake.nix"); lockPath = flakeDir + "/flake.lock"; hasLock = pathExists lockPath;
      flock = if hasLock then fromJSON (readFile lockPath) else { root = "root"; nodes.root.inputs = {}; };
      fnodes = flock.nodes or {}; rootKey = flock.root or "root"; rootSpecs = (fnodes.${rootKey} or {}).inputs or {};
      followRef = rest: ref: if isString ref then followInLock ref rest else if isList ref then followInLock rootKey (ref ++ rest) else err "invalid flake.lock ref";
      followInLock = nodeKey: steps:
        if steps == [] then (if nodeKey == rootKey then self else nodeVals.${nodeKey})
        else let k = head steps; rest = tail steps; in
          if nodeKey == rootKey && overrides ? ${k} then walkSteps "luin-pin: cannot resolve follow step" overrides.${k} rest
          else followRef rest (((fnodes.${nodeKey} or {}).inputs or {}).${k} or (err "missing follow '${k}' in node '${nodeKey}'"));
      nodeVals = mapAttrs (nodeName: node: let
        locked = node.locked or (err "node '${nodeName}' has no locked attr"); nodeDir = locked.dir or ((node.original or {}).dir or null);
        nodeSrc = fetchLocked flakeDir locked; nodeInputs = mapAttrs (_: followRef []) (node.inputs or {}); ndir = subDir nodeSrc.outPath nodeDir;
      in if !(node.flake or true) then nodeSrc
        else if hasLuinDir ndir then evalTree { srcInfo = nodeSrc; dir = nodeDir; overrides = nodeInputs; }
        else if pathExists (ndir + "/flake.nix") then callFlake nodeSrc nodeInputs (import (ndir + "/flake.nix")) else nodeSrc) fnodes;
      rootInputs = mapAttrs (name: ref: if overrides ? ${name} then overrides.${name} else if hasLock then followRef [] ref else err "unlocked input '${name}' in flake without flake.lock")
        (if hasLock then rootSpecs else flake.inputs or {});
      self = callFlake srcInfo rootInputs flake;
    in self else srcInfo;
  resolve = { overrides ? {} }: let
    walkResolved = steps: walkSteps "luin-pin: cannot follow" (resolved.${head steps} or (err "unknown follow target '${head steps}'")) (tail steps);
    resolved = mapAttrs (name: node:
      if overrides ? ${name} then overrides.${name} else if node ? followsOnly then walkResolved node.followsOnly
      else let srcInfo = fetchLocked ./.. node; in
        if (node.pinType or "flake") == "flake" then evalTree { inherit srcInfo; dir = node.dir or null; overrides = mapAttrs (_: walkResolved) (node.follows or {}); } else srcInfo) lockNodes;
  in builtins.seq luinPinManaged (resolved // { __functor = _: resolve; });
in resolve {}
