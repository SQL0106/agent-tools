# dsh-pair

`dsh-pair` ensures the DeepSeek Harness WebUI (`dsh web`, systemd user unit `dsh-web`) is running
and prints verified tokenized links for every reachable address. `dsh web` binds loopback and
prints a per-process launch URL to stdout; `dsh-relay.py` exposes that listener on LAN IPv4 and
IPv6. `dsh-pair` reads the launch URL of the current service invocation from the journal, probes
candidate addresses, and prints only links that actually answer.

## Modes and options

| Command | Behaviour |
|---|---|
| `dsh-pair` | Start the unit when inactive and print verified links (no restart when already active) |
| `dsh-pair -y` | Allow automatic restarts without prompting (used with `--restart`) |
| `dsh-pair --local` | Show current listeners and verified links only; never starts, restarts, or changes `dsh-web` |
| `dsh-pair --restart` | Force a `dsh-web` restart to obtain a fresh token (asks first; rotates the token) |
| `dsh-pair --mask` | Mask the token in printed links (first 4 and last 4 characters; safe for screenshots) |

`--local` and `--restart` are mutually exclusive; conflicting combinations exit `2` before any
service or journal command runs.

## Environment

| Variable | Default | Meaning |
|---|---|---|
| `DSH_WEB_PORT` | `3080` | Web port |
| `DSH_WEB_UNIT` | `dsh-web` | systemd user unit |
| `DSH_PAIR_TIMEOUT` | `30` | Timeout in seconds for each external command (`systemctl`, `journalctl`, `sudo`, `curl`, `ss`, `ip`) |
| `DSH_PAIR_WAIT` | `120` | Seconds to wait for the launch URL after start/restart |

## Dependencies and exit status

Requires `systemctl`, `journalctl`, `curl`, `ss`, `ip`, `timeout`, and `hostname`; `sudo` is an
optional fallback when the user journal is not readable. Missing dependencies are reported before
any probe or service change.

Exit codes: `0` success; `1` service error, timeout, unreadable journal, unreachable service, or
no verified link; `2` invalid or conflicting options or invalid timeout/wait values.

## Behaviour notes and limitations

- `XDG_RUNTIME_DIR` is derived from `/run/user/$(id -u)` when unset (containers, cron).
- The journal is read with `journalctl --user`; if that fails the script falls back to
  `sudo -n journalctl`. Token lookup filters by the unit's current `InvocationID`
  (`_SYSTEMD_INVOCATION_ID=...`) so tokens printed by previous processes are excluded.
- `dsh web` can take about 60–80 s to print its launch URL when an upstream MCP startup
  probe times out; `DSH_PAIR_WAIT` bounds the wait and can be lowered for quick checks.
- Every external command runs with ambient proxy variables (`http_proxy`, `https_proxy`,
  `all_proxy`, `ftp_proxy`, `NO_PROXY`, and uppercase variants) unset and under
  `timeout --kill-after=2`, so a broken proxy cannot misreport a running service and a stuck child
  cannot hang the script. `curl` probes also use `--noproxy '*'`, `-m 4`, and a cookie jar.
- A link is printed only after the tokenized URL answers `303` with a cookie and the followed
  request ends with `200`; this validates token, Host trust fence, and bind together. Zero
  verified links exit `1` with a diagnostic.
- Virtual interfaces (`Meta`, `mihomo`, `clash*`, `docker*`, `br-*`, `veth*`, `virbr*`, `lxc*`,
  `lxd*`, `podman*`, `tun*`, `tap*`, `zt*`, `wg*`) and mihomo fake-ip ranges (`198.18.*`,
  `198.19.*`, `fdfe:dcba:9876:*`) are skipped. Links are labelled with the accurate category,
  address family, and interface name (for example `🏠 LAN IPv4 (wlan0)`).
- Outside `--local`, missing relay listeners produce warnings on stderr (no LAN IPv4 listener or
  no `[::]` listener). `--local` suppresses relay warnings and never starts an inactive service
  (it exits `1` with a hint instead).
- `--mask` redacts only the printed token; probes still use the real token, and masked links
  cannot be used to connect.

## Output style

`dsh-pair` and `oc-pair` share one output style: an unindented header `Product (host:port)`
line, a `listening: ...` line, a blank line, aligned `emoji label  url` rows with `localhost`
first, a blank line, and a closing note. Warnings and errors go to stderr as
`warning: ...` / `error: ...`. Labels name accurate categories with interface names and a
semantic emoji: `💻 localhost`, `🏠 LAN IPv4/IPv6 (iface)`, `🌍 Public IPv4/IPv6 (iface)`,
`🔐 Tailscale IPv4/IPv6 (iface)`, `📶 Cellular IPv4/IPv6 (iface)`.

## Tests

`tests/dsh-pair.sh` (also invoked by `tests/smoke.sh`) covers `--help`, option conflicts,
environment validation, dependency preflight, proxy isolation, read-only `--local`, token
masking, interface/fake-ip filtering, relay warnings, zero-link and missing-token failures,
bounded timeouts, journal failures, restart confirmation/`-y`, and automatic start using PATH
stubs only; it never calls the real service, journal, or network.