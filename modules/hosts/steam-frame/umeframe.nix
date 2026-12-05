{
  frameSession,
  inputPackages,
  lib,
  pkgs,
  ...
}: let
  rmlui = pkgs.fetchFromGitHub {
    owner = "mikke89";
    repo = "RmlUi";
    rev = "58c751531f4c1a1eb2dc56f409b8e8a323a0c9ad";
    hash = "sha256-/D8RBQZOwQje6MGc9sbCl+TZbK29QvIY/5IGq/a//3M=";
  };

  umeframe = pkgs.stdenv.mkDerivation {
    pname = "umeframe";
    version = "0-unstable-2026-12-05";

    src = pkgs.fetchFromGitHub {
      owner = "Minty245";
      repo = "UmeFrame";
      rev = "20489d97723d3d6640b818a7b818bf8f2045a11b";
      hash = "sha256-WhX7wBnyM0XRbU2BXEZ8nFY+bvk59ARE1EyxUM3BKF8=";
    };

    nativeBuildInputs = [
      pkgs.cmake
      pkgs.ninja
      pkgs.pkg-config
    ];

    buildInputs = [
      pkgs.freetype
      pkgs.libglvnd
      pkgs.onnxruntime
      pkgs.openvr
      pkgs.vulkan-headers
    ];

    postPatch = ''
      substituteInPlace CMakeLists.txt \
        --replace-fail 'set(VK_HEADERS_DIR "''${CMAKE_BINARY_DIR}/vulkan_headers")' \
          'set(VK_HEADERS_DIR "${pkgs.vulkan-headers}/include")' \
        --replace-fail 'BUILD_RPATH "\$ORIGIN" INSTALL_RPATH "\$ORIGIN"' \
          'BUILD_RPATH "${pkgs.openvr}/lib" INSTALL_RPATH "${pkgs.openvr}/lib"'
    '';

    cmakeFlags = [
      (lib.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
      (lib.cmakeFeature "OPENVR_INCLUDE_DIR" "${pkgs.openvr}/include/openvr")
      (lib.cmakeFeature "OPENVR_API_LIB" "${pkgs.openvr}/lib/libopenvr_api.so")
      (lib.cmakeFeature "ORT_INCLUDE" "${pkgs.onnxruntime.dev}/include")
      (lib.cmakeFeature "ORT_LIB" "${pkgs.onnxruntime}/lib/libonnxruntime.so")
      (lib.cmakeFeature "FETCHCONTENT_SOURCE_DIR_RMLUI" "${rmlui}")
      (lib.cmakeBool "FHT_BUILD_TESTS" true)
    ];

    doCheck = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 libfht_camtap.so $out/lib/libfht_camtap.so
      install -Dm755 -t $out/bin \
        fht-trackerd \
        fht_handview \
        fht_settings \
        fht_camtap_dump \
        fht_calib_show \
        fht_fakehand \
        fht_camtest
      mkdir -p $out/share
      cp -r fht $out/share/fht
      cp -r fht_settings_assets $out/share/fht_settings
      install -Dm644 -t $out/share/frame-hand-tracking/models/mediapipe \
        ../third_party/mediapipe/*.onnx \
        ../third_party/mediapipe/LICENSE
      install -Dm644 ../config/handtracking.example.conf \
        $out/share/frame-hand-tracking/config/handtracking.example.conf
      install -Dm644 ../drivers/steamvr/driver.example.txt \
        $out/share/frame-hand-tracking/config/driver.example.txt
      runHook postInstall
    '';
  };

  setupUmeFrame = pkgs.writeShellScript "umeframe-setup" ''
    set -eu
    conf="$HOME/.config/frame-hand-tracking"
    ${pkgs.coreutils}/bin/mkdir -p "$conf"
    [ -e "$conf/handtracking.conf" ] || ${pkgs.coreutils}/bin/install -m644 ${umeframe}/share/frame-hand-tracking/config/handtracking.example.conf "$conf/handtracking.conf"
    if [ ! -e "$conf/driver.txt" ]; then
      ${pkgs.gnused}/bin/sed -E 's/^hand_model_when[[:space:]]*=.*/hand_model_when = always/' \
        ${umeframe}/share/frame-hand-tracking/config/driver.example.txt > "$conf/driver.txt"
      ${pkgs.coreutils}/bin/chmod 644 "$conf/driver.txt"
    fi
    paths="$HOME/.config/openvr/openvrpaths.vrpath"
    if [ ! -e "$paths" ]; then
      ${frameSession.inFhs ''install -Dm644 /usr/share/deckard/openvrpaths.vrpath "$HOME/.config/openvr/openvrpaths.vrpath"''}
    fi
    driver="$HOME/.local/share/frame-hand-tracking/driver/fht"
    ${pkgs.jq}/bin/jq --arg d "$driver" '.external_drivers = (((.external_drivers // []) | map(select(. != $d))) + [$d])' "$paths" > "$paths.tmp"
    ${pkgs.coreutils}/bin/mv "$paths.tmp" "$paths"
  '';
in {
  environment.systemPackages = [umeframe];

  frame.session.fhsPackages = [
    (pkgs.makeDesktopItem {
      name = "umeframe";
      desktopName = "UmeFrame";
      comment = "Hand tracking settings";
      exec = "${umeframe}/bin/fht_settings";
      icon = "${umeframe}/share/fht_settings/icon.png";
      categories = ["Settings"];
    })
  ];

  user.files =
    {
      ".local/share/frame-hand-tracking/driver/fht".source = "${umeframe}/share/fht";
      ".local/share/frame-hand-tracking/bin/fht_handview".source = "${umeframe}/bin/fht_handview";
      ".local/share/frame-hand-tracking/models/mediapipe".source = "${umeframe}/share/frame-hand-tracking/models/mediapipe";
    }
    // builtins.listToAttrs (map (name: {
        name = ".local/share/frame-hand-tracking/models/umetrack/${name}";
        value.source = "${inputPackages.umetrack-models}/${name}";
      }) [
        "LICENSE"
        "umetrack_1view.onnx"
        "umetrack_1view_int8.onnx"
        "umetrack_2view.onnx"
        "umetrack_2view_int8.onnx"
        "umetrack_hand_model.json"
        "umetrack_scale.onnx"
        "umetrack_scale_int8.onnx"
      ]);

  systemd.user.services = {
    steamvr = {
      environment.LD_PRELOAD = "${umeframe}/lib/libfht_camtap.so";
      serviceConfig.ExecStartPre = lib.mkBefore ["${setupUmeFrame}"];
    };

    fht-trackerd = {
      description = "UmeFrame hand tracking daemon";
      bindsTo = ["steamvr.service"];
      after = ["steamvr.service"];
      wantedBy = ["steamvr.service"];
      serviceConfig = {
        Slice = "session.slice";
        Nice = 5;
        ExecStart = "${umeframe}/bin/fht-trackerd";
        Restart = "on-failure";
        RestartSec = 3;
      };
    };
  };
}
