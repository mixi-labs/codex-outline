# Codex Outline

**English** · [简体中文](README_CN.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

A clickable outline for the **current answer** in Codex desktop on macOS. Pick a question on the left, then jump to a section from the outline on the right.

![Switch to the question about exporting orders to CSV, click “Write the CSV file,” then scroll to see the outline follow the answer.](docs/orders-csv-en.gif)

- **Switch turns.** The panel lists headings from one answer at a time. Click the two-line preview to expand a long question.
- **Jump to a section.** Click a heading at any level to bring the corresponding passage into view.
- **Browse ahead.** The highlight follows the answer as you scroll. Scroll the outline independently to keep your place in the answer.

## Install

Requires macOS 13+, Codex desktop with thread tool panels, a CLI that supports `codex plugin`, and Git.

**Option 1 · Run in your terminal**

```sh
codex plugin marketplace add mixi-labs/codex-outline --ref dist && codex plugin add codex-outline@mixi-labs
```

**Option 2 · Send this to Codex**

> Install the Codex Outline plugin from <https://github.com/mixi-labs/codex-outline/tree/dist> and verify that it’s enabled.

## Update and uninstall

**Update** · `codex plugin marketplace upgrade mixi-labs`

**Uninstall** · `codex plugin remove codex-outline@mixi-labs`

## Open the outline

1. In a local Codex thread, show the tabs at the top right. If tabs are already open, click **＋**.
2. Choose **当前回答大纲** (Current answer outline). If the shortcut is missing, open the additional tools menu next to **Open**.
3. If prompted, grant the named desktop app access under **System Settings → Privacy & Security → Accessibility**, then reopen the panel.

## Architecture

Codex embeds the [MCP App panel](plugins/codex-outline/panel.html) beside the conversation and forwards its tool calls to a [local Swift service](plugins/codex-outline/src/main.swift). The service uses the [macOS Accessibility API](https://developer.apple.com/documentation/applicationservices/axuielement) to read and navigate the thread.

![Codex hosts the thread and panel. The panel calls the local MCP server through the host, and the server accesses the thread through macOS Accessibility.](docs/architecture.svg)

**Reading the outline.** [Transcript](plugins/codex-outline/src/Transcript.swift) uses question positions in the viewport to identify the current turn and builds a hierarchy from rendered headings. [OutlineStore](plugins/codex-outline/src/OutlineStore.swift) caches the question, headings, and active section. The visible panel calls `read_outline` once per second and skips rendering when the revision is unchanged.

**Jumping to a passage.** The panel passes a heading ID to `jump_to_heading`. The service checks that the target still belongs to the current answer before asking macOS to scroll it into view.

**Data scope.** The plugin works with content loaded in the foreground Codex window. It does not read session files, write questions or headings to disk, or call external models or network services.

## Troubleshooting

**Missing panel?** Check Codex Outline under Settings → Plugins. Toggle it off and on, then open a new outline tab.

**Missing question markers?** Codex hides them when the thread is narrow. Collapse the project sidebar or drag the panel divider to the right.

**Empty outline or wrong answer?** Focus the intended window and bring the question into view. Bold text alone does not count as a heading. The panel hides the question area when the text is unavailable.

## Development and releases

When a version tag is pushed, [GitHub Actions](.github/workflows/marketplace.yml) builds and checks the universal executable, then publishes the plugin to `dist`. Source stays on `main`. See the [release guide](docs/RELEASING.md).
