import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/session_expiry/cubit/session_expiry_cubit.dart';
import 'package:tsdm_client/routes/screen_paths.dart';

/// Open the login page from a "log in" button where the forum answered as to a guest (a page or a poll that needs a
/// login, a failure or the end of a list asking for one, the guest home, a guest asking to reply); true once an account
/// logged in there, false when the page was left without a login.
///
/// That is also what the member meets when the login of the account in use expired: the account stays in use and the
/// forum answers it as a guest (`AuthenticationRepository.markCurrentSessionExpired`). The form is then filled with its
/// name, as the account lists do. Not before the expiry is known ([SessionExpiryCubit] reads it a moment after the
/// start), and not for adding an account, which opens the login page itself.
Future<bool> pushLoginAgain(BuildContext context) async {
  final expired = context.readOrNull<SessionExpiryCubit>()?.state.expiredUids ?? const <int>{};
  // Looked up only for an expired account: before its login is verified, the account in use is read from the stored
  // cookie and settings.
  final user = expired.isEmpty ? null : context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUser;
  final name = user?.username;
  final loggedIn = await context.pushNamed<bool>(
    ScreenPaths.login,
    queryParameters: {if (name != null && name.isNotEmpty && expired.contains(user?.uid)) 'username': name},
  );
  return loggedIn ?? false;
}
