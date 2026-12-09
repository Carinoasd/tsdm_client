import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// Storage key of the release the user chose to skip in the dialog of an available update: its version code.
///
/// The code is the release's own, as `version.json` gives it ([LatestVersionInfo.versionCode]), never the one of an
/// installed build: on Android that one has a digit for the ABI of its APK appended. A value of this device, left
/// out of every export (`BackupRepository.deviceSettings`): a device restoring a backup was not asked about that
/// release.
const skippedUpdateStorageKey = 'updateSkippedVersionCode';

/// The storage of the app, missing only in tests that do not register it.
StorageProvider? get _storage => getIt.isRegistered<StorageProvider>() ? getIt.get<StorageProvider>() : null;

/// Whether the user skipped [info], or a release after it: only a release newer than the skipped one is announced
/// again.
///
/// False while nothing is kept, and when the storage cannot be read: the version is announced rather than lost.
Future<bool> isUpdateSkipped(LatestVersionInfo info) async {
  try {
    final skipped = await _storage?.getInt(skippedUpdateStorageKey);
    return skipped != null && info.versionCode <= skipped;
  } on Object catch (e, st) {
    talker.handle(e, st, 'failed to read the skipped update');
    return false;
  }
}

/// Keep [info] as the release not to announce again.
///
/// A failed write is logged, not thrown: the next check announces the version again.
Future<void> skipUpdate(LatestVersionInfo info) async {
  try {
    await _storage?.saveInt(skippedUpdateStorageKey, info.versionCode);
  } on Object catch (e, st) {
    talker.handle(e, st, 'failed to keep the skipped update');
  }
}
