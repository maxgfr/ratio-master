#!/usr/bin/env bats

# ratio-master.sh test suite
# Requires: bats-core (https://github.com/bats-core/bats-core)

SCRIPT="$BATS_TEST_DIRNAME/../ratio-master.sh"
FIXTURES="$BATS_TEST_DIRNAME/fixtures"

################################################################################
# HELP & VERSION
################################################################################

@test "shows help with -h" {
    run "$SCRIPT" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"SYNOPSIS"* ]]
    [[ "$output" == *"ratio-master.sh"* ]]
}

@test "shows help with --help" {
    run "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"DESCRIPTION"* ]]
}

################################################################################
# ERROR HANDLING - MISSING ARGUMENTS
################################################################################

@test "fails without arguments" {
    run "$SCRIPT"
    [ "$status" -eq 1 ]
    [[ "$output" == *"No torrent file"* ]]
}

@test "fails with non-.torrent extension" {
    run "$SCRIPT" file.txt
    [ "$status" -eq 1 ]
    [[ "$output" == *".torrent extension"* ]]
}

@test "fails with nonexistent file" {
    run "$SCRIPT" nonexistent.torrent
    [ "$status" -eq 1 ]
    [[ "$output" == *"does not exist"* ]]
}

@test "fails with multiple files" {
    run "$SCRIPT" a.torrent b.torrent
    [ "$status" -eq 1 ]
    [[ "$output" == *"Too many files"* ]]
}

@test "fails with unknown option" {
    run "$SCRIPT" --unknown test.torrent
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option"* ]]
}

@test "fails with removed --size option" {
    run "$SCRIPT" --size 50 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option"* ]]
}

@test "fails with removed --time option" {
    run "$SCRIPT" --time 60 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option"* ]]
}

################################################################################
# ERROR HANDLING - OPTION VALIDATION
################################################################################

@test "fails with --speed without value" {
    run "$SCRIPT" --speed
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "fails with --speed non-numeric" {
    run "$SCRIPT" --speed abc "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"positive integer"* ]]
}

@test "fails with --speed 0" {
    run "$SCRIPT" --speed 0 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"cannot be 0"* ]]
}


################################################################################
# INVALID TORRENT
################################################################################

@test "fails with invalid torrent file" {
    run "$SCRIPT" --dry-run "$FIXTURES/invalid.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"valid torrent file"* ]]
}

################################################################################
# DRY-RUN MODE
################################################################################

@test "dry-run shows torrent info without announce" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"TORRENT FILE"* ]]
    [[ "$output" == *"Test-File"* ]]
    [[ "$output" == *"100 MB"* ]]
    [[ "$output" == *"DRY-RUN"* ]]
}

@test "dry-run shows tracker info" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"tracker.example.com"* ]]
}

@test "dry-run shows comment" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Test torrent"* ]]
}

@test "dry-run shows announce mode" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Seed"* ]]
    [[ "$output" == *"Ctrl+C"* ]]
}

@test "dry-run shows info_hash" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"info_hash"* ]]
    # info_hash should be 40 hex chars
    [[ "$output" =~ [0-9a-f]{40} ]]
}

################################################################################
# TORRENT PARSING
################################################################################

@test "parses single-file torrent correctly" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Test-File"* ]]
    [[ "$output" == *"100 MB"* ]]
}

@test "parses multi-file torrent correctly" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/multifile.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Multi-File-Torrent"* ]]
    # 52428800 + 26214400 = 78643200 = 75 MB
    [[ "$output" == *"75 MB"* ]]
}

@test "parses binary pieces and UTF-8 name under a UTF-8 locale" {
    run env LC_ALL=en_US.UTF-8 "$SCRIPT" --dry-run --no-color "$FIXTURES/binary.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Name:          Série-Été"$'\n'* ]]
    # 52428800 + 26214400 = 78643200 = 75 MB = 150 pieces of 512 KB
    [[ "$output" == *"Size:          75 MB"* ]]
    [[ "$output" == *"Pieces:        150 "* ]]
}

@test "parses minimal torrent correctly" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/minimal.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"tiny"* ]]
    [[ "$output" == *"1 KB"* ]]
}

@test "parses large torrent metadata correctly" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/large.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Big-File-10Go"* ]]
    [[ "$output" == *"10 GB"* ]]
}

################################################################################
# OPTIONS
################################################################################

@test "accepts --speed option" {
    run "$SCRIPT" --dry-run --no-color --speed 1024 "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"1024 KB/s"* ]]
}

