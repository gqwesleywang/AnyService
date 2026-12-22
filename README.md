# AnyService

零依赖的原生 macOS 菜单栏工具（AppKit `NSStatusItem` + SwiftUI），统一发现、备注和启停本机项目进程、本地 AI 引擎与 LaunchAgents。

## 核心特性
- **完全独立运行**：直接调用系统自带的 `lsof` / `ps` / `pgrep` / `launchctl` / `sqlite3`，无需后台服务或 Python/Node 运行时。
- **零硬编码、可配置**：
  - 默认扫描 `~/Documents/Projects`，可在「偏好设置」中添加或移除任意多个扫描目录。
  - 自动识别 `start.sh`、`package.json`（`dev`/`start`）、`server.py`/`app.py`/`main.py`、`index.html` 以及 `.env` 中的 `PORT=`。
  - 支持给每个项目自定义**备注名称、目标端口、启动命令、主页 URL、关联 LaunchAgent 与简短说明**。
  - 支持给每个 LaunchAgent 添加**备注名称与简短说明**。
- **忽略列表**：可一键隐藏暂时不想看的项目，随时在「已忽略」折叠栏中恢复。
- **独立日志窗口**：等宽字体、可缩放、支持复制与刷新。
- **可选模块**：可在「偏好设置」中开关本地 AI 引擎（`oMLX` / `LM Studio`）与 Hermes Cron 探测。
- **开机自启**：基于原生 `SMAppService`。

所有配置保存在 `~/Library/Application Support/AnyService/config.json`，不同 Mac 之间互不干扰。

## 构建与运行
```bash
chmod +x build.sh
./build.sh
open build/AnyService.app
```

> 建议将 `build/AnyService.app` 拖入 `/Applications/` 后再开启「开机自启」。
