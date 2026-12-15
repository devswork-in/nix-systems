#!/usr/bin/env bash
set -euo pipefail

if (( $# != 3 )); then
  echo "usage: $0 LIVEWALL_CONTROL_BIN WALLPAPER_START_BIN REAL_MPV_BIN" >&2
  exit 2
fi

livewall_ctrl=$1
wallpaper_start=$2
real_mpv=$3

for x in "$livewall_ctrl" "$wallpaper_start" "$real_mpv"; do
  [[ -x $x ]] || { echo "not executable: $x" >&2; exit 2; }
done

T=$(mktemp -d)
export HOME="$T/home"
export XDG_CONFIG_HOME="$T/config"
export XDG_RUNTIME_DIR="$T/runtime"
mkdir -p "$HOME/Wallpapers" "$XDG_CONFIG_HOME" "$XDG_RUNTIME_DIR" "$T/bin"
chmod 700 "$XDG_RUNTIME_DIR"

printf 'fake png' > "$HOME/Wallpapers/saved.png"
ln -sfn "$HOME/Wallpapers/saved.png" "$HOME/.current_wallpaper"
printf 'fake mp4' > "$T/fixture.mp4"

cat > "$T/bin/mock_ipc_player.py" <<'PY'
import json, os, signal, socket, sys

sock_path = sys.argv[1]
media_path = sys.argv[2]
if os.path.exists(sock_path):
    os.unlink(sock_path)

srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(5)
srv.settimeout(0.2)

state = {"path": media_path, "time-pos": 12.5, "stream-path": None, "pause": False}
running = True

def handle_sig(_signum, _frame):
    global running
    running = False

signal.signal(signal.SIGTERM, handle_sig)
signal.signal(signal.SIGINT, handle_sig)

try:
    while running:
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            continue
        with conn:
            data = conn.recv(4096).decode("utf-8", errors="ignore").strip()
            for line in data.splitlines():
                line = line.strip()
                if not line:
                    continue
                if line == "cycle pause":
                    state["pause"] = not state["pause"]
                    conn.sendall(b'{"error":"success"}\n')
                    continue
                try:
                    req = json.loads(line)
                except json.JSONDecodeError:
                    continue
                cmd = req.get("command", [])
                if cmd == ["quit"]:
                    conn.sendall(b'{"error":"success"}\n')
                    running = False
                elif len(cmd) == 2 and cmd[0] == "get_property":
                    val = state.get(cmd[1], None)
                    conn.sendall((json.dumps({"data": val, "error": "success"}) + "\n").encode())
finally:
    srv.close()
    if os.path.exists(sock_path):
        try:
            os.unlink(sock_path)
        except OSError:
            pass
PY

cat > "$T/bin/mpvpaper" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
opts=""
media=""
while (( $# > 0 )); do
  case "$1" in
    -o) opts=$2; shift 2 ;;
    -v) shift ;;
    *) media=$1; shift ;;
  esac
done
sock=""
for tok in $opts; do
  case "$tok" in
    --input-ipc-server=*) sock=${tok#--input-ipc-server=} ;;
  esac
done
[[ -n $sock ]] || { echo "mock mpvpaper: missing --input-ipc-server" >&2; exit 2; }
python3 "$(dirname "$0")/mock_ipc_player.py" "$sock" "$media" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; exit 0' TERM INT
wait "$child"
SH

cat > "$T/bin/mpv" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
sock=""
media=""
for arg in "$@"; do
  case "$arg" in
    --input-ipc-server=*) sock=${arg#--input-ipc-server=} ;;
    -*) ;;
    *) media=$arg ;;
  esac
done
[[ -n $sock ]] || { echo "mock mpv: missing --input-ipc-server" >&2; exit 2; }
python3 "$(dirname "$0")/mock_ipc_player.py" "$sock" "$media" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; exit 0' TERM INT
wait "$child"
SH

