# Values derived from your fleet data (host addresses) that service modules used to read directly.
{...}: {
  flake.nixosModules.systm--policy--hostdata = {
    lib,
    options,
    allHosts,
    hostMeta,
    ...
  }: let
    has = n: lib.hasAttrByPath ["snow" "services" n] options;
    hosts = lib.mapAttrs (_: h: {address = h.address;}) allHosts;
  in {
    config = lib.mkMerge [
      (lib.optionalAttrs (has "bookstack") {
        snow.services.bookstack.appURL = lib.mkDefault "http://${hostMeta.address}:6875";
      })
      (lib.optionalAttrs (has "glance") {snow.services.glance.hosts = hosts;})
      (lib.optionalAttrs (has "homepage") {
        snow.services.homepage.hosts = hosts;
        snow.services.homepage.selfAddress = hostMeta.address;
      })
    ];
  };
}
