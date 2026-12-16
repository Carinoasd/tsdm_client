import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/repository/auto_checkin_repository.dart';
import 'package:tsdm_client/features/checkin/utils/checkin_day.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

part 'auto_checkin_bloc.mapper.dart';
part 'auto_checkin_event.dart';
part 'auto_checkin_state.dart';

typedef _Emit = Emitter<AutoCheckinState>;

/// Bloc for auto checkin feature.
final class AutoCheckinBloc extends Bloc<AutoCheckinEvent, AutoCheckinState> with LoggerMixin {
  /// Constructor.
  AutoCheckinBloc({
    required AutoCheckinRepository autoCheckinRepository,
    required SettingsRepository settingsRepository,
    required StorageProvider storageProvider,
  }) : _autoCheckinRepository = autoCheckinRepository,
       _settingsRepository = settingsRepository,
       _storageProvider = storageProvider,
       super(const AutoCheckinStateInitial()) {
    on<AutoCheckinEvent>(
      (e, emit) => switch (e) {
        AutoCheckinStartRequested() => _onStart(emit),
        AutoCheckinUserStateChanged(:final checkinInfo) => _onUserStateChanged(checkinInfo, emit),
      },
    );

    // Update checkin state.
    _stateSub = _autoCheckinRepository.status.listen((e) => add(AutoCheckinUserStateChanged(e)));
  }

  final AutoCheckinRepository _autoCheckinRepository;
  final SettingsRepository _settingsRepository;
  final StorageProvider _storageProvider;

  late final StreamSubscription<AutoCheckinInfo> _stateSub;

  /// Start auto checkin progress.
  ///
  /// Unlike most event handler functions, this one only triggers the progress,
  /// not changing any state of current bloc.
  ///
  /// Alternatively, state is updated by acting on repository's state stream
  /// called [_onUserStateChanged].
  ///
  /// One run at a time: a start while a run is going is dropped. Handlers run concurrently and the repository starts
  /// every batch afresh, so a second start would erase the progress of the run going on and check its accounts in
  /// twice. The app start, the day watcher and the action that checks in the remaining accounts can all ask meanwhile;
  /// the action is off until the run finished.
  ///
  /// So every start ends in a state that takes the next one. An error reading the accounts or the settings (the database
  /// busy or full) ends it without a run ([AutoCheckinStateInitial]); past them the repository records an error of one
  /// account as its failure and finishes the run itself, through the same stream as the rest of its progress: a state
  /// emitted here could come before its last update and leave the run going.
  Future<void> _onStart(_Emit emit) async {
    if (state is AutoCheckinStatePreparing || state is AutoCheckinStateLoading) {
      return;
    }
    // First trap into preparing state: emitted before the first await, so a start right behind this one is dropped.
    emit(const AutoCheckinStatePreparing());

    final now = DateTime.now();
    final List<(UserLoginInfo, DateTime?)> users;
    final String checkinFeeling;
    final String checkinMessage;
    try {
      users = await _storageProvider.getAllUsersWithTime();
      checkinFeeling = await _settingsRepository.getValue<String>(SettingsKeys.checkinFeeling);
      checkinMessage = await _settingsRepository.getValue<String>(SettingsKeys.checkinMessage);
    } on Object catch (e) {
      // The type only: the text of a database error may hold its path.
      error('auto checkin could not read the accounts or the settings: ${e.runtimeType}');
      emit(const AutoCheckinStateInitial());
      return;
    }

    final skippedList = <UserLoginInfo>[];
    final waitingList = <UserLoginInfo>[];
    for (final (user, lastCheckinTime) in users) {
      if ((user.uid == null || user.uid! < 1) || (user.username == null || user.username!.isEmpty)) {
        // Drop invalid ones.
        continue;
      }
      // Only check in the accounts that did not check in today (the forum's day, UTC+8, see [isCheckedInToday]).
      if (isCheckedInToday(lastCheckinTime, now: now)) {
        skippedList.add(user);
      } else {
        waitingList.add(user);
      }
    }
    if (waitingList.isEmpty) {
      // No users to auto checkin, skip.
      emit(const AutoCheckinStateInitial());
      return;
    }

    await _autoCheckinRepository
        .checkinAll(
          waitingList: waitingList,
          skippedList: skippedList,
          feeling: CheckinFeeling.from(checkinFeeling),
          message: checkinMessage,
        )
        .run();
  }

  Future<void> _onUserStateChanged(AutoCheckinInfo checkinInfo, _Emit emit) async {
    if (checkinInfo.waiting.isEmpty &&
        checkinInfo.running.isEmpty &&
        (checkinInfo.succeeded.isNotEmpty || checkinInfo.failed.isNotEmpty)) {
      // The last check-in time of every account was written by the repository when that account finished; a write
      // here would stamp the batch end, which is the next day when a run crosses midnight.
      emit(AutoCheckinStateFinished(succeeded: checkinInfo.succeeded, failed: checkinInfo.failed));
      return;
    }

    emit(AutoCheckinStateLoading(checkinInfo));
  }

  @override
  Future<void> close() async {
    await _stateSub.cancel();
    await _autoCheckinRepository.dispose();
    return super.close();
  }
}
