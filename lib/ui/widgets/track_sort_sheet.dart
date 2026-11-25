import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../models/song.dart';
import '../../services/collection_sort.dart';
import '../apple_theme.dart';

/// What the sheet hands back: a new view of the same saved list.
///
/// Nothing here is persisted. Sorting and filtering are a way of looking at a
/// collection, not a change to it, so the choice lives as long as the screen.
class TrackView {
  const TrackView({this.sort = TrackSort.custom, this.query = ''});

  final TrackSort sort;
  final String query;

  bool get isDefault => sort == TrackSort.custom && query.trim().isEmpty;
}

/// Opens the sort & filter sheet for [songs] and returns the picked view.
///
/// [allowCustom] is false for lists the user cannot rearrange (network
/// playlists, imports), so "Custom" would only be a no-op pill.
Future<TrackView?> showTrackSortSheet(
  BuildContext context, {
  required List<Song> songs,
  required TrackView view,
  required bool allowCustom,
}) {
  return showCupertinoModalPopup<TrackView>(
    context: context,
    builder: (_) =>
        _TrackSortSheet(songs: songs, view: view, allowCustom: allowCustom),
  );
}

class _TrackSortSheet extends StatefulWidget {
  const _TrackSortSheet({
    required this.songs,
    required this.view,
    required this.allowCustom,
  });

  final List<Song> songs;
  final TrackView view;
  final bool allowCustom;

  @override
  State<_TrackSortSheet> createState() => _TrackSortSheetState();
}

class _TrackSortSheetState extends State<_TrackSortSheet> {
  late TrackSort _sort = widget.view.sort;
  late final TextEditingController _query = TextEditingController(
    text: widget.view.query,
  );

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Iterable<TrackOrder> get _orders => widget.allowCustom
      ? TrackOrder.values
      : TrackOrder.values.where((o) => o != TrackOrder.added);

  void _pick(TrackOrder order) {
    // A saved order has no direction to speak of until it is sorted by
    // something, so keep the direction the listener already chose.
    setState(() => _sort = _sort.select(order));
  }

  void _flip() => setState(() => _sort = _sort.flip());

  void _reset() {
    HapticFeedback.selectionClick();
    setState(() {
      _sort = TrackSort.custom;
      _query.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final matched = filterSongs(widget.songs, _query.text).length;
    final filtering = _query.text.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: AppleColors.groupedElevatedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Sort & Filter',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppleText.title3(context),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 32),
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(TrackView(sort: _sort, query: _query.text)),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 4),
                child: CupertinoSearchTextField(
                  controller: _query,
                  placeholder: 'Title, artist or album',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              _Section(
                title: 'Sort By',
                trailing: _sort.isCustom && !filtering
                    ? null
                    : _TinyButton(label: 'Reset', onTap: _reset),
                children: [
                  for (final order in _orders)
                    _Choice(
                      label: order.label,
                      selected: _sort.order == order,
                      onTap: () => _pick(order),
                    ),
                ],
              ),
              _Section(
                title: 'Direction',
                children: [
                  _Choice(
                    label: 'Ascending',
                    selected: _sort.ascending,
                    onTap: () {
                      if (!_sort.ascending) _flip();
                    },
                  ),
                  _Choice(
                    label: 'Descending',
                    selected: !_sort.ascending,
                    onTap: () {
                      if (_sort.ascending) _flip();
                    },
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
                child: Text(
                  filtering
                      ? '$matched of ${widget.songs.length} songs match'
                      : '${widget.songs.length} songs',
                  style: AppleText.caption2(
                    context,
                  ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) => Center(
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

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.trailing});

  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              title.toUpperCase(),
              style: AppleText.caption2(context).copyWith(
                color: AppleColors.secondaryLabelOf(context),
                letterSpacing: 0.6,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            if (trailing != null) trailing!,
          ],
        ),
        const SizedBox(height: 9),
        Wrap(spacing: 8, runSpacing: 8, children: children),
      ],
    ),
  );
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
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

class _TinyButton extends StatelessWidget {
  const _TinyButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: EdgeInsets.zero,
    minimumSize: Size.zero,
    pressedOpacity: 0.4,
    onPressed: onTap,
    child: Text(
      label,
      style: AppleText.caption(context).copyWith(
        color: AppleColors.brandOf(context),
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
