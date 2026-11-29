# Aria — Upgrade Handoff

State of the "Amati, Tiru, Modifikasi" upgrade (reference: SimpMusic, Kotlin/Compose),
executed against the Flutter app `Aria`. Design language stays **Apple Music (Cupertino)**.

Last verified: analyze clean, `flutter test` **474/474 passing**, release APK builds.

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
| 1 | Synced (karaoke) lyrics + romanization, translation, share card | ✅ done |
| 2 | Sleep timer + crossfade + playback speed | ✅ done |
| 3 | Listening stats / "Aria Wrapped" | ✅ done |
| 4 | Offline caching / downloads | ✅ done (Batch 1) |
| 5 | Equalizer | ✅ done (Batch 5) |
| 6 | Native — home-screen widget + Android Auto | ✅ done (Batch 6, Cast deferred) |
| 7 | Rich artist page (SimpMusic parity) | ✅ done |
| 8 | Four UX revisions — search history, back handling, mix ordering, screen-off audio | ✅ done |
| 9 | Playback regression — blocking radio call in `playMix` | ✅ done |
| 10 | Seed-loop, stuck completion and swipe-dismiss fixes | ✅ done |
| 11 | Native platform-level playback fixes | ✅ done |
| 12 | Retry after failed native source load | ✅ done |
| 13 | Native playback never depends on a device equalizer | ✅ done |
| 14 | Three-song mix loop caused by blocking `AudioPlayer.play()` | ✅ done |

Video playback + subtitles (Batch 4) is an extra pillar that came out of the
discovery half of Batch 3; see its own section below.

## Roadmap batch

Parity work is tracked in batches; each one lands as its own commit with tests.
Batches 1–6 are complete, plus Pillars 7 and 8. Remaining work is polish plus the
deferred Cast pillar.

| Batch | Scope | Status |
|---|---|---|
| 1 | Downloads & offline playback | ✅ done |
| 2 | Lyrics++ — romanization, translation, blur focus, share card | ✅ done |
| 3 | Library & discovery — 3A reorder/sort-filter, 3B device imports, 3C moods/genres/podcasts, 3D scrobbling | ✅ done |
| 4 | Video — muxed video playback + subtitles | ✅ done |
| 5 | Equalizer — device-driven bands, presets, fader sheet | ✅ done |
| 6 | Native — home-screen widget → Android Auto → Cast | ✅ done (Cast deferred) |

Batch 3 was re-scoped partway through: it was originally going to be
"SponsorBlock, Return YouTube Dislike, comments", but the app ships **without
ads**, and dislike counts and comments were ruled out explicitly. The batch was
replaced with work the app actually needs — library power tools, local imports,
moods/genres/podcasts, and scrobbling. Do not reintroduce SponsorBlock, RYD or
comments. The original "Library power tools" and "Discovery" rows are absorbed
into 3A–3C; the video half of discovery became Batch 4.

Note: word-by-word karaoke is **already** in Pillar 1 (enhanced LRC parsing plus
per-word fill), so Batch 2 covered the remaining lyrics work instead of redoing it.

## Pillar 1 — Synced lyrics (Batch 2 additions included)

- `lib/services/lrc.dart` — LRC parser (timestamps, repeated stamps, metadata tags, offset).
- `lib/services/lyrics_resolver.dart` — LRCLIB first, then plain-text fallback; 6 h cache, 200 entries.
- `lib/models/lyrics.dart` — synced + plain-text model.
- `lib/services/lyrics_extras.dart` — `LyricsExtras` (per-line `romanizedAt`/`translatedAt`)
  and `LyricsTranslator`. Talks to the **keyless** Google `translate_a/single` endpoint
  (`client=gtx&dj=1&tl=…&dt=t&dt=rm`), 12 lines per request, separated by `｜` (U+FF5C)
  so the answers line up. If the returned line count does not match, the batch halves
  recursively down to one line rather than mis-pairing words. `src_translit` arrives
  inside `sentences` as a trailing entry, and `trans` splits at sentence punctuation,
  so all `trans` strings are concatenated before the separator is split on.
- `lib/services/lyrics_share.dart` — `LyricsShareSelection`, the pure pick model.
  Selection is a **contiguous range** (`first`/`last`), so gaps are unrepresentable;
  `maxLines = 3`. Tapping the only picked line clears it, tapping an end shrinks from
  that end, tapping strictly inside restarts at one line, tapping adjacent extends
  unless full (then `onLimitReached` fires), anything else restarts.
- `lib/ui/widgets/share_lyrics_sheet.dart` — `showShareLyrics` + `ShareLyricsSheet`
  (picker ↔ preview, two steps in one sheet) and `ShareLyricsCard`.
  The card is a fixed 340 dp because it is photographed; the preview scales it with
  `FittedBox` instead of cropping. Its colour comes from `ArtworkPalette.of(...)` and
  its ink is chosen by `computeLuminance() > 0.5`, so a pale cover never prints white
  on white. Capture mounts the card in an `OverlayEntry` off-screen and removes it in
  `finally`.
- `lib/ui/screens/lyrics_screen.dart` — auto-scrolling karaoke view, tap-to-seek,
  offset nudge (`AppSettings.lyricsOffset`), sub-line rendering (romanisation at
  white α0.62, translation at α0.78, 14 sp under a 21 sp body), `_LyricFocus`
  (blur + alpha by distance, alpha applied **outside** the blur, unbounded
  `TileMode.decal`), and share via the picker.
- Settings: `AppSettings.lyricsTranslation` (`aria.lyricsTranslation`, `'off'` by
  default), `AppSettings.lyricsRomanization` (`aria.lyricsRomanization`), plus
  `wantsLyricsExtras` and `lyricsExtrasLabel`. The "Lyrics" row in the settings
  sheet (`root_shell.dart`) opens `_showLyricsOptions`.
