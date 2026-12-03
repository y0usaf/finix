{
  config,
  lib,
  pkgs,
  ...
}: {
  config = let
    user = config.user.name;
    userPersist = config.finix.persistence.allowlist.users.${user};
    home = config.user.homeDirectory;
    persistentHome = "/persist/home/${user}";
  in {
    user.dev.prompts.host = lib.mkOrder 450 ["Home resets on boot; persistent paths need `finix.persistence.allowlist` in `~/finix`."];

    environment.systemPackages = let
      inherit (config.users.users.${user}) uid;
      templateDirs = lib.sort lib.lessThan (lib.unique (
        map (lib.removePrefix "${home}/") (builtins.filter (lib.hasPrefix "${home}/") (builtins.attrNames config.fileSystems))
        ++ builtins.concatMap (path: let
          parts = builtins.filter (s: s != "") (lib.splitString "/" path);
        in
          lib.init (lib.genList (i: lib.concatStringsSep "/" (lib.take (i + 1) parts)) (lib.length parts)))
        (userPersist.directories ++ userPersist.files)
      ));
    in [
      (pkgs.writeShellScriptBin "prep-home-blank" ''
        set -euo pipefail

        export PATH=${lib.makeBinPath [pkgs.btrfs-progs pkgs.coreutils pkgs.util-linux]}

        mountpoint -q /btrfs || {
          echo "prep-home-blank: /btrfs is not a mountpoint" >&2
          exit 1
        }

        if btrfs subvolume show /btrfs/@home-blank >/dev/null 2>&1; then
          if [ "''${1:-}" != "--force" ]; then
            echo "prep-home-blank: /btrfs/@home-blank already exists; rerun with --force to delete and recreate" >&2
            exit 1
          fi
          echo "prep-home-blank: --force: deleting existing /btrfs/@home-blank"
          btrfs subvolume delete /btrfs/@home-blank
        fi

        btrfs subvolume create /btrfs/@home-blank

        install -d -m 0700 -o ${toString uid} -g users /btrfs/@home-blank/${user}
        while IFS= read -r dir; do
          [ -n "$dir" ] || continue
          install -d -m 0755 -o ${toString uid} -g users "/btrfs/@home-blank/${user}/$dir"
        done <<'DIRS'
        ${lib.concatStringsSep "\n" templateDirs}
        DIRS

        chown -R ${toString uid}:users /btrfs/@home-blank/${user}
        echo "prep-home-blank: @home-blank ready ($((1 + ${toString (builtins.length templateDirs)})) dirs)"
      '')
    ];

    boot.initrd.finit.tasks = {
      reset-home = {
        description = "rotate home back to the blank Btrfs template";
        conditions = ["task/mount-btrfs/success"];
        script = ''
          B=/sysroot/btrfs
          live="$B/@home"
          fresh="$B/@home-new"
          previous="$B/@home-lastboot"
          template="$B/@home-blank"

          if ! btrfs subvolume show "$live" >/dev/null 2>&1; then
            if btrfs subvolume show "$fresh" >/dev/null 2>&1; then
              mv "$fresh" "$live" || { echo "reset-home: FATAL: promote fresh home failed" >&2; exit 1; }
            elif btrfs subvolume show "$previous" >/dev/null 2>&1; then
              mv "$previous" "$live" || { echo "reset-home: FATAL: restore previous home failed" >&2; exit 1; }
            else
              echo "reset-home: FATAL: no recoverable home subvolume" >&2
              exit 1
            fi
            exit 0
          fi

          if btrfs subvolume show "$fresh" >/dev/null 2>&1; then
            btrfs subvolume delete "$fresh" || { echo "reset-home: skip: stale fresh snapshot could not be deleted"; exit 0; }
          fi
          if ! btrfs subvolume show "$template" >/dev/null 2>&1; then
            echo "reset-home: skip: no template"
            exit 0
          fi
          btrfs subvolume snapshot "$template" "$fresh" || { echo "reset-home: skip: snapshot failed"; exit 0; }
          if btrfs subvolume show "$previous" >/dev/null 2>&1; then
            btrfs subvolume delete "$previous" || {
              btrfs subvolume delete "$fresh" || true
              echo "reset-home: skip: previous snapshot could not be deleted"
              exit 0
            }
          fi
          mv "$live" "$previous" || {
            btrfs subvolume delete "$fresh" || true
            echo "reset-home: skip: live rotation failed"
            exit 0
          }
          mv "$fresh" "$live" || {
            mv "$previous" "$live" || true
            echo "reset-home: skip: promotion failed; rolled back"
            exit 0
          }
          echo "reset-home: success"
        '';
      };
      "mount-home".conditions = ["task/reset-home/success"];
    };

    system.activation.scripts.persistentMachineId.text = ''
      if [ -s /persist/etc/machine-id ]; then
        ${pkgs.coreutils}/bin/install -m 0444 /persist/etc/machine-id /etc/machine-id
      fi
    '';
    finix.persistence.homeCondition = "task/persist-user-binds/success";

    finit.tasks.persist-user-binds = {
      description = "replay the user persistence allowlist as bind mounts";
      command = "${pkgs.writeShellScript "persist-user-binds" ''
        set -u
        export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.util-linux]}

        for _ in $(seq 1 120); do
          mountpoint -q /persist && mountpoint -q /home && break
          sleep 1
        done
        mountpoint -q /persist || { echo "persist-user-binds: /persist never mounted" >&2; exit 1; }
        mountpoint -q /home || { echo "persist-user-binds: /home never mounted" >&2; exit 1; }

        install -d -m 0700 -o ${user} -g users ${home}
        install -d -m 0755 ${persistentHome}
        chown ${user}:users ${home} || true

        ensure_parents() {
          base="$1"
          relative="$2"
          parent="''${relative%/*}"
          [ "$parent" = "$relative" ] && return 0
          rest="$parent"
          built=""
          while [ -n "$rest" ]; do
            case "$rest" in
              */*) component="''${rest%%/*}"; rest="''${rest#*/}" ;;
              *) component="$rest"; rest="" ;;
            esac
            [ -n "$built" ] && built="$built/$component" || built="$component"
            directory="$base/$built"
            if [ -d "$directory" ]; then
              chown ${user}:users "$directory" || true
            else
              install -d -m 0755 -o ${user} -g users "$directory" || true
            fi
          done
        }

        failed=0
        ${lib.optionalString (builtins.elem "/root" config.finix.persistence.allowlist.directories) ''
          install -d -m 0700 /persist/root
          install -d -m 0700 /root
          mountpoint -q /root || mount --bind /persist/root /root || failed=1
        ''}

        bind_directory() {
          relative="$1"
          src="${persistentHome}/$relative"
          dst="${home}/$relative"
          ensure_parents ${persistentHome} "$relative"
          ensure_parents ${home} "$relative"
          [ -d "$src" ] || install -d -o ${user} -g users "$src" || return 1
          [ -d "$dst" ] || install -d -o ${user} -g users "$dst" || return 1
          mountpoint -q "$dst" || mount --bind "$src" "$dst"
        }

        while IFS= read -r relative; do
          [ -n "$relative" ] || continue
          bind_directory "$relative" || failed=1
        done < ${pkgs.writeText "persist-user-directories" (lib.concatMapStrings (path: "${path}\n") (lib.sort lib.lessThan (lib.unique userPersist.directories)))}

        for source in ${lib.escapeShellArgs userPersist.directorySources}; do
          "$source" | while IFS= read -r relative; do
            [ -n "$relative" ] || continue
            case "/$relative/" in
              */../* | */./* | *//*) echo "persist-user-binds: $source: skipping '$relative', not a plain path inside home" >&2; continue ;;
            esac
            case "$(realpath -m "${home}/$relative")/" in
              ${home}/*) ;;
              *) echo "persist-user-binds: $source: skipping '$relative', which resolves outside ${home}" >&2; continue ;;
            esac
            case "$(realpath -m "${persistentHome}/$relative")/" in
              ${persistentHome}/*) ;;
              *) echo "persist-user-binds: $source: skipping '$relative', which resolves outside ${persistentHome}" >&2; continue ;;
            esac
            bind_directory "$relative" || echo "persist-user-binds: $source: '$relative' did not mount" >&2
          done || echo "persist-user-binds: $source failed" >&2
        done

        while IFS= read -r relative; do
          [ -n "$relative" ] || continue
          src="${persistentHome}/$relative"
          dst="${home}/$relative"
          ensure_parents ${persistentHome} "$relative"
          ensure_parents ${home} "$relative"
          [ -f "$src" ] || install -o ${user} -g users -m 0600 /dev/null "$src" || { failed=1; continue; }
          [ -f "$dst" ] || install -o ${user} -g users -m 0600 /dev/null "$dst" || { failed=1; continue; }
          mountpoint -q "$dst" || mount --bind "$src" "$dst" || failed=1
        done < ${pkgs.writeText "persist-user-files" (lib.concatMapStrings (path: "${path}\n") (lib.sort lib.lessThan (lib.unique userPersist.files)))}

        [ "$failed" = 0 ] || { echo "persist-user-binds: some binds failed" >&2; exit 1; }
        echo "persist-user-binds: allowlist mounted"
      ''}";
      log = true;
    };

    finix.persistence = {
      allowlist = {
        directories = [
          "/etc/NetworkManager/system-connections"
          "/etc/ssh"
          "/var/lib/NetworkManager"
          "/var/lib/bluetooth"
          "/var/lib/manzil"
          "/var/lib/nixos"
          "/var/lib/systemd/coredump"
          "/var/lib/tailscale"
          "/var/log"
        ];
        users.${config.user.name} = {
          directories = [
            ".azure"
            ".cache/mesa_shader_cache"
            ".cache/nix"
            ".cache/nv"
            ".cache/nvidia"
            ".cache/longshot-builder"
            ".config/AionUi"
            ".config/Frame"
            ".config/GitHub Desktop"
            ".config/Hermes"
            ".config/Mullvad VPN"
            ".config/age"
            ".config/agent-harness"
            ".config/camset"
            ".config/epy"
            ".config/herdr"
            ".config/intent"
            ".config/kharlan"
            ".config/libfm"
            ".config/manicode"
            ".config/nix"
            ".config/nushell"
            ".config/pcmanfm"
            ".config/slskd"
            ".config/snowflake"
            ".cookunity"
            ".cursor/sand"
            ".cursor/sand-dev"
            ".hermes"
            ".local/share/Vial"
            ".local/share/app.codeg"
            ".local/share/azure"
            ".local/share/com.jean.desktop"
            ".local/share/com.pais.handy"
            ".local/share/com.panes.app"
            ".local/share/gnupg"
            ".local/share/handy"
            ".local/share/keyrings"
            ".local/share/longshot"
            ".local/share/mcp-trader"
            ".local/share/music-get"
            ".local/share/pki"
            ".local/share/polybot"
            ".local/share/slskd"
            ".local/share/superfile"
            ".local/share/vibe-kanban"
            ".local/state/bash"
            ".local/state/manzil"
            ".local/state/music-get"
            ".local/state/nix"
            ".local/state/superfile"
            ".mcp-auth"
            ".n8n-mcp"
            ".pki"
            ".slskd"
            ".supabase"
            "Desktop"
            "Documents"
            "Downloads"
            "Games"
            "Tokens"
            "Videos"
            "cu-workbench"
            "dash-workbench"
            "finix"
            "inscend"
            "sweep-workbench"
          ];
          files = [".SNOW"];
        };
      };
    };
  };
}
