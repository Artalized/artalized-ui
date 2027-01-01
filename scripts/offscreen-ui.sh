#!/usr/bin/env bash
# Copyright 2026 Dennis Logghe
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# Run the Artalized Flutter Linux app on a private offscreen X display and drive
# it with real X input events, so nothing ever appears on the user's screen.
#
# Usage:
#   scripts/offscreen-ui.sh start [--entrypoint lib/main_demo.dart] [--no-build] [--size 1920x1080]
#   scripts/offscreen-ui.sh click X Y          left-click at window coordinates
#   scripts/offscreen-ui.sh type TEXT          type into the field under the pointer
#   scripts/offscreen-ui.sh key KEY...         press keys, e.g. Return, ctrl+a, Escape
#   scripts/offscreen-ui.sh screenshot FILE    capture the offscreen screen as PNG
#   scripts/offscreen-ui.sh status             print the session state
#   scripts/offscreen-ui.sh stop               stop the app and the offscreen display
#   scripts/offscreen-ui.sh exec -- CMD...     run CMD once on a fresh offscreen display
#                                              (e.g. flutter test integration_test/x.dart -d linux)
#
# Every command targets the display recorded by `start`, never the inherited
# $DISPLAY. The app window sits at 0,0 (there is no window manager), so window
# coordinates equal screen coordinates. Keys go to the window under the
# pointer, so click a field before typing into it. Every URL the app tries to
# open (a link, an OAuth hand-off) is logged to .temp/offscreen-ui/opened-urls.log
# instead of reaching a browser; `status` prints it. See doc/test.md,
# "Rendering offscreen and simulating input".
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE_DIR="${REPO_ROOT}/.temp/offscreen-ui"
URL_LOG="${STATE_DIR}/opened-urls.log"
SHIM_DIR="${STATE_DIR}/shim"
XDG_CONFIG_SHIM_DIR="${STATE_DIR}/xdg-config"
XDG_DATA_SHIM_DIR="${STATE_DIR}/xdg-data"
URL_HANDLER_DESKTOP_ID="artalized-offscreen-open-url.desktop"
# Every scheme the app opens (licence and policy links, OAuth, "open in editor").
INTERCEPTED_MIME_TYPES=(x-scheme-handler/http x-scheme-handler/https x-scheme-handler/mailto
    x-scheme-handler/vscode x-scheme-handler/about x-scheme-handler/unknown text/html)
BUNDLE="${REPO_ROOT}/build/linux/x64/debug/bundle/artalized_ui"
DEFAULT_ENTRYPOINT="lib/main_demo.dart"
DEFAULT_SIZE="1920x1080"
WINDOW_TIMEOUT_SECONDS=30

