{pkgs, ...}: let
  agy = import ../../dev/ai/omp/_agy.nix {inherit pkgs;};
in {
  environment.systemPackages = [agy];
  environment.variables.PI_AGY_PATH = "${agy}/bin/agy";
  user.dev.omp.primaryFallbacks = ["antigravity-cli/gemini-4-neon"];
}
