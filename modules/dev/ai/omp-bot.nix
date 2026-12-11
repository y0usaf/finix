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
  board = config.user.dev.ompBoard;
  boardIdentities =
    [
      {
        bot = userName;
        root = true;
      }
      {
        bot = "omp-bot-auto";
        root = true;
      }
    ]
    ++ map (bot: {
      inherit bot;
      root = false;
    })
    board.boxedBots;
  boardEmit =
    lib.concatMapStrings (entry: ''
      emit ${lib.escapeShellArg entry.bot} ${
        if entry.root
        then "1"
        else "0"
      }
    '')
    boardIdentities;
  rootBots = ["Lloyd"];
  boardTokens = pkgs.writeShellScript "omp-board-tokens" ''
    set -eu
    export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.jq]}
    umask 077
    state=${lib.escapeShellArg board.stateDir}
    install -d -m 700 "$state" "$state/tokens"
    entries=$(mktemp)
    trap 'rm -f "$entries"' EXIT
    emit() {
      bot=$1
      file=$state/tokens/$bot
      [ -s "$file" ] || head -c 32 /dev/urandom | od -An -v -tx1 | tr -d ' \n' >"$file"
      chmod 600 "$file"
      sum=$(sha256sum "$file" | cut -d' ' -f1)
      if [ "$2" = 1 ]; then
        jq -n --arg bot "$bot" --arg sum "$sum" '{bot: $bot, sha256: $sum, may_root: true, read: ["*"], write: ["*"]}' >>"$entries"
      elif [ "$2" = 2 ]; then
        jq -n --arg bot "$bot" --arg sum "$sum" '{bot: $bot, sha256: $sum, may_root: false, read: ["*"], write: ["*"]}' >>"$entries"
      else
        jq -n --arg bot "$bot" --arg sum "$sum" --arg own "bot/$bot" '{bot: $bot, sha256: $sum, may_root: false, read: ["*"], write: [$own, "swarm"]}' >>"$entries"
      fi
    }
    ${boardEmit}
    roster=${lib.escapeShellArg "${home}/.local/state/omp-bot/bots.json"}
    if [ -r "$roster" ]; then
      jq -r '.[] | objects | select(.box != true) | .name | strings' "$roster" | while IFS= read -r hostbot; do
        case " ${toString rootBots} " in
        *" $hostbot "*) emit "$hostbot" 1 ;;
        *) [ -n "$hostbot" ] && emit "$hostbot" 2 ;;
        esac
      done
    fi
    jq -s '{bots: map(.bot), tokens: .}' "$entries" >"$state/tokens.json.tmp"
    mv -f "$state/tokens.json.tmp" "$state/tokens.json"
    install -d -m 700 ${lib.escapeShellArg "${home}/.config/omp-board"}
    install -m 600 "$state/tokens/${userName}" ${lib.escapeShellArg "${home}/.config/omp-board/token"}
  '';
  inherit (inputPackages.oh-my-pi) omp;
  askInboxBots = ["Lloyd"];
  askInboxArgs = lib.concatMapStrings (bot: "[ \"\${OMP_BOT_NAME-}\" != ${lib.escapeShellArg bot} ] || set -- \"$@\" -e ${./omp/ask-inbox.ts}\n") askInboxBots;
  botOmp = pkgs.writeShellScriptBin "omp" ''
    if [ -n "''${OMP_BOT_NAME-}" ] && [ -r ${lib.escapeShellArg "${board.stateDir}/tokens"}/"$OMP_BOT_NAME" ]; then
      export OMP_BOARD_TOKEN_FILE=${lib.escapeShellArg "${board.stateDir}/tokens"}/"$OMP_BOT_NAME"
    fi
    ${askInboxArgs}exec ${omp}/bin/omp "$@"
  '';
  src = flakeInputs.omp-bot;
  tools = [pkgs.bun pkgs.git pkgs.jq pkgs.util-linux pkgs.age pkgs.openssh pkgs.gnutar pkgs.gnused pkgs.bash pkgs.python3 pkgs.coreutils pkgs.dtach pkgs.procps];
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
    # `tern new tab --end-on-success` ends the whole session the tab lands in,
    # hanging up every bot in it; only `tern new session` scopes it safely.
    cat > "$out/bin/tern" <<'EOF'
    #!${pkgs.runtimeShell}
    if [ "$1 $2" != "new session" ]; then
      for arg in "$@"; do
        [ "$arg" = -- ] && break
        if [ "$arg" = --end-on-success ]; then
          echo "refused: --end-on-success ends the whole Tern session and hangs up every bot in it; use tern new session NAME --end-on-success, or drop the flag" >&2
          exit 2
        fi
      done
    fi
    IFS=:
    for dir in $PATH; do
      [ -x "$dir/tern" ] && ! [ "$dir/tern" -ef "$0" ] && exec "$dir/tern" "$@"
    done
    echo "tern: not found" >&2
    exit 127
    EOF
    chmod +x "$out/bin/tern"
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
    : "''${OMP_BOT_BASE_PATH:=$PATH}"
    export OMP_BOT_BASE_PATH
    PATH=${botGuards}/bin:${pkgs.lib.makeBinPath tools}:$OMP_BOT_BASE_PATH exec ${src}/bin/omp-bot "$@"
  '';
  ternPlugin = pkgs.runCommand "omp-bot-tern" {} ''
    mkdir -p $out/bin
    cp -r ${src}/tern ${src}/bots.json $out/
    ln -s ${ompBot}/bin/omp-bot ${command "omp-bot-remove"}/bin/omp-bot-remove ${command "omp-bot-avatar"}/bin/omp-bot-avatar $out/bin/
  '';
  ompBotHelper = pkgs.writeShellScriptBin "omp-bot-helper" ''
    : "''${OMP_HELPER_BIN:=${omp}/bin/omp}"
    export OMP_HELPER_BIN
    PATH=${botGuards}/bin:${pkgs.lib.makeBinPath tools}:$PATH exec ${src}/bin/omp-bot-helper "$@"
  '';
  ompBotAuto = pkgs.writeShellScriptBin "omp-bot-auto" ''
    PATH=${pkgs.lib.makeBinPath tools}:$PATH exec ${pkgs.python3}/bin/python3 ${src}/bin/omp-bot-auto "$@"
  '';
  ompBotServe = pkgs.writeShellScriptBin "omp-bot-serve" ''
    [ -n "''${OMP_BOT_LOGIN_ENV-}" ] || exec env OMP_BOT_LOGIN_ENV=1 /bin/sh -lc 'exec "$0" "$@"' "$0" "$@"
    PATH=${pkgs.lib.makeBinPath tools}:$PATH exec ${src}/bin/omp-bot-serve "$@"
  '';
  inherit (config.user.dev.ompBot) served;
  servedService = name: "omp-bot-${name}";
  servedServices = lib.listToAttrs (map (name:
      lib.nameValuePair (servedService name) {
        description = "omp bot ${name}, served for omp-bot ${name} to attach to";
        user = userName;
        group = "users";
        reload-signal = "none";
        respawn = true;
        log = true;
        conditions = [
          config.user.runtimeDirReady
          "task/omp-board-tokens/success"
        ];
        environment = {
          HOME = home;
          USER = userName;
          LOGNAME = userName;
          XDG_RUNTIME_DIR = config.user.runtimeDir;
          TERM = "xterm-256color";
          PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
        };
        command = "/run/current-system/sw/bin/omp-bot-serve ${name}";
      })
    served);
  boxSeed = config.user.dev.ompBot.boxSeed;
  managed = lib.filterAttrs (name: file: file.source != null && (lib.hasPrefix ".omp/agent/" name || lib.hasPrefix ".config/omp-bot/" name)) config.manzil.users.${userName}.files;
  restartKey = pkgs.writeText "omp-bot-restart-key" (builtins.toJSON {
    src = "${src}";
    omp = "${omp}";
    ompBot = "${ompBot}";
    botOmp = "${botOmp}";
    ompBotHelper = "${ompBotHelper}";
    files = lib.mapAttrs (_: file: "${file.source}") managed;
    seed = boxSeed;
  });
  ompBotUpgrade = pkgs.writeShellScript "omp-bot-upgrade" ''
    export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.jq]}
    state=${home}/.local/state/omp-bot
    key=${restartKey}
    current() {
      [ "$(readlink -f /run/current-system/sw/bin/omp-bot)" = ${ompBot}/bin/omp-bot ] &&
        [ "$(readlink -f ${home}/.config/omp-bot/env)" = ${managed.".config/omp-bot/env".source} ]${lib.optionalString (boxSeed ? current) " &&\n    [ \"$(readlink ${boxSeed.current})\" = ${baseNameOf boxSeed.path} ]"}
    }
    [ "$(cat "$state/upgrade-key" 2>/dev/null)" != "$key" ] || exec sleep infinity
    i=0
    until current; do
      i=$((i + 1))
      [ "$i" -le 60 ] || { echo "omp-bot-upgrade: $key is not the live generation; leaving bots alone"; exec sleep infinity; }
      sleep 1
    done
    [ ! -r "$state/bots.json" ] || jq -r '[.[] | objects | select(.name | strings) | {name, rank: (if .name == "Robert" then 3 elif .name == "Lloyd" then 2 elif .box == true then 0 else 1 end)}] | sort_by(.rank) | .[].name' "$state/bots.json" | while IFS= read -r bot; do
      [ ! -e "$state/bots/$bot/hold-upgrade" ] || { echo "omp-bot-upgrade: $bot holds upgrades"; continue; }
      said=$(${command "omp-bot-ctl"}/bin/omp-bot-ctl restart "$bot" 2>&1) || true
      echo "omp-bot-upgrade: $said"
      case $said in restarting*) sleep 3 ;; esac
    done
    printf '%s\n' "$key" >"$state/upgrade-key"
    exec sleep infinity
  '';
  ompBotBoxExec = command "omp-bot-box-exec";
  ompBoard = command "omp-board";
  ompBoardd = command "omp-boardd";
