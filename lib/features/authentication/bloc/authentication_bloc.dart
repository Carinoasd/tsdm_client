import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/utils/logger.dart';

part 'authentication_bloc.mapper.dart';
part 'authentication_event.dart';
part 'authentication_state.dart';

/// Emitter
typedef _Emitter = Emitter<AuthenticationState>;

/// Bloc the authentication, including login and logout.
///
/// This bloc should be used as a global long-live bloc.
class AuthenticationBloc extends Bloc<AuthenticationEvent, AuthenticationState> with LoggerMixin {
  /// Constructor
  AuthenticationBloc({required AuthenticationRepository authenticationRepository})
    : _authenticationRepository = authenticationRepository,
      super(const AuthenticationState()) {
    on<AuthenticationEvent>(
      (event, emitter) => switch (event) {
        AuthenticationFetchLoginHashRequested() => _onFetchLoginHashRequested(emitter),
        AuthenticationLoginRequested(:final userCredential) => _onLoginRequested(emitter, userCredential),
      },
    );
  }

  final AuthenticationRepository _authenticationRepository;

  /// The login sent to the forum last, done once it ended; null before any.
  Future<void>? _loggingIn;

  /// Done when the login sent to the forum has ended, at once when none was sent.
  ///
  /// Closing the bloc with its page does not stop a login on its way: the forum's answer still logs the account in.
  /// What held something back for the login (the in-app notification sync) waits for this, not for the bloc.
  Future<void> get loggingIn => _loggingIn ?? Future<void>.value();

  /// Load a login form. [keepRefusal]: the form loaded after a refused login, which keeps telling the refusal until
  /// the next attempt; a failure of the load replaces it all the same.
  Future<void> _onFetchLoginHashRequested(_Emitter emit, {bool keepRefusal = false}) async {
    if (state.status == AuthenticationStatus.fetchingHash || state.status == AuthenticationStatus.loggingIn) {
      return;
    }
    emit(
      state.copyWith(
        status: AuthenticationStatus.fetchingHash,
        loginHash: null,
        loginException: keepRefusal ? state.loginException : null,
      ),
    );
    await _authenticationRepository.fetchHash().match((e) {
      handle(e);
      emit(state.copyWith(status: AuthenticationStatus.failure, loginHash: null, loginException: e));
    }, (v) => emit(state.copyWith(status: AuthenticationStatus.gotHash, loginHash: v))).run();
  }

  Future<void> _onLoginRequested(_Emitter emit, UserCredential userCredential) async {
    if (state.status != AuthenticationStatus.gotHash) {
      return;
    }
    emit(state.copyWith(status: AuthenticationStatus.loggingIn, loginException: null));
    final login = _authenticationRepository.loginWithPassword(userCredential).match((e) {
      handle(e);
      emit(state.copyWith(status: AuthenticationStatus.failure, loginHash: null, loginException: e));
    }, (_) => emit(state.copyWith(status: AuthenticationStatus.success))).run();
    _loggingIn = login;
    await login;
    // Refresh once after a login attempt. A failed form load waits for manual retry.
    if (state.status == AuthenticationStatus.failure) {
      await _onFetchLoginHashRequested(emit, keepRefusal: true);
    }
  }
}
