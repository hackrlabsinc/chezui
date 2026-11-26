set -eu
export SDL_VIDEODRIVER=x11
unset NO_AT_BRIDGE GTK_A11Y
zig-out/bin/chezui-explorer &
explorer=$!
trap 'kill "$explorer" 2>/dev/null || true; wait "$explorer" || true' EXIT
python tests/atspi.py
