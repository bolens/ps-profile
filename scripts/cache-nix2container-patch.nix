# cspell:ignore Skopeo nixpkgs pkgs fetchpatch
# Populate the same fixed-output store path as the nix2container Skopeo patch.
# Vendor the pinned upstream patch so fresh builders do not depend on GitHub API quotas.
let
  lock = builtins.fromJSON (builtins.readFile ../devenv.lock);
  root = lock.nodes.${lock.root}.inputs;
  nixpkgs = lock.nodes.${root.nixpkgs};
  source = builtins.fetchTree lock.nodes.${nixpkgs.inputs.nixpkgs-src}.locked;
  pkgs = import source {};
  revision = "21b053ac62f3137de42585611953e923577d0e10";
in
pkgs.fetchpatch2 {
  name = "${revision}.patch";
  url = "file://${../vendor/container-libs/container-libs-21b053ac.patch}";
  hash = "sha256-pfwQh7FKWHY/xVAGMSvnjMOmkpMo9NG2HFZqhqZ1VN0=";
  postFetch = ''
    sed -i -e '/^index /d' -e '/^similarity index /d' -e '/^dissimilarity index /d' "$out"
  '';
}
