import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:rxdart/rxdart.dart' show MergeStream;
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/chat/view/chat_history_page.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_notice/direct_reply_drafts.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/multi_user/bloc/switch_user_bloc.dart';
import 'package:tsdm_client/features/multi_user/utils/switch_account.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/utils/notice_info.dart';
import 'package:tsdm_client/features/notification/utils/notice_page_tab.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/page_stack.dart';
import 'package:tsdm_client/routes/popup_route_observer.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/show_toast.dart';

/// What the app does with a tap on the auto sync notification.
enum LocalNoticeTapAction {
  /// No account in use: the notice page needs a login, stay where we are.
  needLogin,

  /// The notice page is already the page on top (the notifications tab, or the copy opened above other pages), nothing
  /// to open.
  alreadyOnNoticePage,

  /// A notice page opened above other pages ([ScreenPaths.rootNotice]) is under the pages on top, close those to show
  /// it again.
  returnToNoticePage,

  /// The home shell is the only page: show its notifications tab.
  showNoticeTab,

  /// Push the notice page above the page on top ([ScreenPaths.rootNotice]); back returns to that page.
  openNoticePage,

  /// Push the page the notification is about ([LocalNoticeTarget]): the floor of the notice, the conversation.
  openTarget,
}

/// Decide what a tap on the auto sync notification does.
///
/// [topLocation] is the location of the page the router shows on top ([routerTopLocation]). That is the only thing
/// telling whether the notice page is really in front: the location stack kept by `RootLocationCubit` is fed by page
/// enter/leave events and used to drift, so a tap on the homepage was answered "already in the notice page" after the
/// notice page had been left once (GitHub #14).
///
/// [canReturnToNoticePage] tells whether a notice page opened above other pages further down can be shown again
/// ([canReturnToPage]): each tap while reading a thread opened out of the notice page used to push another notice page,
/// piling them up (GitHub #117). [canShowNoticeTab] tells whether the home shell is the only page ([isOnShell]): its
/// notifications tab is shown then. A thread being read is never closed for the notifications: the notice page is
/// pushed above it, and back returns to it.
LocalNoticeTapAction decideLocalNoticeTap({
  required bool loggedIn,
  required String? topLocation,
  bool canReturnToNoticePage = false,
  bool canShowNoticeTab = false,
}) {
  if (!loggedIn) {
    return LocalNoticeTapAction.needLogin;
  }
  if (topLocation == ScreenPaths.notice || topLocation == ScreenPaths.rootNotice) {
    return LocalNoticeTapAction.alreadyOnNoticePage;
  }
  if (canReturnToNoticePage) {
    return LocalNoticeTapAction.returnToNoticePage;
  }
  if (canShowNoticeTab) {
    return LocalNoticeTapAction.showNoticeTab;
  }
  return LocalNoticeTapAction.openNoticePage;
}

/// Carry out a tap on the auto sync notification on [router].
///
/// Returns the route of the page that was on top before ([routerTopPattern], for the logs) and what was done:
/// [LocalNoticeTapAction.openNoticePage] also when going back to the open notice page stopped early (a page refused to
/// close) and the notice page was pushed above it instead. [hasPopup] tells whether a dialog or sheet is open, the
/// pages under it are then never closed.
///
/// With a [tab] the notice page shown is on that tab, otherwise on the tab it shows. A page pushed for the tap is told
/// by its route ([noticePageTabKey]); a notice page that is built already (the one on top, the one returned to, the
/// tab of the home shell) is asked through [noticePageTabRequest], which only the page in front takes: the tab of the
/// home shell stays built under the pages above it, and must not take the tab meant for a notice page above it.
({String? top, LocalNoticeTapAction action}) openNoticePageForTap(
  GoRouter router, {
  required bool loggedIn,
  required bool hasPopup,
  NoticePageTab? tab,
}) {
  final top = routerTopPattern(router);
  var action = decideLocalNoticeTap(
    loggedIn: loggedIn,
    topLocation: routerTopLocation(router),
    canReturnToNoticePage: canReturnToPage(router, ScreenPaths.rootNotice, hasPopup: hasPopup),
    canShowNoticeTab: isOnShell(router, hasPopup: hasPopup),
  );
  if (action == LocalNoticeTapAction.returnToNoticePage && !returnToPage(router, ScreenPaths.rootNotice)) {
    action = LocalNoticeTapAction.openNoticePage;
  }
  if (action == LocalNoticeTapAction.showNoticeTab && !returnToShellTab(router, ScreenPaths.notice)) {
    action = LocalNoticeTapAction.openNoticePage;
  }
  if (action == LocalNoticeTapAction.openNoticePage) {
    // Completes only when the pushed page is closed, nothing to wait for.
    unawaited(router.pushNamed(ScreenPaths.rootNotice, queryParameters: {noticePageTabKey: ?tab?.name}));
  } else if (tab != null && action != LocalNoticeTapAction.needLogin) {
    noticePageTabRequest.value = tab;
  }
  return (top: top, action: action);
}

