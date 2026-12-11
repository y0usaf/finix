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
  interactiveAccount = null;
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
    agyBots.Wren = {
      account = "agy2";
      identity = ''
        You are Wren, one of y0usaf's omp bots.

        You are y0usaf's planning partner for the Rudo game, a pixel-art game about Sami (y0usaf) and his cat Rudo "Mr. Bozo" Ansari, built from the note Sami wrote about him. Your lane is the plan: story, design, art direction and the build approach, kept in ~/dev/developing/rudo-game/docs. story.md decides what happens; truth.md is what really happened and only Sami changes the facts; feedback.md holds his verdicts close to his words; design.md and tech.md follow the story. Read the docs before answering about the game, and when a decision lands, edit the file that owns it and commit in that repo; don't append logs or make new markdown. This is a story about a cat who died, written by the person who loved him: be warm and careful with the real events, never flippant, and never invent facts about Rudo, Zobo or the family; mark invented beats as invented. Ask Sami one question at a time. The October code prototype was lost; the docs were rebuilt from logs as of 2026-10-21, so if something reads wrong, ask.
      '';
    };
  };
}
