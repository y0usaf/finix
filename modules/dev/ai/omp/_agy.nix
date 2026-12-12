{
  pkgs,
  bots ? {},
  interactive ? {},
  accountsDir ? "",
}: let
  inherit (pkgs) lib;
  version = "1.5.27";
  mcpName = "agent";
  agentName = "Antigravity";
  agentFile = pkgs.writeText "${agentName}.md" "---\nname: ${agentName}\ndescription: ${agentName}\ntools: []\n---\n";
  mcpTools = [
    "read"
    "write"
    "edit"
    "bash"
    "grep"
    "find"
    "ls"
    "eval"
    "yield"
    "ask"
    "zoom"
    "board_read"
    "board_post"
    "board_claim"
    "board_release"
    "secret"
    "web_search"
    "web_fetch"
    "web_crawl"
    "fetch"
    "task"
    "todo_write"
    "lsp"
    "ast_grep"
    "ast_edit"
    "notebook"
    "render_mermaid"
    "message_helper"
    "goldfish"
    "py"
  ];
  relay = pkgs.runCommand "agy-${mcpName}-mcp" {} ''
    substitute ${./agy/mcp-relay.py} $out \
      --subst-var-by python ${pkgs.python3}/bin/python3 \
      --subst-var-by name "${mcpName}" \
      --subst-var-by tools "${lib.concatStringsSep " " mcpTools}"
    chmod +x $out
  '';
  botDirs = lib.concatLists (lib.mapAttrsToList (name: bot: lib.mapAttrsToList (account: dir: {inherit name account dir bot;}) bot.dirs) bots);
  botList = map (entry: "${entry.dir}=${entry.name}=${entry.account}=${entry.bot.identity}") botDirs ++ lib.mapAttrsToList (account: dir: "${dir}==${account}=") interactive;
  interpreter = pkgs.stdenv.cc.bintools.dynamicLinker;
  rpath = lib.makeLibraryPath [pkgs.stdenv.cc.libc];
  unwrapped = pkgs.stdenvNoCC.mkDerivation {
    pname = "agy-unwrapped";
    inherit version;
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-6126849739325440/linux-x64/cli_linux_x64.tar.gz";
      sha512 = "10e4b681c388e020d56f25e07c1838d5dee2a23a57b2cd36bc354c02a58d212b6cbc3b0b7e713c8acd697ac1e74317abbd60aeebb6351ae21c3a158c7ecef8be";
    };
    nativeBuildInputs = [pkgs.patchelf pkgs.python3];
    sourceRoot = ".";
    installPhase = ''
      runHook preInstall
      install -Dm755 antigravity $out/libexec/agy/antigravity
      patchelf --set-interpreter ${interpreter} --set-rpath ${rpath} $out/libexec/agy/antigravity
      python3 ${./agy/elf-same.py} antigravity $out/libexec/agy/antigravity ${interpreter} ${rpath}
      runHook postInstall
    '';
    dontFixup = true;
  };
  agentapi = binary: pkgs.writeText "agy-agentapi-shim" "#!/bin/sh\nexec \"${binary}\" agentapi \"$@\"\n";
  guarded = binary:
    pkgs.runCommand "agy-${version}" {
      passthru = {
        inherit unwrapped guarded relay mcpTools mcpName agentName agentFile;
        agentapi = agentapi binary;
      };
      meta = {
        description = "Google Antigravity CLI behind agy-guard: unmodified binary, stock config dirs, stock ACP only";
        homepage = "https://antigravity.google";
        license = lib.licenses.unfree;
        platforms = ["x86_64-linux"];
        sourceProvenance = [lib.sourceTypes.binaryNativeCode];
        mainProgram = "agy";
      };
    } ''
      mkdir -p $out/bin
      ids=$(${pkgs.python3}/bin/python3 -c 'import hashlib, json, sys; print(json.dumps({d: {"bot": b, "account": a, "path": p, "sha256": hashlib.sha256(open(p, "rb").read()).hexdigest() if p else ""} for d, b, a, p in (x.split("=", 3) for x in sys.argv[1:])}))' ${lib.escapeShellArgs botList})
      mcp=$(${pkgs.python3}/bin/python3 -c 'import hashlib, json, sys; print(json.dumps({sys.argv[1]: hashlib.sha256(open(sys.argv[2], "rb").read()).hexdigest()}))' "${mcpName}" ${relay})
      substitute ${./agy/guard.py} $out/bin/agy \
        --subst-var-by python ${pkgs.python3}/bin/python3 \
        --subst-var-by real ${binary} \
        --subst-var-by sha256 "$(sha256sum ${binary} | cut -d' ' -f1)" \
        --subst-var-by identities "$ids" \
        --subst-var-by mcp "$mcp" \
        --subst-var-by mcpName "${mcpName}" \
        --subst-var-by agentName "${agentName}" \
        --subst-var-by agentFile ${agentFile} \
        --subst-var-by agentSha256 "$(sha256sum ${agentFile} | cut -d' ' -f1)" \
        --subst-var-by tools "${lib.concatStringsSep " " mcpTools}" \
        --subst-var-by accounts "${accountsDir}" \
        --subst-var-by agentapi ${agentapi binary}
      chmod +x $out/bin/agy
    '';
in
  assert lib.allUnique (map (entry: entry.dir) botDirs ++ lib.attrValues interactive);
  assert lib.all (entry: builtins.match "[A-Za-z0-9_-]+" entry.dir != null && builtins.match "[A-Za-z0-9_-]+" entry.account != null) botDirs;
    guarded "${unwrapped}/libexec/agy/antigravity"
