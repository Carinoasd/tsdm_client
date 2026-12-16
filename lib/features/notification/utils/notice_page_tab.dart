import 'package:flutter/foundation.dart';

/// The tabs of the notice page, in their order.
enum NoticePageTab {
  /// Notices (提醒).
  notice,

  /// Private messages (私人消息).
  personalMessage,

  /// Broadcast messages (公共消息).
  broadcastMessage
  ;

  /// The tab named [name] (its `name`), null for none or a name this version does not know (a link typed by hand, a
  /// payload of a newer version).
  static NoticePageTab? named(String? name) => name == null ? null : values.asNameMap()[name];
}

/// Name of the query parameter naming the tab to open on (its `name`): the one of the notice page opened above other
/// pages (`ScreenPaths.rootNotice`) and the one of the payload of a notification (`LocalNoticeKeys`).
const noticePageTabKey = 'tab';

/// The tab of the only kind of item counted, null when none or more than one kind is counted: a notice page opened for
/// what the counts announce shows that tab, or stays on the tab it shows.
NoticePageTab? noticePageTabOfCounts({
  required int notice,
  required int personalMessage,
  required int broadcastMessage,
}) => switch ((notice > 0, personalMessage > 0, broadcastMessage > 0)) {
  (true, false, false) => NoticePageTab.notice,
  (false, true, false) => NoticePageTab.personalMessage,
  (false, false, true) => NoticePageTab.broadcastMessage,
  _ => null,
};

/// The tab of the notice page asked for (the private messages entry of the "me" tab; a tap on a notification, the bell,
/// a shortcut or the home screen widget showing a notice page that is built already, `openNoticePageForTap`), until a
/// notice page shows it.
///
/// A notice page takes the tab asked for when it is built (a page pushed with a tab of its own, `NotificationPage.tab`,
/// takes that one instead), and the later asks while it is the page in front. The tab of the home shell stays built
/// while another tab is selected or a page is open above the shell, and a notice page opened above other pages stays
/// built under the pages pushed above it: such a hidden page leaves the ask to the page in front, or takes it once it
/// comes in front itself. Whichever page shows it sets this back to null.
///
/// The notifications destination of the navigation (the bar, the rail, the drawer) keeps the tab the page shows: it
/// never asks for one.
final noticePageTabRequest = ValueNotifier<NoticePageTab?>(null);
