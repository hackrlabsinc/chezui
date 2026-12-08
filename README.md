# ChezUI

A Zig UI library for desktop applications. The native explorer includes [all 55 components in the Coss catalog](design/coss-coverage.md) and a segmented control. Each has a dark and light specimen.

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

Text fields follow desktop conventions. Ctrl+A selects all. Shift with the arrows, Home, or End extends a selection, and adding Ctrl moves by word. Ctrl+Backspace and Ctrl+Delete erase a word. Ctrl+C, Ctrl+X, and Ctrl+V use the system clipboard. Ctrl+Z undoes one word or edit at a time; Ctrl+Shift+Z or Ctrl+Y redoes. With the mouse, drag to select, double-click for a word, triple-click for a line, and Shift+click to extend. Typing replaces the selection. Assistive technology reads selections through the AT-SPI text interface.

The explorer ships Inter under the SIL Open Font License. Set `CHEZUI_FONT=/path/to/font.ttf` to use another face, or `CHEZUI_REDUCED_MOTION=1` to skip transitions and freeze loading indicators. Library callers pass a `chezui.Theme` value to each control and own the text backend.

Linux applications can import `chezui-atspi` alongside `chezui`. Register one `Tree` for the application, add controls with stable action IDs, and call `update` when their accessible names, focus or states change. `remove` invalidates a removed subtree. Dispatch accessibility requests on the UI thread. [`tests/atspi.py`](tests/atspi.py) exercises the running explorer as a separate client. Building the Linux adapter requires `pkg-config` and the GLib, ATK, and ATK bridge development files. A desktop accessibility bus is required for assistive technology to discover the app; `NO_AT_BRIDGE=1` disables the bridge.

Capture the actual rendered frame with `nix run .#dev -- --capture preview.png 760 460` (append `light` for the light theme). `design/previews/` contains compact and portrait captures. The SDL GPU backend uses a signed-distance fragment shader for rounded edges. When the GPU backend is unavailable, the explorer uses SDL's default renderer. Rebuild the checked-in SPIR-V after shader edits with `glslc src/backends/sdl/shaders/rounded.frag -o src/backends/sdl/shaders/rounded.spv`.

For example, `nix run .#dev -- --capture command.png 1600 1280 dark Command 2 open` captures the open command palette at 2×. Width and height are output pixels; the logical layout in this example is 800 × 640. Captures settle every transition. Set `CHEZUI_CAPTURE_MS=96` to capture 96 ms into one instead; the state `next` steps the segmented control and slider after their first frame.

To check responsiveness, set `CHEZUI_TRACE_INPUT=1`. Each frame then prints how long it spent handling events, drawing, presenting, and updating accessibility, and how far it trails the newest pointer motion.

Motion follows Coss: popups fade from 98% scale in 150 ms, dialogs and sheets take 200 ms, drawers 450 ms, and toasts 500 ms, each with Coss's easing curve. Menus, selects, and comboboxes open instantly, as in Coss.

## Develop

`zig build test` runs the library tests without SDL3. For a headless rendering check, run `SDL_VIDEODRIVER=dummy zig build explore -- --smoke`.

`src/root.zig` exposes the `chezui` module. Applications that render with SDL3 also import `chezui-sdl` from `src/backends/sdl/`: `Surface` opens a high-density window with the GPU shape shader and the bundled font, `Canvas` draws the controls, and `c` is the SDL3 API. Pass `-Dsdl-include`, `-Dsdl-lib`, and `-Dttf-prefix` to the dependency when SDL3 is outside the default search paths. Controls take their bounds, theme, and a drawing backend from the caller. SDL3 belongs to `src/explorer`, not the library. The catalog iterates the public `Component` enum; adding a component requires handling its preview in the explorer's exhaustive switches.

The four visual references are in `design/references/`. The first controls use the view selector's compact spacing, the toolbar's blue selection, and the light dashboard's pill shapes. The trace view is a reference for future dense data components.

## License

ChezUI is released under the [MIT License](LICENSE). The bundled Inter font is under the SIL Open Font License, and the Lucide icons under the ISC License.
