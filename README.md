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
- Updates itself (see below).

## Download

Get the latest version from the [Releases page](https://github.com/gab-25/endstep-desktop-client/releases/latest).

| System | Recommended file | Updates |
|--------|------------------|---------|
| Linux | `.AppImage` | automatic |
| Linux (Debian/Ubuntu, Fedora) | `.deb` / `.rpm` | manual: the app tells you when a new version is out |
| Windows | `-setup.exe` | automatic |
| macOS | `.dmg` (Apple Silicon and Intel) | automatic |

The app is not code-signed yet, so your system will warn you the first time:

- **macOS:** right-click the app in Applications, choose **Open**, then confirm.
- **Windows:** on the SmartScreen prompt, click **More info**, then **Run anyway**.

## Keyboard shortcuts

On Linux and Windows the window has no menu bar, so the shortcuts do the work:

| Shortcut | Action |
|----------|--------|
| F11 | Toggle full screen |
| F5 or Ctrl+R | Reload |
| Ctrl+1 / Ctrl+2 / Ctrl+3 | Play / Decks / Cubes |
| Ctrl+plus / Ctrl+minus / Ctrl+0 | Zoom in / out / reset |

On macOS the same actions are in the menu bar, with Cmd instead of Ctrl (full screen is Ctrl+Cmd+F).

## Known limitations

- Clicking a notification brings the window to the front and opens the related page only on Linux. On macOS and Windows the notification is shown, but clicking it does nothing.
- If Endstep changes how its site works, some integrations may need an app update.

## Development

On Linux the build dependencies live in a [distrobox](https://distrobox.it) container:

```bash
bash scripts/setup-distrobox.sh   # creates the endstep-dev container (Fedora) with Tauri's dependencies
distrobox enter endstep-dev
npm ci
npx tauri dev                     # run the app
npm test                          # JavaScript tests
cargo test --manifest-path src-tauri/Cargo.toml
npx tauri build                   # AppImage, .deb and .rpm in src-tauri/target/release/bundle/
```

The AppImage bundles GStreamer so Endstep's sounds play. Fedora keeps the GStreamer plugins in `/usr/lib64`, so point the bundler at them when building locally:

```bash
GSTREAMER_PLUGINS_DIR=/usr/lib64/gstreamer-1.0 GSTREAMER_HELPERS_DIR=/usr/libexec/gstreamer-1.0 \
  npx tauri build -c '{"bundle":{"createUpdaterArtifacts":false}}'
```

(`createUpdaterArtifacts` is turned off here because signing update packages needs the release key, which only CI has.)

Releases are built by GitHub Actions when a `v*` tag is pushed. They need the updater signing key in the `TAURI_SIGNING_PRIVATE_KEY` and `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` secrets, and its public key in `src-tauri/tauri.conf.json`.

## License

[GPL-3.0](LICENSE)
