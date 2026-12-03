{self, ...}: {
  flake.nixosModules.nsops--glance = self.lib.mkNsops {
    service = "glance";
    module = "servc--glance";
    file = ./glance.yaml;
    secret = "GLANCE_ENV";
    target = "secretsEnvFile";
    restartUnits = ["glance.service"];
    description = ''
        Path to the sops-encrypted glance secrets file.
        The decrypted content must be a KEY=value env file
        (one variable per line, no shell quoting needed for simple values).
        Defaults to glance.yaml co-located with this module.
    '';
  };
}
