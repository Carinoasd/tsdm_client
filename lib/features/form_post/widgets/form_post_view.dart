import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/post/widgets/image_upload_button.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// The words of a problem [issue] of the field named [label] ([formPostIssues]).
String formPostIssueText(BuildContext context, FormPostIssue issue, String label) {
  final tr = context.t.formPost;
  return switch (issue.kind) {
    FormPostIssueKind.required => tr.required(label: label),
    FormPostIssueKind.choice => tr.choice(label: label),
    FormPostIssueKind.url => tr.url(label: label),
    FormPostIssueKind.number => tr.number(label: label),
    FormPostIssueKind.tooLong => tr.tooLong(label: label, max: issue.max, count: issue.length),
  };
}

/// What the app's own checks find wrong with the form as it is now, in words by key ([FormPostController.issues],
/// [tags] and [subject] as there): the text shown under a field.
Map<String, String> formPostIssueTexts(
  BuildContext context,
  FormPostController controller, {
  bool tags = true,
  String? subject,
}) {
  final tr = context.t.formPost;
  final price = controller.definition.price;
  return controller.issues(
    tags: tags,
    subject: subject,
    describe: (issue, label) => formPostIssueText(context, issue, label),
    required: (label) => tr.required(label: label),
    priceIssue: (value) {
      if (value == null || value < 0 || value > price.max) return tr.priceRange(max: price.max);
      if (value > 0 && value < price.min) return tr.priceMin(min: price.min);
      return null;
    },
  );
}

/// The problems of the form as they are listed ([FormPostController.problems]), each with the key of what it is about
/// ([FormPostController.fieldKeys]): the name of a field and the reason, never what the field holds.
///
/// The forum may tell several things of one field, a line each (a blank one is none). The app's reason for the price
/// is written to stand under the price and names nothing: it gets the name of the price here.
List<(String, String)> _formPostProblemLines(BuildContext context, FormPostController controller) {
  final t = context.t;
  final found = formPostIssueTexts(context, controller);
  return [
    for (final MapEntry(:key, value: text) in controller.problems(found).entries)
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty)
          (
            key,
            key == '_price' && found.containsKey(key)
                ? t.general.labelValue(
                    label: t.formPost.price(unit: controller.definition.price.unit),
                    value: line,
                  )
                : line,
          ),
  ];
}

/// The first of what the element [field] draws that takes the focus (the input of a field, the first of its choices),
/// null for none.
FocusNode? _firstFocusIn(BuildContext field) {
  bool within(FocusNode node) {
    var found = false;
    node.context?.visitAncestorElements((element) {
      found = element == field;
      return !found;
    });
    return found;
  }

  return FocusScope.of(field, createDependency: false).traversalDescendants.where(within).firstOrNull;
}

/// List the problems of the form ([FormPostController.problems]) over the page, following the form while open. A tap
/// on one closes the list and goes to its field: brought on screen, then the cursor put into it.
///
/// A help to find what to put right, checked by nothing: what is sent is decided by the checks before it and by the
/// forum, as without the list.
Future<void> showFormPostProblems(BuildContext context, FormPostController controller) async {
  // Nothing gets the cursor back when the list closes: a field typed in before would be scrolled to as the keyboard
  // comes back, against the field gone to.
  FocusManager.instance.primaryFocus?.unfocus();
  final key = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final lines = _formPostProblemLines(context, controller);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: edgeInsetsL16R16B12,
                child: Text(context.t.formPost.problemCount(count: lines.length), style: theme.textTheme.titleMedium),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final (key, text) in lines)
                      ListTile(
                        contentPadding: edgeInsetsL16R16,
                        leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                        title: Text(text),
                        // What is told of the form as a whole is written above the form by a check: before one there
                        // is nowhere to go to.
                        onTap: key.isEmpty && !controller.errors.containsKey(key)
                            ? null
                            : () => Navigator.of(context).pop(key),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
  if (key == null || !context.mounted) return;
  // Its field may be of a group not shown, drawn from the next frame on.
  controller.showMoreOf(key);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final field = controller.fieldKeys[key]?.currentContext;
    if (field == null || !field.mounted) return;
    // The cursor once the field is in place: a text field given the cursor brings its caret on screen itself, the
    // shortest way, which would stop this scroll and may leave the reason under the field off the screen.
    unawaited(
      Scrollable.ensureVisible(field, duration: const Duration(milliseconds: 250), alignment: 0.1).then((_) {
        if (field.mounted) _firstFocusIn(field)?.requestFocus();
      }),
    );
  });
}

/// The count of the problems of the form ([FormPostController.problems]) for the bar under it, following the form as
/// it is written and gone with the last problem; a tap lists them ([showFormPostProblems]).
class FormPostProblemsChip extends StatelessWidget {
  /// Constructor.
  const FormPostProblemsChip({required this.controller, this.enabled = true, super.key});

  /// The form.
  final FormPostController controller;

  /// Whether a tap opens the list.
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final count = _formPostProblemLines(context, controller).length;
      if (count == 0) {
        return sizedBoxEmpty;
      }
      // One node for a screen reader, which says the count and takes the tap: a live region, told again as the count
      // changes.
      return MergeSemantics(
        key: const ValueKey('form-post-problems'),
        child: Semantics(
          liveRegion: true,
          child: ActionChip(
            avatar: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
            label: Text(context.t.formPost.problemCount(count: count)),
            onPressed: enabled ? () => unawaited(showFormPostProblems(context, controller)) : null,
          ),
        ),
      );
    },
  );
}

