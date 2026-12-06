#!/bin/bash

# ---------------------------------------------------------
# CheckTheLinux
# This bash script checks Linux servers before updates and maintenance.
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
testfile_url="https://esmerkan.com/fileserver/linux-enterprise/download-testfile25MB.bin"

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
echo "  ________________________________________________________________________ "
echo "  ${BOLD}${CYAN}.:: CheckTheLinux ::."
echo "  Linux Server Update & Maintenance Analyzer${RESET}"
echo " |------------------------------------------------------------------------|"
echo " |    Update Control       |             Secure Update                    |"
echo " |------------------------------------------------------------------------|"
echo " | 1.Check Index           | 11.Debian Update | 21.Proxmox   Host Update  |"
echo " | 2.Repository Test       | 12.Ubuntu Update | 22.NextCloud Host Update  |"
echo " | 3.Download Speed Test   |                                              |"
echo " | 4.Internet Speed Test   |                                              |"
echo " |------------------------------------------------------------------------|"
echo " | 90.Help & Usage                                                        |"
echo "   ${BOLD}${RED}${UNDERLINE}99.Exit${RESET}                                "
echo "  _________________________________________________________________________"
echo ""
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    pause
}

detect_distro() {
if (( EUID != 0 )); then
	printf 'This operation requires root privileges. Run it with sudo.\n' >&2
	return 1
fi
if [[ -f /etc/os-release && -r /etc/os-release ]] && . /etc/os-release; then
    distro_id=${ID:-unknown}
    if [[ $distro_id == ubuntu || $distro_id == debian ]]; then
        arch=$(dpkg --print-architecture) || {
            printf 'Could not determine the package architecture.\n' >&2
            return 1
        }
	codename=${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}
	# RHEL, Rockey, Oracle Linux, Suse commands will be added later.
    else
	printf 'Distro is not supported (%s).\n' "$distro_id" >&2
	return 1
    fi
else
	printf 'Could not read distribution information from /etc/os-release.\n' >&2
	return 1
fi

printf '==%sDistro Info%s==\n' "$WHITE" "$RESET"
printf '%s-----------------------------------%s\n' "$WHITE" "$RESET"
printf 'Distro: %s | Codename: %s | Architecture: %s\n' "${PRETTY_NAME:-$distro_id}" "${codename:-unknown}" "$arch"
return 0
}

check_indexes() {
echo ""
if ! detect_distro; then
	read -r -n 1 -s -p 'Press any key to return to the main menu' || true
	printf '\n'
	return 0
fi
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

download_speed() {
required_packages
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
        printf 'USAGE: download_speed HTTPS_TEST_FILE_URL\n' >&2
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

internet_speed() {
required_packages
echo ""
echo "== ${WHITE}Internet Speed Test ${RESET}=="
echo "${WHITE}-----------------------------------${RESET}"
speedtest
echo ""
pause
}

ubuntu_upgrade() {
    export LC_ALL=C
    local min_system_mib=3072
    local min_boot_mib=300
    local max_load_per_cpu=0.80
    local update_timeout=120
    local path min_mib available_kib
    local load_5m cpu_count update_status
    local -a upgrade_opts=(--with-new-pkgs --no-remove)
    printf '\n== Ubuntu Packages Upgrade ==\n'
    if [[ ! -r /etc/os-release ]]; then
        printf 'ERROR: Distro info could not be read.\n' >&2
        return 1
    fi
    . /etc/os-release
    if [[ ${ID:-} != ubuntu ]]; then
        printf 'ERROR: This process for Ubuntu (%s).\n' \
            "${ID:-bilinmiyor}" >&2
        return 1
    fi
    if ((EUID != 0)); then
        printf 'ERROR: roo/sudo privileges are required.\n' >&2
        return 1
    fi
    printf 'Distro: %s\n' "${PRETTY_NAME:-Ubuntu}"
    printf '\n-- Disk Space --\n'
    for path in / /var /usr /boot; do
        min_mib=$min_system_mib
        if [[ $path == /boot ]]; then
            min_mib=$min_boot_mib
        fi
        if ! available_kib=$(df -k --output=avail -- "$path" | awk 'NR == 2 {print $1}') ||
            [[ ! $available_kib =~ ^[0-9]+$ ]]; then
            printf 'ERROR: Free space for %s could not be read.\n' "$path" >&2
            return 1
        fi
        printf '  %-5s %s MiB free | Min.: %s MiB\n' \
            "$path" "$((available_kib / 1024))" "$min_mib"
        if ((available_kib < min_mib * 1024)); then
            printf 'ERROR: Not enough free space for %s.\n' "$path" >&2
            return 1
        fi
    done
    printf '\n-- System Load --\n'
    if ! read -r _ load_5m _ < /proc/loadavg ||
        ! cpu_count=$(nproc) ||
        [[ ! $load_5m =~ ^[0-9]+([.][0-9]+)?$ ||
           ! $cpu_count =~ ^[1-9][0-9]*$ ]]; then
        printf 'ERROR: System load or number of CPUs could not be determined.\n' >&2
        return 1
    fi
    if ! awk -v load="$load_5m" -v cpus="$cpu_count" -v limit="$max_load_per_cpu" '
        BEGIN {
            printf "  5 min. load: %.2f | CPU: %d | Load limit: %.2f\n",
                   load, cpus, cpus * limit
            exit (load > cpus * limit)
        }
    '; then
        printf 'ERROR: System load threshold is too high. Process halted.\n' >&2
        return 1
    fi
    printf '\n-- APT Indexes Refreshing --\n'
    if timeout --kill-after=5s "$update_timeout" apt-get \
        -o Acquire::http::Timeout=15 \
        -o Acquire::https::Timeout=15 \
        -o Acquire::Retries=0 \
        -o APT::Update::Error-Mode=any \
        update; then
        printf 'APT Indexes Refreshed.\n'
    else
        update_status=$?
        case $update_status in
            124|137) printf 'ERROR: APT index refresh timed out.\n' >&2 ;;
            *) printf 'ERROR: APT index refresh is failed (code %s).\n' "$update_status" >&2 ;;
        esac
        return 1
    fi
    printf '\n-- Upgrade Simulate --\n'
    if ! apt-get -s "${upgrade_opts[@]}" upgrade; then
        printf 'ERROR: APT operation could not be determined.\n' >&2
        return 1
    fi
    printf '\n-- APT Package Upgrade --\n'
    apt-get "${upgrade_opts[@]}" -o APT::Get::Assume-Yes=false upgrade
echo ""
pause
}

required_packages() {
if ! [ -x "$(command -v curl)" ]; then
        apt-get -y install curl
fi
if ! [ -x "$(command -v speedtest)" ]; then
        apt-get -y install speedtest-cli
fi
if ! [ -x "$(command -v fzf)" ];then
        apt-get -y install fzf
fi
}

function read_input(){
local c
read -p "${BOLD}${WHITE}You can choose from the menu numbers${RESET} " c
case $c in
0)about_of ;;
1)check_indexes ;;
2)repo_test ;;
3)download_speed $testfile_url ;;
4)internet_speed ;;
5)ubuntu_upgrade ;;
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

