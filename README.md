# ChezUI

A Zig UI library for desktop applications. The native explorer previews the implemented controls in dark and light themes. [Coss coverage](design/coss-coverage.md) tracks the target catalog.

## Run the explorer

Use Zig 0.17.0, SDL 3.4 and SDL3_ttf development files:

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
| `nix run .#test-atspi` | Launch the explorer on an isolated X display and check focus, activation, and state changes with a separate Linux AT-SPI client |
| `nix run .#fmt` / `.#fmt-check` | Format or check Zig and Nix files |
| `nix run .#check` | Check formatting, test, and render each component headlessly |
| `nix flake check` | Build and verify the package in the Nix sandbox |

Select a component in the sidebar to try it. Tab and Shift+Tab move focus between the catalog, the specimen, and the theme selector. Arrow keys change selections; Space or Enter activates the focused control.

The explorer ships Inter under the SIL Open Font License. Set `CHEZUI_FONT=/path/to/font.ttf` to use another face. Library callers pass a `chezui.Theme` value to each control and own the text backend.

Linux applications can import `chezui-atspi` alongside `chezui`. Register one `Tree` for the application, add controls with their `AccessibleNode` values and stable action IDs, and call `update` when their focus or state changes. `remove` invalidates a removed subtree. Dispatch accessibility requests on the UI thread. The explorer verifies this path for Button, Toggle, and Toggle Group. Building the Linux adapter requires `pkg-config` and the GLib, ATK, and ATK bridge development files. A desktop accessibility bus is required for assistive technology to discover the app; `NO_AT_BRIDGE=1` explicitly disables the bridge.

Capture the actual rendered frame with `nix run .#dev -- --capture preview.png 760 460` (append `light` for the light theme). `design/previews/` contains compact and portrait captures. The SDL GPU backend uses a signed-distance fragment shader for rounded edges. When the GPU backend is unavailable, the explorer uses SDL's default renderer. Rebuild the checked-in SPIR-V after shader edits with `glslc src/explorer/shaders/rounded.frag -o src/explorer/shaders/rounded.spv`.

## Develop

`zig build test` runs the library tests without SDL3. For a headless rendering check, run `SDL_VIDEODRIVER=dummy zig build explore -- --smoke`.

`src/root.zig` exposes the `chezui` module. Controls take their bounds, theme, and a drawing backend from the caller. SDL3 belongs to `src/explorer`, not the library. The catalog iterates the public `Component` enum; adding a component requires handling its preview in the explorer's exhaustive switches.

The four visual references are in `design/references/`. The first controls use the view selector's compact spacing, the toolbar's blue selection, and the light dashboard's pill shapes. The trace view is a reference for future dense data components.
