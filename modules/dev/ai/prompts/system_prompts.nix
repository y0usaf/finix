{
  config,
  lib,
  ...
}: let
  body = lib.optionalString (config.user.dev.prompts.shared != "") "${config.user.dev.prompts.shared}\n";
in {
  user.files = {
    ".config/phi/APPEND_SYSTEM.md".text = body;
    ".pi/agent/APPEND_SYSTEM.md".text = body;
  };
}
