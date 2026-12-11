{pkgs, ...}: let
  agy = import ../../dev/ai/omp/_agy.nix {inherit pkgs;};
in {
  environment = {
    systemPackages = [agy];
    variables = {
      PI_AGY_PATH = "${agy}/bin/agy";
      AGY_ACCOUNT = "agy2";
    };
  };
  user.dev.omp.primaryModel = "agy/gemini-4-neon";
}
