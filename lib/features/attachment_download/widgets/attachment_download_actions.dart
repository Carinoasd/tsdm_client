import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/attachment_download/models/attachment_download.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_manager.dart';
import 'package:tsdm_client/features/attachment_download/utils/attachment_protocol.dart';
import 'package:tsdm_client/features/attachment_download/utils/download_location.dart';
import 'package:tsdm_client/features/audio_player/utils/audio_attachment.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/share_receive/share_dispatcher.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/network_usage.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';

/// From this size on, a download on a metered network with the data saver on asks first.
const int attachmentLargeDownloadBytes = 20 * 1024 * 1024;

/// The account downloads are kept for: the one the requests are sent as, 0 for a guest.
int currentDownloadUid() =>
    getIt.isRegistered<CookieProvider>() ? getIt.get<CookieProvider>().userLoginInfo.uid ?? 0 : 0;

/// Whether [kind] would be done for an account other than the one [item] belongs to: the account was switched since
/// (its bar or its sheet still on screen), and a download is only sent as the account in use, so its retry fails again
/// before any request is made, and its purchase would be made by the account in use. Its saved file opens all the same.
bool _forAnotherAccount(AttachmentDownload item, AttachmentDownloadActionKind kind) =>
    (kind == AttachmentDownloadActionKind.retry || kind == AttachmentDownloadActionKind.purchase) &&
    item.uid != currentDownloadUid();

/// Whether a download of [size] bytes asks first: the data saver on ([DataSaverMode]) and the network metered.
Future<bool> attachmentDownloadNeedsConfirm(int? size) async {
  if (size == null || size < attachmentLargeDownloadBytes || !getIt.isRegistered<SettingsRepository>()) {
    return false;
  }
  final mode = DataSaverMode.fromIndex(getIt.get<SettingsRepository>().currentSettings.dataSaverMode);
  if (mode == DataSaverMode.off) {
    return false;
  }
  return NetworkUsage.isMetered();
}

/// Download the attachment at [url] the user tapped in the app, as the post shows it ([filename], [sizeText]; [size]
/// in bytes instead where it is known exactly, as for a download a web page started), and show its progress. The
/// thread is the one of the page when there is one. A download still going when its sheet is closed, or when the page
/// went before its sheet showed, tells its end by a snack bar.
///
/// Without a manager (tests of other pages) the link opens as before.
Future<void> downloadAttachment(
  BuildContext context,
  String url, {
  String? filename,
  String? sizeText,
  int? size,
}) async {
  final manager = AttachmentDownloadManager.app;
  final absolute = canonicalAttachmentUrl(url);
  if (manager == null) {
    await context.dispatchAsUrl(absolute);
    return;
  }
  final bytes = size ?? attachmentSizeOf(sizeText);
  final typed = displayDownloadName(filename ?? '');
  final name = typed.isNotEmpty ? typed : 'attachment-${aidOfAttachmentUrl(absolute) ?? 0}';
  if (await attachmentDownloadNeedsConfirm(bytes)) {
    if (!context.mounted) {
      return;
    }
    final tr = context.t.attachmentDownload;
    final ok = await showQuestionDialog(
      context: context,
      title: tr.largeTitle,
      message: tr.largeMessage(name: name, size: formatDownloadSize(bytes!)),
    );
    if (!(ok ?? false)) {
      return;
    }
  }
  if (!context.mounted) {
    return;
  }
  final thread = context.readOrNull<ThreadBloc>()?.state;
  final item = await manager.start(
    uid: currentDownloadUid(),
    url: absolute,
    filename: name,
    size: bytes,
    tid: thread?.tid,
    threadTitle: thread?.title,
  );
  if (!context.mounted) {
    // The page went while the download was set up: no sheet shows it.
    _tellEndOf(manager, item);
    return;
  }
  await showAttachmentDownloadSheet(context, item);
  _tellEndOf(manager, item);
}

