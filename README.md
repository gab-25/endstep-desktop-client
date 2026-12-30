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
- A top bar with the site's sections (Play, Decks, History and the rest), the online counter and the account menu. Sections that are not built yet show a placeholder.
- Play: "Find a match" with the public queue (pinned formats, a deck per format, stakes, length and rating range), "Open a table" for every game the site offers, "Play vs bot", invite codes, and the live "What's happening now" panel (tables, queue, live games, yours).
- The table lobby: seats, options for the host (game, format, match length, players, clock, spectators, rewind, who can find the table), bots, the invite link, deck choice with its legality, table talk, and "Begin". A match found by the queue, or started at a table, opens the game from any screen.
- The deck builder: your decks and folders (move, reorder, rename, duplicate, set format, change cover, delete with Undo), and the editor with stacks, gallery and list views, card search, printings, live legality, companion and commanders, and import and export (a pasted list or a link from Moxfield, Archidekt, MTGGoldfish and other sites; plain text, MTGA and MTGO exports). Edits save on their own, like on the site.
- Full games (1v1 and multiplayer layouts, every decision type, animations and sounds), the replay player, and spectating. To open a `.esreplay` file use History, or "Open a replay…" in the account menu.

Run it from the repository root, directly on the host (the Godot binary is self-contained):

```bash
bash scripts/get-godot.sh   # once: downloads the pinned Godot binary into tools/ and GUT into godot/addons/gut
bash scripts/build-rust.sh  # builds the Rust core (rust/) into godot/bin/; again after every change in rust/
bash scripts/godot.sh       # starts the client
```

The client logic lives in a Rust core in `rust/`: `endstep-core` is plain Rust, tested with `cargo test` (about 230 tests, a couple of seconds); `endstep-gd` exposes it to Godot through [godot-rust](https://godot-rust.github.io) (gdext, built against the Godot 4.7 API, which loads on 4.8). In Rust: models, protocol (messages, patches, game deltas, replays, formats), REST and WebSocket networking (reqwest and tokio-tungstenite with rustls, cookie jar, cell routing), the deck text reader and writer, legality, card search, and the rules of the services. The screens, the game table and its animations stay in GDScript, and so does the glue of the services that wire Godot objects together (sessions, queues, timers, signals): some `src/` files are thin GDScript facades over a `…Core` Rust class, because gdext cannot declare `null` or `{}` default arguments or non-integer constants. Building it needs Rust 1.94 or later; `scripts/cargo.sh` runs cargo on that workspace with the crate cache in `tools/cargo-home/`.

`scripts/godot.sh` keeps Godot's user data (session, card image cache, logs, screenshots) inside `tools/xdg/`, which is git-ignored, instead of `~/.local`. Logs are in `tools/xdg/data/godot/app_userdata/Endstep/logs/`.

Run the tests:

```bash
bash scripts/test-all.sh    # everything: Rust build, cargo test, clippy, Godot import, GUT
bash scripts/cargo.sh test -p endstep-core                  # Rust core only
bash scripts/godot.sh --headless --audio-driver Dummy -s addons/gut/gut_cmdln.gd -gexit
# one GUT file: add -gselect=test_match_service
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

Development tools in `godot/tools/` (run with `bash scripts/godot.sh -s tools/<name>.gd`):

- `smoke_go_nogo.gd`: guest end-to-end check against the live server (one action in a game against the bot).
- `smoke_lobby.gd`: guest check of the lobby, tables and decks against the live server, through the client's own services: deck and folder changes (printing, cover, legality, delete with Undo), a private table with options, visibility, a bot and table talk, then a game that is conceded. It never joins the public queue, and it closes everything it opens. Add `-- --import-link` to also try one deck import from a link. Run it headless: `bash scripts/godot.sh --headless --audio-driver Dummy -s tools/smoke_lobby.gd`.
- `play_bot_game.gd`: the guest plays scripted games against the bot and downloads anonymized replays.
- Screenshot tools that need a display: `screen_snapshot.gd` (any screen of the client with fake data and no network: `-- --screen=<id> [--size=1280x720]`, the ids are listed at the top of the file), `decision_snapshot.gd`, `game_screen_snapshot.gd`, `replay_screen_snapshot.gd`.

Live tools only use guest accounts they create themselves and private tables, with the bot.

## License

[GPL-3.0](LICENSE)
