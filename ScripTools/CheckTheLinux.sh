#!/bin/bash

# ---------------------------------------------------------
# CheckTheLinux
# This Bash script checks Linux servers before updates and maintenance.
# It lists available package updates and checks the internet connection
# and access to package repositories.
# It works with Linux distributions that use APT, including Ubuntu and Debian.
# ---------------------------------------------------------

set -uo pipefail

refresh=0
declare -a candidates=() defaults=() curl_options=(
    --disable --fail --silent --show-error --location
    --proto '=http,https' --proto-redir '=http,https' --connect-timeout 5
)
upgrade_options=(--with-new-pkgs --no-remove -o APT::Get::Assume-Yes=false)
testfile_url="https://esmerkan.com/fileserver/linux-enterprise/download-testfile.bin"

RESET=$(tput sgr0)
BOLD=$(tput bold)
UNDERLINE=$(tput smul)
RED=$(tput setaf 1)
GREEN=$(tput setaf 2)
YELLOW=$(tput setaf 3)
BLUE=$(tput setaf 4)
MAGENTA=$(tput setaf 5)
CYAN=$(tput setaf 6)
WHITE=$(tput setaf 7)

function pause(){
local message="$@"
[ -z $message ] && message="Press Enter to continue"
read -p "$message" readEnterKey
}

function show_menu(){
date
echo "  ________________________________________________________ "
echo "  ${BOLD}${CYAN}CheckTheLinux"
echo "  Linux Server Update & Maintenance Analyzer${RESET}"
echo " |--------------------------------------------------------|"
echo " | .:: Menu ::.                                           |"
echo " |--------------------------------------------------------|"
echo " | 1.Check Index                                          |"
echo " | 2.Repository Test                                      |"
echo " | 3.Download Speed Test                                  |"
echo " |--------------------------------------------------------|"
echo " | 90.Help & Usage                                        |"
echo "   ${BOLD}${RED}${UNDERLINE}99.Exit${RESET}                "
echo "  _________________________________________________________"
echo ""
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    pause
}

detect_distro() {
if [[ ! -f /etc/os-release || ! -r /etc/os-release ]]; then
	fail "Distro Info can not be read. Distro is not supported."
fi
. /etc/os-release || fail "Distro Info can not be read. Distro is not supported."
case ${ID:-} in
	ubuntu|debian) ;;
	*) fail "Distro is not supported (${ID:-unknown})." ;;
esac
(( EUID == 0 )) || fail "This operation requires root/sudo privileges."
arch=$(dpkg --print-architecture) || fail "Package arch. could not be determined."
codename=${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}
echo "==${WHITE}Distro Info${RESET}=="
echo "${WHITE}-----------------------------------${RESET}"
printf 'Distro: %s | Codename: %s | Architecture: %s\n' "${PRETTY_NAME:-$ID}" "${codename:-unknown}" "$arch"
}

check_indexes() {
echo ""
detect_distro
echo ""
echo "== ${WHITE}APT Index Refresh Test ${RESET}=="
echo "${WHITE}-----------------------------------${RESET}"

local status
if timeout --kill-after=5s 60s apt-get \
	-o Acquire::http::Timeout=5 \
	-o Acquire::https::Timeout=5 \
	-o Acquire::Retries=0 \
	-o APT::Update::Error-Mode=any \
	update; then
	printf 'APT indexes refreshed/updated.\n'
else
	status=$?
	case $status in
		124|137) fail "Indexes refresh timed out.(Exit Code: $status)." ;;
		*) fail "Indexes refresh failed (Exit Code: $status)." ;;
	esac
fi

work=$(mktemp -d) || fail 'Could not create Temp Directory.'
    mkdir -p "$work/archives/partial"
    if ((refresh)); then
        if ! apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=0 \
            -o Acquire::http::Timeout=5 -o Acquire::https::Timeout=5 update; then
            warn 'Indexes refresh failed. Could not generated report.'
            return 1
        fi
    else
        printf 'Local indexes are in use.\n'
    fi
    if ! apt-cache policy >"$work/policy" ||
        ! awk '$1 ~ /^[0-9]+$/ && $NF=="Packages" {found=1} END {exit !found}' "$work/policy"; then
        warn 'Index repo not found.'
        return 1
    fi
    printf 'APT Index Sources:\n'
    awk '$1 ~ /^[0-9]+$/ && $2 ~ /^(https?:|file:)/ {
        uri=$2; sub(/\/\/[^/]*@/, "//[hidden]@", uri)
        print "  " uri " " $3
    }' "$work/policy" | sort -u
pause
}

