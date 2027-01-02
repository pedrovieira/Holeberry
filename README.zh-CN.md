<p align="center">
  <img width="1456" height="484" alt="Holeberry" src="Assets/README header.png"/>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="https://holeberryapp.com">Website</a>
</p>

<p align="center">
  <b>Pi-hole 就在你的菜单栏里。</b><br />
  一款原生、现代的 macOS 菜单栏应用，用于监控和控制你的 Pi-hole® 服务器——无需打开浏览器标签页。
</p>

<p align="center">
  <a href="https://github.com/pedrovieira/Holeberry/releases">
    <img width="216" src="https://img.shields.io/github/downloads/pedrovieira/Holeberry/total?style=for-the-badge&label=Downloads&labelColor=2A0E52&color=C2318F" alt="总下载量" />
  </a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white&style=flat-square" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square" alt="MIT License" />
  <img src="https://img.shields.io/github/v/release/pedrovieira/Holeberry?style=flat-square" alt="Latest release" />
  <img src="https://img.shields.io/badge/Pi--hole-v5%20%26%20v6-96C93C.svg?style=flat-square" alt="Pi-hole v5 & v6" />
</p>

## Holeberry 是什么？

<picture>
  <source media="(max-width: 600px)" srcset="Assets/menu.png" width="600">
  <img width="299" align="right" alt="Holeberry 菜单，显示两台 Pi-hole 服务器" src="Assets/menu.png"/>
</picture>

Holeberry 是一款轻量级 macOS 菜单栏应用，让你的 Pi-hole® 触手可及。查看屏蔽状态与查询统计、按指定时长或无限期禁用屏蔽、解除当前浏览器标签页中域名的屏蔽，以及将最近被屏蔽的域名加入白名单或解除屏蔽——全程无需打开 Pi-hole 网页管理界面。

它支持 Pi-hole® **v6** 与 **v5**（*未经充分测试*）、多台服务器以及全局键盘快捷键。

打开菜单即可查看 Pi-hole® 的健康状况，两台服务器时还会分别显示各自的状态；同时汇总显示所有服务器的**总查询量与屏蔽查询数**。

### 安装

