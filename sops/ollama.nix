{...}: {
  flake.nixosModules.nsops--ollama = {
    config,
    lib,
    self,
    ...
  }: let
    cfg = config.snow.services.ollama;
  in {
    imports = [self.nixosModules.servc--ollama];
    options.snow.services.ollama.secretsFile = lib.mkOption {
      type = lib.types.path;
      default = ./ollama.yaml;
      defaultText = lib.literalExpression "./ollama.yaml";
      description = ''
        Path to the sops-encrypted ollama secrets file.
        Defaults to ollama.yaml co-located with this module.
        Override per-host if needed.
      '';
    };

    config = lib.mkIf cfg.enable {
      sops.secrets.WEBUI_SECRET_KEY = {
        sopsFile = cfg.secretsFile;
        owner = cfg.webuiUser;
        group = cfg.webuiGroup;
        restartUnits = ["open-webui.service"];
      };

      snow.services.ollama.webuiSecretKeyFile =
        config.sops.secrets.WEBUI_SECRET_KEY.path;
    };
  };
}
