#!/usr/bin/env bash

################################################################################
# ratio-master - Torrent ratio tool via real HTTP tracker announces
#
# Usage: ratio-master.sh [OPTIONS] <file.torrent>
#
# Sends real HTTP announce requests to the tracker extracted from
# the .torrent file, reporting incremental upload values.
#
# License: MIT
################################################################################

set -euo pipefail

# Byte semantics everywhere: bencode lengths are in bytes, and multibyte
# locales break regex/substring matching on binary data (e.g. "pieces")
export LC_ALL=C

readonly VERSION="1.3.4"

################################################################################
# DEFAULT CONFIGURATION
################################################################################

readonly DEFAULT_SPEED=512                          # 512 KB/s

################################################################################
# GLOBAL VARIABLES
################################################################################

TORRENT_FILE=""
UPLOAD_SPEED=$DEFAULT_SPEED
UPLOADED=0
UPLOADED_SECONDS=0        # seconds of the simulation already in UPLOADED
DOWNLOADED=0
SIMULATION_START=0
DRY_RUN=false
VERBOSE=false
CLIENT="qbittorrent"
DNS_NAME=""               # resolver label for display (empty = system resolver)
DOH_URL=""                # DNS-over-HTTPS endpoint passed to curl --doh-url
DNS_CHECK=""              # after a network error: blocked | unresolved | ok
DNS_CHECK_IP=""           # address the system resolver gave for the tracker
DNS_TIP_SHOWN=false

INFO_HASH=""              # info_hash URL-encoded (%xx%xx...)
INFO_HASH_HEX=""          # info_hash in hex (for display)
PEER_ID=""                # peer_id URL-encoded
SESSION_KEY=""            # random key per session (tracker identification)
SESSION_PORT=0            # randomized port for this session
ANNOUNCE_INTERVAL=60      # interval between announces (updated by tracker)
LAST_ANNOUNCE_TIME=0      # epoch of last successful announce
readonly MIN_ANNOUNCE_INTERVAL=30  # never announce more often, whatever the tracker says
ANNOUNCE_RESULT=""        # OK | TRACKER_ERROR:<reason> | HTTP_ERROR:<code> | NETWORK_ERROR | INVALID_ANSWER
ANNOUNCE_ACCEPTED=false   # true once the tracker accepted an announce
ANNOUNCE_UPLOADED=0       # upload value sent with the last announce
REPORTED_UPLOADED=0       # upload value of the last announce the tracker accepted
WORK_DIR=""               # temporary files of this run, removed on exit

# Respect the NO_COLOR standard (https://no-color.org/)
# Capture env var BEFORE replacing it with our internal variable
_NO_COLOR_ENV="${NO_COLOR+set}"
NO_COLOR=false

# Color variables (initialized empty for set -u)
BOLD="" DIM="" RESET="" RED="" GREEN="" YELLOW="" BLUE="" CYAN=""

# Torrent information (filled by parse_torrent)
TORRENT_NAME=""
TORRENT_SIZE=""
TORRENT_PIECES=""
TORRENT_PIECE_LENGTH=""
TORRENT_TRACKER=""
TORRENT_COMMENT=""
INFO_START=0              # offset and length of the info dict in the file
INFO_LENGTH=0
INFO_V2_ONLY=false        # true without the hashes of the v1 format (BEP 52)
TRACKER_SHOWN=""          # tracker URL with its passkey hidden, for display
TRACKER_SECRETS=()        # the parts hidden

# Peer listener state
LISTENER_PID=""
LISTENER_TMPDIR=""
NC_CMD=""

# Download simulation state
LEFT=0
PEER_ID_HEX=""

################################################################################
# COLORS
################################################################################

setup_colors() {
    # If colors disabled, everything stays empty (already initialized)
    if [[ "$NO_COLOR" == true ]] || [[ ! -t 1 ]] || [[ -n "${_NO_COLOR_ENV:-}" ]]; then
        return
    fi

    # Enable colors
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    RESET=$'\033[0m'
    RED=$'\033[31m'
    GREEN=$'\033[32m'
    YELLOW=$'\033[33m'
    BLUE=$'\033[34m'
    CYAN=$'\033[36m'
}

################################################################################
# CLIENT PROFILES
################################################################################

get_client_name() {
    case "$CLIENT" in
        qbittorrent) echo "qBittorrent 4.6.2" ;;
        utorrent)    echo "uTorrent 3.3.2" ;;
    esac
}

get_client_user_agent() {
    case "$CLIENT" in
        qbittorrent) echo "qBittorrent/4.6.2" ;;
        utorrent)    echo "uTorrent/3320" ;;
    esac
}

get_client_reserved_bytes() {
    case "$CLIENT" in
        # qBittorrent: DHT + Extension Protocol (no Fast Extensions)
        qbittorrent) printf '\x00\x00\x00\x00\x00\x10\x00\x04' ;;
        # uTorrent: DHT + Extension Protocol + Fast Extensions
        utorrent)    printf '\x00\x00\x00\x00\x00\x10\x00\x05' ;;
    esac
}

################################################################################
# DNS PROFILES
################################################################################

# Select the resolver for tracker requests: a preset name or a DoH URL.
# Bypasses the system resolver (e.g. ISP DNS that blocks the tracker).
set_dns() {
    local dns_lower
    dns_lower=$(echo "$1" | tr '[:upper:]' '[:lower:]')
    case "$dns_lower" in
        system)
            DNS_NAME="" DOH_URL="" ;;
        cloudflare|cf)
            DNS_NAME="Cloudflare" DOH_URL="https://cloudflare-dns.com/dns-query" ;;
        google)
            DNS_NAME="Google" DOH_URL="https://dns.google/dns-query" ;;
        quad9)
            DNS_NAME="Quad9" DOH_URL="https://dns.quad9.net/dns-query" ;;
        https://*)
            DNS_NAME="$1" DOH_URL="$1" ;;
        *)
            error "Unknown DNS: $1 (supported: system, cloudflare, google, quad9, or a https:// DoH URL)" ;;
    esac
}

get_dns_name() {
    if [[ -n "$DOH_URL" ]]; then
        echo "${DNS_NAME} (DNS-over-HTTPS)"
    else
        echo "System resolver"
    fi
}

# host[:port] of the tracker, without the user:password some URLs carry
get_tracker_authority() {
    local authority="${TORRENT_TRACKER#*://}"
    authority="${authority%%[/?#]*}"
    echo "${authority##*@}"
}

get_tracker_host() {
    local authority
    authority=$(get_tracker_authority)
    if [[ "$authority" == "["* ]]; then
        echo "${authority%%]*}]"  # IPv6
    else
        echo "${authority%%:*}"
    fi
}

################################################################################
# PASSKEYS
################################################################################

