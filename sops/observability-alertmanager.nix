{self, ...}: {
  flake.nixosModules.nsops--observability-alertmanager = ({
    config,
    lib,
    ...
  }: let
    cfg = config.snow.services.alertmanager;
  in {
    imports = [];
    options.snow.services.alertmanager.secretsFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        Path to the sops-encrypted alertmanager secrets file.
        Required when the service is enabled; supplied by the consumer (the encrypted file is not part of this repository).
        Override per-host if needed.

        The decrypted file is rendered as KEY=VALUE pairs and injected
        into the Alertmanager process environment at startup. Reference
        the keys as $KEY inside receiver configs to keep secrets out of
        the Nix store.

        Example file contents (before sops encryption):
          SLACK_WEBHOOK_URL=https://hooks.slack.com/services/T.../B.../xxx
          SLACK_WEBHOOK_URL_CRITICAL=https://hooks.slack.com/services/T.../B.../yyy
          PAGERDUTY_ROUTING_KEY=abc123
          SMTP_PASSWORD=hunter2
          NTFY_ALERTMANAGER_PASSWORD=supersecret
          NTFY_READER_PASSWORD=supersecret
      '';
    };

    config = lib.mkIf cfg.enable {
      sops.secrets.ALERTMANAGER_ENV = {
        sopsFile = cfg.secretsFile;
        # The upstream NixOS alertmanager module uses DynamicUser, so there is
        # no persistent system user to own the file. We leave owner as root and
        # rely on EnvironmentFiles= being read by systemd (as root) before the
        # process drops privileges — the same approach used by other DynamicUser
        # services in nixpkgs.
        format = "dotenv";
        restartUnits =
          ["alertmanager.service"]
          ++ lib.optional (config.snow.services.ntfy.auth.enable or false) "ntfy-provision.service";
      };

      # Wire the decrypted file path into the service module option so the
      # EnvironmentFiles= directive picks it up automatically.
      snow.services.alertmanager.environmentFile =
        config.sops.secrets.ALERTMANAGER_ENV.path;
    };
  });
}