/// How many sheets of each download are open, by [_keyOf]: an open sheet shows the end of its download itself.
final _openSheets = <String, int>{};

/// The downloads whose end [_tellEndOf] waits for, by [_keyOf]: one watch for each, however many times the
/// attachment was tapped and its sheet closed.
final _watched = <String>{};

/// The ends that came while something covered the bars ([_endsCovered]), by [_keyOf]: a bar shown then is drawn under
/// it and times out unseen. Told once nothing covers them ([_tellPendingEnds]).
final _pendingEnds = <String, (AttachmentDownloadManager, AttachmentDownload)>{};

/// Watches what covers the bars while an end is held ([_pendingEnds]), none otherwise.
_EndCoverWatch? _coverWatch;

String _keyOf(AttachmentDownload item) => '${item.uid}/${item.id}';

/// Forget the open sheets, the watched downloads and the held ends: a test that failed half-way leaves them behind.
@visibleForTesting
void resetAttachmentDownloadEnds() {
  _openSheets.clear();
  _watched.clear();
  _pendingEnds.clear();
  _stopCoverWatch();
}

/// Whether a bar shown now would not be seen: drawn under the modal sheet of another download, under the keyboard of a
/// page that does not resize for it (the thread while replying, chat; the root can not tell which page that is, so any
/// keyboard counts), or under the app lock.
bool _endsCovered() => _openSheets.isNotEmpty || _keyboardShown() || _appLockCovering();

/// Whether the keyboard is up, read from the window: the root's MediaQuery is built again only after the change is
/// told ([_EndCoverWatch.didChangeMetrics]), and still has the inset before it.
bool _keyboardShown() {
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  return view != null && view.viewInsets.bottom / view.devicePixelRatio > 0;
}

AppLockCubit? get _appLock => getIt.isRegistered<AppLockCubit>() ? getIt.get<AppLockCubit>() : null;

bool _appLockCovering() => _appLock?.state.covering ?? false;

/// Tells the held ends ([_tellPendingEnds]) once the keyboard goes or the app lock is lifted; a closed sheet tells them
/// itself.
final class _EndCoverWatch with WidgetsBindingObserver {
  _EndCoverWatch() {
    WidgetsBinding.instance.addObserver(this);
    _lock = _appLock?.stream.listen((_) => _tellPendingEnds());
  }

  StreamSubscription<AppLockState>? _lock;

  @override
  void didChangeMetrics() => _tellPendingEnds();

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_lock?.cancel());
  }
}

/// Stop watching what covers the bars once no end is held.
void _stopCoverWatch() {
  if (_pendingEnds.isEmpty) {
    _coverWatch?.dispose();
    _coverWatch = null;
  }
}

/// Tell by a snack bar how the download [item] ends, when it is still going ([_showEndOf]; a retry from the bar is
/// told the same way). Nothing while a sheet of the download is open, nor when it is cancelled, removed or its account
/// forgotten; while something else covers the bars ([_endsCovered]), once nothing does.
void _tellEndOf(AttachmentDownloadManager manager, AttachmentDownload item) {
  final key = _keyOf(item);
  if (!(manager.find(item.uid, item.id)?.status.active ?? false) || !_watched.add(key)) {
    return;
  }
  void look() {
    final current = manager.find(item.uid, item.id);
    if (current != null && current.status.active) {
      return;
    }
    manager.removeListener(look);
    _watched.remove(key);
    if (current == null || (_openSheets[key] ?? 0) > 0) {
      return;
    }
    if (_endsCovered()) {
      _pendingEnds[key] = (manager, current);
      _coverWatch ??= _EndCoverWatch();
      return;
    }
    _showEndOf(manager, current);
  }

  manager.addListener(look);
}

