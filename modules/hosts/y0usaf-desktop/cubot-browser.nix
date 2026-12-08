{
  config,
  lib,
  pkgs,
  ...
}: let
  userName = config.user.name;
  home = config.user.homeDirectory;
  inherit (config.user) runtimeDir;
  port = 9235;
  devtoolsPort = 9236;
  state = "${home}/.local/state/cubot-desktop";
  profile = "${state}/chromium";
  url = "https://accounts.google.com/";
  appId = "cubot-chromium";

  ensure = pkgs.writeShellScriptBin "cubot-chromium-ensure" ''
    set -eu
    PATH=${lib.makeBinPath [pkgs.coreutils pkgs.curl pkgs.procps pkgs.util-linux]}:$PATH
    port=${toString devtoolsPort}
    profile=${profile}
    log=${state}/chromium.log

    [ "$#" -gt 0 ] || set -- ${url}

    devtools() { curl -fsS -m 1 "http://127.0.0.1:$port/json/version" >/dev/null 2>&1; }
    running() { pgrep -f -- "chromium.*--user-data-dir=$profile" >/dev/null; }

    devtools && exit 0

    mkdir -p ${state}
    exec 9>${state}/chromium.lock
    flock 9
    devtools && exit 0

    if ! running; then
      if [ -z "''${WAYLAND_DISPLAY:-}" ]; then
        export WAYLAND_DISPLAY=tomoe-0
        export XDG_SESSION_TYPE=wayland
        export NIXOS_OZONE_WL=1
        export XDG_RUNTIME_DIR=${runtimeDir}
        export DBUS_SESSION_BUS_ADDRESS=unix:path=${runtimeDir}/tomoe.tomoe-0.bus
        for _ in $(seq 1 20); do
          ${pkgs.wayland-utils}/bin/wayland-info >/dev/null 2>&1 && break
          sleep 0.5
        done
      fi

      setsid ${lib.getExe pkgs.ungoogled-chromium} \
        --user-data-dir="$profile" \
        --remote-debugging-port="$port" \
        --class=${appId} \
        --no-first-run \
        --no-default-browser-check \
        "$@" </dev/null >"$log" 2>&1 9>&- &
    fi

    for _ in $(seq 1 240); do
      devtools && exit 0
      if ! running; then
        devtools && exit 0
        echo "cubot-chromium: the browser exited before DevTools answered; see $log" >&2
        tail -n 20 "$log" >&2 || true
        exit 1
      fi
      sleep 0.25
    done
    echo "cubot-chromium: DevTools on 127.0.0.1:$port did not answer; see $log" >&2
    exit 1
  '';

  launcher = pkgs.writeShellScriptBin "cubot-chromium" ''
    set -eu
    PATH=${lib.makeBinPath [pkgs.curl]}:$PATH
    port=${toString devtoolsPort}
    profile=${profile}

    [ "$#" -gt 0 ] || set -- ${url} https://www.notion.so/

    if curl -fsS -m 1 "http://127.0.0.1:$port/json/version" >/dev/null 2>&1; then
      exec ${lib.getExe pkgs.ungoogled-chromium} --user-data-dir="$profile" --class=${appId} "$@"
    fi
    exec ${lib.getExe ensure} "$@"
  '';

  broker =
    pkgs.writers.writePython3Bin "cubot-chromium-broker" {}
    (builtins.replaceStrings ["BAOBOT_" "baobot-"] ["CUBOT_" "cubot-"] (builtins.readFile ./baobot-chromium-broker.py));
in {
  imports = [./_tomoe-special.nix];

  environment.systemPackages = [launcher];

  finix.persistence.homeServices = ["cubot-chromium"];

  user = {
    persist.directories = [".local/state/cubot-desktop"];

    dev.ompBoxHostCdp.CU-Bot.ports = [port devtoolsPort];

    ui.tomoe.extraConfig = ''
      (push '("c" :cubot :park nil) +special-bindings+)
      (define-extension "cubot-chromium" (:reads ()) (snapshot state event)
        (declare (ignore snapshot event))
        (values state
                (list (window-rule :cubot-chromium :app-id "${appId}" :properties '((:special . "cubot"))))
                nil))
    '';

    files.".local/state/omp-bot/bots/CU-Bot/config.yml" = {
      generator = lib.generators.toYAML {};
      value.browser.cdpUrl = "http://10.0.2.2:${toString port}";
    };
  };

  finit.services.cubot-chromium = {
    description = "CU-Bot's work Chromium, started when the box connects (${userName})";
    user = userName;
    group = "users";
    environment = {
      HOME = home;
      XDG_RUNTIME_DIR = runtimeDir;
      CUBOT_CHROMIUM_PORT = toString port;
      CUBOT_CHROMIUM_DEVTOOLS_PORT = toString devtoolsPort;
      CUBOT_CHROMIUM_ENSURE = lib.getExe ensure;
    };
    command = "${broker}/bin/cubot-chromium-broker";
    respawn = true;
    restart-sec = 5;
    reload-signal = "none";
    log = true;
  };
}
