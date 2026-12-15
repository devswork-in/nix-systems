#!@bash@
# livewall-control: Control live wallpaper playback (YouTube or local videos)
# Scoped static <-> live handoff for Omnix Niri (skwd-walld + livewall).
# Never kills unrelated mpv, mpvpaper, or swaybg processes.

# Resolve Lib Dir & Source Utils
LIB_DIR=""
if [ -f "$(dirname "$0")/../lib/utils.sh" ]; then
    LIB_DIR="$(dirname "$0")/../lib"
elif [ -f "$(dirname "$0")/../lib/livewall/utils.sh" ]; then
    LIB_DIR="$(dirname "$0")/../lib/livewall"
fi

if [ -n "$LIB_DIR" ] && [ -f "$LIB_DIR/utils.sh" ]; then
    # shellcheck source=/dev/null
    source "$LIB_DIR/utils.sh"
else
    echo "Error: utils.sh not found in $LIB_DIR" >&2
    exit 1
fi

# Overridable command hooks (defaults to system/store binaries; overridable in isolated tests)
LIVEWALL_SYSTEMCTL="${LIVEWALL_SYSTEMCTL:-@systemctl@}"
LIVEWALL_WALLPAPER_START="${LIVEWALL_WALLPAPER_START:-wallpaper-start}"
LIVEWALL_SKWD_HELM="${LIVEWALL_SKWD_HELM:-@skwdHelm@}"
LIVEWALL_MPVPAPER="${LIVEWALL_MPVPAPER:-mpvpaper}"
LIVEWALL_MPV="${LIVEWALL_MPV:-mpv}"
LIVEWALL_NOTIFY="${LIVEWALL_NOTIFY:-notify-send}"

CONTROL_LOG="$RUNTIME_DIR/control.log"
PID_FILE="$RUNTIME_DIR/player.pid"
MODE_FILE="$RUNTIME_DIR/player.mode"

log_info() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] $1" >> "$CONTROL_LOG"
}

log_error() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [ERROR] $1" >> "$CONTROL_LOG"
}

log_debug() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [DEBUG] $1" >> "$CONTROL_LOG"
}

find_scoped_pids() {
    local mode="${1:-any}"
    local needle="--input-ipc-server=${IPC_SOCKET}"
    local proc_dir pid arg arg0 arg1 matched_kind has_socket a

    for proc_dir in /proc/[0-9]*; do
        pid="${proc_dir##*/}"
        if [ "$pid" = "$$" ] || [ "$pid" = "$PPID" ]; then
            continue
        fi
        [ -r "$proc_dir/cmdline" ] || continue

        local -a argv=()
        while IFS= read -r -d '' arg; do
            argv+=("$arg")
        done < "$proc_dir/cmdline" 2>/dev/null || continue
        [ "${#argv[@]}" -gt 0 ] || continue

        has_socket=0
        for a in "${argv[@]}"; do
            case " $a " in
                *" $needle "*)
                    has_socket=1
                    break
                    ;;
            esac
        done
        [ "$has_socket" -eq 1 ] || continue

        arg0="${argv[0]##*/}"
        arg1="${argv[1]:-}"
        arg1="${arg1##*/}"
        matched_kind=""
        case "$arg0" in
            mpvpaper|.mpvpaper-wrapped) matched_kind="wallpaper" ;;
            mpv|.mpv-wrapped) matched_kind="pip" ;;
            *)
                case "$arg1" in
                    mpvpaper|.mpvpaper-wrapped) matched_kind="wallpaper" ;;
                    mpv|.mpv-wrapped) matched_kind="pip" ;;
                esac
                ;;
        esac
        [ -n "$matched_kind" ] || continue

        if [ "$mode" = "any" ] || [ "$mode" = "$matched_kind" ]; then
            echo "$pid"
        fi
    done
}

