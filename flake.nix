{
  description = "ChezUI Zig library and native component explorer";
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  outputs =
    { nixpkgs, ... }:
    let
      each =
        f:
        nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
          system: f nixpkgs.legacyPackages.${system}
        );
      config =
        pkgs:
        let
          inherit (pkgs)
            lib
            zig
            sdl3
            nixfmt
            ;
          flags = "-Dsdl-include=${sdl3.dev}/include -Dsdl-lib=${lib.getLib sdl3}/lib -Dttf-prefix=${pkgs.sdl3-ttf}";
          root = ''
            if [[ ! -f build.zig.zon || ! -f src/explorer/sdl.h ]]; then
              echo "Run this command from the ChezUI repository root." >&2
              exit 2
            fi
          '';
          task = name: command: {
            type = "app";
            program = lib.getExe (
              pkgs.writeShellApplication {
                inherit name;
                runtimeInputs = [
                  zig
                  nixfmt
                ];
                text = root + command;
              }
            );
          };
          verify = ''
            zig fmt --check build.zig build.zig.zon src
            nixfmt --check flake.nix shell.nix
            zig build test
            zig build test-explorer ${flags}
            SDL_VIDEODRIVER=dummy zig build explore ${flags} -- --smoke
          '';
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./build.zig
              ./build.zig.zon
              ./src
              ./flake.nix
              ./shell.nix
            ];
          };
          package = pkgs.stdenv.mkDerivation {
            pname = "chezui-explorer";
            version = "0.1.0";
            inherit src;
            nativeBuildInputs = [
              zig
              nixfmt
            ];
            configurePhase = ''export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"'';
            buildPhase = "zig build ${flags} -Doptimize=ReleaseSafe --prefix $out";
            doCheck = true;
            checkPhase = verify;
            installPhase = "test -x $out/bin/chezui-explorer";
            meta.mainProgram = "chezui-explorer";
          };
        in
        {
          packages.default = package;
          checks.explorer = package;
          formatter = nixfmt;
          apps = {
            default = {
              type = "app";
              program = lib.getExe package;
            };
            dev = task "dev" ''exec zig build explore ${flags} -- "$@"'';
            build = task "build" ''exec zig build ${flags} "$@"'';
            test = task "test" ''exec zig build test "$@"'';
            fmt = task "fmt" ''zig fmt build.zig build.zig.zon src && exec nixfmt flake.nix shell.nix "$@"'';
            fmt-check = task "fmt-check" ''zig fmt --check build.zig build.zig.zon src && exec nixfmt --check flake.nix shell.nix "$@"'';
            check = task "check" verify;
          };
          devShells.default = pkgs.mkShell {
            packages = [
              zig
              nixfmt
              sdl3
              pkgs.sdl3-ttf
              pkgs.pkg-config
            ];
            shellHook = ''export C_INCLUDE_PATH="${sdl3.dev}/include''${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"'';
          };
        };
    in
    builtins.listToAttrs (
      map
        (key: {
          name = key;
          value = each (pkgs: (config pkgs).${key});
        })
        [
          "packages"
          "checks"
          "formatter"
          "apps"
          "devShells"
        ]
    );
}
