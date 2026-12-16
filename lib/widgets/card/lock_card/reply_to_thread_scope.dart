import 'package:flutter/widgets.dart';

/// Gives the content of a floor below the way to open the reply to the thread ([onReplyToThread]), which a part hidden
/// until the account replies offers (`LockedCard`).
///
/// The content is munched once and its widgets are kept, in the thread page's cache too (`MunchedHtml`, `MunchCache`),
/// then shown by the next widget showing the same floor: a card in it cannot be handed a callback when it is built, it
/// takes the one of the floor showing it now. Null where the account cannot reply now (a closed thread, no reply form,
/// a guest, a floor read back offline) and on a page other than the thread's (a notice); content shown outside a floor
/// (the floor shared as a picture) has no scope at all.
class ReplyToThreadScope extends InheritedWidget {
  /// Constructor.
  const ReplyToThreadScope({required this.onReplyToThread, required super.child, super.key});

  /// Open the reply to the thread; null where the account cannot reply now.
  final VoidCallback? onReplyToThread;

  /// The reply of the floor above [context], null without one.
  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReplyToThreadScope>()?.onReplyToThread;

  @override
  bool updateShouldNotify(ReplyToThreadScope oldWidget) => onReplyToThread != oldWidget.onReplyToThread;
}
