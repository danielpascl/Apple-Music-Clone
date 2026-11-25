import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_settings.dart';
import '../../services/lastfm_scrobbler.dart';
import '../../services/scrobble_service.dart';
import '../apple_theme.dart';

/// Opens the scrobbling sheet: ListenBrainz and Last.fm in one place.
Future<void> showScrobbleOptions(BuildContext context) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (_) => const _ScrobbleSheet(),
  );
}

class _ScrobbleSheet extends StatefulWidget {
  const _ScrobbleSheet();

  @override
  State<_ScrobbleSheet> createState() => _ScrobbleSheetState();
}

class _ScrobbleSheetState extends State<_ScrobbleSheet> {
  final _tokenField = TextEditingController();
  final _apiKeyField = TextEditingController();
  final _secretField = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _tokenField.dispose();
    _apiKeyField.dispose();
    _secretField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final service = context.watch<ScrobbleService>();

    return Container(
      decoration: BoxDecoration(
        color: AppleColors.groupedElevatedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.only(bottom: 12),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
                child: Row(
                  children: [
                    Text('Scrobbling', style: AppleText.title3(context)),
                    const Spacer(),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 32),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Done',
                        style: AppleText.callout(context).copyWith(
                          color: AppleColors.brandOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              _Section(
                title: 'ListenBrainz',
                footnote: _listenBrainzFootnote(settings, service),
                children: [
                  _Field(
                    controller: _tokenField,
                    hint: 'Paste your user token',
                    obscured: true,
                    onSubmitted: _saveListenBrainz,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Choice(
                        label: 'Save token',
                        selected: false,
                        onTap: _saveListenBrainz,
                      ),
                      if (settings.listenBrainzToken.isNotEmpty)
                        _Choice(
                          label: settings.listenBrainzEnabled
                              ? 'Turn off'
                              : 'Turn on',
                          selected: settings.listenBrainzEnabled,
                          onTap: () => settings.setListenBrainzEnabled(
                            !settings.listenBrainzEnabled,
                          ),
                        ),
                      if (settings.listenBrainzToken.isNotEmpty)
                        _Choice(
                          label: 'Remove',
                          selected: false,
                          onTap: () => settings.setListenBrainzToken(''),
                        ),
                    ],
                  ),
                ],
              ),

              _Section(
                title: 'Last.fm',
                footnote: _lastfmFootnote(settings, service),
                children: [
                  _Field(
                    controller: _apiKeyField,
                    hint: 'API key',
                    onSubmitted: _saveLastfmCredentials,
                  ),
                  _Field(
                    controller: _secretField,
                    hint: 'Shared secret',
                    obscured: true,
                    onSubmitted: _saveLastfmCredentials,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Choice(
                        label: 'Save credentials',
                        selected: false,
                        onTap: _saveLastfmCredentials,
                      ),
                      if (settings.lastfmApiKey.isNotEmpty &&
                          settings.lastfmSecret.isNotEmpty &&
                          settings.lastfmSession.isEmpty)
                        _Choice(
                          label: _busy ? 'Waiting…' : 'Connect account',
                          selected: false,
                          onTap: _connectLastfm,
                        ),
                      if (settings.lastfmSession.isNotEmpty)
                        _Choice(
                          label: settings.lastfmEnabled
                              ? 'Turn off'
                              : 'Turn on',
                          selected: settings.lastfmEnabled,
                          onTap: () => settings.setLastfmEnabled(
                            !settings.lastfmEnabled,
                          ),
                        ),
                      if (settings.lastfmSession.isNotEmpty)
                        _Choice(
                          label: 'Disconnect',
                          selected: false,
                          onTap: () => settings.setLastfmSession(''),
                        ),
                    ],
                  ),
                ],
              ),

              _Section(
                title: 'Now Playing',
                footnote:
                    'Broadcast the track as soon as it starts, before it '
                    'counts as a listen.',
                children: [
                  _Choice(
                    label: settings.scrobbleNowPlaying ? 'On' : 'Off',
                    selected: settings.scrobbleNowPlaying,
                    onTap: () => settings.setScrobbleNowPlaying(
                      !settings.scrobbleNowPlaying,
                    ),
                  ),
                ],
              ),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
                  child: Text(
                    _error!,
                    style: AppleText.caption2(context).copyWith(
                      color: CupertinoColors.systemRed.resolveFrom(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _saveListenBrainz() {
    final token = _tokenField.text.trim();
    if (token.isEmpty) return;
    final settings = context.read<AppSettings>();
    settings.setListenBrainzToken(token);
    settings.setListenBrainzEnabled(true);
    _tokenField.clear();
    HapticFeedback.selectionClick();
  }

  void _saveLastfmCredentials() {
    final key = _apiKeyField.text.trim();
    final secret = _secretField.text.trim();
    if (key.isEmpty || secret.isEmpty) {
      setState(() => _error = 'Both the key and the secret are needed.');
      return;
    }
    context.read<AppSettings>().setLastfmCredentials(
      apiKey: key,
      secret: secret,
    );
    _apiKeyField.clear();
    _secretField.clear();
    setState(() => _error = null);
    HapticFeedback.selectionClick();
  }

  /// Runs the Last.fm web authorisation flow: ask for a request token, send the
  /// listener to the approval page, then trade the token for a session key.
  ///
  /// The approval happens in a browser, so the token is polled rather than
  /// captured by a redirect: the app has no URL scheme registered with Last.fm.
  Future<void> _connectLastfm() async {
    final scrobbler = context.read<ScrobbleService>().lastfm;
    if (scrobbler == null) return;
    final apiKey = context.read<AppSettings>().lastfmApiKey;
    final settings = context.read<AppSettings>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await scrobbler.requestToken();
      if (token == null) {
        setState(() => _error = 'Last.fm refused the request. Check the key.');
        return;
      }
      final opened = await launchUrl(
        LastfmScrobbler.authUri(apiKey, token),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        setState(() => _error = 'Could not open the browser to authorise.');
        return;
      }
      // The listener has to approve in the browser first; this gives them a
      // window to do it, then asks once.
      await Future<void>.delayed(const Duration(seconds: 20));
      if (!mounted) return;
      final session = await scrobbler.createSession(token);
      if (!mounted) return;
      if (session == null) {
        setState(
          () => _error = 'Not authorised yet. Try Connect again once approved.',
        );
        return;
      }
      await settings.setLastfmSession(session);
      await settings.setLastfmEnabled(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _listenBrainzFootnote(
    AppSettings settings,
    ScrobbleService service,
  ) {
    if (settings.listenBrainzToken.isEmpty) {
      return 'Create a token at listenbrainz.org/settings, then paste it here.';
    }
    if (!settings.listenBrainzEnabled) return 'Token saved, currently off.';
    final status = service.status;
    if (status != null) return status;
    return service.pendingCount == 0
        ? 'Connected.'
        : 'Connected · ${service.pendingCount} waiting to send.';
  }

  static String _lastfmFootnote(AppSettings settings, ScrobbleService service) {
    if (settings.lastfmApiKey.isEmpty) {
      return 'Aria has no Last.fm application key of its own, so scrobbling '
          'stays off until you add yours from last.fm/api/account/create.';
    }
    if (settings.lastfmSession.isEmpty) {
      return 'Credentials saved. Connect your account to start scrobbling.';
    }
    if (!settings.lastfmEnabled) return 'Account connected, currently off.';
    final status = service.status;
    return status ?? 'Connected.';
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 10),
        width: 36,
        height: 5,
        decoration: BoxDecoration(
          color: AppleColors.quaternaryLabelOf(context),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.footnote});

  final String title;
  final List<Widget> children;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: AppleText.caption2(context).copyWith(
              color: AppleColors.secondaryLabelOf(context),
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 9),
          for (final child in children) ...[child, const SizedBox(height: 8)],
          if (footnote != null)
            Text(
              footnote!,
              style: AppleText.caption2(
                context,
              ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
            ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    required this.onSubmitted,
    this.obscured = false,
  });

  final TextEditingController controller;
  final String hint;
  final VoidCallback onSubmitted;
  final bool obscured;

  @override
  Widget build(BuildContext context) {
    return CupertinoTextField(
      controller: controller,
      placeholder: hint,
      obscureText: obscured,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => onSubmitted(),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      placeholderStyle: AppleText.subhead(
        context,
      ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
      style: AppleText.subhead(context),
      decoration: BoxDecoration(
        color: AppleColors.fillOf(context),
        borderRadius: BorderRadius.circular(12),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = AppleColors.brandOf(context);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? brand.withValues(alpha: 0.16)
              : AppleColors.fillOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? brand.withValues(alpha: 0.55)
                : const Color(0x00000000),
          ),
        ),
        child: Text(
          label,
          style: AppleText.subhead(context).copyWith(
            color: selected ? brand : AppleColors.labelOf(context),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