# A private tracker's URL holds the user's passkey, in its path or its query.
# Sets TRACKER_SHOWN to the URL with every part that could be one hidden, and
# TRACKER_SECRETS to those parts.
hide_passkey() {
    TRACKER_SHOWN="" TRACKER_SECRETS=()
    [[ -n "$TORRENT_TRACKER" ]] || return 0

    local scheme="" rest="$TORRENT_TRACKER" query="" path="" part shown=""
    if [[ "$rest" == *://* ]]; then
        scheme="${rest%%://*}://"
        rest="${rest#*://}"
    fi
    rest="${rest%%#*}"
    if [[ "$rest" == *"?"* ]]; then
        query="${rest#*\?}"
        rest="${rest%%\?*}"
    fi
    if [[ "$rest" == */* ]]; then
        path="${rest#*/}/"
        rest="${rest%%/*}"
    fi
    if [[ "$rest" == *@* ]]; then
        part="${rest%@*}"
        TRACKER_SECRETS+=("$part" "${part%%:*}" "${part#*:}")
        rest="***@${rest##*@}"
    fi

    # Only the usual words of a tracker's path are known not to be a passkey
    while [[ -n "$path" ]]; do
        part="${path%%/*}"
        path="${path#*/}"
        case "$(printf '%s' "$part" | tr '[:upper:]' '[:lower:]')" in
            ""|announce|announce.php|ann|scrape|tracker|tracker.php|bt) ;;
            *) TRACKER_SECRETS+=("$part"); part="***" ;;
        esac
        shown+="/${part}"
    done

    if [[ -n "$query" ]]; then
        shown+="?"
        query+="&"
        while [[ -n "$query" ]]; do
            part="${query%%&*}"
            query="${query#*&}"
            if [[ "$part" == *=* ]]; then
                TRACKER_SECRETS+=("${part#*=}")
                part="${part%%=*}=***"
            elif [[ -n "$part" ]]; then
                TRACKER_SECRETS+=("$part")
                part="***"
            fi
            shown+="${part}${query:+&}"
        done
    fi
    TRACKER_SHOWN="${scheme}${rest}${shown}"
}

# A text from the torrent or the tracker, with the passkey hidden if it repeats it
redact() {
    local text="$1" secret
    for secret in ${TRACKER_SECRETS[@]+"${TRACKER_SECRETS[@]}"}; do
        # Shorter ones are not passkeys, and would hide parts of ordinary words
        [[ ${#secret} -ge 4 ]] && text="${text//"$secret"/***}"
    done
    printf '%s' "$text"
}

# After a network error with the system resolver, look at what it returns
# for the tracker: ISP blocks answer a loopback/null address or nothing
check_system_dns() {
    if [[ -n "$DNS_CHECK" || -n "$DOH_URL" ]]; then
        return 0
    fi
    local tracker_root trace
    tracker_root="${TORRENT_TRACKER%%://*}://$(get_tracker_authority)"
    trace=$(curl -sv --max-time 5 -o /dev/null "${tracker_root}/" 2>&1) || true

    # "*   Trying [::1]:443..." or "*   Trying 127.0.0.1:443..."
    DNS_CHECK_IP=$(echo "$trace" | sed -nE \
        -e 's/^\* +Trying \[([0-9a-fA-F:.]+)\].*/\1/p' \
        -e 's/^\* +Trying ([0-9.]+).*/\1/p' | head -n 1) || true

    if [[ "$trace" == *"Could not resolve host"* ]]; then
        DNS_CHECK="unresolved"
    else
        case "$DNS_CHECK_IP" in
            127.*|0.0.0.0|::1|::) DNS_CHECK="blocked" ;;
            *)                    DNS_CHECK="ok" ;;
        esac
    fi
    verbose "System DNS check: ${DNS_CHECK} (${DNS_CHECK_IP:-no address})"
}

# Explain a DNS block once, with the option to get around it
show_dns_tip() {
    [[ "$DNS_TIP_SHOWN" == true ]] && return 0
    local host
    host=$(get_tracker_host)
    case "$DNS_CHECK" in
        blocked)
            echo "  ${BOLD}${YELLOW}It doesn't work: your DNS resolves ${host} to ${DNS_CHECK_IP},${RESET}"
            echo "  ${BOLD}${YELLOW}so the tracker is probably blocked by your ISP.${RESET}"
            ;;
        unresolved)
            echo "  ${BOLD}${YELLOW}It doesn't work: your DNS could not resolve ${host}.${RESET}"
            echo "  ${BOLD}${YELLOW}If your ISP blocks the tracker, a different DNS will fix it.${RESET}"
            ;;
        *)
            return 0
            ;;
    esac
    echo "  ${BOLD}I recommend the --dns option, e.g.:${RESET}"
    echo "    ratio-master --dns cloudflare <file.torrent>   (or: google, quad9)"
    DNS_TIP_SHOWN=true
}

################################################################################
# SIGNAL HANDLING
################################################################################

