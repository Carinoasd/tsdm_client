import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/bloc/authentication_bloc.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/widgets/captcha_image.dart';
import 'package:tsdm_client/features/in_app_browser/utils/open_forum_page.dart';
import 'package:tsdm_client/features/local_notice/notification_permission_prompt.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

// TODO: Fetch login questions dynamically from web server.
/// The forum's login security questions, in the order of their `questionid` (0 is none).
List<String> _loginQuestions(BuildContext context) {
  final q = context.t.adminTools.questions;
  return [context.t.loginPage.noSecurityQuestion, q.q1, q.q2, q.q3, q.q4, q.q5, q.q6, q.q7];
}

/// Text telling why a login failed, for the [exception] the authentication bloc reports.
///
/// The login's own failures come first: the classifier of failed loads takes each of them for an unknown failure. A
/// refusal the app does not map (a frozen account, an IP limit) is told in the forum's own words; a failed request (no
/// network, a timeout, too many requests, the site's browser check) the way every failed load tells it.
String loginErrorText(BuildContext context, Object? exception) => switch (exception) {
  LoginFormHashNotFoundException() => context.t.loginPage.hashValueNotFound,
  LoginInvalidFormHashException() => context.t.loginPage.failedToGetFormHash,
  LoginMessageNotFoundException() => context.t.loginPage.failedToLoginMessageNodeNotFound,
  LoginIncorrectCaptchaException() => context.t.loginPage.loginResultIncorrectCaptcha,
  LoginInvalidCredentialException() => context.t.loginPage.loginResultIncorrectUsernameOrPassword,
  LoginIncorrectSecurityQuestionException() => context.t.loginPage.loginResultIncorrectQuestionOrAnswer,
  LoginAttemptLimitException() => context.t.loginPage.loginResultTooManyLoginAttempts,
  LoginUserInfoNotFoundException() => context.t.loginPage.loginFailed,
  LoginOtherErrorException(:final message?) when message.trim().isNotEmpty => context.displayText(message.trim()),
  LoginOtherErrorException() => context.t.loginPage.loginResultOtherErrors,
  final AppException e => failureReason(context, LoadFailure.of(e)),
  _ => context.t.general.failedToLoad,
};

/// Whether the system password manager reaches the form through Flutter's autofill: Android and iOS. The desktop
/// engines do not implement `TextInput.finishAutofillContext`, which an [AutofillGroup] also calls when it goes away:
/// there the call fails with an uncaught error, which the app records as an abnormal end of the run.
bool get _platformAutofill =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// Form for user to fill login info.
class LoginForm extends StatefulWidget {
  /// Constructor.
  const LoginForm({
    this.redirectPath,
    this.redirectPathParameters,
    this.redirectExtra,
    this.username,
    this.padding,
    super.key,
  });

  /// The url path to redirect back once login succeed.
  final String? redirectPath;

  /// The path parameters of url to redirect back.
  final Map<String, String>? redirectPathParameters;

  /// The extra object of url to redirect back.
  final Object? redirectExtra;

  /// Optional autofilled username.
  final String? username;