cat > "$T/bin/systemctl" <<SH
#!/usr/bin/env bash
set -euo pipefail
echo "\$*" >> "$T/systemctl.log"
if [[ "\$*" == *"stop skwd-walld.service"* ]]; then
  echo inactive > "$T/skwd.state"
elif [[ "\$*" == *"start skwd-walld.service"* ]]; then
  echo active > "$T/skwd.state"
fi
SH

cat > "$T/bin/skwd-helm" <<SH
#!/usr/bin/env bash
set -euo pipefail
echo "\$*" >> "$T/helm.log"
if [[ "\${1:-}" == "list" ]]; then
  echo "[]"
fi
SH

cat > "$T/bin/notify-send" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$T/notify.log"
SH

chmod +x "$T/bin/mpvpaper" "$T/bin/mpv" "$T/bin/systemctl" "$T/bin/skwd-helm" "$T/bin/notify-send"
echo active > "$T/skwd.state"

export LIVEWALL_SYSTEMCTL="$T/bin/systemctl"
export LIVEWALL_WALLPAPER_START="$wallpaper_start"
export LIVEWALL_SKWD_HELM="$T/bin/skwd-helm"
export LIVEWALL_MPVPAPER="$T/bin/mpvpaper"
export LIVEWALL_MPV="$T/bin/mpv"
export LIVEWALL_NOTIFY="$T/bin/notify-send"
export WALLPAPER_SYSTEMCTL="$T/bin/systemctl"
export WALLPAPER_SKWD_HELM="$T/bin/skwd-helm"
export WALLPAPER_LIVEWALL_CONTROL="$livewall_ctrl"

unrelated_sock="$T/unrelated-mpv.sock"
"$real_mpv" --idle=yes --no-video --no-audio --no-config --input-ipc-server="$unrelated_sock" >/dev/null 2>&1 &
unrelated_pid=$!

