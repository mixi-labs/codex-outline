# Changelog

## 0.3.0

- Install a prebuilt universal macOS executable from the `mixi-labs` Git marketplace on the `dist` branch.
- Update with a single marketplace refresh or uninstall with a single plugin removal command.
- Keep `outline-local` available for source builds and document migration in both languages.
- Validate the manifest, Intel and Apple Silicon slices, code signature, MCP tools, and panel before publishing a version tag's build. Developer ID signing and notarization are optional.

## 0.2.1

- The panel shows the current question above the outline. Long questions collapse to two lines and expand on click.
- Switching questions resets the outline even when two answers start with the same heading.
- The question area disappears when the desktop app exposes no question text.

## 0.2.0

- The local service listens for macOS accessibility notifications and scroll events in the conversation.
- The panel checks a cached revision every second while visible. Position checks and periodic scans catch jumps that produce no notification.
- The service releases its listeners after about four seconds without panel requests.

## 0.1.3

- The embedded panel lists nested headings for the current answer, highlights the reading position, and jumps to a selected heading.
- Scrolling the outline independently leaves the answer in place.
