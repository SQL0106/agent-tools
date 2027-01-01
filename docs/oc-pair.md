# oc-pair

`oc-pair` exposes the `opencode serve` instance on the LAN / public IPv6 (or restricts it back to
loopback) and prints one-time pairing links built from the real network interfaces and the actual
listener families. It takes only the one-time token from `opencode pair`; the link list itself is
rebuilt by `oc-pair`, excluding virtual/fake-ip interfaces (docker, veth, mihomo TUN, etc.).

## Modes

| Command | Behaviour |
|---|---|
| `oc-pair` | Set hostname to `::` (dual-stack IPv4 + IPv6) when needed and restart the service (asks first; drops running sessions) |
| `oc-pair -y` | Same, without confirmation |
| `oc-pair --v4` | Pair mode bound to IPv4-only `0.0.0.0` |
| `oc-pair --local` | Show current listeners and verified links only; never sets, starts, or restarts the service |
| `oc-pair --lock` | Bind back to loopback `127.0.0.1` and restart |
| `oc-pair --mask` | Mask the token in printed links (first 4 and last 4 characters; safe for screenshots) |

`--local`, `--lock`, and `--v4` are mutually exclusive; conflicting combinations exit `2` before
any `opencode` command runs.

## Environment

| Variable | Default | Meaning |
|---|---|---|
| `OC_PAIR_TIMEOUT` | `30` | Timeout in seconds for each `opencode` command (`status`, `set`, `start`, `restart`, `pair`) |
| `OC_PAIR_WAIT` | `15` | Seconds to wait for the service URL hostname and listeners to settle after start/restart |

## Dependencies and exit status

Requires `opencode`, `curl`, `ss`, `ip`, `timeout`, and `hostname`; missing dependencies are
reported before any probe or service change.

Exit codes: `0` success; `1` service error, timeout, unreachable service, or no verified link;
`2` invalid or conflicting options or invalid timeout values.

## Behaviour notes and limitations

- Every `opencode` subcommand runs with ambient proxy variables (`http_proxy`, `https_proxy`,
  `all_proxy`, `ftp_proxy`, `NO_PROXY`, and uppercase variants) unset and under `timeout`, so a
  broken proxy cannot misreport a running service as `stopped` or hang the script. `curl` probes
  use `--noproxy '*'`.
- Reachability probes request only the service HTTP root (`/`). They confirm that an address
  answers (`200`, `401`, or `403`) but never request `/auth/connect/<token>`, so they do not
  validate or consume the one-time token. The token is never passed to `curl` or included in
  any probe URL; it is only used to build the printed link rows.
- Each invocation requests exactly one fresh token from `opencode pair`. Every printed row
  shares that single token, so opening any one link consumes the token for the whole run;
  opening a second row from the same output returns "expired or already used". The token
  expires after the lifetime reported by `opencode pair` (5 minutes for opencode v2.5.1).
  The closing note records when the links were generated and that parsed lifetime, so a
  stale link left in terminal scrollback is easy to spot.
- If a browser reports `This pairing link expired or was already used. Run "opencode pair" to
  get a new one`, rerun `oc-pair` and open the fresh link immediately. Common causes are a
  link from an earlier run (past the 5-minute lifetime), a link already opened once
  (including another address row from the same run), or a `--mask` URL (redacted token,
  never valid for access). This is opencode's single-use pairing design, not a probe
  consuming the token.
- Only one loopback link is printed, using the `localhost` hostname (the same listener as
  `127.0.0.1`; browsers may treat the two names as different sites/storage), so there is no
  separate `127.0.0.1` / `Local` line.
- Link labels combine the accurate address category with the interface name and a semantic
  emoji: `💻 localhost`, `🏠 LAN IPv4 (wlan0)`, `🌍 Public IPv6 (wlan0)`,
  `📶 Cellular IPv6 (ccmni0)`, `🔐 Tailscale IPv6 (tailscale0)`.
- `--mask` redacts the token in printed links only (`first4…last4`); reachability probes still use
  the real one-time token, and masked links cannot be used to connect.
- `--local` leaves configuration and listeners untouched, but still calls `opencode pair`, which
  creates a new in-memory one-time token; it does not consume existing tokens or write to disk.
- A stopped service is only recognized from explicit `stopped` / not-running status output;
  timeout or unrecognized status output is treated as an error and never triggers `service
  set/start`.
- Timeout, service-set failure, or zero verified links exit non-zero with a diagnostic.
- Warnings and progress lines use plain ASCII `warning:` / `error:` on stderr; listener warnings
  (missing IPv4/IPv6 listeners, IPv4-only hostname) do not get printed into the link table.
- Output style is shared with `dsh-pair`: unindented header `opencode serve (host:port)`,
  `listening: ...` line, blank line, aligned `emoji label  url` rows with `localhost` first
  (matching the same emoji categories as `dsh-pair`), blank line, and a closing note.

## Tests

`tests/oc-pair.sh` (also invoked by `tests/smoke.sh`) exercises `--help`, option conflicts,
dependency preflight, proxy isolation, read-only `--local`, single loopback link
(`localhost`, no `Local` duplicate), emoji labels with interface names, `--mask`,
zero-link/token-parse failures, timeouts, `service set` failure, and `wait_up` listener checks
using PATH stubs only; it never calls the real service or network. It also asserts that
`opencode pair` is invoked exactly once per run, that no probe URL contains `/auth/connect/`
or the token, and that the parsed token lifetime is printed.