cleanup() {
  "$livewall_ctrl" stop >/dev/null 2>&1 || true
  kill "$unrelated_pid" 2>/dev/null || true
  wait "$unrelated_pid" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

for _ in {1..40}; do
  [[ -S "$unrelated_sock" ]] && break
  sleep 0.1
done
[[ -S "$unrelated_sock" ]] || { echo "unrelated mpv failed to start" >&2; exit 1; }

assert_unrelated_alive() {
  local stage=$1
  kill -0 "$unrelated_pid" 2>/dev/null || { echo "FAIL ($stage): unrelated mpv was killed!" >&2; exit 1; }
  [[ -S "$unrelated_sock" ]] || { echo "FAIL ($stage): unrelated mpv socket vanished!" >&2; exit 1; }
}

live_sock="$XDG_RUNTIME_DIR/livewall/socket"
wait_for_sock() {
  for _ in {1..40}; do
    [[ -S "$live_sock" ]] && return 0
    sleep 0.1
  done
  echo "FAIL: livewall socket did not appear" >&2
  exit 1
}

# 1. Static -> Live
"$livewall_ctrl" play "$T/fixture.mp4"
wait_for_sock
[[ "$(cat "$T/skwd.state")" == "inactive" ]] || { echo "FAIL: skwd-walld still active after play" >&2; exit 1; }
[[ "$(cat "$XDG_RUNTIME_DIR/livewall/player.mode")" == "wallpaper" ]] || { echo "FAIL: expected wallpaper mode" >&2; exit 1; }
assert_unrelated_alive "after play"

# 2. Pause -> Resume in wallpaper mode stops static backend cleanly
echo active > "$T/skwd.state"
"$livewall_ctrl" toggle-pause
[[ "$(cat "$T/skwd.state")" == "active" ]] || { echo "FAIL: pause should not touch skwd-walld" >&2; exit 1; }
"$livewall_ctrl" toggle-pause
[[ "$(cat "$T/skwd.state")" == "inactive" ]] || { echo "FAIL: resume in wallpaper mode should stop skwd-walld" >&2; exit 1; }
assert_unrelated_alive "after toggle-pause"

# 3. Live -> PiP
"$livewall_ctrl" toggle-pip
wait_for_sock
[[ "$(cat "$XDG_RUNTIME_DIR/livewall/player.mode")" == "pip" ]] || { echo "FAIL: expected pip mode" >&2; exit 1; }
pip_pid=$(cat "$XDG_RUNTIME_DIR/livewall/player.pid")
kill -0 "$pip_pid" 2>/dev/null || { echo "FAIL: PiP mpv not running" >&2; exit 1; }
[[ "$(cat "$T/skwd.state")" == "active" ]] || { echo "FAIL: skwd-walld not restored behind PiP" >&2; exit 1; }
grep -Fq "apply $HOME/Wallpapers/saved.png" "$T/helm.log" || { echo "FAIL: static wallpaper not re-applied behind PiP" >&2; exit 1; }
assert_unrelated_alive "after live->pip"

# 4. Static wallpaper switch while PiP is open must preserve PiP and unrelated mpv
"$wallpaper_start"
kill -0 "$pip_pid" 2>/dev/null || { echo "FAIL: wallpaper-start killed PiP player!" >&2; exit 1; }
[[ "$(cat "$T/skwd.state")" == "active" ]] || { echo "FAIL: skwd-walld not active after wallpaper-start" >&2; exit 1; }
assert_unrelated_alive "after wallpaper-start with PiP"

# 5. PiP -> Live
"$livewall_ctrl" toggle-pip
wait_for_sock
[[ "$(cat "$XDG_RUNTIME_DIR/livewall/player.mode")" == "wallpaper" ]] || { echo "FAIL: expected wallpaper mode after PiP return" >&2; exit 1; }
! kill -0 "$pip_pid" 2>/dev/null || { echo "FAIL: old PiP mpv survived switch back to wallpaper" >&2; exit 1; }
[[ "$(cat "$T/skwd.state")" == "inactive" ]] || { echo "FAIL: skwd-walld not stopped on PiP->Live" >&2; exit 1; }
assert_unrelated_alive "after pip->live"

# 6. Live -> Static via wallpaper-start (Mod+W / Mod+Shift+W path)
wp_pid=$(cat "$XDG_RUNTIME_DIR/livewall/player.pid")
"$wallpaper_start"
! kill -0 "$wp_pid" 2>/dev/null || { echo "FAIL: wallpaper-start left livewall mpvpaper running" >&2; exit 1; }
[[ ! -S "$live_sock" ]] || { echo "FAIL: stale livewall socket remained after wallpaper-start" >&2; exit 1; }
[[ "$(cat "$T/skwd.state")" == "active" ]] || { echo "FAIL: skwd-walld not active after live->static" >&2; exit 1; }
assert_unrelated_alive "after live->static via wallpaper-start"

# 7. Live -> stop restores static wallpaper and preserves unrelated mpv
: > "$T/helm.log"
"$livewall_ctrl" play "$T/fixture.mp4"
wait_for_sock
wp_pid2=$(cat "$XDG_RUNTIME_DIR/livewall/player.pid")
"$livewall_ctrl" stop
! kill -0 "$wp_pid2" 2>/dev/null || { echo "FAIL: livewall-control stop left mpvpaper running" >&2; exit 1; }
[[ ! -S "$live_sock" ]] || { echo "FAIL: livewall socket remained after stop" >&2; exit 1; }
[[ "$(cat "$T/skwd.state")" == "active" ]] || { echo "FAIL: skwd-walld not active after stop" >&2; exit 1; }
grep -Fq "apply $HOME/Wallpapers/saved.png" "$T/helm.log" || { echo "FAIL: static wallpaper not re-applied after stop" >&2; exit 1; }
assert_unrelated_alive "after livewall-control stop"

echo "livewall scoped handoff regression test passed"