in {
  options.user.dev.ompBot.boxSeed = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = {};
    internal = true;
    description = "The box seed bots load (path) and the link omp-box-seed points at it (current), so omp-bot-upgrade waits for it before restarting boxed bots.";
  };
  options.user.dev.ompBot.context = lib.mkOption {
    type = lib.types.attrsOf (lib.types.listOf lib.types.str);
    default = {};
    description = "Per bot, the text omp gives it today besides its tool prompts, in omp's order: the AGENTS.md files omp finds from the bot's working dir (in the box, its global ~/.omp/agent one) and its prompt.md.";
  };
  options.user.dev.ompBot.served = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [];
    description = "Roster bots that run with no terminal open, each in a finit service of its own (omp-bot-NAME) that `omp-bot NAME` in a tab attaches to.";
  };
  options.user.dev.ompBoard = {
    port = lib.mkOption {
      type = lib.types.port;
      default = 9410;
      description = "Loopback TCP port omp-boardd answers on, which the box reaches at 10.0.2.2.";
    };
    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "${home}/.local/state/omp-board";
      description = "Persistent directory holding board.db, the tokens, and the generated ACL config.";
    };
    socket = lib.mkOption {
      type = lib.types.str;
      default = "${config.user.runtimeDir}/omp-board/board.sock";
      description = "Unix socket omp-boardd listens on for clients on this host.";
    };
    boxedBots = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Bots the box runs: each gets its own token, read access to every topic, and no may_root.";
    };
    extension = lib.mkOption {
      type = lib.types.str;
      default = "${src}/omp/board.ts";
      description = "The OMP board extension the pinned omp-bot ships.";
    };
  };

  config = {
    user.persist = {
      directories = [
        ".local/state/omp-bot"
        ".local/state/omp-board"
        ".config/omp-board"
      ];
      directorySources = [persistPaths];
    };
    finix.persistence.homeServices = ["omp-bot-auto" "omp-boardd" "omp-bot-upgrade"] ++ map servedService served;
    finit = {
      tasks.omp-board-tokens = {
        description = "generate omp board tokens, ACLs, and per-bot token files";
        user = userName;
        group = "users";
        log = true;
        conditions = lib.optional (config.finix.persistence.homeCondition != null) config.finix.persistence.homeCondition;
        environment.HOME = home;
        command = "${boardTokens}";
      };
      services =
        servedServices
        // {
          omp-boardd = {
            description = "omp universal coordination board";
            user = userName;
            group = "users";
            reload-signal = "HUP";
            respawn = true;
            log = true;
            conditions = [
              config.user.runtimeDirReady
              "task/omp-board-tokens/success"
            ];
            environment = {
              HOME = home;
              XDG_RUNTIME_DIR = config.user.runtimeDir;
            };
            command = "${ompBoardd}/bin/omp-boardd --dir ${lib.escapeShellArg board.stateDir} --sock ${lib.escapeShellArg board.socket} --tcp 127.0.0.1:${toString board.port} --config ${lib.escapeShellArg "${board.stateDir}/tokens.json"}";
          };
          omp-bot-auto = {
            description = "omp-bot-auto scheduler daemon";
            user = userName;
            group = "users";
            reload-signal = "none";
            respawn = true;
            log = true;
            conditions = [
              "net/lo/up"
              config.user.runtimeDirReady
              "task/omp-board-tokens/success"
            ];
            environment = {
              HOME = home;
              XDG_RUNTIME_DIR = config.user.runtimeDir;
              OMP_BOT_STATE = "${home}/.local/state/omp-bot";
              PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin:${pkgs.sysklogd}/bin";
              OMP_BOARD_TOKEN_FILE = "${board.stateDir}/tokens/omp-bot-auto";
            };
            command = "${ompBotAuto}/bin/omp-bot-auto daemon";
          };
          omp-bot-upgrade = {
            description = "restart roster bots, each once its turn and jobs end, when an update changes what they load";
            user = userName;
            group = "users";
            reload-signal = "none";
            respawn = true;
            log = true;
            conditions = [config.user.runtimeDirReady];
            environment = {
              HOME = home;
              XDG_RUNTIME_DIR = config.user.runtimeDir;
            };
            command = "${ompBotUpgrade}";
          };
        };
    };
    environment.systemPackages = [
      ompBot
      ompBotHelper
      ompBotAuto
      ompBotServe
      ompBotBoxExec
      (command "omp-bot-ctl")
      ompBoard
      pkgs.age
      pkgs.gnutar
    ];

    user.files =
      {
        ".config/omp-bot/env".text = ''
          case ":$PATH:" in *":${botGuards}/bin:"*) ;; *) PATH="${botGuards}/bin:$PATH"; export PATH ;; esac
          : "''${OMP_BIN:=${botOmp}/bin/omp}"
          case ''${OMP_HELPER_BIN-} in "" | /nix/store/*) OMP_HELPER_BIN=${omp}/bin/omp ;; esac
          export OMP_HELPER_BIN
          OMP_BOT_LAUNCHER=/run/current-system/sw/bin/omp-bot
          : "''${OMP_BOT_EXTENSION:=${ext}/crest-auth.ts}"
          : "''${OMP_BOT_CWD_EXTENSION:=${ext}/cwd.ts}"
          : "''${OMP_BOT_SECRETS_EXTENSION:=${ext}/secrets/secrets.ts}"
          : "''${OMP_BOT_OPTCHAT:=${ext}/optchat}"
          : "''${OMP_BOT_PERSIST:=${persist}}"
          case ''${name-} in
          ${lib.concatStrings (lib.mapAttrsToList (bot: agy: "${bot}) OMP_BOT_MODEL=agy/gemini-4-neon; export PI_AGY_BOT=${bot} PI_AGY_ACCOUNTS=${lib.concatStringsSep "," config.user.dev.omp.agyAccounts} PI_AGY_DIRS=${lib.concatMapStringsSep "," (account: "${account}:${agy.dirs.${account}}") config.user.dev.omp.agyAccounts} PI_AGY_PATH=${config.user.dev.omp.agyPackage}/bin/agy PI_AGY_MCP_RELAY=${config.user.dev.omp.agyPackage.relay}${lib.optionalString config.user.dev.omp.agyWorkDirs " PI_AGY_WORK=1"} ;;\n") (lib.filterAttrs (_: agy: agy.primary) config.user.dev.omp.agyBots))}
          esac
          : "''${OMP_BOT_MODEL:=${config.user.dev.modelCatalog.defaultProvider}/${config.user.dev.modelCatalog.defaultModel}}"
        '';
      }
      // lib.optionalAttrs (config.user.tools.tern.plugins.enable or true) {
        ".config/tern/plugins/omp-bot.path".text = "${ternPlugin}/tern\n";
      };
  };
}
