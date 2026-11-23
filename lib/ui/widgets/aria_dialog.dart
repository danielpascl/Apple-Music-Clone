import 'package:flutter/cupertino.dart';

import '../apple_theme.dart';

/// A Cupertino-styled alert that does not grow a scrollbar.
///
/// `CupertinoAlertDialog` always wraps its content in a `CupertinoScrollbar`,
/// which paints a thumb across short content as soon as the dialog is measured
/// or nudged. These dialogs own their layout instead: the body only scrolls
/// when it genuinely exceeds the available height, and the action row is
/// always pinned below it.
Future<T?> showAriaDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,
  required List<AriaDialogAction> actions,
  bool barrierDismissible = true,
}) {
  return showCupertinoDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (_) => AriaDialog<T>(
      title: title,
      message: message,
      content: content,
      actions: actions,
    ),
  );
}

/// One button in the dialog's action row.
class AriaDialogAction {
  const AriaDialogAction({
    required this.label,
    this.onPressed,
    this.isDefaultAction = false,
    this.isDestructiveAction = false,
  });

  final String label;

  /// Runs with the dialog's own context, so `Navigator.of(context).pop(value)`
  /// pops the dialog and not the page beneath it. Leave null to just dismiss.
  final void Function(BuildContext context)? onPressed;
  final bool isDefaultAction;
  final bool isDestructiveAction;
}

class AriaDialog<T> extends StatelessWidget {
  const AriaDialog({
    super.key,
    required this.title,
    this.message,
    this.content,
    required this.actions,
  });

  final String title;
  final String? message;
  final Widget? content;
  final List<AriaDialogAction> actions;

  static const _width = 270.0;
  static const _edgePadding = 10.0;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: AppleText.headline(context).copyWith(fontSize: 17),
          ),
        ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              message!,
              textAlign: TextAlign.center,
              style: AppleText.footnote(context).copyWith(fontSize: 13),
            ),
          ),
        if (content != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: content,
          ),
        const SizedBox(height: 18),
      ],
    );

    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final maxHeight = size.height - 2 * _edgePadding - viewInsets.vertical;
    final maxBody = maxHeight * 0.8;

    // A dialog route hands its builder a full-screen tight box, so the surface
    // has to centre itself; without this it lands in the top-left corner.
    return AnimatedPadding(
      padding:
          viewInsets + const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      child: MediaQuery.removeViewInsets(
        removeLeft: true,
        removeTop: true,
        removeRight: true,
        removeBottom: true,
        context: context,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: _edgePadding),
            child: CupertinoUserInterfaceLevel(
              data: CupertinoUserInterfaceLevelData.elevated,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: _width,
                  maxWidth: _width,
                  maxHeight: maxHeight,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppleColors.groupedElevatedOf(context),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            physics: const ClampingScrollPhysics(),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxHeight: maxBody),
                              child: body,
                            ),
                          ),
                        ),
                        if (actions.isNotEmpty) _ActionRow(actions: actions),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.actions});

  final List<AriaDialogAction> actions;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(height: 0.5, color: AppleColors.separatorOf(context)),
        // A stacked layout reads better than three cramped columns, and it is
        // what iOS itself does once the labels are longer than a word.
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0)
            Container(height: 0.5, color: AppleColors.separatorOf(context)),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            borderRadius: BorderRadius.zero,
            onPressed: () => _run(context, actions[i]),
            child: SizedBox(
              height: 44,
              width: double.infinity,
              child: Center(
                child: Text(
                  actions[i].label,
                  style: AppleText.body(context).copyWith(
                    fontSize: 17,
                    color: actions[i].isDestructiveAction
                        ? const Color(0xFFFF3B30)
                        : actions[i].isDefaultAction
                        ? AppleColors.brandOf(context)
                        : AppleColors.labelOf(context),
                    fontWeight: actions[i].isDefaultAction
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _run(BuildContext context, AriaDialogAction action) {
    final onPressed = action.onPressed;
    if (onPressed != null) {
      onPressed(context);
      return;
    }
    Navigator.of(context).pop();
  }
}
