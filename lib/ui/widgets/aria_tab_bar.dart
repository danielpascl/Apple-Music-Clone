import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../apple_theme.dart';

/// Apple Music's floating tab bar.
///
/// Every tab shows its glyph *and* its label, laid out inside one translucent
/// capsule that hovers above the home indicator. The selected item is tinted
/// with the brand colour instead of being filled, which is how the current
/// Apple Music renders it.
class AriaTabBar extends StatelessWidget {
  const AriaTabBar({
    super.key,
    required this.currentIndex,
    required this.onSelect,
    this.items = defaultItems,
  });

  static const defaultItems = <AriaTabItem>[
    AriaTabItem(
      label: 'Home',
      icon: CupertinoIcons.house,
      activeIcon: CupertinoIcons.house_fill,
    ),
    AriaTabItem(
      label: 'New',
      icon: CupertinoIcons.sparkles,
      activeIcon: CupertinoIcons.sparkles,
    ),
    AriaTabItem(
      label: 'Radio',
      icon: CupertinoIcons.dot_radiowaves_left_right,
      activeIcon: CupertinoIcons.dot_radiowaves_left_right,
    ),
    AriaTabItem(
      label: 'Library',
      icon: CupertinoIcons.music_albums,
      activeIcon: CupertinoIcons.music_albums_fill,
    ),
    AriaTabItem(
      label: 'Search',
      icon: CupertinoIcons.search,
      activeIcon: CupertinoIcons.search,
    ),
  ];

  final int currentIndex;
  final ValueChanged<int> onSelect;
  final List<AriaTabItem> items;

  @override
  Widget build(BuildContext context) {
    final active = AppleColors.brandOf(context);
    // Idle labels sit on a translucent capsule above busy artwork, so they use
    // a stronger tint than plain secondaryLabel to stay legible.
    final idle = context.isDark
        ? const Color(0xFFE8E8ED).withValues(alpha: 0.82)
        : const Color(0xFF2C2C33).withValues(alpha: 0.78);
    final dark = context.isDark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            height: 62,
            decoration: BoxDecoration(
              // Opaque enough that labels never compete with the artwork
              // scrolling underneath, translucent enough to read as glass.
              color: dark
                  ? const Color(0xFF16161A).withValues(alpha: 0.9)
                  : const Color(0xFFFAFAFC).withValues(alpha: 0.93),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: dark ? const Color(0x1FFFFFFF) : const Color(0x14000000),
              ),
            ),
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _TabSlot(
                      item: items[i],
                      selected: i == currentIndex,
                      activeColor: active,
                      idleColor: idle,
                      onTap: () {
                        if (i == currentIndex) return;
                        HapticFeedback.selectionClick();
                        onSelect(i);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabSlot extends StatelessWidget {
  const _TabSlot({
    required this.item,
    required this.selected,
    required this.activeColor,
    required this.idleColor,
    required this.onTap,
  });

  final AriaTabItem item;
  final bool selected;
  final Color activeColor;
  final Color idleColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tint = selected ? activeColor : idleColor;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.expand(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? item.activeIcon : item.icon, size: 23, color: tint),
            const SizedBox(height: 3),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                letterSpacing: -0.1,
                color: tint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AriaTabItem {
  const AriaTabItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}
