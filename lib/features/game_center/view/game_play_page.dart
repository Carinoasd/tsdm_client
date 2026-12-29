import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:tsdm_client/features/in_app_browser/utils/forum_cookies.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_toast.dart';

enum _GamePlayMenuAction { reload, leaderboard, shareLink, copyLink, openExternal }

/// Clean embedded WebView container for playing a game center game inside the app.
///
/// Synchronizes the signed-in account's forum cookies, hides Discuz chrome via injected CSS/JS, enables game-friendly
/// audio and fullscreen settings, supports landscape toggle on mobile, and guards against accidental back exits.
class GamePlayPage extends StatefulWidget {
  /// Constructor.
  const GamePlayPage({
    required this.gameKey,
    this.gameTitle,
    this.mode,
    this.ghostId,
    this.roomCode,
    super.key,
  });

  /// Game identifier (`snake`, `tetris`, `gomoku`, ...).
  final String gameKey;

  /// Optional display title for the top bar.
  final String? gameTitle;

  /// Optional play mode (`daily`).
  final String? mode;

  /// Optional ghost record id to challenge.
  final String? ghostId;

  /// Optional multiplayer room code.
  final String? roomCode;

  @override
  State<GamePlayPage> createState() => _GamePlayPageState();
}

class _GamePlayPageState extends State<GamePlayPage> {
  InAppWebViewController? _controller;
  late Uri _currentUrl = Uri.parse(
    gameCenterPlayUrl(
      game: widget.gameKey,
      mode: widget.mode,
      ghost: widget.ghostId,
      room: widget.roomCode,
    ),
  );
  int _progress = 0;
  bool _immersive = false;
  bool _landscape = false;
  bool? _webViewAvailable;
  bool _confirmingExit = false;

  /// The game page has not loaded yet: its redirects stay in the player.
  bool _initialPending = true;

  late final String _cleanScript = buildGameCenterCleanScript();

  @override
  void initState() {
    super.initState();
    unawaited(_checkAvailability());
  }