/// The tab of the only kind with unread items, as the counters of the app tell them ([NotificationStateCubit]): what
/// the bell, the shortcut and the home screen widget open the notice page on. Null when no kind or more than one has
/// unread items, or without the counters.
NoticePageTab? noticePageTabOfUnread(BuildContext context) => switch (context.readOrNull<NotificationStateCubit>()) {
  final counts? => noticePageTabOfCounts(
    notice: counts.state.notice,
    personalMessage: counts.state.personalMessage,
    broadcastMessage: counts.state.broadcastMessage,
  ),
  null => null,
};

/// Open the notice page from a control inside the app: the bell of the app bars, the "notifications" item of their
/// menu and of the profile page's menu. Every way into the notice page goes through here or [openNoticePageForTap]
/// and nowhere pushes it by itself (a regression test checks the sources).
///
/// The same as a tap on the auto sync notification: the notifications tab when the home shell is the only page, a
/// notice page already open above other pages when the pages on top of it can all be closed quietly, otherwise the
/// notice page is pushed above the page on top. Reading the notices one by one (notice page, a thread, the bell of the thread page, the next thread...)
/// pushed another notice page each time and piled them up, as the notification tap did before GitHub #117 (GitHub
/// #196).
///
/// The account is not checked here: the controls are only offered with one, and the notice page asks for a login
/// itself, as before. [popups] is the observer of the app's dialogs and menus ([popupRouteObserver] by default): with
/// one open the pages under it are never closed. A menu item runs after its menu closed, so it does not count.
///
/// The page is shown on the tab of the only kind with unread items, when only one kind has some
/// ([noticePageTabOfUnread]).
void openNoticePageInApp(BuildContext context, {PopupRouteObserver? popups}) {
  final (:top, :action) = openNoticePageForTap(
    GoRouter.of(context),
    loggedIn: true,
    hasPopup: (popups ?? popupRouteObserver).hasPopupRoute,
    tab: noticePageTabOfUnread(context),
  );
  talker.debug('open notice page in app: action=${action.name} top=$top');
}

/// What a tap on the notification of an account did about the account, see [openNoticePageOfAccount].
enum LocalNoticeAccountStep {
  /// The notification is about the account in use, names no account, or no account is in use: nothing to switch.
  current,

  /// Switched to the account of the notification, then the notice page was opened.
  switched,

  /// The account of the notification is no longer saved on this device: nothing opened, a toast says so.
  gone,

  /// The switch did not happen (it failed, the login expired, a reply was being sent, another switch ran, the sync
  /// kept fetching): nothing opened, the switch told why.
  notSwitched,
}

/// Switch to [account] the way the avatar menu does (PR #187): [switchAccount] with a bloc of its own.
Future<SwitchAccountResult> _switchLikeTheMenu(BuildContext context, UserLoginInfo account) async {
  final bloc = SwitchUserBloc(context.read<AuthenticationRepository>());
  try {
    return await switchAccount(context, bloc: bloc, userInfo: account);
  } finally {
    // The switch has ended by now (see [switchAccount]): closing the bloc stops nothing.
    await bloc.close();
  }
}

