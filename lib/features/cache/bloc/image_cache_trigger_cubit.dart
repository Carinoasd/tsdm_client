import 'package:bloc/bloc.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:tsdm_client/features/cache/repository/image_cache_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';

part 'image_cache_trigger_cubit.mapper.dart';
part 'image_cache_trigger_state.dart';

/// Global cubit as a trigger to enable widgets triggering image reload.
///
/// Just a wrapper outside the internal repository.
class ImageCacheTriggerCubit extends Cubit<ImageCacheTriggerState> with DropEmitAfterClose {
  /// Constructor.
  ImageCacheTriggerCubit(this._imageCacheRepository) : super(ImageCacheTriggerState());

  final ImageCacheRepository _imageCacheRepository;

  /// Trigger reloading process for given image [url].
  Future<void> updateImageCache(String url, {bool force = false}) async {
    await _imageCacheRepository.updateImageCache(url, force: force);
  }
}
