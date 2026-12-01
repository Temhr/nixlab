# Keeps self.lib.serviceRegistry available to the observability adapter (homepage now lives in snowbank).
{...}: {
  flake.lib.serviceRegistry = import ./_service-registry.nix;
}