/// Carry out a tap on an auto sync notification about account [uid] from [context], a page under the app's providers
/// (the home page). [uid] is null for a notification that names no account (only the account in use is announced, or
/// the test notification of the settings page): the account in use.
///
/// With a [target] (a notification of a single new item) the page it names is opened instead of the notice page, once
/// the account is the right one, by the same rules ([openLocalNoticeTarget]); when the switch does not happen the
/// notice page of the account in use is opened instead, never the target. A target without [uid] is not opened.
///
/// * The account in use, no account named, or nobody logged in: [openNoticePageForTap] right away, as before.
/// * Another account saved on this device: switch to it right away, the same way as the avatar menu's quick switch
///   ([switchTo], [switchAccount] by default: its toasts, one switch at a time, none while a reply is being sent, the
///   in-app sync paused around it), then open the notice page once its lists are the new account's (up to
///   [reloadTimeout]). Every logged-in account is announced when asked to, and the account in use may have changed
///   since any notification was posted. At a cold start the homepage may still be verifying the stored login: its
///   answer arriving after the switch is refused under the identity lock and the homepage reloads for the new account
///   (`AuthenticationRepository.loginWithServedUser`).
/// * Another switch while the lists are awaited (the avatar menu) wins: the notice page is not opened.
/// * The switch does not happen: nothing is opened, the notice page would show the account in use and not the one the
///   notification is about. For a [target] whose switch failed or was held by the sync, the notice page of the account
///   in use is opened instead (never the target); a reply or a post being sent, another switch, or a switch given up
///   open nothing.
/// * An account no longer on this device: nothing is opened, a toast says so.
///
/// Returns what was done about the account, and, when the notice page was asked for, the route of the page that was on
/// top before ([routerTopPattern]) and what was done ([openNoticePageForTap]); the route of the page opened for a
/// [target]. [popups] is the observer of the app's dialogs and menus ([popupRouteObserver] by default). The notice page
/// is shown on [tab] when given ([LocalNoticeKeys.parseTab]).
Future<({LocalNoticeAccountStep step, String? top, LocalNoticeTapAction? action})> openNoticePageOfAccount(
  BuildContext context, {
  required int? uid,
  LocalNoticeTarget? target,
  NoticePageTab? tab,
  PopupRouteObserver? popups,
  Future<SwitchAccountResult> Function(BuildContext context, UserLoginInfo account)? switchTo,
  Duration reloadTimeout = const Duration(seconds: 5),
}) async {
  ({LocalNoticeAccountStep step, String? top, LocalNoticeTapAction? action}) open(
    LocalNoticeAccountStep step, {
    required bool loggedIn,
    bool direct = true,
  }) {
    if (direct && target != null && loggedIn && openLocalNoticeTarget(context, target)) {
      return (step: step, top: routerTopPattern(GoRouter.of(context)), action: LocalNoticeTapAction.openTarget);
    }
    final (:top, :action) = openNoticePageForTap(
      GoRouter.of(context),
      loggedIn: loggedIn,
      hasPopup: (popups ?? popupRouteObserver).hasPopupRoute,
      tab: tab,
    );
    return (step: step, top: top, action: action);
  }

  const notOpened = (step: LocalNoticeAccountStep.notSwitched, top: null, action: null);
  if (uid != null && target != null) {
    // A reply typed in a notification that was not sent: its text is the account's draft of the floor or the
    // conversation, whatever is opened next. Kept once: the failing isolate wrote it down, and it may have been moved
    // into the drafts already ([keepDirectReplyDraftOfTap]).
    await keepDirectReplyDraftOfTap(uid, target);
    if (!context.mounted) {
      return notOpened;
    }
  }
  final auth = context.read<AuthenticationRepository>();
  // The stored session counts: when a notification cold-starts the app the home page has its first frame before the
  // homepage fetch verified the login, and `currentUser` is still null at that point (#14).
  final current = auth.effectiveCurrentUid;
  if (uid == null || current == null || uid == current) {
    // A target is only opened for the account it names: never for a payload without one.
    return open(LocalNoticeAccountStep.current, loggedIn: current != null, direct: uid != null);
  }
  talker.info('notification of another account tapped: uid ${"$uid".obscured(4)}, switching to it first');
  final account = (await getIt.get<StorageProvider>().getAllUsers()).firstWhereOrNull((e) => e.uid == uid);
  if (!context.mounted) {
    return notOpened;
  }
  if (account == null) {
    showSnackBar(context: context, message: context.t.localNotification.accountGone);
    return (step: LocalNoticeAccountStep.gone, top: null, action: null);
  }
  final result = await (switchTo ?? _switchLikeTheMenu)(context, account);
  if (result != SwitchAccountResult.switched || !context.mounted) {
    // An item of a single new notification: the notice page of the account in use instead, never the item, which
    // belongs to the other account. Only when the switch failed or the sync held it: while a reply or a post is being
    // sent (or another switch runs, or this one was given up) nothing is opened, a page pushed over the editor would
    // be the one its "sent" closes.
    if (target != null &&
        context.mounted &&
        (result == SwitchAccountResult.failed || result == SwitchAccountResult.syncBusy)) {
      talker.info('notification of another account: not switched (${result.name}), notice page opened instead');
      return open(LocalNoticeAccountStep.notSwitched, loggedIn: true, direct: false);
    }
    talker.info('notification of another account: not switched (${result.name}), notice page not opened');
    return notOpened;
  }
  if (context.readOrNull<NotificationBloc>() case final bloc?) {
    await _noticesReloadedFor(
      bloc,
      uid,
      reloadTimeout,
      inUse: () => auth.effectiveCurrentUid,
      accountChanges: auth.status,
    );
    if (!context.mounted) {
      return notOpened;
    }
  }
  if (auth.effectiveCurrentUid != uid) {
    talker.info('notification of another account: switched away meanwhile, notice page not opened');
    return notOpened;
  }
  return open(LocalNoticeAccountStep.switched, loggedIn: true);
}

