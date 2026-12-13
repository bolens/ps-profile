# cspell:ignore pkgs fetchzip cachix overmind findutils gnugrep gnused diffutils gnumake zizmor gnutar stdenv
{ pkgs, config, lib, ... }:
let
  pnpm = pkgs.writeShellScriptBin "pnpm" ''
    exec ${pkgs.corepack}/bin/corepack pnpm "$@"
  '';
  pester = pkgs.fetchzip {
    url = "https://www.powershellgallery.com/api/v2/package/Pester/5.7.1";
    extension = "zip";
    stripRoot = false;
    hash = "sha256-IZIzFFLVStnb/zy/Mo06bqw/1cejN2BFHWgOEUDRZY8=";
  };
  analyzer = pkgs.fetchzip {
    url = "https://www.powershellgallery.com/api/v2/package/PSScriptAnalyzer/1.25.0";
    extension = "zip";
    stripRoot = false;
    hash = "sha256-OEyOGPyFatNo68Jlx1G8UOKQu83UScZMRQ3TlzKxjl0=";
  };
  modules = pkgs.runCommand "profile-development-modules" { } ''
    mkdir -p "$out/Pester" "$out/PSScriptAnalyzer"
    ln -s ${pester} "$out/Pester/5.7.1"
    ln -s ${analyzer} "$out/PSScriptAnalyzer/1.25.0"
  '';
  developmentHome = pkgs.runCommand "development-home" { } ''
    mkdir -p "$out/env"
  '';
in
{
  name = "ps-profile";
  cachix.enable = false;
  process.manager.implementation = "overmind";
  packages = with pkgs; [
    bashInteractive coreutils findutils gawk git gnugrep gnused diffutils
    powershell python3 nodejs_26 pnpm gnumake shellcheck ruff actionlint zizmor
    curl cacert gnutar gzip unzip
  ];
  env = {
    PS_PROFILE_DEVELOPMENT_MODULES = "${modules}";
    PSModulePath = "${modules}";
    SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    LANG = if pkgs.stdenv.hostPlatform.isLinux then "C.UTF-8" else "en_US.UTF-8";
    LC_ALL = config.env.LANG;
  } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
    LOCALE_ARCHIVE = "${pkgs.glibcLocales}/lib/locale/locale-archive";
  };
  scripts.repo-check.exec = "bash scripts/check-development.sh";
  enterTest = "repo-check";
  containers.shell = {
    name = "localhost/ps-profile-dev";
    version = "latest";
    copyToRoot = [ ];
    layers = lib.mkAfter [{
      copyToRoot = [ developmentHome ];
      perms = [{ path = developmentHome; regex = "/env"; mode = "1777"; }];
    }];
    entrypoint = [ (pkgs.writeShellScript "development-entrypoint" ''
      export PATH="${lib.makeBinPath config.packages}:$PATH"
      exec "$@"
    '') ];
    startupCommand = "bash";
  };
}
