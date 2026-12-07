{pkgs, ...}: {
  environment.systemPackages = [(import ./_agent-slack.nix {inherit pkgs;})];
  user.persist.directories = [".config/agent-slack"];
}
