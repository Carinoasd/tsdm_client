import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart' show visitedTitleStyle;

/// The title of a section of a work page, a heading for screen readers.
class WorkSectionTitle extends StatelessWidget {
  /// Constructor.
  const WorkSectionTitle(this.text, {this.trailing, super.key});

  /// The title.
  final String text;

  /// What follows it on its line (a link).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 8, 8),
    // A wrap, not a row: with large text on a phone the link would squeeze the title into a column a glyph wide (and
    // still overflow); it goes to a line of its own instead.
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
        ?trailing,
      ],
    ),
  );
}

/// One cover with two lines under it in a row of a work page: a season (app.js `seasonPicker`) or an album (app.js
/// `musicStrip`).
class WorkStripTile extends StatelessWidget {
  /// Constructor.
  const WorkStripTile({
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.dataSaver,
    required this.onTap,
    this.badge,
    this.current = false,
    this.blurred = false,
    super.key,
  });

  /// The name.
  final String title;

  /// The line under it.
  final String subtitle;

  /// The cover, empty for none.
  final String cover;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// Open it; nothing for the season shown, which stays enabled so that the focus it has after a press stays on it.
  final VoidCallback onTap;

  /// The number on the cover, null for none.
  final int? badge;

  /// Whether it is the season shown.
  final bool current;

  /// Blur the cover (a work for adults).
  final bool blurred;

  /// The width of a tile.
  static const double width = 104;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    return SizedBox(
      width: width,
      child: Semantics(
        selected: current,
        button: true,
        label: [
          title,
          subtitle,
          if (badge case final n?) context.t.bgmIndex.wall.threadsCount(n: n),
          // The mark drawn on a blurred cover, which is out of the label's reach.
          if (blurred) context.t.bgmIndex.wall.r18Badge,
        ].where((e) => e.isNotEmpty).join(context.t.bgmIndex.wall.labelSeparator),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1 / 1.4,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: current ? Border.all(color: colorScheme.primary, width: 3) : null,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          WallCover(
                            key: const ValueKey('cover'),
                            url: cover,
                            placeholder: title,
                            dataSaver: dataSaver,
                            blurred: blurred,
                          ),
                          if (badge case final n?)
                            PositionedDirectional(
                              key: const ValueKey('badge'),
                              end: 4,
                              bottom: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colorScheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  child: Text(
                                    '$n',
                                    style: textTheme.labelSmall?.copyWith(color: colorScheme.onSecondaryContainer),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: current ? FontWeight.w700 : FontWeight.w400,
                    color: current ? colorScheme.primary : null,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of [WorkStripTile]s scrolling sideways.
class WorkStrip extends StatelessWidget {
  /// Constructor.
  const WorkStrip({required this.children, super.key});

  /// The tiles.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final textTheme = Theme.of(context).textTheme;
    final height =
        WorkStripTile.width * 1.4 +
        4 +
        scaler.scale((textTheme.bodySmall?.fontSize ?? 12) * 1.45) * 2 +
        scaler.scale((textTheme.labelSmall?.fontSize ?? 11) * 1.5) +
        8;
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => children[i],
      ),
    );
  }
}

/// The threads of a work (app.js `threadList`): newest first, with chips switching the thread type when they are of
/// several, each row opening its thread; in the manage mode, [onEdit] adds an edit button to the rows of the forums the
/// member edits.
class WorkThreads extends StatefulWidget {
  /// Constructor.
  const WorkThreads({
    required this.threads,
    required this.types,
    required this.forums,
    required this.onOpen,
    this.initialType = 0,
    this.onEdit,
    super.key,
  });

  /// The threads.
  final List<BgmIndexThread> threads;

  /// The thread types of the forum, names by id.
  final Map<int, String> types;

  /// The forums of the wall, names by id.
  final Map<int, String> forums;

  /// The type chosen on the wall: the chips start on it when the threads have it.
  final int initialType;

  /// Open a thread.
  final void Function(BgmIndexThread thread) onOpen;

  /// Edit a thread's match; null when it may not be edited.
  final VoidCallback? Function(BgmIndexThread thread)? onEdit;

  @override
  State<WorkThreads> createState() => _WorkThreadsState();
}

class _WorkThreadsState extends State<WorkThreads> {
  /// The type shown, null for all. The plugin's page gives "all" and type 0 (no type) the same value, so that choosing
  /// the threads without a type showed them all; here they are apart.
  late int? _type = _initialType();

  int? _initialType() =>
      widget.initialType != 0 && widget.threads.any((t) => t.typeId == widget.initialType) ? widget.initialType : null;

  @override
  void didUpdateWidget(WorkThreads oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.threads, widget.threads)) {
      _type = _initialType();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.work;
    final counts = bgmIndexTypeCounts(widget.threads);
    final type = counts.containsKey(_type) ? _type : null;
    final shown = bgmIndexThreadsNewestFirst(widget.threads, type: type);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkSectionTitle(tr.threads(n: widget.threads.length)),
        if (widget.threads.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(tr.noThreads, key: const ValueKey('bgmindex-no-threads')),
          ),
        if (counts.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  key: const ValueKey('bgmindex-thread-type-all'),
                  label: Text('${context.t.bgmIndex.wall.all}  ${widget.threads.length}'),
                  selected: type == null,
                  onSelected: (_) => setState(() => _type = null),
                ),
                for (final MapEntry(key: id, value: n) in counts.entries)
                  ChoiceChip(
                    key: ValueKey('bgmindex-thread-type-$id'),
                    label: Text('${_typeName(context, id)}  $n'),
                    selected: type == id,
                    onSelected: (_) => setState(() => _type = id),
                  ),
              ],
            ),
          ),
        for (final t in shown)
          WorkThreadRow(
            key: ValueKey('bgmindex-thread-${t.tid}'),
            thread: t,
            typeName: _typeName(context, t.typeId),
            forum: widget.forums[t.fid] ?? '',
            onTap: () => widget.onOpen(t),
            onEdit: widget.onEdit?.call(t),
          ),
      ],
    );
  }

  String _typeName(BuildContext context, int id) => switch (widget.types[id]) {
    final name? when name.isNotEmpty => context.displayText(name),
    _ => context.t.bgmIndex.work.noType,
  };
}

