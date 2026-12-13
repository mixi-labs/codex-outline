# Codex Outline

**简体中文** · [English](README_EN.md) ·  [更新记录](CHANGELOG.md) · [MIT](LICENSE)

为 macOS 版 Codex 的**当前回答**加一个可点击的多级目录。左侧选提问，右侧选章节，直接回到长回答里想看的那一段。

![从读取 CSV 切换到导出订单，点击「逐批追加订单」跳到原文，再滚动正文，大纲跟随高亮。](docs/demo.gif)

*演示使用真实插件面板和模拟会话，播放节奏经过调整。* [静态图](docs/demo.svg) · [面板截图](docs/preview.png)

## 从提问找到段落

1. **切换轮次**　点击 Codex 左侧的提问锚点。右侧顶部显示这次提问，下方只列出这次回答的标题。长问题默认展示两行，点击即可展开。
2. **跳转到原文**　点击右侧的子标题，例如「逐批追加订单」。对应的代码和说明会滚动到视野内。
3. **继续阅读**　滚动正文时，目录高亮跟随当前章节。只滚动右侧目录时，正文停在原处。

## 安装

适用于 macOS 13 及以上版本的 Intel 和 Apple Silicon Mac。需要支持会话工具面板的 Codex 桌面端、Git 和支持 `codex plugin` 的 CLI。市场版已编译好，无需手动克隆仓库或编译 Swift。

```sh
codex plugin marketplace add mixi-labs/codex-outline --ref dist && codex plugin add codex-outline@mixi-labs
```

**更新**　`codex plugin marketplace upgrade mixi-labs`

**卸载**　`codex plugin remove codex-outline@mixi-labs`

更新后重新打开大纲。若仍显示旧版，重启桌面端以重新加载 MCP 服务。卸载会移除插件和安装缓存，保留市场供以后使用。

<details>
<summary>从旧版 outline-local 迁移</summary>

先关闭大纲，运行上面的安装命令。确认安装成功后，再移除旧版并重启桌面端，避免两个同名 MCP 服务同时运行。

```sh
codex plugin remove codex-outline@outline-local
codex plugin marketplace remove outline-local
```

安装失败时保留旧版即可。移除本地市场不会删除原先的源码目录。

</details>

<details>
<summary>终端找不到 codex，或希望移除市场？</summary>

如果桌面端使用以下默认路径，可在当前终端中启用内置 CLI，然后重试。

```sh
export PATH="/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS:$PATH"
```

卸载后，如果没有其他插件使用这个市场，可运行 `codex plugin marketplace remove mixi-labs`。

</details>

<details>
<summary>签名与源码安装</summary>

v0.3.0 默认使用临时签名（ad hoc），没有 Apple Developer ID 身份认证和公证。若系统阻止运行或希望自行构建，可审阅源码后使用本地版本。请只启用一种安装方式。

在含有 Xcode 命令行工具的 Mac 上，从源码仓库根目录运行 `./install.sh`。这会注册 `outline-local` 市场，请保留源码目录。后续用 `git pull --ff-only && ./install.sh` 更新，卸载命令见上方旧版迁移说明。

</details>

## 第一次打开

1. 在 Codex 本地会话右上角点击 **显示标签页**。已有标签页时，点击 **＋**。
2. 选择 **当前回答大纲**。如果快捷方式里没有，展开「打开」旁的 **更多工具和快捷方式选项**。
3. 如果提示缺少权限，在 **系统设置 → 隐私与安全性 → 辅助功能** 中允许提示所指的桌面程序，然后重新打开大纲。

打开一条带 Markdown 标题的回答，点击目录中的子标题即可验证跳转。

## 权限与数据

插件通过 macOS 辅助功能 API 读取前台 Codex 会话中已渲染的提问、标题及位置，点击标题时请求系统滚动到目标元素。滚轮监听器只读，并按前台应用和正文区域筛选事件。

本地 Swift 服务通过标准输入输出与 Codex 通信。插件本身不读取会话历史文件，不把提问或标题写入磁盘，也不调用外部模型或网络服务。

<details>
<summary>大纲如何跟随正文？</summary>

[面板](plugins/codex-outline/panel.html) 通过 MCP Apps 嵌入会话右侧。[Swift 服务](plugins/codex-outline/src/main.swift) 提供读取大纲和跳转两个面板工具。

- [Transcript](plugins/codex-outline/src/Transcript.swift) 根据提问在正文视口中的位置选择轮次，按标题层级生成目录。跳转前，服务会确认目标仍在当前回答中。
- [EventMonitor](plugins/codex-outline/src/EventMonitor.swift) 接收辅助功能通知和滚轮事件。[RefreshScheduler](plugins/codex-outline/src/RefreshScheduler.swift) 合并连续事件，滚动时按约 150 毫秒的间隔处理。
- [OutlineStore](plugins/codex-outline/src/OutlineStore.swift) 缓存大纲。可见面板每秒查询一次版本，内容未变就跳过重绘。服务还会检查轮次边界和附近标题的位置，并在约 10 秒未扫描时重新读取正文。监听器不可用时，每次查询都会重新读取。

</details>

## 常见问题

**找不到大纲入口？** 在「设置 → 插件」中确认 Codex Outline 已启用。关闭后重新启用，再打开新的大纲标签页。

**左侧提问锚点不见了？** Codex 根据正文宽度显示锚点。收起项目侧边栏，或向右拖动大纲分隔线。

**大纲为空或切错了轮次？** 先聚焦目标窗口，再将对应提问滚动到可见区域。插件只能读取已加载的内容。普通加粗文本不会进入目录，读不到提问时顶部会隐藏。

插件依赖桌面端的辅助功能树。如果 Codex 更新后识别异常，反馈时请附上 macOS 版本、Codex 版本和脱敏后的复现示例。

## 开发与发布

[发布指南](docs/RELEASING.md) 包含本地构建、验证和签名配置。[GitHub Actions](.github/workflows/marketplace.yml) 在推送版本标签时构建双架构程序，经检查后将可安装文件发布到 `dist` 分支。源码保留在 `main`。