使用 [Homebrew](https://brew.sh) 安装：

```bash
brew install --cask holeberry
```

或者手动安装：

1. 从 [Releases](https://github.com/pedrovieira/Holeberry/releases) 页面下载最新的 `Holeberry-<版本号>.dmg`。
2. 打开 DMG，将 **Holeberry** 拖入你的 `Applications` 文件夹。

Holeberry 使用 Developer ID 签名，并已通过 Apple 完全公证（notarization）。

### 系统要求

- **macOS 14（Sonoma）或更高版本** —— Holeberry 基于 Swift 6 构建，充分利用了现代 macOS API。
- 一台可从你的 Mac 访问的 Pi-hole® 服务器（v6 或 v5），位于本地网络或其他位置均可。

## 功能特性

### 多台服务器

在一个菜单中管理最多**两台 Pi-hole® 服务器**。你在 Holeberry 中执行的每个操作——屏蔽、解除屏蔽、白名单更改等——都会**同时应用到所有服务器**。

这一点很重要：无法保证你的 Mac 只会使用第一个 DNS 服务器。有了 Holeberry，所有服务器始终保持同步。每台服务器的状态圆点和聚合统计都直接显示在菜单中。

<p align="center">
  <img width="700" height="351" alt="desktop-app-banner" src="Assets/max-connections.png"/>
</p>

### 定时关闭屏蔽

快速**全局**禁用屏蔽，作用于所有 Pi-hole® 服务器，持续指定时长或无限期。菜单栏中的**计时器胶囊**会显示倒计时，时间一到，屏蔽将自动重新启用。

<p align="center">
  <img width="422" height="164" alt="desktop-app-banner" src="Assets/menu-unblock.png"/>
</p>

### 解除当前浏览器标签页的屏蔽

Holeberry 能检测 **WebKit（Safari、Orion）、Chrome/Chromium、Gecko（Firefox、Zen 等）**中的当前标签页，解除该域名及其 `www.` 版本的屏蔽——当页面因 Pi-hole 屏蔽而无法加载时尤其好用。页面能正常加载，网络的其他部分仍然受到保护。你也可以将该域名加入白名单。

查看[支持的浏览器及检测方式](docs/SUPPORTED-BROWSERS.md)。

<p align="center">
  <img width="668" height="251" alt="desktop-app-banner" src="Assets/browser-unblock.png"/>
</p>

### Gravity，就在你的菜单栏里

从菜单或通过全局键盘快捷键触发 **gravity 更新**，**同时作用于所有服务器**。你还可以设置自动更新：每 6 或 12 小时、每天或每周。Gravity 更新需要 Pi-hole® **v6**。

### 最近被屏蔽的域名，一目了然

浏览 Pi-hole® 最近屏蔽的域名（来自你的 Mac 或所有客户端），并直接在菜单中解除屏蔽或加入白名单。

<p align="center">
  <img width="400" height="316" src="Assets/recently-blocked.png"/>
</p>

### 让 AI 智能体使用 Holeberry

AI 智能体可以使用 `holeberry` 命令读取状态、统计信息、被屏蔽的域名和设备，暂停或恢复屏蔽，解除一个域名的屏蔽，以及更新 Gravity。

AI 智能体访问默认关闭。请在「设置 → AI」中开启。开启访问后，智能体始终可以读取。每项操作都需要单独开启对应的开关：**Pause and resume blocking**、**Unblock domains** 和 **Update Gravity**。

AI 智能体可以看到服务器地址、统计信息、被屏蔽的域名、设备名称和设备 IP 地址，并可以将它们发送给其 AI 提供商。

在「设置 → AI」中，点击 **Command line tool** 和 **Agent skill** 的 **Install…** 进行安装。删除应用前，请点击两项的 **Remove**。如果使用自定义 Claude Code 文件夹，请运行：

```bash
mkdir -p "$CLAUDE_CONFIG_DIR/skills"
ln -s "/Applications/Holeberry.app/Contents/Resources/Skills/holeberry" "$CLAUDE_CONFIG_DIR/skills/holeberry"
```

所有命令、选项和退出码请见 [CLI 参考](docs/CLI-REFERENCE.md)。

## 小组件

将 Holeberry 添加到桌面或通知中心。每个小组件展示过去 24 小时的数据，可覆盖所有服务器，也可只显示你选择的一台服务器。

### Query statistics（查询统计）

显示你的屏蔽率、总查询量和屏蔽查询数。中号和大号还会显示图表，大号在你有两台服务器时还会分别显示每台服务器的数据。

<p align="center">
  <img width="150" align="top" alt="查询统计小组件，小号" src="Assets/widget-query-statistics-small.png"/>
  <img width="315" align="top" alt="查询统计小组件，中号" src="Assets/widget-query-statistics-medium.png"/>
  <img width="315" align="top" alt="查询统计小组件，大号" src="Assets/widget-query-statistics-large.png"/>
</p>

### Top blocked domains（最常被屏蔽的域名）

Pi-hole® 屏蔽次数最多的域名：中号显示前 5 个，大号显示前 10 个。

<p align="center">
  <img width="315" align="top" alt="最常被屏蔽的域名小组件，中号" src="Assets/widget-top-blocked-medium.png"/>
  <img width="315" align="top" alt="最常被屏蔽的域名小组件，大号" src="Assets/widget-top-blocked-large.png"/>
</p>

## 未来计划

未来的版本可能会支持其他 DNS 提供商，例如 AdGuard Home 和 Technitium，可以单独使用，也可以与 Pi-hole® 并行使用。

这只是一份愿望清单，并非承诺，优先级由需求决定。如果你想看到其中任何一项，请开一个 [issue](https://github.com/pedrovieira/Holeberry/issues)。

## 常见问题

### 我的 Pi-hole 凭据存储在哪里？
在 macOS **钥匙串（Keychain）** 中——与邮件、Safari 和系统使用的安全存储相同。Holeberry 绝不会以明文存储密码。

### 可以使用没有密码的 Pi-hole 吗？
可以。未设置密码的服务器（v5 和 v6 均支持）可以完全正常使用——添加服务器时留空 Credential 字段即可。此类服务器不会在钥匙串中保存任何凭据。

### Holeberry 需要哪些权限？为什么？
- **本地网络（Local Network）**：连接 Pi-hole 服务器所必需。
- **自动化（Automation）**：可选，用于读取 WebKit/Chromium 系列浏览器中的当前标签页。macOS 会在首次使用时询问。
- **文件与文件夹（Files & Folders）**（macOS 27 及更高版本）：可选，用于读取 Firefox/Gecko 系列浏览器中的当前标签页。请在「系统设置 → 隐私与安全性 → 文件与文件夹」中一次性开启（Holeberry → 你的浏览器）。访问被阻止时，Holeberry 会提供该设置的直达链接。

**菜单中没有出现浏览器标签页？** 请检查对应浏览器的权限，并确认「设置 → 通用」中的浏览器标签页解除屏蔽已开启。

## 从源码构建

```bash
git clone https://github.com/pedrovieira/Holeberry.git
cd Holeberry
open Holeberry.xcodeproj
```

选择 **Holeberry** scheme，然后点击运行（⌘R）。你需要 Xcode 27 或更高版本。测试、lint 和项目生成请参阅 [CONTRIBUTING.md](CONTRIBUTING.md#build-and-test)。

## 参与贡献

欢迎通过 [issues](https://github.com/pedrovieira/Holeberry/issues) 提交 bug 报告和功能请求。PR 请以 `main` 分支为目标，并确保现有测试套件通过。欢迎 AI 辅助的贡献——如果你的 PR 由 AI 辅助完成，请在 PR 描述中注明这一点，并说明所使用的工具和模型。如果你计划较大的改动，请先开一个 issue 沟通——这对我们双方都省时间。

## AI 辅助开发

这个项目的大部分代码是由 AI 编写的，我想对此坦诚说明。在每一步，架构、功能、范围和设计都由我主导并审查。AI 只是让这一切更快实现。

## 致谢

使用 [Sparkle](https://github.com/sparkle-project/Sparkle)、[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)、[Defaults](https://github.com/sindresorhus/Defaults)、[SymbolPicker](https://github.com/SzpakKamil/SymbolPicker)、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、[SwiftLint](https://github.com/realm/SwiftLint)，以及 `swift-format` 构建。

---

*Pi-hole® 是 Pi-hole LLC 的注册商标。Holeberry 是独立项目，与 Pi-hole LLC 没有任何关联。*
