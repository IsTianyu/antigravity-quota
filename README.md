<div align="center">
  <img src="docs/app-icon.png" width="112" height="112" alt="Antigravity Quota App Icon" />
  <h1>Antigravity Quota</h1>
  <p><strong>100% 本地离线、零封号风险的 macOS 原生多账号配额看板与调度策略工具</strong></p>
  <p>
    <a href="README.md">简体中文</a> · <a href="README_EN.md">English</a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2013%2B-111827?logo=apple" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-WKWebView-2563eb" alt="Swift WKWebView" />
    <img src="https://img.shields.io/badge/size-~1.6MB-059669" alt="Size ~1.6MB" />
    <img src="https://img.shields.io/badge/license-MIT-64748b" alt="MIT License" />
  </p>
</div>

> **免责声明 / Disclaimer**：本项目为社区个人维护的**非官方本地辅助工具**，与 Google 无关（*Unofficial local companion tool, not affiliated with Google.*）。项目不包含任何破解、多开或绕过限制的功能，仅帮助你基于本地数据规划多个个人账号的配额刷新节奏。

---

## 为什么做这个工具？

不少多账号用户在使用第三方开源配额监控/刷新工具时，因为工具**私自提取 OAuth Token / 读取 Keychain / 后台高频轮询未公开接口**，导致账号触发风控被封禁。

**Antigravity Quota** 换了一条彻底安全、同样顺手的路线：**纯原生 Swift + `WKWebView` + Apple Vision（零 Electron、零第三方依赖、安装包仅约 1.6 MB）**，只在你打开或切回窗口时按需复用官方 `agy` CLI 查 1 次当前登录账号，其余一切离线完成。

## 界面预览（示例数据）

| 深色模式 | 浅色模式 |
| :---: | :---: |
| ![深色模式预览](docs/screenshot-dark.png) | ![浅色模式预览](docs/screenshot-light.png) |

---

## 四条防封安全红线

1. **WebView 严格离线隔离**：只加载 App Bundle 内的本地 `ui.html`，拦截一切外网导航（外链交由系统浏览器打开）。
2. **绝不碰凭证与内部数据库**：不读取 Antigravity App 的 SQLite、Keychain、Cookie 或 OAuth Token。
3. **零后台定时轮询**：关闭或切到后台时没有任何定时器发请求；仅在打开 App 或切回前台时触发同步（原生层强制 **60 秒自动冷却** / **20 秒手动 `⌘R` 冷却**）。
4. **仅复用官方公开 CLI**：按需调用官方 `agy login --status` 与 `agy usage --json`，只查询当前桌面客户端已登录的 1 个账号。

---

## 核心功能

- **Linear 风格全宽条状列表 + 醒目跳秒倒计时**：一眼看清每个账号的剩余百分比与精确刷新时间，当前在线账号默认置顶，点击邮箱一键复制，悬停百分比查看 `agy` 返回的精确小数。
- **5h + 周双桶真实配额模型**：`PRO` / `ULTRA` 账号同时跟踪 **5 小时短窗** 与 **周配额** 两个独立桶与倒计时；`FREE` 账号跟踪单周配额窗口；菜单内可随时显示/隐藏 `Claude / GPT` 配额。
- **三种调度策略（顶栏 `?` 内置大白话对照）**：
  | 策略 | 口诀 | 适用场景 |
  | :--- | :--- | :--- |
  | **临期优先**（默认） | 快过期的牛奶先喝 | 优先消耗即将刷新清零的余量，避免额度浪费 |
  | **错峰养号** | 别把鸡蛋放同一天 | 配合 **7 日错峰日历** 把多个 PRO 的刷新日分散到不同星期 |
  | **续航均衡** | 跑长活先挑油最满的车 | 挑选 `min(5h, 周)` 最高的账号，适合长时间连续开发 |
