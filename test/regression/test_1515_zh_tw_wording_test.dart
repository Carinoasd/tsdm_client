/// zh-TW is written in Traditional Chinese the way Taiwan writes it: no text holds a character only Simplified Chinese
/// writes, the texts that were copied from zh-CN and left half converted read right, and no text keeps a mainland word
/// that Taiwan says another way.
///
/// The characters checked are the ones of `zh-CN.i18n.json` that Taiwan writes another way (为 for 為, 关 for 關): a
/// zh-TW text copied from zh-CN and not fully converted is where such a character comes from. The ones Taiwan also
/// writes as they are (台, 只, 布, 表, 游, 准, 里) are not in the list; a zh-TW text that does need another one takes
/// it out of the list, with the word it is in.
///
/// The words checked are mainland words written in Traditional characters (用戶 for 使用者, 保存 for 儲存, 屏蔽 for
/// 封鎖). A word Taiwan also uses in another sense is allowed only in the texts listed with it (保存 where something is
/// kept on this device, 發送 where medals are given out); the forum's own compound terms stay out of the pattern (用戶組,
/// as the forum's pages name user groups; 行動數據 is Taiwan's word for mobile data); the settings search keywords may
/// hold any of them, being synonyms members may type. Conversion errors that read as words (分割區 for 分區, 存取TA
/// for 訪問TA) are in the list too, as narrow as the error, so that the right word around them (分割主題) stays free.
///
/// One thing has one word: the forum's 称号 is 稱號 everywhere and 頭銜 is left to the custom rank; a moderator's
/// banpost is 遮蔽 while 封鎖 is the member's own blocking; a login is a 帳號 while a bank keeps its 帳戶.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The characters of `zh-CN.i18n.json` (2026-12-13) that Traditional Chinese writes another way.
const _simplifiedOnly =
    '与专业丝丢两个为丽举么义乐习书买于云亲仅从仓们价优会传伤体余侧储儿兑关兴内册写冲决况冻减几凭击划则刚创删别办务动励势勋区'
    '华单卖占厅历压参双发变叠号后吗启员响围图圆场坏块坛声处备复够头夹奋奖学宝实宠审宽对导将尔尝层属币师帐带帮并广库应开异弃张'
    '弹强当录彻径态总恋悬惊惩惫愤愿懒戏战户执扩扫扰抢护报拥拦择损换据数斗断无旧时昵显暂机权条来构柜标栏样档梦检楼槛欢气汇汉没'
    '浅测浏滚满濒灵点热爱爷状独环现电画畅疗盖盘码确离种积称税稳笔筛签简类红级纪纯纳线组细织终绍经结给络绝统继绪续维缓编缩网联'
    '胜脑脱腾节范荐药获营虚衔装见观规视览计订认让议记许论设访证评识诉诊词试话询该详语误说请读谁调谈贝负财败账货质购贴贷费资赏'
    '赞赠跃踪转轮软载较辑输辩边达过运还这进违连适选遗邮郁采钉钟钮银链销锁错锦键长门闪闭问间闷阅阶际险随隐难静页顶项顺须颁预领'
    '频题颜额风饥饰饿馆馈驳驶驻驾验';

/// Every text of [node] by its dotted key; the forms of a text with forms (`key(plural)`) are texts of their own.
Iterable<(String, String)> _texts(Object? node, [String key = '']) sync* {
  switch (node) {
    case final Map<String, Object?> map:
      for (final MapEntry(key: name, :value) in map.entries) {
        yield* _texts(value, key.isEmpty ? name : '$key.$name');
      }
    case final List<Object?> list:
      for (final (i, value) in list.indexed) {
        yield* _texts(value, '$key.$i');
      }
    case final String text:
      yield (key, text);
  }
}

Map<String, String> _load(String locale) => {
  for (final (key, text) in _texts(jsonDecode(File('lib/i18n/$locale.i18n.json').readAsStringSync()))) key: text,
};

