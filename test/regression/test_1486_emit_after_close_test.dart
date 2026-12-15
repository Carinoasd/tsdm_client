/// A page left while its cubit still loads: the answer that comes after the page closed the cubit is dropped.
///
/// A page starts the load of its cubit without waiting for it (`create: (_) => XCubit()..fetch()`). Left before the
/// answer came, it closes the cubit, and the `emit` of the answer threw a `StateError` nobody waited for: `main`'s zone
/// handler logged it and wrote the error mark, and the next start asked whether to report that the app had ended
/// abnormally. Every cubit of the app drops an emit after close instead ([DropEmitAfterClose]); here the cubits run in
/// a zone that handles an uncaught error as `main` does, with a recorder armed, as in the app.
///
/// A bloc drops the emits of its handlers itself once closed, but an event it adds to itself after an answer (load
/// again for the account in use now) throws the same way: the topics tab and the homepage add none once closed
/// (test_218, the blocs on the structured page).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_calendar_cubit.dart';
import 'package:tsdm_client/features/diagnostics/abnormal_exit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_detail_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/points/bloc/points_trend_cubit.dart';
import 'package:tsdm_client/features/points/models/models.dart';
import 'package:tsdm_client/features/points/repository/points_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';
import 'package:tsdm_client/utils/load_failure.dart';

final class _Counter extends Cubit<int> with DropEmitAfterClose {
  _Counter() : super(0);

  void increment() => emit(state + 1);
}

final class _PlainCounter extends Cubit<int> {
  _PlainCounter() : super(0);

  void increment() => emit(state + 1);
}

/// The classes of [source] (the file [path]) that extend `Cubit` without [DropEmitAfterClose], as `path: name`.
List<String> _unguardedCubits(String path, String source) => [
  for (final m in _cubitClassRe.allMatches(source))
    if (!m.group(0)!.contains(_guardRe)) '$path: ${m.group(1)}',
];

/// A class extending `Cubit`, its header up to the brace that opens its body (the formatter may split it over lines).
final _cubitClassRe = RegExp(r'\bclass\s+(\w+)\b[^{;]*?\bextends\s+Cubit<[^{;]*\{');

final _guardRe = RegExp(r'\bDropEmitAfterClose\b');

/// A forum that answers every request with [body] and [status], once [gate] is completed.
final class _HeldForum implements HttpClientAdapter {
  _HeldForum({required this.status, required this.body});

  final int status;
  final String body;
  final gate = Completer<void>();
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    await gate.future;
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Run [body] as the app runs the work of a page: in a zone whose uncaught errors go where those of `main` go
/// (`_ensureHandled`: logged, then the error mark of the armed recorder). The errors that reached it.
Future<List<Object>> _inTheApp(Future<void> Function() body) async {
  final errors = <Object>[];
  final ran = Completer<void>();
  unawaited(
    runZonedGuarded(
      () async {
        try {
          await body();
          // An error of a future nobody listens to is told to the zone after the future ended.
          await pumpEventQueue();
        } finally {
          ran.complete();
        }
      },
      (e, st) {
        errors.add(e);
        talker.handle(e, st);
        recordAbnormalError(e);
      },
    ),
  );
  await ran.future;
  return errors;
}

/// Wait for [work] to end without handling its error: one it ends with reaches the zone, as one of a load nobody
/// awaits does.
Future<void> _ended(Future<void> work) {
  final ended = Completer<void>();
  unawaited(work.whenComplete(ended.complete));
  return ended.future;
}

/// Wait until [condition] holds (the request of a load was sent).
Future<void> _until(bool Function() condition, {required String reason}) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: reason);
}

PointsChange _checkin(DateTime time) => PointsChange(
  operation: '每日签到',
  operationFilterUrl: '',
  pointsChangeType: PointsChangeType.more,
  changeMap: const {'天使币': '+8'},
  detail: '恭喜你签到成功！随机奖励',
  time: time,
);

RangedChangelog _checkins(DateTime month, List<int> days) => (
  changes: [for (final day in days) _checkin(DateTime(month.year, month.month, day, 9))],
  complete: true,
  oldest: days.isEmpty ? null : DateTime(month.year, month.month, days.first, 9),
);

