/// The id of the notification of the auto sync about one account, apart from `show.dart`: the storage layer, which
/// `show.dart` imports, removes the record kept under that id together with the account.
library;

/// Id of the notification of account [uid] while the auto sync announces every logged-in account
/// (`SettingsKeys.backgroundSyncAllAccounts`): one notification per account, a newer result replacing only that
/// account's. Never `localNoticeId`, nor the persistent notification of the service (`backgroundSyncNotificationId`).
int localNoticeIdOf(int uid) => localNoticeAccountIdBase | (uid & localNoticeAccountIdMask);

/// The bits every id of [localNoticeIdOf] has, and no other notification of the app.
const localNoticeAccountIdBase = 0x10000000;

/// The bits of an id that come from the account: the ones of [localNoticeIdOf], and of the summaries of the groups of
/// the accounts (`localNoticeGroupSummaryIdOf`).
const localNoticeAccountIdMask = 0x0FFFFFFF;
