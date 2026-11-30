# Fleet-wide default ports (replaces modules/ports.nix). A host file can still override with a plain assignment.
{...}: {
  flake.nixosModules.systm--policy--ports = {
    lib,
    options,
    ...
  }: let
    has = n: lib.hasAttrByPath ["snow" "services" n] options;
    d = lib.mkDefault;
  in {
    config = lib.mkMerge [
      (lib.optionalAttrs (has "node-red") {snow.services.node-red.port = d 1880;})
      (lib.optionalAttrs (has "homepage") {snow.services.homepage.port = d 3000;})
      (lib.optionalAttrs (has "wiki-js") {snow.services.wiki-js.port = d 3001;})
      (lib.optionalAttrs (has "zola") {snow.services.zola.port = d 3003;})
      (lib.optionalAttrs (has "glance") {snow.services.glance.port = d 3004;})
      (lib.optionalAttrs (has "ollama") {
        snow.services.ollama.webuiPort = d 3007;
        snow.services.ollama.ollamaPort = d 11434;
      })
      (lib.optionalAttrs (has "bookstack") {snow.services.bookstack.port = d 6875;})
      (lib.optionalAttrs (has "home-assistant") {snow.services.home-assistant.port = d 8123;})
      (lib.optionalAttrs (has "comfyui") {snow.services.comfyui.port = d 8188;})
      (lib.optionalAttrs (has "syncthing") {snow.services.syncthing.guiPort = d 8384;})
      (lib.optionalAttrs (has "hermes") {snow.services.hermes.dashboard.port = d 9119;})
    ];
  };
}
