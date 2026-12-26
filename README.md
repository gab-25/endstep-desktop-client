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

Releases are built by GitHub Actions when a `v*` tag is pushed: the workflow creates a draft release with the AppImage, to be published by hand.

## License

[GPL-3.0](LICENSE)
