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

# Calls a function of the script itself (the script runs nothing when sourced)
call() {
    run bash -c 'source "$1"; shift; "$@"' _ "$SCRIPT" "$@"
}

@test "format_size handles bytes" {
    call format_size 512
    [ "$status" -eq 0 ]
    [[ "$output" == "512 B" ]]
}

@test "format_size handles kilobytes" {
    call format_size 1024
    [[ "$output" == "1 KB" ]]
}

@test "format_size handles decimal precision" {
    # The script runs with LC_ALL=C (decimal point, not comma)
    call format_size 1536
    [[ "$output" == "1.5 KB" ]]
}

@test "format_size handles megabytes" {
    call format_size 5242880
    [[ "$output" == "5 MB" ]]
}

@test "format_size handles gigabytes" {
    call format_size 10737418240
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

# fake_curl <body> — every announce gets <body> with HTTP 200, and is counted.
# "announces" gets the arguments and the URL, wherever the URL came from;
# "arguments" what any program of the machine could read.
# FAKE_STOPPED_CODE: the HTTP code of the stopped announce. FAKE_HANG: write
# half an answer, then wait that many seconds.
fake_curl() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/curl" <<'FAKE'
#!/usr/bin/env bash
out="" prev="" url=""
for a in "$@"; do
    [[ "$prev" == "--output" ]] && out="$a"
    [[ "$prev" == "--config" && "$a" == "-" ]] && url=$(sed -n 's/^url = "\(.*\)"$/\1/p')
    prev="$a"
done
echo "$*" >> "$FAKE_DIR/arguments"
echo "$* $url" >> "$FAKE_DIR/announces"
if [[ -n "${FAKE_HANG:-}" ]]; then
    printf 'd8:interval' > "${out:-/dev/null}"
    sleep "$FAKE_HANG"
fi
[[ -n "${FAKE_SLOW:-}" ]] && sleep "$FAKE_SLOW"
cat "$FAKE_DIR/body" > "${out:-/dev/null}"
[[ "$* $url" == *event=stopped* ]] && { printf '%s' "${FAKE_STOPPED_CODE:-200}"; exit 0; }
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
    if [ -n "${AWAIT:-}" ]; then
        for i in {1..100}; do
            [ "$(announce_count)" -gt "$AWAIT" ] && break
            sleep 0.1
        done
    fi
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

announce_count() {
    if [ -e "$BATS_TEST_TMPDIR/announces" ]; then wc -l < "$BATS_TEST_TMPDIR/announces"; else echo 0; fi
}

# The same, the seconds counted from the first announce: a busy machine takes
# its time to start the script
announce_and_stop() {
    AWAIT=$(announce_count) start_and_stop "$@"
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

# torrent <file> <top-level fields before info> <info value>
torrent() {
    printf 'd%s4:info%se' "$2" "$3" > "$1"
}
INFO='d6:lengthi1024e4:name4:real12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAe'
TRACKER='8:announce31:http://tracker.invalid/announce'

@test "only the tracker field of the torrent says where announces go" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    # The same text in another field, then as a key further down
    torrent "$BATS_TEST_TMPDIR/a.torrent" "1:a30:announce19:http://demo.invalid$TRACKER" "$INFO"
    torrent "$BATS_TEST_TMPDIR/b.torrent" "1:ad8:announce19:http://demo.invalide$TRACKER" "$INFO"
    for t in a b; do
        announce_and_stop TERM 1 "$BATS_TEST_TMPDIR/$t.torrent"
        [ "$status" -eq 0 ]
        [[ "$output" == *"http://tracker.invalid/announce"* ]]
    done
    [ "$(grep -c "http://tracker.invalid/announce?info_hash=" "$BATS_TEST_TMPDIR/announces")" -eq 4 ]
    ! grep -q "demo.invalid" "$BATS_TEST_TMPDIR/announces"
}

@test "metadata comes from its own fields, not from text that looks like it" {
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER"'7:comment26:4:name4:Fake6:lengthi9999e' "$INFO"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Name:          real"$'\n'* ]]
    [[ "$output" == *"Size:          1 KB"$'\n'* ]]
    [[ "$output" == *"Pieces:        1 (16 KB/piece)"* ]]

    # A file named like a length, in a torrent of several files
    torrent "$BATS_TEST_TMPDIR/m.torrent" "$TRACKER" \
        'd5:filesld6:lengthi1000e4:pathl12:lengthi9000eeed6:lengthi24e4:pathl1:beee4:name4:real12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAe'
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/m.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Size:          1 KB"$'\n'* ]]
}

