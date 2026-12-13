import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// [error] as a log line about a file or a record of this device that could not be read or written tells it, without
/// what it quotes: a [FormatException] quotes the text that did not parse (drafts and the members they are for,
/// bookmarks, downloads), a [FileSystemException] the path of its file (named after an account, under the home
/// directory of the user of the device) and, when a file could not be renamed or copied, in its message the path it was
/// to have. What went wrong stays: its message, where in the text, the error of the system.
///
/// A [PlatformException] (the system refusing to open or share a file) keeps its code alone: its message and details
/// may name the file. A [ProcessException] (a program of the system that did not start, the one showing a file in its
/// folder) keeps its message and the name of the program, not the arguments it was given: the file. Any other error is
/// named by its type: what read a document or opened a file may quote it.
String errorWithoutQuote(Object error) => switch (error) {
  FormatException(:final message, :final offset) => 'FormatException: $message${offset == null ? '' : ' (at $offset)'}',
  FileSystemException(:final message, :final path, :final osError) =>
    'FileSystemException: ${_withoutPaths(message, path)}${osError == null ? '' : ' ($osError)'}',
  PlatformException(:final code) => 'PlatformException($code)',
  ProcessException(:final executable, :final message, :final errorCode) =>
    'ProcessException: $message (${executable.split(RegExp(r'[/\\]')).last}, error $errorCode)',
  _ => '${error.runtimeType}',
};

/// What a message of dart:io quotes, from its first quote to its last (`Cannot rename file to '<path>'`): a path may
/// hold a quote itself, in the name of the user of the device or of a folder it is under.
final _quoted = RegExp("'.*'", dotAll: true);

/// A separator of the parts of a path, on any platform.
final _pathSeparator = RegExp(r'[/\\]');

/// [message] without the paths it quotes, nor [path] wherever it stands; what else it quotes stays (`Failed to decode
/// data using encoding 'utf-8'`).
///
/// [path] goes first: a quote in it would start a quoted span ([_quoted]) that takes part of it, the rest of it left.
String _withoutPaths(String message, String? path) {
  final named = path == null || path.isEmpty ? message : message.replaceAll(path, '…');
  return named.replaceAllMapped(_quoted, (match) => _pathSeparator.hasMatch(match[0]!) ? "'…'" : match[0]!);
}

/// Get the directory which stores log files.
Future<Directory> getLogDir() async =>
    Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}log');
