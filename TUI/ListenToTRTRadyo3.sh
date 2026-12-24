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