  /// Padding of the scroll view of the form, centers it on wide windows.
  final EdgeInsetsGeometry? padding;

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> with LoggerMixin {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController usernameController;
  late final TextEditingController passwordController;
  late final TextEditingController answerController;
  late final TextEditingController verifyCodeController;
  late final CaptchaImageController captchaImageController;

  bool _showPassword = false;

  /// The `questionid` of the chosen security question, 0 for none.
  int _question = 0;

  LoginField loginField = LoginField.username;

  late final FocusNode loginFieldFocus;
  late final FocusNode passwordFieldFocus;

  /// What the last login sent to the forum: only that is offered to the password manager, once accepted.
  UserCredential? _sent;

  Future<void> _login(BuildContext context, LoginField loginField, AuthenticationState state) async {
    if (state.status == AuthenticationStatus.failure) {
      // A form the site's browser check refused is refused again until the check is passed, and none starts on its
      // own for a while after one was closed: Retry shows it, as the failure view does. The form is loaded whatever
      // the check came to: a site that asks the web view for no check any more ends it unpassed.
      if (SiteCheck.canPass && LoadFailure.of(state.loginException).kind == LoadFailureKind.challenge) {
        await SiteCheck.pass(byUser: true);
        if (!context.mounted) {
          return;
        }
      }
      context.read<AuthenticationBloc>().add(AuthenticationFetchLoginHashRequested());
      return;
    }
    if (formKey.currentState == null || !(formKey.currentState!).validate()) {
      return;
    }

    final credential = UserCredential(
      loginField: loginField,
      loginFieldValue: usernameController.text,
      password: passwordController.text,
      // formHash: state.loginHash!.formHash,
      tsdmVerify: verifyCodeController.text,
      securityQuestion: _question == 0
          ? null
          : SecurityQuestion(questionId: '$_question', answer: answerController.text),
    );

    // App wide: it outlives this page.
    final sync = context.read<AutoNotificationCubit>();
    var times = 10;
    while (sync.pause(_pauseReason)) {
      info('login is waiting for auto sync lock... $times');
      times -= 1;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (times <= 0 || !context.mounted) {
        info('auto sync lock timeout or canceled, do not login');
        if (context.mounted) {
          // As the account switch: a login refused without a word looked like a button that did nothing.
          showSnackBar(context: context, message: context.t.loginPage.syncBusy, clearPrevious: true);
        }
        return;
      }
    }
    sync.pause(_pauseReason);
    final bloc = context.read<AuthenticationBloc>();
    // The bloc acts on a login only while it holds a form: of two logins that waited for the auto sync together, the
    // one sent second is dropped, and must not replace what the password manager may be offered.
    if (bloc.state.status == AuthenticationStatus.gotHash) {
      _sent = credential;
    }
    // Listened to before the login is added, so its end cannot be missed.
    final ended = bloc.stream
        .firstWhere(
          (s) => s.status == AuthenticationStatus.success || s.status == AuthenticationStatus.failure,
          orElse: () => bloc.state,
        )
        .then<bool>((_) => true);
    bloc.add(AuthenticationLoginRequested(credential));
    unawaited(_resumeSyncAfter(sync, bloc, ended));
  }

  /// The reason the login holds the in-app notification sync paused with.
  static const _pauseReason = 'login';

  /// Completed when this page goes away.
  final _disposed = Completer<bool>();

  /// Resume the in-app notification sync once the login [ended] or, when the page went away first, once the login
  /// the bloc was running ended: however it ended.
  ///
  /// It used to be resumed by the listener of this page only: leaving the page while the login was on its way closed
  /// the bloc before the forum answered, and the sync stayed paused until the app restarted. Closing the bloc does not
  /// stop the login (the forum's answer still logs the account in), so the sync waits for that, not for the bloc. A
  /// login that waited beside another one and was dropped by the bloc ends with the other one.
  Future<void> _resumeSyncAfter(AutoNotificationCubit sync, AuthenticationBloc bloc, Future<bool> ended) async {
    try {
      if (!await Future.any([ended, _disposed.future])) {
        await bloc.loggingIn;
      }
    } finally {
      sync.resume(_pauseReason);
    }
  }

  /// Leave the login page now that an account is logged in: back, or on to the page the login was asked for.
  void _leaveLoggedIn(BuildContext context) {
    if (widget.redirectPath == null) {
      debug('login success, redirect back');
      // True: the page that opened this one tells a login from a page left without one (`NeedLoginPage`).
      Navigator.of(context).pop(true);
    } else {
      debug(
        'login success, redirect back to: path=${widget.redirectPath} '
        'with parameters=${widget.redirectPathParameters}, '
        'extra=${widget.redirectExtra}',
      );
      context.pushReplacementNamed(
        widget.redirectPath!,
        pathParameters: widget.redirectPathParameters ?? {},
        extra: widget.redirectExtra,
      );
    }
  }

  /// Open the sign up page; it comes back with true once the new account is logged in on this device.
  Future<void> _register(BuildContext context) async {
    final done = await context.pushNamed<bool>(ScreenPaths.register);
    if (done != true || !context.mounted) {
      return;
    }
    _leaveLoggedIn(context);
    askNotificationPermissionAfterLogin();
  }

  /// Icon and title above the fields.
  Widget _buildHead(BuildContext context) {
    final tr = context.t.loginPage;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        const AppIconTile(Icons.lock_person_outlined, size: 56),
        sizedBoxW12H12,
        Text(
          tr.title,
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  /// How the account is identified: chips that wrap on narrow screens, instead of a drop down squeezed into the
  /// prefix of the field.
  Widget _buildLoginFieldChips(BuildContext context) {
    final tr = context.t.loginPage;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (field, label, icon) in [
          (LoginField.username, tr.loginField.username, Icons.person_outline),
          (LoginField.uid, tr.loginField.uid, Icons.tag),
          (LoginField.email, tr.loginField.email, Icons.alternate_email_outlined),
        ])
          ChoiceChip(
            avatar: Icon(icon, size: 18),
            label: Text(label),
            selected: loginField == field,
            showCheckmark: false,
            onSelected: (_) {
              setState(() => loginField = field);
              loginFieldFocus.requestFocus();
            },
          ),
      ],
    );
  }

