{pkgs, ...}: let
  inherit (pkgs) lib;
  version = "0.10.2";
  src = pkgs.fetchFromGitHub {
    owner = "stablyai";
    repo = "agent-slack";
    tag = "v${version}";
    hash = "sha256-0eeI3Tvb4LWDXkXvvjUQyHB8UkQ/nksFHMBkFx8ZAqI=";
  };
  bunDeps = pkgs.stdenvNoCC.mkDerivation {
    pname = "agent-slack-bun-deps";
    inherit version src;
    nativeBuildInputs = [pkgs.bun pkgs.cacert];
    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
    outputHash = "sha256-iG+iBykTJlQiGRta7fUWTTwkZm7A5bZ73kk5/Jin9AQ=";
    dontConfigure = true;
    dontFixup = true;
    buildPhase = ''
      export HOME="$TMPDIR"
      bun install --frozen-lockfile --ignore-scripts --no-progress --backend=copyfile
    '';
    installPhase = ''
      mkdir -p "$out"
      cp -r node_modules "$out/node_modules"
    '';
  };
in
  pkgs.stdenvNoCC.mkDerivation {
    pname = "agent-slack";
    inherit version src;
    patches = [./agent-slack-workflows.patch];
    nativeBuildInputs = [pkgs.bun pkgs.makeWrapper];
    doCheck = true;

    configurePhase = ''
      runHook preConfigure
      cp -r "${bunDeps}/node_modules" node_modules
      chmod -R u+w node_modules
      runHook postConfigure
    '';

    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR"
      bun build src/index.ts --outdir dist --target=bun --define "AGENT_SLACK_BUILD_VERSION='${version}'"
      runHook postBuild
    '';

    checkPhase = ''
      runHook preCheck
      export HOME="$TMPDIR"
      bun test
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/agent-slack" "$out/bin"
      cp dist/index.js "$out/lib/agent-slack/index.js"
      makeWrapper "${pkgs.bun}/bin/bun" "$out/bin/agent-slack"         --add-flags "$out/lib/agent-slack/index.js"
      runHook postInstall
    '';

    meta = {
      description = "Slack automation CLI for AI agents";
      homepage = "https://github.com/stablyai/agent-slack";
      license = lib.licenses.mit;
      mainProgram = "agent-slack";
      platforms = lib.platforms.linux;
    };
  }
