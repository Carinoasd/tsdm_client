import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tsdm_client/features/share_receive/models/shared_content.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Receives what other apps share to this one from the Android side (`MainActivityImpl`, `ShareIntents.kt`).
///
/// A share the app was launched with is asked for once ([start]: `getInitialShare`); a share arriving while the app
/// runs is pushed (`onShare`). Each one goes to [onShare], one at a time in the order they arrived.
final class ShareReceiver with LoggerMixin {
  /// Constructor; [channel] replaces the platform channel and [initialTimeout] the wait of [defaultInitialTimeout] in
  /// tests.
  ShareReceiver({
    required this.onShare,
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting Duration initialTimeout = defaultInitialTimeout,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _initialTimeout = initialTimeout;

  /// The channel the Android side serves.
  static const channelName = 'kzs.th000.tsdm_client/shareReceive';

  /// How long the shares pushed while the launch share is asked for wait for its answer.
  ///
  /// The Android side copies the shared images (up to 9 of 50 MB) before it answers, and an answer may never come
  /// (an activity that went while copying, before it answered): without a limit every later share of the process
  /// would wait behind it. An answer that comes later is still handled, after the shares that stopped waiting.
  static const defaultInitialTimeout = Duration(seconds: 30);

  /// Called with every share received.
  final Future<void> Function(SharedContent content) onShare;

  final MethodChannel _channel;

  final Duration _initialTimeout;

  /// The share being handled, so the next waits for it (two shares in a row open their pages in order).
  Future<void> _handling = Future<void>.value();

  /// Take the share the app was launched with, if any, and listen for shares arriving while the app runs; one pushed
  /// while the launch share is still being asked for waits for it ([defaultInitialTimeout] at most).
  Future<void> start() async {
    _handling = _initial();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShare') {
        _take(call.arguments);
      }
      return null;
    });
    await _handling;
  }

  Future<void> _initial() async {
    final asked = _channel.invokeMethod<Object?>('getInitialShare');
    try {
      final content = SharedContent.fromChannel(await asked.timeout(_initialTimeout));
      if (content != null) {
        await _share(content);
      }
    } on TimeoutException {
      warning('launch share not answered in time, later shares no longer wait for it');
      // Its answer may still come: handled then, after the shares that stopped waiting.
      unawaited(asked.then(_take, onError: _failed));
    } on MissingPluginException {
      // Not served here (a build without the Android side).
    } on PlatformException catch (e, st) {
      handleRaw(e, st);
    }
  }

  /// The answer to the launch share that came after [_initialTimeout] failed.
  void _failed(Object e, StackTrace st) {
    if (e is! MissingPluginException) {
      handleRaw(e, st);
    }
  }

  void _take(Object? arguments) {
    final content = SharedContent.fromChannel(arguments);
    if (content == null) {
      return;
    }
    _handling = _handling.then((_) => _share(content));
  }

  Future<void> _share(SharedContent content) async {
    info('share received: text ${content.text != null}, images ${content.imagePaths.length}');
    try {
      await onShare(content);
    } on Object catch (e, st) {
      handleRaw(e, st);
    }
  }

  /// Stop listening.
  void dispose() => _channel.setMethodCallHandler(null);
}
