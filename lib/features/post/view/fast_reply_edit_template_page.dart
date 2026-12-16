import 'package:chat_bottom_container/chat_bottom_container.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/constants.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/editor/widgets/editor_frame.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/editor/widgets/toolbar.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/themes/app_surfaces.dart';
import 'package:tsdm_client/utils/bbcode/spoiler_normalizer.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// Type of editing the fast reply template.
enum FastReplyTemplateEditType {
  /// Create a new one.
  create,

  /// Edit one we already have.
  edit,
}

enum _BottomPanelType { none, keyboard, toolbar }

/// Page to edit template.
class FastReplyTemplateEditPage extends StatefulWidget {
  /// Constructor.
  const FastReplyTemplateEditPage(this.editType, this.initialValue, {super.key});

  /// Type of the edit.
  final FastReplyTemplateEditType editType;

  /// Optional initial template value.
  final FastReplyTemplateModel? initialValue;

  @override
  State<FastReplyTemplateEditPage> createState() => _FastReplyTemplateEditPageState();
}

class _FastReplyTemplateEditPageState extends State<FastReplyTemplateEditPage> with LoggerMixin {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController nameController;
  late final BBCodeEditorController dataController;

  /// Allow override same name template.
  bool allowOverride = false;

  final panelController = ChatBottomPanelContainerController<_BottomPanelType>();

  // A template is itself a saved reply: the quick phrases stay out of it.
  final disabledFeatures = Set<EditorFeatures>.from(defaultFullScreenDisabledEditorFeatures)
    ..remove(EditorFeatures.free)
    ..add(EditorFeatures.quickPhrases);

  _BottomPanelType panelType = _BottomPanelType.none;

  late final FocusNode focusNode;

  /// Allow reply bar full screen.
  ///
  /// Will not restrict reply bar height when set to true.
  late bool fullScreen;

  // TODO: Fix duplicate with same logic in post edit page.
  Widget _buildMobileToolbar(BuildContext context) {
    return ChatBottomPanelContainer<_BottomPanelType>(
      controller: panelController,
      inputFocusNode: focusNode,
      otherPanelWidget: (type) {
        return switch (type) {
          null => sizedBoxEmpty,
          _BottomPanelType.none => sizedBoxEmpty,
          _BottomPanelType.keyboard => sizedBoxEmpty,
          _BottomPanelType.toolbar => Align(
            child: EditorToolbar(
              bbcodeController: dataController,
              disabledFeatures: disabledFeatures,
              editorFocusNode: focusNode,
            ),
          ),
        };
      },
      onPanelTypeChange: (p, data) {
        switch (p) {
          case ChatBottomPanelType.none:
            panelType = _BottomPanelType.none;
          case ChatBottomPanelType.keyboard:
            panelType = _BottomPanelType.keyboard;
            // TODO: Remove the setState after tricky removed.
            // Some button in editor that use a popup menu does not reset
            // fullScreen flag as we are doing some tricky thing in toolbar.
            //
            // Font size button overridden with an empty font size button
            // option is so:
            //
            // QuillToolbarFontSizeButtonOptions(afterButtonPressed: () {}),
            //
            // Manually set to false.
            if (fullScreen) {
              setState(() {
                fullScreen = false;
              });
            }
          case ChatBottomPanelType.other:
            switch (data) {
              case null:
                panelType = _BottomPanelType.none;
              case _BottomPanelType.none:
                panelType = _BottomPanelType.none;
              case _BottomPanelType.keyboard:
                panelType = _BottomPanelType.keyboard;
              case _BottomPanelType.toolbar:
                panelType = _BottomPanelType.toolbar;
            }
        }
      },
      panelBgColor: AppSurfaces.of(context).bar,
    );
  }

