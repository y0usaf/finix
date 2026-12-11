{pkgs}: let
  inherit (pkgs) lib;
  version = "1.5.27";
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
  guarded = binary:
    pkgs.runCommand "agy-${version}" {
      passthru = {inherit unwrapped guarded;};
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
      substitute ${./agy/guard.py} $out/bin/agy \
        --subst-var-by python ${pkgs.python3}/bin/python3 \
        --subst-var-by real ${binary} \
        --subst-var-by sha256 "$(sha256sum ${binary} | cut -d' ' -f1)"
      chmod +x $out/bin/agy
    '';
in
  guarded "${unwrapped}/libexec/agy/antigravity"
