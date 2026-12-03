{self, ...}: {
  flake.nixosModules.nsops--wiki-js = self.lib.mkNsops {
    service = "wiki-js";
    module = "servc--wiki-js";
    file = ./wiki-js.yaml;
    secret = "WIKIJS_SECRET";
    target = "appSecretFile";
    restartUnits = ["wiki-js.service"];
    description = ''
        Path to the sops-encrypted wiki-js secrets file.
        Defaults to wiki-js.yaml co-located with this module.
        Override per-host if needed.
    '';
  };
}
