/// resource-7: a download that a page of the in-app browser starts goes to the app's downloads when it is an attachment
/// of this forum on a page not opened as a guest's: the app sends the account's session (none with no account at all,
/// as a tap in a post), the external browser it went to has none (the forum may refuse it as a guest's, and the file
/// never reached the app's downloads). Anything else, and any download of a guest page (sign up, lost password), still
/// goes to the external browser. It is named by the answer's `Content-Disposition` first, the platform's guess second
/// (before Android 14 that guess reads the forum's header as `forum.bin`), and its length counts for the data saver.
/// Windows keeps WebView2's own download, because the Windows plugin has no download event.
///
/// The web view's callback can not run in a test: the decision is tested, and the page is checked to use it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';

/// The download address of an attachment of thread 2000, as the forum links to it.
final String _attachment =
    '$baseUrl/forum.php?mod=attachment&aid=${base64.encode(utf8.encode('36|f1f2f3f4|1700000000|1000|2000'))}';

void main() {
  group('a download a page of the in-app browser starts', () {
    test("an attachment of the forum, on a page not opened as a guest's, goes to the app", () {
      expect(browserDownloadInApp(_attachment, guest: false), isTrue);
      // The address of a download whose credits were taken (`ck`), a bare numeric aid, the forum's other spellings.
      expect(browserDownloadInApp('$_attachment&ck=a1b2c3d4', guest: false), isTrue);
      expect(browserDownloadInApp('$baseUrl/forum.php?mod=attachment&aid=36', guest: false), isTrue);
      expect(browserDownloadInApp('http://$baseHostAlt/forum.php?mod=attachment&aid=36', guest: false), isTrue);
    });

    test('a guest page, other sites, findpost links and other files go to the external browser', () {
      expect(browserDownloadInApp(_attachment, guest: true), isFalse);
      // Another forum's attachment.
      expect(
        browserDownloadInApp('https://bbs.example.com/forum.php?mod=attachment&aid=MzZ8YQ%3D%3D', guest: false),
        isFalse,
      );
      // The post an attachment is in, not the file.
      expect(browserDownloadInApp('$baseUrl/forum.php?mod=attachment&aid=36&findpost=1', guest: false), isFalse);
      // The purchase, a plugin's address, a file of the forum or of another site.
      expect(
        browserDownloadInApp('$baseUrl/forum.php?mod=misc&action=attachpay&aid=37&tid=2000', guest: false),
        isFalse,
      );
      expect(browserDownloadInApp('$baseUrl/plugin.php?mod=attachment&aid=36', guest: false), isFalse);
      expect(browserDownloadInApp('$baseUrl/data/attachment/forum/acc_note.zip', guest: false), isFalse);
      expect(browserDownloadInApp('https://example.com/files/acc_note.zip', guest: false), isFalse);
    });
  });

  test("the in-app browser hands such a download to the app, named by the answer's header first, with its size", () {
    final page = File('lib/features/in_app_browser/view/in_app_browser_page.dart').readAsStringSync();
    final callback = RegExp(
      r'onDownloadStartRequest: \(_, request\) async =>\s+'
      r"browserDownloadInApp\('\$\{request\.url\}', guest: widget\.guest\)\s+"
      r"\? downloadAttachment\(\s*context,\s*'\$\{request\.url\}',\s*"
      r'filename:\s*filenameOfContentDisposition\(request\.contentDisposition\) \?\? request\.suggestedFilename,\s*'
      r'size: request\.contentLength > 0 \? request\.contentLength : null,\s*'
      r'\)\s+'
      r': _openExternal\(request\.url\.uriValue\),',
    );
    expect(callback.hasMatch(page), isTrue);
  });
}
