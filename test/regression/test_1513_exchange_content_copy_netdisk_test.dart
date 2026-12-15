/// The exchanged content (交換消息, the message an exchange delivers) can be copied, and its online storage links get
/// their chips as in a floor (resource-6):
///
/// * the app bar's "複製文字" opens the content as plain text to select and copy, the text a floor's "複製文字" gives:
///   the link with its extract code and unzip password; the signed download address of an attachment stays out;
/// * each online storage link of the content gets its row under the content: the service, the extract code and the
///   unzip password (a tap copies them), the button opening the share with its code;
/// * a content without such a link gets no row and reads as before; before the content is there, or when the web page
///   is offered instead, there is nothing to copy.
///
/// Synthetic answers and names only.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_message_pages.dart';
import 'package:tsdm_client/features/netdisk/widgets/netdisk_row.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

const _uid = 1000;
const _now = 1800000000;

Translations get t => LocaleSettings.instance.currentTranslations;

const _link = '<a href="https://pan.baidu.com/s/1abc">https://pan.baidu.com/s/1abc</a>';
const _attachment = '<a href="forum.php?mod=attachment&amp;aid=AAAA">附件 #7</a>';

/// A share with its extract code and unzip password, and an attachment of the exchange.
const _share = '资源：$_link<br />提取码：abcd<br />解压密码：pass@123<br />$_attachment';

/// The answer of the message, its content [body].
Map<String, Object?> _detail(String body) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': 'hhmsg_message',
  'schema': 81,
  'timeoffset': 8,
  'supported': 1,
  'message': {
    'hhid': 21,
    'tid': 50021,
    'subject': 'Thread 21',
    'sender': {'uid': 1001, 'name': 'Bob', 'avatar': 'https://example.com/a.png'},
    'dateline': _now - 3600,
    'was_unread': 0,
    'body_html': body,
    'delivery_notice': 'Do not repost',
  },
};

final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    await settings.init();
  });
  tearDownAll(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// What the clipboard was given.
  late List<String> copied;

  /// The detail page of a message answered with [answer].
  Future<void> pumpDetail(WidgetTester tester, Map<String, Object?> answer) async {
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final repository = ExchangeMessageRepository(
      ask: (_, _) async => jsonDecode(jsonEncode(answer)) as Map<String, dynamic>,
      currentUid: () => _uid,
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(home: ExchangeMessageDetailPage(hhid: 21, repository: repository)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder copyAction() => find.byTooltip(t.postCard.copyText);

  /// The text the copy dialog offers to select.
  String dialogText(WidgetTester tester) => tester
      .widget<SelectableText>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(SelectableText)))
      .data!;

  testWidgets('an online storage link: its row under the content, the codes tap to copy', (tester) async {
    await pumpDetail(tester, _detail(_share));
    final rows = tester.widgetList<NetdiskRow>(find.byType(NetdiskRow)).toList();
    expect(rows, hasLength(1));
    expect(rows.single.link.url, 'https://pan.baidu.com/s/1abc');
    expect(rows.single.link.extractCode, 'abcd');
    expect(rows.single.link.unzipPassword, 'pass@123');
    expect(
      tester.getTopLeft(find.byType(NetdiskRow)).dy,
      greaterThan(tester.getTopLeft(find.textContaining('资源', findRichText: true)).dy),
      reason: 'under the content',
    );

    await tester.tap(find.text('${t.netdisk.extractCode} abcd'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('${t.netdisk.unzipPassword} pass@123'));
    await tester.pumpAndSettle();
    expect(copied, ['abcd', 'pass@123']);
  });

  testWidgets("the app bar's copy: the content as plain text, the attachment's address left out", (tester) async {
    await pumpDetail(tester, _detail(_share));
    await tester.tap(copyAction());
    await tester.pumpAndSettle();
    // The attachment by its name: its address is a download signed for the account.
    expect(dialogText(tester), '资源：https://pan.baidu.com/s/1abc\n提取码：abcd\n解压密码：pass@123\n附件 #7');
    expect(copied, isEmpty, reason: 'nothing is copied before it is asked');
  });

  testWidgets('a content without an online storage link: no row, the content as before', (tester) async {
    await pumpDetail(
      tester,
      _detail('PAID CONTENT<br />$_attachment'),
    );
    expect(find.textContaining('PAID CONTENT', findRichText: true), findsOneWidget);
    expect(find.byType(NetdiskRow), findsNothing);
    expect(copyAction(), findsOneWidget);
  });

  testWidgets('no usable answer: the web page offered, nothing to copy', (tester) async {
    await pumpDetail(tester, {'ok': 1, 'api': 1, 'time': _now, 'uid': _uid, 'installed': 0});
    expect(find.text(t.general.openInBrowser), findsWidgets);
    expect(copyAction(), findsNothing);
  });
}
