import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/post/view/fast_reply_edit_template_page.dart';
import 'package:tsdm_client/features/post/widgets/fast_reply_template_card.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// Page to view all templates for fast reply.
class FastReplyTemplatePage extends StatefulWidget {
  /// Constructor.
  const FastReplyTemplatePage({required this.pick, super.key});

  /// Pick template or edit one.
  final bool pick;

  @override
  State<FastReplyTemplatePage> createState() => _FastReplyTemplatePageState();
}

class _FastReplyTemplatePageState extends State<FastReplyTemplatePage> with LoggerMixin {
  @override
  Widget build(BuildContext context) {
    final tr = context.t.fastReplyTemplate;
    final stream = getIt.get<StorageProvider>().watchAllFastReplyTemplate();

    final body = StreamBuilder(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          error('failed to load fast reply templates: ${snapshot.error!}');
          return AppStateView(error: true, icon: Icons.error_outline, message: context.t.general.failedToLoad);
        }

        if (!snapshot.hasData) {
          return const CenteredCircularIndicator();
        }

        final allTemplates = snapshot.data!;

        if (allTemplates.isEmpty) {
          return AppStateView(icon: Icons.quickreply_outlined, message: tr.empty);
        }

        return AppCenteredList(
          builder: (context, horizontal, width) {
            final columns = appColumnsFor(width);
            return ListView.separated(
              padding: horizontal.add(edgeInsetsT12).add(context.safePadding()),
              itemCount: appRowCount(allTemplates.length, columns),
              separatorBuilder: (_, _) => appListSeparator,
              itemBuilder: (context, row) => AppColumnsRow(
                row: row,
                columns: columns,
                count: allTemplates.length,
                itemBuilder: (context, index) {
                  final e = allTemplates[index];
                  return FastReplyTemplateCard(
                    key: ValueKey('FastReplyTemplateCard_${e.hashCode}'),
                    replyTemplate: e,
                    allowEdit: !widget.pick,
                    onTap: widget.pick ? .popBackSelf : .openMenu,
                    onLongPressOrRightClick: .openMenu,
                  );
                },
              ),
            );
          },
        );
      },
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pick ? tr.pick : tr.title),
        actions: [
          // Add new reply template.
          IconButton(
            icon: const Icon(Icons.add_outlined),
            tooltip: tr.editPageTitle,
            onPressed: () async {
              final editResult = await context.pushNamed<FastReplyTemplateModel>(
                ScreenPaths.fastReplyTemplateEdit,
                pathParameters: {'editType': '${FastReplyTemplateEditType.create.index}'},
              );

              if (editResult == null || !context.mounted) {
                return;
              }

              await saveNewFastReplyTemplate(editResult);
            },
          ),
        ],
      ),
      body: SafeArea(bottom: false, top: false, child: body),
    );
  }
}