@test "a file name with = in it does not break a hybrid or v2 torrent" {
    local root='11:pieces root32:RRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRR'
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER" \
        "d9:file treed3:a=bd0:d6:lengthi1024e${root}eee6:lengthi1024e12:meta versioni2e4:name3:a=b12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAe"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Name:          a=b"$'\n'* ]]
    [[ "$output" == *"Size:          1 KB"$'\n'* ]]
}

# BEP 52: "For meta version 2 SHA2-256 is used", and the tracker is sent "the
# 20byte truncated infohash"; a hybrid torrent is still known by its v1 hash
@test "a v2 torrent is known by its truncated SHA-256, a hybrid one by its SHA1" {
    local tree='9:file treed1:ad0:d6:lengthi1024e11:pieces root32:RRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRReee'
    local v2="d${tree}12:meta versioni2e4:name1:a12:piece lengthi16384ee"
    torrent "$BATS_TEST_TMPDIR/v2.torrent" "$TRACKER" "$v2"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/v2.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$(printf '%s' "$v2" | openssl dgst -sha256 -r | head -c 40)"$'\n'* ]]

    local hybrid="d${tree}6:lengthi1024e12:meta versioni2e4:name1:a12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAe"
    torrent "$BATS_TEST_TMPDIR/hybrid.torrent" "$TRACKER" "$hybrid"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/hybrid.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$(printf '%s' "$hybrid" | openssl dgst -sha1 -r | head -c 40)"$'\n'* ]]
}

@test "each file of a v2 torrent begins on a piece of its own" {
    local root='11:pieces root32:RRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRR'
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER" \
        "d9:file treed1:ad0:d6:lengthi1e${root}ee1:bd0:d6:lengthi16385e${root}ee1:cd0:d6:lengthi0eeee12:meta versioni2e4:name1:d12:piece lengthi16384ee"
    run "$SCRIPT" --dry-run --no-color "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Pieces:        3 (16 KB/piece)"* ]]
}

@test "a torrent that is not whole or not one is refused, dry run or not" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    local t="$BATS_TEST_TMPDIR/t.torrent" i=0 case
    torrent "$t" "$TRACKER" "$INFO"
    run "$SCRIPT" --dry-run --no-color "$t"
    [ "$status" -eq 0 ]
    local cases=(
        "d${TRACKER}4:info${INFO}"             # the last "e" is missing
        "d${TRACKER}4:info1:xe"                # info is a string
        "d${TRACKER}4:infode"                  # info is empty, and nothing ends
        "d${TRACKER}4:infodee"                 # info is empty
        "d${TRACKER}4:infoe"                   # a key without a value
        "d${TRACKER}4:info${INFO}4:info${INFO}e"  # two of them
        "di1e1:a4:info${INFO}e"                # a key that is a number
        "d${TRACKER}4:infod6:lengthi1024e4:name4:real12:piece lengthi0e6:pieces20:AAAAAAAAAAAAAAAAAAAAee"
        "d${TRACKER}4:infod6:lengthi1024e4:name4:real12:piece lengthi16384e6:pieces7:AAAAAAAee"
        "d${TRACKER}4:infod6:lengthi-1024e4:name4:real12:piece lengthi16384e6:pieces20:AAAAAAAAAAAAAAAAAAAAee"
    )
    for case in "${cases[@]}"; do
        printf '%s' "$case" > "$t"
        echo "case: $case"
        run "$SCRIPT" --dry-run --no-color "$t"
        echo "$output"
        [ "$status" -eq 1 ]
        [[ "$output" == *"ERROR:"* ]]
        [[ "$output" != *"info_hash"* ]]
        start_and_stop CONT 1 "$t"
        [ "$status" -eq 1 ]
    done
    [ ! -e "$BATS_TEST_TMPDIR/announces" ]
}

