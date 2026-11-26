{
  pkgs ? import <nixpkgs> { },
}:
pkgs.mkShell {
  packages = [
    pkgs.zig
    pkgs.sdl3
    pkgs.sdl3-ttf
  ];
  shellHook = ''
    chezui-explore() {
      zig build explore \
        -Dsdl-include=${pkgs.sdl3.dev}/include \
        -Dttf-prefix=${pkgs.sdl3-ttf} \
        -Dsdl-lib=${pkgs.lib.getLib pkgs.sdl3}/lib "$@"
    }
  '';
}
