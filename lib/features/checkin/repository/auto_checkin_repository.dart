import 'dart:io' if (dart.libaray.js) 'package:web/web.dart';

import 'package:rxdart/rxdart.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/utils/do_checkin.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Repository for the auto checkin feature.
final class AutoCheckinRepository with LoggerMixin {
  /// Constructor.
  ///
  /// [clientFactory] builds the client of one account from its loaded cookie, replaceable in tests.
  AutoCheckinRepository({
    required StorageProvider storageProvider,
    NetClientProvider Function(CookieProvider cookie)? clientFactory,
    this.gap = const Duration(seconds: 2),
    this.retryDelays = const [Duration(seconds: 30), Duration(seconds: 60), Duration(seconds: 60)],
  }) : _storageProvider = storageProvider,
       _clientFactory = clientFactory ?? _defaultClient;

  static NetClientProvider _defaultClient(CookieProvider cookie) => NetClientProvider.buildNoCookie(cookie: cookie);

  final StorageProvider _storageProvider;
  final NetClientProvider Function(CookieProvider cookie) _clientFactory;

  /// Pause between two accounts.
  ///
  /// Accounts check in one after another: the forum answered 429 when four were sent at once, and every account left
  /// unsigned that way was tried again on the next app start only ("签了好几次才签完").
  final Duration gap;

  /// Waits before trying an account again after the server rate-limited it (429), one entry per retry. A longer
  /// `Retry-After` from the server wins, capped at five minutes.
  final List<Duration> retryDelays;

  /// Longest wait accepted from a `Retry-After` header.
  static const _maxRetryAfter = Duration(minutes: 5);

  /// Controller of stream providing current checkin info status.
  final _stream = BehaviorSubject<AutoCheckinInfo>();

  /// Stream of auto checkin progress.
  Stream<AutoCheckinInfo> get status => _stream.asBroadcastStream();

  /// Current status.
  var _currentInfo = AutoCheckinInfo.empty();

  /// Run checkin progress on all users in [waitingList], one at a time, [skippedList] are reported as skipped.
  ///
  /// An error of the app while checking in one account (its cookie or the database, the client) is recorded as that
  /// account's failure ([CheckinResultAppError]) and the run goes on: the run always ends through [status], whose last
  /// update finishes it, and the bloc takes starts again only then.
  AsyncVoidEither checkinAll({
    required List<UserLoginInfo> waitingList,
    required List<UserLoginInfo> skippedList,
    required CheckinFeeling feeling,
    required String message,
  }) => AsyncVoidEither(() async {
    // Initialize each run without retaining the previous batch results.
    _currentInfo = AutoCheckinInfo.empty();
    _updateSkipped(skippedList);
    _updateWaiting(waitingList);
    for (final (index, userInfo) in waitingList.indexed) {
      if (index > 0 && gap > Duration.zero) {
        await Future<void>.delayed(gap);
      }
      debug('run auto checkin for uid ${"${userInfo.uid}".obscured(4)}');
      _updateRunning([userInfo]);
      final CheckinResult result;
      try {
        result = await _checkinWithRetry(userInfo, feeling, message);
      } on Object catch (e) {
        // The type only: the text of an error may hold the cookie or the path of the database.
        error('auto checkin for uid ${"${userInfo.uid}".obscured(4)} failed in the app: ${e.runtimeType}');
        await _updateFailure(userInfo, const CheckinResultAppError());
        continue;
      }
      if (result is CheckinResultSuccess) {
        await _updateSuccess(userInfo, result);
      } else {
        await _updateFailure(userInfo, result);
      }
    }
    return rightVoid();
  });

  /// Check in [userInfo], trying again after each 429 up to [retryDelays] times.
  ///
  /// "Not authorized" means the forum answered the guest page to this account's cookie: its session is recorded as
  /// expired (issue #25) so the manage accounts page can say so, unless another session of the account was stored
  /// meanwhile (a login with the password): the guest page says nothing of it.
  Future<CheckinResult> _checkinWithRetry(UserLoginInfo userInfo, CheckinFeeling feeling, String message) async {
    final cookie = await _prepareCheckin(userInfo);
    if (cookie == null) {
      return const CheckinResultNotAuthorized();
    }
    final client = _clientFactory(cookie);
    for (var attempt = 0; ; attempt++) {
      final result = await doCheckin(client, feeling, message).run();
      if (result is CheckinResultNotAuthorized && userInfo.uid != null) {
        await _record(
          'the expired session',
          () => _storageProvider.markSessionExpiredIfHeld(userInfo.uid!, session: cookie.session),
        );
      }
      if (result case CheckinResultWebRequestFailed(
        statusCode: HttpStatus.tooManyRequests,
        :final retryAfterSeconds,
      ) when attempt < retryDelays.length) {
        final wait = _retryWait(retryDelays[attempt], retryAfterSeconds);
        debug('check in rate limited, retry ${attempt + 1}/${retryDelays.length} in ${wait.inSeconds}s');
        await Future<void>.delayed(wait);
        continue;
      }
      return result;
    }
  }

