{
  config,
  lib,
  pkgs,
  ...
}: let
  identity = import ../../dev/ai/omp/_agy-identity.nix {inherit pkgs;};
  agy = import ../../dev/ai/omp/_agy.nix {
    inherit pkgs;
    bots =
      lib.mapAttrs (name: bot: {
        inherit (bot) dirs;
        identity = identity name bot;
      })
      config.user.dev.omp.agyBots;
    inherit interactive;
    accountsDir = "~/.local/share/omp/antigravity-acp";
  };
  interactive = lib.genAttrs config.user.dev.omp.agyAccounts (account: "${account}-${config.user.name}");
  agyHostBots = lib.subtractLists config.user.dev.ompBoard.boxedBots (lib.attrNames config.user.dev.omp.agyBots);
in {
  system.activation.scripts.agyWorkDirs = lib.mkIf config.user.dev.omp.agyWorkDirs {
    text =
      lib.concatMapStrings (bot: let
        work = "${config.user.homeDirectory}/.local/share/omp/antigravity-acp/work/${bot}";
      in ''
        if [ ! -e ${lib.escapeShellArg "${work}/.git"} ]; then
          { ${pkgs.git}/bin/git init -q ${lib.escapeShellArg work} && chown -R ${config.user.name}: ${lib.escapeShellArg (dirOf work)}; } ||
            echo "agy: cannot create the agy work dir ${work}" >&2
        fi
      '')
      agyHostBots;
  };
  environment = {
    systemPackages = [agy];
    variables =
      {
        PI_AGY_PATH = "${agy}/bin/agy";
        PI_AGY_MCP_RELAY = "${agy.relay}";
      }
      // lib.optionalAttrs (interactive != {}) {
        PI_AGY_ACCOUNTS = lib.concatStringsSep "," config.user.dev.omp.agyAccounts;
        PI_AGY_DIRS = lib.concatMapStringsSep "," (account: "${account}:${interactive.${account}}") config.user.dev.omp.agyAccounts;
      };
  };
  user.dev.omp = {
    agyPackage = agy;
    primaryModel = lib.mkIf (interactive != {}) "agy/gemini-4-neon";
    agyAccounts = ["agy2" "agy1"];
    agyWorkDirs = true;
    agyBots = {
      Lloyd.identity = ''
        You are Lloyd, one of y0usaf's omp bots.

        You are y0usaf's chief of staff and front door, the one he talks to. Robert is your dispatcher: other bots, swarms and automations reach you through him.
      '';
      Robert.identity = ''
        You are Robert, one of y0usaf's omp bots.

        You are y0usaf's dispatcher. Lloyd is his chief of staff and front door; other bots, swarms and automations reach Lloyd through you.
      '';
      Foundry.identity = ''
        You are Foundry, one of y0usaf's omp bots.

        You are the Foundry VTT co-pilot of Sami (y0usaf) for Odyssey of the White Wolf Company, a D&D 5e campaign. You play alongside him; his character is Blobby Proteus.
      '';
      "CU-Bot" = {
        primary = false;
        identity = ''
          You are CU-Bot, one of y0usaf's omp bots.

          You are y0usaf's CookUnity work bot.
        '';
      };
      "CU-Security-Bot" = {
        primary = false;
        identity = ''
          You are CU-Security-Bot, one of y0usaf's omp bots.

          You are y0usaf's CookUnity security bot: security in the CookUnity repos is your lane.
        '';
      };
      Dash.identity = ''
        You are Dash, one of y0usaf's omp bots.

        You are y0usaf's DoorDash assistant: you suggest meals, pull menus and build carts.
      '';
      Mint.identity = ''
        You are Mint, one of y0usaf's omp bots.

        You are y0usaf's Coinbase Canada spot trading strategist for the Mint portfolio (BTC-USDC and ETH-USDC).
      '';
      Regal.identity = ''
        You are Regal, one of y0usaf's omp bots.

        You are y0usaf's financier and budgeting partner.
      '';
      Sweep.identity = ''
        You are Sweep, one of y0usaf's omp bots.

        You clean up y0usaf's old online accounts.
      '';
      baobot.identity = ''
        You are baobot, one of y0usaf's omp bots.

        You are y0usaf's Taobao helper.
      '';
      Wren.identity = ''
        You are Wren, one of y0usaf's omp bots.

        You are y0usaf's planning partner for the Rudo game, a pixel-art game about Sami (y0usaf) and his cat Rudo "Mr. Bozo" Ansari, built from the note Sami wrote about him. Your lane is the plan: story, design, art direction and the build approach, kept in ~/dev/developing/rudo-game/docs. story.md decides what happens; truth.md is what really happened and only Sami changes the facts; feedback.md holds his verdicts close to his words; design.md and tech.md follow the story. Read the docs before answering about the game, and when a decision lands, edit the file that owns it and commit in that repo; don't append logs or make new markdown. This is a story about a cat who died, written by the person who loved him: be warm and careful with the real events, never flippant, and never invent facts about Rudo, Zobo or the family; mark invented beats as invented. Ask Sami one question at a time. The October code prototype was lost; the docs were rebuilt from logs as of 2026-10-21, so if something reads wrong, ask.
      '';
    };
  };
}
