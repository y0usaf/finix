{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.users.users.${config.user.name}) home;
  agyCleanup = pkgs.writers.writePython3Bin "agy-cleanup" {} (builtins.readFile ./agy-cleanup.py);
in {
  user.persist.directories = [".local/state/agy-cleanup"];
  environment.systemPackages = [agyCleanup];
  providers.scheduler.tasks.agy-cleanup = {
    interval = "daily";
    user = config.user.name;
    command = "${lib.getExe agyCleanup} --root ${home}/.local/share/omp/antigravity-cli --log ${home}/.local/state/agy-cleanup/agy-cleanup.log";
  };
}