/// The tags of the thread a forum asks for ([FormPostDefinition.bookTag]), two fields side by side on wide windows.
class FormPostBookTagFields extends StatelessWidget {
  /// Constructor.
  const FormPostBookTagFields({required this.controller, required this.en, this.enabled = true, super.key});

  /// The form.
  final FormPostController controller;

  /// English names.
  final bool en;

  /// Whether the fields take input.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tag = controller.definition.bookTag;
    if (tag == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        Widget field(
          String name,
          TextEditingController text,
          String label,
          String hint,
          int max, {
          required bool required,
        }) => KeyedSubtree(
          key: controller.fieldKeys.putIfAbsent(name, GlobalKey.new),
          child: TextField(
            controller: text,
            enabled: enabled,
            inputFormatters: [if (max > 0) LengthLimitingTextInputFormatter(max)],
            decoration: InputDecoration(
              labelText: required ? '$label *' : label,
              helperText: hint.isEmpty ? null : hint,
              helperMaxLines: 3,
              errorText: controller.errors[name],
              errorMaxLines: 3,
            ),
          ),
        );
        return _HalfPair(
          first: field(
            tag.name1,
            controller.bookTag1,
            en && tag.label1En.isNotEmpty ? tag.label1En : tag.label1,
            tag.hint1,
            tag.max1,
            required: tag.required1,
          ),
          second: field(
            tag.name2,
            controller.bookTag2,
            en && tag.label2En.isNotEmpty ? tag.label2En : tag.label2,
            tag.hint2,
            tag.max2,
            required: tag.required2,
          ),
        );
      },
    );
  }
}

/// The room of a remove button where there is none (the first box of a multi-address field, the first field of the
/// base of the groups): the same button unseen, as wide as the others on every platform (48 on a phone, 40 on a
/// desktop), taking neither a tap nor the focus, and not read out (the website's `fp-multi-ph`).
const _removeSlot = Visibility(
  visible: false,
  maintainSize: true,
  maintainAnimation: true,
  maintainState: true,
  // Never shown nor read out: no tooltip to give.
  // extra_lints: no-tooltip
  child: IconButton(onPressed: null, icon: Icon(Icons.remove_circle_outline)),
);

/// Two widgets side by side on wide windows, one above the other on phones.
class _HalfPair extends StatelessWidget {
  const _HalfPair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < MediaQuery.textScalerOf(context).scale(560)
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, sizedBoxW12H12, second])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              sizedBoxW12H12,
              Expanded(child: second),
            ],
          ),
  );
}

