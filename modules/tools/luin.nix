{
  inputPackages,
  ...
}: let
  luinPkg = inputPackages.luin.default;
in {
  environment.systemPackages = [luinPkg inputPackages.luin.luin-pin];

  user.persist.directories = [
    "luin"
    ".config/luin"
  ];
}
