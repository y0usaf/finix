{
  config,
  lib,
  pkgs,
  ...
}: let
  baseDir = ".local/share/omp-ablit";
  model = let
    file = "Huihui-Qwen3.8-27B-abliterated-UD-DW-Q4_K_M.gguf";
  in {
    port = 8090;
    id = "qwen3.8-27b-abliterated";
    name = "Qwen 3.8 27B Abliterated (local)";
    dir = baseDir;
    inherit file;
    url = "https://huggingface.co/huihui-ai/Huihui-Qwen3.8-27B-abliterated-GGUF/resolve/main/${file}";
    sha256 = "0c7cfe3060493485bb9a6a51195897b0c1d347a49929206adb9a52170183ea03";
    contextWindow = 131072;
    maxTokens = 16384;
    cacheType = "q4_0";
    minFreeVramMiB = 17500;
    program = "/mnt/seed/current/bin/omp-ablit";
  };
  gemma = let
    file = "gemma-4-26b-a4b-heretic-styletune-v2-head.Q4_K_M.gguf";
  in {
    port = 8090;
    id = "gemma-4-26b-a4b-heretic-styletune-v2";
    name = "Gemma 4 26B A4B Heretic StyleTune v2 (local)";
    dir = baseDir;
    inherit file;
    url = "https://huggingface.co/mradermacher/gemma-4-26b-a4b-heretic-styletune-v2-head-GGUF/resolve/9f025187e9d7f38d14d8e9d6d23696f739039089/${file}";
    sha256 = "f7fa244106a83dea988e3a66428f3c17e3a3f967b030ab05c450f605b87e713c";
    contextWindow = 65536;
    maxTokens = 16384;
    cacheType = "q8_0";
    minFreeVramMiB = 17500;
    program = "/mnt/seed/current/bin/omp-ablit-gemma";
  };
  inkling = {
    port = 8091;
    id = "inkling-2-mini-abliterated";
    name = "Inkling 2 Mini Abliterated (local)";
    dir = baseDir;
    subdir = "Inkling-2-Mini-ingine";
    contextWindow = 65536;
    maxTokens = 16384;
    program = "/mnt/seed/current/bin/omp-ablit-inkling";
    repoBase = "https://huggingface.co/satellitedown/Inkling-2-Mini-abliterated-ingine/resolve/cea73d67cd0e424c14c8b5cd276a9a2c2a5d7cbd";
    minFreeVramMiB = 10000;
    files = [
      {
        path = "chat_template.jinja";
        sha256 = "53a9035f3255945704b5857657cfb00c1165090c0641c4f782a0cbf268cc16dc";
      }
      {
        path = "config.json";
        sha256 = "8216dd43157f5474cfff88f486a1e433fef703c674f694e485a86a761c412b1e";
      }
      {
        path = "generation_config.json";
        sha256 = "a08737c07a65a8fdf69f7cf086576210e5aad4b241437090b26d7b0c4f7905f7";
      }
      {
        path = "hf_quant_config.json";
        sha256 = "7c656207d3ce37879c7be209a036b0dde43bf01f78159bff06880b868ed57143";
      }
      {
        path = "inkling-2-mini-abliterated.safetensors";
        sha256 = "45686f11454c98c9e393aac4129695d0c2b86e90327e7f61421eff470bc0dcb9";
      }
      {
        path = "model-00001-of-00001.safetensors";
        sha256 = "65e60f51aa1284d4fb022584908c315270334d991828bb774af60584523539d1";
      }
      {
        path = "model.safetensors.index.json";
        sha256 = "c1631065b7b00787993522dddc66a68b3abee869192977fb3dcb796e63bc5838";
      }
      {
        path = "mtp.safetensors";
        sha256 = "7c3b651317f01f73bcf4e1dceba66ef8b7e1a1eac6bc171e882e690a4b10a1d2";
      }
      {
        path = "processor_config.json";
        sha256 = "d7350adce18c8be4b607f261c8f0f7eabbf720bb7aaf648a43d4f8372bbacc2d";
      }
      {
        path = "special_tokens_map.json";
        sha256 = "c16f44b3594563d82743ddb0417a2be1bfe3e2000dfad2da4b8f32554593e1a0";
      }
      {
        path = "tiktoken/tokenizer.model";
        sha256 = "f170372dd655728909228220d77cf6b8104a59f38a91262a7d2c4027906ec0d8";
      }
      {
        path = "tokenizer.json";
        sha256 = "7f332727f9a3f093dd452a39cc978e6757627e5dad1b0673aa4e75174f236dd6";
      }
      {
        path = "tokenizer_config.json";
        sha256 = "bf09342d285139fd37ce10c70878af1d52cb390e9901e10248654293a80ee636";
      }
    ];
  };
  qwen4 = {
    port = 8092;
    id = "qwen4-35b-a3b";
    name = "Qwen4 35B A3B (local)";
    provider = "omp-local";
    subdir = "Qwen4-35B-A3B-ingine";
    contextWindow = 65536;
    maxTokens = 16384;
    minFreeVramMiB = 8000;
    flake = "git+file://${home}/dev/developing/qwen4-ingine?ref=perf-1000tps";
  };
  home = config.user.homeDirectory;
  dir = "${home}/${model.dir}";
  inklingUrl = "http://127.0.0.1:${toString inkling.port}";
  inkling-ingine = import ./_inkling-ingine.nix {inherit pkgs;};

  helpAt = arg: usage: ''
    case "${arg}" in
      -h | --help)
        printf '%s\n' ${lib.escapeShellArg usage}
        exit 0
        ;;
    esac
  '';
  help = helpAt "\${1:-}";

  serverTraps = ''
    server=""
    mem() {
      command -v nvidia-smi >/dev/null 2>&1 || return 0
      nvidia-smi --query-gpu=memory.used,memory.free,memory.total --format=csv,noheader,nounits | head -n1
    }
    cleanup() {
      status=$?
      trap - EXIT HUP INT TERM
      if [ -n "$server" ]; then
        kill "$server" 2>/dev/null || true
        for _ in $(seq 1 25); do
          kill -0 "$server" 2>/dev/null || break
          sleep 0.2
        done
        kill -9 "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
      fi
      exit "$status"
    }
    trap cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
  '';

  vramGate = binName: minFreeVramMiB: ''
    if command -v nvidia-smi >/dev/null 2>&1; then
      vram=$(nvidia-smi --query-gpu=memory.free,memory.total --format=csv,noheader,nounits | head -n1)
      free_mib=$(printf '%s' "$vram" | cut -d',' -f1 | tr -d ' ')
      total_mib=$(printf '%s' "$vram" | cut -d',' -f2 | tr -d ' ')
      if [ -n "$free_mib" ] && [ "$free_mib" -lt ${toString minFreeVramMiB} ]; then
        echo "${binName}: insufficient free VRAM ($free_mib / $total_mib MiB free; need >= ${toString minFreeVramMiB} MiB)" >&2
        exit 1
      fi
    fi
  '';

  awaitServer = binName: what: ''
    ready=""
    for _ in $(seq 1 600); do
      if ! kill -0 "$server" 2>/dev/null; then
        break
      fi
      if curl -fsS "$url/health" >/dev/null 2>&1; then
        ready=1
        break
      fi
      sleep 1
    done
    if [ -z "$ready" ]; then
      echo "${binName}: ${what} did not come up on $url" >&2
      exit 1
    fi
    echo "${binName}: VRAM used,free,total after load: $(mem || echo unknown) MiB (before: $before)" >&2
  '';

  ephemeralTernPrelude = ''
    if [ -n "''${TERN_PANE:-}" ] && [ -z "''${OMP_ABLIT_EPHEMERAL_TERM:-}" ] && [ -z "''${OMP_ABLIT_INLINE:-}" ] && [ -n "''${WAYLAND_DISPLAY:-}" ] && [ -t 0 ] && [ -t 1 ] && command -v tern >/dev/null 2>&1; then
      ephemeral=$(mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/omp-ablit-term.XXXXXX")
      chmod 700 "$ephemeral"
      dpid=""
      cleanup_tern() {
        status=''${1:-$?}
        trap - EXIT HUP INT TERM
        if [ -n "$dpid" ]; then
          kill "$dpid" 2>/dev/null || true
          wait "$dpid" 2>/dev/null || true
        fi
        rm -rf "$ephemeral"
        exit "$status"
      }
      trap cleanup_tern EXIT
      trap 'cleanup_tern 129' HUP
      trap 'cleanup_tern 130' INT
      trap 'cleanup_tern 143' TERM
      mkdir -p "$ephemeral/cfg" "$ephemeral/state" "$ephemeral/cache"
      if [ -f "$HOME/.config/tern/settings.json" ]; then
        jq '.scrollback_lines = 0' "$HOME/.config/tern/settings.json" > "$ephemeral/cfg/settings.json" 2>/dev/null || cp "$HOME/.config/tern/settings.json" "$ephemeral/cfg/settings.json"
      else
        printf '{"scrollback_lines":0}\n' > "$ephemeral/cfg/settings.json"
      fi
      if [ -d "$HOME/.config/tern/plugins/no-turn-usage" ]; then
        mkdir -p "$ephemeral/cfg/plugins"
        cp -rL "$HOME/.config/tern/plugins/no-turn-usage" "$ephemeral/cfg/plugins/"
      fi
      {
        printf '#!${pkgs.bash}/bin/bash\n'
        printf 'export OMP_ABLIT_EPHEMERAL_TERM=1\n'
        printf 'exec'
        for arg in "$0" "$@"; do
          printf ' %q' "$arg"
        done
        printf '\n'
      } > "$ephemeral/run.sh"
      chmod 700 "$ephemeral/run.sh"
      env -u TERN_PANE -u TERN_WINDOW_KEY -u TERN_PANE_SOCKET -u TERN_WINDOW_SOCKET -u TERN_IDENTITY \
        OMP_ABLIT_EPHEMERAL_TERM=1 \
        TERN_CONFIG_DIR="$ephemeral/cfg" \
        TERN_DAEMON_SOCKET="$ephemeral/tern.sock" \
        TERN_CRASH_REPORTS=0 \
        XDG_STATE_HOME="$ephemeral/state" \
        XDG_CACHE_HOME="$ephemeral/cache" \
        tern daemon --socket "$ephemeral/tern.sock" >/dev/null 2>&1 &
      dpid=$!
      for _ in $(seq 1 50); do
        [ -S "$ephemeral/tern.sock" ] && break
        sleep 0.1
      done
      rc=0
      env -u TERN_PANE -u TERN_WINDOW_KEY -u TERN_PANE_SOCKET -u TERN_WINDOW_SOCKET -u TERN_IDENTITY \
        OMP_ABLIT_EPHEMERAL_TERM=1 \
        TERN_CONFIG_DIR="$ephemeral/cfg" \
        TERN_DAEMON_SOCKET="$ephemeral/tern.sock" \
        TERN_CRASH_REPORTS=0 \
        XDG_STATE_HOME="$ephemeral/state" \
        XDG_CACHE_HOME="$ephemeral/cache" \
        tern -e "$ephemeral/run.sh" || rc=$?
      cleanup_tern "$rc"
    fi
  '';

  mkLlamaLauncher = {
    binName,
    spec,
  }:
    pkgs.writeShellApplication {
      name = binName;
      runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq pkgs.llama-cpp];
      text = ''
        ${help "usage: ${binName} [omp args...]\nStarts ${spec.name} with llama-server on 127.0.0.1:${toString spec.port} (fetching it once), then omp in omp-box against it."}
        ${ephemeralTernPrelude}
        dir=${dir}
        file="$dir/${spec.file}"
        url="http://127.0.0.1:${toString spec.port}"

        mkdir -p "$dir"
        if [ ! -f "$file" ]; then
          echo "${binName}: fetching ${spec.file} into $dir, once" >&2
          curl -fL --retry 5 -o "$file.part" ${lib.escapeShellArg spec.url}
          echo "${spec.sha256}  $file.part" | sha256sum -c -
          mv "$file.part" "$file"
        fi

        ${serverTraps}
        if curl -fsS "$url/health" >/dev/null 2>&1; then
          loaded=$(curl -fsS "$url/v1/models" 2>/dev/null | jq -r '.data[0].id // empty' || true)
          if [ "$loaded" != ${lib.escapeShellArg spec.id} ]; then
            echo "${binName}: $url is already serving '$loaded' (requested '${spec.id}'); stop that session first" >&2
            exit 1
          fi
          echo "${binName}: using the llama-server already running ${spec.id} on $url" >&2
        else
          ${vramGate binName spec.minFreeVramMiB}

          echo "${binName}: starting ${spec.name} on $url" >&2
          before=$(mem || true)
          llama-server \
            --model "$file" \
            --alias ${lib.escapeShellArg spec.id} \
            --host 127.0.0.1 \
            --port ${toString spec.port} \
            --ctx-size ${toString spec.contextWindow} \
            --cache-type-k ${spec.cacheType} \
            --cache-type-v ${spec.cacheType} \
            --parallel 1 \
            --flash-attn on \
            --fit on \
            --fit-target 5120 \
            --jinja \
            --no-webui \
            >/dev/null 2>&1 &
          server=$!
          ${awaitServer binName "llama-server"}
        fi

        prompt_file="${dir}/system.md"
        prompt=""
        if [ -f "$prompt_file" ]; then
          prompt=$(cat "$prompt_file")
        fi
        set -- --ablit-system-prompt "$prompt" "$@"
        XDG_STATE_HOME=${home}/.local/state OMP_BOX_PROGRAM=${spec.program} omp-box "$@"
      '';
    };

  omp-ablit-qwen = mkLlamaLauncher {
    binName = "omp-ablit-qwen";
    spec = model;
  };
  omp-ablit-gemma = mkLlamaLauncher {
    binName = "omp-ablit-gemma";
    spec = gemma;
  };
  inklingFetchLines =
    lib.concatMapStringsSep "\n" (f: ''
      fetch_file ${lib.escapeShellArg f.path} ${lib.escapeShellArg f.sha256}
    '')
    inkling.files;
  omp-ablit-inkling = pkgs.writeShellApplication {
    name = "omp-ablit-inkling";
    runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq inkling-ingine];
    text = ''
      ${help "usage: omp-ablit-inkling [omp args...]\nStarts ${inkling.name} with ingine-serve on ${inklingUrl} (fetching it once), then omp in omp-box against it."}
      ${ephemeralTernPrelude}
      model_dir=${dir}/${inkling.subdir}
      url=${inklingUrl}

      fetch_file() {
        rel=$1
        expected=$2
        dest="$model_dir/$rel"
        if [ -f "$dest" ]; then
          sz=$(stat -c %s "$dest" 2>/dev/null || echo 0)
          if [ "$sz" -gt 52428800 ] || printf '%s  %s\n' "$expected" "$dest" | sha256sum -c --status -; then
            return 0
          fi
          echo "omp-ablit-inkling: updating $rel (checksum changed)" >&2
        fi
        mkdir -p "$(dirname "$dest")"
        echo "omp-ablit-inkling: fetching $rel into $model_dir" >&2
        curl -fL --retry 5 -o "$dest.part" "${inkling.repoBase}/$rel"
        echo "$expected  $dest.part" | sha256sum -c -
        mv "$dest.part" "$dest"
      }

      ${inklingFetchLines}

      ${serverTraps}

      if curl -fsS "$url/health" >/dev/null 2>&1; then
        echo "omp-ablit-inkling: using the ingine-serve another session already runs on $url" >&2
      else
        ctx="''${INGINE_CTX:-${toString inkling.contextWindow}}"
        vision_flag=()
        base_mib=21288
        if [ "''${OMP_ABLIT_NO_VISION:-0}" = "1" ]; then
          vision_flag=(--no-vision)
          base_mib=20652
        fi
        extra_kv_mib=$(( (ctx - 65536) * 1024 / 65536 ))
        base_mib=$(( base_mib + extra_kv_mib ))
        offload_gib="''${INGINE_OFFLOAD_GIB:-}"
        if command -v nvidia-smi >/dev/null 2>&1; then
          vram=$(nvidia-smi --query-gpu=memory.free,memory.total --format=csv,noheader,nounits | head -n1)
          free_mib=$(printf '%s' "$vram" | cut -d',' -f1 | tr -d ' ')
          total_mib=$(printf '%s' "$vram" | cut -d',' -f2 | tr -d ' ')
          if [ -n "$free_mib" ] && [ "$free_mib" -lt ${toString inkling.minFreeVramMiB} ]; then
            echo "omp-ablit-inkling: insufficient free VRAM ($free_mib / $total_mib MiB free; need >= ${toString inkling.minFreeVramMiB} MiB)" >&2
            exit 1
          fi
          if [ -z "$offload_gib" ] && [ -n "$free_mib" ]; then
            headroom_mib=1400
            budget_mib=$(( free_mib - headroom_mib ))
            if [ "$budget_mib" -ge "$base_mib" ]; then
              offload_gib="0"
            else
              need_mib=$(( base_mib - budget_mib ))
              quarters=$(( (need_mib + 255) / 256 ))
              if [ "$quarters" -gt 56 ]; then
                quarters=56
              fi
              offload_gib=$(printf '%d.%02d' $(( quarters / 4 )) $(( (quarters % 4) * 25 )))
            fi
          fi
        fi
        offload_gib="''${offload_gib:-3.0}"

        echo "omp-ablit-inkling: starting ${inkling.name} on $url (ctx=$ctx, offload=''${offload_gib}GiB, vision=$([ ''${#vision_flag[@]} -eq 0 ] && echo gpu || echo off))" >&2
        before=$(mem || true)
        ingine-serve \
          --engine \
          --model-dir "$model_dir" \
          --ablation "$model_dir/inkling-2-mini-abliterated.safetensors" \
          --model-id ${inkling.id} \
          --host 127.0.0.1 \
          --port ${toString inkling.port} \
          --max-ctx "$ctx" \
          --dense-fp8 \
          --kv-fp8 \
          --offload-experts "$offload_gib" \
          --spec \
          --spec-threshold 0.8 \
          "''${vision_flag[@]}" \
          >/dev/null 2>&1 &
        server=$!
        ${awaitServer "omp-ablit-inkling" "ingine-serve"}
      fi

      prompt_file="${dir}/system.md"
      prompt=""
      if [ -f "$prompt_file" ]; then
        prompt=$(cat "$prompt_file")
      fi
      set -- --ablit-system-prompt "$prompt" "$@"
      XDG_STATE_HOME=${home}/.local/state OMP_BOX_PROGRAM=${inkling.program} omp-box "$@"
    '';
  };
  qwen4Url = "http://127.0.0.1:${toString qwen4.port}";
  omp-local-qwen4 = pkgs.writeShellApplication {
    name = "omp-local-qwen4";
    runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq];
    text = ''
      model_dir=${dir}/${qwen4.subdir}
      url=${qwen4Url}
      flake="''${QWEN4_INGINE:-${qwen4.flake}}"
      log="''${XDG_RUNTIME_DIR:-/tmp}/omp-local-qwen4.log"

      ${serverTraps}

      if curl -fsS "$url/health" >/dev/null 2>&1; then
        loaded=$(curl -fsS "$url/v1/models" 2>/dev/null | jq -r '.data[0].id // empty' || true)
        if [ "$loaded" != ${lib.escapeShellArg qwen4.id} ]; then
          echo "omp-local: $url is already serving '$loaded' (requested '${qwen4.id}'); stop that session first" >&2
          exit 1
        fi
        echo "omp-local: using the qwen4-serve already running on $url" >&2
      else
        if [ ! -f "$model_dir/meta.json" ]; then
          echo "omp-local: no packed Qwen4 checkpoint in $model_dir (qwen4-pack --dst $model_dir)" >&2
          exit 1
        fi
        engine=$(nix build --no-link --print-out-paths "$flake")
        cmd=("$engine/bin/qwen4-serve" --model-dir "$model_dir" --model-id ${lib.escapeShellArg qwen4.id} --host 127.0.0.1 --port ${toString qwen4.port} --max-ctx ${toString qwen4.contextWindow} --spec)
        echo "omp-local: qwen4 server: ''${cmd[*]}" >&2
        ${vramGate "omp-local" qwen4.minFreeVramMiB}
        echo "omp-local: starting ${qwen4.name} on $url (log: $log)" >&2
        before=$(mem || true)
        "''${cmd[@]}" >"$log" 2>&1 &
        server=$!
        ${awaitServer "omp-local" "qwen4-serve (log: $log)"}
      fi

      omp --model ${qwen4.provider}/${qwen4.id} "$@"
    '';
  };

  nvidia = config.hardware.nvidia.enable;
  ablitChoices = [
    {
      name = "inkling";
      desc = "Inkling 2 Mini Abliterated, 64K, vision, ingine-serve";
      enabled = nvidia;
      bin = "${omp-ablit-inkling}/bin/omp-ablit-inkling";
    }
    {
      name = "gemma";
      desc = "Gemma 4 26B A4B Heretic + StyleTune v2 Q4_K_M, 64K, llama-server";
      enabled = true;
      bin = "${omp-ablit-gemma}/bin/omp-ablit-gemma";
    }
    {
      name = "qwen";
      desc = "Qwen 3.8 27B Abliterated Q4_K_M, 128K, llama-server";
      enabled = true;
      bin = "${omp-ablit-qwen}/bin/omp-ablit-qwen";
    }
  ];
  localChoices =
    ablitChoices
    ++ [
      {
        name = "qwen4";
        desc = "Qwen4 35B A3B, 64K, qwen4-ingine, plain omp here";
        enabled = nvidia;
        bin = "${omp-local-qwen4}/bin/omp-local-qwen4";
      }
    ];

  mkPicker = {
    binName,
    choices,
    summary,
    prelude,
  }: let
    shown = lib.filter (c: c.enabled) choices;
    pattern = lib.concatMapStringsSep " | " (c: c.name) choices;
    default = (lib.head shown).name;
    count = toString (lib.length shown);
  in
    pkgs.writeShellApplication {
      name = binName;
      runtimeInputs = [pkgs.coreutils pkgs.jq];
      text = ''
        help_arg=''${1:-}
        case "$help_arg" in
          ${pattern}) help_arg=''${2:-} ;;
        esac
        ${helpAt "$help_arg" "usage: ${binName} [${lib.concatMapStringsSep "|" (c: c.name) choices}] [omp args...]\n${summary}; with no choice it asks on a terminal, else takes ${default}."}
        ${prelude}
        choice=""
        case "''${1:-}" in
          ${pattern})
            choice=$1
            shift
            ;;
        esac

        if [ -z "$choice" ]; then
          if [ -t 0 ] && [ -t 1 ]; then
            printf 'Select ${binName} model:\n' >&2
            ${lib.concatImapStrings (i: c: "printf '  %d) %-8s (%s)\\n' ${toString i} ${c.name} ${lib.escapeShellArg c.desc} >&2\n") shown}
            printf 'Choice [1-${count}, default 1]: ' >&2
            IFS= read -r pick || exit 1
            case "''${pick:-1}" in
              ${lib.concatImapStrings (i: c: "${toString i} | ${c.name}) choice=${c.name} ;;\n") shown}
              *)
                echo "${binName}: invalid choice '$pick'" >&2
                exit 1
                ;;
            esac
          else
            choice=${default}
          fi
        fi

        case "$choice" in
          ${lib.concatMapStrings (c:
          if c.enabled
          then "${c.name}) exec ${c.bin} \"$@\" ;;\n"
          else "${c.name}) echo \"${binName}: ${c.name} requires NVIDIA CUDA\" >&2; exit 1 ;;\n")
        choices}
        esac
      '';
    };

  omp-ablit = mkPicker {
    binName = "omp-ablit";
    choices = ablitChoices;
    summary = "Starts the chosen local model, then omp in omp-box against it";
    prelude = ephemeralTernPrelude;
  };
  omp-local = mkPicker {
    binName = "omp-local";
    choices = localChoices;
    summary = "Abliterated models run as omp-ablit-<name> (omp-box, ephemeral Tern); qwen4 starts qwen4-serve on ${qwen4Url} if needed and runs plain omp in this terminal";
    prelude = "";
  };
in {
  _module.args.ablit = model // {inherit gemma inkling qwen4;};
  user.persist.directories = [model.dir];

  user.files.".nv/nvidia-application-profiles-rc.d/50-ingine" = lib.mkIf config.hardware.nvidia.enable {
    generator = builtins.toJSON;
    value.rules = [
      {
        pattern = {
          feature = "procname";
          matches = "ingine-serve";
        };
        profile = ["0x166c5e" 0];
      }
      {
        pattern = {
          feature = "procname";
          matches = "ingine-bench";
        };
        profile = ["0x166c5e" 0];
      }
    ];
  };

  environment.systemPackages =
    [omp-ablit omp-local omp-ablit-gemma omp-ablit-qwen]
    ++ lib.optionals nvidia [inkling-ingine omp-ablit-inkling];
}
