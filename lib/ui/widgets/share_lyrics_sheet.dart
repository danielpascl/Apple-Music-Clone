import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/song.dart';
import '../../services/lyrics_share.dart';
import '../apple_theme.dart';
import '../artwork_source.dart';

/// Optional sink used by tests to inspect what would be handed to the platform
/// share sheet. Null uses `share_plus` directly.
typedef LyricsShareInvoker =
    void Function({
      required Song song,
      required String text,
      required Uint8List imageBytes,
      Rect? sharePositionOrigin,
    });

/// Platform share parameters for a rendered lyrics card.
///
/// Kept separate from the capture so the iPad/Mac anchor can be checked
/// without waiting on image rendering in widget tests.
ShareParams lyricsShareParams({
  required Song song,
  required XFile image,
  Rect? sharePositionOrigin,
}) {
  return ShareParams(
    files: [image],
    text: '${song.title} · ${song.artist}',
    sharePositionOrigin: sharePositionOrigin,
  );
}

/// Opens the share sheet for [lines], picking up to three of them.
///
/// Sharing used to photograph the whole song. Spotify and YouTube Music both
/// let the listener pick a verse instead, which is the only reason anyone
/// shares lyrics in the first place: a card of forty lines is unreadable at the
/// size a story displays it.
Future<void> showShareLyrics(
  BuildContext context, {
  required Song song,
  required List<String> lines,
  required String attribution,
  int? initialIndex,
  Rect? sharePositionOrigin,
  LyricsShareInvoker? shareInvoker,
}) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (_) => ShareLyricsSheet(
      song: song,
      lines: lines,
      attribution: attribution,
      initialIndex: initialIndex,
      sharePositionOrigin: sharePositionOrigin,
      shareInvoker: shareInvoker,
    ),
  );
}

/// Line picker and card preview, in one sheet.
class ShareLyricsSheet extends StatefulWidget {
  const ShareLyricsSheet({
    super.key,
    required this.song,
    required this.lines,
    required this.attribution,
    this.initialIndex,
    this.sharePositionOrigin,
    this.shareInvoker,
  });

  final Song song;
  final List<String> lines;
  final String attribution;

  /// Line to pre-select, normally the one being sung when share was tapped.
  final int? initialIndex;

  /// Anchor for the iPad/Mac share popover, in global coordinates.
  final Rect? sharePositionOrigin;

  /// Test seam; production leaves this null and shares through `share_plus`.
  final LyricsShareInvoker? shareInvoker;

  @override
  State<ShareLyricsSheet> createState() => _ShareLyricsSheetState();
}

class _ShareLyricsSheetState extends State<ShareLyricsSheet> {
  late final _selection = LyricsShareSelection(
    initial:
        (widget.initialIndex ?? -1) >= 0 &&
            (widget.initialIndex ?? -1) < widget.lines.length
        ? widget.initialIndex
        : null,
  );

  late final _scroll = ScrollController(
    initialScrollOffset: _offsetFor(widget.initialIndex),
  );

  /// Height of a tappable row and of a blank spacer, matching [_PickerRow] and
  /// the `SizedBox` the list builds for a gap.
  static const _rowExtent = 55.0;
  static const _gapExtent = 14.0;

  /// Where the list has to start so the preselected line is on screen.
  ///
  /// Summed rather than multiplied because blank lines are shorter than real
  /// ones, so the position drifts from a plain `index * height` guess.
  double _offsetFor(int? index) {
    if (index == null || index <= 0) return 0;
    final upTo = index.clamp(0, widget.lines.length);
    var y = 0.0;
    for (var i = 0; i < upTo; i++) {
      y += widget.lines[i].trim().isEmpty ? _gapExtent : _rowExtent;
    }
    // Keep a row of context above the pick so it does not sit on the edge.
    return (y - _rowExtent).clamp(0.0, double.infinity);
  }