/// Tell the ends held while something covered the bars ([_pendingEnds]) once nothing does, each as its download is
/// now: not one removed or started again meanwhile. One whose own sheet was opened meanwhile is no longer held: that
/// sheet showed its end.
void _tellPendingEnds() {
  if (_endsCovered()) {
    return;
  }
  final pending = [..._pendingEnds.values];
  _pendingEnds.clear();
  _stopCoverWatch();
  for (final (manager, item) in pending) {
    final current = manager.find(item.uid, item.id);
    if (current != null && !current.status.active) {
      _showEndOf(manager, current);
    }
  }
}

/// Where the end of a download is told from, the page that started it may be gone by then: under the app's router
/// (the purchase opens a page from there, and the forum's words are shown there in the script the user chose), else
/// the app's messenger, which is above the router.
BuildContext? _endContext() => rootNavigatorContext() ?? snackbarKey.currentContext;

/// The name of [item] in a bar of its failure, some forty characters of it: the forum's words follow, whole, and a long
/// name made a bar of many lines.
String _failedName(AttachmentDownload item) => item.shownName.truncate(40, ellipsis: true);

/// Show on the app's messenger how [item] ended: the name and "open" once saved; once failed, the name, the forum's
/// words when it gave any, and "retry", or "buy" when the forum asks for the price first (a retry fails the same way
/// until it is paid).
void _showEndOf(AttachmentDownloadManager manager, AttachmentDownload item) {
  final context = _endContext();
  if (context == null || !context.mounted) {
    return;
  }
  final tr = context.t.attachmentDownload;
  final reason = item.message;
  final (message, kind) = switch (item.status) {
    AttachmentDownloadStatus.completed => (tr.downloaded(name: item.shownName), AttachmentDownloadActionKind.open),
    AttachmentDownloadStatus.failed => (
      reason == null || reason.isEmpty
          ? tr.downloadFailed(name: _failedName(item))
          : tr.downloadFailedReason(name: _failedName(item), reason: context.displayText(reason)),
      attachmentDownloadActionsOf(item).first.kind == AttachmentDownloadActionKind.purchase
          ? AttachmentDownloadActionKind.purchase
          : AttachmentDownloadActionKind.retry,
    ),
    _ => (null, null),
  };
  if (message == null || kind == null) {
    return;
  }
  // Not for a download of an account other than the one in use (switched before its end).
  final offered = !_forAnotherAccount(item, kind);
  showSnackBar(
    context: context,
    message: message,
    action: offered
        ? SnackBarAction(
            label: kind.label(context),
            onPressed: () => unawaited(_runFromSnackBar(manager, item, kind)),
          )
        : null,
  );
}

/// Do [kind] with [item] from the snack bar of its end; a retry is watched again. Nothing waits for the bar's action:
/// what it throws (a system refusing the file, a link that does not open) is logged and told on the app's messenger.
Future<void> _runFromSnackBar(
  AttachmentDownloadManager manager,
  AttachmentDownload item,
  AttachmentDownloadActionKind kind,
) async {
  final context = _endContext();
  final current = manager.find(item.uid, item.id);
  if (context == null || !context.mounted || current == null) {
    return;
  }
  final tr = context.t.attachmentDownload;
  // The account was switched while the bar showed or waited its turn: told, and a retry not made is not watched.
  if (_forAnotherAccount(current, kind)) {
    showSnackBar(context: context, message: tr.otherAccount);
    return;
  }
  final failed = _failedText(context, current, kind);
  try {
    await _runAction(context, current, kind);
  } on Object catch (e) {
    // Not what it names: the file opened (the downloads folder, under the home directory of the user of the device).
    talker.warning('failed to ${kind.name} a download from its snack bar: ${errorWithoutQuote(e)}');
    if (context.mounted) {
      showSnackBar(context: context, message: failed);
    }
    return;
  }
  if (kind == AttachmentDownloadActionKind.retry) {
    _tellEndOf(manager, current);
  }
}

