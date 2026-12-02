<div align="center">

<img src="docs/icon.png" width="112" alt="Aria icon">

# Aria

**An Apple Music–style music player for Android and iOS, built with Flutter.**

[![CI](https://github.com/USER/Apple-Music-Clone/actions/workflows/ci.yml/badge.svg)](https://github.com/USER/Apple-Music-Clone/actions/workflows/ci.yml)
[![Flutter](https://img.shields.io/badge/Flutter-3.35-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.9-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![Platform](https://img.shields.io/badge/platform-Android%20%7C%20iOS-3DDC84?logo=flutter&logoColor=white)](#)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Streams the full catalogue through YouTube Music's InnerTube API, with JioSaavn
for track matching and Billboard/Spotify for charts. No API keys, no accounts.

<sub>Personal project — not affiliated with or endorsed by Apple.</sub>

</div>

<p align="center">
  <img src="docs/screens/home.png" width="24%" alt="Home">
  <img src="docs/screens/now-playing.png" width="24%" alt="Now Playing">
  <img src="docs/screens/album.png" width="24%" alt="Album">
  <img src="docs/screens/search.png" width="24%" alt="Search">
</p>

## Features

| | |
|---|---|
| **Home** | For You, Top Charts, Made For You and Stations, refreshed on a TTL and on app resume |
| **Radio** | Pink gradient station cards that seed a continuous mix |
| **Charts** | Billboard + Spotify per market, with artwork that follows the current #1 |
| **Now Playing** | Full-screen player; swipe left → next, right → previous, down → minimise |
| **Lyrics** | Offline Traditional ⇄ Simplified hanzi conversion with auto-detection |
| **Library** | Saved songs, albums, playlists and Spotify playlist import |
| **Made For You** | Mixes rebuilt from your listening history on every load and track change |
| **Localised** | Indonesian and English, with per-market catalogue ranking |

<details>
<summary>More screenshots</summary>

<p align="center">
  <img src="docs/screens/artist.png" width="32%" alt="Artist">
  <img src="docs/screens/library.png" width="32%" alt="Library">
  <img src="docs/screens/playlist.png" width="32%" alt="Playlist">
</p>
<p align="center">
  <img src="docs/screens/new.png" width="32%" alt="New">
  <img src="docs/screens/control-center.png" width="32%" alt="Control Center">
  <img src="docs/screens/account-settings.png" width="32%" alt="Account Settings">
</p>

</details>

## Requirements

- Flutter 3.35+ (Dart 3.9)
- Android: Android SDK 36, Java 17
- iOS: macOS with Xcode, CocoaPods, and an iOS 13+ deployment target
- No API keys required

## Run

```bash
flutter pub get
flutter run
```

## Build & test

```bash
dart format lib test
flutter analyze lib test
flutter test
flutter build apk --release
```

The APK lands in `build/app/outputs/flutter-apk/app-release.apk`. On Windows the
same steps run from `build_apk.bat`.

### iOS (on macOS)

```bash
flutter pub get
cd ios && pod install && cd ..
flutter build ios --no-codesign
```

Open `ios/Runner.xcworkspace` in Xcode to choose a signing team, run on a
simulator, or archive for a device. `Info.plist` already declares the audio
background mode, and the Podfile targets iOS 13.0. Local files imported through
the file picker are copied into app-support storage so they survive the picker's
temporary access.

### iOS without a Mac (GitHub Actions)

`.github/workflows/ios.yml` builds an **unsigned** IPA on a macOS runner, so the
whole thing works from Windows:

1. Push the repo to GitHub (public or private).
2. Run **Actions → iOS IPA → Run workflow**, or push a `v*` tag.
3. Open the finished run and download `aria-ipa-<run number>` from
   **Artifacts**; the zip contains `aria-unsigned.ipa`.

Unsigned IPAs cannot be installed by double-clicking. They are re-signed on the
device or by a sideloading tool (AltStore, SideStore, Sideloadly) with your own
Apple ID, which is free for a personal 7-day certificate. Because the app is
personal and not going to the App Store, that is all that is needed.

To produce a signed IPA in CI instead, add your signing certificate and
provisioning profile as repository secrets and switch the build step to an
`exportOptions.plist` archive with `--export-method development` or
`ad-hoc`. Keep those secrets out of the repo.

## Architecture

```
lib/
  models/     Song, Artist, Collection, Lyrics, HomeFeed
  services/   InnerTube + JioSaavn clients, player, library store, settings, hanzi tables
  ui/         Screens, shelves, player widgets, Apple-style theme
test/         480 unit and widget tests
design/       Figma exports the UI was built from
```

State is plain `ChangeNotifier` + `provider`; audio is `just_audio` with
`audio_service` driving the notification, media session and Android Auto browse
tree from Dart. Network layers cache aggressively
(10 min for charts, 5 min for resolved rows and genre browse, 6 h for lyrics) so
scrolling stays cheap.

## Credits

Hanzi tables generated from [OpenCC](https://github.com/BYVoid/OpenCC)
(Apache-2.0). Catalogue data via YouTube Music and JioSaavn; charts via Billboard
and Spotify. Not affiliated with any of them.
