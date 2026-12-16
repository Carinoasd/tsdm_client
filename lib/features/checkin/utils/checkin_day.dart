/// The offset of the forum's clock from UTC: the forum counts its days in UTC+8 (no daylight saving), whatever the
/// zone of the device, as the check-in calendar does (`forumToday`).
const forumUtcOffset = Duration(hours: 8);

/// The forum's wall clock at the instant [t]: a UTC [DateTime] whose fields read the date and the time the forum
/// shows then. Only its fields are meant to be read; the instant it names is not [t].
DateTime forumWallClock(DateTime t) => t.toUtc().add(forumUtcOffset);

/// Whether [lastCheckin] falls on the same day of the forum (UTC+8, [forumWallClock]) as [now] (`DateTime.now()`
/// when omitted).
///
/// The forum counts check-ins per day, so "checked in today" is a day comparison, not a 24 hour window: a check-in at
/// 23:59 is over one minute later. The day is the forum's, not the device's: on a device in another zone the forum's
/// day ends at another local hour (17:00 in UTC+1), and a check-in of the device's morning may be of yesterday for
/// the forum by the evening. Both the auto check-in skip list and the manage accounts page use this, so the two
/// always agree. Null means the account never checked in from this device.
bool isCheckedInToday(DateTime? lastCheckin, {DateTime? now}) {
  if (lastCheckin == null) {
    return false;
  }
  final last = forumWallClock(lastCheckin);
  final today = forumWallClock(now ?? DateTime.now());
  return last.year == today.year && last.month == today.month && last.day == today.day;
}

/// Hour of the forum's day ([forumWallClock]) from which the forum takes check-ins: it opens at 1:00 and closes at
/// 23:59 (see doc 50), UTC+8.
const checkinOpenHour = 1;

/// Whether check-in is open on the forum at [now]: from [checkinOpenHour] of the forum's day.
bool checkinOpenAt(DateTime now) => forumWallClock(now).hour >= checkinOpenHour;

/// The next moment after [now] at which the check-in state of a running app changes: just after the forum's midnight,
/// when yesterday's "checked in" is over, and just after check-in opens at [checkinOpenHour], when the auto check-in
/// of the day can run. Both are of the forum's day (UTC+8), whatever the zone of the device; the moment is given in
/// the zone of [now] (UTC for a UTC [now], local otherwise).
DateTime nextCheckinDayBoundary(DateTime now) {
  final forum = forumWallClock(now);
  final candidates = [
    DateTime.utc(forum.year, forum.month, forum.day, 0, 0, 5),
    DateTime.utc(forum.year, forum.month, forum.day, checkinOpenHour, 0, 30),
    DateTime.utc(forum.year, forum.month, forum.day + 1, 0, 0, 5),
  ];
  final next = candidates.firstWhere((t) => t.isAfter(forum)).subtract(forumUtcOffset);
  return now.isUtc ? next : next.toLocal();
}

/// Whether the auto check-in of an app that kept running should start at [now], [lastRun] being when it last
/// started in this run (null: not yet).
///
/// Due once check-in is open, unless it already ran today after check-in opened: a run before 1:00 only got "not open
/// yet" and recorded nothing, so it does not count. Hours and days are the forum's (UTC+8).
bool autoCheckinDue(DateTime? lastRun, DateTime now) {
  if (!checkinOpenAt(now)) {
    return false;
  }
  return lastRun == null || !isCheckedInToday(lastRun, now: now) || !checkinOpenAt(lastRun);
}
