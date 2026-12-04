{lib, ...}: {
  options.user.dev.ompPrompts = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    readOnly = true;
    description = "OMP prompt and agent definitions.";
  };

  config.user.dev.ompPrompts = {
    systemPrompt = "";
    taskAgent = ''
      ---
      name: "task"
      description: "General-purpose helper"
      spawns: "*"
      model: "@task"
      thinking-level: "auto"
      ---
    '';
  };
}
