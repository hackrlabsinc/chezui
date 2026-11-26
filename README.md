# ChezUI

A Zig UI library for desktop applications. Its first two components are a segmented control and a toggle. The native component explorer renders the library controls in both dark and light themes.

## Run the explorer

Use Zig 0.17.0 and SDL3 development files:

```sh
zig build explore
```

If SDL3 is outside the system include or library path, pass `-Dsdl-include=/path/to/include -Dsdl-lib=/path/to/lib`. On NixOS, run `nix-shell --run chezui-explore`.

### Pinned Nix environment

With flakes enabled, run `nix run .` to launch the packaged explorer, or `nix build` to produce `result/bin/chezui-explorer`. `nix develop` opens a shell with Zig, SDL3, and the formatters. With nix-direnv and a direnv shell hook installed, run `direnv allow` once in your checkout instead.

From the repository root:

| Command | Purpose |
| --- | --- |
| `nix run .#dev` | Launch the explorer from source |
| `nix run .#build` | Build into `zig-out` |
| `nix run .#test` | Run library tests |
| `nix run .#fmt` / `.#fmt-check` | Format or check Zig and Nix files |
| `nix run .#check` | Check formatting, test, and render each component headlessly |
| `nix flake check` | Build and verify the package in the Nix sandbox |

Select a component in the sidebar to try it. Tab and Shift+Tab move focus between the catalog, the specimen, and the theme selector. Arrow keys change selections; Space or Enter activates the focused control.

## Develop

`zig build test` runs the library tests without SDL3. For a headless rendering check, run `SDL_VIDEODRIVER=dummy zig build explore -- --smoke`.

`src/root.zig` exposes the `chezui` module. Controls take their bounds, theme, and a drawing backend from the caller. SDL3 belongs to `src/explorer`, not the library. The catalog iterates the public `Component` enum; adding a component requires handling its preview in the explorer's exhaustive switches.

The four visual references are in `design/references/`. The first controls use the view selector's compact spacing, the toolbar's blue selection, and the light dashboard's pill shapes. The trace view is a reference for future dense data components.
