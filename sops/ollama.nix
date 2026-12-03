{self, ...}: {
  flake.nixosModules.nsops--ollama = self.lib.mkNsops {
    service = "ollama";
    module = "servc--ollama";
    file = ./ollama.yaml;
    secret = "WEBUI_SECRET_KEY";
    target = "webuiSecretKeyFile";
    restartUnits = ["open-webui.service"];
    ownerOption = "webuiUser";
    groupOption = "webuiGroup";
    description = ''
        Path to the sops-encrypted ollama secrets file.
        Defaults to ollama.yaml co-located with this module.
        Override per-host if needed.
    '';
  };
}
