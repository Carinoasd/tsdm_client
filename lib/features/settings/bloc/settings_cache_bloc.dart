import 'package:dart_mappable/dart_mappable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/features/settings/models/models.dart';
import 'package:tsdm_client/features/settings/repositories/settings_cache_repository.dart';
import 'package:tsdm_client/utils/logger.dart';

part 'settings_cache_bloc.mapper.dart';

part 'settings_cache_event.dart';

part 'settings_cache_state.dart';

/// Bloc of using cached cubit.
class SettingsCacheBloc extends Bloc<SettingsCacheEvent, SettingsCacheState> {
  /// Constructor.
  SettingsCacheBloc({required SettingsCacheRepository cacheRepository})
    : _cacheRepository = cacheRepository,
      super(const SettingsCacheState()) {
    on<SettingsCacheCalculateRequested>(_onCacheCalculateRequested);
    on<SettingsCacheClearCacheRequested>(_onCacheClearCacheRequested);
    on<SettingsCacheUpdateClearInfoRequested>(_onSettingsCacheUpdateClearInfoRequested);
  }

  final SettingsCacheRepository _cacheRepository;

  Future<void> _onCacheCalculateRequested(
    SettingsCacheCalculateRequested event,
    Emitter<SettingsCacheState> emit,
  ) async {
    emit(state.copyWith(status: SettingsCacheStatus.calculating));
    try {
      final storageInfo = await _cacheRepository.calculateCache();
      emit(state.copyWith(status: SettingsCacheStatus.loaded, storageInfo: storageInfo));
    } on Object catch (e, st) {
      // Without it the panel kept spinning for ever. A file error names its path: logged without it.
      warnWithoutQuote('could not calculate the cache size', e, st);
      emit(state.copyWith(status: SettingsCacheStatus.failed));
    }
  }

  Future<void> _onCacheClearCacheRequested(
    SettingsCacheClearCacheRequested event,
    Emitter<SettingsCacheState> emit,
  ) async {
    emit(state.copyWith(status: SettingsCacheStatus.clearing));
    try {
      await _cacheRepository.clearCache(event.clearInfo);
    } on Object catch (e, st) {
      // A file locked by another program, a full disk…: part of the cache may be gone, so the sizes are calculated
      // again for the panel, which stays open to tell it and to let the user try again.
      warnWithoutQuote('could not clear the cache', e, st);
      CacheStorageInfo? storageInfo;
      try {
        storageInfo = await _cacheRepository.calculateCache();
      } on Object catch (e, st) {
        warnWithoutQuote('could not calculate the cache size after a failed clear', e, st);
      }
      emit(state.copyWith(status: SettingsCacheStatus.failed, storageInfo: storageInfo ?? state.storageInfo));
      return;
    }
    emit(state.copyWith(status: SettingsCacheStatus.calculating));
    try {
      final storageInfo = await _cacheRepository.calculateCache();
      emit(state.copyWith(status: SettingsCacheStatus.cleared, storageInfo: storageInfo));
    } on Object catch (e, st) {
      // Cleared all the same: the success is told, the sizes shown are the old ones, the panel closes right after.
      warnWithoutQuote('could not calculate the cache size after clearing', e, st);
      emit(state.copyWith(status: SettingsCacheStatus.cleared));
    }
  }

  Future<void> _onSettingsCacheUpdateClearInfoRequested(
    SettingsCacheUpdateClearInfoRequested event,
    Emitter<SettingsCacheState> emit,
  ) async {
    emit(state.copyWith(clearInfo: event.clearInfo));
  }
}
