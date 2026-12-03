{self, ...}: {
  flake.nixosModules.nsops--syncthing = self.lib.mkNsops {
    service = "syncthing";
    module = "servc--syncthing";
    file = ./syncthing.yaml;
    secret = "syncthing-env";
    target = "secretsEnvFile";
    restartUnits = ["syncthing.service"];
    format = "binary";
    description = ''
        Path to the sops-encrypted syncthing secrets file.
        The file must be encrypted in binary format and contain a KEY=value
        env file with the following variables:
          SYNCTHING_GUI_USER=your-username
          SYNCTHING_GUI_PASSWORD_HASH=$2y$10$...your-bcrypt-hash...
          SYNCTHING_API_KEY=your-api-key

        Generate a bcrypt hash for your password

        Encrypt the file:
          sops --encrypt secrets/syncthing-env > secrets/syncthing.yaml

        Defaults to syncthing.yaml co-located with this module.
        Override per-host if needed.
    '';
  };
}