/// A thread of a work (app.js `threadRow`): its type, title, and the sub-forum, release group, episodes, resolution,
/// size, author, date, replies and views, price and read permission.
class WorkThreadRow extends StatelessWidget {
  /// Constructor.
  const WorkThreadRow({
    required this.thread,
    required this.typeName,
    required this.forum,
    required this.onTap,
    this.onEdit,
    super.key,
  });

  /// The thread.
  final BgmIndexThread thread;

  /// The name of its type.
  final String typeName;

  /// The name of its forum, empty when unknown.
  final String forum;

  /// Open it.
  final VoidCallback onTap;

  /// Edit its match; null for no edit button.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.work;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final t = thread;
    final metaStyle = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    Widget tag(String text) => DecoratedBox(
      decoration: BoxDecoration(color: colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(4)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Text(text, style: textTheme.labelSmall),
      ),
    );
    final meta = <Widget>[
      if (forum.isNotEmpty) tag(context.displayText(forum)),
      if (t.group.isNotEmpty) tag(context.displayText(t.group)),
      if (t.scope.isNotEmpty) Text(t.scope, style: metaStyle),
      if (t.resolution.isNotEmpty) Text(t.resolution, style: metaStyle),
      if (t.size.isNotEmpty) Text(t.size, style: metaStyle),
      if (t.author.isNotEmpty) Text(t.author, style: metaStyle),
      if (t.dateline > 0) Text(bgmIndexDate(t.dateline), style: metaStyle),
      Text(
        tr.stats(replies: t.replies, views: t.views),
        style: metaStyle,
      ),
      if (t.price > 0)
        Text(
          tr.price(n: t.price),
          style: metaStyle?.copyWith(color: colorScheme.tertiary),
        ),
      if (t.readPerm > 0)
        Text(
          tr.readPerm(n: t.readPerm),
          style: metaStyle?.copyWith(color: colorScheme.error),
        ),
    ];
    final subject = context.displayText(t.subject);
    // A thread opened before is dimmed, as in the app's thread lists: a work may have dozens of threads, and which
    // ones were looked at already could not be told.
    final visited = visitMarkOf(context, '${t.tid}') != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                child: Text(
                                  typeName,
                                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onPrimaryContainer),
                                ),
                              ),
                            ),
                          ),
                        ),
                        TextSpan(text: subject),
                      ],
                    ),
                    // The rows lie on the page itself, not on a card.
                    style: visitedTitleStyle(
                      context,
                      textTheme.bodyMedium,
                      visited: visited,
                      background: theme.scaffoldBackgroundColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
                ],
              ),
            ),
          ),
        ),
        if (onEdit case final onEdit?)
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 4),
            child: IconButton(
              key: ValueKey('bgmindex-thread-edit-${t.tid}'),
              tooltip: tr.fixThread(title: subject),
              icon: const Icon(Icons.edit_outlined),
              onPressed: onEdit,
            ),
          ),
      ],
    );
  }
}
