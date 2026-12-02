{
  config,
  lib,
  pkgs,
  flakeInputs,
  inputPackages,
  ...
}: let
  userName = config.user.name;
  home = config.user.homeDirectory;
  inherit (inputPackages.oh-my-pi) omp;
  lloydConfig = pkgs.writeText "lloyd-advisor.yml" (lib.generators.toYAML {} {advisor.enabled = true;});
  askInboxBots = ["Lloyd"];
  askInboxArgs = lib.concatMapStrings (bot: "[ \"\${OMP_BOT_NAME-}\" != ${lib.escapeShellArg bot} ] || set -- \"$@\" -e ${./omp/ask-inbox.ts}\n") askInboxBots;
  botOmp = pkgs.writeShellScriptBin "omp" ''
    ${askInboxArgs}if [ "''${OMP_BOT_NAME-}" = Lloyd ]; then
      exec ${omp}/bin/omp "$@" --config ${lloydConfig}
    fi
    exec ${omp}/bin/omp "$@"
  '';
  src = pkgs.applyPatches {
    name = "omp-bot-src";
    src = flakeInputs.omp-bot;
    patches = [./omp-bot/grepmem.patch];
  };
  looks = lib.importJSON ./omp-bot/looks.json;
  pokeballs = ./omp-bot/pokeballs;
  ball = name:
    if builtins.pathExists (pokeballs + "/${name}.svg")
    then "${pokeballs}/${name}.svg"
    else throw "omp-bot/looks.json: no ${name}.svg in omp-bot/pokeballs";
  tools = [pkgs.bun pkgs.git pkgs.jq pkgs.util-linux pkgs.age pkgs.openssh pkgs.gnutar pkgs.gnused pkgs.bash pkgs.python3 pkgs.coreutils];
  botGuards = pkgs.runCommand "omp-bot-guards" {} ''
    mkdir -p $out/bin
    for cmd in pkill killall; do
      cat > "$out/bin/$cmd" <<EOF
    #!${pkgs.runtimeShell}
    echo "refused: $cmd is disabled in bot environments; use kill <PID> or omp-bot-helper kill NAME" >&2
    exit 2
    EOF
      chmod +x "$out/bin/$cmd"
    done
  '';
  persistentHome = "/persist/home/${userName}";
  ext = "${home}/.omp/agent/ext";
  persistPaths = pkgs.writeShellScript "omp-bot-persist-paths" ''
    roster=${persistentHome}/.local/state/omp-bot/bots.json
    [ -r "$roster" ] || exit 0
    ${pkgs.jq}/bin/jq -r '.[] | objects | .persist | arrays | .[] | strings' "$roster" | while IFS= read -r path; do
      case $path in
        "~/"?*) printf '%s\n' "''${path#"~/"}" ;;
        ${home}/?*) printf '%s\n' "''${path#${home}/}" ;;
        *) echo "omp-bot-persist-paths: $path is not inside ${home}, so it is not persisted" >&2 ;;
      esac
    done
  '';
  persist = pkgs.writeShellScript "omp-bot-persist" ''
    set -euo pipefail
    export PATH=${pkgs.lib.makeBinPath [pkgs.coreutils pkgs.util-linux]}:$PATH
    usage="usage: omp-bot-persist mount|purge PATH..."
    [ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
    cmd=$1
    shift
    for path in "$@"; do
      case $path in
        ${home}/?*) relative=''${path#${home}/} ;;
        *) echo "omp-bot-persist: $path is not inside ${home}" >&2; exit 1 ;;
      esac
      case "/$relative/" in
        */../* | */./* | *//*) echo "omp-bot-persist: $path is not a plain path" >&2; exit 1 ;;
      esac
      src=${persistentHome}/$relative
      case $cmd in
        mount)
          mountpoint -q "$path" && continue
          if [ ! -d "$src" ]; then
            mkdir -p "$(dirname "$src")"
            rm -rf "$src.new"
            if [ -d "$path" ]; then cp -a "$path" "$src.new"; else mkdir "$src.new"; fi
            mv "$src.new" "$src"
          elif [ -n "$(ls -A "$path" 2>/dev/null)" ]; then
            echo "omp-bot-persist: $src already holds $path; mounting it over what $path gained since boot" >&2
          fi
          mkdir -p "$path"
          /run/wrappers/bin/sudo -n mount --bind "$src" "$path"
          echo "$path"
          ;;
        purge)
          while mountpoint -q "$path"; do /run/wrappers/bin/sudo -n umount "$path"; done
          rm -rf -- "$src" "$path"
          ;;
        *) echo "$usage" >&2; exit 2 ;;
      esac
    done
  '';
  command = name:
    pkgs.writeShellScriptBin name ''
      PATH=${pkgs.lib.makeBinPath tools}:$PATH exec ${src}/bin/${name} "$@"
    '';
  ompBot = pkgs.writeShellScriptBin "omp-bot" ''
    PATH=${botGuards}/bin:${pkgs.lib.makeBinPath tools}:$PATH exec ${src}/bin/omp-bot "$@"
  '';
  ompBotHelper = pkgs.writeShellScriptBin "omp-bot-helper" ''
    : "''${OMP_HELPER_BIN:=${omp}/bin/omp}"
    export OMP_HELPER_BIN
    PATH=${botGuards}/bin:${pkgs.lib.makeBinPath tools}:$PATH exec ${src}/bin/omp-bot-helper "$@"
  '';
  ompBotAuto = pkgs.writeShellScriptBin "omp-bot-auto" ''
    PATH=${pkgs.lib.makeBinPath tools}:$PATH exec ${pkgs.python3}/bin/python3 ${src}/bin/omp-bot-auto "$@"
  '';
  ompBotBoxExec = command "omp-bot-box-exec";
in {
  user.persist = {
    directories = [".local/state/omp-bot"];
    directorySources = [persistPaths];
  };
  finix.persistence.homeServices = ["omp-bot-auto"];
  finit.services.omp-bot-auto = {
    description = "omp-bot-auto scheduler daemon";
    user = userName;
    group = "users";
    reload-signal = "none";
    respawn = true;
    log = true;
    conditions = ["net/lo/up" config.user.runtimeDirReady];
    environment = {
      HOME = home;
      XDG_RUNTIME_DIR = config.user.runtimeDir;
      OMP_BOT_STATE = "${home}/.local/state/omp-bot";
    };
    command = "${ompBotAuto}/bin/omp-bot-auto daemon";
  };
  environment.systemPackages = [
    ompBot
    ompBotHelper
    ompBotAuto
    ompBotBoxExec
    (command "omp-bot-ctl")
    (command "omp-bot-msg")
    pkgs.age
    pkgs.gnutar
  ];

  user.files = {
    ".config/omp-bot/env".text = ''
      case ":$PATH:" in *":${botGuards}/bin:"*) ;; *) PATH="${botGuards}/bin:$PATH"; export PATH ;; esac
      : "''${OMP_BIN:=${botOmp}/bin/omp}"
      : "''${OMP_HELPER_BIN:=${omp}/bin/omp}"
      : "''${OMP_GOLDFISH_EXT:=${ext}/goldfish/goldfish.ts}"
      export OMP_HELPER_BIN OMP_GOLDFISH_EXT
      : "''${OMP_BOT_EXTENSION:=${ext}/crest-auth.ts}"
      : "''${OMP_BOT_CWD_EXTENSION:=${ext}/cwd.ts}"
      : "''${OMP_BOT_SECRETS_EXTENSION:=${ext}/secrets/secrets.ts}"
      : "''${OMP_BOT_WORK_FOLD_EXTENSION:=${ext}/work-fold.ts}"
      : "''${OMP_BOT_CHAT_LOOK_EXTENSION:=${ext}/chat-look.ts}"
      : "''${OMP_BOT_OPTCHAT:=${ext}/optchat}"
      : "''${OMP_BOT_PERSIST:=${persist}}"
      : "''${OMP_BOT_MODEL:=${config.user.dev.modelCatalog.defaultProvider}/${config.user.dev.modelCatalog.defaultModel}}"
    '';
    ".config/omp-bot/looks.json".text = builtins.toJSON {
      default = ball looks.default;
      bots = lib.mapAttrs (_: ball) looks.bots;
    };
    ".config/tern/plugins/omp-bot.path".text = "${src}/tern\n";
  };
}
