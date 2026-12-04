# Your values for the fleet-gitops module (replaces hosts/common/automation/-nixos-upgrade, -flake-update, -nixlab-gpull).
{...}: {
  flake.nixosModules.systm--policy--fleet = {config, lib, ...}: let
    u = config.nixlab.mainUser;
    o = lib.mkOverride 900;
  in {
    snow.services.fleet-gitops = {
      enable = o true;
      repo = o "github:Temhr/nixlab";
      user = o u;
      checkout = o "/home/${u}/nixlab";
      remoteUrl = o "git@github.com:${u}/nixlab.git";
      sshKeyFile = o "/run/secrets/ssh_key_github";
      upgrade.operation = o "boot";
      upgrade.reboot = o true;
      update.push = o true;
      pull.unitName = o "fleet-gitops-pull";
      pull.description = o "Hourly nixlab git pull (system service)";
      pull.timerDescription = o "Run git pull every hour";
    };
  };
}
