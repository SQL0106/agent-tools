# net-verify — 本机网络配置自检

只读工具：不改 mihomo 配置、不发写请求。用于「配置改动留雷」的可查化——
改完网络/DNS/代理后跑一次，确认没有把某条链路弄断。

## 用法

```sh
net-verify              # 人类可读，任一 FAIL 退出码 1
net-verify --quiet      # 不输出，只返回退出码；失败时 logger -t net-verify 写 journal
net-verify --help

NET_VERIFY_FEDORA_VER=45 net-verify     # 覆盖 repomd.xml 用的版本号
NET_VERIFY_MIHOMO_CONF=... net-verify   # 覆盖 mihomo 配置路径
```

## 检查项（11 项）

| 组 | 内容 | 判据 |
|---|---|---|
| TUN | 地址 `198.18.0.1`（mihomo TUN，本机接口名 `Meta`） | `ip -brief addr` 中找到即 PASS |
| 服务 | `mihomo.service` | `systemctl is-active` = active |
| 选择器 | `📦 大流量下载`、`🚀 节点选择` 当前值 | API 返回 `now` 即 PASS；值直接打印 |
| DNS | aliyun / ustc / tuna 三个镜像域 | `getaddrinfo` 任一失败即 FAIL（fake-ip 地址属正常） |
| HTTP | fedora metalink + 三个镜像的 `repodata/repomd.xml` | 2xx/3xx PASS，5s 超时 |

mihomo API 地址与 secret 从 `/etc/mihomo/config.yaml` 读取；secret 只在内存中
放进 `Authorization` header，**不打印、不落盘、不进 argv**。

## 定时自检

`./install.sh --timers` 安装并启用 user timer：

- `net-verify.timer`：`OnBootSec=2min` + `OnUnitActiveSec=24h`（Persistent）
- `net-verify.service`：`ExecStart=%h/.local/bin/net-verify --quiet`

```sh
systemctl --user list-timers net-verify.timer
journalctl --user -t net-verify -n 20
systemctl --user start net-verify.service   # 立即跑一次
```

## 已知坑

- 国内镜像的 repomd 路径是 `.../os/repodata/repomd.xml`（Fedora 45 起，`os/repomd.xml`
  会 404）。
- fake-ip 模式下 `getent hosts` 返回 198.18.x.x 是正常现象，DNS FAIL 只看解析异常。
- TLS `UNEXPECTED_EOF_WHILE_READING` = mihomo DNS 层故障的典型症状，不是镜像挂。
