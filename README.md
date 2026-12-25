# WorkDeck

面向日常开发与办公的原生 macOS（SwiftUI）多合一工作台，整合了三大核心工具：

1. **多跳网络隧道（sshuttle）与实时连接监控**
   - 可视化 1 跳 / 多跳 `ProxyJump` 链路拓扑，支持从 `~/.ssh/config` 导入节点与指定独立私钥。
   - 目标机器 / CIDR 自动补全 `/32`、独立开关、排除网段 `-x`、终点机 Python 3 探测、免密 sudo 一键配置与 PTY 密码弹窗兜底。
   - 实时事件流监控经过隧道的所有 TCP 连接，支持分页浏览、热点目标汇总与历史回看。
2. **DNS 解析切换（`/etc/hosts`）**
   - 一键在「代理 IP / 域名 IP / 移除」之间切换目标域名，支持一键配置受限免密切换（`/etc/sudoers.d/shuttledeck_dns`），秒切免输密码。
   - 管理目标域名列表、单条解析增删与刷新 macOS DNS 缓存。
3. **云打印（PrintToCloud）**
   - 内置 `printtocloud-cli`、`printtocloud-backend` 与 `PrintToCloud.ppd`，支持一键安装/更新 macOS 系统虚拟打印机（任意应用 `⌘P` 选择「PrintToCloud 云打印」）。
   - 查看云打印队列、拖放或选择文件（PDF/Word/图片/文本）上传打印，支持暂停、继续、转黑白与删除任务。

## 编译与安装

```bash
./scripts/bundle.sh --install
```

产物位于 `dist/WorkDeck.app` 并自动安装到 `/Applications/WorkDeck.app`。

## 发布新版本（GitHub Releases 应用内自动更新）

WorkDeck 内置了基于 `https://github.com/frochyzhang/workdeck` GitHub Releases 的应用内自动更新（启动自动静默检查 + 手动「检查更新」+ 下载进度条 + SHA-256 校验 + 断开隧道清理 `pf` 规则 + 原子替换重启与回滚保护）。

发布新版本只需一条命令：

```bash
# 仅本地生成 dist/WorkDeck-1.0.1.zip 和 .sha256
./scripts/release.sh 1.0.1 "本次更新内容说明"

# 或直接通过 gh CLI 发布到 GitHub Releases
./scripts/release.sh 1.0.1 "本次更新内容说明" --publish
```