void main() {
  late Directory marks;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
    getIt.allowReassignment = true;
    getIt
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
  });
  tearDownAll(() async {
    await getIt.reset();
    getIt.allowReassignment = false;
  });
  setUp(() {
    TsdmAppApi.reset();
    marks = Directory.systemTemp.createTempSync('tsdm_1486_');
    AbnormalExitRecorder(directory: marks, appVersion: '0.0.0', trackForeground: false).arm();
  });
  tearDown(() {
    AbnormalExitRecorder.disarm();
    marks.deleteSync(recursive: true);
  });

  bool marked() => File('${marks.path}/${AbnormalExitRecorder.errorFileName}').existsSync();

  group('the guard', () {
    test('an emit after close is dropped, the type of the cubit told in the log; before close as ever', () async {
      final cubit = _Counter();
      final states = <int>[];
      final sub = cubit.stream.listen(states.add);
      cubit
        ..increment()
        ..increment();
      await pumpEventQueue();
      expect(states, [1, 2]);
      expect(cubit.state, 2);

      await cubit.close();
      await sub.cancel();
      final before = talker.history.length;
      cubit.increment();
      expect(cubit.state, 2);
      final told = talker.history.skip(before).map((e) => e.message ?? '').toList();
      expect(told, [contains('_Counter')], reason: 'the type of the cubit');
      expect(told.single, isNot(contains('3')), reason: 'never the state');
    });

    test('without it, the same emit throws (what the guard keeps from the zone)', () async {
      final cubit = _PlainCounter();
      await cubit.close();
      expect(cubit.increment, throwsStateError);
    });
  });

  group('every cubit of the app has the guard', () {
    test('a scan of lib/: every class extending Cubit mixes DropEmitAfterClose in', () {
      final unguarded = <String>[];
      var cubits = 0;
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
        final path = file.path.replaceAll(r'\', '/');
        if (!path.endsWith('.dart') || path.endsWith('.g.dart') || path.endsWith('.mapper.dart')) {
          continue;
        }
        final source = file.readAsStringSync();
        cubits += _cubitClassRe.allMatches(source).length;
        unguarded.addAll(_unguardedCubits(path, source));
      }
      expect(cubits, greaterThan(70), reason: 'the scan finds the cubits of the app');
      expect(unguarded, isEmpty, reason: 'mix DropEmitAfterClose into a new cubit');
    });

    test('the scan tells a cubit without the guard, its header on one line or split by the formatter', () {
      expect(_unguardedCubits('a.dart', 'final class ACubit extends Cubit<int> with LoggerMixin {\n}'), [
        'a.dart: ACubit',
      ]);
      expect(_unguardedCubits('b.dart', 'class BCubit extends Cubit<BState>\n    with LoggerMixin {\n}'), [
        'b.dart: BCubit',
      ]);
      expect(
        _unguardedCubits('c.dart', 'class CCubit extends Cubit<CState>\n    with LoggerMixin, DropEmitAfterClose {'),
        isEmpty,
      );
      expect(_unguardedCubits('d.dart', 'class DBloc extends Bloc<DEvent, DState> {'), isEmpty);
    });
  });

  group('closed while the answer was on its way: nothing reaches the zone, no mark', () {
    const url = '$baseUrl/forum.php?mod=redirect&goto=findpost&ptid=1125&pid=200001';

    Future<List<Object>> leaveNotice(_HeldForum forum) {
      getIt.registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
      return _inTheApp(() async {
        final cubit = NotificationDetailCubit(notificationRepository: NotificationRepository());
        // As the page does: the load is not awaited.
        final fetching = cubit.fetchDetail(url);
        await _until(() => forum.requests.isNotEmpty, reason: 'the notice was asked');
        await cubit.close();
        forum.gate.complete();
        await _ended(fetching);
      });
    }

    test('the post of a notice, the forum failing', () async {
      final errors = await leaveNotice(_HeldForum(status: 503, body: '<html><body>busy</body></html>'));
      expect(errors, isEmpty);
      expect(marked(), isFalse);
    });

    test('the post of a notice, the page answered without the floor (deleted meanwhile)', () async {
      final forum = _HeldForum(status: 200, body: '<html><body><div id="postlist"></div></body></html>');
      final errors = await leaveNotice(forum);
      expect(errors, isEmpty);
      expect(marked(), isFalse);
    });

    test('the points trend, the changelog failing or read', () async {
      for (final answer in <Either<LoadFailure, RangedChangelog>>[
        Left(LoadFailure(LoadFailureKind.timeout)),
        Right(_checkins(DateTime(2026, 11), [1, 2])),
      ]) {
        final held = Completer<Either<LoadFailure, RangedChangelog>>();
        final errors = await _inTheApp(() async {
          final cubit = PointsTrendCubit(
            fetchRange: ({required start, required end}) => held.future,
            now: DateTime.utc(2026, 11, 8, 4),
          );
          final loading = cubit.load();
          await cubit.close();
          held.complete(answer);
          await _ended(loading);
        });
        expect(errors, isEmpty, reason: '$answer');
        expect(marked(), isFalse, reason: '$answer');
      }
    });

    test('the check-in calendar, its count of the days in a row reading an earlier month: it ends there', () async {
      final asked = <DateTime>[];
      final october = Completer<void>();
      final errors = await _inTheApp(() async {
        final cubit = CheckinCalendarCubit(
          fetchRange: ({required start, required end}) async {
            asked.add(start);
            if (asked.length > 2) {
              // A read after close: never answered, so that the count cannot go on asking for ever.
              return Completer<Either<LoadFailure, RangedChangelog>>().future;
            }
            if (start.month == 10) {
              await october.future;
            }
            // Every day of November up to today, every day of October: the row reaches back past both.
            return Right(_checkins(start, [for (var d = 1; d <= (start.month == 11 ? 8 : 31); d++) d]));
          },
          totalDays: () async => null,
          now: DateTime.utc(2026, 11, 8, 4),
        );
        unawaited(cubit.load());
        await _until(() => asked.length == 2, reason: 'the count reads October');
        await cubit.close();
        october.complete();
        await pumpEventQueue();
      });
      expect(errors, isEmpty);
      expect(marked(), isFalse);
      expect(asked, [DateTime(2026, 11), DateTime(2026, 10)], reason: 'nothing asked after close');
    });
  });
}
