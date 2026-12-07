import 'package:tsdm_client/shared/models/models.dart';

/// How a field of the forum's sign up form is filled.
enum RegisterFieldKind {
  /// One line of text.
  text,

  /// One line of text, hidden while typed.
  password,

  /// Several lines of text.
  textarea,

  /// One of [RegisterField.options].
  select,
}

/// A field of the forum's sign up form, as the page prints it.
///
/// The forum names the account fields with random words set in its admin panel (`reginput`) and adds the profile
/// fields the site asks for at sign up, so the app does not know the fields ahead: it draws what the page has.
final class RegisterField {
  /// Constructor.
  const RegisterField({
    required this.name,
    required this.label,
    required this.kind,
    this.required = false,
    this.hint = '',
    this.value = '',
    this.maxLength,
    this.options = const [],
  });

  /// Name the value is posted with.
  final String name;

  /// Label printed in front of the field, without the trailing colon.
  final String label;

  /// How the field is filled.
  final RegisterFieldKind kind;

  /// The forum marks the field as required.
  final bool required;

  /// Tip printed beside the field, may be empty.
  final String hint;

  /// Value the page prefilled.
  final String value;

  /// Longest value the page allows.
  final int? maxLength;

  /// Choices of a [RegisterFieldKind.select] field: the posted value and its text.
  final List<({String value, String label})> options;
}

/// The forum's sign up form.
final class RegisterForm {
  /// Constructor.
  const RegisterForm({
    required this.action,
    required this.hidden,
    required this.fields,
    this.secCodeHash,
    this.secCodeModule = 'member::register',
    this.secQaaHash,
    this.rulesValue,
    this.rulesText = '',
    this.unsupported = false,
  });

  /// Where the form is posted, relative to the site.
  final String action;

  /// Hidden inputs, posted back as they are.
  final Map<String, String> hidden;

  /// Fields to fill, in the order of the page.
  final List<RegisterField> fields;

  /// Id of the captcha of this form, null when the forum asks for none.
  final String? secCodeHash;

  /// Module the captcha is checked for (`seccodemodid`).
  final String secCodeModule;

  /// Id of the question of this form, null when the forum asks none.
  final String? secQaaHash;

  /// Value of the "agree to the rules" checkbox, null when the forum has no rules to agree to.
  final String? rulesValue;

  /// The rules, as plain text.
  final String rulesText;

  /// The page has a required control the app cannot draw (a file, a region picker loaded step by step): the sign up
  /// is finished in the browser instead.
  final bool unsupported;

  /// The form asks for a captcha.
  bool get needCaptcha => secCodeHash != null;

  /// The form asks a question.
  bool get needQuestion => secQaaHash != null;
}

/// What the forum answered to a sign up it accepted.
sealed class RegisterResult {
  const RegisterResult(this.message);

  /// The forum's message, as plain text.
  final String message;
}

/// The account exists and this session is logged in as it (also when it still waits for the email or manual check).
final class RegisterLoggedIn extends RegisterResult {
  /// Constructor.
  const RegisterLoggedIn(this.user, super.message);

  /// The new account.
  final UserLoginInfo user;
}

/// Accepted without an account yet: the forum sent an email with the address to go on from.
final class RegisterPending extends RegisterResult {
  /// Constructor.
  const RegisterPending(super.message);
}