- Tests: `test/lrc_test.dart`, `test/lyrics_screen_test.dart`, `test/lyrics_extras_test.dart`
  (10), `test/lyrics_share_test.dart` (11), `test/share_lyrics_sheet_test.dart` (6),
  `test/playback_settings_test.dart`.

### Lyric-specific gotchas

- `http.Response(String, 200)` encodes as **latin1**, so `utf8.decode(res.bodyBytes)`
  throws and the translator silently returns empty. Build fixtures with
  `http.Response.bytes(utf8.encode(json), 200)`.
- The gtx endpoint needs `tl` even when only romanising; English stands in and its
  translation is discarded.
- Timed lines keep their blank spacer rows while `Lyrics.lines` drops them, so the
  share picker must be fed `_timedDisplayLines(...)` — otherwise the preselected
  index points at the wrong line once a song has an instrumental break.
- `languageName('id')` returns `'Bahasa Indonesia'`, not `'Indonesian'`.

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
directly unit-testable. `DownloadStore` follows the same shape.

## Pillar 4 — Offline caching (done, Batch 1)

- `lib/services/download_store.dart` — `ChangeNotifier` index of finished downloads
  under `aria.downloads.v1`. Only completed files are recorded; a half-written file
  is worthless after a relaunch. Debounced save (2 s) plus `_flush()` on dispose.
  `pathOf()` sanitises the song id and appends `.m4a`.
- `lib/services/download_manager.dart` — serial fetcher. `_probeLength()` sends a
  one-byte ranged request first, because the CDN answers 403 for a range running
  past EOF. A 403/410/404 mid-transfer triggers exactly one
  `resolveUrl(force: true)` before failing with "Link expired". Writes `.part`,
  then renames. `cancel()` is cooperative: a `_cancelled` set is checked at chunk
  boundaries so the sink is never closed from another task; `cancel`/`delete` then
  `await _inflight[song.id]` so callers can restart immediately. Progress is
  published at most every 250 ms.
- `lib/ui/widgets/download_button.dart` — `DownloadButton` (tap: start / cancel /
  remove with confirm), `DownloadBadge` (non-interactive row marker, so lists do
  not become button strips), `downloadActions` (action-sheet entries), and the
  `_ProgressRing` painter.
- `lib/ui/screens/downloads_screen.dart` — "Downloading" and "On This Device"
  sections, per-row progress, retry, cancel, Edit → Remove All, `formatBytes()`.
- `lib/services/player_controller.dart` — new `String? Function(Song)? localPath`
  parameter and `_sourceFor()`. A cached track skips URL resolution and prefetch
  entirely and plays via `AudioSource.file`. `readyPath()` is asked **per track**,
  not once when the queue is built, so a download finishing mid-queue is picked up
  on the next load without rebuilding the `ConcatenatingAudioSource`.
- Wired into `library_screen`, `collection_screen`, `artist_screen`,
  `search_screen` and the `Settings` sheet in `root_shell.dart`.
- Files live in `getApplicationSupportDirectory()/downloads/` — app-private, so
  `targetSdk 36` scoped storage is respected with no runtime permissions.

Widget-test note: screens are rendered without the download providers, so every
lookup in `download_button.dart` uses `Provider.of<DownloadStore?>(context)`.
A nullable `T` returns `null` instead of throwing `ProviderNotFoundException`,
and the widget falls back to its resting state.

## Batch 3D — Scrobbling (Last.fm + ListenBrainz)

Both services are driven from one place so they always agree with the local
listening history: `ListenStats` decides when a listen counts, and both services
are told about exactly that.

- `lib/models/scrobble_track.dart` — `ScrobbleTrack{artist,title,album,
  albumArtist,playedAt,duration}`. `fromSong` returns null for empty artist or
  title and for `local:`/`import:` ids, so files that never came from YouTube
  Music are not scrobbled. `key` dedupes inside the queue.
- `lib/services/scrobbler.dart` — `ScrobbleOutcome{ok,ignored,retry,unauthorized}`
  and the `Scrobbler` interface (`name`, `isConfigured`, `nowPlaying`,
  `scrobble`). `ignored` means the service took the request and discarded the
  listen itself, so it is settled and must not be retried.
- `lib/services/lastfm_scrobbler.dart` — signed HTTP. `sign()` drops `format`,
  `callback` and `api_sig`, sorts the rest, concatenates `keyvalue`, appends the
  secret and MD5s. Signing `format` gets error 13. `track.scrobble` needs
  **indexed** params even for a single listen (`artist[0]`, `timestamp[0]`,
  `chosenByUser[0]=1`), caps at 50 per call; `track.updateNowPlaying` uses
  unindexed params.
- `lib/services/listenbrainz_scrobbler.dart` — `submit-listens` with
  `listen_type` `playing_now` or `import` and `Authorization: Token <token>`.
  No app key is needed: every account issues its own token, so this works out of
  the box with no secret baked into the build.
- `lib/services/scrobble_service.dart` — the queue. One queue **per backend**, so
  Last.fm failing does not make ListenBrainz receive a listen twice. 200 pending
  max (oldest dropped), batches of 50, retry at 30/120/600/1800 s, persisted at
  `aria.scrobble.v1`. `flush()` is serialised and drains leftovers in a second
  pass. Credential failures drop the batch and surface a status line instead of
  retrying forever — a dead token cannot be fixed by trying again.
- Now playing is deduped per song for 5 minutes, because a pause and resume fires
  the player listener again for the same track.
- Settings → Scrobbling (`lib/ui/widgets/scrobble_options.dart`) holds the token
  fields, the Last.fm key/secret plus the browser authorisation dance, and the
  now-playing toggle.

