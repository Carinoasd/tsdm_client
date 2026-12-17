import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/bloc/register_cubit.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/register_form.dart';
import 'package:tsdm_client/features/authentication/widgets/captcha_image.dart';
import 'package:tsdm_client/features/in_app_browser/utils/open_forum_page.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/debounce_buttons.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// Widest the form grows, as the login form.
const _formMaxWidth = 520.0;

/// Reason the auto sync is paused with while the sign up changes the account in use.
const _pauseReason = 'register';

/// Sign up in the app: the forum's own sign up form, drawn from its page.
///
/// Pops with true once the forum made the account and this device is logged in as it.
class RegisterPage extends StatelessWidget {
  /// Constructor.
  const RegisterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.t.registerPage.title)),
      body: BlocProvider(
        create: (context) {
          final cubit = RegisterCubit(context.repo<AuthenticationRepository>());
          unawaited(cubit.load());
          return cubit;
        },
        child: const SafeArea(top: false, child: _RegisterBody()),
      ),
    );
  }
}

class _RegisterBody extends StatefulWidget {
  const _RegisterBody();

  @override
  State<_RegisterBody> createState() => _RegisterBodyState();
}

class _RegisterBodyState extends State<_RegisterBody> {
  final _formKey = GlobalKey<FormState>();

  /// What was typed, by field name: kept when a new form is fetched after a refusal (the names are the site's
  /// settings, the same in every form).
  final _texts = <String, TextEditingController>{};
  final _choices = <String, String>{};
  final _shown = <String>{};
  final _captcha = TextEditingController();
  final _answer = TextEditingController();
  final _captchaImage = CaptchaImageController();
  bool _agreed = false;
  int _round = 0;

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    _captcha.dispose();
    _answer.dispose();
    _captchaImage.dispose();
    super.dispose();
  }

  TextEditingController _text(RegisterField field) =>
      _texts.putIfAbsent(field.name, () => TextEditingController(text: field.value));

  String _errorText(BuildContext context, AppException e) => switch (e) {
    RegisterRejectedException(:final message) || RegisterUnavailableException(:final message) => message ?? '',
    RegisterMessageNotFoundException() => context.t.registerPage.unknownResult,
    RegisterUnsupportedException() || RegisterFormNotFoundException() => context.t.registerPage.unsupported,
    _ => context.t.general.failedToLoad,
  };

  Future<void> _openBrowser(BuildContext context) async {
    if (!await openForumPageInBrowser(GoRouter.of(context), signUpPage, guest: true) && context.mounted) {
      showSnackBar(context: context, message: context.t.openInAppPage.browserLaunchFailed, clearPrevious: true);
    }
  }

  Future<void> _submit(BuildContext context, RegisterStateReady state) async {
    final tr = context.t.registerPage;
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (state.form.rulesValue != null && !_agreed) {
      showSnackBar(context: context, message: tr.rulesNotAgreed, clearPrevious: true);
      return;
    }
    final values = <String, String>{
      for (final f in state.form.fields)
        f.name: f.kind == RegisterFieldKind.select ? _choices[f.name] ?? f.value : _text(f).text,
    };
    // As the login: the auto sync must not run while the account in use changes.
    final sync = context.read<AutoNotificationCubit>();
    for (var times = 10; sync.pause(_pauseReason); times--) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!context.mounted) {
        return;
      }
      if (times <= 0) {
        // Told, as the login and the account switch do: the button seemed to do nothing.
        showSnackBar(context: context, message: context.t.loginPage.syncBusy, clearPrevious: true);
        return;
      }
    }
    if (!context.mounted) {
      sync.resume(_pauseReason);
      return;
    }
    await context.read<RegisterCubit>().submit(
      values: values,
      captcha: _captcha.text.trim(),
      answer: _answer.text.trim(),
      agreed: _agreed,
    );
    sync.resume(_pauseReason);
  }

  Widget _buildField(BuildContext context, RegisterField field) {
    final tr = context.t.registerPage;
    String? validate(String? v) => field.required && (v ?? '').trim().isEmpty ? tr.fieldEmpty(name: field.label) : null;
    switch (field.kind) {
      case RegisterFieldKind.select:
        final value = _choices[field.name] ?? field.value;
        return DropdownButtonFormField<String>(
          style: AppTheme.dropdownStyle(context),
          initialValue: field.options.any((o) => o.value == value) ? value : null,
          isExpanded: true,
          borderRadius: BorderRadius.circular(appInnerRadius),
          decoration: appFieldDecoration(label: field.label, helper: field.hint.isEmpty ? null : field.hint),
          items: [
            for (final o in field.options)
              DropdownMenuItem(
                value: o.value,
                child: Text(o.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _choices[field.name] = v ?? ''),
          validator: validate,
        );
      case RegisterFieldKind.password:
        final shown = _shown.contains(field.name);
        final passwords = context.read<RegisterCubit>().state;
        return TextFormField(
          controller: _text(field),
          obscureText: !shown,
          // The password and its confirmation: a password manager may offer a new strong one.
          autofillHints: const [AutofillHints.newPassword],
          decoration: appFieldDecoration(
            label: field.label,
            helper: field.hint.isEmpty ? null : field.hint,
            icon: Icons.password,
            suffix: Focus(
              canRequestFocus: false,
              descendantsAreFocusable: false,
              child: IconButton(
                icon: Icon(shown ? Icons.visibility : Icons.visibility_off),
                tooltip: shown ? context.t.loginPage.hidePassword : context.t.loginPage.showPassword,
                onPressed: () => setState(() => shown ? _shown.remove(field.name) : _shown.add(field.name)),
              ),
            ),
          ),
          validator: (v) {
            final empty = validate(v);
            if (empty != null || passwords is! RegisterStateReady) {
              return empty;
            }
            // The password and its confirmation: the forum would refuse a mismatch, and a refusal costs a captcha.
            final all = passwords.form.fields.where((f) => f.kind == RegisterFieldKind.password).toList();
            return all.length == 2 && field.name == all[1].name && _text(all[0]).text != v ? tr.passwordMismatch : null;
          },
        );
      case RegisterFieldKind.text || RegisterFieldKind.textarea:
        return TextFormField(
          controller: _text(field),
          maxLength: field.maxLength,
          maxLines: field.kind == RegisterFieldKind.textarea ? 4 : 1,
          minLines: field.kind == RegisterFieldKind.textarea ? 2 : 1,
          decoration: appFieldDecoration(
            label: field.label,
            helper: field.hint.isEmpty ? null : field.hint,
          ).copyWith(counterText: ''),
          validator: validate,
        );
    }
  }

  Widget _buildForm(BuildContext context, RegisterStateReady state, EdgeInsets padding) {
    final tr = context.t.registerPage;
    final form = state.form;
    final error = state.exception;
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: padding.copyWith(top: 24, bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[
              AppNoticeBanner(message: _errorText(context, error), tone: AppNoticeTone.error),
              const SizedBox(height: appSurfaceGap),
            ],
            AppFormSection(
              children: [
                for (final field in form.fields) _buildField(context, field),
                if (form.needQuestion)
                  TextFormField(
                    controller: _answer,
                    decoration: appFieldDecoration(label: state.question, icon: Icons.question_answer_outlined),
                    validator: (v) => (v ?? '').trim().isEmpty ? context.t.loginPage.answerEmpty : null,
                  ),
                if (form.needCaptcha)
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _captcha,
                          decoration: appFieldDecoration(label: context.t.loginPage.verifyCode, icon: Icons.pin),
                          validator: (v) => (v ?? '').trim().isEmpty ? context.t.loginPage.verifyCodeEmpty : null,
                        ),
                      ),
                      sizedBoxW12H12,
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: CaptchaImage(
                          _captchaImage,
                          // A new form has a new captcha: a new widget fetches it.
                          key: ValueKey('register-captcha-${state.round}'),
                          fetch: context.read<AuthenticationRepository>().fetchRegisterCaptchaImage,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (form.rulesValue != null) ...[
              const SizedBox(height: appSurfaceGap),
              Row(
                children: [
                  Checkbox(value: _agreed, onChanged: (v) => setState(() => _agreed = v ?? false)),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _agreed = !_agreed),
                      child: Text(tr.agreeRules),
                    ),
                  ),
                  if (form.rulesText.isNotEmpty)
                    TextButton(
                      onPressed: () async => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(tr.rules),
                          content: SingleChildScrollView(child: SelectableText(form.rulesText)),
                          actions: [
                            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.ok)),
                          ],
                        ),
                      ),
                      child: Text(tr.rules),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            DebounceFilledButton(
              shouldDebounce: state.submitting,
              onPressed: () async => _submit(context, state),
              child: Text(tr.submit),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnavailable(BuildContext context, RegisterStateUnavailable state, EdgeInsets padding) {
    final tr = context.t.registerPage;
    return SingleChildScrollView(
      padding: padding.copyWith(top: 24, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppNoticeBanner(message: _errorText(context, state.exception), tone: AppNoticeTone.error, selectable: true),
          const SizedBox(height: 16),
          FilledButton(onPressed: () async => _openBrowser(context), child: Text(tr.openInBrowser)),
          sizedBoxW12H12,
          TextButton(
            onPressed: () async => context.read<RegisterCubit>().load(),
            child: Text(context.t.general.retry),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<RegisterCubit, RegisterState>(
      listener: (context, state) async {
        if (state is RegisterStateReady && state.round != _round) {
          _round = state.round;
          _captcha.clear();
          _answer.clear();
        }
        if (state is! RegisterStateDone) {
          return;
        }
        final message = state.result.message;
        switch (state.result) {
          case RegisterLoggedIn():
            if (message.isNotEmpty) {
              showSnackBar(context: context, message: message, clearPrevious: true);
            }
            Navigator.of(context).pop(true);
          case RegisterPending():
            // Nothing to log in as yet: the forum's message says what to do next (an email to open).
            await showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                content: SelectableText(message),
                actions: [
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.ok)),
                ],
              ),
            );
            if (context.mounted) {
              Navigator.of(context).pop(false);
            }
        }
      },
      builder: (context, state) => AppCenteredList(
        maxWidth: _formMaxWidth,
        builder: (context, padding, _) => switch (state) {
          RegisterStateLoading() || RegisterStateDone() => const CenteredCircularIndicator(),
          RegisterStateUnavailable() => _buildUnavailable(context, state, padding),
          RegisterStateReady() => _buildForm(context, state, padding),
        },
      ),
    );
  }
}
