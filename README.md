<div align="right">
  <strong>简体中文</strong> · <a href="./README_EN.md">English</a>
</div>

<div align="center">
  <img src="./assets/app-icon.png" alt="Firefly" width="96" height="96" />
  <h1>Firefly · 萤火虫</h1>
  <p><strong>轻量原生 macOS 多 Agent 额度监控工具</strong><br/>
  自动发现本机 Antigravity (`agy`) · OpenAI Codex (`codex`) · Claude Code (`claude`)<br/>
  纯 SwiftUI + AppKit 原生打造 · 毛玻璃卡片 · 燃尽趋势曲线 · 一键检查更新</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B_Universal_(Apple_Silicon_%26_Intel)-18181B?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
    <img src="https://img.shields.io/badge/Swift-100%25_Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift Native" />
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square&logo=none" alt="MIT License" />
  </p>
  <p>
    <a href="https://github.com/9Ashwin/firefly/releases/latest">下载 Release（macOS Universal .dmg / .zip）</a>
  </p>
</div>

> **为什么做 Firefly（萤火虫）？** — 像夏夜萤火虫的微光一样，安静常驻 macOS 顶部菜单栏，一眼看清你本机所有 AI Coding Agent 的剩余额度。零 Electron、零 WebView，严格通过各家官方 CLI 本机接口读取，绝不提取或代理任何 OAuth 凭证。

| 浅色模式（macOS 原生毛玻璃） | 深色模式（自适应系统外观） |
| :---: | :---: |
| <img src="./docs/images/preview-light.png" alt="Firefly 浅色模式预览" width="360" /> | <img src="./docs/images/preview-dark.png" alt="Firefly 深色模式预览" width="360" /> |

---

## 支持的 Agent CLI（自动探测）

Firefly 启动时自动扫描本机已安装的 CLI，只展示你实际装了的工具：

| Agent CLI | 读取方式 | 展示内容 |
| --- | --- | --- |
| **Antigravity (`agy`)** | 官方 `agy usage --json`（需 `agy >= 1.5.22`） | Gemini / Claude & GPT 双池的 5 小时 & 7 天额度与重置时间（含过期副本防抖） |
| **OpenAI Codex (`codex`)** | 官方 `codex app-server` stdio JSON-RPC | 套餐类型（如 Pro 100 / Plus / Pro）及 5 小时 / 7 天 / 本月限额 |
| **Claude Code (`claude`)** | 官方 `claude -p "/usage"` | 订阅账号的 5 小时 & 7 天限额；API / 按量接入自动识别并清晰标注 |

---

## 核心特性

- **极简菜单栏萤火虫图标**：顶部菜单栏只安静驻留一枚高清矢量萤火虫剪影，点击展开毛玻璃卡片查看全部额度，不挤占菜单栏空间。
- **全部总览 + 按 Agent 切 Tab + 自由折叠**：顶部 Tab 一键在 `全部` / `AGY` / `Codex` / `Claude` 间切换，固定稳定窗口高度零频闪；任意 Agent 区块和子模型池均可折叠。
- **「剩余 / 已用」同步切换**：顶部一键切换展示剩余比例或已用比例。
- **周期燃尽曲线**：本地精简落盘历史采样点，绘制当前周期消耗曲线与均匀消耗参考虚线。
- **稳健且克制的刷新**：单飞并发锁、系统代理自动继承（`CFNetworkCopySystemProxySettings`）、临时失败 `keepLast` 缓存保底、默认 **15 分钟** 低频刷新（可选 `5m` / `15m` / `30m` / `60m` / `手动`）。
- **静默检查更新 & 一键原地升级**：支持校验 `SHA256SUMS.txt`、挂载 DMG 原子替换（失败自动回滚）并重启。

---

## 快速安装

### 方式一：直接下载 Release（推荐）
1. 前往 [GitHub Releases](https://github.com/9Ashwin/firefly/releases/latest) 下载 `Firefly-macOS-Universal.dmg`（支持 Apple Silicon & Intel）
2. 将 `Firefly.app` 拖入 `Applications`
3. 首次打开如遇未公证拦截，执行以下命令解除隔离后启动：
```bash
xattr -cr /Applications/Firefly.app && open /Applications/Firefly.app
```

### 方式二：从源码构建安装
```bash
git clone https://github.com/9Ashwin/firefly.git
cd firefly
make test
make install
```

### 卸载
```bash
make uninstall
```

---

## License

MIT