**Gotcha:** Last.fm returns its error codes **inside a 200 body**, and uses
non-2xx statuses for some of them (error 9 arrives with 403). `_call` therefore
decodes the body regardless of status and lets `error` win over the HTTP code;
throwing the body away turns a dead session into an endless retry.

## Batch 4 — Video playback + subtitles

Optional, and off by default: the player shows a moving picture in the artwork
slot instead of the cover, with captions over it. **Audio never moves.** The
video element is muted and merely chases the audio's position, so gapless
queues, crossfade, the lock screen, sleep timer and scrobbling all behave
exactly as they do with the screen off.

- `lib/models/subtitle.dart` — `SubtitleTrack`/`SubtitleCue` plus an SRT and
  WebVTT parser. Format is detected from the **content** (`WEBVTT` after BOM
  strip), never from a file extension. `clean()` strips `<...>`/`{\...}` tags and
  unescapes `&amp;`-style entities; `cueAt` is a binary search and `covers` is
  inclusive at both ends so a cue never flickers for one frame.
- `lib/services/yt_music_api.dart` — `videoUrl`, `hasVideo`, `captionVtt`,
  `captionLanguages`. Three caches (`_videos`, `_captions`, `_hasVideo`), kept
  separate from `_streams` because most playback never asks for them.
- `lib/ui/widgets/video_stage.dart` — `VideoStage`. Opens a muted
  `VideoPlayerController.networkUrl(..., VideoPlayerOptions(mixWithOthers: true))`,
  seeks to the audio position, then reconciles on every player notification and
  on a 500 ms timer (seek when drift > 400 ms). Falls back to `AlbumArt` when the
  track has no video or the stream fails.
- Settings: `videoEnabled` (`aria.video`, **false**) and `subtitlesEnabled`
  (`aria.subtitles`, **true**), in the Playback sheet rather than the Settings
  one.
- Tests: `test/subtitle_test.dart` (25), `test/video_api_test.dart` (14),
  2 new cases in `test/playback_options_test.dart`.

### Video-specific gotchas

- Only `streamingData.formats` is usable: it is the muxed (audio+video) list and
  it caps at **720p**. `adaptiveFormats` has no audio, so a 1080p entry there
  would need a second player and silent desync. 720p is the honest ceiling;
  `_pickVideoUrl` still takes the highest muxed rendition present.
- Scoring prefers MP4/H.264 heavily over a taller VP9/WebM, because codec support
  is a real device risk and resolution is not.
- `hasVideo` must reject `MUSIC_VIDEO_TYPE_ATV` (found by walking for
  `videoDetails`). Art tracks have a video stream too — it is just the still
  cover — so a stream alone proves nothing.
- `video_player` resolved to **2.10.1** under Flutter 3.35.7, not the newest.
- Caption `baseUrl`s are built by appending `&fmt=vtt`; a fake URL without a
  query string needs `?fmt=vtt` instead, so the separator is chosen from whether
  the URL already contains `?`.
- When `languageCode` is missing from a caption track, the language comes from
  the URL's `lang=` parameter — that is what the download implicitly asks for.

## Batch 5 — Equalizer

**No native plugin is needed** to model the curves, but there is no safe way to
attach `just_audio`'s `AndroidEqualizer` in production: activation can fail
before playback starts (see Pillar 13). The service keeps the device-independent
curve/preset logic and is testable with an injected effect.

- `lib/services/equalizer_service.dart` — `equalizerSupported` (`!kIsWeb &&
  Platform.isAndroid`), `EqualizerPreset`, `EqualizerBand`, label helpers, and a
  `ChangeNotifier` service. Preset curves are computed from a **log-frequency
  position** rather than a fixed table, so a 4-, 5- or 10-band device all get a
  sensible shape: bass `9*(1-2p)`, treble `9*(2p-1)`, vocal a gaussian bump near
  `p≈0.55` minus `3*(1-p)`; all clamped to the device's own min/max.
- `lib/ui/widgets/equalizer_sheet.dart` — Cupertino sheet with an Enable switch, a
  preset list, and one **vertical** fader per band. ≤5 bands lay out as `Expanded`
  columns; more than 5 scroll horizontally at 64 dp each.
- Settings → Equalizer row in `root_shell.dart`, detail text comes from
  `equalizerDetail(...)`.
- Persistence: `aria.equalizer` (bool, default off) and `aria.equalizerGains`
  (comma-separated, one decimal). A corrupt string falls back to a flat curve.
- Tests: `test/equalizer_test.dart` (22).

### Equalizer-specific gotchas

- **The `AudioPipeline` is fixed at construction.** `AudioPlayer`'s body calls
  `_audioPipeline._setup(this)`, so a broken effect cannot be detached later.
  `main.dart` deliberately builds a plain `AudioPlayer()`.
- `AndroidEqualizer.parameters` only resolves after platform activation. A
  bounded wait drops the effect instead of leaving the sheet in a permanent
  "Play a song to load the equalizer" state.
- `setGain` writes to the device immediately for live dragging, but debounces the
  preference write by 400 ms.
- `notifyListeners()` is guarded after `dispose()` — platform answers arrive late.
- Preset recognition uses a 0.6 dB tolerance so a curve round-tripped through text
  persistence is still recognised as its preset.

## Pillar 6 — Widgets + Android Auto (Batch 6)

The earlier plan here — a hand-written Kotlin `MediaBrowserService` on
`MediaSessionCompat`/`Media3` — was **wrong and has been discarded**. Reconnaissance
showed almost none of it is needed:

- `audio_service`'s `AudioServicePlugin.java` already owns the single
  `MediaSessionCompat`/`MediaBrowserService`. A second browser service would fight it
  for the session token.
- Android Auto's browse tree is **entirely Dart-side**: `onLoadChildren` in
  `AudioServicePlugin.java` forwards to the handler's `getChildren`, so the tree is
  whatever Dart returns. No Kotlin is involved in populating it.
