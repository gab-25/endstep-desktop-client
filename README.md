# Endstep Desktop

A native desktop app for [Endstep](https://endstep.cc), to use instead of installing the PWA from your browser.

> **Unofficial client, not affiliated with Endstep.** Endstep and its logo belong to their owners. This app only opens endstep.cc in its own window and adds desktop integration around it.

## What it does

- Opens endstep.cc in a dedicated window that remembers its size and position.
- Keeps you signed in between launches (email or Discord sign-in).
- Runs as a single instance: launching it again brings the existing window to the front.
- Opens links to other sites in your default browser.
- Shows Endstep's notifications as system notifications.
- Saves downloads (replays, CSV exports) to your Downloads folder.
- Shows a "Can't reach Endstep" page when you're offline, and retries automatically when your connection comes back.

## Download

For now the app is released for **Linux only**, as an AppImage. Get `Endstep_<version>_amd64.AppImage` from the [Releases page](https://github.com/gab-25/endstep-desktop-client/releases/latest), make it executable and run it:

```bash
chmod +x Endstep_*_amd64.AppImage
./Endstep_*_amd64.AppImage
```

The app doesn't update itself: to get a new version, download the new AppImage from the Releases page and replace the old one.

## Keyboard shortcuts

The window has no menu bar, so the shortcuts do the work:

| Shortcut | Action |
|----------|--------|
| F11 | Toggle full screen |
| F5 or Ctrl+R | Reload |
| Ctrl+1 / Ctrl+2 / Ctrl+3 | Play / Decks / Cubes |
| Ctrl+plus / Ctrl+minus / Ctrl+0 | Zoom in / out / reset |

## Known limitations

- If Endstep changes how its site works, some integrations may need an app update.

## Development

On Linux the build dependencies live in a [distrobox](https://distrobox.it) container:

```bash
bash scripts/setup-distrobox.sh   # creates the endstep-dev container (Fedora) with Tauri's dependencies
distrobox enter endstep-dev
npm ci                            # once: installs the Tauri CLI pinned in package.json
npm run tauri dev                 # run the app
npm test                          # JavaScript tests
cargo test --manifest-path src-tauri/Cargo.toml
npm run tauri build               # AppImage in src-tauri/target/release/bundle/appimage/
```

The AppImage bundles GStreamer so Endstep's sounds play. Fedora keeps the GStreamer plugins in `/usr/lib64`, so point the bundler at them when building locally:

```bash
GSTREAMER_PLUGINS_DIR=/usr/lib64/gstreamer-1.0 GSTREAMER_HELPERS_DIR=/usr/libexec/gstreamer-1.0 \
  npm run tauri build
```

Releases are built by GitHub Actions when a `v*` tag is pushed: the workflow builds the AppImage and publishes the release.

## Native client (Godot, in development)

The `godot/` folder holds a native rewrite of the client in [Godot](https://godotengine.org) 4.8, with a game table inspired by MTG Arena. It talks to Endstep's REST and WebSocket APIs directly, without a webview. It is not released yet.

What works today:

- Sign-in with email/username and password, or as a guest. Discord-only accounts need to set a password on endstep.cc first.
- A provisional home: pick one of your decks and start a private practice game against the bot, or open a `.esreplay` file.
- Full games against the bot (1v1 and multiplayer layouts, every decision type, animations and sounds), the replay player, and spectating.

Run it from the repository root, directly on the host (the Godot binary is self-contained):

```bash
bash scripts/get-godot.sh   # once: downloads the pinned Godot binary into tools/ and GUT into godot/addons/gut
bash scripts/godot.sh       # starts the client
```

`scripts/godot.sh` keeps Godot's user data (session, card image cache, logs, screenshots) inside `tools/xdg/`, which is git-ignored, instead of `~/.local`. Logs are in `tools/xdg/data/godot/app_userdata/Endstep/logs/`.

Run the tests (GUT) headless:

```bash
bash scripts/godot.sh --headless --audio-driver Dummy -s addons/gut/gut_cmdln.gd -gexit
# one file: add -gselect=test_match_service
```

In game, besides the mouse:

| Key | Action |
|-----|--------|
| Space | Pass priority (NEXT) |
| 1–9 | Pick the numbered option of the current decision |
| E / B / R | Auto-pass until end of turn / before my turn / an opponent acts or end step |
| F3 / F4 / F6 | Yield to the stack / until end of turn / always |
| Ctrl+Shift | Toggle HOLD (keep priority after playing a card) |
| L | Open or close the full phase ladder (click a step to set a stop: orange = your turn, blue = opponent's turn) |
| Ctrl+Z | Undo, when the server allows it |

Development tools in `godot/tools/` (run with `bash scripts/godot.sh -s tools/<name>.gd`): `smoke_go_nogo.gd` (guest end-to-end check against the live server), `play_bot_game.gd` (guest plays scripted games vs the bot and downloads anonymized replays), and screenshot tools (`decision_snapshot.gd`, `game_screen_snapshot.gd`, `replay_screen_snapshot.gd`) that need a display. Live tools only use guest accounts and private tables against the bot.

## License

[GPL-3.0](LICENSE)