  Duration _retryWait(Duration scheduled, int? retryAfterSeconds) {
    if (retryAfterSeconds == null || retryAfterSeconds <= 0) {
      return scheduled;
    }
    final told = Duration(seconds: retryAfterSeconds);
    if (told <= scheduled) {
      return scheduled;
    }
    return told > _maxRetryAfter ? _maxRetryAfter : told;
  }

  /// The cookie of [userInfo], null when it is not stored any more.
  Future<CookieProvider?> _prepareCheckin(UserLoginInfo userInfo) async {
    final cookieProvider = getIt.get<CookieProvider>(instanceName: ServiceKeys.empty);
    final loaded = await cookieProvider.loadCookieFromStorage(userInfo);
    if (!loaded) {
      return null;
    }
    return cookieProvider;
  }

  /// Update status: [userInfoList] is in unauthenticated state.
  void _updateSkipped(List<UserLoginInfo> userInfoList) {
    _currentInfo = _currentInfo.copyWith(skipped: [..._currentInfo.skipped, ...userInfoList]);
    _stream.add(_currentInfo);
  }

  /// Update status: [userInfoList] is in unauthenticated state.
  void _updateWaiting(List<UserLoginInfo> userInfoList) {
    _currentInfo = _currentInfo.copyWith(waiting: [..._currentInfo.waiting, ...userInfoList]);
    _stream.add(_currentInfo);
  }

  /// Update status: [userInfoList] started running.
  void _updateRunning(List<UserLoginInfo> userInfoList) {
    _currentInfo = _currentInfo.copyWith(
      waiting: _currentInfo.waiting.toList()..removeWhere((e) => userInfoList.contains(e)),
      running: [..._currentInfo.running, ...userInfoList],
    );
    _stream.add(_currentInfo);
  }

  /// Update status: [userInfo] ends up with failure in checkin progress.
  ///
  /// "Already checked in" still records the time: the account checked in from somewhere else today. "Not
  /// authorized" was recorded as an expired session already ([_checkinWithRetry]).
  Future<void> _updateFailure(UserLoginInfo userInfo, CheckinResult checkinResult) async {
    if (checkinResult is CheckinResultAlreadyChecked) {
      await _record(
        'the check-in time',
        () => _storageProvider.updateLastCheckinTime(userInfo.uid!, DateTime.now()).run(),
      );
    }
    _currentInfo = _currentInfo.copyWith(
      running: _currentInfo.running.where((e) => e != userInfo).toList(),
      failed: [..._currentInfo.failed, (userInfo, checkinResult)],
    );
    _stream.add(_currentInfo);
  }

  /// Update status: [userInfo] checked in successfully.
  ///
  /// The last check-in time is written right away (the task is run here; it used to be built and dropped) so the
  /// manage accounts page shows the account as checked in while the following accounts are still running. This is
  /// the only write: stamping the whole batch again when it finishes would move the time to the next day for a run
  /// that crosses midnight.
  Future<void> _updateSuccess(UserLoginInfo userInfo, CheckinResult checkinResult) async {
    await _record(
      'the check-in time',
      () => _storageProvider.updateLastCheckinTime(userInfo.uid!, DateTime.now()).run(),
    );
    _currentInfo = _currentInfo.copyWith(
      running: _currentInfo.running.where((e) => e != userInfo).toList(),
      succeeded: [..._currentInfo.succeeded, (userInfo, checkinResult)],
    );
    _stream.add(_currentInfo);
  }

  /// Run [write], a record of the run in the database ([what] it records, for the log).
  ///
  /// An error there (the database busy past its timeout, the disk full) is logged, its type only, and changes nothing
  /// else: a check-in the forum took stays a success, an answer of the forum stays the result, and the run goes on.
  Future<void> _record(String what, Future<void> Function() write) async {
    try {
      await write();
    } on Object catch (e) {
      error('auto checkin could not record $what: ${e.runtimeType}');
    }
  }

  /// Dispose the repo.
  Future<void> dispose() async {
    await _stream.close();
  }
}