- `just_audio_background` was the real blocker. It holds its handler in a **file-private**
  `late SwitchAudioHandler _audioHandler`, exposes no accessor, and never overrides
  `getChildren` — so Auto saw an empty tree by construction. That is why this batch
  replaced it.

### Session: `AriaAudioHandler`

- `lib/services/aria_audio_handler.dart` — `AriaAudioHandler extends BaseAudioHandler
  with SeekHandler`. It is a **one-way mirror**: `PlayerController` remains the sole
  owner of the `AudioPlayer` and the only thing that mutates state; the handler listens
  and republishes `mediaItem`, `queue`, `queueTitle` and `playbackState`. Transport
  callbacks (`play`/`pause`/`skipToNext`/`skipToPrevious`/`seek`/`skipToQueueItem`/
  `setRepeatMode`/`setShuffleMode`/`playFromMediaId`/`playFromSearch`) are routed back
  into controller methods — never into the player directly.
- `PlayerController` has **no `play()`/`pause()`**, only `toggle()`, so the handler
  guards with `if (!controller.isPlaying)`. `setRepeat(RepeatMode)` was added for the
  same reason; `cycleRepeat()` now delegates to it.
- `lib/services/aria_media_library.dart` — `AriaStoreLibrary implements AriaMediaLibrary`
  over `LibraryStore`/`DownloadStore`/`YtMusicApi`. The interface exists so the handler
  is testable without any of the three.
- `lib/services/yt_audio_source.dart` — `mediaItemFor(Song)` now builds
  `audio_service`'s `MediaItem` and carries `albumId`/`artistId` as `extras`
  (extras values must be `int`/`String`/`bool`/`double`).
- `lib/main.dart` — `AudioService.init<AriaAudioHandler>` (the generic returns the
  concrete type), `preloadArtwork: true`, handler attached immediately after `..bind()`,
  dispose order `_widget.detach(); ariaHandler?.detach(); _player.dispose();`.

Browse tree: `aria:root` with `aria:recents`, `aria:favourites`, `aria:downloads`,
`aria:albums`, `aria:playlists`, plus `aria:album:<id>` / `aria:playlist:<id>`
children. `LibraryStore.imports` is the honest source for the Playlists node.

### Widget: `AriaWidgetBridge` + `AriaWidgetProvider`

- `lib/services/widget_bridge.dart` — pushes `title`/`artist`/`playing` over
  `MethodChannel('com.aria.player/widget')`, de-duplicated by signature so a rebuild
  does not cross the channel. On `MissingPluginException` it flips `isSupported` to
  false and detaches — that is how web/iOS stay untouched.
- `android/.../AriaWidgetProvider.kt` — `RemoteViews` builder plus `AriaWidgetState`,
  which persists title/artist/playing to SharedPreferences (`aria_widget`) so the
  widget still draws correctly after process death. `refresh(context)` is a no-op when
  no widget is placed.
- Widget buttons dispatch `AudioManager.dispatchMediaKeyEvent` — the only route an app
  has to its own media session without `MEDIA_CONTENT_CONTROL`.
- Resources: `xml/automotive_app_desc.xml`, `xml/aria_widget_info.xml`,
  `layout/aria_widget.xml`, `drawable/aria_widget_background.xml` (`#F21C1C1E`, 20 dp
  radius), four `aria_widget_{play,pause,next,previous}.xml` vectors, `values/strings.xml`.
- Manifest: `RECEIVE_BOOT_COMPLETED`, the `com.google.android.gms.car.application`
  meta-data → `@xml/automotive_app_desc`, and the receiver with
  `APPWIDGET_UPDATE` + the three widget actions + `BOOT_COMPLETED`.
- Tests: `test/audio_handler_test.dart` (21), `test/widget_bridge_test.dart` (4).

### Batch 6 gotchas

- `BaseAudioHandler`'s subjects are **non-nullable** once seeded — write
  `playbackState.value.processingState`, not `?.`/`!`.
- `MediaItem.playable` is **`bool?`** (defaults true). `items.every((i) => i.playable)`
  does not compile; use `i.playable == true`.
- A real `AudioPlayer` constructed inside a plain `test()` throws
  `_binaryMessenger != null` via `audio_session`. Call
  `TestWidgetsFlutterBinding.ensureInitialized()` at the top of `main()`.
- `PlaybackState.androidCompactActionIndices` asserts **≤ 3** entries, and
  `AudioServiceConfig` asserts `androidNotificationOngoing` requires
  `androidStopForegroundOnPause == true` plus both FF/rewind intervals > 0.
- Audio focus is **not** handled by `AudioService.java` — it lives in
  `just_audio`/`audio_session`. Do not add focus code to the handler.
- The debug APK grew 149.7 → 172.0 MB. That is `libVkLayer_khronos_validation.so`
  (14.1 MB, debug-only), `kernel_blob.bin`, and media3's multi-dex — not real bloat.

**Not yet proven on a device:** Auto discovery from `automotive_app_desc.xml` alone;
widget render/refresh; equalizer behaviour through the new session.

## Pillar 7 — Rich artist page (SimpMusic parity)

The artist page was a name, an avatar and two name-matched shelves. It is now the
full SimpMusic layout, rebuilt from the real payload instead of guessed at.

- `lib/models/artist.dart` — `Artist` gained `bannerUrl`, `subscriberText`,
  `monthlyListeners`; `ArtistPage` is now `artist, bio, viewsText, sections,
  radioPlaylistId` with `topSongs`, `topSongsSection`, `playableSongs` (songs and
  videos deduped in shelf order) and `isEmpty`. `ArtistSection` holds
  `title, collections, songs, videos, artists, seeAllId, seeAllParams`.
