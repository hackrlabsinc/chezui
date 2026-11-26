{
  pkgs ? import <nixpkgs> { },
}:
pkgs.mkShell {
  packages = [
    pkgs.zig
    pkgs.sdl3
  ];
  shellHook = ''
    chezui-explore() {
      zig build explore \
        -Dsdl-include=${pkgs.sdl3.dev}/include \
        -Dsdl-lib=${pkgs.lib.getLib pkgs.sdl3}/lib "$@"
    }
  '';
}
