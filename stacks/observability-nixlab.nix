{
  inputs,
  self,
  ...
}: {
  flake.nixosModules.stack--observability-nixlab = {
    config,
    lib,
    hostMeta ? {},
    ...
  }: let
    obs = inputs.snowstack.nixosModules;
    registry = self.lib.serviceRegistry {inherit config;};
    registryTcpTargets =
      lib.mapAttrsToList (_: e: "127.0.0.1:${toString e.port}")
      (lib.filterAttrs (k: _: registry.enabled.${k} or false) (registry.endpoints or {}));
    mainUsers = let u = config.nixlab.mainUser or ""; in lib.optional (u != "") u;
  in {
    imports = [obs.stack--observability self.nixosModules.nsops--observability-alertmanager self.nixosModules.nsops--observability-grafana];

    services.observability = {
      publicHost = lib.mkDefault (hostMeta.address or null);
      probes.gateway = lib.mkDefault (hostMeta.gateway or null);
      probes.tcpTargets = lib.mkDefault registryTcpTargets;
      integrations.nvidia.enable = lib.mkDefault (builtins.elem "nvidia" config.services.xserver.videoDrivers);
    };
    snow.services.prometheus.maintenance.alerts.features.zfsMembers = lib.mkDefault true;
    snow.services.grafana.timersRegex = lib.mkDefault "nixos-upgrade.timer|flake-update.timer|backup-home.timer|fleet-gitops-pull.timer|nix-gc.timer";

    snow.services.alertmanager.secretsFile = lib.mkDefault ../sops/alertmanager.env;
    snow.services.grafana.secretsFile = lib.mkDefault ../sops/grafana.yaml;

    # Plain assignment on purpose (lists merge; mkDefault would be dropped if a host set its own).
    snow.services.loki.extraUsers = mainUsers;
    snow.services.grafana.extraUsers = mainUsers;
    snow.services.alloy.extraUsers = mainUsers;
    snow.services.ntfy.extraUsers = mainUsers;
    snow.services.prometheus.extraUsers = mainUsers;
  };
}
