{pkgs}: let
  inherit (pkgs) lib;
  version = "1.5.27";
in
  pkgs.stdenvNoCC.mkDerivation {
    pname = "agy";
    inherit version;
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-6126849739325440/linux-x64/cli_linux_x64.tar.gz";
      sha512 = "10e4b681c388e020d56f25e07c1838d5dee2a23a57b2cd36bc354c02a58d212b6cbc3b0b7e713c8acd697ac1e74317abbd60aeebb6351ae21c3a158c7ecef8be";
    };
    nativeBuildInputs = [pkgs.patchelf];
    sourceRoot = ".";
    installPhase = ''
      runHook preInstall
      install -Dm755 antigravity $out/bin/agy
      patchelf --set-interpreter ${pkgs.stdenv.cc.bintools.dynamicLinker} --set-rpath ${lib.makeLibraryPath [pkgs.stdenv.cc.libc]} $out/bin/agy
      runHook postInstall
    '';
    dontFixup = true;
    meta = {
      description = "Google Antigravity CLI, the agy binary omp's antigravity-cli provider drives over ACP";
      homepage = "https://antigravity.google";
      license = lib.licenses.unfree;
      platforms = ["x86_64-linux"];
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
      mainProgram = "agy";
    };
  }
