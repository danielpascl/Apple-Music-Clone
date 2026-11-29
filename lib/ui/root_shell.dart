import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../services/download_store.dart';
import '../services/equalizer_service.dart';
import '../services/library_store.dart';
import '../services/playback_clock.dart';
import '../services/player_controller.dart';
import '../services/regions.dart';
import '../services/search_router.dart';
import 'apple_theme.dart';
import 'screens/downloads_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/new_screen.dart';
import 'screens/now_playing.dart';
import 'screens/radio_screen.dart';
import 'screens/search_screen.dart';
import 'widgets/aria_tab_bar.dart';
import 'widgets/equalizer_sheet.dart';
import 'widgets/mini_player.dart';
import 'widgets/playback_options.dart';
import 'widgets/scrobble_options.dart';

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

/// What a back press at the shell's root should do.
enum ShellBackAction {
  /// A screen is pushed inside the current tab; pop it.
  popTab,

  /// The tab is at its root but is not Home; go Home.
  goHome,

  /// Already at Home with nothing pushed; leave the app.
  exit,
}

/// The back-press ladder, kept pure so it can be tested without a widget tree.
///
/// iOS gives the edge swipe to the OS, and apps are not supposed to exit
/// themselves there; at Home the gesture should do nothing instead.
ShellBackAction shellBackAction({
  required bool canPop,
  required int index,
  bool? ios,
}) {
  if (canPop) return ShellBackAction.popTab;
  if (index != 0) return ShellBackAction.goHome;
  if (ios ?? (!kIsWeb && Platform.isIOS)) return ShellBackAction.goHome;
  return ShellBackAction.exit;
}

class _RootShellState extends State<RootShell> {
  static const _tabCount = 5;
  static const _searchTab = 4;

