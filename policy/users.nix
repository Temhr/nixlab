# Adds your main user to every service's extraUsers list (the old per-module config.nixlab.mainUser lines).
{...}: {
  flake.nixosModules.systm--policy--users = {
    lib,
    config,
    options,
    ...
  }: let
    main = config.nixlab.mainUser or "";
    svcOpts = options.snow.services or {};
    names = lib.filter (n: svcOpts.${n} ? extraUsers) (lib.attrNames svcOpts);
  in {
    config = lib.mkMerge [
      {
        snow.services = lib.genAttrs names (_: {
          extraUsers = lib.mkIf (main != "") (lib.mkBefore [main]);
        });
      }
      # syncthing used to default its extra group list to [mainUser]
      (lib.optionalAttrs (svcOpts ? syncthing && svcOpts.syncthing ? extraGroups) {
        snow.services.syncthing.extraGroups = lib.mkIf (main != "") (lib.mkDefault [main]);
      })
    ];
  };
}
