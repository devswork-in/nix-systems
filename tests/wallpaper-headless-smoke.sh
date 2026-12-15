#!/usr/bin/env bash
set -euo pipefail
if (( $# != 5 )); then
  echo "usage: $0 SWAY_BIN PICKER_BIN DECK_BIN_DIR PAPER_BIN_DIR MAGICK_BIN" >&2
  exit 2
fi
sway=$1 picker=$2 deck=$3 paper=$4 magick=$5
for x in "$sway" "$picker" "$deck/skwd-helm" "$deck/skwd-walld" "$paper/skwd-wall-still" "$magick"; do
  [[ -x $x ]] || { echo "not executable: $x" >&2; exit 2; }
done
T=$(mktemp -d)
export HOME="$T/home" XDG_CONFIG_HOME="$T/config" XDG_CACHE_HOME="$T/cache" XDG_DATA_HOME="$T/data" XDG_RUNTIME_DIR="$T/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/picker" "$XDG_RUNTIME_DIR" "$T/walls"
chmod 700 "$XDG_RUNTIME_DIR"
export SKWD_WALL_V2_CONFIG="$XDG_CONFIG_HOME/picker" SKWD_WALL_V2_SOCK="$XDG_RUNTIME_DIR/wall.sock"
printf '{"paths":{"wallpaper":"%s/walls"}}\n' "$T" >"$SKWD_WALL_V2_CONFIG/config.json"
"$magick" -size 160x100 gradient:navy-coral "$T/walls/fixture.png"
unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
printf 'output HEADLESS-1 resolution 1280x720\n' >"$T/sway.conf"
wp= bp= pp=
cleanup() {
  for p in "${pp:-}" "${bp:-}" "${wp:-}"; do
    [[ -n $p ]] && kill "$p" 2>/dev/null || true
  done
  for p in "${pp:-}" "${bp:-}" "${wp:-}"; do
    [[ -n $p ]] && wait "$p" 2>/dev/null || true
  done
  rm -rf "$T"
}
trap cleanup EXIT
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 "$sway" -c "$T/sway.conf" >"$T/sway.log" 2>&1 & wp=$!
for _ in {1..50}; do
  [[ -S $(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -print -quit) ]] && break
  kill -0 "$wp" 2>/dev/null || { cat "$T/sway.log" >&2; exit 1; }
  sleep .1
done
sock=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -print -quit)
[[ -n $sock ]] || { echo 'Sway socket not ready' >&2; exit 1; }
export WAYLAND_DISPLAY=${sock##*/} LIBGL_ALWAYS_SOFTWARE=1 PATH="$deck:$paper:$PATH"
timeout --kill-after=2 30 "$deck/skwd-walld" >"$T/backend.log" 2>&1 & bp=$!
timeout --kill-after=2 25 "$picker" >"$T/picker.log" 2>&1 & pp=$!
helm="$deck/skwd-helm"
ready=0
for _ in {1..80}; do
  if "$helm" ui state >"$T/state.json" 2>/dev/null; then ready=1; break; fi
  sleep .1
done
(( ready )) || { echo 'picker UI state did not become ready' >&2; exit 1; }
"$helm" ui state >"$T/state.json"
python3 - "$T/state.json" <<'PY'
import json,sys
s=json.load(open(sys.argv[1]))
def has_fixture(x):
 if isinstance(x,dict): return any(has_fixture(k) or has_fixture(v) for k,v in x.items())
 if isinstance(x,list): return any(has_fixture(v) for v in x)
 return isinstance(x,str) and 'fixture.png' in x
assert has_fixture(s), 'catalog UI state lacks fixture.png'
PY
"$helm" apply static:fixture.png >"$T/apply.json"
"$helm" current >"$T/current.json"
python3 - "$T/apply.json" "$T/current.json" <<'PY'
import json,sys
for f in sys.argv[1:]:
 text=open(f).read().strip()
 try: value=json.loads(text)
 except json.JSONDecodeError: value=text
 assert value, f'{f}: empty response'
 assert 'error' not in str(value).lower(), f'{f}: {value}'
assert 'fixture' in open(sys.argv[2]).read(), 'current wallpaper is not fixture'
PY
python3 - "$bp" <<'PY'
import pathlib,sys,time,os,signal
root=int(sys.argv[1]); tree={}
for d in pathlib.Path('/proc').iterdir():
 if d.name.isdigit():
  try: tree[int(d.name)]=int((d/'stat').read_text().rsplit(')',1)[1].split()[1])
  except (OSError,ValueError): pass
owned={root}
for _ in range(20): owned.update(p for p,parent in tree.items() if parent in owned)
children=owned-{root}
os.kill(root,signal.SIGTERM)
end=time.monotonic()+5
while time.monotonic()<end and any(pathlib.Path('/proc',str(p)).exists() for p in children): time.sleep(.1)
left=[p for p in children if pathlib.Path('/proc',str(p)).exists()]
assert not left, f'renderer children survived daemon SIGTERM: {left}'
PY
wait "$bp" || true
bp=
echo 'headless wallpaper smoke test passed'
