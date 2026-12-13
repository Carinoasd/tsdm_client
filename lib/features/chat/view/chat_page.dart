import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/chat/bloc/chat_bloc.dart';
import 'package:tsdm_client/features/chat/models/editor_features.dart';
import 'package:tsdm_client/features/chat/repository/chat_repository.dart';
import 'package:tsdm_client/features/chat/widgets/chat_frame.dart';
import 'package:tsdm_client/features/chat/widgets/chat_message_card.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

/// Chat page shows a page to let user chat with another user.
///
/// This page is originally a message dialog (or call it message box) on the
/// server side. In that dialog, optional recent history and a reply area are
/// shown. Along side with some extra info
/// including:
///
/// 1. Name of user.
/// 2. User state: online or offline.
/// 3. User space url.
/// 4. Redirect url to show full chat history.
/// 5. Button to refresh recent chat history.
///
/// User above all refers to the user chatting with, not current logged user.
///
/// In our page, 3. and 4. is not needed because they are urls only require user
/// uid and we definitely know it when push to this page. And 5 is not needed
final class ChatPage extends StatefulWidget {
  /// Constructor.
  const ChatPage({required this.username, required this.uid, super.key});

  /// Username of user chat with.
  ///
  /// May be null.
  final String? username;

  /// User id to chat with.
  final String uid;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

final class _ChatPageState extends State<ChatPage> {
  late final EasyRefreshController _refreshController;
  final _scrollController = ScrollController();
  final _replyBarController = ReplyBarController();

  /// Set when a message was sent: the reload that follows ends by scrolling to the newest message.
  bool _revealLatestAfterReload = false;