/// The characters of [text] that are in [_simplifiedOnly].
String _simplifiedIn(String text) => text.runes.map(String.fromCharCode).where(_simplifiedOnly.contains).toSet().join();

/// The prefix of the settings search keywords: synonyms members may type, mainland words included on purpose.
const _searchKeywords = 'settingsPage.search.keywords(map).';

/// Mainland words written in Traditional characters, each with the texts allowed to keep it; the Taiwan word follows
/// in the comment.
final _mainlandWords = <(Pattern, Set<String>)>[
  // 使用者 (用戶名: 使用者名稱); 用戶組 is the forum's name for user groups, as its pages show it.
  (RegExp('用戶(?!組)'), const {}),
  // 使用者群組: 用戶組 half converted.
  ('使用者組', const {}),
  // 封鎖 for members and the forum's notice rules, 過濾 for keywords and forums.
  ('屏蔽', const {}),
  // 儲存 where something is saved; 保存 stays where something is kept on this device for a while.
  (
    '保存',
    const {
      'settingsPage.storageSection.offlineThreads.title',
      'settingsPage.storageSection.offlineThreads.detail',
      'settingsPage.storageSection.offlineThreads.limit.title',
      'settingsPage.storageSection.offlineThreads.limit.detail',
      'threadPage.offlineBanner',
      'offlineBatch.savedCount',
      'offlineBatch.overLimitCount',
      'offlineBatch.removeMessage',
      'noticePage.syncAllPage.detail',
      'noticePage.syncAllPage.empty',
      'manageAccountPage.switchAccount.dialog.deleteAccount.confirm',
      'manageAccountPage.logoutDetail',
      'manageAccountPage.removeFromDevice.detail',
      'manageAccountPage.selection.confirm',
      'threadVisitHistoryPage.emptyHint',
      'localDraft.details',
      'localDraft.empty',
      'autoCheckinPage.detail',
      // What an export format keeps.
      'postEditPage.portation.typesTip',
    },
  ),
  ('字體', const {}), // 字型
  ('打開', const {}), // 開啟
  ('點擊', const {}), // 點選, 點一下
  ('相冊', const {}), // 相簿
  ('發佈', const {}), // 發布
  // Bars of the interface: 頂端列, 狀態列, 標題列, 工具列, 選單列, 網址列 (a sidebar is a column: 側邊欄).
  ('頂欄', const {}),
  ('狀態欄', const {}),
  ('標題欄', const {}),
  ('工具欄', const {}),
  ('選單欄', const {}),
  ('地址欄', const {}),
  ('批量', const {}), // 批次
  ('刷新', const {}), // 重新整理; 更新率 for a display
  ('在線', const {}), // 線上
  ('高級', const {}), // 進階
  ('調試', const {}), // 偵錯
  ('添加', const {}), // 新增
  ('設置', const {}), // 設定
  ('窗口', const {}), // 視窗
  ('運行', const {}), // 執行
  ('圖標', const {}), // 圖示
  ('拷貝', const {}), // 複製
  ('查找', const {}), // 搜尋
  ('鏈接', const {}), // 連結
  ('外鏈', const {}), // 外部連結
  ('接口', const {}), // API, 介面
  ('代碼', const {}), // 程式碼
  // 資料; 行動數據 is Taiwan's word for mobile data.
  (RegExp('(?<!行動)數據'), const {}),
  // 傳送 for messages and notifications; medals are given out (發送勳章).
  (
    '發送',
    const {
      'medalTitleTools.grantTitle',
      'medalTitleTools.grantConfirmTitle',
      'medalTitleTools.grantRecords',
      'medalTitleTools.grantRecordsAll',
      'medalTitleTools.grantRecordsEmpty',
      'medalTitleTools.grantRevokeConfirmTitle',
    },
  ),
  // 背景 for the app in the background; 後台 of the forum's admin side is listed here when a text needs it.
  ('後台', const {}),
  // 檔案 for a file; 文件 stays for the Documents folder.
  ('文件', const {'updatePage.download.installLocationError'}),
  ('信息', const {}), // 資訊, 訊息
  ('默認', const {}), // 預設
  ('視頻', const {}), // 影片
  ('軟件', const {}), // 軟體
  ('網絡', const {}), // 網路
  ('屏幕', const {}), // 螢幕
  ('菜單', const {}), // 選單
  ('托盤', const {}), // 系統匣
  ('居中', const {}), // 置中
  // 節省流量 holds the letters of 省流.
  (RegExp('(?<!節)省流'), const {}),
  ('包名', const {}), // 套件名稱
  ('打碼', const {}), // 馬賽克
  ('裁剪', const {}), // 裁切
  ('降序', const {}), // 遞減
  ('升序', const {}), // 遞增
  ('模板', const {}), // 範本
  ('私信', const {}), // 私訊
  ('公用訊息', const {}), // 公共訊息, the forum's 公共消息
  ('角標', const {}), // 小圓點
  ('跳轉', const {}), // 前往, 開啟
  ('導航至', const {}), // 前往
  ('站點', const {}), // 網站
  ('舉報', const {}), // 檢舉
  ('花銷', const {}), // 花費
  ('突出顯示', const {}), // 醒目顯示
  ('安裝包', const {}), // 安裝檔
  ('版區', const {}), // 版塊
  ('讀取權限', const {}), // 閱讀權限, the forum's term
  (RegExp('安全性?問題'), const {}), // 安全提問, as the login form asks it
  ('寶可夢', const {}), // 寵物, as the pet game's texts say
  ('關注', const {}), // 追蹤, as for followed threads
  (RegExp('tsb', caseSensitive: false), const {}), // 天使幣
  (RegExp('退出(登入|帳)'), const {}), // 登出
  // 最新建立 is "created last".
  (RegExp('(?<!最)新建'), const {}), // 建立, 新增
  (RegExp('(?<!側)邊欄'), const {}), // 側邊欄
  // The page is labelled 我的貼文, quoted or not.
  ('我的帖子', const {}),
  // Conversion errors: 訪問 as 存取, 分區 as 分割區, 註冊, 置頂 as 製定.
  ('存取TA', const {}),
  ('分割區', const {}),
  ('分割頁面', const {}),
  ('注冊', const {}),
  ('製定', const {}),
  // 帳號 for a login; a bank account is a 帳戶.
  (
    '帳戶',
    const {
      'bank.unsupported',
      'bank.loginRequired',
      'bank.remittance',
      'bank.account',
      'bank.overview',
      'bank.openAccount',
      'bank.closeAccount',
      'bank.serviceTransactionNote',
      'bank.closeWarning',
    },
  ),
  // 醒目顯示; 高亮 is the name of the forum's moderator action.
  ('高亮', const {'moderate.highlight'}),
  // 稱號 for the forum's titles (称号); 頭銜 is the custom rank (头衔).
  (
    '頭銜',
    const {
      'profilePage.customTitle',
      'postCard.profileDialog.title',
      'editUserProfilePage.customTitle',
      'adminTools.clearProfile',
    },
  ),
];