usage() {
    sed -n '19,36p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

die() {
    echo "offscreen-ui: $*" >&2
    exit 1
}

require_tools() {
    local tool
    for tool in Xvfb xdotool import; do
        command -v "$tool" >/dev/null 2>&1 || die "$tool not found (install xvfb, xdotool and imagemagick)."
    done
}

# The isolated environment every offscreen process runs in: the private display,
# no Wayland, no input method (ibus would route keys through the desktop session),
# an unreachable session bus, and URL opens routed to the logging shim.
#
# The bus address points at a socket that never exists. Unsetting the variable is
# not enough: GLib then falls back to $XDG_RUNTIME_DIR/bus, the desktop's real bus,
# where portals, notifications and the keyring all live.
#
# url_launcher_linux opens links with gtk_show_uri_on_window, i.e. GIO's
# g_app_info_launch_default_for_uri, which never runs xdg-open: it reads the
# default handler from $XDG_CONFIG_HOME/mimeapps.list (on a desktop, the user's
# browser) and execs it, and a browser started that way hands the URL to the
# instance already running on the user's screen. A private XDG_CONFIG_HOME with
# its own mimeapps.list makes the logging shim the default handler instead, and
# also gives any browser that is still started a fresh profile that cannot reach
# the user's one. PATH and BROWSER cover callers that do run xdg-open or a
# browser command.
build_offscreen_env() {
    local display="$1"
    OFFSCREEN_ENV=(env -u WAYLAND_DISPLAY -u XMODIFIERS -u QT_IM_MODULE
        "DISPLAY=${display}" GDK_BACKEND=x11 GTK_IM_MODULE=gtk-im-context-simple
        LIBGL_ALWAYS_SOFTWARE=1
        "DBUS_SESSION_BUS_ADDRESS=unix:path=${STATE_DIR}/no-session-bus"
        "XDG_CONFIG_HOME=${XDG_CONFIG_SHIM_DIR}"
        "XDG_DATA_DIRS=${XDG_DATA_SHIM_DIR}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
        "BROWSER=${SHIM_DIR}/open-url"
        "PATH=${SHIM_DIR}:${PATH}")
}

# Write the logging shim, the browser commands that resolve to it, and the
# desktop entry plus mimeapps.list that make it GIO's default URL handler.
write_url_intercept() {
    mkdir -p "$SHIM_DIR" "$XDG_CONFIG_SHIM_DIR" "${XDG_DATA_SHIM_DIR}/applications"
    cat >"${SHIM_DIR}/open-url" <<EOF
#!/usr/bin/env bash
# Written by scripts/offscreen-ui.sh: log the URL instead of opening it.
printf '%s\n' "\$*" >> $(printf '%q' "$URL_LOG")
EOF
    chmod +x "${SHIM_DIR}/open-url"
    local command
    for command in xdg-open sensible-browser x-www-browser www-browser; do
        ln -sfn open-url "${SHIM_DIR}/${command}"
    done

    local mime_types
    mime_types="$(printf '%s;' "${INTERCEPTED_MIME_TYPES[@]}")"
    cat >"${XDG_DATA_SHIM_DIR}/applications/${URL_HANDLER_DESKTOP_ID}" <<EOF
[Desktop Entry]
Type=Application
Name=Artalized offscreen URL log
Exec="${SHIM_DIR}/open-url" %u
NoDisplay=true
Terminal=false
MimeType=${mime_types}
EOF

    local mime_type
    {
        echo "[Default Applications]"
        for mime_type in "${INTERCEPTED_MIME_TYPES[@]}"; do
            echo "${mime_type}=${URL_HANDLER_DESKTOP_ID}"
        done
    } >"${XDG_CONFIG_SHIM_DIR}/mimeapps.list"
}

# Start Xvfb on the first free display number from :99 up and print it (":N").
# Low numbers are left alone: :0 and :1 are where real desktop sessions live.
start_display() {
    local size="$1" number attempt
    for number in $(seq 99 199); do
        [[ -e "/tmp/.X${number}-lock" || -e "/tmp/.X11-unix/X${number}" ]] && continue
        Xvfb ":${number}" -screen 0 "${size}x24" -nolisten tcp >"${STATE_DIR}/xvfb.log" 2>&1 &
        echo $! >"${STATE_DIR}/xvfb.pid"
        for attempt in $(seq 1 50); do
            if [[ -e "/tmp/.X11-unix/X${number}" ]]; then
                echo ":${number}"
                return 0
            fi
            kill -0 "$(cat "${STATE_DIR}/xvfb.pid")" 2>/dev/null || break
            sleep 0.1
        done
    done
    die "could not start Xvfb on any display from :99 to :199; see ${STATE_DIR}/xvfb.log."
}

# Stop the process in PID_FILE and wait until it has exited, so a following
# start never races a display that is still shutting down.
stop_process() {
    local pid_file="$1" pid attempt
    [[ -f "$pid_file" ]] || return 0
    pid="$(cat "$pid_file")"
    kill "$pid" 2>/dev/null || true
    for attempt in $(seq 1 50); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    rm -f "$pid_file"
}

session_display() {
    [[ -f "${STATE_DIR}/display" ]] || die "no offscreen session; run 'start' first."
    local display
    display="$(cat "${STATE_DIR}/display")"
    [[ "$display" != "${DISPLAY:-}" ]] || die "refusing to drive the inherited display ${display}."
    echo "$display"
}

on_display() {
    local display="$1"
    shift
    DISPLAY="$display" "$@"
}

cmd_start() {
    local entrypoint="$DEFAULT_ENTRYPOINT" size="$DEFAULT_SIZE" build=1
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --entrypoint) entrypoint="$2"; shift 2 ;;
            --size) size="$2"; shift 2 ;;
            --no-build) build=0; shift ;;
            *) die "unknown start option: $1" ;;
        esac
    done
    [[ ! -f "${STATE_DIR}/display" ]] || die "a session is already running; run 'stop' first."
    require_tools
    mkdir -p "$STATE_DIR"
    rm -f "$URL_LOG"
    write_url_intercept

    if [[ "$build" -eq 1 ]]; then
        echo "Building ${entrypoint} (no display needed)..."
        (cd "${REPO_ROOT}" && env -u DISPLAY -u WAYLAND_DISPLAY \
            flutter build linux --debug -t "$entrypoint" >"${STATE_DIR}/build.log" 2>&1) \
            || die "flutter build failed; see ${STATE_DIR}/build.log."
    fi
    [[ -x "$BUNDLE" ]] || die "no Linux bundle at ${BUNDLE}; run start without --no-build."

    local display
    display="$(start_display "$size")"
    echo "$display" >"${STATE_DIR}/display"

    # `exec` replaces the subshell, so $! is the app's own PID.
    build_offscreen_env "$display"
    ( exec "${OFFSCREEN_ENV[@]}" "$BUNDLE" >"${STATE_DIR}/app.log" 2>&1 ) &
    echo $! >"${STATE_DIR}/app.pid"

    local window="" attempt
    for attempt in $(seq 1 $((WINDOW_TIMEOUT_SECONDS * 4))); do
        window="$(on_display "$display" xdotool search --onlyvisible --name '^Artalized' 2>/dev/null | head -1 || true)"
        [[ -n "$window" ]] && break
        sleep 0.25
    done
    if [[ -z "$window" ]]; then
        cmd_stop >/dev/null
        die "the app window did not appear within ${WINDOW_TIMEOUT_SECONDS}s; see ${STATE_DIR}/app.log."
    fi
    echo "$window" >"${STATE_DIR}/window"
    echo "Running ${entrypoint} offscreen on ${display} (window ${window}, $(on_display "$display" xdotool getwindowgeometry "$window" | sed -n 's/.*Geometry: //p'))."
    echo "URLs the app tries to open are logged to ${URL_LOG}, not opened."
}

