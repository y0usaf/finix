inputs: let
  system = "x86_64-linux";
  inherit (pkgs) lib;
  packagesFor = platform: builtins.mapAttrs (_: input: input.packages.${platform} or {}) inputs;
  rawInputPackages = packagesFor system;
  ompBuild =
    (rawInputPackages.oh-my-pi.omp.override (prev: {
      bun2nix =
        prev.bun2nix
        // {
          fetchBunDeps = args:
            prev.bun2nix.fetchBunDeps (args
              // {
                bunNix = {
                  callPackage,
                  fetchurl,
                }:
                  removeAttrs (callPackage args.bunNix {inherit fetchurl;}) ["@bufbuild/protobuf@2.15.0" "@connectrpc/connect@2.2.0" "@stencil-hq/vibemon@0.3.2"]
                  // import ./dev/ai/omp/_bun-e2b.nix fetchurl;
              });
        };
    })).overrideAttrs (old: {
      patches =
        (old.patches or [])
        ++ [
          ./dev/ai/omp/native-tail-queue-working.patch
          ./dev/ai/omp/fallback-incident.patch
          ./dev/ai/omp/silent-provider-abort.patch
          ./dev/ai/omp/advisor-classifier-cot-extraction.patch
          ./dev/ai/omp/provider-image-count-budget.patch
          ./dev/ai/omp/fallback-transformed-context-fit.patch
          ./dev/ai/omp/stale-plan-approval.patch
          ./dev/ai/omp/ctrl-o-reveal-hidden-tools.patch
          ./dev/ai/omp/agent-initiated-fallback-restore.patch
          ./dev/ai/omp/verbatim-input.patch
          ./dev/ai/omp/safeguard-fallback.patch
          ./dev/ai/omp/resolved-tool-exit-recovery.patch
        ];
      buildPhase = assert lib.hasInfix ''echo "Compiling OMP"'' old.buildPhase;
        builtins.replaceStrings
        [''echo "Compiling OMP"'']
        [
          ''
            bun --cwd=packages/catalog run gen:compat
            echo "Compiling OMP"
          ''
        ]
        old.buildPhase;
    });
  optchatZoomE2e = pkgs.runCommand "optchat-zoom-e2e" {nativeBuildInputs = [pkgs.bun];} ''
    HOME="$TMPDIR" bun ${./dev/ai/omp/optchat.e2e.ts} ${./dev/ai/omp/optchat}
    touch $out
  '';
  ompBotAutoE2e =
    pkgs.runCommand "omp-bot-auto-e2e" {
      nativeBuildInputs = [pkgs.python3 pkgs.util-linux pkgs.bash pkgs.coreutils];
    } ''
      export HOME="$TMPDIR/home"
      export PYTHONDONTWRITEBYTECODE=1
      mkdir -p "$HOME"
      cd ${inputs.omp-bot} && PYTHONPATH=tests python3 -m unittest -v tests/test_omp_bot_auto.py
      touch $out
    '';
  ompBotTernE2e =
    pkgs.runCommand "omp-bot-tern-e2e" {
      nativeBuildInputs = [pkgs.python3 pkgs.bash pkgs.coreutils hosts.y0usaf-desktop.config.system.build.tern];
    } ''
      export HOME="$TMPDIR/home"
      export PYTHONDONTWRITEBYTECODE=1
      export VK_ICD_FILENAMES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json
      mkdir -p "$HOME"
      cd ${inputs.omp-bot} && python3 -m unittest -v tests/test_tern_phone_reload.py
      touch $out
    '';
  ternTypingE2e = let
    desktop = hosts.y0usaf-desktop.config;
    ternFiles = lib.filterAttrs (rel: _: rel == ".config/tern/settings.json" || lib.hasPrefix ".config/tern/plugins/" rel) desktop.manzil.users.y0usaf.files;
    ternConfig = pkgs.runCommand "tern-typing-config" {} (lib.concatStrings (lib.mapAttrsToList (rel: entry: let
        dst = lib.escapeShellArg (lib.removePrefix ".config/tern/" rel);
      in ''
        mkdir -p "$out/$(dirname ${dst})"
        cp ${entry.source} "$out/"${dst}
      '')
      ternFiles));
  in
    pkgs.runCommand "tern-typing-e2e" {
      nativeBuildInputs = [pkgs.python3 pkgs.bash pkgs.coreutils desktop.system.build.tern];
    } ''
      export HOME="$TMPDIR/home"
      export PYTHONDONTWRITEBYTECODE=1
      export VK_ICD_FILENAMES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json
      mkdir -p "$HOME"
      python3 ${./tools/tern/typing.e2e.py} --tern ${desktop.system.build.tern}/bin/tern --omp ${omp}/bin/omp \
        --omp-bot ${inputs.omp-bot} --config ${ternConfig} --work "$TMPDIR"
      touch $out
    '';
  ompExtensionsSmoke = let
    marker = ''echo "Compiling OMP"'';
    parts = lib.splitString marker ompBuild.buildPhase;
    userFiles = hosts.y0usaf-desktop.config.manzil.users.y0usaf.files;
    extEntries = lib.filterAttrs (k: _: lib.hasPrefix ".omp/agent/ext/" k) userFiles;
    configYml = userFiles.".omp/agent/config.yml".source;
    crestStub = pkgs.writeShellScriptBin "crest-auth" ''
      printf '{"logins":[]}\n'
    '';
    inherit (hosts.y0usaf-desktop.config.user.dev.omp) agyAccounts;
    desktopUser = hosts.y0usaf-desktop.config.user.name;
    smokeIdentity = pkgs.writeText "agy-gemini-SmokeTest" "You are SmokeTest, the bot the agy smoke check runs as.\n\n# Principles\n- Lead with the conclusion.\n";
    smokePeerIdentity = pkgs.writeText "agy-identity-SmokePeer" "You are SmokePeer, the second bot the agy smoke check runs on the same Google account.\n";
    smokeAgy = import ./dev/ai/omp/_agy.nix {
      inherit pkgs;
      bots = {
        SmokeTest = {
          dirs = lib.genAttrs agyAccounts (account: "${account}-smoketest");
          identity = smokeIdentity;
        };
        SmokePeer = {
          dirs = lib.genAttrs agyAccounts (account: "${account}-smokepeer");
          identity = smokePeerIdentity;
        };
      };
      interactive = lib.genAttrs agyAccounts (account: "${account}-${desktopUser}");
      accountsDir = "/build/home/.local/share/omp/antigravity-acp";
    };
    fakeAgy = smokeAgy.guarded (pkgs.writeShellScript "fake-agy" ''exec ${pkgs.bun}/bin/bun ${./dev/ai/omp/agy/fake-agy.ts} "$@"'');
    stageExtCmds = lib.concatStringsSep "\n" (lib.mapAttrsToList (rel: entry: ''
        mkdir -p "$HOME/$(dirname ${lib.escapeShellArg rel})"
        ln -s ${lib.escapeShellArg "${entry.source}"} "$HOME/${rel}"
      '')
      extEntries);
  in
    assert lib.length parts == 2;
      ompBuild.overrideAttrs {
        pname = "omp-extensions-smoke";
        buildPhase =
          lib.head parts
          + ''
            cp ${./dev/ai/omp/extensions-smoke.e2e.ts} packages/coding-agent/test/finix-extensions-smoke.e2e.test.ts
            cp ${./dev/ai/omp/tools-defer.e2e.ts} packages/coding-agent/test/finix-tools-defer.e2e.test.ts
            cp ${./dev/ai/omp/agy/smoke.e2e.ts} packages/coding-agent/test/finix-agy-smoke.e2e.test.ts
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
            export PATH="${crestStub}/bin:$PATH"
            ${stageExtCmds}
            export FINIX_OMP_CONFIG_YML=${configYml}
            export FINIX_OMP_ASK_INBOX=${./dev/ai/omp/ask-inbox.ts}
            export FINIX_OMP_TOOLS_EXT=${./dev/ai/omp/tools.ts}
            export FINIX_OMP_BOARD_EXT=${hosts.y0usaf-desktop.config.user.dev.ompBoard.extension}
            export FINIX_OMP_AGY_GUARDED=${fakeAgy}/bin/agy
            export FINIX_OMP_AGY_RELAY=${smokeAgy.relay}
            export FINIX_OMP_AGY_IDENTITY=${smokeIdentity}
            export FINIX_OMP_AGY_PEER_IDENTITY=${smokePeerIdentity}
            export FINIX_OMP_AGY_ACCOUNTS=${lib.concatStringsSep "," agyAccounts}
            export FINIX_OMP_AGY_INTERACTIVE_DIRS=${hosts.y0usaf-desktop.config.environment.variables.PI_AGY_DIRS}
            export FINIX_OMP_AGY_EXT=${./dev/ai/omp/agy/extension.ts}
            export FINIX_OMP_MSG_TIMESTAMPS=${./dev/ai/omp/msg-timestamps.ts}
            export FINIX_OMP_AGY_PROBE=${./dev/ai/omp/agy/probe-ext.ts}
            export OMP_BOT_NAME=SmokeTest
            export OMP_BOT_STATE="$TMPDIR/omp-bot-state"
            bun --cwd=packages/collab-web run gen:export-viewer
            bun --cwd="$PWD/packages/coding-agent" test test/finix-extensions-smoke.e2e.test.ts test/finix-tools-defer.e2e.test.ts test/finix-agy-smoke.e2e.test.ts
            runHook postBuild
          '';
        installPhase = ''
          touch $out
        '';
        dontFixup = true;
        doInstallCheck = false;
        disallowedReferences = [];
      };
  agySystemPromptGuard = let
    testIdentity = pkgs.writeText "agy-gemini-GuardTest" "You are GuardTest, the bot the agy guard check runs as.\n\n# Principles\n- Lead with the conclusion.\n- Ask before deleting anything.\n\nSearch your chat history before saying you don't know.\n";
    peerIdentity = pkgs.writeText "agy-identity-GuardPeer" "You are GuardPeer, a second bot on the guard check's Google account.\n";
    thirdIdentity = pkgs.writeText "agy-identity-GuardThird" "You are GuardThird, a third bot on the guard check's Google account.\n";
    agy = import ./dev/ai/omp/_agy.nix {
      inherit pkgs;
      bots = {
        GuardTest = {
          dirs = {
            agyb = "agyb";
            agya = "agya-guardtest";
          };
          identity = testIdentity;
        };
        GuardPeer = {
          dirs = {
            agyb = "agyb-peer";
            agya = "agya-peer";
          };
          identity = peerIdentity;
        };
        GuardThird = {
          dirs.agyb = "agyb-third";
          identity = thirdIdentity;
        };
      };
      interactive = {
        agyb = "agyb-y0usaf";
        agya = "agya-y0usaf";
      };
      accountsDir = "/build/agy-accounts";
    };
    fake = pkgs.writeShellScript "fake-agy" ''exec ${pkgs.python3}/bin/python3 ${./dev/ai/omp/agy/guard.e2e.py} fake "$@"'';
    desktop = hosts.y0usaf-desktop.config;
    src = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.fileFilter (file: lib.any file.hasExt ["ts" "js" "mjs" "py" "sh" "luau" "lua" "nix"]) ./.;
    };
    facts = pkgs.writeText "agy-facts.json" (builtins.toJSON {
      userFiles = lib.concatMap (user: lib.attrNames (user.files or {})) (lib.attrValues desktop.manzil.users);
      hostAgy = desktop.environment.variables.PI_AGY_PATH;
      botEnv = desktop.manzil.users.y0usaf.files.".config/omp-bot/env".text;
      interactiveAccounts = desktop.environment.variables.PI_AGY_ACCOUNTS or "";
      interactiveDirs = desktop.environment.variables.PI_AGY_DIRS or "";
      inherit (desktop.user.dev.omp) agyAccounts;
      inherit (desktop.user.dev.ompBot) context;
      cuWorkbench = builtins.readFile "${inputs.cu-workbench}/AGENTS.md";
      botPrompts = lib.mapAttrs' (key: entry: lib.nameValuePair (lib.elemAt (lib.splitString "/" key) 4) entry.text) (lib.filterAttrs (key: _: builtins.match "[.]local/state/omp-bot/bots/[^/]+/prompt[.]md" key != null) desktop.manzil.users.y0usaf.files);
      agyBots =
        lib.mapAttrs (name: bot: {
          inherit (bot) dirs rules;
          identityText = bot.identity;
          identity = "${import ./dev/ai/omp/_agy-identity.nix {inherit pkgs;} name bot}";
        })
        desktop.user.dev.omp.agyBots;
      geminiFiles = lib.mapAttrs (_: entry: "${entry.source}") (lib.filterAttrs (key: _: lib.hasSuffix "GEMINI.md" key) desktop.manzil.users.y0usaf.files);
      inherit (agy) mcpTools;
    });
  in
    pkgs.runCommand "agy-system-prompt-guard" {
      nativeBuildInputs = [pkgs.python3 pkgs.bun pkgs.util-linux pkgs.coreutils];
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      cd "$TMPDIR"
      python3 ${./dev/ai/omp/agy/guard.e2e.py} check --src ${src} --facts ${facts} \
        --config ${desktop.manzil.users.y0usaf.files.".omp/agent/config.yml".source} \
        --agy ${agy.guarded fake}/bin/agy --ext ${./dev/ai/omp/agy/extension.ts} \
        --relay ${agy.relay} --identity ${testIdentity} --accounts /build/agy-accounts \
        --peer-identity ${peerIdentity} --third-identity ${thirdIdentity}
      touch $out
    '';
  omp = pkgs.symlinkJoin {
    name = "omp-${ompBuild.version}";
    inherit (ompBuild) version;
    paths = [ompBuild];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      wrapProgram $out/bin/omp \
        --suffix PATH : ${lib.makeBinPath [pkgs.netcat]}
    '';
  };
  piDonsetch = pkgs.runCommand "pi-donsetch-trimmed" {} ''
        cp -r ${rawInputPackages.pi-donsetch.default} $out
        chmod -R u+w $out
        ${pkgs.python3}/bin/python3 - "$out/pi-extension.ts" <<'EOF'
    import sys
    p = sys.argv[1]
    s = open(p).read()
    old = """      const description = mcpTool.description || mcpTool.name;
          const inputSchema = mcpTool.inputSchema || { type: "object", properties: {} };"""
    new = r"""      const firstLine = (t: unknown, max = 140) => {
            const line = String(t ?? "").split(/\r?\n/)[0].split(". ")[0].trim();
            return line.length > max ? line.slice(0, max - 1) + "…" : line;
          };
          const description = firstLine(mcpTool.description || mcpTool.name, 140);
          const rawSchema = mcpTool.inputSchema || { type: "object", properties: {} };
          const inputSchema = rawSchema.properties
            ? { ...rawSchema, properties: Object.fromEntries(Object.entries(rawSchema.properties).map(([k, v]: [string, any]) => [k, v && typeof v === "object" && v.description ? { ...v, description: firstLine(v.description, 80) } : v])) }
            : rawSchema;"""
    assert old in s, "pi-extension.ts pattern not found"
    s = s.replace(old, new, 1)
    tui_imp = 'import { Text } from "@earendil-works/pi-tui";'
    tui_rep = 'class Text { constructor(private s: string, _x?: number, _y?: number) {} invalidate() {} render() { return String(this.s).split("\\n"); } }'
    assert tui_imp in s, "pi-extension.ts pi-tui import not found"
    open(p, "w").write(s.replace(tui_imp, tui_rep, 1))
    EOF
  '';
  inputPackages =
    rawInputPackages
    // {
      oh-my-pi = rawInputPackages.oh-my-pi // {inherit omp;};
      pi-donsetch = rawInputPackages.pi-donsetch // {default = piDonsetch;};
    };

  mkPkgs = cudaSupport:
    import (toString inputs.nixpkgs) {
      inherit system;
      config = {
        allowUnfree = true;
        inherit cudaSupport;
      };
      overlays = [
        inputs.claude-code-nix.overlays.default
        (_: _: {
          rush = inputPackages.rush.default.overrideAttrs (old: {
            patches = (old.patches or []) ++ [./shell/rush-login-command.patch];
          });
          monstar = inputPackages.monstar.default;
          ash = inputPackages.ash.default;
        })
        (_: prev: {
          tectonic-unwrapped = prev.tectonic-unwrapped.overrideAttrs (old: {
            buildInputs = (old.buildInputs or []) ++ [prev.aws-lc];
          });
          egl-wayland2 = prev.egl-wayland2.overrideAttrs (old: {
            patches = (old.patches or []) ++ [./core/egl-wayland2-feedback-double-free.patch];
          });
          obs-studio-plugins =
            prev.obs-studio-plugins
            // {
              obs-vertical-canvas = prev.obs-studio-plugins.obs-vertical-canvas.overrideAttrs (old: {
                postPatch =
                  (old.postPatch or "")
                  + ''
                    sed -i '/find_qt(COMPONENTS Widgets COMPONENTS_LINUX Gui)/a find_package(Qt6 REQUIRED COMPONENTS GuiPrivate)' CMakeLists.txt
                  '';
              });
            };
        })
      ];
    };
  pkgs = mkPkgs false;

  mkFinixSystem = {
    modules,
    cudaSupport ? false,
  }:
    inputs.finix.lib.finixSystem {
      inherit lib;
      specialArgs = {
        flakeInputs = inputs;
        generators = inputs.nix-generators.lib;
        inherit inputPackages;
      };
      modules =
        [
          {
            nixpkgs.pkgs =
              if cudaSupport
              then mkPkgs true
              else pkgs;
          }
          inputs.finix.nixosModules.bash
          inputs.finix.nixosModules.chronyd
          inputs.finix.nixosModules.dhcpcd
          inputs.finix.nixosModules.getty
          inputs.finix.nixosModules.openssh
          ./finix/sudo.nix
          inputs.finix.nixosModules.sysklogd
          ./finix/chrony.nix
          ./finix/common.nix
          ./finix/emudhra-distrust.nix
          ./finix/persist-order.nix
          ./finix/persistence.nix
        ]
        ++ modules;
    };

  nixFiles = builtins.concatMap (dir: builtins.filter (f: lib.hasSuffix ".nix" (toString f) && !lib.hasInfix "/_" (lib.removePrefix (toString dir) (toString f))) (lib.filesystem.listFilesRecursive dir));
  graphicalModules = nixFiles [
    ./core
    ./desktop
    ./dev
    ./gaming
    ./shell
    ./tools
    ./user-services
    ./hosts/common
  ];

  baseModules = [
    inputs.finix.nixosModules.nix-daemon
    inputs.finix.nixosModules.nftables
    ./finix/diagnostics.nix
    inputs.manzil.finixModules.default
  ];

  hosts = {
    y0usaf-server = mkFinixSystem {
      modules =
        baseModules
        ++ [
          inputs.finix.nixosModules.cron
          inputs.finix.nixosModules.postgresql
          ./server/forgejo.nix
          ./server/mediamtx.nix
          ./server/syncthing.nix
          ./hosts/y0usaf-server/config.nix
          ./finix/tailscale.nix
          ./finix/static-net.nix
          ./hosts/wireguard.nix
          ./hosts/y0usaf-server/hardware-config.nix
          ./hosts/y0usaf-server/boot.nix
          ./server/attic.nix
          ./server/packages.nix
          ./dev/ai/prompts/policy.nix
          ./dev/ai/prompts/principles.nix
          ./dev/ai/auth-router.nix
          ./dev/ai/pi
          ./dev/ai/omp/prompts.nix
          ./dev/ai/omp
          ./dev/ai/omp-bot.nix
          ./dev/ai/claude-code.nix
          ./dev/ai/paseo.nix
          ./tools/git.nix
          ./tools/tern
          ./tools/tmux.nix
        ];
    };

    y0usaf-desktop = mkFinixSystem {
      cudaSupport = true;
      modules =
        baseModules
        ++ [
          inputs.finix.nixosModules.cron
          inputs.finix.nixosModules.networkmanager
          inputs.finix.nixosModules.limine
          ./finix/static-net.nix
          ./hosts/wireguard.nix
        ]
        ++ graphicalModules
        ++ [
          ./finix/bootvine.nix
          {finix.bootScreen.enable = true;}
        ]
        ++ nixFiles [./hosts/y0usaf-desktop];
    };

    y0usaf-framework = mkFinixSystem {
      modules =
        baseModules
        ++ [
          inputs.finix.nixosModules.brightnessctl
          inputs.finix.nixosModules.docker
          inputs.finix.nixosModules.fwupd
          inputs.finix.nixosModules.limine
          inputs.finix.nixosModules.networkmanager
          inputs.finix.nixosModules.power-profiles-daemon
          inputs.finix.nixosModules.zzz
        ]
        ++ graphicalModules
        ++ nixFiles [./hosts/y0usaf-framework];
    };
  };

  mkDeploy = {
    defaultHost,
    name,
    toplevel,
    sshHost ? null,
    sshPort ? null,
  }: let
    portStr = lib.optionalString (sshPort != null) (toString sshPort);
  in
    pkgs.writeShellScriptBin name ''
      set -euo pipefail

      host="''${1:-${defaultHost}}"
      action="''${2:-test}"
      case "$host" in
        *[!A-Za-z0-9_.:@-]*)
          echo "invalid host: $host" >&2
          exit 2
          ;;
      esac
      case "$action" in
        test|boot|switch) ;;
        *)
          echo "usage: ${name} [host] [test|boot|switch]" >&2
          exit 2
          ;;
      esac
      system_path='${toplevel}'
      remote_host="${
        if sshHost == null
        then "$host"
        else sshHost
      }"

      if [ "$host" != local ] && [ -n '${portStr}' ]; then
        export NIX_SSHOPTS='-p ${portStr} -o ControlPath=none'
        ssh_cmd=(ssh -p '${portStr}' -o ControlPath=none)
      else
        ssh_cmd=(ssh)
      fi

      if [ "$host" = local ]; then
        if [ -d /run/systemd/system ]; then
          echo "${name}: refusing local $action under systemd; target a live Finix host over ssh" >&2
          exit 1
        fi
        sudo "$system_path/sw/bin/nix-store" --realise "$system_path" \
          --add-root /nix/var/nix/gcroots/finix-persistent >/dev/null
        if [ "$action" != test ]; then
          sudo "$system_path/sw/bin/nix-env" -p /nix/var/nix/profiles/system --set "$system_path"
        fi
        sudo "$system_path/bin/switch-to-configuration" "$action"
        exit 0
      fi

      remote_store="ssh://$remote_host${lib.optionalString (sshPort != null) ":${toString sshPort}"}?remote-program=/run/current-system/sw/bin/nix-store"

      echo "==> copying persistent finix closure to $remote_host"
      nix copy --to "$remote_store" "$system_path"

      echo "==> rooting persistent closure"
      "''${ssh_cmd[@]}" "$remote_host" \
        "/run/wrappers/bin/sudo '$system_path/sw/bin/nix-store' --realise '$system_path' --add-root /nix/var/nix/gcroots/finix-persistent"

      if [ "$action" != test ]; then
        echo "==> registering system profile generation"
        "''${ssh_cmd[@]}" "$remote_host" \
          "/run/wrappers/bin/sudo /run/current-system/sw/bin/nix-env -p /nix/var/nix/profiles/system --set '$system_path'"
      fi

      echo "==> finix switch-to-configuration $action"
      "''${ssh_cmd[@]}" "$remote_host" \
        "/run/wrappers/bin/sudo '$system_path/bin/switch-to-configuration' '$action'"
      if [ "$action" != test ]; then
        "''${ssh_cmd[@]}" "$remote_host" \
          "/run/wrappers/bin/sudo /run/current-system/sw/bin/sync"
      fi
    '';

  droid = inputs."nix-on-droid".lib.nixOnDroidConfiguration {
    pkgs = import (toString inputs.nixpkgs) {
      system = "aarch64-linux";
    };
    extraSpecialArgs = {
      flakeInputs = inputs;
      generators = inputs.nix-generators.lib;
      inputPackages = packagesFor "aarch64-linux";
    };
    modules = [./hosts/android-phone/nix-on-droid.nix];
  };

  lint = import ./lint.nix {inherit inputs inputPackages lib pkgs hosts droid;};