/// Wait up to [timeout] for the first event of [stream] that passes [test]; false when none came in time or the
/// stream ended. The subscription and the timer end with the wait, whatever ends it.
Future<bool> _firstWithin<T>(Stream<T> stream, bool Function(T event) test, Duration timeout) async {
  final done = Completer<bool>();
  void finish({required bool reached}) {
    if (!done.isCompleted) {
      done.complete(reached);
    }
  }

  final timer = Timer(timeout, () => finish(reached: false));
  final subscription = stream.listen((event) {
    if (test(event)) {
      finish(reached: true);
    }
  }, onDone: () => finish(reached: false));
  try {
    return await done.future;
  } finally {
    timer.cancel();
    await subscription.cancel();
  }
}

/// Wait up to [timeout] for the lists of [bloc] to be the ones of [uid], not loading; the wait also ends when the
/// account in use ([inUse], told by [accountChanges]) is not [uid] any more: another switch won.
///
/// A fetch of the previous account still running ends dropped (its account is not the one in use any more, the state
/// is reset), then the lists are rebuilt from storage for [uid]; without one they are rebuilt right away. The page
/// shows nothing of another account meanwhile anyway ([NotificationState.ownerUid]).
Future<void> _noticesReloadedFor(
  NotificationBloc bloc,
  int uid,
  Duration timeout, {
  required int? Function() inUse,
  required Stream<Object?> accountChanges,
}) async {
  bool ready(NotificationState s) => s.ownerUid == uid && s.status != NotificationStatus.loading;
  bool over(NotificationState s) => ready(s) || inUse() != uid;
  if (over(bloc.state)) {
    return;
  }
  Stream<Object?> changes() => MergeStream<Object?>([bloc.stream, accountChanges]);
  final reached = _firstWithin<Object?>(changes(), (_) => over(bloc.state), timeout);
  if (bloc.state.status == NotificationStatus.loading) {
    // The fetch of the previous account first: the reload is skipped while one runs.
    final previousEnded = await _firstWithin<Object?>(
      changes(),
      (_) => bloc.state.status != NotificationStatus.loading || inUse() != uid,
      timeout,
    );
    if (!previousEnded) {
      talker.warning('the fetch of the previous account did not end within ${timeout.inSeconds}s');
    }
  }
  if (!bloc.isClosed && inUse() == uid) {
    bloc.add(NotificationReloadFromStorageRequested());
  }
  if (!await reached) {
    talker.warning('the notices of the new account were not in within ${timeout.inSeconds}s, opening the page anyway');
  }
}

/// Location of the page on top of [router], `null` before the first route matched.
///
/// Walks into shell routes, so a page inside the home shell reports its own location instead of the shell's, and a
/// page opened with `pushNamed` reports itself. Dialogs and bottom sheets are not routes of the router: the page
/// under them is reported, which is what a tap wants to know.
String? routerTopLocation(GoRouter router) => router.routerDelegate.currentConfiguration.lastOrNull?.matchedLocation;

/// The route of the page on top of [router] as its template (`/chat/history/:uid`), `null` before the first route
/// matched: what the logs say about it. [routerTopLocation] holds the values of the route's parameters, the member of a
/// conversation or a thread being read, which logs going into bug reports leave out.
///
/// The same page as [routerTopLocation]: inside the home shell its own route, a page opened with `pushNamed` itself.
String? routerTopPattern(GoRouter router) {
  final matches = router.routerDelegate.currentConfiguration;
  final top = matches.lastOrNull;
  if (top == null) {
    return null;
  }
  // The full path of the matches leaves out the pages pushed on them: such a page tells its route by its own matches.
  return top is ImperativeRouteMatch ? top.matches.fullPath : matches.fullPath;
}