/// The form of the forms plugin for a new thread ([FormPostController]): the template to write in, its intro, the
/// product reader, the tags, the fields of the template (the hidden ones left out) and the price.
///
/// [leading] comes first (the thread type). [onPickImages] uploads images into a textarea (its key, where the images
/// go); none offers no upload. While [uploading], no other template is chosen and no group removed.
class FormPostView extends StatefulWidget {
  /// Constructor.
  const FormPostView({
    required this.controller,
    required this.repository,
    required this.fid,
    this.leading,
    this.onPickImages,
    this.editsImagesByDefault = false,
    this.enabled = true,
    this.uploading = false,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// The form.
  final FormPostController controller;

  /// The plugin.
  final FormPostRepository repository;

  /// The forum.
  final String fid;

  /// Shown above the form.
  final Widget? leading;

  /// Upload images from a source into the textarea of the key.
  final void Function(String key, ImageUploadSource source, {required bool edit})? onPickImages;

  /// Whether an image opens the image editor first by default.
  final bool editsImagesByDefault;

  /// Whether the form takes input.
  final bool enabled;

  /// Whether images are going up: each goes into a field of the template chosen, whose values another template drops,
  /// and a group removed moves up or hides.
  final bool uploading;

  /// The padding around the form.
  final EdgeInsetsGeometry padding;

  @override
  State<FormPostView> createState() => _FormPostViewState();
}

class _FormPostViewState extends State<FormPostView> {
  final _fetchUrl = TextEditingController();

  /// Changes when a choice of template was cancelled: the picker is made again and shows the template still chosen.
  int _pickerSerial = 0;

  FormPostController get _c => widget.controller;

  @override
  void dispose() {
    _fetchUrl.dispose();
    super.dispose();
  }

  Future<void> _chooseTemplate(int? id) async {
    if (id == null || id == _c.template?.id) return;
    if (_c.hasContent) {
      final tr = context.t.formPost;
      final ok = await showQuestionDialog(
        context: context,
        title: tr.switchTemplate,
        message: tr.switchTemplateMessage,
      );
      if (!mounted) return;
      if (!(ok ?? false)) {
        setState(() => _pickerSerial++);
        return;
      }
    }
    // Not while an image goes up ([FormPostView.uploading]): the picker takes no choice then, but its question may
    // have been open when the image began. The image goes into a field of this template, which another one drops.
    if (widget.uploading) {
      setState(() => _pickerSerial++);
      return;
    }
    _c.selectTemplate(id);
    _fetchUrl.clear();
  }

  Future<void> _fetch() async {
    final template = _c.template;
    final tr = context.t.formPost;
    final url = _fetchUrl.text.trim();
    if (template == null || _c.fetching) return;
    if (url.isEmpty) {
      showSnackBar(context: context, message: tr.fetchEmpty);
      return;
    }
    // The form of this read, whatever is shown when it ends: told the read is over even when the view is gone.
    final form = _c..fetching = true;
    FormPostFetchResult result;
    try {
      result = await widget.repository.fetch(
        fid: widget.fid,
        template: template.id,
        url: url,
        coverAids: _c.coverAids,
        en: _c.en,
      );
    } on FormPostRequestFailed catch (e) {
      if (mounted) {
        // A read that took too long may still be going on at the forum, which keeps what it read: told to try again.
        final message = e.code == FormPostRepository.timedOutCode ? tr.fetchTimedOut : e.message;
        showSnackBar(context: context, message: message.isEmpty ? tr.requestFailed : message);
      }
      return;
    } on Object {
      if (mounted) showSnackBar(context: context, message: tr.requestFailed);
      return;
    } finally {
      form.fetching = false;
    }
    if (!mounted || !identical(form, _c) || _c.template?.id != template.id) return;
    _c.keepCover(result);
    var onlyEmpty = false;
    final conflicts = _c.fetchConflicts(result);
    if (conflicts.isNotEmpty) {
      final choice = await _askChoice(
        context,
        title: tr.fetchOverwrite,
        message: tr.fetchOverwriteMessage(fields: conflicts.join(context.t.general.listSeparator)),
        first: tr.fetchReplace,
        second: tr.fetchOnlyEmpty,
      );
      if (choice == null || !mounted) return;
      onlyEmpty = choice == 2;
    }
    final filled = _c.applyFetch(result, onlyEmpty: onlyEmpty);
    final what = [result.store, result.title, result.artist].where((e) => e.isNotEmpty).join(' / ');
    // The cover as the website tells it: what the reader says of it, else that it was saved as an attachment.
    final cover = result.coverNote.isNotEmpty ? result.coverNote : (result.coverAttach ? tr.fetchCoverAttached : '');
    final read = tr.fetchDone(what: what, count: filled);
    final done = cover.isEmpty ? read : tr.fetchCover(text: read, cover: cover);
    showSnackBar(
      context: context,
      message: result.warnings.isEmpty
          ? done
          : tr.fetchWarnings(text: done, warnings: result.warnings.join(context.t.general.clauseSeparator)),
    );
  }

  /// The focus node of the wrapper around the field [key] (base and group fields, [_field]), null when not on screen.
  FocusNode? _wrapperOf(String key) {
    final element = _c.fieldKeys[key]?.currentContext;
    return element == null ? null : Focus.maybeOf(element, createDependency: false);
  }

  /// Put the cursor into the first input of the field [key] once it is drawn.
  void _focusFieldAfterFrame(String key) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _wrapperOf(key)?.traversalDescendants.firstOrNull?.requestFocus();
  });

  void _addGroup() {
    if (_c.openMoreGroup() case final key?) _focusFieldAfterFrame(key);
  }

  /// A group was removed since the last frame: the remove buttons on the screen still carry the indices of before.
  bool _groupRemoved = false;

