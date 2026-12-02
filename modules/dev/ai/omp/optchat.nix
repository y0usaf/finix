{pkgs, ...}: let
  spend = pkgs.writeShellApplication {
    name = "optchat-spend";
    runtimeInputs = [pkgs.jq pkgs.util-linux];
    text = ''
      log="''${OPTCHAT_DIR:-$HOME/.local/state/optchat}/spend.jsonl"
      if [ ! -s "$log" ]; then
        echo "optchat: nothing spent yet ($log is empty)"
        exit 0
      fi
      jq -rs '
        def row: [.day, (.calls|tostring), (.input|tostring), (.cached|tostring), (.output|tostring), ("$" + (.usd*10000|round/10000|tostring))] | @tsv;
        def sum: {calls: length, input: (map(.input)|add), cached: (map(.cacheRead)|add), output: (map(.output)|add), usd: (map(.cost)|add)};
        (["day", "calls", "input", "cached", "output", "list price"] | @tsv),
        (group_by(.time/1000|localtime|strftime("%Y-%m-%d"))[] | {day: (.[0].time/1000|localtime|strftime("%Y-%m-%d"))} + sum | row),
        ({day: "total"} + sum | row)
      ' "$log" | column -t -s "$(printf '\t')"
    '';
  };
in {
  user.persist.directories = [".local/state/optchat"];
  environment.systemPackages = [spend];
}