  /// Build the row of editor controls under the writing area.
  Widget _buildControlRow(BuildContext context, EdgeInsets horizontalPadding) {
    return EditorControlBar(
      padding: horizontalPadding.add(edgeInsetsT4B4),
      leading: [
        // Only control expand or collapse on mobile platforms.
        // For desktop, always expand the toolbar.
        if (isMobile)
          IconButton(
            icon: const Icon(Icons.expand),
            tooltip: context.t.bbcodeEditor.toolbar,
            selectedIcon: Icon(Icons.expand_outlined, color: Theme.of(context).primaryColor),
            isSelected: fullScreen,
            onPressed: () {
              setState(() {
                fullScreen = !fullScreen;
              });
              if (fullScreen) {
                panelController.updatePanelType(ChatBottomPanelType.other, data: _BottomPanelType.toolbar);
              } else {
                panelController.updatePanelType(ChatBottomPanelType.keyboard);
              }
            },
          ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    nameController = TextEditingController(text: widget.initialValue?.name ?? '');
    final parserEnabled = getIt.get<SettingsRepository>().currentSettings.enableEditorBBCodeParser;
    if (parserEnabled) {
      dataController = buildBBCodeEditorController()..loadText(widget.initialValue?.data ?? '\n', parse: true);
    } else {
      dataController = buildBBCodeEditorController(
        initialText: switch (widget.initialValue?.data) {
          final d? => normalizeBlockMarkerNesting(d),
          null => null,
        },
      );
    }
    focusNode = FocusNode();
    fullScreen = isDesktop;
  }

  @override
  void dispose() {
    nameController.dispose();
    dataController.dispose();
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.fastReplyTemplate;

    final body = FutureBuilder(
      future: getIt.get<StorageProvider>().getAllFastReplyTemplate().run(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          error('failed to load all fast reply templates: ${snapshot.error}');
          return AppStateView(error: true, icon: Icons.error_outline, message: context.t.general.failedToLoad);
        }

        if (!snapshot.hasData) {
          return const CenteredCircularIndicator();
        }

        final result = snapshot.data!;
        if (result.isLeft()) {
          error('failed to unpack fast reply all templates result: ${result.unwrapErr()}');
          return AppStateView(error: true, icon: Icons.error_outline, message: context.t.general.failedToLoad);
        }

        final allTemplates = result.unwrap();

        return Form(
          key: _formKey,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final horizontal = appCenteredPadding(constraints.maxWidth, maxWidth: appReadingMaxWidth);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Template name.
                  Padding(
                    padding: horizontal.add(edgeInsetsT12),
                    child: TextFormField(
                      controller: nameController,
                      decoration: InputDecoration(labelText: tr.name),
                      validator: (v) {
                        if (v == null || v.isEmpty) {
                          return tr.editPageNameNotEmpty;
                        }

                        // Duplicate check. The name is the key of a template: saving under the name of another one
                        // replaces it, so a renamed template may not take the name of another (keeping its own is
                        // fine), and a new one only with the override switched on.
                        final ownName = widget.editType == FastReplyTemplateEditType.edit
                            ? widget.initialValue?.name
                            : null;
                        final mayReplace = widget.editType == FastReplyTemplateEditType.create && allowOverride;
                        if (!mayReplace && v != ownName && allTemplates.any((e) => e.name == v)) {
                          return tr.editPageAlreadyExists;
                        }

                        return null;
                      },
                    ),
                  ),
                  // Only offered while drafting a new template: overriding one with the same name.
                  if (widget.editType == FastReplyTemplateEditType.create)
                    Padding(
                      padding: horizontal,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.editPageOverride),
                        value: allowOverride,
                        onChanged: (v) => setState(() => allowOverride = v),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: horizontal.add(const EdgeInsets.symmetric(vertical: 12)),
                      child: EditorFrame(
                        focusNode: focusNode,
                        child: RichEditor(autoFocus: true, controller: dataController, editorFocusNode: focusNode),
                      ),
                    ),
                  ),
                  if (isDesktop)
                    ColoredBox(
                      color: AppSurfaces.of(context).bar,
                      child: Padding(
                        padding: horizontal.add(edgeInsetsT4),
                        child: EditorToolbar(
                          bbcodeController: dataController,
                          disabledFeatures: disabledFeatures,
                          editorFocusNode: focusNode,
                        ),
                      ),
                    ),
                  _buildControlRow(context, horizontal),
                  if (isMobile) _buildMobileToolbar(context),
                ],
              );
            },
          ),
        );
      },
    );

    return Scaffold(
      // Required by chat_bottom_container in the reply bar.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(switch (widget.editType) {
          FastReplyTemplateEditType.create => tr.editPageTitle,
          FastReplyTemplateEditType.edit => tr.edit,
        }),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_outlined),
            tooltip: tr.editPageSaveTemplate,
            onPressed: () async {
              if (!_formKey.currentState!.validate()) {
                return;
              }

              if (!context.mounted) {
                return;
              }

              // Told saved (or not) by the page that writes it, once the write is done.
              context.pop(FastReplyTemplateModel(name: nameController.text, data: dataController.toForumBBCode()));
            },
          ),
        ],
      ),
      body: SafeArea(bottom: false, child: body),
    );
  }
}
