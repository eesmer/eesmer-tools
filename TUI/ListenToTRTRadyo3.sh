#!/bin/bash

# ---------------------------------------
# ListenToTRTRadyo3 / TRTRadyo3 Player
# Required Packages: mpv socat jq
# apt-get -y install mpv socat jq
# ---------------------------------------

RADIO_NAME="TRTRadyo3"
STREAM_URL="https://rd-trtradyo3.medya.trt.com.tr/master.m3u8"

CYAN='\033[1;36m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
RED='\033[1;31m'
WHITE='\033[1;37m'
GRAY='\033[0;90m'
RESET='\033[0m'

PLAYER_PID=""
VOLUME=50

for cmd in mpv socat jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        printf 'ERROR: %s is required.\n' "$cmd" >&2
        exit 1
    fi
done

RUNTIME_DIR=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/listentotrtradyo3.XXXXXX") || exit 1
SOCKET="$RUNTIME_DIR/mpv.sock"
LOG_FILE="$RUNTIME_DIR/mpv.log"

mpv_command() {
printf '%s\n' "$1" | socat -T 1 - "UNIX-CONNECT:$SOCKET" 2>/dev/null
}

start_player() {
mpv --no-config --no-video --no-ytdl --no-terminal --idle=yes --cache=yes --volume="$VOLUME" --input-ipc-server="$SOCKET" --log-file="$LOG_FILE" "$STREAM_URL" &
PLAYER_PID=$!
for ((i=0; i<50; i++)); do
        [[ -S "$SOCKET" ]] && return 0
        kill -0 "$PLAYER_PID" 2>/dev/null || return 1
        sleep 0.1
done
return 1
}

cleanup() {
if [[ -n "$PLAYER_PID" ]]; then
        kill "$PLAYER_PID" 2>/dev/null
        wait "$PLAYER_PID" 2>/dev/null
fi
rm -rf -- "$RUNTIME_DIR"
printf '\033[?25h'
printf '\033[?1049l'
printf '%b' "$RESET"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

get_player_info() {
local response
response=$(
{
printf '%s\n' \
        '{"command":["get_property","volume"],"request_id":1}' \
        '{"command":["get_property","mute"],"request_id":2}' \
        '{"command":["get_property","pause"],"request_id":3}' \
        '{"command":["get_property","audio-codec-name"],"request_id":4}' \
        '{"command":["get_property","audio-params"],"request_id":5}' \
        '{"command":["get_property","audio-bitrate"],"request_id":6}' \
        '{"command":["get_property","metadata"],"request_id":7}' \
        '{"command":["get_property","idle-active"],"request_id":8}' \
        '{"command":["get_property","paused-for-cache"],"request_id":9}'
} | socat -T 1 - "UNIX-CONNECT:$SOCKET" 2>/dev/null
)

jq -cs '
map(select(.request_id != null and .error == "success")) | map({key: (.request_id | tostring), value: .data}) | from_entries
' <<< "$response"
}

volume_bar() {
local volume="$1"
local filled=$((volume / 5))
local i
printf '%b' "$GREEN"
for ((i=0; i<filled; i++)); do
printf '█'
done
printf '%b' "$GRAY"
for ((i=filled; i<20; i++)); do
printf '░'
done
printf '%b' "$RESET"
}

main() {
if [[ ! -t 0 || ! -t 1 ]]; then
	printf 'ERROR: An interactive terminal is required.\n' >&2
        return 1
fi
if ! start_player; then
        printf 'ERROR: Unable to start MPV player.\n' >&2
        return 1
fi

printf '\033[?1049h'
printf '\033[?25l'
printf '\033[2J'
local key
while kill -0 "$PLAYER_PID" 2>/dev/null; do
key=""
IFS= read -rsn1 -t 1 key
case "$key" in
	'+'|'=')
		mpv_command '{"command":["add","volume",5]}' >/dev/null
		;;
	'-')
                mpv_command '{"command":["add","volume",-5]}' >/dev/null
                ;;
        m|M)
                mpv_command '{"command":["cycle","mute"]}' >/dev/null
                ;;
        ' ')
                mpv_command '{"command":["cycle","pause"]}' >/dev/null
                ;;
        r|R)
                mpv_command "$(jq -nc --arg url "$STREAM_URL" '{command:["loadfile",$url,"replace"]}')" >/dev/null

                mpv_command '{"command":["set_property","pause",false]}' >/dev/null
                ;;
        q|Q)
                break
                ;;
esac
done
}

main "$@"