@test "the passkey is in no output and in no argument of a program" {
    local url out
    for url in 'https://tracker.invalid/announce?passkey=DEMOKEY1' 'https://tracker.invalid/DEMOKEY1/announce' 'https://DEMOKEY1:x@tracker.invalid/announce'; do
        rm -f "$BATS_TEST_TMPDIR/arguments" "$BATS_TEST_TMPDIR/announces"
        make_torrent "$BATS_TEST_TMPDIR/t.torrent" "$url" "see $url"
        fake_curl 'd14:failure reason25:unknown passkey: DEMOKEY1e'
        announce_and_stop TERM 1 --verbose "$BATS_TEST_TMPDIR/t.torrent"
        [ "$status" -eq 1 ]
        [[ "$output" == *"unknown passkey: ***"* ]]
        [[ "$output" == *"Announce URL: https://"* ]]
        [[ "$output" == *"tracker.invalid"* ]]
        [[ "$output" != *DEMOKEY1* ]]
        # The tracker still gets it
        grep -qF "$url" "$BATS_TEST_TMPDIR/announces"
        ! grep -q DEMOKEY1 "$BATS_TEST_TMPDIR/arguments"
        # A web page that repeats the address
        fake_curl "<html>$url is blocked</html>"
        announce_and_stop TERM 1 --verbose "$BATS_TEST_TMPDIR/t.torrent"
        [[ "$output" == *"Not a tracker answer"* ]]
        [[ "$output" != *DEMOKEY1* ]]
        run "$SCRIPT" --dry-run --verbose --no-color "$BATS_TEST_TMPDIR/t.torrent"
        [ "$status" -eq 0 ]
        [[ "$output" != *DEMOKEY1* ]]
    done
}

@test "an answer that only begins like a tracker's is not accepted" {
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    local body
    for body in 'denied' 'de' 'd8:intervali1800e5:peers0:' 'd8:intervali1800e5:peers0:e<html>' 'd5:hello5:worlde' 'd8:complete6:deniede' 'd5:peersi1ee' ''; do
        fake_curl "$body"
        announce_and_stop TERM 1 "$BATS_TEST_TMPDIR/t.torrent"
        echo "body: $body"; echo "$output"
        [ "$status" -eq 1 ]
        [[ "$output" == *"not a tracker's"* ]]
        [[ "$output" == *"nothing was reported"* ]]
        [[ "$output" != *"responded OK"* ]]
    done
}

@test "an answer with its peers as a list is a tracker's" {
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    fake_curl 'd8:intervali900e5:peersld2:ip9:127.0.0.14:porti6881eeee'
    announce_and_stop TERM 1 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"responded OK (interval: 900s)"* ]]
}

@test "an upload the tracker did not take is not reported, and the failure shows" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    export FAKE_STOPPED_CODE=503
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    announce_and_stop TERM 2 --speed 4096 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Stopped: HTTP error: 503"* ]]
    [[ "$output" == *"last announce was not accepted"* ]]
    [[ "$output" == *"Reported:      0 B"* ]]
    [[ "$output" == *"Reported ratio: 0.00"* ]]
}

@test "the ratio is that of the upload value sent" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    # 1 KB torrent; less than the 16 KB step an upload value is sent in
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER" "$INFO"
    announce_and_stop TERM 2 --speed 2 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    [ "$(grep -c "uploaded=0&" "$BATS_TEST_TMPDIR/announces")" -eq 2 ]
    [[ "$output" == *"Reported ratio: 0.00"* ]]

    announce_and_stop TERM 2 --speed 1024 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    local sent
    sent=$(sed -n 's/.*uploaded=\([0-9]*\)&.*event=stopped.*/\1/p' "$BATS_TEST_TMPDIR/announces" | tail -1)
    [ "$sent" -gt 0 ]
    [[ "$output" == *"Reported ratio: $((sent / 1024)).00"* ]]
}

