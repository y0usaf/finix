let
  entries = builtins.fromJSON (builtins.readFile ../../locks/eval-memo.json);
  impure = builtins ? currentTime;
in {
  get = name: key: real: let
    e = entries.${name} or null;
  in
    if e == null
    then real
    else if e.key != key
    then builtins.trace "eval-memo: ${name} is stale; refresh locks/eval-memo.json (modules/finix/eval-memo.nix)" real
    else if impure && builtins.all builtins.pathExists (builtins.attrNames e.context)
    then builtins.appendContext e.value e.context
    else real;

  record = key: real: {
    inherit key;
    value = builtins.unsafeDiscardStringContext real;
    context = builtins.getContext real;
  };
}