  final _navigators = List.generate(
    _tabCount,
    (_) => GlobalKey<NavigatorState>(),
  );

  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Keep recents in sync with whatever the transport starts playing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final player = context.read<PlayerController>();
      player.addListener(_recordPlayback);
      context.read<SearchRouter>().addListener(_followSearchRequest);
    });
  }

  /// Anything that asks for a search owns the screen from then on, so the
  /// shell hands the tab over as soon as the request lands.
  void _followSearchRequest() {
    if (!mounted) return;
    setState(() => _index = _searchTab);
  }

  String? _lastRecordedId;

  void _recordPlayback() {
    final player = context.read<PlayerController>();
    final song = player.current;
    if (song == null || song.id == _lastRecordedId) return;
    if (!player.isPlaying) return;
    _lastRecordedId = song.id;
    context.read<LibraryStore>().addRecent(song);
  }

  @override
  void dispose() {
    context.read<PlayerController>().removeListener(_recordPlayback);
    context.read<SearchRouter>().removeListener(_followSearchRequest);
    super.dispose();
  }

  void _openNowPlaying() {
    Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const NowPlayingScreen(),
      ),
    );
  }

  /// Android back / iOS edge swipe.
  ///
  /// Each tab keeps its own [Navigator], so without this the platform's back
  /// press reached the root navigator — which has exactly one route — and left
  /// the app from wherever the user was. The order below is the one the user
  /// expects: pop inside the tab first, then fall back to Home, then quit.
  void _handleBack() {
    final tab = _navigators[_index].currentState;
    final action = shellBackAction(
      canPop: tab?.canPop() ?? false,
      index: _index,
    );
    switch (action) {
      case ShellBackAction.popTab:
        tab?.maybePop();
      case ShellBackAction.goHome:
        setState(() => _index = 0);
      case ShellBackAction.exit:
        SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final playing = context.select<PlayerController, bool>((p) => p.hasQueue);

    final screens = <Widget>[
      HomeScreen(
        onOpenSearch: () => setState(() => _index = _searchTab),
        onOpenLibrary: () => setState(() => _index = 3),
      ),
      const NewScreen(),
      const RadioScreen(),
      const LibraryScreen(),
      const SearchScreen(),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: CupertinoPageScaffold(
        backgroundColor: AppleColors.backgroundOf(context),
        child: Stack(
          children: [
            // Content runs edge to edge underneath the floating bar.
            Positioned.fill(
              child: IndexedStack(
                index: _index,
                children: [
                  for (var i = 0; i < screens.length; i++)
                    Navigator(
                      key: _navigators[i],
                      onGenerateRoute: (settings) => CupertinoPageRoute<void>(
                        settings: settings,
                        builder: (_) => screens[i],
                      ),
                    ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (playing)
                      MiniPlayer(onOpen: _openNowPlaying, bottomInset: 0),
                    AriaTabBar(
                      currentIndex: _index,
                      onSelect: (i) => setState(() => _index = i),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared top-right controls used by the main tabs.
class ShellActions extends StatelessWidget {
  const ShellActions({super.key, this.showSettings = true});

  final bool showSettings;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSettings)
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(34, 34),
            pressedOpacity: 0.4,
            onPressed: () => _showSettings(context),
            child: Icon(
              CupertinoIcons.gear,
              size: 22,
              color: AppleColors.brandOf(context),
            ),
          ),
      ],
    );
  }

  void _showSettings(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => const _SettingsSheet(),
    );
  }
}

void _showRegions(BuildContext context, AppSettings settings) {
  final deviceRegion = WidgetsBinding
      .instance
      .platformDispatcher
      .locale
      .countryCode
      ?.toUpperCase();
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => Container(
      color: AppleColors.groupedOf(sheetContext),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(sheetContext),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Region', style: AppleText.title2(sheetContext)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        sheetContext,
                      ).copyWith(color: AppleColors.brandOf(sheetContext)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 340,
              child: Consumer<AppSettings>(
                builder: (context, current, _) => ListView(
                  children: [
                    _RegionRow(
                      label: 'Automatic',
                      detail: deviceRegion == null
                          ? 'Follow your device locale'
                          : 'Follow device · ${regionName(deviceRegion)}',
                      selected: current.regionAuto,
                      onTap: () =>
                          current.setRegionAuto(deviceRegion: deviceRegion),
                    ),
                    for (final entry in ariaRegions)
                      _RegionRow(
                        label: entry.$2,
                        detail: entry.$1,
                        selected:
                            !current.regionAuto && current.region == entry.$1,
                        onTap: () => current.setRegion(entry.$1),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Charts, new releases and search ranking follow this market.',
                textAlign: TextAlign.center,
                style: AppleText.caption(sheetContext),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}

void _showLanguages(BuildContext context, AppSettings settings) {
  final deviceLanguage = WidgetsBinding
      .instance
      .platformDispatcher
      .locale
      .languageCode
      .toLowerCase();
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => Container(
      color: AppleColors.groupedOf(sheetContext),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(sheetContext),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Language', style: AppleText.title2(sheetContext)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        sheetContext,
                      ).copyWith(color: AppleColors.brandOf(sheetContext)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 340,
              child: Consumer<AppSettings>(
                builder: (context, current, _) => ListView(
                  children: [
                    _RegionRow(
                      label: 'Automatic',
                      detail:
                          'Follow device \u00b7 ${languageName(deviceLanguage)}',
                      selected: current.languageAuto,
                      onTap: () => current.setLanguageAuto(
                        deviceLanguage: deviceLanguage,
                      ),
                    ),
                    for (final entry in ariaLanguages)
                      _RegionRow(
                        label: entry.$2,
                        detail: entry.$1,
                        selected:
                            !current.languageAuto &&
                            current.language == entry.$1,
                        onTap: () => current.setLanguage(entry.$1),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Titles and search ranking follow this language.',
                textAlign: TextAlign.center,
                style: AppleText.caption(sheetContext),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}

void _showLyricsScript(BuildContext context, AppSettings settings) {
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => Container(
      color: AppleColors.groupedOf(sheetContext),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(sheetContext),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Lyrics Script', style: AppleText.title2(sheetContext)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        sheetContext,
                      ).copyWith(color: AppleColors.brandOf(sheetContext)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Consumer<AppSettings>(
              builder: (context, current, _) => Column(
                children: [
                  _RegionRow(
                    label: 'Automatic',
                    detail: 'Follow region \u00b7 ${current.regionLabel}',
                    selected: current.lyricsScript == 'auto',
                    onTap: () => current.setLyricsScript('auto'),
                  ),
                  _RegionRow(
                    label: 'Simplified',
                    detail: '简体中文',
                    selected: current.lyricsScript == 'simplified',
                    onTap: () => current.setLyricsScript('simplified'),
                  ),
                  _RegionRow(
                    label: 'Traditional',
                    detail: '繁體中文',
                    selected: current.lyricsScript == 'traditional',
                    onTap: () => current.setLyricsScript('traditional'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Mandarin lyrics are rewritten to this script. Automatic follows '
                'the region: Taiwan, Hong Kong and Macau get Traditional.',
                textAlign: TextAlign.center,
                style: AppleText.caption(sheetContext),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}

/// Lyrics extras: the language to translate into, and whether to spell out
/// lines written in another script. Both ride on the same network request, so
/// the sheet groups them together rather than splitting them into two.
void _showLyricsOptions(BuildContext context, AppSettings settings) {
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => Container(
      color: AppleColors.groupedOf(sheetContext),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(sheetContext),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Lyrics', style: AppleText.title2(sheetContext)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        sheetContext,
                      ).copyWith(color: AppleColors.brandOf(sheetContext)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Consumer<AppSettings>(
              builder: (context, current, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RegionRow(
                    label: 'Romanization',
                    detail: current.lyricsRomanizationLabel,
                    selected: current.lyricsRomanization,
                    onTap: () => current.setLyricsRomanization(
                      !current.lyricsRomanization,
                    ),
                  ),
                  _RegionRow(
                    label: 'Translate to',
                    detail: current.lyricsTranslationLabel,
                    selected: current.lyricsTranslation.isEmpty,
                    onTap: () => current.setLyricsTranslation(''),
                  ),
                  SizedBox(
                    height: 264,
                    child: ListView(
                      children: [
                        for (final entry in ariaLanguages)
                          _RegionRow(
                            label: entry.$2,
                            detail: entry.$1,
                            selected: current.lyricsTranslation == entry.$1,
                            onTap: () => current.setLyricsTranslation(entry.$1),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Translations and romanization are fetched from Google '
                'Translate and shown under each line. Offline lyrics keep the '
                'original words only.',
                textAlign: TextAlign.center,
                style: AppleText.caption(sheetContext),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}

class _RegionRow extends StatelessWidget {
  const _RegionRow({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final String detail;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppleColors.separatorOf(context),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 20,
                color: AppleColors.secondaryLabelOf(context),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: AppleText.body(context),
              ),
            ),
            if (detail.isNotEmpty)
              Text(detail, style: AppleText.footnote(context)),
            if (selected) ...[
              const SizedBox(width: 8),
              Icon(
                CupertinoIcons.checkmark_alt,
                size: 20,
                color: AppleColors.brandOf(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet();

  /// Sums up the two playback preferences in the row's detail slot, so the
  /// sheet shows what a tap will change without opening it.
  static String _playbackDetail(AppSettings settings) {
    final speed = speedLabel(settings.playbackSpeed);
    final fade = settings.crossfadeLabel;
    return fade == 'Off' ? speed : '$speed · $fade';
  }

  /// How much is held offline, or `None` when nothing is. Listens so a
  /// download finishing behind the sheet updates the row.
  static String _downloadsDetail(BuildContext context) {
    final store = Provider.of<DownloadStore?>(context);
    if (store == null || store.count == 0) return 'None';
    return '${store.count} songs · ${formatBytes(store.totalBytes)}';
  }

  /// Closing first, then pushing on the root navigator, puts Downloads above
  /// the tab bar instead of inside the sheet's own route.
  static void _openDownloads(BuildContext context) {
    final root = Navigator.of(context, rootNavigator: true);
    Navigator.of(context).pop();
    root.push(
      CupertinoPageRoute<void>(builder: (_) => const DownloadsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppleColors.groupedOf(context),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(context),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Settings', style: AppleText.title2(context)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        context,
                      ).copyWith(color: AppleColors.brandOf(context)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Consumer<AppSettings>(
              builder: (context, settings, _) => Column(
                children: [
                  _SettingsRow(
                    icon: CupertinoIcons.circle_lefthalf_fill,
                    label: 'Appearance',
                    detail: settings.themeLabel,
                    onTap: () => _showAppearance(context, settings),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.globe,
                    label: 'Region',
                    detail: settings.regionLabel,
                    onTap: () => _showRegions(context, settings),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.textformat_abc,
                    label: 'Language',
                    detail: settings.languageLabel,
                    onTap: () => _showLanguages(context, settings),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.textformat,
                    label: 'Lyrics Script',
                    detail: settings.lyricsScriptLabel,
                    onTap: () => _showLyricsScript(context, settings),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.text_bubble,
                    label: 'Lyrics',
                    detail: settings.lyricsExtrasLabel,
                    onTap: () => _showLyricsOptions(context, settings),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.speedometer,
                    label: 'Playback',
                    detail: _playbackDetail(settings),
                    onTap: () => showPlaybackOptions(context),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.slider_horizontal_3,
                    label: 'Equalizer',
                    detail: equalizerDetail(context.watch<EqualizerService?>()),
                    onTap: () => showEqualizerOptions(context),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.arrow_down_circle,
                    label: 'Downloads',
                    detail: _downloadsDetail(context),
                    onTap: () => _openDownloads(context),
                  ),
                  _SettingsRow(
                    icon: CupertinoIcons.chart_bar_alt_fill,
                    label: 'Scrobbling',
                    detail: settings.scrobblerLabel,
                    onTap: () => showScrobbleOptions(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Aria streams from YouTube Music. Not affiliated with Apple.',
                textAlign: TextAlign.center,
                style: AppleText.caption(context),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: AppleColors.separatorOf(context),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppleColors.secondaryLabelOf(context)),
            const SizedBox(width: 12),
            Text(label, style: AppleText.body(context)),
            const Spacer(),
            Flexible(
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: AppleText.footnote(context),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              CupertinoIcons.chevron_right,
              size: 17,
              color: AppleColors.tertiaryLabelOf(context),
            ),
          ],
        ),
      ),
    );
  }
}

void _showAppearance(BuildContext context, AppSettings settings) {
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => Container(
      color: AppleColors.groupedOf(sheetContext),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleColors.tertiaryLabelOf(sheetContext),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text('Appearance', style: AppleText.title2(sheetContext)),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: Text(
                      'Done',
                      style: AppleText.headline(
                        sheetContext,
                      ).copyWith(color: AppleColors.brandOf(sheetContext)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Consumer<AppSettings>(
              builder: (context, current, _) => Column(
                children: [
                  for (final entry in const [
                    (
                      ThemeMode.system,
                      'Match System',
                      CupertinoIcons.circle_lefthalf_fill,
                    ),
                    (ThemeMode.light, 'Light', CupertinoIcons.sun_max),
                    (ThemeMode.dark, 'Dark', CupertinoIcons.moon_stars),
                  ])
                    _RegionRow(
                      label: entry.$2,
                      detail: '',
                      icon: entry.$3,
                      selected: current.themeMode == entry.$1,
                      onTap: () => current.setThemeMode(entry.$1),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}
