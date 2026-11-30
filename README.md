<div align="right">
  <strong>简体中文</strong> · <a href="./README_EN.md">English</a>
</div>

<div align="center">
  <img src="./assets/app-icon.png" alt="AgyQuota" width="96" height="96" />
  <h1>AgyQuota</h1>
  <p><strong>轻量原生 macOS 菜单栏 Antigravity 额度监控工具</strong><br/>
  纯 SwiftUI + AppKit 原生打造 · 真毛玻璃弹窗 · 燃尽趋势曲线 · 零第三方依赖</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B_Universal_(Apple_Silicon_%26_Intel)-18181B?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
    <img src="https://img.shields.io/badge/Swift-100%25_Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift Native" />
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square" alt="MIT License" />
  </p>
  <p>
    <a href="https://github.com/9Ashwin/agy-quota/releases/latest">下载 Release（macOS Universal .dmg / .zip）</a>
  </p>
</div>

> **为什么做 AgyQuota？** — 零 Electron、零 WebView，用纯原生 SwiftUI + `NSVisualEffectView` 在 macOS 顶部菜单栏常驻展示 `agy` 的 5 小时与 7 天配额。底层只调用官方 `agy -p "/usage"`，不碰任何 OAuth 凭证，并内置临时失败保底缓存与过期副本防抖。

---

## 核心特性

- **原生毛玻璃弹窗**：基于 `MenuBarExtra(.window)` 与 `NSVisualEffectView`，实时穿透桌面壁纸，自适应系统深浅色模式与极细高光描边。
- **菜单栏双行紧凑指示器**：顶部菜单栏直接将 5 小时与 7 天百分比上下叠排，不展开弹窗即可一眼掌握两个周期的额度。
- **「剩余 / 已用」一键切换**：菜单栏与弹窗卡片同步切换展示剩余占比或已用占比。
- **周期燃尽曲线**：在本地记录精简历史采样点，绘制当前周期的消耗曲线与均匀消耗参考虚线，直观看出消耗速度是否偏快或富余。
- **稳健且克制的刷新策略**：
  - 仅调用本机官方 `agy -p "/usage" --print-timeout 15s`，绝不读取本地 OAuth Token 或直连私有接口。
  - 单飞并发锁（Single-Flight），避免同时启动多个 `agy` 进程。
  - 临时错误保底：遇到超时、网络波动或限流时保留磁盘缓存的上一次成功读数，不覆盖为空白或报错页。
  - 过期副本防抖：自动识别并丢弃后端多副本在重置后偶发回退到旧周期的异常读数。
  - 默认 **15 分钟** 低频自动刷新（可选 `5m` / `15m` / `30m` / `60m` / `手动`）。

---

## 工程架构与安全边界

| 维度 | 实现细节 |
| --- | --- |
| **全原生零依赖** | 纯 Swift 6（`AgyQuotaCore` 纯解析与历史引擎 + `AgyQuota` SwiftUI/AppKit 菜单栏应用），零第三方包依赖 |
| **账号安全边界** | 仅通过官方 `agy` CLI 非交互模式读取 `/usage` 文本输出；不读取凭证、不代理流量、不做高频轮询 |
| **本地持久化** | 仅在 `~/Library/Application Support/AgyQuota/` 原子写入最近快照与精简历史百分比，不含任何敏感信息 |
| **无 Dock 图标** | `Info.plist` 声明 `LSUIElement = true`，安静常驻菜单栏 |

---

## 快速安装与构建

### 方式一：直接下载 Release（推荐）
1. 前往 [GitHub Releases](https://github.com/9Ashwin/agy-quota/releases/latest) 下载 `AgyQuota-macOS-Universal.dmg`（支持 Apple Silicon & Intel）
2. 打开 `.dmg` 将 `AgyQuota.app` 拖入 `Applications`
3. 首次打开如遇未公证拦截，执行以下命令解除隔离后启动：
```bash
xattr -cr /Applications/AgyQuota.app && open /Applications/AgyQuota.app
```

### 方式二：从源码构建安装
- 环境要求：macOS 14.0+、Swift 6 工具链、已安装并登录官方 `agy` CLI（终端执行 `agy -p "/usage"` 可正常输出额度）

```bash
git clone https://github.com/9Ashwin/agy-quota.git
cd agy-quota
make test
make install
```

`make install` 会自动编译 Release 二进制、从 `assets/app-icon.png` 生成 `AppIcon.icns`、打包并签名到 `/Applications/AgyQuota.app`，随后直接启动到菜单栏。

### 卸载

```bash
make uninstall
```

---

## License

MIT