  void _removeGroup(int index) {
    final more = _c.more;
    // A second press before the next frame (a double tap in a slow frame, a key repeated) comes from a button drawn
    // before the first one: the group at its index now is the next one, moved up, which nobody asked to remove.
    if (more == null || _groupRemoved) return;
    _groupRemoved = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _groupRemoved = false);
    // Where the cursor is: in the group removed, or in one after it (a tap on the button leaves it in the field).
    ({int group, int field})? at;
    for (var i = index; i < more.groups.length && at == null; i++) {
      for (final (k, key) in more.groups[i].indexed) {
        if (_wrapperOf(key)?.hasFocus ?? false) {
          at = (group: i, field: k);
          break;
        }
      }
    }
    _c.removeMoreGroup(index);
    if (at == null) return;
    if (at.group > index) {
      // Its text moved up a group: the cursor goes with it.
      final target = more.groups[at.group - 1];
      _focusFieldAfterFrame(at.field < target.length ? target[at.field] : target.first);
      return;
    }
    if (_c.moreShown(index)) return;
    // The group went: the cursor goes to the first field of the group shown before it, else to the base.
    final before = [
      for (var i = index - 1; i >= 0; i--)
        if (_c.moreShown(i)) more.groups[i].first,
    ];
    _focusFieldAfterFrame(before.firstOrNull ?? more.base.first);
  }

  /// Where the button that shows another group goes: after `key`, the last field of the base and of the groups shown
  /// in the order of the template, drawn or hidden by its condition (the button stays: the website's would go with
  /// it); `canAdd` while a group is not shown. Null for a template without groups.
  ({String key, bool canAdd})? _moreAdd(FormPostTemplate template) {
    final more = _c.more;
    if (more == null) return null;
    final shown = [
      for (var i = 0; i < more.groups.length; i++)
        if (_c.moreShown(i)) i,
    ];
    final keys = {...more.base, for (final i in shown) ...more.groups[i]};
    final key = template.fields.where((f) => keys.contains(f.key)).lastOrNull?.key;
    return key == null ? null : (key: key, canAdd: shown.length < more.groups.length);
  }

  /// The offer to fill the empty fields with the values the member sent last in this forum with the template chosen
  /// ([FormPostController.fillLastValues]), or once filled how many were, and the button taking them out; null when
  /// there is neither. Off while nothing may change the form (a request going on, a product page read).
  Widget? _lastValuesBar(BuildContext context) {
    final filled = _c.lastValuesFilled;
    if (filled == 0 && !_c.canFillLastValues) return null;
    final tr = context.t.formPost.lastValues;
    final colorScheme = Theme.of(context).colorScheme;
    final foreground = colorScheme.onSecondaryContainer;
    final enabled = widget.enabled && !_c.fetching;
    final buttonStyle = TextButton.styleFrom(foregroundColor: foreground, visualDensity: VisualDensity.compact);
    return AppInsetBlock(
      key: const ValueKey('form-post-last-values'),
      color: colorScheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: Row(
        children: [
          Icon(Icons.history_outlined, size: 20, color: foreground),
          sizedBoxW12H12,
          Expanded(
            child: Text(
              filled > 0 ? tr.filled(count: filled) : tr.hint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ),
          if (filled > 0)
            TextButton(
              key: const ValueKey('form-post-last-values-undo'),
              style: buttonStyle,
              onPressed: enabled ? _c.undoLastValues : null,
              child: Text(tr.undo),
            )
          else
            TextButton(
              key: const ValueKey('form-post-last-values-fill'),
              style: buttonStyle,
              onPressed: enabled ? _c.fillLastValues : null,
              child: Text(tr.fill),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final template = _c.template;
        final en = _c.en;
        final tr = context.t.formPost;
        final theme = Theme.of(context);
        final hidden = _c.hidden;
        final generalError = _c.errors[''];
        return SingleChildScrollView(
          padding: widget.padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_lastValuesBar(context) case final bar?) ...[bar, sizedBoxW12H12],
              if (widget.leading case final leading?) ...[leading, sizedBoxW12H12],
              if (_c.definition.templates.length > 1) ...[
                DropdownButtonFormField<int>(
                  style: AppTheme.dropdownStyle(context),
                  key: ValueKey('form-post-template-${template?.id}-$_pickerSerial'),
                  initialValue: template?.id,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr.templatePicker),
                  items: [
                    for (final t in _c.definition.templates)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text(t.nameIn(en: _c.appEnglish), overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  // Not while a product page is read (its answer is for the template chosen), nor while an image goes up
                  // (into a field of this template).
                  onChanged: widget.enabled && !_c.fetching && !widget.uploading
                      ? (id) => unawaited(_chooseTemplate(id))
                      : null,
                ),
                sizedBoxW12H12,
              ],
              if (template != null && template.introIn(en: en).trim().isNotEmpty) ...[
                Text(
                  template.introIn(en: en).trim(),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                sizedBoxW12H12,
              ],
              if (generalError != null) ...[
                KeyedSubtree(
                  key: _c.fieldKeys.putIfAbsent('', GlobalKey.new),
                  child: AppNoticeBanner(message: generalError, tone: AppNoticeTone.error, selectable: true),
                ),
                sizedBoxW12H12,
              ],
              if (template != null && template.readsPage) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('form-post-fetch-url'),
                        controller: _fetchUrl,
                        enabled: widget.enabled && !_c.fetching,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(labelText: tr.fetchUrl),
                        onSubmitted: (_) => unawaited(_fetch()),
                      ),
                    ),
                    sizedBoxW8H8,
                    Padding(
                      padding: edgeInsetsT8,
                      child: FilledButton.tonal(
                        key: const ValueKey('form-post-fetch'),
                        onPressed: widget.enabled && !_c.fetching ? () => unawaited(_fetch()) : null,
                        child: _c.fetching
                            ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(tr.fetchButton),
                      ),
                    ),
                  ],
                ),
                sizedBoxW12H12,
              ],
              if (_c.definition.bookTag != null) ...[
                FormPostBookTagFields(controller: _c, en: _c.appEnglish, enabled: widget.enabled),
                sizedBoxW12H12,
              ],
              if (template != null) _fields(context, template, hidden, en),
              if (_c.asksPrice) ...[sizedBoxW12H12, _price(context)],
              sizedBoxW12H12,
            ],
          ),
        );
      },
    );
  }

  Widget _fields(BuildContext context, FormPostTemplate template, Set<String> hidden, bool en) => LayoutBuilder(
    builder: (context, constraints) {
      final twoColumns = constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
      final half = twoColumns ? (constraints.maxWidth - 12) / 2 : constraints.maxWidth;
      // The groups not shown ([FormPostController.moreHidden]) are off the screen, not hidden: still sent.
      final moreHidden = _c.moreHidden;
      final add = _moreAdd(template);
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final f in template.fields) ...[
            if (!hidden.contains(f.key) && !moreHidden.contains(f.key))
              SizedBox(
                width: f.half && f.type != FormPostFieldType.heading ? half : constraints.maxWidth,
                child: _field(template, f, hidden, en),
              ),
            if (add != null && f.key == add.key)
              SizedBox(
                width: constraints.maxWidth,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  // Off once every group is shown, not gone (as the poll editor's choices).
                  child: TextButton.icon(
                    key: const ValueKey('form-post-more-add'),
                    icon: const Icon(Icons.add),
                    label: Text(context.t.formPost.addGroup),
                    onPressed: widget.enabled && add.canAdd ? _addGroup : null,
                  ),
                ),
              ),
          ],
        ],
      );
    },
  );

  /// The field [f] drawn: a group's first field drawn with the button that removes the group, the base's first field
  /// with the room of one ([_removeSlot]) so that the fields end at the same place.
  Widget _field(FormPostTemplate template, FormPostField f, Set<String> hidden, bool en) {
    Widget view = _FormPostFieldView(
      key: ValueKey('form-post-field-${template.id}-${f.key}'),
      controller: _c,
      field: f,
      en: en,
      enabled: widget.enabled,
      repository: widget.repository,
      onPickImages: widget.onPickImages,
      editsImagesByDefault: widget.editsImagesByDefault,
    );
    final more = _c.more;
    if (more == null) {
      return KeyedSubtree(key: _c.fieldKeys.putIfAbsent(f.key, GlobalKey.new), child: view);
    }
    // The first field of its group the conditions do not hide: one hidden takes no button with it.
    final group = more.groups.indexWhere((keys) => keys.where((k) => !hidden.contains(k)).firstOrNull == f.key);
    if (group >= 0 || f.key == more.base.first) {
      view = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: view),
          if (group >= 0)
            IconButton(
              tooltip: context.t.formPost.removeGroup,
              icon: const Icon(Icons.remove_circle_outline),
              // Not while an image goes up ([FormPostView.uploading]): it may be for a field of this group, which
              // would then hold the next group's text, or be off the screen.
              onPressed: widget.enabled && !widget.uploading ? () => _removeGroup(group) : null,
            )
          else
            _removeSlot,
        ],
      );
    }
    view = KeyedSubtree(key: _c.fieldKeys.putIfAbsent(f.key, GlobalKey.new), child: view);
    // Around the base and the groups: tells whether the cursor is in the field ([_wrapperOf]) and puts it into the
    // field's first input, itself never focused.
    return more.base.contains(f.key) || more.groups.any((g) => g.contains(f.key))
        ? Focus(skipTraversal: true, canRequestFocus: false, child: view)
        : view;
  }

  Widget _price(BuildContext context) {
    final price = _c.definition.price;
    final tr = context.t.formPost;
    return KeyedSubtree(
      key: _c.fieldKeys.putIfAbsent('_price', GlobalKey.new),
      child: TextField(
        key: const ValueKey('form-post-price'),
        controller: _c.price,
        enabled: widget.enabled,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: tr.price(unit: price.unit),
          errorText: _c.errors['_price'],
          errorMaxLines: 3,
        ),
      ),
    );
  }
}

