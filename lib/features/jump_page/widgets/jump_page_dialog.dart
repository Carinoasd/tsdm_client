import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';

/// A dialog to ask jump page info from user before jump page.
class JumpPageDialog extends StatefulWidget {
  /// Constructor.
  const JumpPageDialog({required this.current, required this.max, this.min = 0, super.key})
    : assert(max >= min, 'max index should be not less than min'),
      assert(current > 0, 'current page index should be large than 0'),
      assert(min <= current, 'current should larger than min'),
      assert(current <= max, 'current should no more than max');

  /// Current page number.
  final int current;

  /// Minimum page number.
  final int min;

  /// Maximum page number.
  final int max;

  @override
  State<JumpPageDialog> createState() => _JumpPageDialogState();
}

class _JumpPageDialogState extends State<JumpPageDialog> {
  late int currentPage;
  late final TextEditingController textController;
  late final FocusNode focusNode;

  /// Whether the field lost focus while the app was not in the foreground; see [_selectAllOnFocus].
  bool _focusLostInBackground = false;

  @override
  void initState() {
    super.initState();
    currentPage = widget.current;
    textController = TextEditingController(text: '$currentPage');
    focusNode = FocusNode()..addListener(_selectAllOnFocus);
  }

  @override
  void dispose() {
    super.dispose();
    textController.dispose();
    focusNode.dispose();
  }

  /// Select [page], kept within the pages of the thread.
  void _select(int page) => setState(() {
    currentPage = page.clamp(widget.min, widget.max);
    textController.text = '$currentPage';
  });

  /// Select the whole number when the field gets focus, so that typing replaces the page shown instead of being
  /// appended to it (5 typed after 3 would make 35).
  ///
  /// The field's own `selectAllOnFocus` does not do it for a tap, the usual way in: it leaves the caret where the tap
  /// put it. This listener runs after that, as focus changes are applied after the gesture handler that placed it.
  ///
  /// The focus that desktop takes from the field while the app is in the background and gives back on return does not
  /// select the number again, as the field's own select-all does not: the member may be halfway through typing it.
  void _selectAllOnFocus() {
    if (!focusNode.hasFocus) {
      final state = WidgetsBinding.instance.lifecycleState;
      _focusLostInBackground = state != null && state != AppLifecycleState.resumed;
      return;
    }
    if (_focusLostInBackground) {
      _focusLostInBackground = false;
      return;
    }
    textController.selection = TextSelection(baseOffset: 0, extentOffset: textController.text.length);
  }

  /// The page typed in the field, kept within the pages; null when the field is empty.
  int? _typedPage() {
    final text = textController.text;
    if (text.isEmpty) {
      return null;
    }
    // Only digits get into the field: a number that does not parse is too long for an int, past the last page.
    return (int.tryParse(text) ?? widget.max).clamp(widget.min, widget.max);
  }

  /// Close the dialog with the page to go to, for OK and for the keyboard's Go key: the typed page kept within the
  /// pages (150 of 120 pages goes to 120), or, when the field is empty, the page the header shows.
  /// Pops nothing when that is the current page.
  ///
  /// The page is written back to the field first, so that the field shows it with the slider while the dialog closes.
  void _confirm() {
    final typed = _typedPage();
    if (typed != null) {
      _select(typed);
    }
    if (currentPage != widget.current) {
      // Page changed.
      context.pop(currentPage);
    } else {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final atStart = currentPage <= math.max(widget.min, 1);
    final atEnd = currentPage >= widget.max;
    return CustomAlertDialog.sync(
      title: Text(context.t.jumpDialog.title),
      content: Column(
        children: [
          // The page OK goes to, of the last page, on a line of its own. Between the four buttons below it got what
          // they left of the dialog's width: about 32 dp on a 412 dp wide phone, cut to "3 /…", and none on a 320 dp
          // one.
          Text(
            '$currentPage / ${widget.max}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          // Quick steps: first, previous, next and last page, with the platform's own tooltips. Scaled down only where
          // the four do not fit, instead of overflowing the dialog: a screen under 320 dp wide (a large display size,
          // a narrow window).
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.first_page),
                  tooltip: localizations.firstPageTooltip,
                  onPressed: atStart ? null : () => _select(math.max(widget.min, 1)),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  tooltip: localizations.previousPageTooltip,
                  onPressed: atStart ? null : () => _select(currentPage - 1),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  tooltip: localizations.nextPageTooltip,
                  onPressed: atEnd ? null : () => _select(currentPage + 1),
                ),
                IconButton(
                  icon: const Icon(Icons.last_page),
                  tooltip: localizations.lastPageTooltip,
                  onPressed: atEnd ? null : () => _select(widget.max),
                ),
              ],
            ),
          ),
          Slider(
            autofocus: true,
            // Since flutter 3.29
            // ignore: deprecated_member_use
            year2023: false,
            max: widget.max.toDouble(),
            min: widget.min.toDouble(),
            divisions: math.max(widget.max - 1, 1),
            label: '$currentPage',
            value: currentPage.toDouble(),
            onChanged: (v) => setState(() {
              currentPage = v.round();
              textController.text = currentPage.toString();
            }),
          ),
          sizedBoxW12H12,
          TextField(
            controller: textController,
            focusNode: focusNode,
            decoration: const InputDecoration(
              border: UnderlineInputBorder(),
              constraints: BoxConstraints(maxWidth: 100),
            ),
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter(RegExp(r'\d'), allow: true)],
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.go,
            onChanged: (_) {
              // The header and the slider show where OK goes. The field keeps what was typed: rewriting it on each key
              // would fight the cursor.
              final page = _typedPage();
              if (page != null) {
                setState(() => currentPage = page);
              }
            },
            onSubmitted: (_) => _confirm(),
          ),
        ],
      ),
      actions: [
        TextButton(child: Text(context.t.general.cancel), onPressed: () => context.pop()),
        TextButton(onPressed: _confirm, child: Text(context.t.general.ok)),
      ],
    );
  }
}
