let
  file = ../../locks/eval-memo.json;
  entries =
    if builtins.pathExists file
    then builtins.fromJSON (builtins.readFile file)
    else {};
  impure = builtins ? currentTime;
  pins = (builtins.fromJSON (builtins.readFile ../../.luin/pins.lock.json)).nodes;
  followed = node: map builtins.head (builtins.attrValues (node.follows or {}) ++ (if node ? followsOnly then [node.followsOnly] else []));
  refresh = "nix eval --impure --json -f ~/finix/default.nix evalMemo > ~/finix/locks/eval-memo.json";
in {
  lockKey = roots: let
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
      nix = builtins.nixVersion;
    });

  get = name: key: real: let
    e = entries.${name} or null;
  in
    if e == null || e.key != key
    then builtins.trace "eval-memo: ${name} is ${if e == null then "not recorded" else "stale"}; evaluating it in full (slower, same result). Refresh: ${refresh}" real
    else if !impure
    then real
    else if builtins.all builtins.pathExists (builtins.attrNames e.context)
    then builtins.appendContext e.value e.context
    else builtins.trace "eval-memo: ${name}: recorded .drv files are gone from the store; evaluating it in full (slower, same result)" real;

  record = key: real: {
    inherit key;
    value = builtins.unsafeDiscardStringContext real;
    context = builtins.getContext real;
  };
}
