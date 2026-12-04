{pkgs}: let
  inherit (pkgs) lib;
  version = "1.5.24";
in
  pkgs.stdenvNoCC.mkDerivation {
    pname = "agy";
    inherit version;
    src = pkgs.fetchurl {
      url = "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-5270640559783936/linux-x64/cli_linux_x64.tar.gz";
      sha512 = "00366289579d1e30e65a8b98ffff59ede938f3c2faf0b216701e2c78f0e9b71406026a93fced86aec98746e52f4c509cf7f5a2a96831d0441de1f34da1e20fe4";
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
