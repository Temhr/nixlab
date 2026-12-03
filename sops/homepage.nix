{self, ...}: {
  flake.nixosModules.nsops--homepage = self.lib.mkNsops {
    service = "homepage";
    module = "servc--homepage";
    file = ./homepage.yaml;
    secret = "HOMEPAGE_ENV";
    target = "environmentFile";
    restartUnits = ["homepage.service"];
    description = ''
        Path to the sops-encrypted homepage secrets file.
        The decrypted content must be KEY=value env file lines.
        Defaults to homepage.yaml co-located with this module.
    '';
  };
}
