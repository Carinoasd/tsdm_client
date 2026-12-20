import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';
import 'package:url_launcher/url_launcher.dart';

/// The payment app the donation code is for.
enum _DonationMethod {
  alipay(SupportDevelopmentDialog.imagePath, 'tsdm-client-alipay.jpg'),
  wechat(SupportDevelopmentDialog.wechatImagePath, 'tsdm-client-wechat.jpg')
  ;

  const _DonationMethod(this.imagePath, this.fileName);

  final String imagePath;
  final String fileName;
}

final _featureRequestUri = Uri.https('github.com', '/Carinoasd/tsdm_client/issues/new', {
  'template': '02_feedback.yml',
});

/// Voluntary donations and feature requests, opened explicitly by the user.
class SupportDevelopmentDialog extends StatefulWidget {
  /// Constructor.
  const SupportDevelopmentDialog({super.key});

  /// The app sponsor medals, in the order they are given.
  static const sponsorMedalUrls = [
    'https://img.tsdm39.com/img01/medal/10%E6%9C%88/mistral%E7%AB%A0.gif',
    'https://img.tsdm39.com/img01/medal/10%E6%9C%88/gpt%E7%AB%A0.gif',
    'https://img.tsdm39.com/img01/medal/10%E6%9C%88/gemini%E7%AB%A0.gif',
    'https://img.tsdm39.com/img01/medal/10%E6%9C%88/grok%E7%AB%A0.gif',
    'https://img.tsdm39.com/img01/medal/10%E6%9C%88/claude%E7%AB%A0.gif',
  ];

  /// The title badge given for all of [sponsorMedalUrls].
  static const sponsorTitleUrl = 'https://img.tsdm39.com/img01/title/claude.gif';

  /// Original Alipay donation image, bundled so it can also be viewed offline.
  static const imagePath = 'assets/images/alipay-donation.jpg';

  /// Original WeChat Pay donation image, bundled like [imagePath].
  static const wechatImagePath = 'assets/images/wechat-donation.jpg';

  /// What the Alipay code in [imagePath] holds.
  static const alipayCodeUrl = 'https://qr.alipay.com/fkx108737hye7gnf0p46oa6';

  /// Alipay's own link that opens [alipayCodeUrl] as if scanned, so a phone needs no second device to pay.
  static final Uri alipayAppUri = Uri.parse(
    'alipays://platformapi/startapp?saId=10000007&qrcode=${Uri.encodeComponent(alipayCodeUrl)}',
  );

  /// Opens WeChat. WeChat takes no link to its scanner or to a payment code (`wxp://` is read inside WeChat only),
  /// so the WeChat code goes to the photo library first and is picked from there in the scanner.
  static final Uri wechatAppUri = Uri.parse('weixin://');

  /// Hands a link to the app of its scheme; false where none took it.
  @visibleForTesting
  static Future<bool> Function(Uri uri) launchApp = _launchApp;

  /// Saves a picture to the photo library.
  @visibleForTesting
  static Future<void> Function(Uint8List bytes, String name) saveToGallery = (bytes, name) =>
      Gal.putImageBytes(bytes, name: name);

  /// Whether the open-in-app buttons are shown (phones only: a desktop shows the code to a phone).
  @visibleForTesting
  static bool Function() showAppButtons = () => isMobile;

  static Future<bool> _launchApp(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      talker.warning('launching ${uri.scheme} failed: $e');
      return false;
    }
  }

  /// The forum announcement 「支援天使，重建经费征集」: donations to this app get its rewards too, on the same terms.
  static const forumRewardUrl = '$baseUrl/forum.php?mod=viewthread&tid=1266879';

  /// The maintainer's forum account the sponsor messages after paying (the rewards are handed out by hand).
  static const maintainerUid = '2042122';

  /// The maintainer's forum username, shown as the chat's title.
  static const maintainerUsername = '大和啦';

  @override
  State<SupportDevelopmentDialog> createState() => _SupportDevelopmentDialogState();
}

class _SupportDevelopmentDialogState extends State<SupportDevelopmentDialog> with LoggerMixin {
  bool _saving = false;
  bool _opening = false;

  /// The outcome of the open-in-app button, shown under it: a snack bar would sit under this dialog's barrier.
  (String, AppNoticeTone)? _appNotice;
  _DonationMethod _method = _DonationMethod.alipay;
  bool _openingRequest = false;
  bool _requestOpenFailed = false;

