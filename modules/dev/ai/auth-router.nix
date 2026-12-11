{
  config,
  inputPackages,
  ...
}: let
  authRouter = inputPackages.auth-router.default;
  user = config.user.name;
  home = config.users.users.${user}.home;
  inherit (config.user) runtimeDir;
  socket = "${runtimeDir}/auth-router.sock";
  restrictedSocket = "${runtimeDir}/auth-router-restricted.sock";
  caps = "antigravity-acp:20:80";
in {
  user.persist.directories = [".local/state/crest-auth" ".local/state/atop"];
  finix.persistence.homeServices = ["auth-router"];
  environment = {
    variables.AUTH_ROUTER_SOCKET = socket;
    variables.AUTH_ROUTER_CAPS = caps;
    systemPackages = [authRouter];
  };
  finit.services.auth-router = {
    description = "auth-router credential and routing daemon";
    inherit user;
    group = "users";
    reload-signal = "none";
    respawn = true;
    log = true;
    conditions = [config.user.runtimeDirReady];
    environment = {
      HOME = home;
      XDG_DATA_HOME = "${home}/.local/share";
      XDG_RUNTIME_DIR = runtimeDir;
      AUTH_ROUTER_STATE_DIR = "${home}/.local/state/crest-auth";
      AUTH_ROUTER_CAPS = caps;
    };
    command = "${authRouter}/bin/auth-router daemon --socket ${socket} --restricted-socket ${restrictedSocket}";
  };
}
