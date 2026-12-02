{self, ...}: {
  flake.nixosModules.hosts--profl--nas = {hostMeta ? {}, ...}: {
    imports = [
      self.nixosModules.hosts--autom--backup-phone-media
    ];
    snow.services.prometheus.maintenance.expectedMounts = ["/mirror"];
    services.observability.access.interfaces = [hostMeta.ethIface];
  };
}
