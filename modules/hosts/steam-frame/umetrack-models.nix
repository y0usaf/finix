{pkgs}: let
  umeframeSrc = pkgs.fetchFromGitHub {
    owner = "Minty245";
    repo = "UmeFrame";
    rev = "20489d97723d3d6640b818a7b818bf8f2045a11b";
    hash = "sha256-WhX7wBnyM0XRbU2BXEZ8nFY+bvk59ARE1EyxUM3BKF8=";
  };

  umetrackSrc = pkgs.fetchFromGitHub {
    owner = "facebookresearch";
    repo = "UmeTrack";
    rev = "e263ec0844abf73457468a050a75853444d33d69";
    hash = "sha256-6mdphNHbA70BomH2XE++kWwdmwzOuw5tJ0Klq12BhEw=";
  };

  recJson = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/facebookresearch/UmeTrack_data/355df534a1c761ac416427925485b311f22ce50e/raw_data/real/separate_hand/testing/user_19/recording_00.json";
    sha256 = "45329893f3c1fa22d99e1ceaf3ffa5c60cdbbe1179d9a2d1b7058017d23c5376";
  };

  recMp4 = pkgs.fetchurl {
    url = "https://media.githubusercontent.com/media/facebookresearch/UmeTrack_data/355df534a1c761ac416427925485b311f22ce50e/raw_data/real/separate_hand/testing/user_19/recording_00.mp4";
    sha256 = "8df9d21e1843902a6bceb1750e177bd272aaec9a9cf8968363e6cfac7dd1bc3c";
  };

  py = pkgs.python3.withPackages (ps: [
    ps.av
    ps.numpy
    ps.onnx
    ps.onnxruntime
    ps.opencv4
    ps.pillow
    ps.scipy
    ps.torch
  ]);
in
  pkgs.runCommand "umetrack-models" {
    nativeBuildInputs = [py];
  } ''
    ume="$TMPDIR/UmeTrack"
    cp -r ${umetrackSrc} "$ume"
    chmod -R u+w "$ume"
    substituteInPlace "$ume/lib/tracker/video_pose_data.py" \
      --replace-fail "{int(stream.average_rate)} fps" "{float(stream.average_rate or 0)} fps"
    mkdir -p "$ume/UmeTrack_data/raw_data/real/separate_hand/testing/user_19"
    ln -s ${recJson} "$ume/UmeTrack_data/raw_data/real/separate_hand/testing/user_19/recording_00.json"
    ln -s ${recMp4} "$ume/UmeTrack_data/raw_data/real/separate_hand/testing/user_19/recording_00.mp4"
    python3 ${umeframeSrc}/tools/umetrack/build_umetrack.py \
      --umetrack "$ume" \
      --work "$TMPDIR/work" \
      --stage "$out"
  ''
