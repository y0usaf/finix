let
  file = ../../locks/eval-memo.json;
  entries =
    if builtins.pathExists file
    then builtins.fromJSON (builtins.readFile file)
    else {};
  impure = builtins ? currentTime;
  pins = (builtins.fromJSON (builtins.readFile ../../.luin/pins.lock.json)).nodes;
  followed = node:
    map builtins.head (builtins.attrValues (node.follows or {})
      ++ (
        if node ? followsOnly
        then [node.followsOnly]
        else []
      ));
  home = builtins.getEnv "HOME";
  envClean =
    builtins.all (v: builtins.getEnv v == "") [
      "NIXPKGS_CONFIG"
      "NIXPKGS_ALLOW_UNFREE"
      "NIXPKGS_ALLOW_BROKEN"
      "NIXPKGS_ALLOW_UNSUPPORTED_SYSTEM"
      "NIXPKGS_ALLOW_NONSOURCE"
      "NIXPKGS_ALLOW_INSECURE"
      "NIXPKGS_ACCEPT_ANDROID_SDK_LICENSE"
      "NIX_ABORT_ON_WARN"
      "NIX_PATH"
    ]
    && !builtins.any builtins.pathExists (map (p: home + p) [
      "/.config/nixpkgs"
      "/.nixpkgs"
    ]);
  refresh = "nix eval --impure --json -f ~/finix/default.nix evalMemo > ~/finix/locks/eval-memo.json";
  missingOrStale = e:
    if e == null
    then "not recorded"
    else "stale";
  isFresh = key: e: e != null && e.key == key;
  fromStore = full: e:
    if builtins.all builtins.pathExists (builtins.attrNames e.context)
    then builtins.appendContext e.value e.context
    else full "has recorded .drv files that are gone from the store";
  fromEntry = full: real: e:
    if impure && envClean
    then fromStore full e
    else real;
in {
  lockKey = roots: exprFiles: let
    reachable = builtins.genericClosure {
      startSet = map (key: {inherit key;}) roots;
      operator = item: map (key: {inherit key;}) (followed pins.${item.key});
    };
  in
    builtins.hashString "sha256" (builtins.toJSON {
      nodes = builtins.listToAttrs (map (item: {
          name = item.key;
          value = pins.${item.key};
        })
        reachable);
      resolver = builtins.hashFile "sha256" ../../.luin/default.nix;
      memo = builtins.hashFile "sha256" ./eval-memo.nix;
      expr = map (builtins.hashFile "sha256") exprFiles;
      nix = builtins.nixVersion;
      inherit envClean;
    });

  get = name: key: real: let
    e = entries.${name} or null;
    full = why: builtins.trace "eval-memo: ${name} ${why}; evaluating it in full (slower, same result)" real;
  in
    if isFresh key e
    then fromEntry full real e
    else full "is ${missingOrStale e}. Refresh: ${refresh}";

  record = key: real: {
    inherit key;
    value = builtins.unsafeDiscardStringContext real;
    context = builtins.getContext real;
  };
}