/// Show the download [item] as it goes, with what can be done with it.
Future<void> showAttachmentDownloadSheet(BuildContext context, AttachmentDownload item) async {
  final manager = AttachmentDownloadManager.app;
  if (manager == null) {
    return;
  }
  final key = _keyOf(item);
  _openSheets[key] = (_openSheets[key] ?? 0) + 1;
  // This sheet shows the end held while something covered the bars.
  _pendingEnds.remove(key);
  _stopCoverWatch();
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final current = manager.find(item.uid, item.id);
          if (current == null) {
            return const SizedBox.shrink();
          }
          return AttachmentDownloadView(current, inSheet: true);
        },
      ),
    ),
  ).whenComplete(() {
    final left = (_openSheets[key] ?? 1) - 1;
    if (left > 0) {
      _openSheets[key] = left;
    } else {
      _openSheets.remove(key);
    }
    _tellPendingEnds();
  });
}

/// The download [item]: its name, progress or result, and the actions it has. [inSheet] adds the way to the
/// downloads page.
class AttachmentDownloadView extends StatelessWidget {
  /// Constructor.
  const AttachmentDownloadView(this.item, {this.inSheet = false, super.key});

  /// The download.
  final AttachmentDownload item;

  /// Shown in the sheet opened from a post.
  final bool inSheet;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.attachmentDownload;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final failed = item.status == AttachmentDownloadStatus.failed || item.status == AttachmentDownloadStatus.cancelled;
    final message = switch (item.status) {
      AttachmentDownloadStatus.failed => context.displayTextOr(item.message, tr.failedGeneric),
      AttachmentDownloadStatus.cancelled => tr.cancelled,
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.shownName, style: textTheme.titleMedium, maxLines: 3, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 12),
          if (item.status.active) ...[
            LinearProgressIndicator(value: item.status == AttachmentDownloadStatus.queued ? null : item.progress),
            const SizedBox(height: 8),
            Text(attachmentDownloadSizeLine(context, item), style: textTheme.bodySmall),
          ] else if (item.status == AttachmentDownloadStatus.completed)
            Text(attachmentDownloadSizeLine(context, item), style: textTheme.bodySmall)
          else if (message != null)
            Text(
              message,
              key: const ValueKey('attachment-download-message'),
              style: textTheme.bodyMedium?.copyWith(color: failed ? colorScheme.error : null),
            ),
          if (item.notice != null) ...[
            const SizedBox(height: 8),
            Text(
              context.displayText(item.notice!),
              style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final action in attachmentDownloadActionsOf(item, inSheet: inSheet))
                action.primary
                    ? FilledButton.tonalIcon(
                        key: ValueKey('attachment-download-${action.kind.name}'),
                        icon: Icon(action.kind.icon),
                        label: Text(action.kind.label(context)),
                        onPressed: () async => runAttachmentDownloadAction(context, item, action.kind),
                      )
                    : OutlinedButton.icon(
                        key: ValueKey('attachment-download-${action.kind.name}'),
                        icon: Icon(action.kind.icon),
                        label: Text(action.kind.label(context)),
                        onPressed: () async => runAttachmentDownloadAction(context, item, action.kind),
                      ),
            ],
          ),
        ],
      ),
    );
  }
}

/// `1.2 MB / 5.0 MB` while it runs, the size once done.
String attachmentDownloadSizeLine(BuildContext context, AttachmentDownload item) {
  final tr = context.t.attachmentDownload;
  final size = item.shownSize;
  return switch (item.status) {
    AttachmentDownloadStatus.queued => tr.queued,
    AttachmentDownloadStatus.running =>
      size == null
          ? formatDownloadSize(item.received)
          : '${formatDownloadSize(item.received)} / ${formatDownloadSize(size)}',
    _ => size == null ? '' : formatDownloadSize(size),
  };
}

/// What can be done with a download.
enum AttachmentDownloadActionKind {
  /// Stop it.
  cancel(Icons.close),

  /// Start it again.
  retry(Icons.refresh),

  /// Buy the attachment first (the forum's purchase).
  purchase(Icons.shopping_cart_outlined),