  bool _preview = false;
  bool _busy = false;
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _resolveTint();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Seeds the card from the artwork so the shared image carries the song's own
  /// colour instead of a fixed gradient every card would share.
  Future<void> _resolveTint() async {
    if (widget.song.imageUrl.isEmpty) return;
    final provider = artworkImageProvider(widget.song.imageUrl);
    if (provider == null) return;
    final tint = await ArtworkPalette.of(provider, Brightness.dark);
    if (!mounted) return;
    setState(() => _tint = tint);
  }

  void _limitReached() {
    // Nothing visible happens when a fourth line is tapped, so the sheet has to
    // say why rather than appear to ignore the tap.
    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('Three lines at most'),
        content: Text(
          'A card holds up to ${LyricsShareSelection.maxLines} consecutive '
          'lines so the words still read as a verse.',
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _share(List<String> picked) async {
    if (_busy) return;
    setState(() => _busy = true);

    // The card is mounted off-screen only for as long as it takes to photograph
    // it: keeping a second copy of the words in the tree would make the sheet's
    // own text ambiguous to find and to read out.
    final overlay = Overlay.of(context);
    final key = GlobalKey();
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: -4000,
        top: 0,
        child: RepaintBoundary(
          key: key,
          child: ShareLyricsCard(
            song: widget.song,
            lines: picked,
            attribution: widget.attribution,
            tint: _tint,
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = key.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return;

      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;

      final invoker = widget.shareInvoker;
      if (invoker != null) {
        invoker(
          song: widget.song,
          text: '${widget.song.title} · ${widget.song.artist}',
          imageBytes: data.buffer.asUint8List(),
          sharePositionOrigin: widget.sharePositionOrigin,
        );
        return;
      }

      final bytes = data.buffer.asUint8List();
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}aria-lyrics.png',
      );
      await file.writeAsBytes(bytes);
      await SharePlus.instance.share(
        lyricsShareParams(
          song: widget.song,
          image: XFile(file.path, mimeType: 'image/png'),
          sharePositionOrigin: widget.sharePositionOrigin,
        ),
      );
    } catch (_) {
      // A device with no share target should not see an error for a
      // convenience action.
    } finally {
      entry.remove();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = _selection.linesOf(widget.lines);

    return Container(
      decoration: BoxDecoration(
        color: AppleColors.groupedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Header(
              title: _preview ? 'Share Lyrics' : 'Select Lyrics',
              subtitle: _preview
                  ? null
                  : _selection.isEmpty
                  ? 'Tap a line to start'
                  : _selection.count == 1
                  ? '1 line selected'
                  : '${_selection.count} lines selected',
              onClose: () {
                if (_preview) {
                  setState(() => _preview = false);
                } else {
                  Navigator.of(context).pop();
                }
              },
            ),
            if (_preview)
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Column(
                    children: [
                      // The card is a fixed 340 dp because it is photographed;
                      // a narrow phone scales the preview down instead of
                      // cropping the card it is about to share.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ShareLyricsCard(
                          song: widget.song,
                          lines: picked,
                          attribution: widget.attribution,
                          tint: _tint,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _Pill(
                            label: 'Back',
                            outlined: true,
                            onPressed: () => setState(() => _preview = false),
                          ),
                          const SizedBox(width: 12),
                          _Pill(
                            label: _busy ? 'Sharing…' : 'Share',
                            onPressed: _busy ? null : () => _share(picked),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Flexible(
                child: ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                  itemCount: widget.lines.length,
                  itemBuilder: (context, index) {
                    final text = widget.lines[index].trim();
                    // Blank lines stay in the list so an index here means the
                    // same thing it means everywhere else; they render as a
                    // gap instead of an empty tappable row.
                    if (text.isEmpty) return const SizedBox(height: 14);
                    return _PickerRow(
                      text: text,
                      selected: _selection.contains(index),
                      onTap: () => setState(
                        () => _selection.toggle(
                          index,
                          onLimitReached: _limitReached,
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: _Pill(
                  label: 'Continue',
                  onPressed: _selection.isEmpty
                      ? null
                      : () => setState(() => _preview = true),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Chevron on the left, title centred — the layout both reference apps use, so
/// the header reads as a step rather than as a page.
class _Header extends StatelessWidget {
  const _Header({required this.title, this.subtitle, required this.onClose});

  final String title;
  final String? subtitle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
      child: Row(
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(40, 40),
            onPressed: onClose,
            child: Icon(
              CupertinoIcons.chevron_down,
              size: 22,
              color: AppleColors.secondaryLabelOf(context),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Text(title, style: AppleText.headline(context)),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: AppleText.caption(
                      context,
                    ).copyWith(color: AppleColors.secondaryLabelOf(context)),
                  ),
              ],
            ),
          ),
          // Balances the chevron so the title sits on the true centre.
          const SizedBox(width: 40),
        ],
      ),
    );
  }
}

/// One line in the picker.
///
/// A picked line inverts: it fills with the label colour and prints in the
/// surface tint. The fill *is* the state, which is why no checkmark is needed.
class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.text,
    required this.selected,
    required this.onTap,
  });

  final String text;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = AppleColors.labelOf(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? ink : const Color(0x00000000),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 18,
            height: 25 / 18,
            fontWeight: FontWeight.w500,
            color: selected
                ? AppleColors.groupedOf(context)
                : ink.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
  }
}

/// Wrap-width button, not a full-bleed one: a pill reads as "carry on", which
/// is what each step here actually is.
class _Pill extends StatelessWidget {
  const _Pill({required this.label, this.onPressed, this.outlined = false});

  final String label;
  final VoidCallback? onPressed;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final ink = AppleColors.labelOf(context);
    final enabled = onPressed != null;

    return CupertinoButton(
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1 : 0.35,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
          decoration: BoxDecoration(
            color: outlined ? const Color(0x00000000) : ink,
            borderRadius: BorderRadius.circular(24),
            border: outlined
                ? Border.all(color: ink.withValues(alpha: 0.3), width: 1)
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: outlined ? ink : AppleColors.groupedOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

/// The picture that ends up in the share sheet.
///
/// Everything is fixed here on purpose: the card is photographed, so it must not
/// depend on the theme of the device it happens to be rendered on.
class ShareLyricsCard extends StatelessWidget {
  const ShareLyricsCard({
    super.key,
    required this.song,
    required this.lines,
    required this.attribution,
    this.tint,
  });

  final Song song;
  final List<String> lines;
  final String attribution;

  /// Colour drawn from the artwork; a neutral violet until it resolves.
  final Color? tint;

  static const _fallback = Color(0xFF8E2DE2);

  @override
  Widget build(BuildContext context) {
    final base = tint ?? _fallback;
    // A near-white artwork would otherwise leave white type on white; the
    // luminance test picks the ink instead of assuming dark artwork.
    final ink = base.computeLuminance() > 0.5
        ? const Color(0xFF141414)
        : const Color(0xFFFFFFFF);
    final soft = ink.withValues(alpha: 0.70);
    final faint = ink.withValues(alpha: 0.40);

    return Container(
      width: 340,
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        // Not a flat fill: the ramp stops a large block of one colour from
        // reading as a coloured rectangle rather than a designed object.
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [base, Color.lerp(base, const Color(0xFF000000), 0.28)!],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: CachedNetworkImage(
                  imageUrl: song.imageUrl,
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => Container(
                    width: 38,
                    height: 38,
                    color: ink.withValues(alpha: 0.15),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: soft, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 26),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                line,
                style: TextStyle(
                  color: ink,
                  fontSize: 22,
                  height: 30 / 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Text(
                  attribution,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: faint, fontSize: 11),
                ),
              ),
              Text(
                'Aria',
                style: TextStyle(
                  color: faint,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
