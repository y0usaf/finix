{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.user.dev.omp.agyTask;
  home = config.users.users.${config.user.name}.home;
in {
  options.user.dev.omp.agyTask = {
    enable = lib.mkEnableOption "the agy_task omp tool, which hands a whole task to Google's unmodified Antigravity agent (`agy acp`) and returns its answer";
    account = lib.mkOption {
      type = lib.types.str;
      example = "you@gmail.com";
      description = "The one Google account agy_task runs on; it is never rotated, and quota (429) or restriction (403) ends the task with no retry.";
    };
    geminiDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/you/.local/share/omp/antigravity-cli/gemini/<sha256 of email:you@gmail.com>";
      description = "agy's `--gemini-dir` for the account, which must already hold that account's sign-in; null means the directory omp's antigravity-cli login keeps for it, `~/.local/share/omp/antigravity-cli/gemini/<sha256 of email:<account>>`.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = import ../../../../pkgs/agy.nix {inherit pkgs;};
      defaultText = lib.literalExpression "import ./pkgs/agy.nix {inherit pkgs;}";
      description = "The Google Antigravity CLI agy_task runs unmodified.";
    };
    model = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "gemini-4-neon";
      description = "Antigravity model id a task uses unless the call names one; null keeps the agent's own default.";
    };
    timeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1800;
      description = "Seconds a task may run unless the call sets its own timeout; it is then cancelled.";
    };
    maxConcurrency = lib.mkOption {
      type = lib.types.ints.positive;
      default = 2;
      description = "Antigravity agents running at once on the account, across every omp process; further calls wait.";
    };
    permissions = lib.mkOption {
      type = lib.types.enum ["ask" "allow" "reject"];
      default = "ask";
      description = "Answer to the agent's permission requests: `ask` shows omp's tool-approval prompt when the call has a UI and rejects without one (headless omp-bots), `allow` allows each request once, `reject` rejects each one.";
    };
    extension = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = pkgs.runCommand "omp-agy-task" {} ''
        mkdir $out
        cp ${./agy-task/extension.ts} $out/extension.ts
        cp ${pkgs.writeText "agy-task.json" (builtins.toJSON {
          binary = lib.getExe cfg.package;
          inherit (cfg) account model maxConcurrency permissions;
          geminiDir =
            if cfg.geminiDir != null
            then cfg.geminiDir
            else "${home}/.local/share/omp/antigravity-cli/gemini/${builtins.hashString "sha256" "email:${lib.toLower cfg.account}"}";
          timeoutSec = cfg.timeout;
        })} $out/config.json
      '';
      defaultText = lib.literalMD "the extension and its `config.json`";
      description = "The agy_task extension directory omp loads.";
    };
  };
}
