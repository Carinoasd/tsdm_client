/// Copying or exporting a floor wrote each attachment's link as `name (address)`. That address,
/// `forum.php?mod=attachment&aid=<token>`, carries the base64 of `aid|key|time|uid|tid`: the uid of the account the
/// page was served to and a download token the forum made for it. Copying a floor to send it to someone handed both
/// over. The forum's icon of each attachment's file type was written as a picture with its address
/// (`[圖片] <forum>/static/image/filetype/zip.gif`), and the select and copy dialog of a floor without text threw on
/// "share" (the share sheet refuses an empty text) and said "copied" for nothing on "copy all".
///
/// Now an attachment's link is its name and an inline picture whose address carries the token is the picture mark
/// alone, on both paths a floor's html comes from (the plugin's `body_html`, the web page's `div.pcb`), in plain text,
/// Markdown, the thread export and the PDF; the file type icons are left out; every other link keeps its address. The
/// dialog without text has both buttons disabled.
///
/// Synthetic floors and recorded samples only: no network, nothing is sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/thread/v1/utils/post_export.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_pdf_builder.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_pdf_content.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/widgets/copy_content_dialog.dart';
import 'package:universal_html/parsing.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// The `aid` of the address the forum gives attachment [aid] for the account 1000 in thread 1: the base64 of
/// `aid|key|time|uid|tid`, as the forum puts it in a query.
String _token(int aid) => Uri.encodeQueryComponent(base64Encode(utf8.encode('$aid|f1f2f3f4|1700000000|1000|1')));

/// The download address of attachment [aid] in html, relative as the forum writes it, or on [host].
String _download(int aid, {String host = ''}) => '${host}forum.php?mod=attachment&amp;aid=${_token(aid)}';

const _pid = '990001';

/// The `div.pcb` of a floor of the web page as the forum prints its attachments: a file shown in the content after its
/// file type icon, a picture shown in the content whose address carries the token (the forum writes it so for the
/// pictures of a purchase), a file linked by its whole address on the forum's host (with and without `www`), the list
/// below the content (a file, and one the account has to buy), a link to another forum's attachment and a link of the
/// author. The tips are hidden by their style, as on the page.
final String _webPcb = [
  '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr><td class="t_f" id="postmessage_$_pid">',
  '附件如下<br />\n<ignore_js_op>\n',
  '<img src="static/image/filetype/rar.gif" border="0" class="vm" alt="" />\n',
  '<span style="white-space: nowrap" id="attach_11" onmouseover="showMenu({\'ctrlid\':this.id,\'pos\':\'12\'})">\n',
  '<a href="${_download(11)}" target="_blank">notes.rar</a>\n',
  '<em class="xg1">(1.50 KB, 下载次数: 3)</em>\n</span>\n',
  '<div class="tip tip_4" id="attach_11_menu" style="position: absolute; display: none" disautofocus="true">',
  '<div class="tip_c xs0"><div class="y">2026-11-01 12:00 上传</div>点击文件名下载附件</div></div>\n',
  '</ignore_js_op>\n<br />\n<ignore_js_op>\n',
  '<img id="aimg_12" aid="12" src="static/image/common/none.gif" ',
  'zoomfile="${_download(12)}&amp;noupdate=yes&amp;nothumb=yes" file="${_download(12)}&amp;noupdate=yes" ',
  'class="zoom" width="320" inpost="1" />\n',
  '<div class="tip tip_4 aimg_tip" id="aimg_12_menu" style="position: absolute; display: none">',
  '<div class="xs0"><p><strong>cover.jpg</strong> <em class="xg1">(74.86 KB, 下载次数: 0)</em></p>',
  '<p><a href="${_download(12)}&amp;nothumb=yes" target="_blank">下载附件</a></p></div></div>\n',
  '</ignore_js_op>\n<br />\n',
  '整個網址 <a href="${_download(13, host: '$baseUrl/')}" target="_blank">備份.zip</a> ',
  '不帶 www <a href="${_download(13, host: 'http://$baseHostAlt/')}" target="_blank">備份二.zip</a><br />\n',
  '別站的附件 <a href="https://example.com/forum.php?mod=attachment&amp;aid=OTHER" target="_blank">別站.zip</a> ',
  '與說明 <a href="https://example.com/page" target="_blank">說明</a></td></tr></table>\n',
  '<div class="pattl">\n<ignore_js_op>\n<dl class="tattl">\n',
  '<dt><img src="static/image/filetype/zip.gif" border="0" class="vm" alt="" /></dt>\n',
  '<dd>\n<p class="attnm"><a href="${_download(14)}" id="aid14" target="_blank">pack.zip</a>\n',
  '<div class="tip tip_4" id="aid14_menu" style="display: none"><div class="tip_c"><p>点击文件名下载附件</p></div></div>',
  '</p>\n<p>2.00 MB, 下载次数: 1</p>\n</dd>\n</dl>\n</ignore_js_op>\n',
  '<ignore_js_op>\n<dl class="tattl">\n',
  '<dt><img src="$baseUrl/static/image/filetype/av.gif" border="0" class="vm" alt="" /></dt>\n',
  '<dd>\n<p class="attnm"><a href="forum.php?mod=misc&amp;action=attachpay&amp;aid=15&amp;tid=1" ',
  'onclick="showWindow(\'attachpay\', this.href)">paid.mp3</a></p>\n',
  '<p>1.20 MB, 下载次数: 3</p>\n</dd>\n</dl>\n</ignore_js_op>\n</div>\n</div>',
].join();