  Widget _buildContent(BuildContext context, ChatState state) {
    final messages = state.messageList;
    final messageList = EasyRefresh(
      scrollBehaviorBuilder: (physics) => ERScrollBehavior(physics).copyWith(physics: physics, scrollbars: false),
      controller: _refreshController,
      scrollController: _scrollController,
      header: const MaterialHeader(),
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        context.read<ChatBloc>().add(ChatFetchHistoryRequested(state.uid));
      },
      // Bubbles centered at a readable width; the list keeps the full width for scrolling and pull to refresh. A dialog
      // without messages says how to start it.
      child: messages.isEmpty
          ? AppScrollableStateView(
              physics: null,
              child: AppStateView(
                icon: Icons.chat_bubble_outline,
                message: context.t.chatPage.empty,
                scrollable: false,
              ),
            )
          : AppCenteredList(
              maxWidth: appReadingMaxWidth,
              builder: (context, side, _) => ListView.builder(
                controller: _scrollController,
                padding: side.copyWith(top: 8, bottom: 8),
                itemCount: messages.length,
                itemBuilder: (context, index) => ChatMessageCard(messages[index]),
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
            replyType: ReplyTypes.chat,
            chatSendTarget: state.chatSendTarget,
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
    _refreshController = EasyRefreshController(controlFinishLoad: true);
    _markConversationRead();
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

  /// Scroll to the end of the list, where the newest message is.
  void _revealLatest() {
    if (!mounted || !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (position.maxScrollExtent > position.pixels) {
      unawaited(
        _scrollController.animateTo(
          position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.ease,
        ),
      );
    }
  }

  @override
  void dispose() {
    _refreshController.dispose();
    _scrollController.dispose();
    _replyBarController.disposeDraft();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.chatPage;
    return MultiBlocProvider(
      providers: [
        RepositoryProvider(create: (context) => const ChatRepository()),
        RepositoryProvider(create: (context) => const ReplyRepository()),
        BlocProvider(create: (context) => ReplyBloc(replyRepository: context.repo())),
        BlocProvider(create: (context) => ChatBloc(context.repo())..add(ChatFetchHistoryRequested(widget.uid))),
      ],
      child: MultiBlocListener(
        listeners: [
          BlocListener<ChatBloc, ChatState>(
            listener: (context, state) {
              if (state.status == ChatStatus.success) {
                _refreshController.finishLoad();
                if (_revealLatestAfterReload) {
                  _revealLatestAfterReload = false;
                  WidgetsBinding.instance.addPostFrameCallback((_) => _revealLatest());
                }
              }
            },
          ),
          // A reload that failed keeps the messages on screen and says so.
          BlocListener<ChatBloc, ChatState>(
            listenWhen: (prev, curr) =>
                prev.status == ChatStatus.loading && curr.status == ChatStatus.success && curr.failure != null,
            listener: (context, state) {
              final bloc = context.read<ChatBloc>();
              showRefreshFailedSnackBar(
                context,
                state.failure,
                onRetry: () {
                  if (!bloc.isClosed) {
                    bloc.add(ChatFetchHistoryRequested(widget.uid));
                  }
                },
              );
            },
          ),
          BlocListener<ReplyBloc, ReplyState>(
            listenWhen: (prev, curr) => prev.status != curr.status,
            listener: (context, state) {
              if (state.status == ReplyStatus.success) {
                // Close the editor through its controller and drop the focus first, the snack bar last, see the chat
                // history page.
                _replyBarController.closeEditor();
                FocusManager.instance.primaryFocus?.unfocus();
                showSnackBar(context: context, message: tr.success);
                // Show the message just sent: fetch the dialog again and end on its newest message (GitHub #76).
                _revealLatestAfterReload = true;
                context.read<ChatBloc>().add(ChatFetchHistoryRequested(widget.uid));
              } else if (state.status == ReplyStatus.failure) {
                // Every failure is told, and the editor stays open with the message for another try.
                final chatBloc = context.read<ChatBloc>();
                showSnackBar(
                  context: context,
                  message: state.maybeSent
                      ? tr.maybeSent
                      : state.networkFailure
                      ? tr.failedNetwork
                      : tr.failed(message: state.failedReason ?? ''),
                  // The keyboard stays up and this page does not resize for it: lift the hint above it.
                  bottomInset: MediaQuery.viewInsetsOf(context).bottom,
                  // The message may be in the dialog already: look before sending it again.
                  action: state.maybeSent
                      ? SnackBarAction(
                          label: tr.refresh,
                          onPressed: () {
                            if (chatBloc.isClosed) return;
                            _revealLatestAfterReload = true;
                            chatBloc.add(ChatFetchHistoryRequested(widget.uid));
                          },
                        )
                      : null,
                );
              }
            },
          ),
        ],
        child: BlocBuilder<ChatBloc, ChatState>(
          builder: (context, state) {
            final body = switch (state.status) {
              ChatStatus.initial => const CenteredCircularIndicator(),
              // A reload keeps the messages on screen instead of flashing a spinner.
              ChatStatus.loading when state.messageList.isEmpty => const CenteredCircularIndicator(),
              ChatStatus.loading || ChatStatus.success => _buildContent(context, state),
              ChatStatus.failure => SafeArea(
                bottom: false,
                child: FailureView(
                  failure: state.failure,
                  onRetry: () => context.read<ChatBloc>().add(ChatFetchHistoryRequested(widget.uid)),
                ),
              ),
            };

            return Scaffold(
              // Required by chat_bottom_container in reply bar.
              resizeToAvoidBottomInset: false,
              appBar: AppBar(
                title: Text(tr.title),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.contact_page_outlined),
                    tooltip: tr.viewUserSpaceTip,
                    onPressed: () async => context.dispatchAsUrl(state.spaceUrl),
                  ),
                  IconButton(
                    icon: const Icon(Icons.history_outlined),
                    tooltip: tr.viewChatHistoryTip,
                    onPressed: () async => context.dispatchAsUrl(state.chatHistoryUrl),
                  ),
                ],
                bottom: ChatPeerHeader(
                  text: tr.hint(user: widget.username ?? widget.uid),
                  status: state.online ? context.t.profilePage.online : context.t.profilePage.offline,
                  online: state.online,
                ),
              ),
              body: body,
            );
          },
        ),
      ),
    );
  }
}
