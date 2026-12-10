import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/register_form.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';
import 'package:tsdm_client/utils/logger.dart';

/// State of the sign up page.
sealed class RegisterState {
  const RegisterState();
}

/// Fetching the forum's sign up form.
final class RegisterStateLoading extends RegisterState {
  /// Constructor.
  const RegisterStateLoading();
}

/// No form to fill in the app: the forum shows a message instead ([exception] is a [RegisterUnavailableException]),
/// the page needs something the app cannot draw, or it could not be fetched. The browser is offered.
final class RegisterStateUnavailable extends RegisterState {
  /// Constructor.
  const RegisterStateUnavailable(this.exception);

  /// Why.
  final AppException exception;
}

/// The form is on screen.
final class RegisterStateReady extends RegisterState {
  /// Constructor.
  const RegisterStateReady({
    required this.form,
    required this.round,
    this.question = '',
    this.submitting = false,
    this.exception,
  });

  /// The form to fill.
  final RegisterForm form;

  /// Counts the forms fetched: a new one has a new captcha, and the answer typed for the last is cleared.
  final int round;

  /// The question of the form, empty when it asks none.
  final String question;

  /// The form was sent, the answer is awaited.
  final bool submitting;

  /// Why the last attempt failed.
  final AppException? exception;
}

/// The forum accepted the sign up.
final class RegisterStateDone extends RegisterState {
  /// Constructor.
  const RegisterStateDone(this.result);

  /// What it answered.
  final RegisterResult result;
}

/// Cubit of the sign up page: fetches the forum's form, sends it, and fetches a new one after a refusal (the
/// captcha of a form is good for one attempt).
final class RegisterCubit extends Cubit<RegisterState> with LoggerMixin, DropEmitAfterClose {
  /// Constructor.
  RegisterCubit(this._repo) : super(const RegisterStateLoading());

  final AuthenticationRepository _repo;

  int _round = 0;

  /// Fetch the form. [after] is the failure of the attempt that made a new form necessary, shown above it.
  Future<void> load({AppException? after}) async {
    if (after == null) {
      emit(const RegisterStateLoading());
    }
    final formEither = await _repo.fetchRegisterForm().run();
    if (isClosed) {
      return;
    }
    if (formEither.isLeft()) {
      final e = formEither.unwrapErr();
      handle(e);
      emit(RegisterStateUnavailable(e));
      return;
    }
    final form = formEither.unwrap();
    if (form.unsupported || form.fields.isEmpty) {
      emit(RegisterStateUnavailable(RegisterUnsupportedException()));
      return;
    }
    var question = '';
    if (form.needQuestion) {
      final questionEither = await _repo.fetchRegisterQuestion().run();
      if (isClosed) {
        return;
      }
      if (questionEither.isLeft()) {
        emit(RegisterStateUnavailable(questionEither.unwrapErr()));
        return;
      }
      question = questionEither.unwrap();
    }
    _round += 1;
    emit(RegisterStateReady(form: form, round: _round, question: question, exception: after));
  }

  /// Send the form: [values] by field name, [captcha] and [answer] when asked for, [agreed] the rules.
  Future<void> submit({
    required Map<String, String> values,
    required String captcha,
    required String answer,
    required bool agreed,
  }) async {
    final current = state;
    if (current is! RegisterStateReady || current.submitting) {
      return;
    }
    emit(
      RegisterStateReady(form: current.form, round: current.round, question: current.question, submitting: true),
    );
    final result = await _repo.register(values: values, captcha: captcha, answer: answer, agreed: agreed).run();
    if (isClosed) {
      return;
    }
    if (result.isRight()) {
      emit(RegisterStateDone(result.unwrap()));
      return;
    }
    final e = result.unwrapErr();
    if (e is! RegisterRejectedException) {
      handle(e);
    }
    await load(after: e);
  }
}
