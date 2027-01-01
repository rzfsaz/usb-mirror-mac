# Changelog

## 1.3.0

- Redesigned the controls in an iPhone style with Liquid Glass (translucent fallback before macOS 26).
- The controls are split into Mirror and Settings pages, with round action buttons and spring animations that respect Reduce Motion.
- Neutral graphite dark theme and silver light theme, with monochrome setting icons.
- Optional Mac microphone narration, merged with the iPhone audio into one track.
- High or compact recording quality, 3-second countdown, low-disk protection, and Show in Finder.
- Audio level meters, menu bar icon, frameless mirror window, and remembered window position.
- Checks GitHub once per launch and shows when a newer version is available.
- Recording continues in a new file when the iPhone rotates.
- New app icon in the standard macOS shape.
- Clearer empty state when no iPhone is connected, and an easier-to-scan guide.
- Added video recording (iPhone picture and audio) to Movies/USB Mirror, with a timer and ⌘E; the file is finalized before stopping or quitting.
- The app is now presented for streams, tutorials, and recordings, not only OBS.
- Added screenshots to Pictures/USB Mirror, keep-on-top, and optional automatic start.
- The Mac and display stay awake while mirroring.
- Added keyboard shortcuts: ⌘S screenshot, ⌘T keep on top, ⌘M audio, ⌘R rotate.
- The last volume and the auto-rotation setting are remembered.
- The release script now always runs the tests and rebuilds the app before packaging.
- The release script now produces the PKG, ZIP, and SHA256 checksums in one step.
- Updated the source layout in the README.

## 1.2.1

- Added a localized Report a bug link in the app that opens @noutq on Telegram.
- Updated the README and GitHub issue chooser to route bug reports to Telegram.
- Feature requests remain available through GitHub Issues.

## 1.2.0

- Added an Apple Silicon PKG installer targeting Applications (macOS 14+).

- Added Bahasa Indonesia, English, Japanese, and Simplified Chinese, including controls, connection messages, orientation labels, and the OBS guide.
- Added System, Light, and Dark themes with saved preferences.
- Language and appearance changes apply without restarting capture.
- Added a custom application icon and theme-specific in-app logos.
- Localized macOS permission descriptions for all four supported languages.
- Included a downloadable Apple Silicon app build in GitHub Releases.

## 1.1

- Added automatic portrait/landscape window sizing, manual 90° rotation, and reset.
- Redesigned native controls with a compact layout and an on-demand OBS guide.
- Added geometry checks for aspect ratio preservation and desktop bounds.

## 1.0

- Initial USB iPhone mirroring and audio playback with a clean capture window for OBS.
- Automatic device discovery, first-frame status, and muted audio on startup.
