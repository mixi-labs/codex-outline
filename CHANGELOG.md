# Changelog

## 0.5.0

- Collapse individual sections or the whole outline. The highlight follows the nearest visible parent, and clicking a heading still jumps to its section.
- Serve panel reads from the latest validated snapshot while a single background worker scans the transcript. Coalesce bursts of scroll and layout events.
- Discard results from previous windows and revalidate the turn and heading before scrolling, even when two answers have identical text.
- The shortcut now reads **Outline** in English or **大纲** in Chinese. The shorter Chinese label fits the shortcut card.
- When Codex omits the locale during tool discovery, the plugin checks the desktop language setting before falling back to macOS. It asks Codex to refresh the shortcut when this setting changes.
- Keep the current outline visible while another app is in front. Recheck the active window when Codex regains focus.
- Switch outlines when the next question reaches the middle of the reading area, including short final turns at the bottom of the conversation.
- Highlight the last heading above the same midpoint used for turn selection. Resume tracking after a slow scroll away from a clicked heading.
- Detect restored conversations automatically as the window, question and headings load.
- Recheck the active transcript when Codex replaces it and recognize headings that appear during streaming.
- Retry a failed panel handshake on activation and stop polling when the host closes the panel.

## 0.4.0

- Added English and Simplified Chinese for the outline, accessibility labels, permission prompts, errors, and MCP tool descriptions. The marketplace description includes both languages.
- The interface follows the language supplied by Codex, then the macOS preferred languages, then English. Questions and headings retain their original text.
- The panel responds to language changes from Codex without resetting the selected heading, scroll position, or expanded question.

## 0.3.0

First public release of Codex Outline for macOS.

- Browse nested headings for the current answer in a side panel. Select a different question to switch outlines.
- Click a heading to jump to that section. The highlight follows the answer as you scroll. Scrolling the outline independently keeps your place in the answer.
- Install, update, or remove the plugin through the Codex plugin marketplace. The prebuilt macOS binary supports both Apple silicon and Intel Macs.