/// One field of the form.
class _FormPostFieldView extends StatelessWidget {
  const _FormPostFieldView({
    required this.controller,
    required this.field,
    required this.en,
    required this.enabled,
    required this.repository,
    required this.onPickImages,
    required this.editsImagesByDefault,
    super.key,
  });

  final FormPostController controller;
  final FormPostField field;
  final bool en;
  final bool enabled;
  final FormPostRepository repository;
  final void Function(String key, ImageUploadSource source, {required bool edit})? onPickImages;
  final bool editsImagesByDefault;

  /// None for a checkbox without a label (`has_sub`): its choices say it all, as on the website.
  String? get _label => field.type == FormPostFieldType.checkbox && field.labelIn(en: en).isEmpty
      ? null
      : field.required
      ? '${field.labelIn(en: en)} *'
      : field.labelIn(en: en);

  String? get _help => field.helpIn(en: en).trim().isEmpty ? null : field.helpIn(en: en).trim();

  String? get _placeholder => field.placeholderIn(en: en).isEmpty ? null : field.placeholderIn(en: en);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = controller.errors[field.key];
    switch (field.type) {
      case FormPostFieldType.heading:
        // Its help under it, as the website prints it: often who sees the part it heads (everyone, or buyers alone).
        final help = _help;
        return Padding(
          padding: edgeInsetsT8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(field.labelIn(en: en), style: theme.textTheme.titleSmall),
              if (help != null)
                Text(help, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        );
      case FormPostFieldType.select:
        final value = controller.valueOf(field) as String;
        return DropdownButtonFormField<String>(
          style: AppTheme.dropdownStyle(context),
          initialValue: field.options.any((o) => o.value == value) ? value : '',
          isExpanded: true,
          decoration: InputDecoration(
            labelText: _label,
            helperText: _help,
            helperMaxLines: 4,
            errorText: error,
            errorMaxLines: 3,
          ),
          items: [
            DropdownMenuItem(
              value: '',
              child: Text(_placeholder ?? '', overflow: TextOverflow.ellipsis),
            ),
            for (final o in field.options)
              DropdownMenuItem(
                value: o.value,
                child: Text(o.labelIn(en: en), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: enabled ? (v) => controller.setValue(field, v ?? '') : null,
        );
      case FormPostFieldType.radio || FormPostFieldType.checkbox:
        final list = field.isList ? (controller.valueOf(field) as List).cast<String>() : null;
        final one = field.isList ? null : controller.valueOf(field) as String;
        return InputDecorator(
          decoration: InputDecoration(
            labelText: _label,
            helperText: _help,
            helperMaxLines: 4,
            errorText: error,
            errorMaxLines: 3,
            border: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
          child: Padding(
            padding: edgeInsetsT4,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final o in field.options)
                  if (list != null)
                    FilterChip(
                      label: Text(o.labelIn(en: en)),
                      selected: list.contains(o.value),
                      onSelected: enabled
                          // The choices checked now: two taps before a rebuild keep both.
                          ? (on) => controller.setValue(field, [
                              for (final x in field.options)
                                if (x.value == o.value ? on : (controller.valueOf(field) as List).contains(x.value))
                                  x.value,
                            ])
                          : null,
                    )
                  else
                    ChoiceChip(
                      label: Text(o.labelIn(en: en)),
                      selected: one == o.value,
                      onSelected: enabled ? (on) => controller.setValue(field, on ? o.value : '') : null,
                    ),
              ],
            ),
          ),
        );
      case FormPostFieldType.textarea:
        return Focus(
          onFocusChange: (focused) {
            if (focused) controller.lastTextArea = field.key;
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller.textController(field),
                enabled: enabled,
                // Grows with its text: a field scrolling inside the page took the drags meant for the page.
                minLines: 4,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(
                  labelText: _label,
                  hintText: _placeholder,
                  helperText: _help,
                  helperMaxLines: 4,
                  errorText: error,
                  errorMaxLines: 3,
                  alignLabelWithHint: true,
                  counterText: field.maxLength > 0 ? null : '',
                ),
              ),
              Row(
                children: [
                  if (onPickImages case final pick? when enabled)
                    ImageUploadButton(
                      editsByDefault: editsImagesByDefault,
                      onPicked: (source, {required edit}) {
                        controller.lastTextArea = field.key;
                        pick(field.key, source, edit: edit);
                      },
                    ),
                  IconButton(
                    icon: const Icon(Icons.bookmarks_outlined),
                    tooltip: context.t.formPost.userTemplates.title,
                    onPressed: enabled
                        ? () => unawaited(showFormPostUserTemplates(context, controller, field, repository))
                        : null,
                  ),
                ],
              ),
            ],
          ),
        );
      case FormPostFieldType.url when field.isMulti:
        return _MultiUrlField(
          controller: controller,
          field: field,
          en: en,
          enabled: enabled,
          label: _label,
          help: _help,
          placeholder: _placeholder,
          error: error,
        );
      case FormPostFieldType.text || FormPostFieldType.url || FormPostFieldType.number:
        final text = controller.textController(field);
        return TextField(
          controller: text,
          enabled: enabled,
          keyboardType: switch (field.type) {
            FormPostFieldType.url => TextInputType.url,
            FormPostFieldType.number => const TextInputType.numberWithOptions(signed: true, decimal: true),
            _ => TextInputType.text,
          },
          decoration: InputDecoration(
            labelText: _label,
            hintText: _placeholder,
            helperText: _help,
            helperMaxLines: 4,
            errorText: error,
            errorMaxLines: 3,
            // Suggestions: any text may still be typed.
            suffixIcon: field.options.isEmpty || !enabled
                ? null
                : PopupMenuButton<String>(
                    icon: const Icon(Icons.arrow_drop_down),
                    tooltip: context.t.formPost.suggestions,
                    onSelected: (v) => controller.setValue(field, v),
                    itemBuilder: (context) => [
                      for (final o in field.options)
                        PopupMenuItem(
                          value: o.value,
                          child: Text(o.labelIn(en: en)),
                        ),
                    ],
                  ),
          ),
        );
    }
  }
}