in {
  nixosConfigurations = hosts;

  nixOnDroidConfigurations.default = droid;

  nixosModules.steam-frame = ./hosts/steam-frame/config.nix;

  finixConfigurations = hosts;

  apps.${system}.lint = {
    type = "app";
    program = lib.getExe lint.app;
  };

  packages.${system} = {
    finix-server-persistent-deploy = mkDeploy {
      name = "finix-server-persistent-deploy";
      toplevel = hosts.y0usaf-server.config.system.topLevel;
      defaultHost = "server";
      sshHost = hosts.y0usaf-server.config.networking.hostName;
      sshPort = builtins.head hosts.y0usaf-server.config.services.openssh.settings.Port;
    };
    finix-frame-deploy = import ./hosts/steam-frame/deploy.nix {inherit inputs pkgs;};
    drift = import ./drift.nix {inherit lib pkgs hosts;};
    inherit (hosts.y0usaf-desktop.config.system.build) p4g-setup;
    omp-box-selftest = hosts.y0usaf-desktop.config.system.build.ompBoxSelftest;
    boot-screen-vm = import ./finix/bootvine-vm.nix {inherit inputs pkgs lib;};
    inherit omp;
    tomoe = inputPackages.tomoe.default;
    tomoe-stable = hosts.y0usaf-desktop.config.system.build.tomoeStable;
    glsl-gate = lint.glslGate;
  };

  checks.${system} =
    lib.mapAttrs' (name: host: lib.nameValuePair name host.config.system.build.toplevel) hosts
    // {
      strictix = lint.check;
      optchat-zoom-e2e = optchatZoomE2e;
      omp-bot-auto-e2e = ompBotAutoE2e;
      omp-bot-tern-e2e = ompBotTernE2e;
      tern-typing-e2e = ternTypingE2e;
      omp-extensions-smoke = ompExtensionsSmoke;
      agy-system-prompt-guard = agySystemPromptGuard;
    };

  formatter.${system} = inputPackages.alejandra.default;
}
