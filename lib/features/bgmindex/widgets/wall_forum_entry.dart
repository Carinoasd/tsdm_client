import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/widgets/list_app_bar/list_app_bar.dart';

/// The menu item of a forum page opening its poster wall: [MenuCustomItem] when the plugin answered [access] that the
/// forum is indexed ([BgmIndexAvailable]), null for any other answer or none yet.
MenuCustomItem? bgmIndexMenuItem(BuildContext context, {required int fid, required BgmIndexAccess? access}) =>
    access is BgmIndexAvailable
    ? MenuCustomItem(
        id: 'bgmindex-wall',
        icon: Icons.view_module_outlined,
        description: context.t.bgmIndex.menu,
        onSelected: () async => context.pushNamed(ScreenPaths.bgmIndexWall, pathParameters: {'fid': '$fid'}),
      )
    : null;

/// Whether a forum page offers its poster wall: the forum's page cannot tell (the app reads the forum from the app API,
/// which has no such button), so the plugin is asked once the page is up ([BgmIndexRepository.probe], which keeps the
/// answer per account and forum for the run, so a forum is asked once).
final class BgmIndexForumEntry {
  /// Constructor. [repository] is injected for tests; the account's network client otherwise.
  BgmIndexForumEntry({BgmIndexRepository Function()? repository}) : _repository = repository;

  final BgmIndexRepository Function()? _repository;

  /// The plugin's answer for the forum asked last, null before.
  BgmIndexAccess? access;

  /// The account and forum asked (`uid:fid`), null before.
  String? _asked;

  /// Ask the plugin about forum [fid] (as the forum page names it) for the account now logged in, unless it was asked
  /// already. True when [access] changed, so that the page rebuilds its menu. A forum id that is not a number is not
  /// asked; neither is anything without a network client (a test of another page).
  Future<bool> ask(String fid) async {
    final id = int.tryParse(fid);
    final factory =
        _repository ??
        (getIt.isRegistered<NetClientProvider>()
            ? () => BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid)
            : null);
    if (id == null || id <= 0 || factory == null) {
      return false;
    }
    final key = '${currentLoginUid()}:$id';
    if (key == _asked) {
      return false;
    }
    _asked = key;
    final before = access;
    // What another account was told is not this one's.
    access = null;
    BgmIndexAccess? answer;
    try {
      answer = await factory().probe(id);
    } on IdentityChangedException {
      // Another account meanwhile: the page asks again for it, unless it did already (the forum page reloaded for the
      // new account while this probe was out): that newer ask is not to be forgotten, or its answer is dropped.
      if (_asked == key) _asked = null;
      return false;
    }
    if (_asked != key) {
      return false;
    }
    if (answer is BgmIndexUnanswered) {
      // Asked again at the next load of the page.
      _asked = null;
    }
    access = answer;
    return (before is BgmIndexAvailable) != (answer is BgmIndexAvailable);
  }
}
