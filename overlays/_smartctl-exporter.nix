# for prometheus service
# smartctl_exporter 0.15.0 returns HTTP 500 on hosts with SAS drives (upstream PR #397)
_final: prev: {
  prometheus-smartctl-exporter = prev.prometheus-smartctl-exporter.overrideAttrs (old: {
    patches =
      (old.patches or [])
      # Only patch 0.15.0, so a later nixpkgs bump doesn't break the nightly build
      ++ prev.lib.optionals (old.version == "0.15.0") [
        (prev.fetchpatch {
          name = "smartctl-exporter-pr397.patch";
          url = "https://github.com/prometheus-community/smartctl_exporter/commit/93a8b0a3a915d4eeee0435549366600846c4c3ae.patch";
          includes = ["main.go"]; # skip the PR's test
          hash = "sha256-UgRCYzhTasENQik1JLgUQrTDe5+qLai6skDUXRwzkzU=";
        })
      ];
  });
}
