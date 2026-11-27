import 'package:flutter/cupertino.dart';

import '../../models/collection.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/shelves.dart';

/// A "See All" page that resolves a shelf into a two-column grid of covers.
///
/// Artist discography pages list every release in one flat grid, so the loader
/// is passed in rather than the items: the grid stays scrollable while the
/// request is still in flight.
class ShelfGridScreen extends StatefulWidget {
  const ShelfGridScreen({super.key, required this.title, required this.load});

  final String title;
  final Future<List<Collection>> Function() load;

  @override
  State<ShelfGridScreen> createState() => _ShelfGridScreenState();
}

class _ShelfGridScreenState extends State<ShelfGridScreen> {
  List<Collection>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await widget.load();
      if (!mounted) return;
      setState(() => _items = items);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Couldn\'t load these releases.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            previousPageTitle: 'Back',
            largeTitle: Text(widget.title),
          ),
          if (_error != null && items == null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else if (items == null)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.music_note_list,
                title: 'Nothing here yet',
              ),
            )
          else
            _Grid(items: items),
          SliverToBoxAdapter(
            child: SizedBox(height: context.overlayInset + 24),
          ),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.items});

  final List<Collection> items;

  @override
  Widget build(BuildContext context) {
    const spacing = 12.0;
    final width = MediaQuery.sizeOf(context).width;
    final tile = (width - 32 - spacing) / 2;

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 16,
          crossAxisSpacing: spacing,
          // Cover plus the two caption lines [CollectionCard] draws under it.
          childAspectRatio: 0.72,
        ),
        delegate: SliverChildBuilderDelegate((context, i) {
          final item = items[i];
          return CollectionCard(
            collection: item,
            size: tile,
            onTap: () => openCollection(context, item),
          );
        }, childCount: items.length),
      ),
    );
  }
}