- **智能排序与续航估算**：支持 `智能排序 ⇅`（在线 → 已到期 → 临期 → 计时中 → 未计时 → 限流/耗尽）与手动固定顺序切换；根据历史同步快照自动估算剩余续航天数。
- **Apple Vision 纯离线 OCR 兜底**：不安装 `agy` 也能用——在官方客户端打开 `Settings > Models & Usage`，按 `⌘⌃⇧4` 截图到剪贴板，回本应用按 `⇧⌘V` 或直接拖入图片即可纯离线识别更新（支持中英混合文案）。
- **空状态与示例数据友好**：首次打开自带 4 个 `@example.com` 演示账号便于体验，可在右上角 `···` 菜单一键**清空所有账号**或**恢复示例账号**，也支持 JSON 导入导出。

---

## 安装与使用

### 方式一：下载 Release 安装包（推荐）

1. 前往本仓库 **Releases** 页面下载 `Antigravity-Quota-macOS-arm64.zip`。
2. 解压后将 `Antigravity Quota.app` 拖入 `/Applications`。
3. 由于使用本地 ad-hoc 签名（未使用付费 Apple Developer 公证证书），首次打开若 macOS 提示“无法验证开发者”，在终端执行一次：
   ```bash
   xattr -cr "/Applications/Antigravity Quota.app"
   ```
   或右键点击应用选择「打开」即可。

### 方式二：从源码编译（macOS 13+）

需要安装 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/IsTianyu/antigravity-quota.git
cd antigravity-quota
bash scripts/build_app.sh --install
```

脚本会自动编译原生二进制、生成标准 macOS 圆角超椭圆 `AppIcon.icns`、组装 Bundle、ad-hoc 签名并安装至 `/Applications/Antigravity Quota.app`。

### 可选：安装官方 `agy` CLI（启用自动同步）

```bash
bash scripts/install_agy_cli.sh
```

默认安装到 `~/.local/bin/agy`。应用启动时按以下顺序自动查找 `agy`：
1. 你在菜单栏「同步 → 指定 agy CLI 路径…」手动选择的路径；
2. 环境变量 `AGY_BIN`；
3. `~/.local/bin/agy`、`/opt/homebrew/bin/agy`、`/usr/local/bin/agy`、`/usr/bin/agy`；
4. 当前 `PATH` 环境变量中的所有目录。

---

## 数据存储与备份

- **默认存档路径**：`~/Library/Application Support/AntigravityQuota/antigravity-accounts.json`（可通过菜单 `⌘O` 绑定自定义 JSON 文件）。
- **原子写入与每日滚动备份**：每次保存均采用原子写入，并在同目录 `backups/` 下自动留存每日备份（自动清理超过 30 天的每日备份）。
- **纯本地**：所有数据与备份均已加入 `.gitignore`，不会上传到任何服务器。

---

## 跨平台贡献 / Windows 云端编译说明

即使你日常使用 **Windows** 维护仓库，也可以直接开发和发版：
- 直接用 Chrome / Edge 打开 `app/ui.html` 即可预览完整界面与交互（自动启用浏览器 `localStorage` 降级模式）。
- 仓库已内置 `.gitattributes`（强制 `.sh` / `.swift` / `.html` 等使用 `LF` 换行符）和 `.github/workflows/release.yml`（使用 GitHub Actions 免费的 `macos-15` runner）。
- 推送版本标签即可自动在云端完成编译、验签、打包并创建 Release：
  ```bash
  git tag v1.0.0
  git push origin v1.0.0
  ```

---

## 目录结构

```text
.
├── .github/workflows/release.yml   # GitHub Actions macOS-15 自动编译与发版
├── app/
│   ├── main.swift                  # 原生 macOS AppKit + WKWebView + Vision 桥接
│   ├── ui.html                     # 纯离线前端看板（零外部依赖）
│   ├── generate_icon.swift         # Squircle 圆角与标准 Apple ICNS 生成器
│   ├── icon-source.png             # 1024×1024 图标原画
│   └── Info.plist                  # macOS Bundle 元信息
├── docs/                           # README 预览图标与脱敏截图
├── scripts/
│   ├── build_app.sh                # 一键编译、生成图标、签名与安装
│   └── install_agy_cli.sh          # 安装官方 agy CLI（默认 ~/.local/bin）
├── .gitattributes
├── .gitignore
├── LICENSE
├── README.md
└── README_EN.md
```

---

## License

[MIT License](LICENSE)
