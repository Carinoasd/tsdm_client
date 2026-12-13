import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/instance.dart';

/// Logger mixin.
///
/// Provides logger functions.
mixin LoggerMixin {
  /// 近在Debug下打印
  void onlyDebug(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    if (!kDebugMode) {
      return;
    }
    debug(message, exception, stackTrace);
  }

  /// Debug级
  void debug(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    talker.debug('$runtimeType: $message', exception, stackTrace);
  }

  /// Info级
  void info(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    talker.info('$runtimeType: $message', exception, stackTrace);
  }

  /// Warning级
  void warning(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    talker.warning('$runtimeType: $message', exception, stackTrace);
  }

  /// Error级
  void error(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    talker.error('$runtimeType: $message', exception, stackTrace);
  }

  /// Reached some unreachable code.
  void unreachable(dynamic message, [Object? exception, StackTrace? stackTrace]) {
    talker.error('$runtimeType: reached some unreachable branch $message', exception, stackTrace);
  }

  /// Exception
  void handle(AppException exception) {
    talker.handle(exception, exception.stackTrace, '$runtimeType: handle error: ');
  }

  /// Raw [exception] and [stackTrace].
  void handleRaw(Object exception, StackTrace? stackTrace) {
    talker.handle(exception, stackTrace, '$runtimeType: handle raw error: ');
  }

  /// Handle [exception] then run [callback].
  void handleThen(AppException exception, VoidCallback callback) {
    handle(exception);
    callback();
  }
}

/// [error] as a log line about a file or a record of this device that could not be read tells it, without what it
/// quotes: a [FormatException] quotes the text that did not parse (drafts and the members they are for, bookmarks,
/// downloads), a [FileSystemException] the path of its file (named after an account). What went wrong stays: its
/// message, where in the text, the error of the system.
String errorWithoutQuote(Object error) => switch (error) {
  FormatException(:final message, :final offset) => 'FormatException: $message${offset == null ? '' : ' (at $offset)'}',
  FileSystemException(:final message, :final osError) =>
    'FileSystemException: $message${osError == null ? '' : ' ($osError)'}',
  _ => '${error.runtimeType}',
};

/// Get the directory which stores log files.
Future<Directory> getLogDir() async =>
    Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}log');
