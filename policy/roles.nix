# Role-specific values (used to sit in hosts/common/profile-desktop.nix and profile-nas.nix).
{...}: {
  flake.nixosModules.systm--policy--desktop = {hostMeta ? {}, ...}: {
    snow.services.prometheus.maintenance.expectedMounts = ["/data"];
    services.observability.access.interfaces = [hostMeta.ethIface hostMeta.wifiIface];
  };
  flake.nixosModules.systm--policy--nas = {hostMeta ? {}, ...}: {
    snow.services.prometheus.maintenance.expectedMounts = ["/mirror"];
    services.observability.access.interfaces = [hostMeta.ethIface];
  };
}
