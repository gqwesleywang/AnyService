# Changelog

## 0.1.1 - 2026-12-22

### 新增
- 彻底去除个人项目硬编码，转为通用可移植版本：支持在「偏好设置」中增删多个项目扫描目录，所有个性化配置保存于 `~/Library/Application Support/AnyService/config.json`。
- 支持为每个项目自定义备注名称、目标端口、启动命令、主页 URL、关联 LaunchAgent 与简短说明，并提供「恢复自动识别」。
- 支持为每个 LaunchAgent 添加备注名称与说明。
- 新增项目忽略列表（支持单条隐藏、折叠查看、单个或全部恢复），持久化保存于 `UserDefaults`。

### 修复
- 改为通过 `lsof` 批量读取监听进程的工作目录（`cwd`），按端口、命令行路径与工作目录综合匹配运行中进程，解决相对路径启动或未配置端口的项目无法识别为运行中的问题。
- 增加一级子目录入口发现（如 `radar/start.sh`、`backend/start.sh`）以及从 `start.sh` 自动解析默认端口（如 `PORT="${...:-8100}"`、`HTTP_PORT=8788`、`--port 8100`）。
- 自动关联程序路径位于项目目录内的已加载 LaunchAgent，启停与重启走 `launchctl`。
- 启动子进程时注入 `PYTHONUNBUFFERED=1`，确保 Python 日志实时刷新。
- 将入口层从 SwiftUI `MenuBarExtra` 改为原生 AppKit `NSStatusItem` + `NSPopover`，解决部分环境下顶栏图标不显示的问题。
- 新增 `.gitignore`，排除 `build/`、`*.app/`、`*.dmg` 与 `.DS_Store` 等产物。

## 0.1.0 - 2026-12-22
- 首个可用版本：完成 macOS 菜单栏应用框架、4 个可折叠监控分区（项目进程、本地 AI 引擎、Hermes Cron、LaunchAgents）、独立浮动日志窗口及开机自启（`SMAppService`）。
- 完成本地原生引擎 `LocalControlEngine`，脱离外部 HTTP 后台服务独立运行。
