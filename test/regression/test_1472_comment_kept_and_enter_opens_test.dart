// Two small input fixes, one group each. Synthetic data only.
//
// reply-8: the comment (点评) dialog closed on a tap outside it, on Esc and on the system back, and what was typed was
// gone: the text lives in the dialog's own controller. With text typed only Cancel closes it; an empty one still closes
// on any of the three.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/post_comment/repository/post_comment_repository.dart';
import 'package:tsdm_client/features/post_comment/widgets/post_comment_widgets.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

/// The forum's comment window as its AJAX fragment (a forum without the app plugin): the form and its limit.
const _windowFragment = '''
<?xml version="1.0" encoding="utf-8"?>
<root><![CDATA[
<form method="post" id="commentform" action="forum.php?mod=post&amp;action=reply&amp;comment=yes&amp;tid=1000&amp;pid=1001&amp;commentsubmit=yes&amp;infloat=yes">
<input type="hidden" name="formhash" value="XXXXXXXX" />
<input type="hidden" name="handlekey" value="comment" />
<textarea rows="2" cols="50" name="message" id="commentmessage"></textarea>
<button type="submit" id="commentsubmit" name="commentsubmit" value="true"><span>发布</span></button>
<span class="y">还可输入 <strong id="checklen">200</strong> 个字符</span>
</form>
]]></root>
''';

final class _Auth extends Fake implements AuthenticationRepository {
  @override
  int? get effectiveCurrentUid => 1000;
}

Finder get _input => find.byKey(const ValueKey('post-comment-input'));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('reply-8: the comment dialog keeps what was typed', () {
    var sent = 0;
    setUp(() => sent = 0);

    /// A page whose button opens the comment dialog of floor 1001; the window is read, nothing may be sent.
    Future<void> pumpPage(WidgetTester tester) async {
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<PostCommentRepository>.value(
              value: PostCommentRepository(
                get: (_) async => _windowFragment,
                post: (_, _) async {
                  sent++;
                  throw Exception('nothing is sent here');
                },
              ),
            ),
            RepositoryProvider<AuthenticationRepository>.value(value: _Auth()),
          ],
          child: TranslationProvider(
            child: MaterialApp(
              scaffoldMessengerKey: snackbarKey,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async =>
                        showPostCommentDialog(context, 'forum.php?mod=misc&action=comment&tid=1000&pid=1001'),
                    child: const Text('comment'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.text('comment'));
      await tester.pumpAndSettle();
      expect(_input, findsOneWidget, reason: 'the window was read');
    }

    /// The three ways out that ask the dialog first: a tap on the dimmed area, Esc, the system back.
    Map<String, Future<void> Function()> closers(WidgetTester tester) => {
      'a tap outside': () => tester.tapAt(const Offset(8, 8)),
      'Esc': () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      'back': () => tester.binding.handlePopRoute(),
    };

    testWidgets('text typed: a tap outside, Esc and back leave the dialog and its text; Cancel closes it', (
      tester,
    ) async {
      await pumpPage(tester);
      await openDialog(tester);
      await tester.enterText(_input, 'Nice post');
      await tester.pump();

      for (final MapEntry(key: how, value: close) in closers(tester).entries) {
        await close();
        await tester.pumpAndSettle();
        expect(_input, findsOneWidget, reason: how);
        expect(find.text('Nice post'), findsOneWidget, reason: how);
      }

      await tester.tap(find.text(t.general.cancel));
      await tester.pumpAndSettle();
      expect(_input, findsNothing);
      expect(sent, 0);
    });

    testWidgets('nothing typed, or only spaces: a tap outside, Esc and back still close it', (tester) async {
      await pumpPage(tester);
      for (final MapEntry(key: how, value: close) in closers(tester).entries) {
        for (final typed in ['', '   ']) {
          await openDialog(tester);
          await tester.enterText(_input, typed);
          await tester.pump();
          await close();
          await tester.pumpAndSettle();
          expect(_input, findsNothing, reason: '$how with "$typed"');
        }
      }
      expect(sent, 0);
    });
  });
}