@test "accepts -s shorthand" {
    run "$SCRIPT" --dry-run --no-color -s 256 "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"256 KB/s"* ]]
}

@test "accepts --verbose option" {
    run "$SCRIPT" --dry-run --no-color --verbose "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"[DEBUG]"* ]] || [[ "$stderr" == *"[DEBUG]"* ]]
}

@test "torrent file can come before options" {
    run "$SCRIPT" "$FIXTURES/simple.torrent" --dry-run --no-color
    [ "$status" -eq 0 ]
    [[ "$output" == *"Test-File"* ]]
}

################################################################################
# FORMAT SIZE FUNCTION
################################################################################

@test "format_size handles bytes" {
    run bash -c "
        format_size() {
            local bytes=\$1
            if [[ \$bytes -lt 1024 ]]; then echo \"\${bytes} B\"; return; fi
            awk -v b=\"\$bytes\" 'BEGIN {
                split(\"KB MB GB TB\", units, \" \")
                val = b; idx = 0
                while (val >= 1024 && idx < 3) { val = val / 1024; idx++ }
                if (val == int(val)) { printf \"%d %s\n\", val, units[idx] }
                else { printf \"%.1f %s\n\", val, units[idx] }
            }'
        }
        format_size 512
    "
    [[ "$output" == "512 B" ]]
}

@test "format_size handles kilobytes" {
    run bash -c "
        format_size() {
            local bytes=\$1
            if [[ \$bytes -lt 1024 ]]; then echo \"\${bytes} B\"; return; fi
            awk -v b=\"\$bytes\" 'BEGIN {
                split(\"KB MB GB TB\", units, \" \")
                val = b; idx = 0
                while (val >= 1024 && idx < 3) { val = val / 1024; idx++ }
                if (val == int(val)) { printf \"%d %s\n\", val, units[idx] }
                else { printf \"%.1f %s\n\", val, units[idx] }
            }'
        }
        format_size 1024
    "
    [[ "$output" == "1 KB" ]]
}

@test "format_size handles decimal precision" {
    # The script runs with LC_ALL=C (decimal point, not comma)
    run env LC_ALL=C bash -c "
        format_size() {
            local bytes=\$1
            if [[ \$bytes -lt 1024 ]]; then echo \"\${bytes} B\"; return; fi
            awk -v b=\"\$bytes\" 'BEGIN {
                split(\"KB MB GB TB\", units, \" \")
                val = b; idx = 0
                while (val >= 1024 && idx < 3) { val = val / 1024; idx++ }
                if (val == int(val)) { printf \"%d %s\n\", val, units[idx] }
                else { printf \"%.1f %s\n\", val, units[idx] }
            }'
        }
        format_size 1536
    "
    [[ "$output" == "1.5 KB" ]]
}

@test "format_size handles megabytes" {
    run bash -c "
        format_size() {
            local bytes=\$1
            if [[ \$bytes -lt 1024 ]]; then echo \"\${bytes} B\"; return; fi
            awk -v b=\"\$bytes\" 'BEGIN {
                split(\"KB MB GB TB\", units, \" \")
                val = b; idx = 0
                while (val >= 1024 && idx < 3) { val = val / 1024; idx++ }
                if (val == int(val)) { printf \"%d %s\n\", val, units[idx] }
                else { printf \"%.1f %s\n\", val, units[idx] }
            }'
        }
        format_size 5242880
    "
    [[ "$output" == "5 MB" ]]
}

@test "format_size handles gigabytes" {
    run bash -c "
        format_size() {
            local bytes=\$1
            if [[ \$bytes -lt 1024 ]]; then echo \"\${bytes} B\"; return; fi
            awk -v b=\"\$bytes\" 'BEGIN {
                split(\"KB MB GB TB\", units, \" \")
                val = b; idx = 0
                while (val >= 1024 && idx < 3) { val = val / 1024; idx++ }
                if (val == int(val)) { printf \"%d %s\n\", val, units[idx] }
                else { printf \"%.1f %s\n\", val, units[idx] }
            }'
        }
        format_size 10737418240
    "
    [[ "$output" == "10 GB" ]]
}

################################################################################
# NO-COLOR MODE
################################################################################

@test "no-color mode suppresses ANSI codes" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    # Should not contain escape codes
    [[ "$output" != *$'\033'* ]]
}

################################################################################
# CLIENT SELECTION
################################################################################

@test "defaults to qbittorrent client" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"qBittorrent 4.6.2"* ]]
}

@test "--client qbittorrent selects qBittorrent" {
    run "$SCRIPT" --dry-run --no-color --client qbittorrent "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"qBittorrent 4.6.2"* ]]
}

@test "--client utorrent selects uTorrent" {
    run "$SCRIPT" --dry-run --no-color --client utorrent "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uTorrent 3.3.2"* ]]
}

@test "-c shorthand works" {
    run "$SCRIPT" --dry-run --no-color -c utorrent "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uTorrent 3.3.2"* ]]
}

@test "--client is case-insensitive" {
    run "$SCRIPT" --dry-run --no-color --client QBITTORRENT "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"qBittorrent 4.6.2"* ]]
}

@test "--client accepts short alias qb" {
    run "$SCRIPT" --dry-run --no-color --client qb "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"qBittorrent 4.6.2"* ]]
}

@test "--client accepts short alias ut" {
    run "$SCRIPT" --dry-run --no-color --client ut "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uTorrent 3.3.2"* ]]
}