stop_livewall_player() {
    local mode="${1:-any}"
    local pids count

    pids="$(find_scoped_pids "$mode")"

    if [ -S "$IPC_SOCKET" ] && [ -n "$pids" ]; then
        echo '{ "command": ["quit"] }' | timeout 1 socat - "$IPC_SOCKET" >/dev/null 2>&1 || true
    fi

    count=0
    while [ -n "$pids" ] && [ "$count" -lt 20 ]; do
        sleep 0.1
        pids="$(find_scoped_pids "$mode")"
        count=$((count + 1))
    done

    if [ -n "$pids" ]; then
        # shellcheck disable=SC2086
        kill -TERM $pids 2>/dev/null || true
        count=0
        while [ -n "$pids" ] && [ "$count" -lt 15 ]; do
            sleep 0.1
            pids="$(find_scoped_pids "$mode")"
            count=$((count + 1))
        done
    fi

    if [ -n "$pids" ]; then
        # shellcheck disable=SC2086
        kill -KILL $pids 2>/dev/null || true
    fi

    if [ -z "$(find_scoped_pids any)" ]; then
        rm -f "$IPC_SOCKET" "$PID_FILE" "$MODE_FILE"
    fi
}

stop_static_wallpaper() {
    "$LIVEWALL_SYSTEMCTL" --user stop skwd-walld.service wallpaper-sync.service >/dev/null 2>&1 || true
}

restore_static_wallpaper() {
    if command -v "$LIVEWALL_WALLPAPER_START" >/dev/null 2>&1; then
        "$LIVEWALL_WALLPAPER_START" >/dev/null 2>&1 || true
        if [ -e "$HOME/.current_wallpaper" ]; then
            local target
            target="$(readlink -f "$HOME/.current_wallpaper" 2>/dev/null || true)"
            if [ -n "$target" ] && [ -f "$target" ] && [ -x "$LIVEWALL_SKWD_HELM" ]; then
                "$LIVEWALL_SKWD_HELM" apply "$target" >/dev/null 2>&1 || true
            fi
        fi
    elif [ -f "$HOME/.current_wallpaper" ]; then
        swaybg -m fill -i "$HOME/.current_wallpaper" >/dev/null 2>&1 &
    fi
}

log_env() {
    log_debug "ENV: WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-} XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-}"
    log_debug "STATE: scoped_wallpaper=$(find_scoped_pids wallpaper | tr '\n' ' ') scoped_pip=$(find_scoped_pids pip | tr '\n' ' ')"
}

COOKIE_OPTS=""
PERF_FLAGS="--cache=yes --demuxer-max-bytes=512M --demuxer-max-back-bytes=100M"

get_fmt_string() {
    case "$1" in
        "best") echo "bestvideo+bestaudio/best" ;;
        "1080p") echo "bestvideo[height<=1080]+bestaudio/best[height<=1080]" ;;
        "720p") echo "bestvideo[height<=720]+bestaudio/best[height<=720]" ;;
        "480p") echo "bestvideo[height<=480]+bestaudio/best[height<=480]" ;;
        *) echo "bestvideo[height<=1080]+bestaudio/best[height<=1080]" ;;
    esac
}

CURRENT_QUALITY="1080p"
if [ -f "$QUALITY_FILE" ]; then
    CURRENT_QUALITY="$(cat "$QUALITY_FILE")"
fi

QUALITY_SCRIPT_OPT=""
QUALITY_SCRIPT="${QUALITY_SCRIPT_PATH:-$LIB_DIR/quality-cycle.lua}"
if [ -n "$QUALITY_SCRIPT" ] && [ -f "$QUALITY_SCRIPT" ]; then
    QUALITY_SCRIPT_OPT="--script=$QUALITY_SCRIPT"
fi

get_prop() {
    echo "{ \"command\": [\"get_property\", \"$1\"] }" | timeout 1 socat - "$IPC_SOCKET" 2>/dev/null | jq -r .data
}