cleanup() {
    # Kill peer listener if running
    if [[ -n "${LISTENER_PID:-}" ]]; then
        kill "$LISTENER_PID" 2>/dev/null || true
        wait "$LISTENER_PID" 2>/dev/null || true
        LISTENER_PID=""
    fi
    if [[ -n "${LISTENER_TMPDIR:-}" && -d "${LISTENER_TMPDIR:-}" ]]; then
        rm -rf "$LISTENER_TMPDIR"
        LISTENER_TMPDIR=""
    fi
    if [[ -n "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
        WORK_DIR=""
    fi
    # Restore cursor if interactive terminal
    if [[ -t 1 ]]; then
        printf '\033[?25h' 2>/dev/null || :
    fi
}

trap cleanup EXIT
# A trap that doesn't exit would let the script carry on after Ctrl+C
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

################################################################################
# UTILITIES
################################################################################

error() {
    setup_colors
    echo "${RED}ERROR:${RESET} $*" >&2
    exit 1
}

verbose() {
    if [[ "$VERBOSE" == true ]]; then
        echo "${DIM}[DEBUG] $*${RESET}" >&2
    fi
}

# Unit conversion with decimal precision
format_size() {
    local bytes=$1

    if [[ $bytes -lt 1024 ]]; then
        echo "${bytes} B"
        return
    fi

    awk -v b="$bytes" 'BEGIN {
        split("KB MB GB TB", units, " ")
        val = b
        idx = 0
        while (val >= 1024 && idx < 3) {
            val = val / 1024
            idx++
        }
        if (val == int(val)) {
            printf "%d %s\n", val, units[idx]
        } else {
            printf "%.1f %s\n", val, units[idx]
        }
    }'
}

# Seconds to readable format conversion
format_duration() {
    local seconds=$1

    if [[ $seconds -lt 60 ]]; then
        echo "${seconds}s"
    elif [[ $seconds -lt 3600 ]]; then
        local mins=$((seconds / 60))
        local secs=$((seconds % 60))
        echo "${mins}m${secs}s"
    else
        local hours=$((seconds / 3600))
        local mins=$(( (seconds % 3600) / 60 ))
        echo "${hours}h${mins}m"
    fi
}

################################################################################
# DEPENDENCY CHECK
################################################################################

check_dependencies() {
    local missing=()

    if ! command -v curl &>/dev/null; then
        missing+=("curl")
    fi

    # Need either shasum or openssl for the info_hash
    if ! command -v shasum &>/dev/null && ! command -v openssl &>/dev/null; then
        missing+=("shasum or openssl")
    fi

    if [[ ${#missing[@]} -gt 0 ]]; then
        error "Missing required dependencies: ${missing[*]}"
    fi

    # --doh-url needs curl 7.62+
    if [[ -n "$DOH_URL" ]]; then
        local curl_version major minor
        curl_version=$(curl --version | awk 'NR == 1 { print $2 }')
        major="${curl_version%%.*}"
        minor="${curl_version#*.}"
        minor="${minor%%.*}"
        if [[ "$major" -lt 7 || ( "$major" -eq 7 && "$minor" -lt 62 ) ]]; then
            error "Option --dns requires curl 7.62 or newer (found ${curl_version})"
        fi
    fi

    # Detect netcat for peer listener (optional but recommended)
    if command -v nc &>/dev/null; then
        NC_CMD="nc"
    elif command -v ncat &>/dev/null; then
        NC_CMD="ncat"
    fi
}

################################################################################
# HELP AND VERSION
################################################################################

show_version() {
    echo "ratio-master ${VERSION}"
}

show_help() {
    cat << 'EOF'
SYNOPSIS
    ratio-master.sh [OPTIONS] <file.torrent>

DESCRIPTION
    Sends real HTTP announce requests to the tracker extracted
    from the .torrent file, reporting incremental upload values.

ARGUMENTS
    <file.torrent>
        Torrent file to analyze (required)

OPTIONS
    -c, --client <name>
        BitTorrent client to emulate
        Supported: qbittorrent (qb), utorrent (ut)
        Default: qbittorrent

    -d, --dns <name|url>
        DNS resolver for tracker requests (DNS-over-HTTPS), useful
        when your ISP's DNS blocks the tracker
        Supported: system, cloudflare (cf), google, quad9,
        or any https:// DoH URL
        Default: system

    -s, --speed <KB/s>
        Upload speed in kilobytes per second
        Default: 512 KB/s

    --dry-run
        Display information without sending any announce

    --no-color
        Disable colored output

    -v, --verbose
        Enable verbose mode for debugging. The tracker's passkey is
        hidden, as everywhere else

    -V, --version
        Display version

    -h, --help
        Display this help

EXAMPLES
    # Announce with default speed (512 KB/s), runs until Ctrl+C
    ratio-master.sh my-file.torrent

    # Announce with custom speed (1 MB/s)
    ratio-master.sh --speed 1024 my-file.torrent

    # Emulate uTorrent instead of qBittorrent
    ratio-master.sh --client utorrent my-file.torrent

    # Resolve the tracker through Cloudflare instead of the ISP's DNS
    ratio-master.sh --dns cloudflare my-file.torrent

    # Display info only
    ratio-master.sh --dry-run my-file.torrent

RATIO CALCULATION
    Ratio = Uploaded / Downloaded
    - Ratio < 1.0  : You still need to upload
    - Ratio = 1.0  : You've given back as much as you received
    - Ratio > 1.0  : You're a good community member!

    The final ratio counts what the tracker accepted. An upload value is
    sent in steps of 16 KB, like the emulated clients do.

EXIT CODE
    0  the tracker accepted the announces, the last one included
    1  an invalid torrent or option, no announce accepted, or the last
       one (the total) not accepted

NOTE
    This tool sends real HTTP requests to the tracker.
    Use responsibly and only on trackers you are authorized to use.

EOF
}

################################################################################
# BENCODE PARSING (TORRENT FORMAT)
################################################################################

# Read a bencoded dictionary (a torrent, a tracker's answer) and print the
# values asked for, one per line: "path=s<octal escapes>" or "path=i<digits>".
# A path is the keys that lead to the value ("info/piece length", "*" for a
# list's items), so the same text inside a name or a comment is never taken for
# it. Also printed: "info=<offset> <length>", and "trailing=1" when something
# follows the dictionary. Fails unless the dictionary is well formed and whole.
#
# The bytes go through od and awk: bash drops null bytes, and is too slow to
# walk a file of several MB. Strings nobody asked for are skipped line by line.
read_bencode() {
    local file="$1" wanted="$2"
    od -An -v -tu1 "$file" | awk -v wanted="|${wanted}|" '
        function fail() { bad = 1; exit 1 }
        function path(    i, p) {
            p = key[1]
            for (i = 2; i <= depth; i++) p = p "/" key[i]
            return p
        }
        function is_wanted(p) {
            return index(wanted, "|" p "|") || (p ~ /^info\/file tree\/.*\/\/length$/ && index(wanted, "|info/file tree|"))
        }
        function value_done() {
            if (depth == 0) finished = 1
            else if (type[depth] == "d") want_key[depth] = 1
        }
        function open_container(t) {
            if (depth > 0 && path() == "info") {
                if (t != "d" || info_seen++) fail()
                info_start = pos
            }
            depth++
            type[depth] = t
            want_key[depth] = (t == "d")
            key[depth] = (t == "l") ? "*" : ""
        }
        function close_container() {
            # A key without its value
            if (type[depth] == "d" && !want_key[depth]) fail()
            depth--
            if (depth > 0 && path() == "info") printf "info=%.0f %.0f\n", info_start, pos - info_start + 1
            value_done()
        }
        function string_done() {
            if (reading_key) {
                key[depth] = text
                want_key[depth] = 0
            } else {
                if (depth > 0 && path() == "info") fail()
                if (capture) print path() "=s" text
                value_done()
            }
            state = ""
        }
        {
            # A whole line inside a string nobody asked for
            if (state == "string" && !capture && !reading_key && left > 16) { left -= 16; pos += 16; next }
            for (i = 1; i <= NF; i++) {
                c = $i + 0
                if (finished) {
                    if (c != 10 && c != 13 && c != 32) trailing = 1
                } else if (state == "string") {
                    if (reading_key) {
                        # Printable, and no "/", "*" or "=": a key cannot pass for
                        # a path, nor for the end of one
                        if (length(text) < 256) text = text ((c >= 32 && c < 127 && c != 47 && c != 42 && c != 61) ? sprintf("%c", c) : "?")
                    } else if (capture && c >= 32 && c != 127) {
                        text = text sprintf("\\0%03o", c)
                    }
                    if (--left == 0) string_done()
                } else if (state == "length") {
                    if (c >= 48 && c <= 57) {
                        left = left * 10 + c - 48
                        if (left > 999999999) fail()
                    } else if (c == 58) {
                        state = "string"
                        text = ""
                        reading_key = (type[depth] == "d" && want_key[depth])
                        capture = (!reading_key && is_wanted(path()))
                        # The hashes of the pieces: their length says enough
                        if (!reading_key && path() == "info/pieces") printf "info/pieces=n%.0f\n", left
                        if (left == 0) string_done()
                    } else fail()
                } else if (state == "integer") {
                    if (c == 101) {
                        if (number !~ /^-?[0-9]+$/) fail()
                        if (path() == "info") fail()
                        if (is_wanted(path())) printf "%s=i%s\n", path(), number
                        state = ""
                        value_done()
                    } else if (c == 45 || (c >= 48 && c <= 57)) {
                        number = number sprintf("%c", c)
                    } else fail()
                } else if (depth == 0 && c != 100) {
                    fail()
                } else if (c >= 48 && c <= 57) {
                    state = "length"
                    left = c - 48
                } else if (c == 101) {
                    close_container()
                } else if (depth > 0 && type[depth] == "d" && want_key[depth]) {
                    fail()
                } else if (c == 105) {
                    state = "integer"
                    number = ""
                } else if (c == 108) {
                    open_container("l")
                } else if (c == 100) {
                    open_container("d")
                } else fail()
                pos++
            }
        }
        END {
            if (bad || !finished) exit 1
            if (trailing) print "trailing=1"
        }'
}

# Parse the torrent file
parse_torrent() {
    local torrent_file="$1"

    verbose "Parsing torrent file: $torrent_file"

    if [[ ! -f "$torrent_file" ]]; then
        error "Torrent file does not exist: $torrent_file"
    fi

    if [[ ! -r "$torrent_file" ]]; then
        error "Torrent file is not readable: $torrent_file"
    fi

    # Verify bencode signature (must start with 'd')
    local first_byte
    first_byte=$(LC_ALL=C head -c1 "$torrent_file" | tr -d '\0')
    if [[ "$first_byte" != "d" ]]; then
        error "File does not appear to be a valid torrent file"
    fi

    verbose "Parsing bencode"
    local parsed
    parsed=$(read_bencode "$torrent_file" \
        "announce|comment|info/name|info/length|info/files/*/length|info/file tree|info/piece length") \
        || error "Torrent file is damaged or incomplete"

    # The first value counts where a key is there twice. Line breaks and escape
    # sequences are already out of the texts: they come from whoever made the
    # torrent, and are shown on the terminal.
    local field value single="" files="" tree="" tree_sizes=() pieces=0
    while IFS='=' read -r field value; do
        # A size of more than 15 digits is no size, and would overflow the sum
        case "$field" in
            info/length|info/files/*|"info/file tree/"*|"info/piece length")
                [[ "$value" =~ ^i[0-9]{1,15}$ ]] || error "Torrent file is damaged: ${field} is not a size" ;;
        esac
        case "$field" in
            info)                [[ $INFO_LENGTH -gt 0 ]] || { INFO_START="${value% *}"; INFO_LENGTH="${value#* }"; } ;;
            info/name)           [[ -n "$TORRENT_NAME" || "$value" != s* ]] || printf -v TORRENT_NAME '%b' "${value#s}" ;;
            announce)            [[ -n "$TORRENT_TRACKER" || "$value" != s* ]] || printf -v TORRENT_TRACKER '%b' "${value#s}" ;;
            comment)             [[ -n "$TORRENT_COMMENT" || "$value" != s* ]] || printf -v TORRENT_COMMENT '%b' "${value#s}" ;;
            info/pieces)         pieces="${value#n}" ;;
            info/length)         [[ -n "$single" ]] || single=$((10#${value#i})) ;;
            info/files/*)        files=$((${files:-0} + 10#${value#i})) ;;
            "info/file tree/"*)  tree=$((${tree:-0} + 10#${value#i})); tree_sizes+=("$((10#${value#i}))") ;;
            "info/piece length") [[ -n "$TORRENT_PIECE_LENGTH" ]] || TORRENT_PIECE_LENGTH=$((10#${value#i})) ;;
        esac
    done <<< "$parsed"

    if [[ $INFO_LENGTH -eq 0 ]]; then
        error "No info dict found in torrent file"
    fi
    if [[ "${TORRENT_PIECE_LENGTH:-0}" -eq 0 ]]; then
        error "Torrent file is damaged: its info dict has no piece length"
    fi
    # One 20-byte hash per piece, except in a torrent of the v2 format alone
    if [[ $((pieces % 20)) -ne 0 ]] || [[ $pieces -eq 0 && -z "$tree" ]]; then
        error "Torrent file is damaged: its info dict has no piece hashes"
    fi
    [[ $pieces -ne 0 ]] || INFO_V2_ONLY=true
    TORRENT_SIZE="${single:-${files:-${tree:-0}}}"

    # Default value if empty
    if [[ -z "$TORRENT_NAME" ]]; then
        TORRENT_NAME="${torrent_file##*/}"
        TORRENT_NAME="${TORRENT_NAME%.torrent}"
    fi

    # Calculate number of pieces
    if [[ "$TORRENT_SIZE" =~ ^[0-9]+$ && "$TORRENT_SIZE" -gt 0 ]]; then
        TORRENT_PIECES=$(( (TORRENT_SIZE + TORRENT_PIECE_LENGTH - 1) / TORRENT_PIECE_LENGTH ))
        # In the v2 format each file begins on a piece of its own (BEP 52)
        if [[ "$INFO_V2_ONLY" == true ]]; then
            TORRENT_PIECES=0
            for value in "${tree_sizes[@]}"; do
                TORRENT_PIECES=$(( TORRENT_PIECES + (value + TORRENT_PIECE_LENGTH - 1) / TORRENT_PIECE_LENGTH ))
            done
        fi
    else
        TORRENT_SIZE="0"
        TORRENT_PIECES="?"
    fi

    # A scheme is case-insensitive, unlike the path: HTTP:// is http://
    if [[ "$TORRENT_TRACKER" == *://* ]]; then
        TORRENT_TRACKER="$(printf '%s' "${TORRENT_TRACKER%%://*}" | tr '[:upper:]' '[:lower:]')://${TORRENT_TRACKER#*://}"
    fi
    hide_passkey

    verbose "Name: $TORRENT_NAME"
    verbose "Size: $TORRENT_SIZE bytes"
    verbose "Pieces: $TORRENT_PIECES"
    verbose "Tracker: $TRACKER_SHOWN"
}

################################################################################
# INFO HASH & PEER ID
################################################################################

compute_info_hash() {
    local torrent_file="$1"

    # Where the info dict is: parse_torrent read it from the file's structure
    local info_start=$INFO_START info_len=$INFO_LENGTH
    verbose "Computing info_hash (info dict: offset=$info_start length=$info_len)"

    # Extract info dict bytes and hash them: SHA1, or for a v2-only torrent the
    # first 20 bytes of the SHA-256 (what trackers and peers know it by, BEP 52)
    local algorithm=1 hash_hex
    [[ "$INFO_V2_ONLY" == false ]] || algorithm=256
    if command -v shasum &>/dev/null; then
        hash_hex=$(dd if="$torrent_file" bs=1 skip="$info_start" count="$info_len" 2>/dev/null | shasum -a "$algorithm" | cut -c1-40)
    else
        hash_hex=$(dd if="$torrent_file" bs=1 skip="$info_start" count="$info_len" 2>/dev/null | openssl dgst "-sha${algorithm}" -r | cut -c1-40)
    fi

    INFO_HASH_HEX="$hash_hex"

    # URL-encode like uTorrent: alphanumeric bytes stay as ASCII chars,
    # everything else is percent-encoded (%xx lowercase)
    INFO_HASH=""
    local i byte_val
    for (( i=0; i<${#hash_hex}; i+=2 )); do
        byte_val=$((16#${hash_hex:$i:2}))
        if (( (byte_val >= 48 && byte_val <= 57) ||
              (byte_val >= 65 && byte_val <= 90) ||
              (byte_val >= 97 && byte_val <= 122) )); then
            # ASCII letter or digit — keep as-is
            INFO_HASH+=$(printf '%b' "\\$(printf '%03o' "$byte_val")")
        else
            INFO_HASH+="%${hash_hex:$i:2}"
        fi
    done

    verbose "info_hash (hex): $INFO_HASH_HEX"
    verbose "info_hash (url): $INFO_HASH"
}

generate_peer_id() {
    case "$CLIENT" in
        qbittorrent)
            # qBittorrent 4.6.2 peer_id: -qB4620-<12 random hex chars as ASCII>
            local rand12
            rand12=$(LC_ALL=C head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 12)
            # "-qB4620-" = 2d 71 42 34 36 32 30 2d
            PEER_ID_HEX="2d7142343632302d"
            local i ch
            for (( i=0; i<${#rand12}; i++ )); do
                ch="${rand12:$i:1}"
                PEER_ID_HEX+=$(printf '%02x' "'$ch")
            done
            PEER_ID="-qB4620-${rand12}"
            ;;
        utorrent)
            # uTorrent 3.3.2 peer_id: -UT3320-<\x18><w><10 random bytes>
            # "-UT3320-" = 2d 55 54 33 33 32 30 2d, \x18 = 18, "w" = 77
            local random_hex
            random_hex=$(LC_ALL=C head -c 10 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 20)
            PEER_ID_HEX="2d5554333332302d1877${random_hex}"
            PEER_ID="-UT3320-%18w"
            local i
            for (( i=0; i<${#random_hex}; i+=2 )); do
                PEER_ID+="%${random_hex:$i:2}"
            done
            ;;
    esac

    verbose "peer_id (hex): $PEER_ID_HEX"
    verbose "peer_id (url): $PEER_ID"
}

generate_session_key() {
    case "$CLIENT" in
        qbittorrent)
            # qBittorrent uses 8-char lowercase hex key
            SESSION_KEY=$(LC_ALL=C head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 8)
            ;;
        utorrent)
            # uTorrent uses 8-char uppercase hex key
            SESSION_KEY=$(LC_ALL=C head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 8 | tr 'a-f' 'A-F')
            ;;
    esac
    verbose "session key: $SESSION_KEY"
}

generate_session_port() {
    # Random port in typical BT client range
    SESSION_PORT=$(( 10000 + (RANDOM % 55000) ))
    verbose "session port: $SESSION_PORT"
}

# Round value to nearest multiple of denominator (like real BT clients)
# BT clients round uploaded to 16KB (0x4000) boundaries
round_to_boundary() {
    local value=$1
    local boundary=$2
    echo $(( boundary * (value / boundary) ))
}

# Return a randomized speed value that varies ±30% around target
# Uses bash $RANDOM (0-32767) to avoid subshell forks
randomize_speed() {
    local target=$1
    # Map $RANDOM (0-32767) to -300..+300 (representing -30.0% to +30.0%)
    local deviation=$(( (RANDOM % 601) - 300 ))
    # Apply deviation: target * (1000 + deviation) / 1000
    local result=$(( target * (1000 + deviation) / 1000 ))
    [[ $result -lt 1 ]] && result=1
    echo "$result"
}

################################################################################
# PEER LISTENER (BitTorrent protocol on announced port)
################################################################################

create_bt_handshake() {
    local outfile="$1"
    # BT handshake: \x13 + "BitTorrent protocol" + reserved(8) + info_hash(20) + peer_id(20)
    {
        printf '\x13BitTorrent protocol'
        get_client_reserved_bytes
        # info_hash as raw bytes
        local i
        for (( i=0; i<${#INFO_HASH_HEX}; i+=2 )); do
            printf '%b' "\\x${INFO_HASH_HEX:$i:2}"
        done
        # peer_id as raw bytes
        for (( i=0; i<${#PEER_ID_HEX}; i+=2 )); do
            printf '%b' "\\x${PEER_ID_HEX:$i:2}"
        done
    } > "$outfile"
}

create_bt_bitfield() {
    local outfile="$1"
    local num_pieces="${2:-0}"
    [[ "$num_pieces" == "?" || "$num_pieces" -le 0 ]] && return 0

    local bitfield_len=$(( (num_pieces + 7) / 8 ))
    local msg_len=$(( 1 + bitfield_len ))
    {
        # Message length (4 bytes big-endian)
        printf '%b' "\\x$(printf '%02x' $(( (msg_len >> 24) & 0xFF )))"
        printf '%b' "\\x$(printf '%02x' $(( (msg_len >> 16) & 0xFF )))"
        printf '%b' "\\x$(printf '%02x' $(( (msg_len >> 8) & 0xFF )))"
        printf '%b' "\\x$(printf '%02x' $(( msg_len & 0xFF )))"
        # Message ID = 5 (bitfield)
        printf '\x05'
        # All pieces present (0xFF bytes)
        local full_bytes=$(( num_pieces / 8 ))
        local remaining_bits=$(( num_pieces % 8 ))
        local j
        for (( j=0; j<full_bytes; j++ )); do
            printf '\xff'
        done
        # Last partial byte
        if [[ $remaining_bits -gt 0 ]]; then
            local last_byte=$(( (0xFF << (8 - remaining_bits)) & 0xFF ))
            printf '%b' "\\x$(printf '%02x' "$last_byte")"
        fi
    } >> "$outfile"
}

start_peer_listener() {
    if [[ -z "$NC_CMD" ]]; then
        verbose "No netcat found, peer listener disabled (tracker may reject announces)"
        return 0
    fi

    LISTENER_TMPDIR=$(mktemp -d "$WORK_DIR/listener.XXXXXX")
    create_bt_handshake "$LISTENER_TMPDIR/response"
    create_bt_bitfield "$LISTENER_TMPDIR/response" "$TORRENT_PIECES"

    # Append unchoke message (id=1): signal willingness to upload
    {
        printf '\x00\x00\x00\x01'  # length = 1
        printf '\x01'              # id = 1 (unchoke)
    } >> "$LISTENER_TMPDIR/response"

    # Background listener loop: accept connections, send BT handshake+bitfield
    # nc runs in the background so the trap can kill it: otherwise it
    # outlives the script, still listening on the port
    (
        nc_pid=""
        trap 'kill "$nc_pid" 2>/dev/null; exit 0' TERM INT
        while true; do
            "$NC_CMD" -l "$SESSION_PORT" < "$LISTENER_TMPDIR/response" >/dev/null 2>&1 &
            nc_pid=$!
            wait "$nc_pid" || true
            sleep 0.2
        done
    ) &
    LISTENER_PID=$!
    disown "$LISTENER_PID" 2>/dev/null || true

    verbose "Peer listener active on port $SESSION_PORT (PID: $LISTENER_PID)"
}

stop_peer_listener() {
    if [[ -n "${LISTENER_PID:-}" ]]; then
        kill "$LISTENER_PID" 2>/dev/null || true
        wait "$LISTENER_PID" 2>/dev/null || true
        LISTENER_PID=""
    fi
    if [[ -n "${LISTENER_TMPDIR:-}" && -d "${LISTENER_TMPDIR:-}" ]]; then
        rm -rf "$LISTENER_TMPDIR"
        LISTENER_TMPDIR=""
    fi
}

################################################################################
# TRACKER COMMUNICATION
################################################################################

# Sets ANNOUNCE_RESULT (and ANNOUNCE_INTERVAL on success).
# Must not be called in a subshell, or those updates are lost.
send_announce() {
    local event="${1:-}"
    ANNOUNCE_RESULT=""

    if [[ -z "$TORRENT_TRACKER" ]]; then
        verbose "No tracker URL, skipping announce"
        return 1
    fi

    # Round uploaded to 16KB boundary like real BT clients
    local rounded_uploaded
    if [[ $UPLOADED -gt 0 ]]; then
        rounded_uploaded=$(round_to_boundary "$UPLOADED" 16384)
    else
        rounded_uploaded=0
    fi

    # Round downloaded to 16KB boundary
    local rounded_downloaded
    ANNOUNCE_UPLOADED=$rounded_uploaded

    if [[ $DOWNLOADED -gt 0 ]]; then
        rounded_downloaded=$(round_to_boundary "$DOWNLOADED" 16384)
    else
        rounded_downloaded=0
    fi

    # Build query with client-specific parameter order and values
    local url="" separator="?"
    [[ "$TORRENT_TRACKER" == *"?"* ]] && separator="&"
    url+="info_hash=${INFO_HASH}"
    url+="&peer_id=${PEER_ID}"
    url+="&port=${SESSION_PORT}"
    url+="&uploaded=${rounded_uploaded}"
    url+="&downloaded=${rounded_downloaded}"
    url+="&left=${LEFT}"
    url+="&corrupt=0"
    url+="&key=${SESSION_KEY}"
    if [[ -n "$event" ]]; then
        url+="&event=${event}"
    fi

    local numwant
    case "$CLIENT" in
        qbittorrent)
            # qBittorrent always requests 100 peers
            numwant=100
            url+="&numwant=${numwant}"
            url+="&compact=1"
            url+="&no_peer_id=1"
            url+="&supportcrypto=1"
            url+="&redundant=0"
            ;;
        utorrent)
            # uTorrent varies numwant: more during download, fewer when seeding
            if [[ "$LEFT" -gt 0 ]]; then
                numwant=200
            else
                numwant=$((50 + RANDOM % 151))
            fi
            url+="&numwant=${numwant}"
            url+="&compact=1"
            url+="&no_peer_id=1"
            ;;
    esac

    verbose "Announce URL: ${TRACKER_SHOWN}${separator}${url}"
    url="${TORRENT_TRACKER}${separator}${url}"

    # In the run's own directory: a request cut short leaves nothing behind
    local tmpfile
    tmpfile=$(mktemp "$WORK_DIR/answer.XXXXXX")

    # The host alone for the Host header
    local tracker_host
    tracker_host=$(get_tracker_authority)

    local http_code user_agent
    user_agent=$(get_client_user_agent)
    local dns_args=()
    if [[ -n "$DOH_URL" ]]; then
        dns_args=(--doh-url "$DOH_URL")
    fi
    # Client-specific headers; --header "Accept:" removes curl's default Accept: */* header
    # --http1.1: real clients never negotiate HTTP/2 with HTTPS trackers
    # (empty-array expansion guarded for set -u on bash < 4.4)
    # The goodbye must not hold the exit back when the tracker is unreachable
    local max_time=30
    [[ "$event" == "stopped" ]] && max_time=10
    # The URL goes to curl's input, not to its arguments: it holds the passkey,
    # and any program of the machine can list the arguments of another
    url="${url//\\/\\\\}"
    url="${url//\"/\\\"}"
    http_code=$(printf 'url = "%s"\n' "$url" | curl --globoff --silent --max-time "$max_time" --compressed --http1.1 \
        ${dns_args[@]+"${dns_args[@]}"} \
        --header "Host: ${tracker_host}" \
        --header "User-Agent: ${user_agent}" \
        --header "Accept-Encoding: gzip" \
        --header "Accept:" \
        --output "$tmpfile" --write-out '%{http_code}' --config - 2>/dev/null) || {
        rm -f "$tmpfile"
        verbose "Network error during announce"
        ANNOUNCE_RESULT="NETWORK_ERROR"
        return 0
    }

    if [[ "$http_code" -ne 200 ]]; then
        rm -f "$tmpfile"
        verbose "HTTP error: $http_code"
        ANNOUNCE_RESULT="HTTP_ERROR:${http_code}"
        return 0
    fi

    parse_tracker_response "$tmpfile"
    rm -f "$tmpfile"
}

parse_tracker_response() {
    local response_file="$1"

    # A block page, a login page or an empty body also come with HTTP 200, and
    # some of them begin like a dictionary ("denied")
    local fields field value reason="" interval="" known=false
    fields=$(read_bencode "$response_file" "failure reason|interval|complete|peers|peers6") || fields="invalid"
    while IFS='=' read -r field value; do
        case "$field" in
            "failure reason")          [[ "$value" != s* ]] || { printf -v reason '%b' "${value#s}"; reason="${reason:-no reason given}"; } ;;
            interval)                  [[ ! "$value" =~ ^i[0-9]+$ ]] || { interval="${value#i}"; known=true; } ;;
            complete)                  [[ ! "$value" =~ ^i[0-9]+$ ]] || known=true ;;
            peers|peers6)              [[ "$value" != s* ]] || known=true ;;
            "peers/*"*)                known=true ;;
            invalid|trailing)          known=false; reason=""; break ;;
        esac
    done <<< "$fields"

    # Check for failure reason
    if [[ -n "$reason" ]]; then
        reason=$(redact "$reason")
        verbose "Tracker failure: $reason"
        ANNOUNCE_RESULT="TRACKER_ERROR:${reason}"
        return 0
    fi

    if [[ "$known" == false ]]; then
        verbose "Not a tracker answer: $(redact "$(head -c 80 "$response_file" | tr -d '[:cntrl:]')")"
        ANNOUNCE_RESULT="INVALID_ANSWER"
        return 0
    fi

    if [[ -n "$interval" ]]; then
        ANNOUNCE_INTERVAL="$interval"
        [[ ${#ANNOUNCE_INTERVAL} -le 6 ]] || ANNOUNCE_INTERVAL=999999
        ANNOUNCE_INTERVAL=$((10#$ANNOUNCE_INTERVAL))
        [[ $ANNOUNCE_INTERVAL -ge $MIN_ANNOUNCE_INTERVAL ]] || ANNOUNCE_INTERVAL=$MIN_ANNOUNCE_INTERVAL
        verbose "Tracker interval: ${ANNOUNCE_INTERVAL}s"
    fi

    ANNOUNCE_RESULT="OK"
    ANNOUNCE_ACCEPTED=true
    REPORTED_UPLOADED=$ANNOUNCE_UPLOADED
}

# Print the outcome of the last announce on its own line
report_announce_result() {
    local label="$1"
    # Clear the live status line first (same sequence as show_status)
    printf '\r\033[K'
    case "$ANNOUNCE_RESULT" in
        OK)
            echo "  ${GREEN}${label}: tracker responded OK (interval: ${ANNOUNCE_INTERVAL}s)${RESET}"
            ;;
        TRACKER_ERROR:*)
            echo "  ${RED}${label}: tracker error: ${ANNOUNCE_RESULT#TRACKER_ERROR:}${RESET}"
            ;;
        HTTP_ERROR:*)
            echo "  ${YELLOW}${label}: HTTP error: ${ANNOUNCE_RESULT#HTTP_ERROR:}${RESET}"
            ;;
        NETWORK_ERROR)
            if [[ "$label" == "Stopped" ]]; then
                echo "  ${YELLOW}${label}: network error${RESET}"
                return 0
            fi
            echo "  ${YELLOW}${label}: network error (will retry)${RESET}"
            check_system_dns
            show_dns_tip
            ;;
        INVALID_ANSWER)
            echo "  ${YELLOW}${label}: the answer is not a tracker's (a block or login page?)${RESET}"
            ;;
    esac
}

################################################################################
# INFORMATION DISPLAY
################################################################################

display_torrent_info() {
    echo "${BOLD}${CYAN}"
    echo "  ____       _   _           __  __           _            "
    echo " |  _ \\ __ _| |_(_) ___     |  \\/  | __ _ ___| |_ ___ _ __ "
    echo " | |_) / _\` | __| |/ _ \\    | |\\/| |/ _\` / __| __/ _ \\ '__|"
    echo " |  _ < (_| | |_| | (_) |   | |  | | (_| \\__ \\ ||  __/ |   "
    echo " |_| \\_\\__,_|\\__|_|\\___/    |_|  |_|\\__,_|___/\\__\\___|_|   "
    echo "${RESET}"
    echo ""
    echo "${BOLD}  TORRENT FILE${RESET}"
    echo "  ${DIM}Name:${RESET}          ${TORRENT_NAME}"

    if [[ "$TORRENT_SIZE" != "0" ]]; then
        echo "  ${DIM}Size:${RESET}          $(format_size "$TORRENT_SIZE")"
        echo "  ${DIM}Pieces:${RESET}        ${TORRENT_PIECES} ($(format_size "$TORRENT_PIECE_LENGTH")/piece)"
    else
        echo "  ${DIM}Size:${RESET}          Unknown"
    fi

    if [[ -n "$TORRENT_TRACKER" ]]; then
        echo "  ${DIM}Tracker:${RESET}       ${TRACKER_SHOWN}"
    fi

    if [[ -n "$TORRENT_COMMENT" ]]; then
        echo "  ${DIM}Comment:${RESET}       $(redact "$TORRENT_COMMENT")"
    fi

    echo ""
    echo "${BOLD}  ANNOUNCE PARAMETERS${RESET}"
    echo "  ${DIM}Client:${RESET}           $(get_client_name)"
    echo "  ${DIM}DNS:${RESET}              $(get_dns_name)"
    echo "  ${DIM}Speed:${RESET}            ${UPLOAD_SPEED} KB/s"
    echo "  ${DIM}Mode:${RESET}             Seed (Ctrl+C to stop)"
    if [[ -n "$NC_CMD" ]]; then
        echo "  ${DIM}Peer listener:${RESET}    Enabled (BT handshake on announced port)"
    else
        echo "  ${DIM}Peer listener:${RESET}    ${YELLOW}Disabled (install netcat for better results)${RESET}"
    fi

    echo ""
}

################################################################################
# STATUS DISPLAY
################################################################################

show_download_status() {
    local downloaded=$1
    local torrent_size=$2
    local speed=$3
    local elapsed=$4
    local next_in=$5

    local pct=0
    if [[ $torrent_size -gt 0 ]]; then
        pct=$((downloaded * 100 / torrent_size))
    fi

    local elapsed_str
    elapsed_str=$(format_duration "$elapsed")

    local next_str
    next_str=$(format_duration "$next_in")

    printf '\r\033[K  %s Downloading %d%% | %s / %s | %s KB/s | %s elapsed | next in %s ' \
        "${BLUE}↓${RESET}" "$pct" \
        "$(format_size "$downloaded")" "$(format_size "$torrent_size")" \
        "$speed" "$elapsed_str" "$next_str"
}

# Uploaded / torrent size, or n/a when the torrent gives no size
ratio_of() {
    awk -v up="$1" -v down="$2" 'BEGIN {
        if (down > 0) printf "%.2f", up / down
        else printf "n/a"
    }'
}

# The simulated upload grows all the time; the ratio is the one the tracker was told
show_status() {
    local uploaded=$1
    local torrent_size=$2
    local speed=$3
    local elapsed=$4
    local next_in=$5

    local ratio_str
    ratio_str=$(ratio_of "$REPORTED_UPLOADED" "$torrent_size")

    local elapsed_str
    elapsed_str=$(format_duration "$elapsed")

    local next_str
    next_str=$(format_duration "$next_in")

    printf '\r\033[K  %s %s simulated | reported ratio %s | %s KB/s | %s | next in %s ' \
        "${GREEN}↑${RESET}" \
        "$(format_size "$uploaded")" "$ratio_str" \
        "$speed" "$elapsed_str" "$next_str"
}

################################################################################
# ANNOUNCE LOOP
################################################################################

show_final_results() {
    # Restore cursor
    [[ -t 1 ]] && printf '\033[?25h'
    echo ""
    echo ""

    local ratio
    ratio=$(ratio_of "$REPORTED_UPLOADED" "$TORRENT_SIZE")

    local elapsed=$((SECONDS - SIMULATION_START))

    echo "  ${BOLD}${YELLOW}ANNOUNCE STOPPED${RESET} (Ctrl+C)"
    echo ""
    echo "  ${BOLD}RESULTS${RESET}"
    echo "  ${DIM}Simulated:${RESET}     $(format_size "$UPLOADED")"
    echo "  ${DIM}Reported:${RESET}      $(format_size "$REPORTED_UPLOADED") (accepted by the tracker)"
    echo "  ${DIM}Duration:${RESET}      $(format_duration "$elapsed")"

    if [[ "$TORRENT_SIZE" != "0" ]]; then
        echo "  ${DIM}Torrent size:${RESET}  $(format_size "$TORRENT_SIZE")"
    fi

    if [[ "$ANNOUNCE_ACCEPTED" == false ]]; then
        echo "  ${BOLD}${RED}The tracker never accepted an announce: nothing was reported.${RESET}"
        echo ""
        return 0
    fi

    if [[ "$ANNOUNCE_RESULT" != "OK" ]]; then
        echo "  ${BOLD}${RED}The last announce was not accepted: only what was reported before counts.${RESET}"
    fi

    echo "  ${DIM}Reported ratio:${RESET} ${BOLD}${ratio}${RESET}"
    if [[ "$ratio" == "n/a" ]]; then
        echo ""
        return 0
    fi

    local ratio_status
    ratio_status=$(awk -v r="$ratio" 'BEGIN { print (r < 1.0) ? "low" : (r > 1.0) ? "high" : "equal" }')

    case "$ratio_status" in
        low)
            echo "  ${DIM}Status:${RESET}        ${YELLOW}Ratio below 1.0${RESET}"
            ;;
        equal)
            echo "  ${DIM}Status:${RESET}        ${GREEN}Ratio equal to 1.0${RESET}"
            ;;
        high)
            echo "  ${DIM}Status:${RESET}        ${GREEN}Ratio above 1.0 - Excellent!${RESET}"
            ;;
    esac

    echo ""
    echo "  ${BOLD}TIP${RESET}"
    echo "  To maintain a good ratio on a real tracker:"
    echo "  1. Leave your torrents seeding after download"
    echo "  2. Prioritize new torrents (freeleech)"
    echo "  3. Use a seedbox if your connection is limited"
    echo ""
}

# Count the seconds that really passed, not the turns of the loop: a turn lasts
# longer than its sleep, and an announce can take a while
count_upload() {
    local elapsed=$((SECONDS - SIMULATION_START))
    [[ $elapsed -gt $UPLOADED_SECONDS ]] || return 0
    # Randomize upload speed ±30%
    local deviation=$(( (RANDOM % 601) - 300 ))
    # In one go: a signal in between would have the same seconds counted twice
    : $((UPLOADED += (elapsed - UPLOADED_SECONDS) * UPLOAD_SPEED * 1024 * (1000 + deviation) / 1000, UPLOADED_SECONDS = elapsed))
}

send_stopped_and_exit() {
    verbose "Sending stopped announce..."
    # Ignore further signals while the stopped announce is in flight
    trap '' INT TERM HUP
    # The seconds of an announce in progress are not counted yet
    count_upload
    send_announce "stopped" || true
    echo ""
    report_announce_result "Stopped"
    stop_peer_listener
    show_final_results
    [[ "$ANNOUNCE_RESULT" == "OK" ]] || exit 1
    exit 0
}

run_announce_loop() {
    compute_info_hash "$TORRENT_FILE"
    generate_peer_id
    generate_session_key
    generate_session_port

    # Named in full: macOS's mktemp ignores TMPDIR otherwise
    WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ratio-master.XXXXXX")

    # Seed mode: we have the full file (left=0) but downloaded nothing this
    # session; reporting the full size would be counted as download by the tracker
    DOWNLOADED=0
    UPLOADED=0
    UPLOADED_SECONDS=0
    LEFT=0

    # Start peer listener (BT handshake responder on announced port)
    start_peer_listener

    echo "  ${BOLD}${BLUE}STARTING ANNOUNCES${RESET}"
    echo "  ${DIM}(Ctrl+C to stop)${RESET}"
    echo ""
    echo "  ${DIM}Seeding at ${UPLOAD_SPEED} KB/s${RESET}"
    if [[ -n "$LISTENER_PID" ]]; then
        echo "  ${DIM}Peer listener on port ${SESSION_PORT}${RESET}"
    fi
    echo ""

    # Send "stopped" on Ctrl+C, kill or terminal close: from the very first
    # announce, since the tracker may have recorded it already
    SIMULATION_START=$SECONDS
    trap 'send_stopped_and_exit' INT TERM HUP

    # Send initial "started" announce (left=0 = seeder)
    verbose "Sending started announce (left=$LEFT)..."
    send_announce "started" || true
    report_announce_result "Started"
    echo ""

    # Like real clients, keep sending "started" until the tracker accepts it
    local next_event="started"
    [[ "$ANNOUNCE_RESULT" == "OK" ]] && next_event=""

    # Detect fractional sleep support
    local sleep_interval=1
    if sleep 0.1 2>/dev/null; then
        sleep_interval=0.1
    fi

    # Hide cursor during loop (terminal only)
    [[ -t 1 ]] && printf '\033[?25l'

    LAST_ANNOUNCE_TIME=$SECONDS

    local elapsed since_last next_in

    while true; do
        count_upload
        elapsed=$((SECONDS - SIMULATION_START))
        since_last=$((SECONDS - LAST_ANNOUNCE_TIME))
        next_in=$((ANNOUNCE_INTERVAL - since_last))
        [[ $next_in -lt 0 ]] && next_in=0

        show_status "$UPLOADED" "$TORRENT_SIZE" "$UPLOAD_SPEED" "$elapsed" "$next_in"

        # Periodic announce while seeding
        if [[ $since_last -ge $ANNOUNCE_INTERVAL ]]; then
            verbose "Seed announce (event=${next_event:-none}, uploaded=$UPLOADED)"
            send_announce "$next_event" || true
            LAST_ANNOUNCE_TIME=$SECONDS
            [[ "$ANNOUNCE_RESULT" == "OK" ]] && next_event=""
            report_announce_result "Announce ($(format_size "$ANNOUNCE_UPLOADED") uploaded)"
        fi

        sleep "$sleep_interval"
    done
}

################################################################################
# ARGUMENT PARSING
################################################################################

parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            -V|--version)
                show_version
                exit 0
                ;;
            -d|--dns)
                if [[ -z "${2:-}" ]]; then
                    error "Option --dns requires a value"
                fi
                set_dns "$2"
                shift 2
                ;;
            -c|--client)
                if [[ -z "${2:-}" ]]; then
                    error "Option --client requires a value"
                fi
                local client_lower
                client_lower=$(echo "$2" | tr '[:upper:]' '[:lower:]')
                case "$client_lower" in
                    qbittorrent|qb) CLIENT="qbittorrent" ;;
                    utorrent|ut)    CLIENT="utorrent" ;;
                    *) error "Unknown client: $2 (supported: qbittorrent, utorrent)" ;;
                esac
                shift 2
                ;;
            -s|--speed)
                if [[ -z "${2:-}" ]]; then
                    error "Option --speed requires a value"
                fi
                if ! [[ "$2" =~ ^[0-9]+$ ]]; then
                    error "Speed must be a positive integer"
                fi
                if [[ ${#2} -gt 9 ]]; then
                    error "Speed is too high"
                fi
                UPLOAD_SPEED=$((10#$2))
                if [[ "$UPLOAD_SPEED" -eq 0 ]]; then
                    error "Speed cannot be 0"
                fi
                shift 2
                ;;
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --no-color)
                NO_COLOR=true
                shift
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            -*)
                error "Unknown option: $1 (use -h for help)"
                ;;
            *)
                if [[ -n "$TORRENT_FILE" ]]; then
                    error "Too many files specified. Only one .torrent file expected."
                fi
                TORRENT_FILE="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$TORRENT_FILE" ]]; then
        error "No torrent file specified. Use -h for help."
    fi

    if [[ ! "$TORRENT_FILE" =~ \.torrent$ ]]; then
        error "File must have .torrent extension"
    fi
}

################################################################################
# ENTRY POINT
################################################################################

main() {
    # After argument parsing, so that --no-color is honored
    parse_arguments "$@"
    setup_colors
    check_dependencies
    parse_torrent "$TORRENT_FILE"
    display_torrent_info

    if [[ "$DRY_RUN" == true ]]; then
        compute_info_hash "$TORRENT_FILE"
        echo "  ${DIM}info_hash:${RESET}  $INFO_HASH_HEX"
        echo ""
        echo "  ${DIM}DRY-RUN MODE -- No announce sent${RESET}"
        exit 0
    fi

    case "$TORRENT_TRACKER" in
        http://*|https://*) ;;
        "") error "This torrent has no tracker URL: there is nothing to announce to" ;;
        *://*) error "Unsupported tracker: ${TORRENT_TRACKER%%://*}:// (only http and https)" ;;
        *)  error "Unsupported tracker: ${TRACKER_SHOWN} (only http:// and https://)" ;;
    esac

    run_announce_loop
}

# Not when the tests read the functions of this file
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
    main "$@"
fi
