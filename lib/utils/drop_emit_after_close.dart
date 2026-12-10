import 'package:bloc/bloc.dart';
import 'package:flutter/foundation.dart' show protected, visibleForTesting;
import 'package:tsdm_client/instance.dart';

/// A [Cubit] whose [emit] after [close] is dropped instead of throwing.
///
/// A page starts a load of its cubit without waiting for it (`create: (_) => XCubit()..fetch()`). Left before the
/// answer came, the page closed the cubit, and the [emit] of the answer threw a [StateError] nobody waited for: the
/// zone took it for a crash of the app (`_ensureHandled` in `main.dart`), and the next start asked whether to report
/// that the last run ended abnormally. The page that would show the state is gone, so nothing is lost by dropping it.
///
/// Only the emit is dropped: the method goes on after it. Work that has to stop with the cubit (a loop reading until
/// the state has what it needs, requests one after another) checks [isClosed] itself, or ends at [close].
mixin DropEmitAfterClose<State> on Cubit<State> {
  @protected
  @visibleForTesting
  @override
  void emit(State state) {
    if (isClosed) {
      // The type only: a state may hold what the member wrote or read.
      talker.debug('$runtimeType: a state emitted after close dropped');
      return;
    }
    super.emit(state);
  }
}