repo_test() {
local target measurement http first total bytes speed redirect attempt
local status=0
local -a speeds=()
local -a targets=(
'https://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.xz'
'https://archive.ubuntu.com/ubuntu/dists/noble-updates/main/binary-amd64/Packages.xz'
)
local max_size_mb=100
local max_time=120

echo ""
echo "== ${WHITE}Repository Access Test ${RESET}=="
echo "${WHITE}-----------------------------------${RESET}"

if ! command -v curl >/dev/null 2>&1; then
        printf 'WARNING: curl package is required.\n' >&2
        return 1
fi
for target in "${targets[@]}"; do
printf '\nTarget: %s\n' "$target"
speeds=()
for attempt in 1 2 3; do
if measurement=$(LC_ALL=C curl --disable --silent --show-error \
        --proto '=https' --connect-timeout 5 --max-time "$max_time" \
        --max-filesize "$((max_size_mb * 1000 * 1000))" \
        --output /dev/null \
        --write-out '%{http_code} %{time_starttransfer} %{time_total} %{size_download} %{speed_download} %{redirect_url}' -- "$target"); then
	read -r http first total bytes speed redirect <<<"$measurement"
fi
if [[ $http == 200 && $bytes =~ ^[1-9][0-9]*$ ]]; then
	speeds+=("$speed")
	printf '  %s. HTTP %s | First byte: %s sn | Total: %s sn | Data: %s byte\n' "$attempt" "$http" "$first" "$total" "$bytes"
elif [[ -n $redirect ]]; then
	printf '  %s. HTTP %s | Untracked forward: %s\n' "$attempt" "$http" "$redirect" >&2
	status=1
else
	printf '  %s. Measurement is invalid | HTTP %s | Data: %s byte\n' "$attempt" "$http" "$bytes" >&2
	status=1
fi
done
printf 'Successful Measurement: %s/3\n' "${#speeds[@]}"
if ((${#speeds[@]} > 0)); then
	printf '%s\n' "${speeds[@]}" | LC_ALL=C sort -n | LC_ALL=C awk '
	{ speed[NR] = $1 }
	END {
	if (NR % 2) {
		median = speed[(NR + 1) / 2]
	} else {
	median = (speed[NR / 2] + speed[NR / 2 + 1]) / 2
        }
	printf "Median Download Speed: %.2f Mbit/s\n", median * 8 / 1000000
	}
	'
fi
done
pause
return "$status"
}

internet_speed() {
local url="${1:-}"
local min_size_mb=1
local max_size_mb=26
local min_bytes=$((min_size_mb * 1000 * 1000))
local max_bytes=$((max_size_mb * 1000 * 1000))
local attempt measurement http bytes speed first total redirect
local -a speeds=()
local -a curl_opts=(
--disable --silent --show-error
--proto '=https'
--connect-timeout 5
--max-time 60
--max-filesize "$max_bytes"
--output /dev/null
--write-out '%{http_code} %{size_download} %{speed_download} %{time_starttransfer} %{time_total} %{redirect_url}'
)

echo ""
echo "== ${WHITE}Internet Download Test ${RESET}=="
echo "${WHITE}-----------------------------------${RESET}"

if [[ $url != https://* ]]; then
        printf 'USAGE: internet_speed HTTPS_TEST_FILE_URL\n' >&2
        return 2
fi

if ! command -v curl >/dev/null 2>&1; then
        printf 'WARNING: curl package is required.\n' >&2
        return 1
fi

printf 'Target: %s\n' "$url"

for attempt in 1 2 3; do
if ! measurement=$(LC_ALL=C curl "${curl_opts[@]}" -- "$url"); then
        printf '  %s. Request Failed.\n' "$attempt" >&2
        continue
fi

read -r http bytes speed first total redirect <<< "$measurement"

if [[ $http == 200 && $bytes =~ ^[0-9]+$ ]] &&
((bytes >= min_bytes && bytes <= max_bytes)); then
speeds+=("$speed")
printf '  %s. HTTP %s | First Byte: %s sn | Total: %s sn | Data: %s byte\n' "$attempt" "$http" "$first" "$total" "$bytes"
else
printf '  %s. Invalid Measurement | HTTP %s | Data: %s byte\n' "$attempt" "$http" "$bytes" >&2

if [[ -n $redirect ]]; then
printf '     Untraceable Forward: %s\n' "$redirect" >&2
fi
fi
done

printf 'Succcessfull Measurement: %s/3\n' "${#speeds[@]}"
((${#speeds[@]} > 0)) || return 1
printf '%s\n' "${speeds[@]}" | LC_ALL=C sort -n | LC_ALL=C awk '
{ speed[NR] = $1 }
END {
if (NR % 2) {
median = speed[(NR + 1) / 2]
} else {
median = (speed[NR / 2] + speed[NR / 2 + 1]) / 2
}
printf "Median Internet Download Speed: %.2f Mbit/s\n", median * 8 / 1000000
}
' || return 1
((${#speeds[@]} == 3))
pause
}

function read_input(){
local c
read -p "${BOLD}${WHITE}You can choose from the menu numbers${RESET} " c
case $c in
0)about_of ;;
1)check_indexes ;;
2)repo_test ;;
3)internet_speed $testfile_url ;;
99)exit 0 ;;
*)
echo "Please select from the menu numbers"
pause
esac
}

# CTRL+C, CTRL+Z
trap '' SIGINT SIGQUIT SIGTSTP

while true
do
clear
show_menu
read_input
done