@test "--client without value fails" {
    run "$SCRIPT" --client
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "--client with unknown client fails" {
    run "$SCRIPT" --client deluge "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown client"* ]]
}

@test "help text shows --client option" {
    run "$SCRIPT" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"--client"* ]]
}

################################################################################
# DNS SELECTION
################################################################################

@test "defaults to system resolver" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"DNS:"*"System resolver"* ]]
}

@test "--dns cloudflare selects Cloudflare DoH" {
    run "$SCRIPT" --dry-run --no-color --dns cloudflare "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Cloudflare (DNS-over-HTTPS)"* ]]
}

@test "-d shorthand and case-insensitive preset work" {
    run "$SCRIPT" --dry-run --no-color -d QUAD9 "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Quad9 (DNS-over-HTTPS)"* ]]
}

@test "--dns accepts a custom DoH URL" {
    run "$SCRIPT" --dry-run --no-color --dns https://doh.example.org/dns-query "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"https://doh.example.org/dns-query (DNS-over-HTTPS)"* ]]
}

@test "--dns without value fails" {
    run "$SCRIPT" --dns
    [ "$status" -eq 1 ]
    [[ "$output" == *"requires a value"* ]]
}

@test "--dns with unknown resolver fails" {
    run "$SCRIPT" --dns 1.1.1.1 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown DNS"* ]]
}

# Runs the announce loop for a few seconds, then stops it like Ctrl+C would
run_briefly() {
    "$SCRIPT" --no-color "$@" > "$BATS_TEST_TMPDIR/out" 2>&1 &
    local pid=$!
    sleep 4
    kill -TERM "$pid"
    wait "$pid" || true
    output=$(cat "$BATS_TEST_TMPDIR/out")
}

@test "network error with a loopback DNS answer recommends --dns" {
    run_briefly "$FIXTURES/loopback-tracker.torrent"
    [[ "$output" == *"network error"* ]]
    [[ "$output" == *"your DNS resolves localhost to"* ]]
    [[ "$output" == *"--dns cloudflare"* ]]
}

@test "network error with an unresolvable tracker recommends --dns" {
    run_briefly "$FIXTURES/unresolved-tracker.torrent"
    [[ "$output" == *"could not resolve tracker.invalid"* ]]
    [[ "$output" == *"--dns cloudflare"* ]]
}

@test "help text shows --dns option" {
    run "$SCRIPT" -h
    [ "$status" -eq 0 ]
    [[ "$output" == *"--dns"* ]]
}

################################################################################
# DAMAGED OR HOSTILE TORRENTS, STAND-IN TRACKER
################################################################################

# make_torrent <file> <tracker> <comment> — a small torrent, info dict constant
make_torrent() {
    local LC_ALL=C
    printf 'd8:announce%d:%s7:comment%d:%s4:info%se' \
        "${#2}" "$2" "${#3}" "$3" \
        'd6:lengthi1048576e4:name8:file.bin12:piece lengthi262144e6:pieces20:AAAAAAAAAAAAAAAAAAAAe' > "$1"
}

# fake_curl <body> — every announce gets <body> with HTTP 200, and is counted
fake_curl() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_DIR/announces"
out="" prev=""
for a in "$@"; do [[ "$prev" == "--output" ]] && out="$a"; prev="$a"; done
[[ -n "${FAKE_SLOW:-}" ]] && sleep "$FAKE_SLOW"
cat "$FAKE_DIR/body" > "${out:-/dev/null}"
printf 200
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/curl"
    printf '%s' "$1" > "$BATS_TEST_TMPDIR/body"
    export FAKE_DIR="$BATS_TEST_TMPDIR" PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