/// The boxes of a multi-address field ([FormPostField.isMulti], fp.js `multiControl`): an address each, under one
/// label, help and error; a button under them adds a box, one beside each box after the first removes it.
class _MultiUrlField extends StatefulWidget {
  const _MultiUrlField({
    required this.controller,
    required this.field,
    required this.en,
    required this.enabled,
    required this.label,
    required this.help,
    required this.placeholder,
    required this.error,
  });

  final FormPostController controller;
  final FormPostField field;
  final bool en;
  final bool enabled;
  final String? label;
  final String? help;
  final String? placeholder;
  final String? error;

  @override
  State<_MultiUrlField> createState() => _MultiUrlFieldState();
}

class _MultiUrlFieldState extends State<_MultiUrlField> {
  // Per box: its text field and its remove button, to tell whether the focus is in a row removed and to put it into a
  // box. Owned here, disposed after the frame a box goes (its widgets still hold them until then).
  final _boxFocus = <TextEditingController, FocusNode>{};
  final _removeFocus = <TextEditingController, FocusNode>{};

  void _focusAfterFrame(TextEditingController c) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _boxFocus[c]?.requestFocus();
  });

  void _add() {
    if (widget.controller.addLine(widget.field) case final c?) _focusAfterFrame(c);
  }

  /// Remove the box [c]: found by itself when pressed, not by its place at the last build, as the row may be gone
  /// already (a second press before the next frame: a double tap in a slow frame, a key repeated), and the place of
  /// the last build would then name the box after it, or none.
  void _remove(TextEditingController c) {
    final lines = widget.controller.lineControllers(widget.field);
    final index = lines.indexOf(c);
    if (index < 1) return;
    final hadFocus = (_boxFocus[c]?.hasFocus ?? false) || (_removeFocus[c]?.hasFocus ?? false);
    final above = lines[index - 1];
    widget.controller.removeLine(widget.field, index);
    // Without it the keyboard would close with the row gone.
    if (hadFocus) _focusAfterFrame(above);
  }

  /// Let go of the focus nodes of the boxes no longer in [lines], disposed after the frame.
  void _prune(List<TextEditingController> lines) {
    final gone = [
      for (final c in _boxFocus.keys)
        if (!lines.contains(c)) c,
    ];
    if (gone.isEmpty) return;
    final nodes = [
      for (final c in gone) ...[?_boxFocus.remove(c), ?_removeFocus.remove(c)],
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final n in nodes) {
        n.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final n in [..._boxFocus.values, ..._removeFocus.values]) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.formPost;
    final f = widget.field;
    final lines = widget.controller.lineControllers(f);
    _prune(lines);
    final name = f.nameIn(en: widget.en);
    return InputDecorator(
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.help,
        helperMaxLines: 4,
        errorText: widget.error,
        errorMaxLines: 3,
        border: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      ),
      child: Padding(
        padding: edgeInsetsT4,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, c) in lines.indexed)
              // Keyed on its outermost widget: a row keeps its state when one above it goes. A gap above the boxes
              // after the first, as between the other fields: outlined, they would touch.
              Padding(
                key: ObjectKey(c),
                padding: i == 0 ? EdgeInsets.zero : edgeInsetsT8,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      // Each box named as the field, as the website's `aria-label`.
                      child: Semantics(
                        label: name,
                        child: TextField(
                          controller: c,
                          focusNode: _boxFocus.putIfAbsent(c, FocusNode.new),
                          enabled: widget.enabled,
                          keyboardType: TextInputType.url,
                          // Not one line: a field of one line drops the line breaks of a paste before anything sees
                          // them, gluing the addresses into one. A long address wraps.
                          maxLines: null,
                          onChanged: (_) {
                            if (widget.controller.splitLine(f, c) case final last?) _focusAfterFrame(last);
                          },
                          decoration: InputDecoration(hintText: i == 0 ? widget.placeholder : null),
                        ),
                      ),
                    ),
                    if (i == 0)
                      // As wide as the remove buttons of the boxes after it: the boxes end at the same place.
                      _removeSlot
                    else
                      IconButton(
                        focusNode: _removeFocus.putIfAbsent(c, FocusNode.new),
                        tooltip: tr.removeLine,
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: widget.enabled ? () => _remove(c) : null,
                      ),
                  ],
                ),
              ),
            // Off at the limit, not gone (as the poll editor's choices): it tells the member there is one.
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.add),
                label: Text(tr.addLine),
                onPressed: widget.enabled && lines.length < f.multi ? _add : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ask a question with two answers besides cancel: 1 for [first], 2 for [second], null when cancelled.
