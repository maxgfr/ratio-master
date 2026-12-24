# Ratio Master

[![CI](https://github.com/maxgfr/ratio-master/actions/workflows/ci.yml/badge.svg)](https://github.com/maxgfr/ratio-master/actions/workflows/ci.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A torrent ratio tool that sends real HTTP announce requests to BitTorrent trackers. Parses `.torrent` files, computes info_hash, and reports incremental upload values to the tracker.

**⚠️ This tool sends real HTTP requests to trackers. Use responsibly and only on trackers you are authorized to use.**

```
  ____       _   _           __  __           _
 |  _ \ __ _| |_(_) ___     |  \/  | __ _ ___| |_ ___ _ __
 | |_) / _` | __| |/ _ \    | |\/| |/ _` / __| __/ _ \ '__|
 |  _ < (_| | |_| | (_) |   | |  | | (_| \__ \ ||  __/ |
 |_| \_\__,_|\__|_|\___/    |_|  |_|\__,_|___/\__\___|_|
```

## Features

- Parses real `.torrent` files (single-file and multi-file)
- Displays torrent metadata (name, size, pieces, tracker, comment)
- Computes info_hash in pure shell (no Python dependency)
- Emulates **qBittorrent 4.6.2** (default) or **uTorrent 3.3.2** (`--client` option)
- Sends real HTTP announces to the tracker (`started`, regular updates, `stopped`)
- Optional DNS-over-HTTPS resolver (`--dns`) when your ISP's DNS blocks the tracker
- Reports incremental upload values with configurable speed
- Hides the tracker's passkey in everything it shows, and keeps it out of process arguments
- Displays live status: simulated upload, reported ratio, speed, elapsed time, next announce
- Works on **Linux** and **macOS**
- Pure shell implementation with minimal dependencies
- Respects the [NO_COLOR](https://no-color.org/) standard

## Supported Clients

| Client | Version | Flag | Aliases |
|--------|---------|------|---------|
| qBittorrent | 4.6.2 | `--client qbittorrent` | `qb` |
| uTorrent | 3.3.2 | `--client utorrent` | `ut` |

qBittorrent is the default. Client selection is case-insensitive.

## Installation

### Via Homebrew (recommended)

```bash
# Install from tap
brew install maxgfr/tap/ratio-master

# Run
ratio-master my-file.torrent
```

### Manual installation

```bash
# Clone the repository
git clone https://github.com/maxgfr/ratio-master.git
cd ratio-master

# Make the script executable
chmod +x ratio-master.sh

# Optionally, add it to your PATH
ln -s "$(pwd)/ratio-master.sh" /usr/local/bin/ratio-master
```

### As an agent skill

A [`SKILL.md`](skills/ratio-master/SKILL.md) teaches coding agents (Claude Code, Cursor, Codex…) how to drive the CLI and troubleshoot announces:

```bash
npx skills add maxgfr/ratio-master
```

### Requirements

- **bash** 3.2+ (the one macOS ships works)
- **curl** (for HTTP requests to tracker; 7.62+ for `--dns`)
- **shasum** or **openssl** (for SHA1 or SHA-256 computation of info_hash)
- **awk** (included on all Unix systems)

## Usage

```
ratio-master [OPTIONS] <file.torrent>
```

### Options

| Option | Description | Default |
|--------|-------------|---------|
| `-c, --client <name>` | BitTorrent client to emulate (`qbittorrent`, `utorrent`) | `qbittorrent` |
| `-d, --dns <name\|url>` | DNS resolver for tracker requests, via DNS-over-HTTPS (`system`, `cloudflare`, `google`, `quad9`, or a `https://` DoH URL) | `system` |
| `-s, --speed <KB/s>` | Upload speed in KB/s | `512` |
| `--dry-run` | Show torrent info and info_hash without sending announces | - |
| `--no-color` | Disable colored output | - |
| `-v, --verbose` | Enable debug output (the passkey stays hidden) | - |
| `-V, --version` | Show version | - |
| `-h, --help` | Show help | - |

### Examples

```bash
# Start announcing with default speed (512 KB/s, runs until Ctrl+C)
ratio-master my-file.torrent

# Custom speed (1 MB/s)
ratio-master --speed 1024 my-file.torrent

# Emulate uTorrent instead of qBittorrent (default)
ratio-master --client utorrent my-file.torrent

# Short aliases work too: qb, ut
ratio-master -c ut my-file.torrent

# Resolve the tracker through Cloudflare when the ISP's DNS blocks it
ratio-master --dns cloudflare my-file.torrent

# Or any DNS-over-HTTPS endpoint
ratio-master --dns https://dns.example.org/dns-query my-file.torrent

# Inspect torrent metadata and info_hash only
ratio-master --dry-run my-file.torrent
```

### Example output

```
  TORRENT FILE
  Name:          Ratio-Master-Test-File
  Size:          100 MB
  Pieces:        400 (256 KB/piece)
  Tracker:       http://tracker.example.com:8080/announce

  ANNOUNCE PARAMETERS
  Client:           qBittorrent 4.6.2
  Speed:            512 KB/s
  Mode:             Seed (Ctrl+C to stop)

  STARTING ANNOUNCES
  (Ctrl+C to stop)

  Started: tracker responded OK (interval: 1800s)

  ↑ 5 MB simulated | reported ratio 0.00 | 512 KB/s | 10s | next in 29m50s

  ^C

  Stopped: tracker responded OK (interval: 1800s)

  ANNOUNCE STOPPED (Ctrl+C)

  RESULTS
  Simulated:     5 MB
  Reported:      5 MB (accepted by the tracker)
  Duration:      10s
  Torrent size:  100 MB
  Reported ratio: 0.05
  Status:        Ratio below 1.0
```

The reported ratio counts what the tracker accepted, not what was simulated: an upload value is
sent with each announce, in steps of 16 KB like the emulated clients do.

The exit code is 1 when the tracker never accepted an announce (nothing was reported), or did not
accept the last one (what was simulated since the one before is not reported).
A torrent file that is cut short or lacks its required fields is refused, `--dry-run` included.
Trackers that are not `http://` or `https://` (`udp://` for instance) are refused at start.

## Understanding Ratio

```
Ratio = Uploaded / Downloaded
```

| Ratio | Meaning |
|-------|---------|
| < 1.0 | You've downloaded more than you've uploaded |
| = 1.0 | You've given back as much as you received |
| > 1.0 | You're contributing more than you consume |

Tips for maintaining a good ratio on private trackers:

1. **Seed after downloading** - leave your client running
2. **Grab freeleech torrents** - download doesn't count against your ratio
3. **Use a seedbox** - if your home connection is limited

## How It Works

1. **Parse torrent file** - Extract tracker URL, torrent name, size, pieces
2. **Compute info_hash** - Bencode parser in shell and awk + SHA1, or truncated SHA-256 for a v2-only torrent (via `shasum` or `openssl`)
3. **Generate peer_id** - Client-specific peer ID (e.g. `-qB4620-` for qBittorrent, `-UT3320-` for uTorrent)
4. **Send `started` announce** - Initial HTTP request with `event=started`
5. **Increment upload counter** - Simulate upload at specified speed
6. **Send periodic announces** - Regular updates based on tracker's interval (30 seconds at least)
7. **Send `stopped` announce** - On Ctrl+C, send `event=stopped` before exiting

All announces include: `info_hash`, `peer_id`, `uploaded`, `downloaded`, `left`, `port`, `compact`, and optional `event`.

## Testing

Tests use [bats-core](https://github.com/bats-core/bats-core) (Bash Automated Testing System).

```bash
# Install bats
# macOS
brew install bats-core
# Ubuntu/Debian
sudo apt-get install bats

# Regenerate test fixtures (optional, already committed)
bash tests/generate-fixtures.sh

# Run tests
bats tests/ratio-master.bats
```

The test suite covers:

- Help and version output
- All error cases (missing file, invalid options, bad input)
- Torrent parsing (single-file, multi-file, minimal, large)
- All CLI options and shorthands
- Client selection (`--client`, `-c`, aliases, case-insensitivity, error cases)
- DNS selection (`--dns`, `-d`, presets, custom DoH URL, error cases)
- DNS block detection (loopback answer, unresolvable tracker) and the `--dns` hint
- `format_size` unit conversion with decimal precision
- `compute_info_hash` computation
- Damaged or misleading torrents, answers that are not a tracker's
- Passkey redaction, reported against simulated upload, temporary files
- Color mode and NO_COLOR compliance

## Project Structure

```
ratio-master/
├── ratio-master.sh              # Main script
├── test.torrent                 # Sample torrent file
├── skills/
│   └── ratio-master/SKILL.md    # Agent skill (npx skills add)
├── tests/
│   ├── ratio-master.bats        # Test suite (72 tests)
│   ├── generate-fixtures.sh     # Generates test torrent files
│   └── fixtures/                # Test .torrent files
├── .github/
│   └── workflows/
│       └── ci.yml               # ShellCheck + tests on Ubuntu & macOS
├── LICENSE
└── README.md
```

## License

[MIT](LICENSE)
