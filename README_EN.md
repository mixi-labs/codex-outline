# Codex Outline

[简体中文](README.md) · **English** · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

A clickable outline for the **answer you're reading** in Codex desktop on macOS. Pick a question on the left, then use the headings on the right to jump straight to a section.

![Switch from reading a CSV to exporting orders, jump to the batch writer, then scroll through the answer as the highlighted heading follows.](docs/demo.gif)

*The demo runs the actual panel against a simulated conversation with adjusted timing. The panel UI is in Chinese.* [Static view](docs/demo.svg) · [Panel screenshot](docs/preview.png)

## Find a passage

1. **Switch turns.** Select a question marker on the left. The panel shows that question and the headings from its answer. Click a long question to expand the two-line preview.
2. **Jump to a heading.** In the demo, selecting “逐批追加订单” brings the batch writer and its explanation into view.
3. **Keep reading.** Scroll the answer to update the highlighted heading. Scroll the outline independently to browse ahead without losing your place.

## Install

For Intel and Apple Silicon Macs running macOS 13 or later. You need Codex desktop with thread tool panels, Git, and a CLI that supports `codex plugin`. The marketplace ships a prebuilt executable. No manual checkout or Swift build is needed.

```sh
codex plugin marketplace add mixi-labs/codex-outline --ref dist && codex plugin add codex-outline@mixi-labs
```

**Update** · `codex plugin marketplace upgrade mixi-labs`

**Uninstall** · `codex plugin remove codex-outline@mixi-labs`

Reopen the panel after an update. If it still shows the old version, restart the desktop app to reload the MCP service. Uninstalling removes the plugin and its cache while keeping the marketplace available.

<details>
<summary>Migrating from outline-local</summary>

Close the panel and run the install command above. Once it succeeds, remove the old installation and restart the desktop app to avoid running two MCP servers with the same name.

```sh
codex plugin remove codex-outline@outline-local
codex plugin marketplace remove outline-local
```

Keep the old installation if the new install fails. Removing the local marketplace leaves your original source checkout intact.

</details>

<details>
<summary>Missing codex command or removing the marketplace</summary>

If your desktop installation uses this default location, add the bundled CLI to the current shell and try again.

```sh
export PATH="/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS:$PATH"
```

After uninstalling, run `codex plugin marketplace remove mixi-labs` only if no other plugins use that marketplace.

</details>

<details>
<summary>Code signing and building from source</summary>

The default v0.3.0 build is ad hoc signed, without Apple Developer ID verification or notarization. If macOS blocks the executable or you prefer a local build, review the source and build it locally. Enable only one installation at a time.

With Xcode Command Line Tools installed, run `./install.sh` from the source repository root. Keep this checkout as the `outline-local` marketplace. Update with `git pull --ff-only && ./install.sh`. To uninstall, use the removal commands in the migration section above.

</details>

## Open the outline

1. In a local Codex thread, show the tabs at the top right. If tabs are already open, click **＋**.
2. Choose **当前回答大纲** (Current answer outline). If the shortcut is missing, open the additional tools menu next to **Open**.
3. If prompted, grant the desktop app named in the prompt access under **System Settings → Privacy & Security → Accessibility**. Reopen the panel.

To verify the installation, find an answer with Markdown headings and select a subheading in the panel.

## Permissions and data

The plugin uses the macOS Accessibility API to read the rendered question, headings, and positions in the foreground Codex conversation. Selecting a heading asks macOS to scroll that element into view. A read-only scroll listener filters events by foreground app and transcript bounds.

The local Swift service communicates with Codex over standard input and output. The plugin itself does not read session files, write questions or headings to disk, or call external models or network services.

<details>
<summary>How does the outline follow the answer?</summary>

Codex embeds the [panel](plugins/codex-outline/panel.html) through MCP Apps. The [Swift service](plugins/codex-outline/src/main.swift) provides panel tools for reading the outline and jumping to a heading.

- [Transcript](plugins/codex-outline/src/Transcript.swift) locates the current turn using question positions in the viewport, then builds the heading hierarchy. The service checks that a target still belongs to the current answer before jumping.
- [EventMonitor](plugins/codex-outline/src/EventMonitor.swift) listens for accessibility and scroll events. [RefreshScheduler](plugins/codex-outline/src/RefreshScheduler.swift) groups rapid events, processing scroll updates about every 150 ms.
- [OutlineStore](plugins/codex-outline/src/OutlineStore.swift) caches revisions. The visible panel checks once per second and skips unchanged renders. The service checks nearby headings and turn boundaries and rescans after about ten seconds without a scan. If event monitoring is unavailable, it scans on each check.

</details>

## Troubleshooting

**Missing panel?** Check Codex Outline under Settings → Plugins. Toggle it off and on, then open a new outline tab.

**Missing question markers?** Codex hides them when the transcript is narrow. Collapse the project sidebar or drag the panel divider to the right.

**Empty outline or wrong answer?** Focus the intended Codex window and bring the question into view. Only loaded content is available. Bold text alone does not count as a heading. The panel hides the question area when the text is unavailable.

The plugin depends on the desktop app's accessibility tree. If a Codex update breaks detection or navigation, include your macOS and Codex versions and a sanitized example when reporting the issue.

## Development and releases

See the [release guide](docs/RELEASING.md) for local builds, tests, and signing. When a version tag is pushed, [GitHub Actions](.github/workflows/marketplace.yml) builds and checks the universal executable, then publishes the installable files to `dist`. Source stays on `main`.