- `lib/services/yt_music_api.dart` — `_artistPage` walks
  `sectionListRenderer.contents` in order and dispatches on renderer shape, so
  **localised titles are never matched** (`Top songs`/`Lagu teratas` both work).
  Twelve helpers sit beside it; `getArtistShelf` follows a discography "See all"
  (it needs `params`, so it uses `_mix('browse', …)`, not `_browse`), and
  `artistRadio` expands the header's `RDEM…` mix.
- `lib/ui/screens/artist_screen.dart` — full rewrite: 16:9 hero banner with a
  four-stop scrim, name, `subscribers · monthly listeners`, circular shuffle and
  Mix buttons around a pill Play, then one widget per section (track rows, a
  16:9 video rail, collection shelves, related artists) and the bio.
- `lib/ui/screens/shelf_grid_screen.dart` — new 2-column grid for discography
  "See all"; loader-based so the grid stays scrollable while it fetches.
- `CollectionKind.video` added, with cases in `shelves.dart` and
  `collection_screen.dart`; `getCollection` routes it to `getPlaylist`.
- `nav.dart` — `openArtist(context, artist)`; the search shelf now pushes a real
  artist page instead of re-running a text search.

### Artist-page gotchas

- The hero thumbnail is a **16:9 crop**, so `upgradeArt`'s square guess is wrong
  for it. Use `_rendition`: banner `=w1920-h1080-l90-rj`, avatar `=w544-h544-p`.
  Only the `-p` flag pad-extends a 16:9 source into a true square.
- `monthlyListenerCount` and the subscriber text are **localised display strings**
  (`416 jt audiens bulanan`). Keep them as strings; never parse them to numbers.
- `startRadioButton` ships either `watchPlaylistEndpoint` **or** `watchEndpoint`
  with a `playlistId` depending on the channel — `_radioPlaylist` accepts both,
  otherwise the Mix button silently does nothing.
- Albums and Singles are told apart by the **params bytes** (byte 7 is `01` vs
  `02`), not by title. The Albums carousel can also ship **no** `moreContentButton`
  at all, which is normal, not a parse failure.
- A channel's `moreContentButton` can point at `MUSIC_PAGE_TYPE_ARTIST` with a
  huge params blob that no page accepts. Only `ARTIST_DISCOGRAPHY` and `PLAYLIST`
  targets are turned into "See all" links.
- The discography page returns a `gridRenderer`, not rows, so `_rows()` finds
  nothing there — `getArtistShelf` uses `_gridItems`.
- `home_screen.dart`'s Top Artists list is `List<String>` names from
  `TasteProfile`, so it has no ids and still routes through `SearchRouter`.

## Pillar 8 — Four UX revisions

Four bugs reported after the artist page shipped. All four were real, and three of
them had a single root cause each rather than the surface symptom.

**1. Search history.** Past searches vanished with the screen.
`lib/services/search_history.dart` is a `ChangeNotifier` over
`SharedPreferences` (`aria.searchHistory`, JSON list, cap 10), modelled on
`LibraryStore`. Only *deliberate* actions record — pressing Enter and tapping a
result — never the debounced `_onChanged` that fires on every prefix, otherwise
the list fills with `b`, `be`, `ber`, `bern`. `search_screen.dart` renders
`_HistorySection` above Browse Categories when the list is non-empty, with a
per-row `xmark` and a single `Clear`.

**2. Back closed the app.** `root_shell.dart` keeps **five** `Navigator`s inside
an `IndexedStack` and had no back handling at all, so Android's back press
reached the root navigator — which holds exactly one route, `RootShell` — and
popped the app. `_handleBack()` is a three-step ladder: pop inside the current
tab → switch to the Home tab → `SystemNavigator.pop()`. The decision itself is
the pure `shellBackAction(canPop:, index:)`, so it is unit-tested without
building five navigators. The whole scaffold is wrapped in
`PopScope(canPop: false, …)`.

**3. Play order.** Tapping any row queued the whole list verbatim, so tapping
row 3 of a search result marched through rows 4, 5, 6… `playMix` now seeds the
queue with the tapped song plus the two rows below it (`mixSeeds`), then fills
from that song's own radio (`RDAMVM<videoId>`) — same genre, comparable
popularity — via `mergeMix`, capped at 50 and deduped by id. Nothing *before*
the tapped row is included: the listener chose that row. Falls back to the rest
of the source list when the radio returns nothing, so the tap still works
offline. Applied to row taps in search, artist, collection and library; **not**
to album "Play" buttons, shuffle, the queue view, or the media session, where
list order is the point.

**4. Music stopped when the screen turned off.** `AudioServiceConfig` had
`androidNotificationOngoing: true`, which asserts that
`androidStopForegroundOnPause` is `true` (its default). In
`AudioService.java`, `exitPlayingState()` then calls `exitForegroundState()` on
pause — `stopForeground(DETACH)` plus `releaseWakeLock()` — so pausing at a red
light dropped the partial wake lock, and Android froze the process with the
screen off. `onStartCommand` returns `START_NOT_STICKY` and `onTaskRemoved` is a
no-op in `BaseAudioHandler`, so nothing restarted it. Fix: drop
`androidNotificationOngoing`, set `androidStopForegroundOnPause: false`, and
configure `AudioSession` explicitly with `AudioSessionConfiguration.music()`
(`audio_session` was a declared dependency with zero usages before this).

### Pillar 8 gotchas

- `androidNotificationOngoing` and `androidStopForegroundOnPause: false` are
  mutually exclusive — the assert in `audio_service` fails the build at runtime.
  Keeping the notification swiped-away-proof costs you the wake lock.
- `mixSeeds` uses `source.indexWhere`, so a song that is not in the list returns
  `[song]` rather than throwing. That keeps `playMix` safe for songs reached
  from a different surface (a shelf, a favourite) than the visible list.