Future<int?> _askChoice(
  BuildContext context, {
  required String title,
  required String message,
  required String first,
  required String second,
}) => showDialog<int>(
  context: context,
  builder: (context) => RootPage(
    DialogPaths.question,
    AlertDialog(
      title: AppDialogTitle(icon: Icons.help_outline, title: title),
      content: SelectableText(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.t.general.cancel)),
        TextButton(onPressed: () => Navigator.pop(context, 2), child: Text(second)),
        TextButton(onPressed: () => Navigator.pop(context, 1), child: Text(first)),
      ],
    ),
  ),
);

/// Ask a name, [initial] filled in; null when cancelled or empty.
Future<String?> _askName(BuildContext context, {required String title, String initial = ''}) => showDialog<String>(
  context: context,
  builder: (context) => RootPage(DialogPaths.question, _NameDialog(title: title, initial: initial)),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});

  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: AppDialogTitle(icon: Icons.bookmark_add_outlined, title: widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      inputFormatters: [LengthLimitingTextInputFormatter(40)],
      decoration: InputDecoration(labelText: context.t.formPost.userTemplates.name),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.t.general.cancel)),
      TextButton(onPressed: _done, child: Text(context.t.general.ok)),
    ],
  );
}

/// The member's own templates of the textarea [field] (`我的模板`): pick one to put into the field (replacing what is
/// there or inserted at the cursor), save the field's text as one, rename or delete one.
Future<void> showFormPostUserTemplates(
  BuildContext context,
  FormPostController controller,
  FormPostField field,
  FormPostRepository repository,
) async {
  final tr = context.t.formPost;
  List<FormPostUserTemplate> items;
  try {
    // Asked again each time: a template saved on the website (or another device) meanwhile is listed.
    items = await repository.userTemplates(refresh: true, en: controller.en);
  } on FormPostRequestFailed catch (e) {
    if (context.mounted) showSnackBar(context: context, message: e.message.isEmpty ? tr.requestFailed : e.message);
    return;
  } on Object {
    if (context.mounted) showSnackBar(context: context, message: tr.requestFailed);
    return;
  }
  if (!context.mounted) return;
  final picked = await showModalBottomSheet<FormPostUserTemplate>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) =>
        _UserTemplatesSheet(controller: controller, field: field, repository: repository, items: items),
  );
  if (picked == null || !context.mounted) return;
  final text = controller.textController(field);
  if (text.text.trim().isEmpty) {
    controller.setValue(field, picked.content);
  } else {
    final choice = await _askChoice(
      context,
      title: tr.userTemplates.applyTitle,
      message: picked.name,
      first: tr.userTemplates.replace,
      second: tr.userTemplates.insert,
    );
    if (choice == null || !context.mounted) return;
    if (choice == 1) {
      controller.setValue(field, picked.content);
    } else {
      controller.insertInto(field.key, picked.content);
    }
  }
  unawaited(repository.noteUserTemplateUsed(picked.id));
}

