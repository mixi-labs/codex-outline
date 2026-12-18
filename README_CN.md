# Codex Outline

**简体中文** · [English](README.md) · [更新记录](CHANGELOG.md) · [MIT](LICENSE)

在 macOS 版 Codex 里，给**当前回答**加一个可点击的多级目录。打开面板即可识别当前回答，点击右侧标题可跳到对应章节。

![切换到「如何批量导出订单到 CSV？」，点击「写入 CSV 文件」跳转，滚动正文时大纲同步高亮。](docs/orders-csv-zh.gif)

- **切换提问**　大纲只显示这一轮回答的标题。顶部的长问题默认显示两行，点击可展开。
- **跳转章节**　点击任意一级标题，正文滚动到对应位置。
- **折叠与展开**　点击标题左侧的箭头收起或展开子标题。右上角的按钮可全部折叠或展开。
- **浏览目录**　滚动正文时，高亮跟随当前章节。单独滚动目录时，正文停在原处。

## 安装

需要 macOS 13+、支持会话工具面板的 Codex 桌面端、支持 `codex plugin` 的 CLI 和 Git。

**方式一　在终端运行**

```sh
codex plugin marketplace add mixi-labs/codex-outline --ref dist && codex plugin add codex-outline@mixi-labs
```

**方式二　发给 Codex**

> 请从 <https://github.com/mixi-labs/codex-outline/tree/dist> 安装 Codex Outline 插件，并确认插件已启用。

## 更新与卸载

**更新**　`codex plugin marketplace upgrade mixi-labs`

**卸载**　`codex plugin remove codex-outline@mixi-labs`

## 首次使用

1. 在 Codex 本地会话右上角点击 **显示标签页**。已有标签页时，点击 **＋**。
2. 选择 **大纲**。如果快捷方式里没有，展开「打开」旁的 **更多工具和快捷方式选项**。
3. 如果提示缺少权限，在 **系统设置 → 隐私与安全性 → 辅助功能** 中为提示所指的桌面程序授权，然后重新打开大纲。

## 插件架构

Codex 将 [MCP App 面板](plugins/codex-outline/panel.html) 嵌入会话右侧，并把面板的工具调用转发给[本地 Swift 服务](plugins/codex-outline/src/main.swift)。服务通过 [macOS 辅助功能 API](https://developer.apple.com/documentation/applicationservices/axuielement) 读取正文并执行跳转。

![Codex 桌面端托管正文和面板。面板经宿主调用本地 MCP 服务，服务通过辅助功能 API 访问正文。](docs/architecture.svg)

**读取大纲**　[Transcript](plugins/codex-outline/src/Transcript.swift) 从已渲染的标题构建层级。提问到达正文可见区域的中线时切换轮次，章节标题到达同一位置时更新高亮。滚到底时优先显示可见的最后一轮。切到其他应用时保留已有大纲，返回 Codex 后重新核对。

**刷新大纲**　[OutlineStore](plugins/codex-outline/src/OutlineStore.swift) 合并连续的刷新请求，后台一次只扫描一份正文。面板每秒调用一次 `read_outline`，读取最近一次校验通过的大纲。切换窗口后，旧扫描结果会被丢弃。

**跳转原文**　面板调用 `jump_to_heading` 并传入标题 ID。服务重新检查目标是否仍属于当前回答，再请求系统滚动到对应元素。

**数据范围**　插件只处理前台 Codex 窗口中已加载的内容。插件本身不读取历史会话文件，不将提问和标题写入磁盘，也不调用外部模型或网络服务。

## 常见问题

**找不到大纲入口？** 在「设置 → 插件」中确认 Codex Outline 已启用。关闭后重新启用，再打开新的大纲标签页。

**左侧提问锚点不见了？** Codex 根据正文宽度显示锚点。收起项目侧边栏，或向右拖动大纲分隔线。

**大纲为空或轮次不对？** 请将目标窗口切到前台。历史会话加载时，插件会自动重试。普通加粗文字不会进入目录。读不到提问时，面板会隐藏顶部的提问区域。

## 开发与发布

推送版本标签后，[GitHub Actions](.github/workflows/marketplace.yml) 会构建并验证双架构程序，将插件发布到 `dist` 分支。源码保留在 `main`。详见[发布指南](docs/RELEASING.md)。
