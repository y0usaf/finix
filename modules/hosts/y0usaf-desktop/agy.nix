{
  config,
  lib,
  pkgs,
  ...
}: let
  identity = import ../../dev/ai/omp/_agy-identity.nix {inherit pkgs;};
  agy = import ../../dev/ai/omp/_agy.nix {
    inherit pkgs;
    identities = lib.mapAttrs' (name: bot: lib.nameValuePair bot.account (identity name bot)) config.user.dev.omp.agyBots;
    accountsDir = "${config.user.homeDirectory}/.local/share/omp/antigravity-acp";
  };
  interactiveAccount = "agy2";
in {
  environment = {
    systemPackages = [agy];
    variables =
      {
        PI_AGY_PATH = "${agy}/bin/agy";
        AGY_MCP_RELAY = "${agy.relay}";
      }
      // lib.optionalAttrs (interactiveAccount != null) {AGY_ACCOUNT = interactiveAccount;};
  };
  user.dev.omp = {
    agyPackage = agy;
    primaryModel = lib.mkIf (interactiveAccount != null) "agy/gemini-4-neon";
  };
}
