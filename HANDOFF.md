# Aria — Upgrade Handoff

State of the "Amati, Tiru, Modifikasi" upgrade (reference: SimpMusic, Kotlin/Compose),
executed against the Flutter app `Aria`. Design language stays **Apple Music (Cupertino)**.

Last verified: analyze clean, `flutter test` **170/170 passing**.

## Portable SSD setup

This project lives on a portable SSD (`E:`). Everything needed to build is on that
drive, and the user-level caches have been redirected there so the SSD works on any
machine without re-downloading:

| Variable | Value |
|---|---|
| `PUB_CACHE` | `E:\code\dev\pub-cache` |
| `GRADLE_USER_HOME` | `E:\code\dev\gradle-home` |
| `ANDROID_HOME` (and `ANDROID_SDK_ROOT`) | `E:\code\dev\tooling\android-sdk` |
| `ANDROID_USER_HOME` | `E:\code\dev\android-home` |
| `JAVA_HOME` | `E:\code\dev\tooling\jdk\jdk-17.0.21+9` |

Set them once per machine with `setx`, then reopen the terminal:

```powershell
setx PUB_CACHE "E:\code\dev\pub-cache"
setx GRADLE_USER_HOME "E:\code\dev\gradle-home"
setx ANDROID_HOME "E:\code\dev\tooling\android-sdk"
setx ANDROID_SDK_ROOT "E:\code\dev\tooling\android-sdk"
setx ANDROID_USER_HOME "E:\code\dev\android-home"
setx JAVA_HOME "E:\code\dev\tooling\jdk\jdk-17.0.21+9"
```

`android/local.properties` is gitignored and must exist, with forward slashes:

```properties
sdk.dir=E:/code/dev/tooling/android-sdk
flutter.sdk=E:/code/dev/tools/flutter
```

Keep the drive letter as `E:` — moving it to another letter breaks the persisted
paths and requires re-running the `setx` block.

## Verification commands

```powershell
$flutter = 'E:\code\dev\tools\flutter\bin\flutter.bat'
& $flutter analyze --no-pub lib test
& $flutter test --no-pub
```

`flutter pub get` prints a benign Windows symlink warning and may exit 1; dependencies
still resolve. Use `curl.exe` (not `curl`, which is aliased to `Invoke-WebRequest`).

## Pillar status

| # | Pillar | Status |
|---|--------|--------|
| 1 | Synced (karaoke) lyrics | ✅ done |
| 2 | Sleep timer + crossfade + playback speed | ✅ done |
| 3 | Listening stats / "Aria Wrapped" | ✅ done |
| 4 | Offline caching / downloads | ⬜ next |
| 5 | 10-band equalizer | ⬜ needs native plugin |
| 6 | Home-screen widgets + Android Auto | ⬜ native work, highest risk |

## Pillar 1 — Synced lyrics

- `lib/services/lrc.dart` — LRC parser (timestamps, repeated stamps, metadata tags, offset).
- `lib/services/lyrics_resolver.dart` — LRCLIB first, then plain-text fallback; 6 h cache, 200 entries.
- `lib/models/lyrics.dart` — synced + plain-text model.
- `lib/ui/screens/lyrics_screen.dart` — auto-scrolling karaoke view, tap-to-seek,
  offset nudge (`AppSettings.lyricsOffset`), share-as-image via `share_plus`
  (an `OverlayEntry` is mounted only during capture, then removed in `finally`).
- Tests: `test/lrc_test.dart`, `test/lyrics_screen_test.dart` (resolver injected, no network).

## Pillar 2 — Sleep timer, crossfade, speed

- `lib/services/playback_clock.dart` — pure helpers: `crossfadeGain`, `countdownLabel`,
  `speedLabel`, `sleepPresets`, `speedPresets`.
- `lib/services/player_controller.dart` — `setSpeed`, `setCrossfade`, `startSleepTimer`,
  `sleepAfterTrack`, `cancelSleepTimer`; gain applied through `_applyGain()` with a
  0.004 delta guard to avoid notification storms.
- Settings: `AppSettings.playbackSpeed` (`aria.playbackSpeed`),
  `AppSettings.crossfadeSeconds` (`aria.crossfade`).
