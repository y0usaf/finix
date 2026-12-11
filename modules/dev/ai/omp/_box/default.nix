{
  lib,
  pkgs,
  omp,
  interactiveEnv ? {},
  shares ? [],
  user ? "y0usaf",
}: let
  staticArms = lib.concatMapStringsSep "\n    " (p: ''case "$PWD/" in ${p}/*) allowed=1 ;; esac'') shares;
  boxed = pkgs.writeShellScript "omp-in-box" ''
    set -eu
    state="''${XDG_STATE_HOME:-$HOME/.local/state}/omp-box"
    key="$state/ssh-key"
    allowed=0
    ${staticArms}
    if [ -d "$state/grants" ]; then
      for grant in "$state/grants"/*; do
        [ -e "$grant" ] || continue
        granted=$(cut -f1 "$grant")
        case "$PWD/" in "$granted"/*) allowed=1 ;; esac
      done
    fi
    seed=""
    if [ "$allowed" != 1 ]; then
      base="''${PWD%/}"
      hint=" (omp-box add $PWD to share it)"
      case "$HOME/" in "$base"/*) hint=" (omp-box add a folder inside it to share)" ;; esac
      case "$state/" in "$base"/*) hint=" (omp-box add a folder inside it to share)" ;; esac
      printf 'omp-box: %s is the box copy, not the host folder%s\n' "$PWD" "$hint" >&2
      seed="mkdir -p $(printf %q "$PWD") && "
    fi
    tty=-T
    [ -t 0 ] && [ -t 1 ] && tty=-t
    exec ${pkgs.openssh}/bin/ssh -q -p 22422 -i "$key" \
      -o LogLevel=ERROR -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
      -o BatchMode=yes -o SendEnv=TERM $tty ${user}@127.0.0.1 \
      "exec sh -c $(printf %q "$seed cd $(printf %q "$PWD") && exec $(printf %q "''${OMP_BOX_PROGRAM:-${omp}/bin/omp}") $(for a in "$@"; do printf %q "$a"; printf ' '; done)")"
  '';
  local = pkgs.writeShellScriptBin "omp" ''
    ${lib.optionalString (interactiveEnv != {}) ''
      if [ -z "''${OMP_BOT_NAME-}" ]; then
        export ${lib.concatStringsSep " " (lib.mapAttrsToList (name: value: "${name}=${lib.escapeShellArg value}") interactiveEnv)}
      fi
    ''}
    exec ${omp}/bin/omp "$@"
  '';
  cli = pkgs.writeShellApplication {
    name = "omp-box";
    runtimeInputs = [pkgs.coreutils pkgs.util-linux pkgs.openssh pkgs.findutils pkgs.jq];
    runtimeEnv.boxed = "${boxed}";
    text = builtins.readFile ./omp-box.sh;
  };
in
  pkgs.symlinkJoin {
    name = "omp-box";
    paths = [
      cli
      local
    ];
  }
