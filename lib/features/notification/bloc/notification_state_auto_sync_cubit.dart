import 'package:bloc/bloc.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';

/// Cubit carrying latest result of auto sync notice action.
///
/// The state here is used for pushing a local notification.
final class NotificationStateAutoSyncCubit extends Cubit<NotificationAutoSyncInfo?> with DropEmitAfterClose {
  /// Constructor.
  NotificationStateAutoSyncCubit(NotificationInfoRepository infoRepository)
    : _infoRepository = infoRepository,
      super(null) {
    _infoRepository.autoSyncStatus.listen(emit);
  }

  final NotificationInfoRepository _infoRepository;
}
