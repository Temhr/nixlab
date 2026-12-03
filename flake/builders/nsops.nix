# flake/builders/nsops.nix  -- builds the repeated "nsops--<service>" secrets module.
# One secret, wired into one option of the service module. Secret names and unit names are passed in unchanged.
{lib, ...}: {
  flake.lib.mkNsops = {
    service,                 # option name under snow.services (e.g. "glance")
    module,                  # service module to import (e.g. "servc--glance")
    file,                    # co-located encrypted file, as a path literal (./glance.yaml)
    secret,                  # sops secret name (unchanged from the old file)
    target,                  # option of the service that receives the decrypted path (e.g. "secretsEnvFile")
    restartUnits,            # units restarted when the secret rotates
    ownerOption ? "user",    # service option holding the owner, or ...
    groupOption ? "group",
    owner ? null,            # ... a literal owner/group
    group ? null,
    format ? null,
    mode ? null,
    description ? "Path to the sops-encrypted secrets file.",
  }: {
    config,
    lib,
    self,
    ...
  }: let
    cfg = config.snow.services.${service};
  in {
    imports = [self.nixosModules.${module}];

    options.snow.services.${service}.secretsFile = lib.mkOption {
      type = lib.types.path;
      default = file;
      defaultText = lib.literalExpression "./${builtins.baseNameOf file}";
      inherit description;
    };

    config = lib.mkIf cfg.enable {
      sops.secrets.${secret} =
        {
          sopsFile = cfg.secretsFile;
          owner =
            if owner != null
            then owner
            else cfg.${ownerOption};
          group =
            if group != null
            then group
            else cfg.${groupOption};
          inherit restartUnits;
        }
        // lib.optionalAttrs (format != null) {inherit format;}
        // lib.optionalAttrs (mode != null) {inherit mode;};

      snow.services.${service} = lib.setAttrByPath (lib.splitString "." target) config.sops.secrets.${secret}.path;
    };
  };
}