  /// The account and password [fields] as one autofill context where the platform has one ([_platformAutofill]): the
  /// password manager fills them together, and is asked to save them only once the forum accepted the login (the
  /// listener in [build]). Leaving the page drops the context instead of committing it, so a refused password is never
  /// offered for saving.
  Widget _withAutofill(Widget fields) =>
      _platformAutofill ? AutofillGroup(onDisposeAction: AutofillContextAction.cancel, child: fields) : fields;

  Widget _buildForm(BuildContext context, AuthenticationState state) {
    // Only allow to press login button when got hash but not logged in.
    final pending = state.status != AuthenticationStatus.gotHash && state.status != AuthenticationStatus.failure;
    final tr = context.t.loginPage;

    // The action key of the keyboard (Enter on a desktop) does what the button does, and both do nothing while the
    // form loads or a login is on its way (pending, the button's spinner): the bloc would drop a login sent while the
    // form loads, after `_login` paused the auto sync for it.
    Future<void> submit(String _) async {
      if (!pending) {
        await _login(context, loginField, state);
      }
    }

    // Not a lazy list: every field and the login / retry button stay built, so `validate` checks all the fields
    // (a lazy list skips the ones scrolled away) and the retry button can be reached at any text scale.
    return Form(
      key: formKey,
      child: SingleChildScrollView(
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHead(context),
            const SizedBox(height: 16),
            AppFormSection(
              title: context.t.settingsPage.accountSection.title,
              icon: Icons.account_circle_outlined,
              children: [
                _buildLoginFieldChips(context),
                _withAutofill(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        autofocus: widget.username == null,
                        focusNode: loginFieldFocus,
                        controller: usernameController,
                        // A password manager keeps a username or an email; the UID is the forum's number for the
                        // account, nothing it could fill.
                        autofillHints: switch (loginField) {
                          LoginField.username => const [AutofillHints.username],
                          LoginField.uid => null,
                          LoginField.email => const [AutofillHints.email],
                        },
                        keyboardType: switch (loginField) {
                          LoginField.username => TextInputType.text,
                          LoginField.uid => TextInputType.number,
                          LoginField.email => TextInputType.emailAddress,
                        },
                        textInputAction: TextInputAction.next,
                        decoration: appFieldDecoration(
                          label: switch (loginField) {
                            LoginField.username => tr.loginField.username,
                            LoginField.uid => tr.loginField.uid,
                            LoginField.email => tr.loginField.email,
                          },
                          icon: switch (loginField) {
                            LoginField.username => Icons.person_outline,
                            LoginField.uid => Icons.tag,
                            LoginField.email => Icons.alternate_email_outlined,
                          },
                        ),
                        validator: (v) => v!.trim().isNotEmpty ? null : tr.usernameEmpty,
                      ),
                      sizedBoxW12H12,
                      TextFormField(
                        controller: passwordController,
                        focusNode: passwordFieldFocus,
                        autofillHints: const [AutofillHints.password],
                        decoration: appFieldDecoration(
                          label: tr.password,
                          icon: Icons.password,
                          suffix: Focus(
                            canRequestFocus: false,
                            descendantsAreFocusable: false,
                            child: IconButton(
                              icon: _showPassword ? const Icon(Icons.visibility) : const Icon(Icons.visibility_off),
                              tooltip: _showPassword ? tr.hidePassword : tr.showPassword,
                              onPressed: () {
                                setState(() {
                                  _showPassword = !_showPassword;
                                });
                              },
                            ),
                          ),
                        ),
                        obscureText: !_showPassword,
                        validator: (v) => v!.trim().isNotEmpty ? null : tr.passwordEmpty,
                        onFieldSubmitted: submit,
                      ),
                    ],
                  ),
                ),
                // Captcha is only required when the server says so. It and the answer below stay out of autofill (the
                // default of a TextFormField): a password manager has nothing to fill there.
                if (state.loginHash?.needCaptcha ?? false)
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: verifyCodeController,
                          decoration: appFieldDecoration(label: tr.verifyCode, icon: Icons.pin),
                          validator: (v) => v!.trim().isNotEmpty ? null : tr.verifyCodeEmpty,
                          onFieldSubmitted: submit,
                        ),
                      ),
                      sizedBoxW12H12,
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: CaptchaImage(captchaImageController),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: appSurfaceGap),
            AppFormSection(
              title: tr.securityQuestion,
              icon: Icons.shield_outlined,
              children: [
                InputDecorator(
                  // The dropdown is not dense: dense, its tap target was 24 high. Its 48 sit in the field's padding
                  // instead, so the field stays as high as the text fields above.
                  decoration: appFieldDecoration(
                    label: tr.securityQuestion,
                    icon: Icons.question_mark_outlined,
                  ).copyWith(contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4)),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      style: AppTheme.dropdownStyle(context),
                      value: _question,
                      // Long questions are cut with an ellipsis instead of overflowing on narrow phones.
                      isExpanded: true,
                      borderRadius: BorderRadius.circular(appInnerRadius),
                      onChanged: (newValue) {
                        if (newValue == null) {
                          return;
                        }
                        setState(() {
                          _question = newValue;
                        });
                      },
                      items: _loginQuestions(context).indexed.map((e) {
                        return DropdownMenuItem<int>(
                          value: e.$1,
                          child: Text(e.$2, maxLines: 1, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                TextFormField(
                  controller: answerController,
                  decoration: appFieldDecoration(
                    label: tr.answer,
                    icon: Icons.question_answer_outlined,
                  ).copyWith(enabled: _question != 0),
                  validator: (v) => _question == 0 || v!.trim().isNotEmpty ? null : tr.answerEmpty,
                  onFieldSubmitted: submit,
                ),
              ],
            ),
            // Also under the form loaded again after a refused login, until the next attempt.
            if (state.loginException != null) ...[
              const SizedBox(height: appSurfaceGap),
              AppNoticeBanner(message: loginErrorText(context, state.loginException), tone: AppNoticeTone.error),
            ],
            const SizedBox(height: 16),
            // Never turned off: a button turned off hands the keyboard focus to the control before it, where the next
            // Enter does something else (opens the sign up page, for one). A press meanwhile does nothing (submit).
            FilledButton(
              onPressed: () async => submit(''),
              child: pending
                  // In the button's foreground colour: the spinner's own, the primary colour, does not show on the
                  // primary fill of a button left on. Its label is what a screen reader says for the button meanwhile.
                  ? Builder(
                      builder: (context) => SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: DefaultTextStyle.of(context).style.color,
                          semanticsLabel: switch (state.status) {
                            AuthenticationStatus.loggingIn ||
                            AuthenticationStatus.success => context.t.general.pleaseWait,
                            _ => tr.preparingLogin,
                          },
                        ),
                      ),
                    )
                  : Text(state.status == AuthenticationStatus.failure ? context.t.general.retry : tr.login),
            ),
            sizedBoxW12H12,
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  key: const ValueKey('login-sign-up'),
                  child: Text(tr.signUp),
                  onPressed: () async => _register(context),
                ),
                TextButton(
                  key: const ValueKey('login-lost-password'),
                  child: Text(tr.lostPassword),
                  onPressed: () async => _openSignedOut(context, lostPasswordPage),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    usernameController = TextEditingController(text: widget.username);
    passwordController = TextEditingController();
    answerController = TextEditingController();
    verifyCodeController = TextEditingController();
    loginFieldFocus = FocusNode();
    passwordFieldFocus = FocusNode();
    captchaImageController = CaptchaImageController();

    if (widget.username != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => passwordFieldFocus.requestFocus());
    }
  }

  @override
  void dispose() {
    _disposed.complete(false);
    usernameController.dispose();
    passwordController.dispose();
    answerController.dispose();
    verifyCodeController.dispose();
    loginFieldFocus.dispose();
    passwordFieldFocus.dispose();
    captchaImageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthenticationBloc, AuthenticationState>(
      listener: (context, state) async {
        if (state.status == AuthenticationStatus.success) {
          // Offer the accepted login to the password manager before the page goes. Fields edited while the login was
          // on its way hold what the forum never checked: their context is dropped instead.
          if (_platformAutofill) {
            final sent = _sent;
            TextInput.finishAutofillContext(
              shouldSave:
                  sent != null &&
                  sent.loginField == loginField &&
                  sent.loginFieldValue == usernameController.text &&
                  sent.password == passwordController.text,
            );
          }
          // The auto sync the login paused resumes by itself (_resumeSyncAfter).
          _leaveLoggedIn(context);
          // Now that there is an account to notify for: the card explaining the notification permission, once.
          askNotificationPermissionAfterLogin();
        } else if (state.status == AuthenticationStatus.failure) {
          // The bloc owns form refresh; listeners must not start duplicate sessions.
          verifyCodeController.clear();
        }
      },
      child: BlocBuilder<AuthenticationBloc, AuthenticationState>(builder: _buildForm),
    );
  }
}

/// Open the forum page [url] signed out: the forum shows the sign up and the lost password pages to a guest only, and
/// an account may be in use while another one logs in.
Future<void> _openSignedOut(BuildContext context, String url) async {
  if (!await openForumPageInBrowser(GoRouter.of(context), url, guest: true) && context.mounted) {
    showSnackBar(context: context, message: context.t.openInAppPage.browserLaunchFailed, clearPrevious: true);
  }
}
