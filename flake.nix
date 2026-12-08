{
  description = "A central store of `usage` specs of command line programs";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      # Let `usage-spec` take a short package name, for example `just`.
      legacyPackages = forAllSystems (pkgs: pkgs);

      packages = forAllSystems (pkgs: {
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.usage-spec;
        usage-spec = pkgs.writeShellApplication {
          name = "usage-spec";
          runtimeInputs = with pkgs; [
            coreutils
            gawk
            gitMinimal
            gnutar
            gzip
            nix
            usage
          ];
          text = builtins.readFile ./scripts/usage-spec.sh;
        };
        catalog = pkgs.writeShellApplication {
          name = "catalog";
          runtimeInputs = with pkgs; [
            coreutils
            gnused
            jq
            usage
          ];
          text = builtins.readFile ./scripts/catalog.sh;
        };
        site = pkgs.runCommand "usage-store-site" { } ''
          mkdir -p $out/specs
          cp ${./specs}/*.usage.kdl $out/specs/
          ${
            pkgs.lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.catalog
          } ${./specs} > $out/catalog.json
          cp ${./catalog.schema.json} $out/catalog.schema.json
          # GitHub Pages does not list directories, so each directory gets an index.
          for dir in $out $out/specs; do
            {
              echo '<!doctype html><meta charset="utf-8"><title>usage store</title>'
              echo "<h1>usage store: ''${dir#$out}/</h1><ul>"
              for path in "$dir"/*; do
                file=$(basename "$path")
                [ "$file" = index.html ] && continue
                [ -d "$path" ] && file="$file/"
                echo "<li><a href=\"$file\">$file</a></li>"
              done
              echo '</ul><p><a href="https://github.com/KiaraGrouwstra/usage-store">Source</a></p>'
            } > "$dir/index.html"
          done
        '';
      });

      checks = forAllSystems (
        pkgs:
        let
          inherit (pkgs.stdenv.hostPlatform) system;
        in
        {
          specs =
            pkgs.runCommand "specs"
              {
                nativeBuildInputs = [ pkgs.usage ];
              }
              ''
                status=0
                for spec in ${./specs}/*.usage.kdl; do
                  name=$(basename "$spec")
                  case $name in
                    *[!a-z0-9.-]*) echo "$name: use lowercase letters, digits, '.' and '-'"; status=1 ;;
                  esac
                  head -1 "$spec" | grep -q '^// ' || { echo "$name: start with a comment that tells the source"; status=1; }
                  usage lint "$spec" || status=1
                  usage generate json --file "$spec" >/dev/null || status=1
                done
                [ $status = 0 ] && touch $out
              '';
          catalog =
            pkgs.runCommand "catalog"
              {
                nativeBuildInputs = [
                  pkgs.diffutils
                  pkgs.jq
                ];
              }
              ''
                jq --sort-keys . ${./catalog.json} > committed
                jq --sort-keys . ${self.packages.${system}.site}/catalog.json > generated
                diff -u committed generated || { echo "Run: nix run .#catalog > catalog.json"; exit 1; }
                touch $out
              '';
          format =
            pkgs.runCommand "format"
              {
                nativeBuildInputs = [
                  pkgs.nixfmt
                  pkgs.shellcheck
                ];
              }
              ''
                nixfmt --check ${./flake.nix}
                shellcheck --shell=bash ${./scripts}/*.sh
                touch $out
              '';
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = [
            pkgs.usage
            pkgs.jq
            pkgs.nixfmt
            pkgs.shellcheck
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
