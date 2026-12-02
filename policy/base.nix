# Fleet-wide values that used to sit in hosts/common/profile-base.nix (moved unchanged: same priorities).
{...}: {
  flake.nixosModules.systm--policy--base = {lib, ...}: {
    snow.services.homepage = {
      enable = true;
      listenAddress = "0.0.0.0";
      openFirewall = true;
      dataDir = "/data/homepage";
    };
    services.observability = {
      enable = true;
      openFirewall = false;
      dataDir = "/data";
      access.expose = ["grafana" "ntfy" "prometheus"];
      notifications.ntfyAuth.enable = false;
      notifications.topics.storage.matchers = ["category=~\"storage|backup\""];
      loki = {
        maintenance.enable = true;
        retention = "168h"; # the maintenance log keeps its 2 years regardless
      };
      prometheus = {
        maintenance.enable = true;
        maintenance.exporters.smartctl.enable = true;
        scrapeInterval = "60s";
        retention = "7d";
        retentionSize = "4GB";
      };
    };
  };
}
