# Meina for Omarchy

A hotkey overlay for [Omarchy](https://omarchy.org) that shows your [Meina](https://github.com/nmorton13/meina) work log: current status, open todos grouped by project, and each project's notes. Check off a todo without leaving what you're doing.

![Meina overlay showing todos grouped by project](docs/screenshot-todos.png)

Press → on a project to widen the card and read its notes:

![Meina overlay with the notes pane open](docs/screenshot-notes.png)

<sub>Screenshots use demo data.</sub>

- **Native look.** Built on the Omarchy shell's own UI kit and theme tokens, so it restyles with `omarchy theme set` like the clipboard and emoji pickers.
- **Keyboard and mouse.** One shared cursor: hover a row or arrow to it, then act.
- **Todos by project.** Collapsible project groups, with a count per project.
- **Notes on demand.** Press → and the card widens to show the selected project's notes.
- **Careful writes.** Closing a todo always asks first, and the result is checked against a fresh read from Meina before it is shown as done.

## Requirements

- Omarchy with the Quickshell-based `omarchy-shell` (plugin schema v1).
- A [Meina](https://github.com/nmorton13/meina) workspace.
- `curl` and `jq` (both come with Omarchy).

## Install

### 1. Install the plugin

Copy the runtime files into your plugins folder (Omarchy rejects symlinks there):

```sh
dest=~/.config/omarchy/plugins/nmorton.meina
mkdir -p "$dest"
cp manifest.json Meina.qml MeinaAdapter.js NoteFormat.js meina-overlay.sh "$dest"/
omarchy plugin validate "$dest"
omarchy plugin enable nmorton.meina
```

The overlay stays loaded between uses, so after updating the files run `omarchy restart shell` to pick up the new version.

### 2. Connect it to Meina

In the Meina dashboard, click **Agents** → **Add agent**, name it something like `omarchy-overlay`, and copy the setup link. Then save it:

```sh
~/.config/omarchy/plugins/nmorton.meina/meina-overlay.sh setup 'https://meina.frankagent.dev/a/...'
```

This redeems the link (it works once and expires after an hour) and saves the workspace and token to `~/.config/meina/overlay.json`, readable only by you. The token is never printed. To reconnect, revoke the old agent in the dashboard, delete that file, and run `setup` again with a new link.

### 3. Add a hotkey

Add a binding to `~/.config/hypr/bindings.lua`. Pick a free key; `SUPER + CTRL + F` is taken by Omarchy's "Tiled full screen", for example.

```lua
o.bind("SUPER + CTRL + SHIFT + M", "Meina overlay", "omarchy-shell shell toggle nmorton.meina")
```

Run `hyprctl reload`. You can also toggle it from a terminal with `omarchy-shell shell toggle nmorton.meina`.

### Upgrading from Frank for Omarchy

This plugin used to be **Frank for Omarchy** (`nmorton.frank`) and needed Frank's `frank-cloud-post.sh` helper. Meina retired that helper, so:

1. Disable the old plugin and remove its folder, `~/.config/omarchy/plugins/nmorton.frank`.
2. Install this one and connect it as above.
3. Point your hotkey at `nmorton.meina`.

`~/.config/frank/frankrc` is no longer used. If nothing else needs it, delete it and revoke its agent in the Meina dashboard.

## Using it

| Key | Action |
|-----|--------|
| ↑/↓, `k`/`j`, Shift-Tab/Tab | Move the cursor |
| PgUp/PgDn, Home/End | Jump six rows, or to the first/last row |
| Enter/Space, or click | Fold a project heading, or close the todo (after confirmation) |
| → / `l`, or **notes ›** on a heading | Show that project's notes |
| ← / `h` | Hide the notes |
| Shift+↑/↓, `K`/`J` | Scroll the notes (the mouse wheel works too) |
| `z` | Fold or unfold the project under the cursor |
| `r` / F5, or **Refresh** | Reload from Meina |
| Esc, **Dismiss**, or click outside | Hide the notes if open, otherwise dismiss |

While the notes are open they follow the project under the cursor. Notes are read-only in the overlay. They are lightly formatted: Markdown headings, bullet and numbered lists, **bold**, *italic* and `code`, and one-line notes written as `GOAL: … TEST: …` sections are split into labelled paragraphs. Note text is always escaped first, so a note can never inject links or images.

## How it talks to Meina

Meina stays the source of truth: the overlay keeps no local copy of your data. Everything goes through the bundled `meina-overlay.sh`, run directly (never through a shell), which calls [Meina's HTTP API](https://github.com/nmorton13/meina/blob/main/docs/cloud-api.md) with the saved agent token:

| Command | API call | When |
|---------|----------|------|
| `check` | none | Before the first read, and on **Refresh** after a failure |
| `status-view`, `open` | `GET …/status`, `GET …/open` | Opening the overlay and refreshing |
| `notes [--project <name>]` | `GET …/entries?type=note&limit=50` | Opening notes for a project (cached until dismissed) |
| `close <id>` | `PATCH …/entries/<id>/close` | Only after you confirm closing a todo |

- **HTTPS only.** The client refuses any server that isn't `https://` (plain `http://` is allowed only for `localhost`, for local development), and `check` refuses a credential file that other users can read. The token is passed to `curl` on stdin, never on the command line.
- **Validated responses.** Every response is checked against the expected shape before anything is shown, and only displayed fields are kept. Raw errors and credentials never reach the UI.
- **Honest close results.** A close shows as confirmed only when Meina returns the matching closed entry *and* a fresh list no longer contains it. Otherwise it reports "outcome unknown" and points you to Meina's dashboard. Writes are never retried automatically.
- **Timeouts.** Each call has a deadline, and stuck processes are terminated.
- **Truncation.** Meina may return a partial list. The overlay says so, and never treats a missing row as proof that a todo is closed.

Things to know:

- Closing a todo is recorded in Meina under the overlay's **agent credential**, not as a browser action by you.
- The overlay limits what the UI can do, not what the credential can do. Like any Omarchy plugin, it runs unsandboxed as your user inside the shell.

## Development

```sh
omarchy plugin validate "$PWD"
/usr/lib/qt6/bin/qmlformat -i Meina.qml
/usr/lib/qt6/bin/qmllint Meina.qml
QML_XHR_ALLOW_FILE_READ=1 QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input tests/
tests/meina-overlay.test.sh
```

- `qmltestrunner` needs `-input tests/`: a bare `tests/` argument is treated as a test-function filter.
- `QML_XHR_ALLOW_FILE_READ=1` lets the source-inspection tests read this repository's files.
- The tests use synthetic responses only and never touch your credential or Meina. Quickshell's `Process` can't be loaded outside the shell, so the overlay's process wiring is checked by inspecting the source, and the adapter's logic is tested directly.
- `tests/meina-overlay.test.sh` runs the client against a stub `curl`: URLs, HTTPS-only, token kept off the command line, id validation, and `setup`.
- `qmllint` warns that `qs.*` modules and `PanelWindow` can't be resolved outside the shell; that's expected.
- CI runs both on every push and pull request.

## License

[MIT](LICENSE)
