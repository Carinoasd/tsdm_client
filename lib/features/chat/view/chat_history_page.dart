import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/chat/bloc/chat_history_bloc.dart';
import 'package:tsdm_client/features/chat/models/editor_features.dart';
import 'package:tsdm_client/features/chat/repository/chat_repository.dart';
import 'package:tsdm_client/features/chat/widgets/chat_frame.dart';
import 'package:tsdm_client/features/chat/widgets/chat_message_card.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

/// Chat history page shows full chat history with another user [uid] and an
/// area to send new messages.
///
/// Full chat history is desc sorted and split 10 messages per page by server.
///
/// Note that an empty page with no message send area may return when the chat
/// history is empty. Usually this happened because user is redirected from chat
/// page that with a user never chatted before.
final class ChatHistoryPage extends StatefulWidget {
  /// Constructor.
  const ChatHistoryPage({required this.uid, super.key});

  /// User id to chat with.
  final String uid;

  static final _reloadRequests = StreamController<int>.broadcast();

  /// Ask the open conversation with [peerUid] to load its latest page again: a tap on the notification of a message
  /// from [peerUid] while that conversation is the page on top (`openLocalNoticeTarget`), instead of a second copy
  /// above it whose back would return to the stale one.
  static void reloadLatest(int peerUid) => _reloadRequests.add(peerUid);

  @override
  State<ChatHistoryPage> createState() => _ChatHistoryPageState();
}

/// Whether the lists of the notification sync went from [prev] to [curr] with a message of [peerUid] the account
/// [owner] did not write: the stored conversation is newer, or of the same minute with another last message (times
/// carry minutes only).
///
/// Only between two lists of [owner]: the first lists read after a start or an account switch tell nothing new. A
/// message the account sent itself is shown by the reload after sending.
bool _peerWroteMeanwhile(NotificationState prev, NotificationState curr, {required int peerUid, required int? owner}) {
  if (owner == null || prev.ownerUid != owner || curr.ownerUid != owner) {
    return false;
  }
  PersonalMessageV2? conversationIn(NotificationState s) =>
      s.personalMessageList.firstWhereOrNull((e) => e.peerUid == peerUid);
  final now = conversationIn(curr);
  if (now == null || now.sender) {
    return false;
  }
  final before = conversationIn(prev);
  return before == null ||
      now.timestamp > before.timestamp ||
      (now.timestamp == before.timestamp && now.data != before.data);
}

/// How far (logical pixels) the list may be scrolled up from the newest messages while the member still reads them:
/// less than a message of one line, and more than a scroll that settled a fraction short of the end.
const _newestMessagesSlack = 48.0;

final class _ChatHistoryPageState extends State<ChatHistoryPage> {
  final _scrollController = ScrollController();
  final _replyBarController = ReplyBarController();

  /// Held here rather than created by its provider: the page itself asks it for the latest page again (a tap on the
  /// notification of a new message, a newer message stored by the notification sync).
  late final ChatHistoryBloc _bloc;
  late final StreamSubscription<int> _reloadRequests;

  /// The notification sync of the app; null where the page is shown without one.
  NotificationBloc? _notifications;

