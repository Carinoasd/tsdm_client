import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/local_notice/tap.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/utils/notice_page_tab.dart';
import 'package:tsdm_client/features/shortcuts/models/app_shortcut.dart';
import 'package:tsdm_client/features/shortcuts/repository/app_shortcuts_channel.dart';
import 'package:tsdm_client/features/shortcuts/utils/app_shortcut_action.dart';
import 'package:tsdm_client/features/shortcuts/utils/checkin_when_verified.dart';
import 'package:tsdm_client/features/shortcuts/utils/pin_to_home.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_toast.dart';

/// Carries out the shortcuts of a long press on the app icon and the taps on the home screen widget (Android, iOS).
///
/// Lives under the app's providers and draws nothing. The shortcut the app was started with is carried out after the
/// first frame, when the router shows its first page; a shortcut tapped while the app runs is carried out as it comes.
/// The account in use decides between the page and the login ([decideAppShortcut]); the stored session counts, as it
/// does for a notification tap: at a cold start the homepage has its first frame before the login is verified. The
/// check-in itself waits for that verification ([startCheckinWhenVerified]).
///
/// On Android it also keeps [PinToHome.supported] told (forums and threads pinned to the home screen). A pinned one
/// coming on another platform (a `tsdm://shortcut/thread-…` link a web page opened on iOS) is ignored: no other
/// platform pins them.
class AppShortcutsWatcher extends StatefulWidget {
  /// Constructor.
  const AppShortcutsWatcher({super.key});

  @override
  State<AppShortcutsWatcher> createState() => _AppShortcutsWatcherState();
}

class _AppShortcutsWatcherState extends State<AppShortcutsWatcher> with LoggerMixin {
  final _channel = const AppShortcutsChannel();

  /// Whether the platform hands shortcuts over: the icon's shortcuts and the widget, on Android and iOS.
  static final bool _supported = isAndroid || isIOS;

  /// Whether a check-in shortcut is waiting for the login check: another one meanwhile is the same wish.
  var _checkinWaiting = false;

  /// Asks again whether the launcher pins shortcuts each time the app comes back to the front (Android).
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    if (!_supported) {
      return;
    }
    _channel.listenRequests(_run);
    if (isAndroid) {
      _lifecycle = AppLifecycleListener(onResume: () => unawaited(PinToHome.refresh(channel: _channel)));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Asked first: answered before the shortcut the app was started with, whose page then knows it.
      unawaited(PinToHome.refresh(channel: _channel));
      final shortcut = await _channel.initialRequest();
      if (shortcut != null && mounted) {
        _run(shortcut);
      }
    });
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    if (_supported) {
      _channel.dispose();
    }
    super.dispose();
  }

  void _run(AppShortcutRequest request) {
    if (!mounted) {
      return;
    }
    unawaited(
      runAppShortcut(context, router, request, hasPopup: () => popupRouteObserver.hasPopupRoute, checkin: _checkin),
    );
  }

  void _checkin() {
    if (_checkinWaiting) {
      return;
    }
    _checkinWaiting = true;
    unawaited(_checkinWhenVerified().whenComplete(() => _checkinWaiting = false));
  }

  Future<void> _checkinWhenVerified() async {
    final auth = context.repo<AuthenticationRepository>();
    final bloc = context.read<CheckinBloc>();
    final uid = auth.effectiveCurrentUid;
    // The last the storage told of the session of [uid] before the answer: expired, the login form gets its name.
    var expired = false;
    final outcome = await startCheckinWhenVerified(
      verified: () => auth.currentUser != null,
      status: auth.status,
      // The homepage records the guest page it got for an expired session here, without a status (issue #25).
      expired: getIt.get<StorageProvider>().watchExpiredSessionUids().map((uids) => expired = uids.contains(uid)),
      start: () => bloc.add(const CheckinRequested()),
    );
    info('app shortcut checkin: ${outcome.name}');
    if (!mounted) {
      return;
    }
    switch (outcome) {
      case ShortcutCheckinOutcome.started:
        break;
      case ShortcutCheckinOutcome.notAuthed:
        // The login action never starts a check-in: the callback is not called. The form gets the name of the account
        // in use when it is the one found expired, not after a logout.
        performAppShortcut(
          router,
          AppShortcutLogin(username: expiredLoginName(auth.effectiveCurrentUser, expiredUid: expired ? uid : null)),
          hasPopup: popupRouteObserver.hasPopupRoute,
          checkin: () {},
        );
      case ShortcutCheckinOutcome.timedOut:
        showSnackBar(context: context, message: context.t.appShortcuts.checkinNotVerified);
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Carry out [request] from [context], under the app's providers, on [router]: what [AppShortcutsWatcher] does with a
/// shortcut of the app icon or a tap on the home screen widget. [hasPopup] tells whether a dialog or sheet is open when
/// the action is carried out; [checkin] starts the check-in.
///
/// The notices open on the tab of the only kind with unread items: the counters of the app tell it
/// ([noticePageTabOfUnread]) once counts were published in this run ([NotificationInfoRepository.countsPublished]).
/// Before that (a cold start from the widget or the shortcut, the login not verified yet and nothing synced) the
/// unread items stored for the account in use tell it ([countUnreadNotification]), counted the way the background
/// message service counts them for the widget. The page opens on that tab or on none, never on one asked for later
/// through [noticePageTabRequest]: by then the member may have moved on.
Future<void> runAppShortcut(
  BuildContext context,
  GoRouter router,
  AppShortcutRequest request, {
  required bool Function() hasPopup,
  required VoidCallback checkin,
}) async {
  final (:shortcut, :external) = request;
  if (shortcut is PinnedShortcut && !isAndroid) {
    talker.warning('ignored pinned shortcut ${shortcut.id} off Android');
    return;
  }
  final uid = context.repo<AuthenticationRepository>().effectiveCurrentUid;
  final action = decideAppShortcut(shortcut, loggedIn: uid != null, external: external);
  talker.info(
    'app shortcut ${shortcut.id}${external ? ' (link)' : ''}: ${action.runtimeType}, top=${routerTopLocation(router)}',
  );
  NoticePageTab? noticeTab;
  if (action is AppShortcutNotice) {
    final counts = context.readOrNull<NotificationInfoRepository>();
    if (uid == null || counts == null || counts.countsPublished || !getIt.isRegistered<StorageProvider>()) {
      noticeTab = noticePageTabOfUnread(context);
    } else {
      noticeTab = await _noticeTabOfStored(getIt.get<StorageProvider>(), uid);
      if (!context.mounted) {
        return;
      }
    }
  }
  performAppShortcut(router, action, hasPopup: hasPopup(), checkin: checkin, noticeTab: noticeTab);
}

/// The tab of the only kind with unread items stored for account [uid] in [storage], null when none or several, or when
/// they can not be read: the page then opens on the tab it shows.
Future<NoticePageTab?> _noticeTabOfStored(StorageProvider storage, int uid) async {
  try {
    final unread = await countUnreadNotification(storage: storage, uid: uid);
    return noticePageTabOfCounts(
      notice: unread.notice,
      personalMessage: unread.personalMessage,
      broadcastMessage: unread.broadcastMessage,
    );
  } on Object catch (e) {
    talker.warning('app shortcut: unread items not counted: ${e.runtimeType}');
    return null;
  }
}
