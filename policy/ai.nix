# Your packages for the AI services (the P5000 builds come from overlays/_ollama-p5000.nix and _comfyui-p5000.nix).
{...}: {
  flake.nixosModules.systm--policy--ai = {
    config,
    lib,
    pkgs,
    options,
    ...
  }: let
    has = n: lib.hasAttrByPath ["snow" "services" n] options;
  in {
    config = lib.mkMerge [
      (lib.optionalAttrs (has "ollama") {
        snow.services.ollama.package = lib.mkIf (config.snow.services.ollama.enable && config.snow.services.ollama.acceleration == "cuda-p5000") (lib.mkDefault pkgs.ollama-cuda-p5000);
      })
      (lib.optionalAttrs (has "comfyui") {
        snow.services.comfyui.package = lib.mkIf config.snow.services.comfyui.enable (lib.mkDefault pkgs.comfyui);
      })
    ];
  };
}