- The offline fallback must be gated on the song actually being in `source`:
  `source.sublist(seeds.length)` with `seeds.length == 1` happily queues rows
  2…n behind an unrelated song. `play_mix_test.dart` caught exactly that.
- `playMix` skips the radio fetch entirely when `shuffle: true` — shuffling the
  seeds immediately would make the genre fill pointless.
- `playSong` already short-circuits when the incoming list equals the live order
  (`hasSameSongOrder`), so `playMix` delegating to it is free on a repeat tap.
- `PlayerController` is a plain `ChangeNotifier`, not a `State` — `playMix`
  awaits a network call, so its guard is a `_disposed` flag, not `mounted`.

## Pillar 9 — The "music will not play at all" regression

Reported right after Pillar 8: several attempts, nothing played. Not a network
problem, not a resolver problem, not a manifest problem.

**Root cause.** Pillar 8's `playMix` fetched the radio *before* playing:

```dart
final radio = await _api.songRadio(song.id, limit: 40);  // 20 s timeout
...
await playSong(song, queue: queue, ...);
```

`_loading` was never set during that await, so the transport button showed a
play icon rather than a spinner, `error` was still `null`, and `now_playing.dart`
read `error` nowhere at all. `search_screen.dart:_playSong` calls
`openNowPlaying(context)` synchronously right after `playMix`, so the listener
landed on a full-screen player showing the tapped track with no spinner, no
message, and no audio — for up to 20 seconds, or indefinitely on a stalled
connection. Repeat taps looked equally dead. Live radio measured ~1 s, which is
why it usually worked and occasionally appeared to do nothing.

**Fix.** `playMix` now calls `playSong` first and extends the queue afterwards:

- `await playSong(song, queue: seeds, ...)` — the tapped track starts immediately.
- `_extendMix(...)` then fetches the radio in a `try/catch` and appends behind
  the seeds. A slow or dead radio can delay the *tail* of the mix, never the
  first note.
- `_appendMix(...)` dedupes against `_queue`, appends to `_queue`/`_order`, and
  pushes the new sources onto the `ConcatenatingAudioSource`.

**`_mixToken`.** Mirrors the existing `_loadToken` guard. `_load` and
`playCollection` bump it; `_extendMix` captures it and bails when it changed, so
a late radio response can never append stale neighbours to a queue the listener
has already moved on from. `playMix` also compares the token around its
`playSong` call, because `playSong` short-circuits to a plain seek when the list
is already the live queue — in that case there is nothing new to extend.

**Visible errors.** `now_playing.dart` renders `player.error` as `_ErrorNotice`
under the scrubber, with a **Retry** that calls `clearError()` then
`playSong(current)`. Playback failures were silent for the entire life of the
app before this; any future report is now diagnosable from the screen.

### Pillar 9 gotchas

- Never `await` a network call before the first `playSong`/`_load` on a tap
  path. Anything the listener did not ask to wait for belongs *behind* playback.
- `_appendMix` must mutate `_queue`/`_order` even when `_concat` is null. The
  queue is the source of truth; the platform player is a consumer of it. An
  early `return` on `_concat == null` silently dropped the whole tail of the mix
  whenever the preceding load failed — caught by the new tests.
- A `MockClient` that resolves instantly can never catch this class of bug.
  `play_mix_test.dart` holds a `Completer` open and asserts the queue is already
  populated 50 ms in.
- `YtMusicApi.songRadio` swallows its own exceptions and returns an empty list,
  so the offline fallback in `_extendMix` is reachable — it is not dead code.
- To test against the *real* network under `flutter test`, set
  `HttpOverrides.global = null` in `setUpAll`; the test framework otherwise
  installs a stub that answers every request with HTTP 400.

## Pillar 10 — seed-loop and swipe-dismiss fixes (2026-11-28)

Two listener reports, both reproduced in code and fixed:

1. **Tapping a search result looped three songs.** `mixSeeds` builds the tapped
   song + two successors. On a re-tap (or when that run was already the live
   queue) `playSong` took its `hasSameSongOrder` shortcut, which deliberately
   leaves `_mixToken` alone. `playMix` used that unchanged token as "nothing to
   extend" and returned, so the radio fill never ran. With `RepeatMode.all`
   just_audio then looped the three seeds natively — exactly the symptom.
   - `playMix` no longer compares `_mixToken` around `playSong`. It tracks an
     in-flight fill per song in `_mixPending` instead: one request per live mix,
     regardless of how many times the row is tapped.
   - `_extendMix` now falls back to the rest of `source` when the radio comes
     back containing only seed songs. Previously `mergeMix(seeds, fill)` could
     be all seeds, so the dedupe in `_appendMix` dropped everything.
   - `AriaAudioHandler.playFromMediaId` passes the live order to `playSong` when
     the id is already queued. An OS replay of a notification item on resume
     used to collapse a whole radio mix into one song.
   - Probed the live `next` endpoint: HTTP 200, 50 genuine radio panels for a
     real video id, so the API/parser were never at fault.
   - `play_mix_test.dart`: re-tap still fetches radio + no duplication;
     seed-only radio falls back to the source tail.

2. **Swiping down / minimising changed the song.** `Listener` (raw pointers for
   dismiss) and `GestureDetector.onHorizontalDrag*` saw the same pointer. A
   mostly-vertical swipe had enough residual `dx` to win the horizontal arena,
   and `_onHorizontalDragEnd` never checked the axis. `_travel` also survived
   pointer-up when no drag-end arrived.
   - `_onHorizontalDragStart/Update/End` all refuse a pointer whose raw axis
     locked to `Axis.vertical`.
   - `_travel` is reset on pointer-up/cancel, on vertical move, and on dismiss.
   - `now_playing_swipe_test.dart`: widget-level drag with dominant `dy` and a
     small `dx` keeps the current song.

