import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/blocking/utils/forum_url.dart';
import 'package:tsdm_client/features/netdisk/models/netdisk_link.dart';
import 'package:tsdm_client/features/netdisk/utils/netdisk_parser.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/clipboard.dart';

/// Open the share [link]: what the open chip of its row and a tap on the link itself in the post both do, in one place
/// so that the two do not drift apart.
///
/// The extract code goes along in the url where the service takes it ([NetdiskLink.openUrl]); otherwise it is copied
/// first, for the page of the service to ask ([NetdiskLink.needsCopyBeforeOpen]). A share without a code opens as
/// written.
///
/// Opened as a link out of the app: the host of an online storage service is never the forum's, so this is where a
/// tap on any other foreign link ends too (the browser, or the in-app one when every web link is sent there).
Future<void> openNetdiskLink(BuildContext context, NetdiskLink link) async {
  if (link.needsCopyBeforeOpen) {
    try {
      await copyToClipboard(context, link.extractCode!);
    } on PlatformException catch (e, st) {
      // The share opens all the same: the clipboard may be refused (on Windows while another program holds it
      // open), and the code is still on the chip of the row.
      talker.handle(e, st, 'failed to copy the extract code of a share');
    }
    if (!context.mounted) {
      return;
    }
  }
  await context.dispatchAsUrl(link.openUrl, external: true);
}

/// The share a tap on a link to [href] opens with its extract code, among [links], the online storage links of the
/// post: the first one at the address of [href] ([netdiskUrlOf]) a code is written for. Null for any other link and
/// for a share without a code, which open as written.
///
/// So does an address that carries a code where its service reads it ([_carriesCode]): that code is the one the
/// share was made with, while what is written beside the link may be another code (the password of the archive, as a
/// plain `密码`), which [NetdiskLink.openUrl] would put in its place.
///
/// Found by its address, not by its place in the post: a tap only knows the address. A share written twice with its
/// code beside one of them is opened with it from both; of two codes written for one address, the first counts.
NetdiskLink? netdiskLinkWithCodeOf(List<NetdiskLink> links, String href) {
  if (links.isEmpty) {
    return null;
  }
  final url = netdiskUrlOf(href);
  if (url == null || _carriesCode(url)) {
    return null;
  }
  return links.firstWhereOrNull((link) => link.url == url && link.extractCode != null);
}

/// Whether the online storage address [url] holds a code where its service reads it ([NetdiskProvider.codeParam]).
///
/// An address whose query cannot be decoded (an escape that is no UTF-8) counts as one: it may hold a code, which the
/// one written beside the link would replace. The open chip of its row puts the written code into the address all the
/// same ([NetdiskLink.openUrl]).
bool _carriesCode(String url) {
  final param = netdiskProviderOf(url)?.codeParam;
  final uri = Uri.tryParse(url);
  if (param == null || uri == null) {
    return false;
  }
  final query = safeQueryParameters(uri);
  return query == null || (query[param]?.isNotEmpty ?? false);
}