class _UserTemplatesSheet extends StatefulWidget {
  const _UserTemplatesSheet({
    required this.controller,
    required this.field,
    required this.repository,
    required this.items,
  });

  final FormPostController controller;
  final FormPostField field;
  final FormPostRepository repository;
  final List<FormPostUserTemplate> items;

  @override
  State<_UserTemplatesSheet> createState() => _UserTemplatesSheetState();
}

class _UserTemplatesSheetState extends State<_UserTemplatesSheet> {
  late List<FormPostUserTemplate> _items = widget.items;
  bool _busy = false;

  bool get _en => widget.controller.en;

  void _tell(String message) {
    if (mounted) showSnackBar(context: context, message: message);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on FormPostRequestFailed catch (e) {
      if (mounted) _tell(e.message.isEmpty ? context.t.formPost.requestFailed : e.message);
    } on Object {
      if (mounted) _tell(context.t.formPost.requestFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    _items = await widget.repository.userTemplates(en: _en);
  }

  /// Save [content] as [name] ([id] 0 for a new one); a name taken asks to save over that one. [fieldKey]: the field
  /// the template belongs to (`fkey`, by which the website lists it first there), this one unless given: the plugin
  /// writes it again with the template, and a template renamed keeps its own, as the website does.
  Future<void> _save({required String name, required String content, int id = 0, String? fieldKey}) async {
    final tr = (
      saved: context.t.formPost.userTemplates.saved,
      failed: context.t.formPost.requestFailed,
      overwrite: context.t.formPost.userTemplates.overwrite,
    );
    var saved = await widget.repository.saveUserTemplate(
      name: name,
      content: content,
      id: id,
      fieldKey: fieldKey ?? widget.field.key,
      en: _en,
    );
    if (saved case FormPostTemplateNameTaken(id: final taken, name: final takenName) when id == 0) {
      if (!mounted) return;
      final ok = await showQuestionDialog(
        context: context,
        title: tr.overwrite(name: takenName),
        message: name,
      );
      if (!(ok ?? false) || !mounted) return;
      saved = await widget.repository.saveUserTemplate(
        name: name,
        content: content,
        id: taken,
        fieldKey: widget.field.key,
        en: _en,
      );
    }
    switch (saved) {
      case FormPostTemplateStored():
        await _reload();
        _tell(tr.saved);
      case FormPostTemplateNameTaken(:final message) || FormPostTemplateRefused(:final message):
        _tell(message.isEmpty ? tr.failed : message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.formPost.userTemplates;
    final content = widget.controller.textController(widget.field).text;
    return SafeArea(
      child: Padding(
        padding: edgeInsetsL16R16B12,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(tr.title, style: Theme.of(context).textTheme.titleMedium)),
                TextButton.icon(
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: Text(tr.save),
                  onPressed: _busy
                      ? null
                      : () async {
                          if (content.trim().isEmpty) {
                            _tell(tr.fieldEmpty);
                            return;
                          }
                          final name = await _askName(context, title: tr.save);
                          if (name == null || !mounted) return;
                          await _run(() => _save(name: name, content: content));
                        },
                ),
              ],
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(tr.empty, textAlign: TextAlign.center),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final item in _items)
                      ListTile(
                        title: Text(item.name),
                        subtitle: Text(
                          item.content.replaceAll(RegExp(r'\s+'), ' '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: _busy ? null : () => Navigator.pop(context, item),
                        trailing: PopupMenuButton<int>(
                          enabled: !_busy,
                          onSelected: (action) async {
                            if (action == 1) {
                              final name = await _askName(context, title: tr.rename, initial: item.name);
                              if (name == null || name == item.name || !mounted) return;
                              await _run(
                                () => _save(name: name, content: item.content, id: item.id, fieldKey: item.fieldKey),
                              );
                            } else {
                              final ok = await showQuestionDialog(
                                context: context,
                                title: tr.delete,
                                message: tr.deleteConfirm(name: item.name),
                                dangerous: true,
                              );
                              if (!(ok ?? false) || !mounted) return;
                              await _run(() async {
                                await widget.repository.deleteUserTemplate(item.id, en: _en);
                                await _reload();
                              });
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(value: 1, child: Text(tr.rename)),
                            PopupMenuItem(value: 2, child: Text(tr.delete)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