`flutter analyze --no-pub`: clean. Full suite: **461/461**. Both APKs rebuilt.

### Pillar 10 gotchas

- `playSong`'s same-order shortcut is a *transport* optimisation, not a signal
  that a mix is complete. Never use `_mixToken` stability to decide whether a
  radio fill is needed.
- A live radio response is not guaranteed to contain anything new. Dedupe in
  `_appendMix` can erase the whole fill; always check the merged tail.
- Raw-pointer axis state and gesture-recogniser state must agree. Clear the
  horizontal travel on every exit path of a vertical dismiss, including the
  case where the drag recogniser never fires an end event.

## Pillar 11 — proven playback fixes via a fake platform (2026-11-28)

Pillar 10 shipped with unit tests that only inspected Dart-side state
(`player.queue`, `player.order`). All 461 passed, but the listener still saw
the bugs. The problem was that those tests never observed the **native**
`just_audio` sequence: a Dart queue can look perfect while the platform holds
only three children.

### The harness

`test/fake_just_audio_platform.dart` replaces `JustAudioPlatform.instance`
with an in-memory platform. The real `AudioPlayer` and real
`ConcatenatingAudioSource` still run; only the native calls are intercepted.
The fake records the actual children, every load/seek index, inserts and
play/pause calls, and can emit completion or fail inserts on demand. It must
`extend` (not `implement`) `JustAudioPlatform`, and players need
`AudioPlayer(androidApplyAudioAttributes: false)` under the test binding.

### Root causes proved, not guessed

1. **The three-song loop was a queue/platform divergence.** `addAll` mutates
   Dart's `children` *before* awaiting the platform insert. A native insert
   failure leaves Dart's queue at 8 songs while the platform has 3, so
   `seekToNext()` freezes on the third child forever. `_appendMix()` now
   resyncs the source on a caught insert error, and `next()` self-heals when it
   sees `children.length < _order.length`.
2. **`completed` pinned playback.** With repeat off, just_audio advances
   children itself and emits `completed` only at the very end. The old
   `_handleCompletion()` seeked back to the current index, so a resume or a
   late completion event restarted the same song. Now it seeks next only when
   the platform has no next child.
3. **Notification replay restarted the tapped track.** The same-order
   shortcut in `playSong` always did `seek(Duration.zero)`, so an OS replay of
   the current media item (common on resume / minimize) jumped to 0. It now
   seeks only when the requested index actually differs and plays only when
   paused.
4. **A downward swipe could resolve into a skip.** The raw `Listener` and the
   horizontal `GestureDetector` saw the same pointer. When the body was
   scrolled, `_onPointerMove` returned before learning the axis, so
   `_onHorizontalDragEnd` treated sideways noise from a vertical swipe as a
   skip. The axis is now learned from every pointer via `_axisOrigin`, and
   drag handlers only skip when the axis is really horizontal.

### Verification

`test/playback_platform_regression_test.dart` (6 tests) asserts on the fake
platform, not Dart state: radio children reach the native source, `next()`
walks `b → c → d → r1 → r2 → r3`, completion advances, failed inserts resync,
and replaying the current song issues no seek. `now_playing_swipe_test.dart`
has a scrolled-page regression using a short viewport so the body really has
scroll extent.

`flutter analyze --no-pub`: clean. Full suite: **468/468**. Both APKs rebuilt.

`just_audio_platform_interface` is now a direct dev dependency so the harness
does not trip `depend_on_referenced_packages`.

`test/playback_platform_regression_test.dart` grew three further cases: a radio
fill that reaches the native platform past three seeds, `next()` walking into
that fill, and a completed event at the last platform child. The fake platform
models native children/inserts, not the real `play()` future.

### Pillar 11 gotchas

- Pointer-up fires **before** `onHorizontalDragEnd`. Clearing `_travel` in
  `_onPointerEnd` erases the measurement the drag recogniser is about to use.
  The vertical-dismiss path clears it; pointer-up does not.
- A tall test viewport can make a `SingleChildScrollView` have zero scroll
  extent. Use a short one and assert `position.pixels > 0` before testing the
  scrolled branch.
- `tester.drag` from the centre of `NowPlayingScreen` can land on a slider or
  transport button that wins the gesture arena. Jump the controller directly.
- `ConcatenatingAudioSource.sequence` is a live getter over `children`; it is
  not a stale snapshot, so a divergence means the *platform* failed, not that
  Dart cached an old list.

## Pillar 12 — Retry after a failed native load (2026-11-29)

The release APK showed `! Playback Failed, Retry` and then refused to play
anything. The old Retry button cleared the banner and called `playSong` with
the live queue. When the failure happened inside `setAudioSource`, the Dart
queue and `ConcatenatingAudioSource` were already present, so `playSong` took
its same-order fast path and never re-ran `_load`. The listener was left with
a broken native source and no way back.

`PlayerController.retry()` now reloads `current` against the existing order,
and the error notice calls it directly. A failed native load is simulated in
the fake platform by throwing from `load()`; the regression test proves the
error appears, and that Retry increments the native load count without changing
the queue. `just_audio` discards its native player after a failed load, so the
fake platform tracks load calls globally instead of on a single player
instance.

### Pillar 12 gotchas

- A failed `load` makes `just_audio` dispose and recreate its native player.
  Per-player counters go stale; count calls at the platform level.
- `clearError()` alone only hides the banner. Recovery must explicitly reload
  the failed source.
- Do not route Retry through `playSong()` when a queue already exists: its
  same-order shortcut is deliberate and intentionally avoids reloading.

## Pillar 13 — Playback does not depend on the equalizer (2026-11-29)