  @override
  void dispose() {
    if (_immersive) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    if (_landscape && (isAndroid || isIOS)) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  Future<void> _checkAvailability() async {
    final available = await inAppBrowserAvailable();
    if (!mounted) {
      return;
    }
    setState(() => _webViewAvailable = available);
  }

  Future<void> _prepareCookies() async {
    final manager = CookieManager.instance();
    try {
      for (final host in forumHosts) {
        for (final domain in forumCookieDomains) {
          await manager.deleteCookies(url: WebUri('https://$host/'), domain: domain);
        }
      }
      final provider = getIt.get<CookieProvider>();
      if (provider.userLoginInfo.uid == null) {
        return;
      }
      for (final c in await forumWebViewCookies(provider)) {
        await manager.setCookie(
          url: WebUri.uri(c.url),
          name: c.name,
          value: c.value,
          domain: c.domain,
          path: c.path,
          isSecure: c.secure,
          isHttpOnly: c.httpOnly,
        );
      }
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to prepare forum cookies for game center player');
    }
  }

  Future<void> _onWebViewCreated(InAppWebViewController controller) async {
    _controller = controller;
    await _prepareCookies();
    if (!mounted) {
      return;
    }
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(_currentUrl)));
  }

  Future<NavigationActionPolicy> _onNavigation(InAppWebViewController controller, NavigationAction action) async {
    final rawUrl = action.request.url;
    if (rawUrl == null) {
      return NavigationActionPolicy.ALLOW;
    }
    final uri = Uri.tryParse('$rawUrl');
    if (uri == null) {
      return NavigationActionPolicy.CANCEL;
    }
    if (!action.isForMainFrame) {
      return NavigationActionPolicy.ALLOW;
    }

    // Intercept login links inside the game page -> open native login and reload with fresh cookies on return.
    if (uri.path.endsWith('member.php') && uri.queryParameters['action'] == 'login') {
      if (mounted) {
        unawaited(
          context.pushNamed(ScreenPaths.login).then((_) async {
            if (!mounted) {
              return;
            }
            await _prepareCookies();
            await _controller?.reload();
          }),
        );
      }
      return NavigationActionPolicy.CANCEL;
    }

    // Stay in the embedded player for gamecenter play links.
    if (isGameCenterUri(uri)) {
      final mod = uri.queryParameters['mod'];
      if (mod == 'play') {
        if (mounted) {
          setState(() => _currentUrl = uri);
        }
        return NavigationActionPolicy.ALLOW;
      }
      if (mod == 'rank') {
        final game = uri.queryParameters['game'];
        String? nonEmpty(String? v) => (v != null && v.isNotEmpty) ? v : null;
        if (game != null && isValidGameKey(game) && mounted) {
          unawaited(
            context.pushNamed(
              ScreenPaths.gameCenterRank,
              queryParameters: {
                'game': game,
                'period': ?nonEmpty(uri.queryParameters['period']),
                'pkey': ?nonEmpty(uri.queryParameters['pkey']),
              },
            ),
          );
        }
        return NavigationActionPolicy.CANCEL;
      }
      // Lobby link (`plugin.php?id=gamecenter`): pop back to native lobby.
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      return NavigationActionPolicy.CANCEL;
    }

    switch (gamePlayNavigationOf(uri, initial: _initialPending)) {
      case GamePlayNavigation.stay:
        return NavigationActionPolicy.ALLOW;
      case GamePlayNavigation.openInApp:
        if (mounted) {
          unawaited(context.dispatchAsUrl('$uri'));
        }
      case GamePlayNavigation.openExternal:
        // Only when the user followed the link: a game must not open the browser on its own.
        final byUser = userStartedNavigation(
          hasGesture: action.hasGesture,
          linkActivated: action.navigationType == NavigationType.LINK_ACTIVATED,
        );
        if (byUser) {
          unawaited(_openExternal(uri));
        }
      case GamePlayNavigation.block:
        break;
    }
    return NavigationActionPolicy.CANCEL;
  }

  Future<void> _setImmersive(bool value) async {
    if (_immersive == value) {
      return;
    }
    setState(() => _immersive = value);
    await SystemChrome.setEnabledSystemUIMode(
      value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  Future<void> _toggleLandscape() async {
    if (!isAndroid && !isIOS) {
      return;
    }
    final next = !_landscape;
    setState(() => _landscape = next);
    await SystemChrome.setPreferredOrientations(
      next ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const [],
    );
  }

  Future<void> _openExternal(Uri uri) async {
    final launched = await openInExternalBrowser(uri);
    if (!launched && mounted) {
      showSnackBar(context: context, message: context.t.openInAppPage.browserLaunchFailed, clearPrevious: true);
    }
  }

  Future<void> _handleBackPressed() async {
    if (_immersive) {
      await _setImmersive(false);
      return;
    }
    if (_webViewAvailable != true) {
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    if (_confirmingExit) {
      return;
    }
    _confirmingExit = true;
    final tr = context.t.gameCenter;
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.exitConfirmTitle),
        content: Text(tr.exitConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr.stay)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr.exit)),
        ],
      ),
    );
    _confirmingExit = false;
    if ((shouldExit ?? false) && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.gameCenter;
    final title = (widget.gameTitle?.isNotEmpty ?? false) ? widget.gameTitle! : widget.gameKey;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleBackPressed());
        }
      },
      child: Scaffold(
        appBar: _immersive
            ? null
            : AppBar(
                leading: BackButton(onPressed: () => unawaited(_handleBackPressed())),
                title: Text(title),
                actions: [
                  if (isAndroid || isIOS)
                    IconButton(
                      icon: Icon(_landscape ? Symbols.stay_current_portrait_rounded : Symbols.screen_rotation_rounded),
                      tooltip: _landscape ? tr.portraitMode : tr.landscapeMode,
                      onPressed: () => unawaited(_toggleLandscape()),
                    ),
                  IconButton(
                    icon: const Icon(Symbols.fullscreen_rounded),
                    tooltip: tr.fullscreen,
                    onPressed: () => unawaited(_setImmersive(true)),
                  ),
                  PopupMenuButton<_GamePlayMenuAction>(
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _GamePlayMenuAction.reload,
                        child: ListTile(leading: const Icon(Symbols.refresh_rounded), title: Text(tr.reload)),
                      ),
                      PopupMenuItem(
                        value: _GamePlayMenuAction.leaderboard,
                        child: ListTile(leading: const Icon(Symbols.leaderboard_rounded), title: Text(tr.leaderboard)),
                      ),
                      PopupMenuItem(
                        value: _GamePlayMenuAction.shareLink,
                        child: ListTile(leading: const Icon(Symbols.share_rounded), title: Text(tr.shareLink)),
                      ),
                      PopupMenuItem(
                        value: _GamePlayMenuAction.copyLink,
                        child: ListTile(leading: const Icon(Symbols.link_rounded), title: Text(tr.copyLink)),
                      ),
                      PopupMenuItem(
                        value: _GamePlayMenuAction.openExternal,
                        child: ListTile(
                          leading: const Icon(Symbols.open_in_browser_rounded),
                          title: Text(tr.openExternal),
                        ),
                      ),
                    ],
                    onSelected: (action) async => switch (action) {
                      _GamePlayMenuAction.reload => _controller?.reload(),
                      _GamePlayMenuAction.leaderboard => context.pushNamed(
                        ScreenPaths.gameCenterRank,
                        queryParameters: {'game': widget.gameKey, 'title': title},
                      ),
                      _GamePlayMenuAction.shareLink => SharePlus.instance.share(
                        ShareParams(text: '$_currentUrl', subject: title),
                      ),
                      _GamePlayMenuAction.copyLink => copyToClipboard(context, '$_currentUrl'),
                      _GamePlayMenuAction.openExternal => _openExternal(_currentUrl),
                    },
                  ),
                ],
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: _progress < 100
                      ? LinearProgressIndicator(value: _progress == 0 ? null : _progress / 100, minHeight: 2)
                      : const SizedBox(height: 2),
                ),
              ),
        body: SafeArea(
          top: _immersive,
          child: _buildBody(context),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final tr = context.t.gameCenter;
    if (_webViewAvailable == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_webViewAvailable == false) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.sports_esports_rounded, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 12),
              Text(tr.unsupportedWebView, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => unawaited(_openExternal(_currentUrl)),
                icon: const Icon(Symbols.open_in_browser_rounded),
                label: Text(tr.openExternal),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        InAppWebView(
          initialSettings: InAppWebViewSettings(
            useShouldOverrideUrlLoading: true,
            mediaPlaybackRequiresUserGesture: false,
            allowsInlineMediaPlayback: true,
            supportZoom: false,
          ),
          initialUserScripts: UnmodifiableListView<UserScript>([
            UserScript(
              source: _cleanScript,
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
            ),
          ]),
          onWebViewCreated: _onWebViewCreated,
          shouldOverrideUrlLoading: _onNavigation,
          onProgressChanged: (_, progress) {
            if (mounted) {
              setState(() => _progress = progress);
            }
          },
          onLoadStop: (controller, url) async {
            _initialPending = false;
            if (url != null && mounted) {
              setState(() => _currentUrl = url.uriValue);
            }
            await controller.evaluateJavascript(source: _cleanScript);
          },
          onReceivedError: (_, request, _) {
            if (request.isForMainFrame ?? false) {
              _initialPending = false;
            }
          },
          onEnterFullscreen: (_) => unawaited(_setImmersive(true)),
          onExitFullscreen: (_) => unawaited(_setImmersive(false)),
        ),
        if (_immersive)
          Positioned(
            top: 8,
            right: 8,
            child: Material(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(20),
              child: IconButton(
                icon: const Icon(Symbols.fullscreen_exit_rounded, color: Colors.white, size: 20),
                tooltip: tr.exitFullscreen,
                onPressed: () => unawaited(_setImmersive(false)),
              ),
            ),
          ),
      ],
    );
  }
}