  /// Hand the file to the system.
  open(Icons.open_in_new),

  /// Share the file.
  share(Icons.share_outlined),

  /// Save a copy where the user picks.
  saveAs(Icons.save_alt_outlined),

  /// Show the folder of the file.
  showInFolder(Icons.folder_open_outlined),

  /// Open the thread it came from.
  thread(Icons.article_outlined),

  /// Open the downloads page.
  manager(Icons.download_outlined),

  /// Remove it (and its file).
  delete(Icons.delete_outline)
  ;

  const AttachmentDownloadActionKind(this.icon);

  /// Icon.
  final IconData icon;

  /// Label.
  String label(BuildContext context) {
    final tr = context.t.attachmentDownload;
    return switch (this) {
      cancel => tr.cancel,
      retry => tr.retry,
      purchase => tr.purchase,
      open => tr.open,
      share => tr.share,
      saveAs => tr.saveAs,
      showInFolder => tr.showInFolder,
      thread => tr.thread,
      manager => tr.title,
      delete => tr.delete,
    };
  }
}

/// The actions of [item], the main one first (`primary`); [inSheet] adds the downloads page.
List<({AttachmentDownloadActionKind kind, bool primary})> attachmentDownloadActionsOf(
  AttachmentDownload item, {
  bool inSheet = false,
}) {
  final kinds = <AttachmentDownloadActionKind>[
    if (item.status.active) AttachmentDownloadActionKind.cancel,
    if (item.status == AttachmentDownloadStatus.failed && item.purchaseUrl != null)
      AttachmentDownloadActionKind.purchase,
    if (item.status == AttachmentDownloadStatus.failed || item.status == AttachmentDownloadStatus.cancelled)
      AttachmentDownloadActionKind.retry,
    if (item.status == AttachmentDownloadStatus.completed && item.path != null) ...[
      AttachmentDownloadActionKind.open,
      if (canShareDownloadedFile) AttachmentDownloadActionKind.share,
      if (isMobile) AttachmentDownloadActionKind.saveAs,
      if (isDesktop) AttachmentDownloadActionKind.showInFolder,
    ],
    if (!inSheet && item.tid != null) AttachmentDownloadActionKind.thread,
    if (inSheet) AttachmentDownloadActionKind.manager,
    if (!inSheet) AttachmentDownloadActionKind.delete,
  ];
  return [for (final (i, kind) in kinds.indexed) (kind: kind, primary: i == 0)];
}

/// Tell [message] about [title] (the action tapped) where it is seen: from the sheet of a download, on a dialog over it,
/// as a bar of the app's messenger is drawn in the page under the sheet and times out unseen ([_endsCovered]); from
/// anywhere else (the downloads page, the bar of an end) on a bar.
Future<void> _tell(BuildContext context, String title, String message) async {
  if (ModalRoute.of(context) is PopupRoute) {
    await showMessageSingleButtonDialog(context: context, title: title, message: message);
    return;
  }
  showSnackBar(context: context, message: message);
}

/// What is told when doing [kind] with [item] threw.
String _failedText(BuildContext context, AttachmentDownload item, AttachmentDownloadActionKind kind) {
  final tr = context.t.attachmentDownload;
  return switch (kind) {
    AttachmentDownloadActionKind.open => tr.openFailed,
    AttachmentDownloadActionKind.purchase => context.t.openInAppPage.browserLaunchFailed,
    AttachmentDownloadActionKind.retry => tr.downloadFailed(name: _failedName(item)),
    _ => tr.actionFailed(action: kind.label(context)),
  };
}