/// The floor of the thread page whose `div.pcb` is [_webPcb], read as the web page is read.
Post _webFloor() {
  final doc = parseHtmlDocument('''
<div id="post_$_pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&amp;goto=findpost&amp;ptid=1&amp;pid=$_pid"><em>2</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb">$_webPcb</div></div>
</td>
</tr></tbody></table></div>''');
  return Post.fromPostNode(doc.querySelector('div#post_$_pid')!, 1)!;
}

/// The first floor of the plugin's answer `thread_v14_attachments.json` (pid 4989), as the thread page reads it: a
/// picture shown in the content (its address a file of the forum, no token), a file the account has to buy after its
/// file type icon, a zip in the list below the content after its icon, and the tips of both with the download links.
Post _pluginFloor() {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v14_attachments.json').readAsStringSync());
  return threadPageFromApi(json as Map<String, dynamic>, 1).postList.firstWhere((e) => e.postID == '4989');
}

String _plain(String html) => postHtmlToText(html, format: PostExportFormat.plainText);
String _md(String html) => postHtmlToText(html, format: PostExportFormat.markdown);

/// Nothing of an attachment's address of the forum: neither the address nor its token.
void _expectNoAttachmentAddress(String text) {
  expect(text, isNot(contains('$baseUrl/forum.php?mod=attachment')));
  expect(text, isNot(contains('$baseHostAlt/forum.php?mod=attachment')));
  // The tokens of the plugin's answer (aid 562, 563 for the account 35) and of the web floor (the account 1000).
  for (final token in [
    'NTYy',
    'NTYz',
    for (final aid in [11, 12, 13, 14]) _token(aid),
  ]) {
    expect(text, isNot(contains(token)), reason: token);
  }
  expect(text, isNot(contains('filetype')));
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });

  group('plain text and Markdown', () {
    test('a floor of the plugin: the zip by its name, no file type icon; the pictures and other links as before', () {
      final html = _pluginFloor().data;

      final plain = _plain(html);
      _expectNoAttachmentAddress(plain);
      final lines = plain.split('\n');
      expect(lines, contains('tsdmapp270_note.zip'), reason: 'the name alone on its line, as the list prints it');
      expect(lines, contains('153 Bytes, 下载次数: 7'));
      // The pictures of the floor, the attachment shown in the content among them: its address is a file of the forum.
      expect(lines, contains('$exportImageMark https://example.com/a.png'));
      expect(
        lines,
        contains('$exportImageMark $baseUrl/data/attachment/forum/202610/16/095551dcacw748nxjowxnk.png'),
      );
      expect(exportImageMark.allMatches(plain), hasLength(2), reason: 'the two file type icons are no pictures');
      expect(plain, contains('連結 (https://example.com/)'));
      // The purchase of an attachment carries no token: a link as any other.
      expect(
        plain,
        contains('tsdmapp270_paid.png ($baseUrl/forum.php?mod=misc&action=attachpay&aid=564&tid=9200046)'),
      );

      final md = _md(html);
      _expectNoAttachmentAddress(md);
      expect(md.split('\n'), contains('tsdmapp270_note.zip'));
      expect(md, contains('![](https://example.com/a.png)'));
      expect(md, contains('![]($baseUrl/data/attachment/forum/202610/16/095551dcacw748nxjowxnk.png)'));
      expect(md, contains('[連結](https://example.com/)'));
      expect(md, contains('[tsdmapp270_paid.png]($baseUrl/forum.php?mod=misc&action=attachpay&aid=564&tid=9200046)'));
    });

    test(
      'a floor of the web page: each attachment by its name, the picture whose address is the token by its mark',
      () {
        final html = _webFloor().data;

        final plain = _plain(html);
        _expectNoAttachmentAddress(plain);
        expect(plain.split('\n'), [
          '附件如下',
          'notes.rar (1.50 KB, 下载次数: 3)',
          exportImageMark,
          '整個網址 備份.zip 不帶 www 備份二.zip',
          '別站的附件 別站.zip (https://example.com/forum.php?mod=attachment&aid=OTHER) 與說明 說明 (https://example.com/page)',
          '',
          'pack.zip',
          '',
          '2.00 MB, 下载次数: 1',
          '',
          'paid.mp3 ($baseUrl/forum.php?mod=misc&action=attachpay&aid=15&tid=1)',
          '',
          '1.20 MB, 下载次数: 3',
        ]);

        final md = _md(html);
        _expectNoAttachmentAddress(md);
        // The lines without the two spaces of a hard break.
        final mdLines = md.split('\n').map((l) => l.trimRight()).toList();
        expect(mdLines, anyElement(startsWith('notes.rar ')));
        expect(mdLines, containsAll([exportImageMark, '整個網址 備份.zip 不帶 www 備份二.zip', 'pack.zip']));
        expect(md, contains('[別站.zip](https://example.com/forum.php?mod=attachment&aid=OTHER)'));
        expect(md, contains('[說明](https://example.com/page)'));
        expect(md, contains('[paid.mp3]($baseUrl/forum.php?mod=misc&action=attachpay&aid=15&tid=1)'));
      },
    );

    test('the thread export of both floors', () {
      for (final format in PostExportFormat.values) {
        final text = buildThreadExportOfFloors(
          title: 't',
          floors: [
            for (final (i, post) in [_pluginFloor(), _webFloor()].indexed)
              (pid: post.postID, hot: false, floor: i + 1, author: 'Alice', time: null, html: post.data),
          ],
          format: format,
          url: '$baseUrl/forum.php?mod=viewthread&tid=1',
        );
        _expectNoAttachmentAddress(text);
        expect(text, contains('tsdmapp270_note.zip'), reason: '$format');
        expect(text, contains('notes.rar'), reason: '$format');
        expect(text, contains('pack.zip'), reason: '$format');
      }
    });

    test('an address that does not parse or whose query does not decode is no attachment and stops nothing', () async {
      const html =
          '<a href="http://[x]/forum.php?mod=attachment&amp;aid=1">a</a> '
          '<a href="forum.php?mod=attachment&amp;aid=1&amp;q=%FF">b</a>';
      const expected =
          'a (http://[x]/forum.php?mod=attachment&aid=1) b ($baseUrl/forum.php?mod=attachment&aid=1&q=%FF)';
      expect(_plain(html), expected);
      // A thread of many floors is exported in an isolate, where the app's logger is not set up.
      expect(await compute(_plain, html), expected);
    });
  });

  group('PDF', () {
    test('an attachment is its name without a link; the picture is still fetched, other links keep theirs', () {
      final blocks = pdfBlocksOf(_webFloor().data);
      final spans = [
        for (final b in blocks)
          if (b is PdfParagraph) ...b.spans,
      ];
      expect(
        {
          for (final s in spans)
            if (s.link != null) s.text.trim(): s.link,
        },
        {
          '別站.zip': 'https://example.com/forum.php?mod=attachment&aid=OTHER',
          '說明': 'https://example.com/page',
          'paid.mp3': '$baseUrl/forum.php?mod=misc&action=attachpay&aid=15&tid=1',
        },
      );
      final text = spans.map((s) => s.text).join();
      for (final name in ['備份.zip', '備份二.zip', 'pack.zip']) {
        expect(text, contains(name));
      }
      expect(blocks.whereType<PdfAttachmentBlock>().map((b) => b.name), ['notes.rar (1.50 KB, 下载次数: 3)']);
      // The picture is had with the account's address, as the floor shows it; what the PDF writes is below.
      expect(blocks.whereType<PdfImageBlock>().map((b) => b.url), [
        '$baseUrl/forum.php?mod=attachment&aid=${_token(12)}&noupdate=yes&nothumb=yes',
      ]);
    });

    test("a picture that could not be had is the mark, without the address when it is the account's", () async {
      final pdf = await buildThreadPdf(
        ThreadPdfJob(
          title: 't',
          url: 'https://example.com/t',
          exportedAt: DateTime(2026, 12),
          floors: [
            PdfFloor(
              pid: '1',
              floor: 1,
              author: 'Alice',
              time: null,
              blocks: [
                PdfImageBlock('$baseUrl/forum.php?mod=attachment&aid=${_token(12)}&noupdate=yes', quote: 0),
                const PdfImageBlock('https://example.com/lost.png', quote: 0),
              ],
            ),
          ],
          labels: const ThreadPdfLabels(exportedAt: 'Exported at', attachment: 'Attachment', image: '[Image]'),
        ),
      );
      final raw = latin1.decode(pdf);
      // A link's target is written as it is: the other picture's address shows the check reads them.
      expect(raw, contains('https://example.com/lost.png'));
      expect(raw, isNot(contains('mod=attachment')));
    });
  });

  group('the select and copy dialog', () {
    /// What the clipboard was given.
    final copied = <String?>[];

    setUp(() {
      copied.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String?);
          }
          return null;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    /// The dialog showing [data], opened from a page.
    Future<void> open(WidgetTester tester, String data) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () => showCopySelectContentDialog(context: context, data: data),
                child: const Text('open'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(tr.copyDialog.copySelectTitle), findsOneWidget);
    }

    ButtonStyleButton button(WidgetTester tester, String label) => tester.widget<ButtonStyleButton>(
      find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
    );

    testWidgets('without text: "share" and "copy all" are disabled, a tap does nothing and nothing is thrown', (
      tester,
    ) async {
      // Blanks alone show nothing either.
      for (final data in ['', ' \n ']) {
        await open(tester, data);
        expect(button(tester, tr.copyDialog.share).enabled, isFalse, reason: jsonEncode(data));
        expect(button(tester, tr.copyDialog.copyAll).enabled, isFalse, reason: jsonEncode(data));

        await tester.tap(find.text(tr.copyDialog.share));
        await tester.tap(find.text(tr.copyDialog.copyAll));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(copied, isEmpty);
        expect(find.text(tr.general.copiedToClipboard), findsNothing);
        expect(find.text(tr.copyDialog.copySelectTitle), findsOneWidget, reason: 'still open');
      }
    });

    testWidgets('with text: both enabled, "copy all" copies it', (tester) async {
      await open(tester, '一段文字');
      expect(button(tester, tr.copyDialog.share).enabled, isTrue);
      expect(button(tester, tr.copyDialog.copyAll).enabled, isTrue);

      await tester.tap(find.text(tr.copyDialog.copyAll));
      await tester.pumpAndSettle();
      expect(copied, ['一段文字']);
      expect(find.text(tr.copyDialog.copySelectTitle), findsNothing, reason: 'closed');
    });
  });
}