/// Open the page [target] names from [context], a page under the app's providers, for the account in use: the floor
/// of the notice (the thread when only that is known), the last floor of a followed thread, the conversation, a watched
/// forum or the page of the alerts of the watched forums and keywords; the notice or the conversation is marked as
/// read, as a tap on its card does. False when [target] names nothing that can be opened.
bool openLocalNoticeTarget(BuildContext context, LocalNoticeTarget target) {
  final RecognizedRoute? route;
  if (target.draft != null && target.tid != null && target.pid != null) {
    // A reply typed in a notification that was not sent: the reply page of the floor, as the quick reply of a notice
    // card opens it, which offers the text kept as its draft ([keepDirectReplyDraft]).
    route = RecognizedRoute(
      ScreenPaths.reply,
      pathParameters: {'target': NoticeTarget(tid: target.tid, pid: target.pid).url},
      queryParameters: {'noticeType': '${NoticeType.reply.index}'},
    );
  } else if (target.lastPost && target.tid != null) {
    route = '$baseUrl/forum.php?mod=redirect&tid=${target.tid}&goto=lastpost'.parseUrlToRoute();
  } else if (target.pid != null || target.tid != null) {
    route = NoticeTarget(tid: target.tid, pid: target.pid).url.parseUrlToRoute();
  } else if (target.peerUid != null) {
    route = RecognizedRoute(ScreenPaths.chatHistory, pathParameters: {'uid': '${target.peerUid}'});
  } else if (target.fid != null) {
    route = '$baseUrl/forum.php?mod=forumdisplay&fid=${target.fid}'.parseUrlToRoute();
  } else if (target.watchAlerts) {
    route = const RecognizedRoute(ScreenPaths.forumWatch);
  } else {
    route = null;
  }
  if (route == null) {
    return false;
  }
  final uid = context.read<AuthenticationRepository>().effectiveCurrentUid;
  final bloc = context.readOrNull<NotificationBloc>();
  if (uid != null && bloc != null) {
    if (target.nid case final nid?) {
      bloc.add(NotificationMarkReadRequested(RecordMarkNotice(uid: uid, nid: nid, alreadyRead: true)));
    } else if (target.peerUid case final peerUid?) {
      bloc.add(
        NotificationMarkReadRequested(RecordMarkPersonalMessage(uid: uid, peerUid: peerUid, alreadyRead: true)),
      );
    }
  }
  final router = GoRouter.of(context);
  // The conversation already on top loads its latest page again, instead of a second copy above it whose back would
  // return to the stale one. A reply not sent from the notification still opens a copy, which offers its text kept as
  // the draft of the conversation; the bar of the page on top would not.
  if (target.peerUid case final peerUid?
      when target.draft == null &&
          route.screenPath == ScreenPaths.chatHistory &&
          routerTopLocation(router) == router.namedLocation(route.screenPath, pathParameters: route.pathParameters)) {
    ChatHistoryPage.reloadLatest(peerUid);
    return true;
  }
  // Completes only when the pushed page is closed, nothing to wait for.
  unawaited(
    router.pushNamed(route.screenPath, pathParameters: route.pathParameters, queryParameters: route.queryParameters),
  );
  return true;
}

/// Keep the text of a reply typed in a notification that was not sent ([LocalNoticeTarget.draft]) as the local draft
/// of account [uid] for the floor or the conversation of [target], so the editor opened next offers it: the text of
/// the payload alone ([keepFailedReplyDraft]). A tap goes through [keepDirectReplyDraftOfTap], which keeps the failure
/// the failing isolate wrote down instead, and nothing when that one was kept already.
///
/// Written here, in the app's isolate, and not by the isolate that tried to send it: the app's draft store keeps the
/// drafts it read in memory and would write over a file changed behind it. A draft of the same target holding other
/// text is moved aside first (listed, never lost). Nothing without a draft, a store or a target.
@visibleForTesting
Future<void> keepDirectReplyDraft(int uid, LocalNoticeTarget target, {LocalDraftStore? store, DateTime? now}) async {
  final draft = target.draft;
  final drafts = store ?? LocalDraftStore.app;
  if (draft == null || drafts == null) {
    return;
  }
  await keepFailedReplyDraft(
    drafts,
    uid,
    tid: target.tid,
    pid: target.pid,
    peer: target.peerUid,
    text: draft,
    at: now ?? DateTime.now(),
    maybeSent: target.maybeSent,
    title: target.title,
  );
}
