{
  config,
  options,
  lib,
  pkgs,
  ...
}: let
  user = config.user.name;
  home = config.user.homeDirectory;
  persistedSshDir = "/persist/etc/ssh";
in {
  options.user = {
    name = lib.mkOption {
      type = lib.types.str;
      default = "y0usaf";
      description = "Primary username for the system";
    };

    homeDirectory = lib.mkOption {
      type = lib.types.path;
      default = "/home/${config.user.name}";
      description = "Home directory path for the user";
    };

    uid = lib.mkOption {
      type = lib.types.int;
      default = 1000;
      description = "Numeric uid of the primary user. The persisted home is owned by this number, so changing it renumbers every file under /persist/home.";
    };

    persist = lib.mkOption {
      type = lib.types.deferredModule;
      default = {};
      description = "The user's entry in finix.persistence.allowlist.users: directories and files under home that survive the boot-time home reset.";
    };

    runtimeDir = lib.mkOption {
      type = lib.types.str;
      default = "/run/user/${toString config.user.uid}";
      readOnly = true;
      description = "The user's XDG_RUNTIME_DIR.";
    };

    runtimeDirReady = lib.mkOption {
      type = lib.types.str;
      default = "task/xdg-runtime-dir/success";
      readOnly = true;
      description = "finit condition that holds once runtimeDir is usable: created on hosts without elogind, mounted by elogind for the lingering user on hosts with it. Services that put sockets or files there wait for it.";
    };

    account = lib.mkOption {
      type = lib.types.deferredModule;
      default = {};
      description = "The user's entry in users.users.";
    };

    files = lib.mkOption {
      type = lib.types.attrsOf lib.types.deferredModule;
      default = {};
      description = "Files manzil manages in the user's home, by path relative to it: each definition is passed on to manzil.users.<name>.files as written.";
    };
  };

  config = {
    finix.persistence.allowlist.users.${user} = lib.mkAliasDefinitions options.user.persist;
    manzil.users.${user}.files = lib.mkAliasDefinitions options.user.files;
    users.users.${user} = lib.mkAliasDefinitions options.user.account;
    time.timeZone = "America/Toronto";

    environment.etc."profile.d/system-path.sh".text = ''
      case ":$PATH:" in
        *:/run/current-system/sw/bin:*) ;;
        *)
          export PATH="$PATH:/etc/profiles/per-user/${user}/bin:${config.user.homeDirectory}/.nix-profile/bin:/run/wrappers/bin:/run/current-system/sw/bin"
          ;;
      esac
    '';

    networking.hosts = {
      "127.0.0.1" = ["localhost"];
      "::1" = ["localhost"];
      "127.0.0.2" = [config.networking.hostName];
    };

    services = {
      sysklogd = {
        enable = true;
        extraConfig = ''
          rotate_size 256M
          rotate_count 10
        '';
      };
      openssh = {
        enable = true;
        settings = {
          PasswordAuthentication = false;
          PermitRootLogin = "no";
          HostKey = lib.mkForce ["${persistedSshDir}/ssh_host_ed25519_key"];
          AuthorizedKeysFile = lib.mkForce ["${persistedSshDir}/authorized_keys.d/%u"];
        };
      };
      nix-daemon = {
        enable = true;
        settings = {
          trusted-users = lib.mkForce ["root" user];
          keep-outputs = true;
        };
      };
    };

    programs.bash.enable = true;

    manzil.forceByDefault = true;

    finit.tasks = {
      remount-nix-store.enable = false;
      tmp-mode = {
        description = "ensure /tmp has mode 1777";
        command = pkgs.writeShellScript "tmp-mode" ''
          exec ${pkgs.coreutils}/bin/chmod 1777 /tmp
        '';
        log = true;
      };
      xdg-runtime-dir =
        if config.services.elogind.enable
        then {
          description = "linger ${user} so elogind mounts ${config.user.runtimeDir}";
          conditions = ["service/elogind/ready"];
          command = pkgs.writeShellScript "xdg-runtime-dir" ''
            set -eu
            export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.util-linux config.services.elogind.package]}
            for _ in $(seq 1 30); do
              loginctl enable-linger ${user} && mountpoint -q ${config.user.runtimeDir} && exit 0
              sleep 1
            done
            echo "xdg-runtime-dir: ${config.user.runtimeDir} was not mounted by elogind" >&2
            exit 1
          '';
          log = true;
        }
        else {
          description = "runtime dir for ${user}";
          command = pkgs.writeShellScript "xdg-runtime-dir" ''
            set -eu
            export PATH=${lib.makeBinPath [pkgs.coreutils]}
            install -d -m 0700 -o ${user} -g users ${config.user.runtimeDir}
          '';
          log = true;
        };
      ssh-keygen.command = lib.mkForce (pkgs.writeShellScript "check-host-keys" ''
        [ -s ${persistedSshDir}/ssh_host_ed25519_key ]
      '');
      efi-pstore-drain = {
        description = "drain EFI pstore dumps so the NVRAM stays writable";
        command = pkgs.writeShellScript "efi-pstore-drain" ''
          export PATH=${lib.makeBinPath [pkgs.coreutils pkgs.e2fsprogs pkgs.util-linux]}
          vars=/sys/firmware/efi/efivars
          for _ in $(seq 1 30); do
            mountpoint -q "$vars" && break
            sleep 1
          done
          mountpoint -q "$vars" || exit 0
          n=0
          for f in "$vars"/dump-*; do
            [ -e "$f" ] || continue
            chattr -i "$f" 2>/dev/null || true
            rm -f "$f" && n=$((n + 1))
          done
          [ "$n" -eq 0 ] || echo "efi-pstore-drain: removed $n stale crash dumps"
        '';
        log = true;
      };
    };

    system.activation.scripts.persistentSshAuthorizedKeys = {
      deps = ["etc"];
      text = ''
        ${pkgs.coreutils}/bin/install -d -m 0755 ${persistedSshDir}/authorized_keys.d
        ${pkgs.coreutils}/bin/install -m 0644 -o root -g root \
          /etc/ssh/authorized_keys.d/${user} \
          ${persistedSshDir}/authorized_keys.d/${user}
      '';
    };

    environment = {
      variables = {
        XDG_CONFIG_HOME = "${home}/.config";
        XDG_DATA_HOME = "${home}/.local/share";
        XDG_STATE_HOME = "${home}/.local/state";
        XDG_CACHE_HOME = "${home}/.cache";
      };
      etc."ssh/authorized_keys.d/y0usaf".text = ''
        ${lib.fileContents ../hosts/y0usaf-desktop/user-ssh.pub}
        ${lib.fileContents ../hosts/y0usaf-framework/user-ssh.pub}
        ${lib.fileContents ../hosts/y0usaf-server/user-ssh.pub}
        ${lib.fileContents ../hosts/android-phone/user-ssh.pub}
        ${lib.fileContents ../hosts/windows-laptop/user-ssh.pub}
      '';
      shells = [
        "/run/current-system/sw/bin/rush"
        "${pkgs.rush}/bin/rush"
        "/run/current-system/sw/bin/ash"
        "${pkgs.ash}/bin/ash"
      ];
      systemPackages = [
        pkgs.curl
        pkgs.iproute2
        pkgs.iputils
        pkgs.procps
        pkgs.util-linux
        pkgs.vim
        pkgs.rush
        pkgs.ash
      ];
    };

    user.account = {
      isNormalUser = true;
      inherit (config.user) uid;
      home = "/home/y0usaf";
      shell = "${pkgs.rush}/bin/rush";
      extraGroups = ["wheel"];
      passwordFile = "/persist/secrets/password-hashes/${user}";
    };
  };
}
