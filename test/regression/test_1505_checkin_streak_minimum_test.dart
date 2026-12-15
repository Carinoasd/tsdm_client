/// The days in a row of the check-in calendar are only the least while the row reaches into a month that is not read.
///
/// The count starts from the months read and reads the month the row reaches into, page after page; a member who
/// checked in every day saw 8, then 39, then the full row, with nothing telling that 8 was not all. That month on its
/// way, a read of it that failed, and the last month followed (14 back) all leave the row going on into records that
/// were not read: the page prints the count with '+' (`streakAtLeast`). A row of no day is never marked: "0+" tells
/// nothing (the 1st of a month before checking in, while the month before is read).
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_calendar_cubit.dart';
import 'package:tsdm_client/features/points/models/models.dart';
import 'package:tsdm_client/utils/load_failure.dart';

PointsChange _checkin(DateTime time) => PointsChange(
  operation: '每日签到',
  operationFilterUrl: '',
  pointsChangeType: PointsChangeType.more,
  changeMap: const {'天使币': '+8'},
  detail: '恭喜你签到成功！随机奖励',
  time: time,
);

/// Answers the days checked in of [months] (by month number, every day of the month when null), recording the months
/// asked in [asked]; a month in [gates] waits for its gate, one in [failing] fails after it.
ChangelogRangeFetcher _forum(
  Map<int, List<int>?> months,
  List<int> asked, {
  Map<int, Completer<void>> gates = const {},
  Set<int> failing = const {},
}) => ({required start, required end}) async {
  asked.add(start.month);
  await gates[start.month]?.future;
  if (failing.contains(start.month)) {
    return Left(LoadFailure(LoadFailureKind.timeout));
  }
  final days = months.containsKey(start.month)
      ? months[start.month] ?? [for (var d = 1; d <= end.day; d++) d]
      : <int>[];
  return Right((
    changes: [for (final day in days) _checkin(DateTime(start.year, start.month, day, 9))],
    complete: true,
    oldest: null,
  ));
};

/// The streak as the page prints it.
String _shown(CheckinCalendarState state) => '${state.streak}${state.streakAtLeast ? '+' : ''}';

void main() {
  // The forum's day: November 8, 2026.
  final now = DateTime.utc(2026, 11, 8, 4);

  test(
    'only the least while the month the row reaches into is on its way, the full row once it ends in one read',
    () async {
      final asked = <int>[];
      final october = Completer<void>();
      final september = Completer<void>();
      final cubit = CheckinCalendarCubit(
        fetchRange: _forum(
          {
            11: [for (var d = 1; d <= 8; d++) d],
            10: null,
            9: [25, 26, 27, 28, 29, 30],
          },
          asked,
          gates: {10: october, 9: september},
        ),
        totalDays: () async => null,
        now: now,
      );
      final loading = cubit.load();
      await pumpEventQueue();
      expect(cubit.state.status, CheckinCalendarStatus.success);
      expect(asked, [11, 10]);
      expect(_shown(cubit.state), '8+', reason: 'October is on its way: the row may go on there');

      october.complete();
      await pumpEventQueue();
      expect(asked, [11, 10, 9]);
      expect(_shown(cubit.state), '39+', reason: 'every day of October: the row goes on into September, on its way');

      september.complete();
      await loading;
      expect(_shown(cubit.state), '45', reason: 'the row ends on September 25, inside a month read');
      expect(cubit.state.failure, isNull);
      await cubit.close();
    },
  );

  test('a month before that fails leaves the row as counted, only the least', () async {
    final asked = <int>[];
    final cubit = CheckinCalendarCubit(
      fetchRange: _forum({11: null, 10: null}, asked, failing: {9}),
      totalDays: () async => null,
      now: now,
    );
    await cubit.load();
    expect(asked, [11, 10, 9]);
    expect(_shown(cubit.state), '39+');
    expect(cubit.state.failure?.kind, LoadFailureKind.timeout);
    await cubit.close();
  });

  test('the row stopped at the last month followed is only the least', () async {
    final asked = <int>[];
    final cubit = CheckinCalendarCubit(
      fetchRange: ({required start, required end}) async {
        asked.add(start.month);
        return Right((
          changes: [for (var d = 1; d <= end.day; d++) _checkin(DateTime(start.year, start.month, d, 9))],
          complete: true,
          oldest: null,
        ));
      },
      totalDays: () async => null,
      now: now,
    );
    await cubit.load();
    expect(asked.length, 14, reason: 'November 2026 back to October 2025');
    // 8 days of November, 304 from October back to January, 92 from December 2025 back to October 2025: September
    // 2025 is not read.
    expect(_shown(cubit.state), '404+');
    expect(cubit.state.failure, isNull);
    await cubit.close();
  });

  test('a row that ends inside the month read is exact and reads nothing more', () async {
    final asked = <int>[];
    final cubit = CheckinCalendarCubit(
      fetchRange: _forum({
        11: [1, 2, 3, 6, 7, 8],
      }, asked),
      totalDays: () async => null,
      now: now,
    );
    await cubit.load();
    expect(asked, [11]);
    expect(_shown(cubit.state), '3');
    await cubit.close();
  });

  group('on the 1st, the month before not read yet', () {
    final first = DateTime.utc(2026, 12, 1, 4);

    test('checked in today: only the least until November is in', () async {
      final asked = <int>[];
      final november = Completer<void>();
      final cubit = CheckinCalendarCubit(
        fetchRange: _forum(
          {
            12: [1],
            11: [29, 30],
          },
          asked,
          gates: {11: november},
        ),
        totalDays: () async => null,
        now: first,
      );
      final loading = cubit.load();
      await pumpEventQueue();
      expect(_shown(cubit.state), '1+');
      november.complete();
      await loading;
      expect(asked, [12, 11]);
      expect(_shown(cubit.state), '3');
      await cubit.close();
    });

    test('not checked in yet: 0, not "0+", while November is on its way and when it fails', () async {
      final november = Completer<void>();
      final cubit = CheckinCalendarCubit(
        fetchRange: _forum({12: <int>[]}, [], gates: {11: november}, failing: {11}),
        totalDays: () async => null,
        now: first,
      );
      final loading = cubit.load();
      await pumpEventQueue();
      expect(cubit.state.status, CheckinCalendarStatus.success);
      expect(_shown(cubit.state), '0');
      november.complete();
      await loading;
      expect(cubit.state.failure?.kind, LoadFailureKind.timeout);
      expect(_shown(cubit.state), '0');
      await cubit.close();
    });
  });
}