- `lib/ui/widgets/playback_options.dart` — Speed / Sleep Timer / Crossfade sheet.
- `lib/ui/screens/now_playing.dart` — live speed and sleep badges replace the dead AirPlay action.
- `lib/ui/root_shell.dart` — "Playback" row in the settings sheet.
- `PlayerController` is now owned by `_AriaAppState` in `lib/main.dart`.
- Tests: `test/playback_clock_test.dart`, `test/playback_options_test.dart`,
  `test/player_extras_test.dart`, `test/playback_settings_test.dart`.

## Pillar 3 — Listening stats

- `lib/services/listen_stats.dart` — `ListenStats extends ChangeNotifier`, no audio imports.
  - `recordTick(song, position, playing:)` integrates position deltas
    (a new song only records `_lastPosition`; `!playing`, `delta <= 0`, `delta > 2 s` are ignored).
  - One play credited per song-session once `_sessionMs >= 20 s`.
  - Rankings `topArtists/topAlbums/topSongs`, `recentDays(7)`, `busiestDay`,
    `currentStreak`, `daysListened`, `totalListened`.
  - Persistence: single JSON under `aria.stats.v1`, debounced 5 s, flushed on dispose/detach.
  - Text helpers `listeningLabel(Duration)`, `countLabel(int)`.
- `lib/ui/screens/listening_screen.dart` — `ListeningScreen` (summary card, week chart,
  top artists/albums/songs, destructive "Clear Listening History" via `showAriaDialog<bool>`)
  plus `ListeningSummaryRow` used by the Library.
- `lib/main.dart` — `ListenStats` created, `load()` → `attach(player:, current:, position:, playing:)`,
  disposed, exposed as `ChangeNotifierProvider<ListenStats>.value`.
- `lib/ui/screens/library_screen.dart` — `ListeningSummaryRow` under "Recently Played".
- Tests: `test/listen_stats_test.dart` (17), `test/listening_screen_test.dart` (4).
  Note: `test/spotify_import_screen_test.dart` now provides `ListenStats` because
  `LibraryScreen` mounts the summary row.

### Design rule worth keeping

`ListenStats.attach()` takes a `Listenable` plus three closures instead of a
`PlayerController`. That keeps the store dependency-free and makes `recordTick`
directly unit-testable. Reuse this pattern for Pillar 4.

## Pillar 4 — Offline caching (next)

Suggested shape:

1. Build on `ConcatenatingAudioSource` / `YtAudioSource`: when a stream URL is
   resolved, optionally download to `path_provider`'s application-support dir and
   play from disk on subsequent loads.
2. A `DownloadStore extends ChangeNotifier` following the `ListenStats` pattern
   (pure, injectable, JSON index, debounced save).
3. UI: a download button beside `TrackRow`, plus a "Downloads" row in Library and a
   download-manager footer with progress + cancel.
4. Respect `targetSdk 36` scoped storage — write only to app-private directories.

## Pillar 5 — Equalizer

Needs a native Android plugin (`android.media.audiofx.Equalizer` is not exposed by
`just_audio`). Plan for an Android-only guard and a Cupertino-styled 10-band sheet
that degrades to "Unavailable on this device" elsewhere.

## Pillar 6 — Widgets + Android Auto

`AppWidgetProvider` for the home-screen widget and a `MediaBrowserService`
(`MediaSessionCompat`/`Media3`) for Android Auto. All Kotlin/Swift — no Dart-only path.

## Test-writing gotchas hit during this work

- `find.byType` must match the **exact generic**: `showAriaDialog<bool>` produces
  `AriaDialog<bool>`, not `AriaDialog<void>`.
- Set a tall portrait view (`tester.view.physicalSize = Size(1080, 2400)`,
  `devicePixelRatio = 3.0`) or `CupertinoSliverNavigationBar` drops its large title.
- Offscreen-but-mounted widgets duplicate text and break `find.text(...) findsOneWidget`.
- A real `AudioPlayer` outside a widget needs `TestWidgetsFlutterBinding.ensureInitialized()`.
- Never `pumpAndSettle()` a screen with `Timer.periodic`.
- Inject `MockClient` for `YtMusicApi`; real HTTP returns 400 under the test binding.
- Ticks in `ListenStats` tests must be ≤ 2 s apart, and the first tick of a song only
  establishes the baseline position.
