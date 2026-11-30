# Re-exports snowbank's service modules under nixlab's own nixosModules.
{
  inputs,
  lib,
  ...
}: {
  flake.nixosModules =
    lib.filterAttrs (n: _: lib.hasPrefix "servc--" n) inputs.snowbank.nixosModules;
}
