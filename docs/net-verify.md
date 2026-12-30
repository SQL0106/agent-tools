# net-verify — local network configuration self-check

Read-only tool: changes no mihomo config, sends no write requests. It exists to make "a config change
that quietly breaks something" checkable: run it after editing networking/DNS/proxy to confirm no link is down.

## Usage

```sh
net-verify              # human-readable; exit code 1 on any check FAILs
net-verify --quiet      # no output, exit code only; on failure writes the journal via logger -t net-verify
net-verify --help

NET_VERIFY_FEDORA_VER=45 net-verify     # override the version used for repomd.xml
NET_VERIFY_MIHOMO_CONF=... net-verify   # override the mihomo config path
```

## Checks (11 items)

| Group | Item | Criterion |
|---|---|---|
| TUN | Address `198.18.0.1` (mihomo TUN, local interface `Meta`) | PASS when found in `ip -brief addr` |
| Service | `mihomo.service` | `systemctl is-active` = active |
| Selectors | Current values of `📦 大流量下载` and `🚀 节点选择` | PASS when the API returns `now`; the value is printed as-is |
| DNS | The aliyun / ustc / tuna mirror domains | FAIL if any `getaddrinfo` fails (fake-ip addresses are normal) |
| HTTP | fedora metalink + `repodata/repomd.xml` on the three mirrors | 2xx/3xx PASS, 5s timeout |

The mihomo API address and secret are read from `/etc/mihomo/config.yaml`; the secret stays in memory and
goes only into the `Authorization` header — **never printed, never written to disk, never in argv**.

## Scheduled self-check

`./install.sh --timers` installs and enables the user timer:

- `net-verify.timer`: `OnBootSec=2min` + `OnUnitActiveSec=24h` (Persistent)
- `net-verify.service`: `ExecStart=%h/.local/bin/net-verify --quiet`

```sh
systemctl --user list-timers net-verify.timer
journalctl --user -t net-verify -n 20
systemctl --user start net-verify.service   # run once now
```

## Known pitfalls

- On mainland mirrors the repomd path is `.../os/repodata/repomd.xml` (since Fedora 45, `os/repomd.xml`
  returns 404).
- Under fake-ip mode, `getent hosts` returning 198.18.x.x is expected; a DNS FAIL only means a broken lookup.
- TLS `UNEXPECTED_EOF_WHILE_READING` is the classic symptom of a mihomo DNS-layer fault, not a dead mirror.