/// Do [kind] with [item], from a button of its sheet or of the downloads page. What it throws (the system refusing to
/// open or share the file, a copy that could not be written) is logged without what it names and told, not left
/// uncaught: logged whole then (the path of the file under the home directory of the user of the device), and the next
/// start asked whether the app ended abnormally.
Future<void> runAttachmentDownloadAction(
  BuildContext context,
  AttachmentDownload item,
  AttachmentDownloadActionKind kind,
) async {
  try {
    await _runAction(context, item, kind);
  } on Object catch (e) {
    talker.warning('failed to ${kind.name} a download: ${errorWithoutQuote(e)}');
    if (context.mounted) {
      await _tell(context, kind.label(context), _failedText(context, item, kind));
    }
  }
}

/// Do [kind] with [item]; what it throws is left to the caller ([runAttachmentDownloadAction], [_runFromSnackBar]).
Future<void> _runAction(
  BuildContext context,
  AttachmentDownload item,
  AttachmentDownloadActionKind kind,
) async {
  final manager = AttachmentDownloadManager.app;
  final tr = context.t.attachmentDownload;
  final path = item.path;
  // Also from the sheet of a download, or the downloads page, left open while the account was switched.
  if (_forAnotherAccount(item, kind)) {
    await _tell(context, kind.label(context), tr.otherAccount);
    return;
  }
  switch (kind) {
    case AttachmentDownloadActionKind.cancel:
      await manager?.cancel(item.uid, item.id);
    case AttachmentDownloadActionKind.retry:
      await manager?.retry(item.uid, item.id);
    case AttachmentDownloadActionKind.purchase:
      // The forum's purchase, as the link of the post goes. None once the download started again elsewhere: the bar
      // of its failure may still be on screen.
      final url = item.purchaseUrl;
      if (url == null) {
        return;
      }
      await context.dispatchAsUrl(url);
    case AttachmentDownloadActionKind.open:
      final origin = _originOf(context);
      final opened = path != null && await openDownloadedFile(path, origin: origin);
      if (!opened && context.mounted) {
        await _tell(context, kind.label(context), tr.openFailed);
      }
    case AttachmentDownloadActionKind.share:
      if (path != null) {
        await shareDownloadedFile(path, origin: _originOf(context));
      }
    case AttachmentDownloadActionKind.saveAs:
      if (path == null) {
        return;
      }
      final String? saved;
      try {
        saved = await saveDownloadedFileAs(path, item.shownName);
      } on DownloadedFileTooLargeToSaveAs catch (e) {
        // Not a failure: the share sheet (its own button here) saves it without the app reading it whole.
        if (context.mounted) {
          await _tell(
            context,
            kind.label(context),
            tr.saveAsTooLarge(name: item.shownName, size: formatDownloadSize(e.size)),
          );
        }
        return;
      }
      if (saved != null && context.mounted) {
        await _tell(context, kind.label(context), tr.saved(path: saved));
      }
    case AttachmentDownloadActionKind.showInFolder:
      if (path != null) {
        await showDownloadedFileFolder(path);
      }
    case AttachmentDownloadActionKind.thread:
      await context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': item.tid});
    case AttachmentDownloadActionKind.manager:
      final router = GoRouter.of(context);
      Navigator.of(context).pop();
      unawaited(router.pushNamed(ScreenPaths.attachmentDownloads));
    case AttachmentDownloadActionKind.delete:
      // The row of the download on the downloads page goes with it: a failure is told from the navigator above, still
      // there.
      final navigator = Navigator.of(context).context;
      final label = kind.label(context);
      final ok = await showQuestionDialog(
        context: context,
        title: tr.deleteTitle,
        message: tr.deleteMessage(name: item.shownName),
        dangerous: true,
      );
      if (ok ?? false) {
        final deleted = await manager?.remove(item.uid, item.id) ?? true;
        // Off the list all the same, as asked; but the file is still on the device, taking its space, and only the
        // user can delete it now (in a file manager): logged alone, nobody would know.
        if (!deleted && navigator.mounted) {
          await _tell(navigator, label, tr.deleteFileFailed(name: item.shownName));
        }
      }
  }
}

Rect? _originOf(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) {
    return null;
  }
  return box.localToGlobal(Offset.zero) & box.size;
}