case "${1:-}" in
  "--help"|"-h")
    echo "livewall-control - Playback Controller"
    echo ""
    echo "Usage: livewall-control <command> [args]"
    echo ""
    echo "Commands:"
    echo "  play <url|path>    Play video from URL or local file"
    echo "  stop               Stop playback and restore static wallpaper"
    echo "  stop-wallpaper     Stop only wallpaper-mode livewall player (preserves PiP)"
    echo "  toggle-pip         Toggle wallpaper <-> floating window"
    echo "  toggle-pause       Pause/resume playback"
    echo "  toggle-mute        Mute/unmute audio"
    echo "  cycle-quality      Cycle quality (1080p -> 720p -> 480p -> best)"
    echo "  cycle-fit          Cycle fit mode (fill -> fit)"
    echo "  cycle-aspect       Cycle aspect ratio (original -> 16:9 -> 4:3)"
    echo "  seek-forward       Seek forward 10 seconds"
    echo "  seek-backward      Seek backward 10 seconds"
    echo "  download           Download current video"
    echo "  open               Open in browser/file manager"
    echo "  --help, -h         Show this help message"
    exit 0
    ;;

  "stop-wallpaper")
    log_info "=== STOPPING WALLPAPER-MODE LIVEWALL PLAYER ==="
    stop_livewall_player wallpaper
    ;;

  "play")
    URL="${2:-}"
    if [ -z "$URL" ]; then exit 1; fi

    LOCK_FILE="$RUNTIME_DIR/play.lock"
    exec 9>"$LOCK_FILE"
    if ! flock -n 9; then
        log_info "Another play command is running, waiting..."
        flock 9
    fi
    trap 'rm -f "$LOCK_FILE"' EXIT

    log_info "=== PLAY COMMAND INITIATED ==="
    log_env
    log_info "URL: $URL"

    LOCAL_FILE="$(is_local_video_file "$URL")"
    IS_LOCAL=$?

    if [ $IS_LOCAL -eq 0 ]; then
        log_info "Detected local file: $LOCAL_FILE"
        URL="$LOCAL_FILE"
        MPV_OPTS="--hwdec=no --panscan=1.0 --keepaspect=yes --keepaspect-window=yes --video-unscaled=no $PERF_FLAGS"
    else
        FMT="$(get_fmt_string "$CURRENT_QUALITY")"
        MPV_OPTS="--ytdl-format=$FMT --hwdec=no --panscan=1.0 --keepaspect=yes --keepaspect-window=yes --video-unscaled=no $PERF_FLAGS $COOKIE_OPTS"
        log_info "Using YouTube with quality: $CURRENT_QUALITY"
    fi

    log_info "=== CLEANING UP SCOPED LIVEWALL INSTANCES AND STATIC BACKEND ==="
    stop_livewall_player any
    stop_static_wallpaper

    log_info "=== STARTING MPVPAPER (WALLPAPER MODE) ==="
    "$LIVEWALL_NOTIFY" "Live Wallpaper" "Loading..." >/dev/null 2>&1 || true

    setsid "$LIVEWALL_MPVPAPER" -v -o "--loop --input-ipc-server=$IPC_SOCKET $MPV_OPTS $QUALITY_SCRIPT_OPT" '*' "$URL" >> "$CONTROL_LOG" 2>&1 &
    MPVPAPER_PID=$!
    printf '%s\n' "$MPVPAPER_PID" > "$PID_FILE"
    printf 'wallpaper\n' > "$MODE_FILE"
    log_debug "mpvpaper PID: $MPVPAPER_PID"

    started=0
    wait_count=0
    while [ "$wait_count" -lt 20 ]; do
        if [ -S "$IPC_SOCKET" ]; then
            started=1
            break
        fi
        if ! kill -0 "$MPVPAPER_PID" 2>/dev/null; then
            break
        fi
        sleep 0.1
        wait_count=$((wait_count + 1))
    done

    if [ "$started" -eq 0 ] && [ -z "$(find_scoped_pids wallpaper)" ]; then
        log_error "mpvpaper failed to start (no scoped process found)"
        "$LIVEWALL_NOTIFY" "Error" "Failed to start video" >/dev/null 2>&1 || true
        exit 1
    else
        log_info "mpvpaper started successfully"
    fi
    ;;

  "stop")
    log_info "=== STOPPING PLAYBACK ==="
    stop_livewall_player any
    restore_static_wallpaper
    log_info "Playback stopped"
    "$LIVEWALL_NOTIFY" "Live Wallpaper" "Stopped" >/dev/null 2>&1 || true
    ;;

  "toggle-pip")
    if [ ! -S "$IPC_SOCKET" ]; then exit 1; fi

    URL="$(get_prop "path")"
    POS="$(get_prop "time-pos")"
    STREAM_URL="$(get_prop "stream-path")"

    if [ "$URL" == "null" ] || [ -z "$URL" ]; then exit 1; fi
    log_info "Toggling PiP. URL: $URL, Pos: $POS"

    LOCAL_FILE="$(is_local_video_file "$URL")"
    IS_LOCAL=$?

    PLAY_URL="$URL"
    if [ $IS_LOCAL -eq 0 ]; then
        PLAY_URL="$LOCAL_FILE"
        MPV_OPTS="--hwdec=no --panscan=1.0 --keepaspect=yes --keepaspect-window=yes --video-unscaled=no $PERF_FLAGS"
    elif [ "$STREAM_URL" != "null" ] && [ -n "$STREAM_URL" ]; then
        PLAY_URL="$STREAM_URL"
        FMT="$(get_fmt_string "$CURRENT_QUALITY")"
        MPV_OPTS="--ytdl-format=$FMT --hwdec=no --panscan=1.0 --keepaspect=yes --keepaspect-window=yes --video-unscaled=no $PERF_FLAGS $COOKIE_OPTS"
    else
        FMT="$(get_fmt_string "$CURRENT_QUALITY")"
        MPV_OPTS="--ytdl-format=$FMT --hwdec=no --panscan=1.0 --keepaspect=yes --keepaspect-window=yes --video-unscaled=no $PERF_FLAGS $COOKIE_OPTS"
    fi

    if [ -n "$(find_scoped_pids wallpaper)" ]; then
        stop_livewall_player wallpaper

        START_OPT=""
        if [ "$POS" != "null" ] && [ -n "$POS" ]; then START_OPT="--start=$POS"; fi

        SCRIPT_OPT=""
        if [ -n "${MPRIS_SCRIPT_PATH:-}" ] && [ -f "$MPRIS_SCRIPT_PATH" ]; then
            SCRIPT_OPT="--script=$MPRIS_SCRIPT_PATH"
        fi

        # shellcheck disable=SC2086
        setsid "$LIVEWALL_MPV" --input-ipc-server="$IPC_SOCKET" --loop --title="Live Wallpaper PiP" --force-window $START_OPT $SCRIPT_OPT $QUALITY_SCRIPT_OPT $MPV_OPTS "$PLAY_URL" >> "$CONTROL_LOG" 2>&1 &
        PIP_PID=$!
        printf '%s\n' "$PIP_PID" > "$PID_FILE"
        printf 'pip\n' > "$MODE_FILE"

        restore_static_wallpaper

    elif [ -n "$(find_scoped_pids pip)" ]; then
        stop_livewall_player pip
        stop_static_wallpaper

        START_OPT=""
        if [ "$POS" != "null" ] && [ -n "$POS" ]; then START_OPT="--start=$POS"; fi

        setsid "$LIVEWALL_MPVPAPER" -v -o "--loop --input-ipc-server=$IPC_SOCKET $START_OPT $MPV_OPTS $QUALITY_SCRIPT_OPT" '*' "$PLAY_URL" >> "$CONTROL_LOG" 2>&1 &
        MPVPAPER_PID=$!
        printf '%s\n' "$MPVPAPER_PID" > "$PID_FILE"
        printf 'wallpaper\n' > "$MODE_FILE"
    fi
    ;;

  "toggle-pause")
    PAUSED="$(get_prop "pause")"
    echo 'cycle pause' | socat - "$IPC_SOCKET"
    if [ "$PAUSED" = "true" ] && [ -n "$(find_scoped_pids wallpaper)" ]; then
        stop_static_wallpaper
    fi
    ;;

  "toggle-mute")
    echo 'cycle mute' | socat - "$IPC_SOCKET"
    ;;

  "cycle-fit")
    echo 'cycle-values panscan 1.0 0.0' | socat - "$IPC_SOCKET"
    ;;

  "cycle-aspect")
    echo 'cycle-values video-aspect-override "-1" "16:9" "4:3"' | socat - "$IPC_SOCKET"
    ;;

  "seek-forward")
    echo 'seek 10' | socat - "$IPC_SOCKET"
    ;;

  "seek-backward")
    echo 'seek -10' | socat - "$IPC_SOCKET"
    ;;

  "download")
    URL="$(get_prop "path")"
    TITLE="$(get_prop "media-title")"
    TERMINAL="${TERMINAL:-kitty}"

    LOCAL_FILE="$(is_local_video_file "$URL")"
    if [ $? -eq 0 ]; then
        "$LIVEWALL_NOTIFY" "Live Wallpaper" "This is already a local file: $LOCAL_FILE" >/dev/null 2>&1 || true
        exit 0
    fi

    if [ -n "$URL" ] && [ "$URL" != "null" ]; then
        "$LIVEWALL_NOTIFY" "Live Wallpaper" "Downloading: $TITLE" >/dev/null 2>&1 || true

        if command -v "$TERMINAL" > /dev/null; then
            if command -v axel > /dev/null; then
                if [ ${#URL} -gt 1000 ]; then
                    "$LIVEWALL_NOTIFY" "Warning" "Long URL detected, using built-in downloader instead of axel" >/dev/null 2>&1 || true
                    $TERMINAL --class floating-term --hold -e sh -c "yt-dlp -o '$HOME/Downloads/%(title)s.%(ext)s' '$URL'; echo \"\"; echo 'Download finished. Press Enter to close.'; read" &
                else
                    $TERMINAL --class floating-term --hold -e sh -c "yt-dlp --external-downloader axel --external-downloader-args '-n 10' -o '$HOME/Downloads/%(title)s.%(ext)s' '$URL'; echo \"\"; echo 'Download finished. Press Enter to close.'; read" &
                fi
            else
                $TERMINAL --class floating-term --hold -e sh -c "yt-dlp -o '$HOME/Downloads/%(title)s.%(ext)s' '$URL'; echo \"\"; echo 'Download finished. Press Enter to close.'; read" &
            fi
        else
            "$LIVEWALL_NOTIFY" "Error" "Terminal '$TERMINAL' not found for download." >/dev/null 2>&1 || true
        fi
    else
        "$LIVEWALL_NOTIFY" "Error" "No video playing" >/dev/null 2>&1 || true
    fi
    ;;

  "open")
    URL="$(get_prop "path")"

    LOCAL_FILE="$(is_local_video_file "$URL")"
    if [ $? -eq 0 ]; then
        "$LIVEWALL_NOTIFY" "Live Wallpaper" "Opening file location..." >/dev/null 2>&1 || true
        xdg-open "$(dirname "$LOCAL_FILE")"
        exit 0
    fi

    if [ -n "$URL" ] && [ "$URL" != "null" ]; then
        "$LIVEWALL_NOTIFY" "Live Wallpaper" "Opening in browser..." >/dev/null 2>&1 || true
        xdg-open "$URL"
    else
        "$LIVEWALL_NOTIFY" "Error" "No video playing" >/dev/null 2>&1 || true
    fi
    ;;

  "cycle-quality")
    URL="$(get_prop "path")"
    LOCAL_FILE="$(is_local_video_file "$URL")"
    if [ $? -eq 0 ]; then
        "$LIVEWALL_NOTIFY" "Live Wallpaper" "Quality cycling not available for local files" >/dev/null 2>&1 || true
        exit 0
    fi

    NEXT_QUALITY="1080p"
    case "$CURRENT_QUALITY" in
        "1080p") NEXT_QUALITY="720p" ;;
        "720p") NEXT_QUALITY="480p" ;;
        "480p") NEXT_QUALITY="best" ;;
        "best") NEXT_QUALITY="1080p" ;;
    esac

    echo "$NEXT_QUALITY" > "$QUALITY_FILE"
    "$LIVEWALL_NOTIFY" "Live Wallpaper" "Switching quality to $NEXT_QUALITY..." >/dev/null 2>&1 || true
    log_info "Switching quality from $CURRENT_QUALITY to $NEXT_QUALITY"

    if [ -S "$IPC_SOCKET" ]; then
        POS="$(get_prop "time-pos")"

        if [ "$URL" != "null" ] && [ -n "$URL" ]; then
            YTDL_FMT="$(get_fmt_string "$NEXT_QUALITY")"
            echo "{ \"command\": [\"set_property\", \"ytdl-format\", \"$YTDL_FMT\"] }" | socat - "$IPC_SOCKET" > /dev/null
            if [ "$POS" == "null" ] || [ -z "$POS" ]; then POS=0; fi
            echo "loadfile \"$URL\" replace start=$POS" | socat - "$IPC_SOCKET"
        fi
    fi
    ;;
esac
