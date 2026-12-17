import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/post/view/fast_reply_edit_template_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/adaptive_ink_response.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// Save [edited], the template once named [oldName], and tell the member how it went in a snack bar.
///
/// The edited one is written first and the old name removed only after that: a failed write leaves the template as it
/// was instead of losing it. A rename onto the name of another template is refused by the edit page, so the write
/// never replaces a different template. When removing the old name fails, both stay (nothing is lost) and the edit
/// still counts as saved.
///
/// Returns whether [edited] was saved.
Future<bool> saveEditedFastReplyTemplate({required String oldName, required FastReplyTemplateModel edited}) async {
  final storage = getIt.get<StorageProvider>();
  if (!await _done(storage.saveFastReplyTemplate(edited), 'save an edited fast reply template')) {
    _tellTemplateSaved(saved: false);
    return false;
  }
  if (edited.name != oldName) {
    await _done(storage.deleteFastReplyTemplateByName(oldName), 'remove the old name of a renamed fast reply template');
  }
  _tellTemplateSaved(saved: true);
  return true;
}

/// Save the new template [created] and tell the member how it went in a snack bar.
///
/// Returns whether it was saved.
Future<bool> saveNewFastReplyTemplate(FastReplyTemplateModel created) async {
  final saved = await _done(
    getIt.get<StorageProvider>().saveFastReplyTemplate(created),
    'save a new fast reply template',
  );
  _tellTemplateSaved(saved: saved);
  return saved;
}

/// Whether [task] succeeded; a failure (a Left, or what the database threw) is logged as failing to [what], without
/// the template's name or content.
Future<bool> _done(AsyncVoidEither task, String what) async {
  try {
    final result = await task.run();
    if (result.isLeft()) {
      talker.warning('failed to $what: ${errorWithoutQuote(result.unwrapErr())}');
      return false;
    }
    return true;
  } on Object catch (e, st) {
    warnWithoutQuote('failed to $what', e, st);
    return false;
  }
}

/// Tell the member whether a reply template was [saved], on the app-level messenger: the card or page that started
/// the save may be rebuilt under a new key as soon as the template list sees the write.
void _tellTemplateSaved({required bool saved}) {
  final context = snackbarKey.currentContext;
  if (context == null) return;
  final tr = context.t.fastReplyTemplate;
  showSnackBar(context: context, message: saved ? tr.editPageTemplateAdded : tr.editPageSaveFailed);
}

/// Actions in popup menu.
enum _MenuAction {
  /// Edit current template.
  edit,

  /// Delete current template.
  delete,
}

/// The action to activate when user tap the card.
enum FastReplyTemplateCardAction {
  /// Do nothing.
  none,

  /// Call `context.pop` with card itself as the popped result.
  popBackSelf,

  /// Open context menu.
  openMenu,
}

/// Card showing fast reply template content.
class FastReplyTemplateCard extends StatefulWidget {
  /// Constructor.
  const FastReplyTemplateCard({
    required this.replyTemplate,
    this.onTap = .none,
    this.onLongPressOrRightClick = .none,
    this.allowEdit = false,
    super.key,
  });

  /// The initial rate template.
  final FastReplyTemplateModel replyTemplate;

  /// Action to do when user tap the card.
  final FastReplyTemplateCardAction onTap;

  /// Adativly call the action when:
  ///
  /// * User long press, mobile only.
  /// * User right clicked, desktop only.
  final FastReplyTemplateCardAction onLongPressOrRightClick;

  /// Flag indicating the template card is editable or not.
  ///
  /// Only set to true when need it.
  final bool allowEdit;

  @override
  State<FastReplyTemplateCard> createState() => _FastReplyTemplateCardState();
}

class _FastReplyTemplateCardState extends State<FastReplyTemplateCard> {
  late FastReplyTemplateModel replyTemplate;

  Future<void> openMenu(Offset globalPosition) async {
    // Get the position where the tap occurred.
    RelativeRect? position;
    position = RelativeRect.fromRect(
      globalPosition & Size.zero, // Rect from the tap position
      Offset.zero & MediaQuery.of(context).size, // Bounding box for the menu
    );

    final tr = context.t.fastReplyTemplate;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) {
      return;
    }

    final action = await showMenu<_MenuAction>(
      context: context,
      position: position,
      items: [
        PopupMenuItem(value: _MenuAction.edit, child: Text(tr.edit)),
        PopupMenuItem(
          value: _MenuAction.delete,
          child: Text(tr.delete, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ),
      ],
    );

    if (action == null || !mounted) {
      return;
    }

    switch (action) {
      case _MenuAction.edit:
        final editResult = await context.pushNamed<FastReplyTemplateModel>(
          ScreenPaths.fastReplyTemplateEdit,
          pathParameters: {'editType': '${FastReplyTemplateEditType.edit.index}'},
          extra: replyTemplate,
        );
        if (editResult == null || !context.mounted) {
          return;
        }
        await saveEditedFastReplyTemplate(oldName: replyTemplate.name, edited: editResult);
      case _MenuAction.delete:
        final delete = await showQuestionDialog(
          context: context,
          title: tr.delete,
          richMessage: tr.deleteConfirm(
            name: TextSpan(
              text: replyTemplate.name,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
          dangerous: true,
        );
        if (delete != true || !context.mounted) {
          return;
        }
        await getIt.get<StorageProvider>().deleteFastReplyTemplateByName(replyTemplate.name).run();
    }
  }

  Future<void> popBack() async {
    context.pop(replyTemplate);
  }

  @override
  void initState() {
    super.initState();
    replyTemplate = widget.replyTemplate;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: AdaptiveInkResponse(
        onTapUp: switch (widget.onTap) {
          .none => null,
          .popBackSelf => (_) => popBack(),
          .openMenu => (pos) async => openMenu(pos.globalPosition),
        },
        onAdaptiveContextTap: switch (widget.onLongPressOrRightClick) {
          .none => null,
          .popBackSelf => (_) async => popBack(),
          .openMenu => (pos) async => openMenu(pos.globalPosition),
        },
        child: Padding(
          padding: edgeInsetsL16T12R16B12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppIconTile(Icons.quickreply_outlined, size: 32),
                  sizedBoxW12H12,
                  Expanded(
                    child: Text(
                      replyTemplate.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (widget.allowEdit) Icon(Icons.more_vert, size: 18, color: colorScheme.onSurfaceVariant),
                ],
              ),
              sizedBoxW8H8,
              AppInsetBlock(
                child: Text(
                  replyTemplate.data.truncate(120, ellipsis: true),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