  Widget _buildContent(BuildContext context, ChatHistoryState state) {
    final messages = state.messages;
    final tr = context.t.chatHistoryPage;
    final bloc = context.read<ChatHistoryBloc>();
    void loadEarlier() => bloc.add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: state.previousPage));
    // Bubbles centered at a readable width; the list keeps the full width for scrolling and loading older pages.
    final Widget messageList = messages.isEmpty
        ? AppStateView(icon: Icons.history_outlined, message: tr.empty)
        : AppCenteredList(
            maxWidth: appReadingMaxWidth,
            builder: (context, side, _) => ListView.builder(
              // Reverse the list view and data received from server to let scroll
              // position keep the same after new pages of data.
              // See `messages` in `ChatHistoryState` for details.
              reverse: true,
              shrinkWrap: true,
              controller: _scrollController,
              padding: side.copyWith(top: 8, bottom: 8),
              // The end of the reversed list (its top) is the earlier messages: built when it comes near, it asks the
              // page before.
              itemCount: messages.length + 1,
              itemBuilder: (context, index) => index < messages.length
                  ? ChatMessageCard(messages[index])
                  : ListFooter(
                      status: listFooterStatus(
                        hasMore: state.previousPage != null,
                        loading: state.status == ChatHistoryStatus.loadingMore,
                        failed: state.loadMoreFailed,
                      ),
                      itemCount: messages.length,
                      failure: state.failure,
                      loadingText: tr.loadingOlder,
                      noMoreText: tr.noOlder,
                      onLoadMore: loadEarlier,
                      onRetry: loadEarlier,
                    ),
            ),
          );

    // Only the messages keep the side safe area: the reply bar pads the insets itself so its background reaches the
    // screen edges in landscape.
    return Column(
      children: [
        Expanded(child: SafeArea(bottom: false, child: messageList)),
        ChatComposerFrame(
          child: ReplyBar(
            controller: _replyBarController,
            replyType: ReplyTypes.chatHistory,
            chatHistorySendTarget: state.sendTarget,
            disabledEditorFeatures: chatPagesDisabledFeatures,
            fullScreenDisabledEditorFeatures: chatPagesDisabledFeatures,
          ),
        ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _bloc = ChatHistoryBloc(const ChatRepository())..add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
    _reloadRequests = ChatHistoryPage._reloadRequests.stream
        .where((peerUid) => '$peerUid' == widget.uid)
        .listen((_) => _refresh());
    _notifications = context.readOrNull<NotificationBloc>();
    _markConversationRead();
  }

  /// Load the latest page again as asked (the app bar button, F5 or Ctrl+R, a tap on the notification of a new message
  /// while the page is on top): it replaces what is shown, older pages loaded included; the messages stay on screen
  /// until it is in and a failure is told by a snack bar. Nothing while the latest page is loading already.
  void _refresh() {
    final status = _bloc.state.status;
    if (_bloc.isClosed || status == ChatHistoryStatus.initial || status == ChatHistoryStatus.loading) {
      return;
    }
    _bloc.add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
  }

  /// The notification sync stored a newer message of the peer while the page is open: load the latest page so it
  /// shows, and record the conversation read when the member sees the page. Left alone while the member reads earlier
  /// messages or an earlier page is loading: the latest page would replace them while they are read, the refresh
  /// button is there for that. That earlier pages are loaded tells nothing of the reading: the list asks the page before
  /// by itself when its top comes near, on a screen the latest page does not fill as soon as it opens, and again after
  /// the reload.
  void _showNewMessage() {
    if (_bloc.isClosed || _bloc.state.status == ChatHistoryStatus.loadingMore || _readingEarlier()) {
      return;
    }
    _bloc.add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
    if (_inView()) {
      _markConversationRead();
    }
  }

  /// Whether the member scrolled up from the newest messages, the start of the reversed list.
  bool _readingEarlier() => _scrollController.hasClients && _scrollController.offset > _newestMessagesSlack;

  /// Whether the member sees the page: no page or dialog above it, and the app not in the background.
  bool _inView() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        lifecycle != AppLifecycleState.hidden &&
        lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.detached;
  }

  /// Opening the conversation reads it, however the page was reached (the notification list, a profile, a friend
  /// card), so record that on the unread state right away.
  void _markConversationRead() {
    final peerUid = int.tryParse(widget.uid);
    final uid = context.readOrNull<AuthenticationRepository>()?.currentUser?.uid;
    final bloc = context.readOrNull<NotificationBloc>();
    if (peerUid == null || uid == null || bloc == null) {
      return;
    }
    bloc.add(NotificationMarkReadRequested(RecordMarkPersonalMessage(uid: uid, peerUid: peerUid, alreadyRead: true)));
  }

  @override
  void dispose() {
    unawaited(_reloadRequests.cancel());
    unawaited(_bloc.close());
    _scrollController.dispose();
    _replyBarController.disposeDraft();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.chatHistoryPage;
    final notifications = _notifications;
    final peerUid = int.tryParse(widget.uid);
    return MultiBlocProvider(
      providers: [
        RepositoryProvider(create: (context) => const ReplyRepository()),
        BlocProvider(create: (context) => ReplyBloc(replyRepository: context.repo())),
        BlocProvider.value(value: _bloc),
      ],
      child: MultiBlocListener(
        listeners: [
          // A reload of the latest page that failed keeps the messages on screen and says so (an earlier page that
          // failed is told at the top of the list), while the member sees the page: the snack bar of a reload made
          // under another page (a newer message stored by the notification sync) would show on that page and replace
          // what it told.
          BlocListener<ChatHistoryBloc, ChatHistoryState>(
            listenWhen: (prev, curr) =>
                prev.status == ChatHistoryStatus.loading &&
                curr.status == ChatHistoryStatus.success &&
                !curr.loadMoreFailed &&
                curr.failure != null &&
                _inView(),
            listener: (context, state) {
              final bloc = context.read<ChatHistoryBloc>();
              showRefreshFailedSnackBar(
                context,
                state.failure,
                onRetry: () {
                  if (!bloc.isClosed) {
                    bloc.add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
                  }
                },
              );
            },
          ),
          BlocListener<ReplyBloc, ReplyState>(
            listenWhen: (prev, curr) => prev.status != curr.status,
            listener: (context, state) {
              // Close the editor through its controller and drop the focus first, the snack bar last: a `context.pop()`
              // issued once the sheet is already gone pops this page, and when the snack bar threw (a debug assertion
              // while a scaffold was being torn down) the editor and the keyboard used to stay up.
              if (state.status == ReplyStatus.success) {
                _replyBarController.closeEditor();
                FocusManager.instance.primaryFocus?.unfocus();
                showSnackBar(context: context, message: tr.success);
                // Show the message just sent: reload the latest page (GitHub #76).
                context.read<ChatHistoryBloc>().add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
              } else if (state.status == ReplyStatus.failure) {
                // Every failure is told, and the editor stays open with the message for another try.
                final chatTr = context.t.chatPage;
                final historyBloc = context.read<ChatHistoryBloc>();
                showSnackBar(
                  context: context,
                  message: state.maybeSent
                      ? chatTr.maybeSent
                      : state.networkFailure
                      ? chatTr.failedNetwork
                      : tr.failed(message: state.failedReason ?? ''),
                  // The keyboard stays up and this page does not resize for it: lift the hint above it.
                  bottomInset: MediaQuery.viewInsetsOf(context).bottom,
                  // The message may be in the dialog already: look before sending it again.
                  action: state.maybeSent
                      ? SnackBarAction(
                          label: chatTr.refresh,
                          onPressed: () {
                            if (historyBloc.isClosed) return;
                            historyBloc.add(ChatHistoryLoadHistoryRequested(uid: widget.uid, page: null));
                          },
                        )
                      : null,
                );
              }
            },
          ),
          if (notifications != null && peerUid != null)
            BlocListener<NotificationBloc, NotificationState>(
              bloc: notifications,
              listenWhen: (prev, curr) => _peerWroteMeanwhile(
                prev,
                curr,
                peerUid: peerUid,
                owner: context.readOrNull<AuthenticationRepository>()?.currentUser?.uid,
              ),
              listener: (_, _) => _showNewMessage(),
            ),
        ],
        child: BlocBuilder<ChatHistoryBloc, ChatHistoryState>(
          builder: (context, state) {
            final body = switch (state.status) {
              ChatHistoryStatus.initial => const CenteredCircularIndicator(),
              // A reload keeps the messages on screen instead of flashing a spinner.
              ChatHistoryStatus.loading when state.messages.isEmpty => const CenteredCircularIndicator(),
              ChatHistoryStatus.loading ||
              ChatHistoryStatus.success ||
              ChatHistoryStatus.loadingMore => _buildContent(context, state),
              ChatHistoryStatus.failure => SafeArea(
                bottom: false,
                child: FailureView(
                  failure: state.failure,
                  onRetry: () => context.read<ChatHistoryBloc>().add(
                    ChatHistoryLoadHistoryRequested(uid: widget.uid, page: state.pageNumber),
                  ),
                ),
              ),
            };

            PreferredSizeWidget? bottom;
            if ((state.user.username != null || state.user.uid != null) && state.messageCount > 0) {
              bottom = ChatPeerHeader(
                text: tr.info(user: state.user.username ?? state.user.uid ?? '', count: state.messageCount),
              );
            }

            return KeyboardPageActions(
              onRefresh: _refresh,
              child: Scaffold(
                // Required by chat_bottom_container in reply bar.
                resizeToAvoidBottomInset: false,
                appBar: AppBar(
                  title: Text(tr.title),
                  actions: [
                    // A context below the page's actions, whose reloads the press marks: the page's own is above them.
                    Builder(
                      builder: (context) => IconButton(
                        tooltip: context.t.chatPage.refresh,
                        // Never turned off: a button turned off hands the keyboard focus to the one before it
                        // (Back), where the next Enter leaves the conversation. A press while the latest page loads
                        // does nothing (_refresh). The spinner shows that load while the messages stay on screen;
                        // without messages the body has its own.
                        icon: state.status == ChatHistoryStatus.loading && state.messages.isNotEmpty
                            ? sizedCircularProgressIndicator
                            : const Icon(Icons.refresh),
                        onPressed: () {
                          KeyboardPageActions.markReload(context);
                          _refresh();
                        },
                      ),
                    ),
                  ],
                  bottom: bottom,
                ),
                body: body,
              ),
            );
          },
        ),
      ),
    );
  }
}
