/// zh-TW is written in Traditional Chinese: no text holds a character only Simplified Chinese writes, and the texts
/// that were copied from zh-CN and left half converted read right.
///
/// The characters checked are the ones of `zh-CN.i18n.json` that Taiwan writes another way (为 for 為, 关 for 關): a
/// zh-TW text copied from zh-CN and not fully converted is where such a character comes from. The ones Taiwan also
/// writes as they are (台, 只, 布, 表, 游, 准, 里) are not in the list; a zh-TW text that does need another one takes
/// it out of the list, with the word it is in.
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
}