Logcat showed the Android `Equalizer` created by `just_audio` throwing a
`NullPointerException` from `getNumberOfBands()` while the player activated its
platform. `AudioEffect._activate()` runs before `setAudioSource()` and outside
its error path, so the exception escaped as an unhandled Flutter error and left
the duration future incomplete: the Now Playing screen showed 0:00 forever and
the load-error fallback never fired.

`_AriaAppState` now builds every player without `AudioPipeline`, and
`EqualizerService` is constructed without an effect. The sheet reports it as
unavailable instead of offering a control that can break playback. Any load
error is still surfaced through `onLoadError`, and `PlayerController` bounds a
`setAudioSource` call that neither completes nor errors so Retry remains
available. `replacePlayer()` is kept for callers/tests that need a fresh native
player; it rebinds streams, reapplies loop/shuffle and volume/speed, and keeps
the Dart queue and position.

The equalizer regression test proves that an effect that never publishes its
parameters is dropped instead of leaving the sheet waiting forever.

## Pillar 14 — non-blocking `play()` and mix tail refill (2026-11-29)

A user still saw a tapped search result play only three songs in a loop after
the equalizer fix. Live `dumpsys media_session` showed a queue size of 3. The
radio API was healthy (`songRadio('hpSrLjc5SMs')` returned 40 songs in both US
and ID), so the remaining bug was client-side.

**Root cause.** In `just_audio` 0.9.46, `AudioPlayer.play()` awaits
`playCompleter.future`, which completes only when playback pauses, stops or
completes. `PlayerController._load()` awaited `play()`, so `playSong()` never
returned while a song was playing. `playMix()` awaits `playSong()`, so
`_extendMix()` never ran on a real device. Headless fake-platform tests missed
it because the fake `play()` returned immediately.

**Fix.** Every `play()` call in `PlayerController` goes through
`_startPlayback()`, which starts the future but does not await it. A small
`PlaybackStarter` seam lets tests inject a never-completing `play()` and proves
that `playMix()` returns and extends the queue anyway.

A second defence covers the case where the first radio fill is slow or empty:
`_mixSeedId` records an active mix, and a completion with no next platform child
calls `_finishMixTail()`. That retries `songRadio(seed, limit: 40)`, appends any
new songs and advances into them before repeat/wrap logic. If the API still has
no new songs, it wraps through repeat-all when enabled; otherwise it pauses so
the session never silently restarts the same three tracks. `_mixSeedId` is
cleared when ordinary list playback or notification replay rebuilds/reuses the
queue, so those paths never inherit mix-tail behaviour.

Regression coverage:
- `playback_platform_regression_test.dart`: a `play()` future that never
  completes cannot strand the mix on its three seeds.
- `playback_platform_regression_test.dart`: a completion at the last child
  refills from the radio instead of wrapping to the first seed.
- `mix_queue_regression_test.dart`: duplicate-looking seeds plus an empty radio
  still extend from the rest of the source list.

**Device verification is still pending.** With a device attached, install
`build\app\outputs\flutter-apk\app-release.apk` and check:

1. Tap a search result: the tapped song starts first, not the top three rows.
2. The native queue grows past three (`dumpsys media_session` should show
   `queueTitle` and a size above 3).
3. `next()` walks into the radio fill instead of repeating the seeds.
4. Screen off / minimize / swipe-down does not stop or change the song.

### Pillar 14 gotchas

- Never `await AudioPlayer.play()` in a controller path that must continue;
  `unawaited(...)` is the correct semantics for starting playback.
- A fake native platform returning instantly from `play()` hides this class of
  bug. Model it at the `PlaybackStarter` seam, not by editing the fake platform.
- `_mixSeedId` must be cleared by any path that deliberately rebuilds or reuses
  a queue; otherwise ordinary playback can trigger a radio refill on completion.
- A tail refill must be guarded by `_tailFilling` so two completion events do
  not append the same radio twice.

### Pillar 13 gotchas (restored)

- `AudioPipeline` effects are fixed at construction; there is no detach API.
  A broken effect must never be attached in the first place.
- Activation errors escape before `setAudioSource()`'s catch, so a load timeout
  is needed as a last line of defence.
- Use the last successful `autoPlay` intent when replacing a player. Reading
  `_player.playing` after a failed load reports the post-failure state, not the
  user's last transport intent.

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
- `await StreamController.close()` deadlocks when the consumer already dropped its
  subscription — the close future only completes once a listener sees the done
  event. Use `unawaited(close())` after the trigger.
- Download tests use `Directory.systemTemp.createTemp` for the cache dir and a fake
  resolver closure instead of a real `YtMusicApi`.
- `LastfmScrobbler`/`ListenBrainzScrobbler` take a `MockClient`; assert on
  `request.bodyFields` for the signed form and on `jsonDecode(request.body)` for
  ListenBrainz. A `Scrobbler` fake implementing the interface is enough to drive
  `ScrobbleService` without any HTTP.
- `ScrobbleService.start()` needs a `Listenable`, so a fake `ChangeNotifier` with
  a `ping()` is how now-playing dedupe is tested.
- `SearchScreen` now reads `SearchHistory` from `Provider`, so **every** harness
  that mounts it needs `ChangeNotifierProvider<SearchHistory>`. A missing
  provider fails at `read`, not at construction, so the error points at the tap
  that triggered it.
- `YtMusicApi._mix` posts the query in the **JSON body**, not the URL, so a
  `MockClient` that records `req.url.queryParameters['query']` records `''`.
  Decode `req.body` and read `query` — and gate on
  `req.url.path.endsWith('/search')`, because `searchAll` fires five searches
  (songs, albums, artists, playlists, podcasts) per keystroke.
- A `SearchHistory` built in a test must be `load()`ed before pumping, or the
  first frame renders the empty landing page and the assertion races the future.
