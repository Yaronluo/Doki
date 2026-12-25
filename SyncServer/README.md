# Doki 轻量进度与偏好同步服务 (`SyncServer`)

零外部依赖的 Python 3 + SQLite 服务端，按 Bangumi 账号同步三端（tvOS / iPhone / Mac）的播放进度、历史与观影资源偏好：

- **统一聚合同步（推荐，v4）** → `GET/POST /v2/sync`（单次往返同时交换进度与全部偏好；`GET` 供播放前微同步快速拉取）
- **播放进度秒数**与**播放历史（含删除墓碑）** → `GET/POST /v1/sync/progress`（向后兼容）
- **选源记忆与策略 / 弹幕映射与偏移 / 按条屏蔽规则 / 自定义源 / 播放习惯与音轨 / 隐藏继续观看 / 搜索历史** → `GET/POST /v1/sync/preferences`（向后兼容；独立 seq；视觉 UI 与弹幕排版始终留本机）
- **设备令牌** → `GET /v1/devices` 与 `server.py device` 命令

`/health` 的 `version` 为 `4`，返回持久数据库身份、记录数、偏好数、设备数与当前设备名。`/healthz` 不需要鉴权，只返回服务名与版本，供隧道/监控探活。

## 本地运行与测试

```sh
python3 -m unittest discover -s SyncServer -p 'test_*.py'
python3 SyncServer/server.py --port 8790 --db ./doki-sync.db
```

可选环境变量：

- `DOKI_SYNC_HOST`（默认 `0.0.0.0`；云端部署设为 `127.0.0.1`）
- `DOKI_SYNC_PORT`（默认 `8790`）
- `DOKI_SYNC_DB`（默认 `./doki-sync.db`）
- `DOKI_SYNC_TOKEN`（可选共享口令；迁移期兼容，留空则不校验共享口令）

## 鉴权

服务端支持两种 Bearer 令牌：

1. **共享口令**：`DOKI_SYNC_TOKEN`，所有 `user_key` 都可读写，适用于单人简易部署或从单口令实例平滑迁移。
2. **设备令牌**：`server.py device add` 生成，服务端只保存 SHA-256；每个令牌绑定允许的 `bgm:<id>`，访问其他账号返回 `403`，吊销后返回 `401`。

公开部署必须至少启用其中一种；`/healthz` 是唯一免鉴权端点，不返回记录。

## 设备管理

```sh
# 生成一次性显示的设备令牌
python3 SyncServer/server.py device add --label "Apple TV 4K" --user bgm:<YOUR_UID> --db ./doki-sync.db

# 查看设备（只显示标签、账号和最后使用时间，不显示令牌）
python3 SyncServer/server.py device list --db ./doki-sync.db

# 按标签、完整令牌或令牌哈希前缀吊销
python3 SyncServer/server.py device revoke "Apple TV 4K" --db ./doki-sync.db
```

令牌只在创建时输出一次；请直接写入设备钥匙串或本地 0600 配置，不要提交或发到聊天。

## 云端部署（VPS + Cloudflare Tunnel）

推荐自建部署方式：

- 服务只监听 `127.0.0.1:8790`，由 `cloudflared` 出站隧道暴露为自有 HTTPS 域名（如 `https://sync.example.com`）；VPS 不开放 80/443。
- systemd：`doki-sync.service`（同步服务）、`cloudflared-doki.service`（隧道）、`doki-sync-backup.timer`（每日备份）。
- 数据：`/var/lib/doki-sync/doki-sync.db`；备份：`/var/backups/doki-sync/`，保留 14 天，`latest.db` 供本地只读拉取。
- 如需异地备份，可通过受限只读 SSH key 配合 `SyncServer/pull-backup.sh`（通过环境变量 `DOKI_BACKUP_SSH_HOST`、`DOKI_BACKUP_SSH_KEY`、`DOKI_BACKUP_DEST` 配置）定时拉取 `latest.db` 并自动校验 SQLite 完整性。
- 迁移时复制原数据库并保留 `sync_metadata.server_id`；客户端只改地址，游标和记录连续，不需要重新绑定。

参考命令（路径与域名按实际部署替换）：

```sh
# VPS
sudo install -d -o root -g root -m 0755 /opt/doki-sync
sudo install -d -o doki-sync -g doki-sync -m 0700 /var/lib/doki-sync /var/backups/doki-sync
sudo install -d -o root -g doki-sync -m 0750 /etc/doki-sync
sudo install -o root -g root -m 0644 SyncServer/server.py /opt/doki-sync/server.py
sudo install -o root -g root -m 0755 SyncServer/backup.py /opt/doki-sync/backup.py

# 隧道（一次性登录后）
cloudflared tunnel create doki-sync
cloudflared tunnel route dns doki-sync sync.example.com
```

`/etc/cloudflared/config.yml`：

```yaml
tunnel: <tunnel-id>
credentials-file: /etc/cloudflared/<tunnel-id>.json

ingress:
  - hostname: sync.example.com
    service: http://127.0.0.1:8790
  - service: http_status:404
```

## 基础 systemd 部署示例（Linux）

如果不使用 Cloudflare Tunnel，仅在内网或反向代理后运行，可直接启用仓库提供的 `doki-sync.service` 模板（按需将 `User=doki-sync` 调整为实际运行用户）：

```sh
sudo useradd --system --no-create-home doki-sync || true
sudo install -d -o doki-sync -g doki-sync -m 0750 /opt/doki-sync
sudo install -o doki-sync -g doki-sync -m 0644 SyncServer/server.py /opt/doki-sync/server.py
sudo cp SyncServer/doki-sync.service /etc/systemd/system/doki-sync.service
sudo systemctl daemon-reload
sudo systemctl enable --now doki-sync
```