@test "the reported upload follows the clock, not the turns of the loop" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    # A slow machine: each turn of the loop lasts five times its pause
    printf '#!/bin/sh\n[ "$1" = 0.1 ] && set -- 0.5\nexec /bin/sleep "$@"\n' > "$BATS_TEST_TMPDIR/bin/sleep"
    chmod +x "$BATS_TEST_TMPDIR/bin/sleep"
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER" "$INFO"
    announce_and_stop TERM 4 --speed 1000 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    local sent
    sent=$(sed -n 's/.*uploaded=\([0-9]*\)&.*event=stopped.*/\1/p' "$BATS_TEST_TMPDIR/announces" | tail -1)
    # Three whole seconds at least, at 70 % of the speed at least
    [ "$sent" -ge $((3 * 700 * 1024 - 16384)) ]
}

@test "an upload interrupted during an announce counts up to the signal" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    torrent "$BATS_TEST_TMPDIR/t.torrent" "$TRACKER" "$INFO"
    FAKE_SLOW=3 announce_and_stop TERM 2 --speed 1000 "$BATS_TEST_TMPDIR/t.torrent"
    [ "$status" -eq 0 ]
    local sent
    sent=$(sed -n 's/.*uploaded=\([0-9]*\)&.*event=stopped.*/\1/p' "$BATS_TEST_TMPDIR/announces" | tail -1)
    # Bash takes the signal once the request is over: two whole seconds at
    # least, at 70 % of the speed at least
    [ "$sent" -ge $((2 * 700 * 1024 - 16384)) ]
}

@test "an interrupted request leaves no file behind" {
    fake_curl 'd8:intervali1800e5:peers0:e'
    make_torrent "$BATS_TEST_TMPDIR/t.torrent" http://tracker.invalid/announce hi
    mkdir "$BATS_TEST_TMPDIR/tmp"
    # Every temporary file or directory made is written down, wherever it is
    printf '#!/usr/bin/env bash\nf=$("%s" "$@") && echo "$f" | tee -a "%s"\n' "$(PATH=/usr/bin:/bin type -P mktemp)" "$BATS_TEST_TMPDIR/made" \
        > "$BATS_TEST_TMPDIR/bin/mktemp"
    chmod +x "$BATS_TEST_TMPDIR/bin/mktemp"
    local sig f
    for sig in INT TERM; do
        FAKE_HANG=2 TMPDIR="$BATS_TEST_TMPDIR/tmp" announce_and_stop "$sig" 1 "$BATS_TEST_TMPDIR/t.torrent"
        [ "$status" -ne 124 ]
        [ -z "$(ls -A "$BATS_TEST_TMPDIR/tmp")" ]
    done
    [ -s "$BATS_TEST_TMPDIR/made" ]
    while read -r f; do [ ! -e "$f" ]; done < "$BATS_TEST_TMPDIR/made"
}

@test "--speed accepts a leading zero and refuses an absurd value" {
    run "$SCRIPT" --dry-run --no-color --speed 08 "$FIXTURES/simple.torrent"
    [ "$status" -eq 0 ]
    [[ "$output" == *"8 KB/s"* ]]
    [[ "$output" != *"08 KB/s"* ]]
    run "$SCRIPT" --speed 99999999999999999999 "$FIXTURES/simple.torrent"
    [ "$status" -eq 1 ]
}

@test "the release hook fails when it could not write the version" {
    cd "$BATS_TEST_TMPDIR"
    run bash "$BATS_TEST_DIRNAME/../.version-hook.sh" 9.9.9
    [ "$status" -ne 0 ]
    [[ "$output" != *"Updated"* ]]
    cp "$SCRIPT" .
    run bash "$BATS_TEST_DIRNAME/../.version-hook.sh" 9.9.9
    [ "$status" -eq 0 ]
    grep -q '^readonly VERSION="9.9.9"$' ratio-master.sh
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