/// The words of [_mainlandWords] in [text] of key [key], leaving out the ones the text may keep.
List<String> _mainlandIn(String key, String text) => [
  if (!key.startsWith(_searchKeywords))
    for (final (word, keep) in _mainlandWords)
      if (!keep.contains(key) && text.contains(word)) word is RegExp ? word.pattern : '$word',
];

void main() {
  final zhTw = _load('zh-TW');

  test('no zh-TW text holds a character only Simplified Chinese writes', () {
    expect({
      for (final MapEntry(:key, value: text) in zhTw.entries)
        if (_simplifiedIn(text) case final found when found.isNotEmpty) key: found,
    }, isEmpty);
  });

  test('the list catches the texts as they were left half converted', () {
    for (final old in ['重置为默认值', '获取评分信息失败', '红包都領完了', '天使币', '宣传', '精灵', '特殊积分', '关闭', '購買后']) {
      expect(_simplifiedIn(old), isNotEmpty, reason: old);
    }
    // zh-CN itself is what the list was taken from.
    expect(_load('zh-CN').values.where((text) => _simplifiedIn(text).isNotEmpty), isNotEmpty);
  });

  test('the texts that were half converted read right', () {
    expect(zhTw['general.reset'], '重設為預設值');
    expect(zhTw['general.copiedToClipboard'], '已複製到剪貼簿');
    expect(zhTw['debugLogPage.copyLogToClipboard'], '日誌已複製到剪貼簿');
    expect(zhTw['copyDialog.close'], '關閉');
    expect(zhTw['postCard.rateFetchInfoFailed'], '取得評分資訊失敗');
    expect(zhTw['postCard.rateFailed'], '評分失敗');
    expect(zhTw['packetCard.allTakenAway'], '紅包都領完了');
    expect(zhTw['lockedCard.purchase.failedParsingConfirmInfo'], '解析購買確認資訊時失敗');
    // The verb was missing too ("以…的價格帖子").
    expect(
      zhTw['lockedCard.purchase.confirmInfo'],
      [
        r'從 $author 處以 $price 個天使幣的價格購買帖子。',
        r'作者會得到 $authorProfit 個天使幣。',
        r'購買後你還有 $coinsLast 個天使幣。',
      ].join('\n'),
    );
    expect(zhTw['pointsChangesDialog.points.tsb'], r'天使幣 ${value: String}');
    expect(zhTw['pointsChangesDialog.points.xc'], r'宣傳 ${value: String}');
    expect(zhTw['pointsChangesDialog.points.jl'], r'精靈 ${value: String}');
    expect(zhTw['pointsChangesDialog.points.specialAttr'], r'特殊積分 ${value: String}');
    expect(zhTw['pointsChangesDialog.points.specialAttr2'], r'特殊積分2 ${value: String}');
    expect(zhTw['shareFloorImage.siteName'], '天使動漫');
    expect(zhTw['aboutPage.description'], '天使動漫論壇官方跨平台客戶端');
    expect(zhTw['medalTitleTools.unsupported'], '論壇的外掛還不是新版，請在網頁上操作。');
  });

  group('mainland words', () {
    test('no zh-TW text keeps a mainland word Taiwan says another way', () {
      expect({
        for (final MapEntry(:key, value: text) in zhTw.entries)
          if (_mainlandIn(key, text) case final found when found.isNotEmpty) key: found,
      }, isEmpty);
    });

    test('the list catches the texts as they were and lets the kept forms through', () {
      for (final old in [
        '用戶ID',
        '目前使用者組不能使用個人簽名',
        '屏蔽管理',
        '已保存為本機草稿',
        '選擇字體',
        '打開主題',
        '載入失敗，點擊重試',
        '新建相冊',
        '發佈成功',
        '捲動時收起頂欄',
        '狀態欄寵物',
        '批量評分',
        '刷新',
        '高刷新率',
        r'$count 人在線',
        '高級',
        '調試',
        '添加商品',
        '代理正在運行',
        '拷貝原始內容',
        '查找',
        '頭像外鏈',
        '論壇接口外掛 2.7.0 起',
        '圖片網址或 [img] 圖床代碼',
        '發送測試通知',
        '後台訊息接收',
        '托盤圖示',
        '視窗居中',
        '省流',
        '包名',
        '打碼',
        '裁剪頭像',
        '降序',
        '使用模板填滿',
        '私信',
        '未讀公用訊息小圓點',
        '未讀角標',
        '快速跳轉',
        '這個連結導航至：',
        '站點統計',
        '舉報處理',
        '每人花銷',
        '突出顯示近期發布的貼文',
        '安裝包（APK）',
        '查看版區',
        '設定讀取權限',
        '安全問題',
        '安全性問題或密碼不正確',
        '還沒有寶可夢',
        '取消關注',
        '依tsb由多到少排序',
        '退出登入',
        '確定要退出帳戶？',
        '新建相簿',
        '邊欄背景',
        '請到「我的帖子」或網頁確認',
        '存取TA的主頁',
        '前往指定分割區',
        '注冊時間',
        '首頁的製定貼文',
        '管理帳戶',
        '高亮顯示貼文資訊',
        '頭銜商店',
      ]) {
        expect(_mainlandIn('', old), isNotEmpty, reason: old);
      }
      // The forum's own terms, and Taiwan words holding the letters of a mainland one.
      for (final kept in [
        '擴展用戶組',
        '使用者群組',
        '使用行動數據時也顯示',
        '節省流量',
        '最新建立',
        '側邊欄背景',
        '分割主題',
        '我的貼文',
      ]) {
        expect(_mainlandIn('', kept), isEmpty, reason: kept);
      }
      // A word is kept by the texts listed with it only.
      expect(_mainlandIn('localDraft.details', '保存在這台裝置上'), isEmpty);
      expect(_mainlandIn('localDraft.savedAt', r'保存於 ${time}'), isNotEmpty);
      expect(_mainlandIn('${_searchKeywords}settings-font-family', '字體 字型'), isEmpty);
      expect(_mainlandIn('bank.account', '帳戶管理'), isEmpty);
      expect(_mainlandIn('manageAccountPage.title', '管理帳戶'), isNotEmpty);
      expect(_mainlandIn('profilePage.customTitle', '自訂頭銜'), isEmpty);
      expect(_mainlandIn('titleShop.title', '頭銜商店'), isNotEmpty);
    });

    test('a title of the forum is 稱號 everywhere, the custom rank 頭銜', () {
      final zhCn = _load('zh-CN');
      final titles = [
        for (final MapEntry(:key, :value) in zhCn.entries)
          if (value.contains('称号')) key,
      ];
      expect(titles, hasLength(greaterThan(20)));
      expect([
        for (final key in titles)
          if (!zhTw[key]!.contains('稱號') || zhTw[key]!.contains('頭銜')) key,
      ], isEmpty);
      // The texts allowed to keep 頭銜 are the custom rank's, as zh-CN names it.
      expect(
        {
          for (final MapEntry(:key, :value) in zhCn.entries)
            if (value.contains('头衔')) key,
        },
        _mainlandWords.firstWhere((e) => e.$1 == '頭銜').$2,
      );
    });

    // A text allowed to keep a word that no longer holds it would let the word come back unnoticed.
    test('every text allowed to keep a word holds it', () {
      expect([
        for (final (word, keep) in _mainlandWords)
          for (final key in keep)
            if (!(zhTw[key]?.contains(word) ?? false)) '$key: $word',
      ], isEmpty);
    });

    test('the texts read as Taiwan writes them', () {
      expect(zhTw['profilePage.uid'], '使用者 ID');
      expect(zhTw['userBlock.title'], '封鎖管理');
      expect(zhTw['userBlock.localTitle'], '已封鎖的使用者（本機）');
      expect(zhTw['userBlock.filter.keywords'], '過濾關鍵字');
      expect(zhTw['userBlock.filter.forums'], '過濾版塊');
      expect(zhTw['editUserProfilePage.saveSuccess'], '儲存成功');
      expect(zhTw['localDraft.savedAt'], r'儲存於 ${time}');
      expect(zhTw['settingsPage.appearanceSection.fontFamily.title'], '字型');
      expect(zhTw['settingsPage.advancedSection.title'], '進階');
      expect(zhTw['settingsPage.debugSection.title'], '偵錯');
      expect(zhTw['networkList.actionRefresh'], '重新整理');
      expect(zhTw['settingsPage.appearanceSection.highRefreshRate.title'], '高更新率');
      expect(zhTw['settingsPage.behaviorSection.collapseAppBarWhenScroll.title'], '捲動時收起頂端列');
      expect(zhTw['pokemon.statusBarPet'], '狀態列寵物');
      expect(zhTw['settingsPage.behaviorSection.backgroundMessageService.title'], '背景訊息接收');
      expect(zhTw['spacePage.albums'], '相簿');
      expect(zhTw['homepage.online.total'], r'線上 $count 人');
      expect(zhTw['chatPage.success'], '傳送成功');
      expect(zhTw['settingsPage.advancedSection.appPostRenderer.detail'], startsWith('論壇 API 外掛 2.7.0 起，'));
      expect(zhTw['settingsPage.windowSection.trayIcon'], '系統匣圖示');
      expect(zhTw['settingsPage.othersSection.dataSaver.title'], '節省流量');
      expect(zhTw['quickOpen.title'], '快速開啟');
      expect(zhTw['backgroundShop.positionSidebar'], '側邊欄');
      expect(zhTw['loginPage.securityQuestion'], '安全提問');
      expect(zhTw['bbcodeEditor.readPerm'], '閱讀權限');
    });

    test('the conversion errors read right', () {
      expect(zhTw['bbcodeEditor.userMention.visitUserSpace'], '查看TA的個人資料');
      expect(zhTw['openInAppPage.fid.detail'], '前往指定分區。可在分區頁面和分區網頁連結中找到fid');
      expect(zhTw['postCard.profileDialog.registration'], '註冊時間');
      expect(zhTw['homepage.failedToBuildPinSection'], r'無法處理首頁的置頂貼文: 數量不一致: $length1!=$length2');
      // "Info" is 資訊; 訊息 is a message.
      expect(zhTw['threadPage.threadInfo.title'], '貼文資訊');
    });

    test('one thing, one word', () {
      // A moderator's banpost hides a floor (遮蔽); 封鎖 is the member's own blocking.
      expect(zhTw['moderate.ban'], '遮蔽');
      expect(zhTw['moderate.unban'], '取消遮蔽');
      expect(zhTw['lockedCard.blocked.title'], '內容已遮蔽');
      expect(zhTw['lockedCard.blocked.detail'], '此樓層已被管理員或版主遮蔽');
      expect(zhTw['postCard.avatarBlocked'], '頭像已遮蔽');
      expect(zhTw['userBlock.block'], '封鎖此使用者（本機）');
      expect(zhTw['manageAccountPage.title'], '管理帳號');
      expect(zhTw['manageAccountPage.logout'], '登出');
      expect(zhTw['profilePage.areYouSureToLogout'], '確定要登出這個帳號？');
      expect(zhTw['localDraft.kind.message'], '私訊');
      expect(zhTw['noticeSearchPage.type.bm'], '公共訊息');
      expect(zhTw['fastReplyTemplate.delete'], '刪除回覆範本');
      expect(zhTw['spacePage.follow.follow'], '追蹤');
      expect(zhTw['myTitlesPage.title'], '我的稱號');
      // 則 counts messages, notices and replies.
      expect(
        zhTw['localNotification.notice.detail.bm'],
        r'收到了${noticeCount: int}則提醒，${pmCount: int}則私訊，${bmCount: int}則公共訊息'
        '\n'
        r'[公共訊息]${msg: String}',
      );
      expect(zhTw['followedThreads.newReplies'], r'${n} 則新回覆');
      // The forum's notice category; the system's own notifications keep 系統通知.
      expect(zhTw['settingsPage.behaviorSection.noticeCategories.system'], '系統提醒');
      expect(zhTw['settingsPage.behaviorSection.systemNotifications.title'], '系統通知');
    });

    test('the forum terms stay and the search keywords hold both words', () {
      // The forum's pages name the groups this way.
      expect(zhTw['userGroupProgress.extraGroups'], '擴展用戶組');
      // The floor vote of a debate thread.
      expect(zhTw['specialThread.debate.support'], '支持');
      expect(zhTw['settingsPage.storageSection.offlineThreads.title'], '離線保存看過的帖子');
      // A member may still type the mainland word to find the setting.
      expect(zhTw['${_searchKeywords}settings-font-family'], '字體 字型');
      expect(zhTw['${_searchKeywords}settings-debug-expansion'], '除錯 偵錯 調試 日誌 排查');
    });
  });
}