cmd_click() {
    [[ $# -eq 2 ]] || die "usage: click X Y"
    on_display "$(session_display)" xdotool mousemove "$1" "$2" click 1
}

cmd_type() {
    [[ $# -eq 1 ]] || die "usage: type TEXT"
    on_display "$(session_display)" xdotool type --delay 40 -- "$1"
}

cmd_key() {
    [[ $# -ge 1 ]] || die "usage: key KEY..."
    on_display "$(session_display)" xdotool key -- "$@"
}

cmd_screenshot() {
    [[ $# -eq 1 ]] || die "usage: screenshot FILE"
    import -display "$(session_display)" -window root "$1"
    echo "$1"
}

cmd_status() {
    [[ -f "${STATE_DIR}/display" ]] || { echo "No offscreen session."; return 0; }
    local app_pid
    app_pid="$(cat "${STATE_DIR}/app.pid")"
    echo "display=$(cat "${STATE_DIR}/display") window=$(cat "${STATE_DIR}/window" 2>/dev/null) app_pid=${app_pid} alive=$(kill -0 "$app_pid" 2>/dev/null && echo yes || echo no)"
    [[ ! -s "$URL_LOG" ]] || { echo "URLs the app tried to open (${URL_LOG}):"; cat "$URL_LOG"; }
}

cmd_stop() {
    stop_process "${STATE_DIR}/app.pid"
    stop_process "${STATE_DIR}/xvfb.pid"
    rm -f "${STATE_DIR}/display" "${STATE_DIR}/window"
    echo "Stopped the offscreen session."
}

cmd_exec() {
    [[ "${1:-}" == "--" ]] && shift
    [[ $# -ge 1 ]] || die "usage: exec -- CMD..."
    require_tools
    mkdir -p "$STATE_DIR"
    write_url_intercept
    echo "URLs the command tries to open are logged to ${URL_LOG}, not opened." >&2
    local display status=0
    display="$(start_display "$DEFAULT_SIZE")"
    build_offscreen_env "$display"
    "${OFFSCREEN_ENV[@]}" "$@" || status=$?
    stop_process "${STATE_DIR}/xvfb.pid"
    return "$status"
}

main() {
    local command="${1:-}"
    [[ -n "$command" ]] || { usage; exit 2; }
    shift
    case "$command" in
        start) cmd_start "$@" ;;
        click) cmd_click "$@" ;;
        type) cmd_type "$@" ;;
        key) cmd_key "$@" ;;
        screenshot) cmd_screenshot "$@" ;;
        status) cmd_status ;;
        stop) cmd_stop ;;
        exec) cmd_exec "$@" ;;
        -h|--help) usage ;;
        *) usage; exit 2 ;;
    esac
}

main "$@"