  Future<void> _openFeatureRequest() async {
    if (_openingRequest) {
      return;
    }
    setState(() {
      _openingRequest = true;
      _requestOpenFailed = false;
    });
    var opened = false;
    try {
      opened = await openInExternalBrowser(_featureRequestUri);
    } on Object catch (e, st) {
      handleRaw(e, st);
    } finally {
      if (mounted) {
        setState(() {
          _openingRequest = false;
          _requestOpenFailed = !opened;
        });
      }
    }
  }

  Future<void> _saveImage() async {
    if (_saving) {
      return;
    }
    final tr = context.t.aboutPage;
    final method = _method;
    setState(() => _saving = true);
    try {
      final bytes = await _bytesOf(method);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr.saveDonationCode,
        fileName: method.fileName,
        type: FileType.custom,
        allowedExtensions: ['jpg'],
        bytes: isDesktop ? null : bytes,
      );
      if (path == null) {
        return;
      }
      if (isDesktop) {
        await File(path).writeAsBytes(bytes, flush: true);
      }
      if (mounted) {
        showSnackBar(context: context, message: tr.donationCodeSaved);
      }
    } on Object catch (e, st) {
      handleRaw(e, st);
      if (mounted) {
        showSnackBar(context: context, message: tr.donationCodeSaveFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<Uint8List> _bytesOf(_DonationMethod method) async {
    final asset = await rootBundle.load(method.imagePath);
    return asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
  }

  Future<void> _openInAlipay() async {
    if (_opening) {
      return;
    }
    final tr = context.t.aboutPage;
    setState(() {
      _opening = true;
      _appNotice = null;
    });
    final opened = await SupportDevelopmentDialog.launchApp(SupportDevelopmentDialog.alipayAppUri);
    if (mounted) {
      setState(() {
        _opening = false;
        _appNotice = opened ? null : (tr.alipayNotInstalled, AppNoticeTone.warning);
      });
    }
  }

  /// Save the WeChat code to the photo library, then open WeChat to pick it in the scanner.
  Future<void> _saveAndOpenWechat() async {
    if (_opening) {
      return;
    }
    final tr = context.t.aboutPage;
    setState(() {
      _opening = true;
      _appNotice = null;
    });
    try {
      await SupportDevelopmentDialog.saveToGallery(
        await _bytesOf(_DonationMethod.wechat),
        'tsdm-client-wechat',
      );
    } on Object catch (e, st) {
      if (e is GalException && e.type == GalExceptionType.permissionDenied) {
        warning('no photo library permission for the WeChat code');
      } else {
        handleRaw(e, st);
      }
      if (mounted) {
        setState(() {
          _opening = false;
          _appNotice = (
            e is GalException && e.type == GalExceptionType.permissionDenied
                ? tr.galleryPermissionDenied
                : tr.donationCodeSaveFailed,
            AppNoticeTone.error,
          );
        });
      }
      return;
    }
    final opened = await SupportDevelopmentDialog.launchApp(SupportDevelopmentDialog.wechatAppUri);
    if (mounted) {
      setState(() {
        _opening = false;
        _appNotice = opened ? (tr.wechatCodeSaved, AppNoticeTone.info) : (tr.wechatNotInstalled, AppNoticeTone.warning);
      });
    }
  }

  Future<void> _enlarge() async {
    final tr = context.t.aboutPage;
    final method = _method;
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: Colors.white,
        child: GestureDetector(
          key: const ValueKey('donation-code-enlarged'),
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Image.asset(method.imagePath, semanticLabel: _labelOf(tr, method)),
                  ),
                ),
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.black87),
                    tooltip: context.t.general.close,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _labelOf(TranslationsAboutPageEn tr, _DonationMethod method) => switch (method) {
    _DonationMethod.alipay => tr.donationCodeLabel,
    _DonationMethod.wechat => tr.wechatDonationCodeLabel,
  };

  /// Open the reward announcement in the app's thread page, in place of this dialog: a dialog left under the thread
  /// would keep its modal barrier (holding back notification taps) while the thread is read.
  Future<void> _openForumRewardAnnouncement() async {
    final route = SupportDevelopmentDialog.forumRewardUrl.parseUrlToRoute();
    final router = GoRouter.maybeOf(context);
    if (route == null || router == null) {
      error('can not open the forum reward announcement: no route');
      return;
    }
    Navigator.of(context).pop();
    await router.pushNamed(
      route.screenPath,
      pathParameters: route.pathParameters,
      queryParameters: route.queryParameters,
    );
  }

  /// Open a private message to the maintainer in place of this dialog (same reason as the announcement).
  Future<void> _messageMaintainer() async {
    final router = GoRouter.maybeOf(context);
    if (router == null) {
      error('can not open the chat with the maintainer: no router');
      return;
    }
    Navigator.of(context).pop();
    await router.pushNamed(
      ScreenPaths.chat,
      pathParameters: {'uid': SupportDevelopmentDialog.maintainerUid},
      extra: <String, dynamic>{'username': SupportDevelopmentDialog.maintainerUsername},
    );
  }

  /// A medal or title of the rewards, from the forum's image host; nothing is shown when it cannot be loaded.
  Widget _rewardImage(String url, {required double width, required double height, Key? key}) => SizedBox(
    key: key,
    width: width,
    height: height,
    child: CachedImage(
      url,
      width: width,
      height: height,
      fit: BoxFit.contain,
      placeholderBuilder: (_, _) => const SizedBox.shrink(),
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );

  Future<void> _copyUsername(String username) async {
    await setClipboardText(username);
    if (mounted) {
      showSnackBar(context: context, message: context.t.aboutPage.forumReward.usernameCopied);
    }
  }

  /// The rewards of the forum announcement, how to claim them and the account in use to write in the payment note.
  ///
  /// The account is the one the app acts as ([AuthenticationRepository.effectiveCurrentUser]), nothing is fetched.
  Widget _buildForumReward(BuildContext context) {
    final tr = context.t.aboutPage.forumReward;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final bodyStyle = textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant);
    final strong = TextStyle(fontWeight: FontWeight.bold, color: colorScheme.onSurface);
    final tiers = <(String, String, Widget?)>[
      (tr.tier50.amount, tr.tier50.reward, null),
      (tr.tier100.amount, tr.tier100.reward, null),
      (tr.tier200.amount, tr.tier200.reward, null),
      (
        tr.tierEvery100.amount,
        tr.tierEvery100.reward,
        Wrap(
          key: const ValueKey('forum-reward-sponsor-medals'),
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final url in SupportDevelopmentDialog.sponsorMedalUrls) _rewardImage(url, width: 34, height: 55),
          ],
        ),
      ),
      (
        tr.tierAllMedals.amount,
        tr.tierAllMedals.reward,
        _rewardImage(
          SupportDevelopmentDialog.sponsorTitleUrl,
          key: const ValueKey('forum-reward-sponsor-title'),
          width: 110,
          height: 60,
        ),
      ),
    ];
    final account = context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUser;
    final username = account?.username;
    final uid = account?.uid;

    final Widget accountRow;
    if (username != null && username.isNotEmpty) {
      accountRow = AppInsetBlock(
        key: const ValueKey('forum-reward-account'),
        padding: edgeInsetsL12T4R4B4,
        child: Row(
          children: [
            Icon(Icons.person_outline, size: 20, color: colorScheme.primary),
            sizedBoxW8H8,
            Expanded(
              child: Text(
                uid == null ? tr.accountNoUid(username: username) : tr.account(username: username, uid: uid),
                style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy_outlined),
              tooltip: tr.copyUsername,
              onPressed: () async => _copyUsername(username),
            ),
          ],
        ),
      );
    } else {
      accountRow = AppNoticeBanner(key: const ValueKey('forum-reward-guest'), message: tr.notLoggedIn);
    }

    return AppInsetBlock(
      outlined: true,
      color: colorScheme.primaryContainer.withValues(alpha: 0.3),
      padding: edgeInsetsL12T4R12B12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSectionHeader(tr.title, icon: Icons.redeem_outlined),
          Text(tr.description, style: bodyStyle),
          const SizedBox(height: 4),
          for (final (amount, reward, image) in tiers) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Icon(Icons.circle, size: 6, color: colorScheme.primary),
                  ),
                  sizedBoxW8H8,
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: amount, style: strong),
                          TextSpan(text: tr.separator),
                          TextSpan(text: reward),
                        ],
                      ),
                      style: bodyStyle,
                    ),
                  ),
                ],
              ),
            ),
            if (image != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 14, top: 6),
                child: Align(alignment: AlignmentDirectional.centerStart, child: image),
              ),
          ],
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: tr.claimTitle, style: strong),
                TextSpan(text: tr.separator),
                TextSpan(text: tr.claim),
              ],
            ),
            style: bodyStyle,
          ),
          sizedBoxW8H8,
          accountRow,
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _messageMaintainer,
            icon: const Icon(Icons.email_outlined),
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(tr.messageMe, maxLines: 1)),
          ),
          sizedBoxW8H8,
          OutlinedButton.icon(
            onPressed: _openForumRewardAnnouncement,
            icon: const Icon(Icons.campaign_outlined),
            label: FittedBox(fit: BoxFit.scaleDown, child: Text(tr.viewAnnouncement, maxLines: 1)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.aboutPage;
    final colorScheme = Theme.of(context).colorScheme;
    final mutedStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant);
    // The voluntary nature first, then the feature request block, then the forum rewards with how to claim them in
    // the payment note, right before the donation code on a white ground so it stays scannable in the dark theme.
    return AlertDialog(
      // One line: the longer name wrapped to two lines on a narrow phone (feedback on 1.29.1).
      title: AppDialogTitle(icon: Icons.volunteer_activism_outlined, title: tr.supportDevelopment, singleLine: true),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr.donationDescription, style: mutedStyle),
            const SizedBox(height: 16),
            AppInsetBlock(
              outlined: true,
              padding: edgeInsetsL12T4R12B12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSectionHeader(tr.featureRequestTitle, icon: Icons.lightbulb_outline),
                  Text(tr.featureRequestDescription, style: mutedStyle),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _openingRequest ? null : _openFeatureRequest,
                    // No spinner while the browser opens: the disabled button is the pending state.
                    icon: const Icon(Icons.open_in_new),
                    label: FittedBox(fit: BoxFit.scaleDown, child: Text(tr.featureRequestAction, maxLines: 1)),
                  ),
                  if (_requestOpenFailed) ...[
                    const SizedBox(height: 8),
                    AppNoticeBanner(message: tr.featureRequestOpenFailed, tone: AppNoticeTone.error),
                    const SizedBox(height: 4),
                    SelectableText(
                      _featureRequestUri.toString(),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.primary),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildForumReward(context),
            const SizedBox(height: 16),
            AppSectionHeader(tr.donationTitle, icon: Icons.qr_code_2_outlined),
            SegmentedButton<_DonationMethod>(
              key: const ValueKey('donation-method'),
              segments: [
                ButtonSegment(value: _DonationMethod.alipay, label: Text(tr.donationMethodAlipay)),
                ButtonSegment(value: _DonationMethod.wechat, label: Text(tr.donationMethodWechat)),
              ],
              selected: {_method},
              showSelectedIcon: false,
              onSelectionChanged: _saving
                  ? null
                  : (v) => setState(() {
                      _method = v.single;
                      _appNotice = null;
                    }),
            ),
            const SizedBox(height: 12),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(appInnerRadius),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Tooltip(
                      message: tr.enlargeDonationCode,
                      child: InkWell(
                        onTap: _enlarge,
                        borderRadius: BorderRadius.circular(8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.asset(
                            _method.imagePath,
                            key: ValueKey('donation-code-${_method.name}'),
                            semanticLabel: _labelOf(tr, _method),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (SupportDevelopmentDialog.showAppButtons()) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                key: ValueKey('donation-open-${_method.name}'),
                onPressed: _opening
                    ? null
                    : switch (_method) {
                        _DonationMethod.alipay => _openInAlipay,
                        _DonationMethod.wechat => _saveAndOpenWechat,
                      },
                icon: const Icon(Icons.open_in_new),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(switch (_method) {
                    _DonationMethod.alipay => tr.openInAlipay,
                    _DonationMethod.wechat => tr.saveAndOpenWechat,
                  }, maxLines: 1),
                ),
              ),
              if (_appNotice case (final message, final tone)) ...[
                const SizedBox(height: 8),
                AppNoticeBanner(key: const ValueKey('donation-open-notice'), message: message, tone: tone),
              ],
            ],
            const SizedBox(height: 12),
            Text(switch (_method) {
              _DonationMethod.alipay => tr.donationInstructions,
              _DonationMethod.wechat => tr.wechatDonationInstructions,
            }, style: mutedStyle),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _saving ? null : _saveImage,
          icon: const Icon(Icons.save_alt),
          label: Text(tr.saveDonationCode),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.close)),
      ],
    );
  }
}