# start_and_stop <signal> <seconds> <args...> — sets status and output;
# 124 when the script is still there 5 seconds after the signal
start_and_stop() {
    local sig="$1" after="$2" pid i
    shift 2
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' "$SCRIPT" --no-color "$@" > "$BATS_TEST_TMPDIR/out" 2>&1 &
    pid=$!
    sleep "$after"
    kill -"$sig" "$pid" 2>/dev/null || true
    status=124
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if ! kill -0 "$pid" 2>/dev/null; then
            status=0
            wait "$pid" || status=$?
            break
        fi
        sleep 0.5
    done
    if [ "$status" -eq 124 ]; then kill -KILL "$pid" 2>/dev/null || true; fi
    output=$(cat "$BATS_TEST_TMPDIR/out")
}

@test "a cut torrent is refused instead of looping forever" {
    make_torrent "$BATS_TEST_TMPDIR/ok.torrent" http://tracker.invalid/announce hi
    head -c 150 "$BATS_TEST_TMPDIR/ok.torrent" > "$BATS_TEST_TMPDIR/cut.torrent"
    start_and_stop CONT 1 --dry-run "$BATS_TEST_TMPDIR/cut.torrent"
    pkill -KILL -f "$BATS_TEST_TMPDIR/cut.torrent" || true
    [ "$status" -eq 1 ]
    [[ "$output" == *"damaged or incomplete"* ]]
}

@test "a line break in the comment cannot replace the tracker" {
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce $'hi\nTRACKER=http://evil.invalid/'
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Tracker:       http://tracker.invalid/announce"* ]]
}

@test "escape sequences in a torrent do not reach the terminal" {
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce $'a\033]0;title\007b'
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/t.torrent"
    [[ "$output" != *$'\033'* ]]
}

@test "info_hash ignores the text 4:info inside a comment" {
    make_torrent "$BATS_TEST_TMPDIR/a.torrent" http://tracker.invalid/announce hi
    make_torrent "$BATS_TEST_TMPDIR/b.torrent" http://tracker.invalid/announce "see 4:info here"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/a.torrent"
    local expected
    expected=$(grep info_hash <<< "$output")
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/b.torrent"
    [ "$(grep info_hash <<< "$output")" = "$expected" ]
}

@test "a tracker that is not http(s) is refused instead of pretending" {
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" udp://tracker.invalid:1337/announce hi
    start_and_stop TERM 2 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unsupported tracker: udp://"* ]]
}

@test "the tracker's scheme is accepted in any letter case" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" HTTP://Tracker.invalid/Announce/KEY hi
    start_and_stop TERM 2 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    # The path keeps its case, and the Host header holds the host alone
    grep -q "http://Tracker.invalid/Announce/KEY?" "$BATS_TEST_TMPDIR/announces"
    grep -q "Host: Tracker.invalid " "$BATS_TEST_TMPDIR/announces"
}

@test "a web page is not a tracker answer, and nothing accepted exits 1" {
    fake_curl '<html>Blocked by your provider</html>'
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    start_and_stop TERM 2 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" != *"responded OK"* ]]
    [[ "$output" == *"nothing was reported"* ]]
    [[ "$output" != *"Reported ratio"* ]]
}

@test "an interval of 0 does not flood the tracker" {
    fake_curl 'd8:intervali0e5:peers0:e'
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    start_and_stop TERM 3 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    # started and stopped, nothing in between
    [ "$(wc -l < "$BATS_TEST_TMPDIR/announces")" -eq 2 ]
}

@test "stopping during the first announce stops, and says so to the tracker" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    export FAKE_SLOW=2
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    start_and_stop INT 1 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -ne 124 ]
    grep -q "event=stopped" "$BATS_TEST_TMPDIR/announces"
}

@test "--speed accepts a leading zero and refuses an absurd value" {
    run "$SCRIPT" --dry-run --no-color --speed 08 "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"8 KB/s"* ]]
    [[ "$output" != *"08 KB/s"* ]]
    run "$SCRIPT" --speed 99999999999999999999 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
}

################################################################################
# BANNER
################################################################################

@test "displays ASCII banner" {
    run "$SCRIPT" --dry-run --no-color "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    # ASCII art banner contains these patterns
    [[ "$output" == *"____"* ]]
    [[ "$output" == *"|_|"* ]]
}
