import 'dart:convert';

import 'package:html/parser.dart' as h;
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/features/blocking/utils/forum_url.dart' show safeQueryParameters;
import 'package:tsdm_client/features/member_thread/utils/member_thread_url.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/route_ids.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:uuid/uuid.dart';

const Uuid _uuid = Uuid();

/// Result when parsing [String] to route succeed.
///
/// Represents a route that can be directed to.
class RecognizedRoute {
  /// Constructor.
  const RecognizedRoute(this.screenPath, {this.pathParameters = const {}, this.queryParameters = const {}});

  /// Available screen path that defines in `screen_path.dart`.
  final String screenPath;

  /// Path parameters of the route.
  final Map<String, String> pathParameters;

  /// Query parameters of the route.
  final Map<String, String> queryParameters;
}

/// Extension on [String] that provides methods to parsing [String] as app
/// routes.
extension ParseUrl on String {
  /// Regexp to match anchor in url.
  ///
  /// Anchor is not supported in dart url parsing.
  static final _anchorRe = RegExp(r'#pid(?<anchor>\d+)');

  /// The fragment of the music index's page that opens one of its pop-ups (music.js `fromHash`): `r=<release>`,
  /// `a=<artist>` or `w=<work>`. Only the start is read, as the page does.
  static final _musicLayerRe = RegExp(r'^(?<layer>[raw])=(?<id>\d+)');

  /// The query of the exchange message pages the app shows itself ([ScreenPaths.exchangeMessages],
  /// [ScreenPaths.exchangeMessageDetail]); any other parameter is one of the web page's tools.
  static const _exchangeMessageKeys = {'mod', 'do', 'filter', 'hhid', 'hhunread', 'page'};

  /// The query of the mirrors an author received ([ScreenPaths.exchangeMirrors], [ScreenPaths.exchangeMirrorReview],
  /// plugin 4.4.0).
  static const _exchangeMirrorKeys = {'mod', 'do', 'filter', 'hhreviews', 'hhsubmission', 'page'};

  /// The query of the tools of the exchange messages (plugin 4.5.0): the account's mirrors (`hhmine`), the rankings
  /// (`hhrank`), the dead-link reports it received (`hhalerts`, `hhalert`), the moderators' management (`hhmanage`,
  /// `hhsort`).
  static const _exchangeToolKeys = {
    'mod',
    'do',
    'filter',
    'hhmine',
    'hhrank',
    'hhalerts',
    'hhalert',
    'hhmanage',
    'hhsort',
    'page',
  };

  /// The query of the history of an exchanged content (`hhhistory`, plugin 4.5.0) of a thread page.
  static const _exchangeHistoryKeys = {'mod', 'tid', 'hhhistory', 'hhversion', 'page'};

  /// Try parse string to [RecognizedRoute] with arguments.
  /// Return null if string is unsupported route.
  ///
  /// A route whose id parameters ([routeIdParameters]: `tid`, `fid`, `uid`, `pid`…) are not all integers is none either:
  /// the link is then an unsupported one, opened as such (the "Open in app" page), and nothing it carries is put into
  /// the urls of a page.
  RecognizedRoute? parseUrlToRoute() {
    final route = _parseUrlToRoute();
    if (route == null || (routeIdsValid(route.pathParameters) && routeIdsValid(route.queryParameters))) {
      return route;
    }
    talker.warning('not routing a link whose ids are not numbers');
    return null;
  }

  RecognizedRoute? _parseUrlToRoute() {
    final uri = tryParseAsUri();
    // Urls come from page contents; only the forum's own (or relative) urls become in-app routes. A foreign url with
    // forum-looking query parameters, a `javascript:` url or a `user@host` trick is never routed.
    if (uri == null || !uri.isForumOrRelative) {
      return null;
    }
    // Read without an error logged: a query that does not decode is content of a post, not an error of the app.
    final queryParameters = safeQueryParameters(uri) ?? _queryWithoutHighlight(uri);
    if (queryParameters == null) {
      return null;
    }
    final anchor = _anchorRe.firstMatch(this)?.namedGroup('anchor');

    final mod = queryParameters['mod'];

    // The page of the music index plugin: plugin.php?id=bgmmusic[&fid=F][&typeid=T] is the music wall (of every music
    // board without `fid`), and with the fragment `#r=<release>`, `#a=<artist>` or `#w=<work>` one of its pop-ups,
    // which the app has as pages (the Bangumi index links its albums so). Its editor (`bgmmusic:mod`), its API
    // (`bgmmusic:api`) and the bare page an embed frames (`embed=1`) are no pages of the app. A `fid` or `typeid`
    // that is no positive number is left out, as the plugin's `intval` reads it as none.
    if (uri.isForumScript('plugin.php') && queryParameters['id'] == 'bgmmusic' && queryParameters['embed'] != '1') {
      final fid = forumIntval(queryParameters['fid']);
      final type = forumIntval(queryParameters['typeid']);
      final board = {if (fid > 0) 'fid': '$fid'};
      final layer = _musicLayerRe.firstMatch(uri.fragment);
      // An id of zero (or one no id can be) opens nothing on the page either: the wall alone.
      final id = int.tryParse(layer?.namedGroup('id') ?? '') ?? 0;
      if (layer == null || id <= 0) {
        return RecognizedRoute(ScreenPaths.bgmMusicWall, queryParameters: {...board, if (type > 0) 'typeid': '$type'});
      }
      return switch (layer.namedGroup('layer')) {
        'a' => RecognizedRoute(ScreenPaths.bgmMusicArtist, pathParameters: {'aid': '$id'}, queryParameters: board),
        'w' => RecognizedRoute(ScreenPaths.bgmMusicWork, pathParameters: {'sid': '$id'}, queryParameters: board),
        _ => RecognizedRoute(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '$id'}, queryParameters: board),
      };
    }

    // The game center plugin: `plugin.php?id=gamecenter` opens the native lobby, `&mod=rank&game=…` opens the native
    // leaderboard, and `&mod=play&game=…` opens the clean embedded player (keeping mode, ghost, and room parameters).
    if (uri.isForumScript('plugin.php') && queryParameters['id'] == 'gamecenter' && queryParameters['op'] == null) {
      final game = queryParameters['game'];
      final validGame = game != null && RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(game);
      if (mod == 'rank' && validGame) {
        return RecognizedRoute(
          ScreenPaths.gameCenterRank,
          queryParameters: {
            'game': game,
            if (queryParameters['period'] case final period? when period.isNotEmpty) 'period': period,
            if (queryParameters['pkey'] case final pkey? when pkey.isNotEmpty) 'pkey': pkey,
          },
        );
      }
      if (mod == 'play' && validGame) {
        return RecognizedRoute(
          ScreenPaths.gameCenterPlay,
          queryParameters: {
            'game': game,
            if (queryParameters['mode'] case final mode? when mode.isNotEmpty) 'mode': mode,
            if (queryParameters['ghost'] case final ghost? when ghost.isNotEmpty) 'ghost': ghost,
            if (queryParameters['room'] case final room? when room.isNotEmpty) 'room': room,
          },
        );
      }
      if (mod == null || mod.isEmpty) {
        final cat = queryParameters['cat'];
        return RecognizedRoute(
          ScreenPaths.gameCenter,
          queryParameters: {
            if (cat != null && RegExp(r'^[0-9]+$').hasMatch(cat)) 'cat': cat,
          },
        );
      }
    }

    if (mod == 'forumdisplay' && queryParameters.containsKey('fid')) {
      // Apply supported filter, if any.
      final String? threadTypeID;
      if (queryParameters['filter'] == 'typeid') {
        threadTypeID = queryParameters['typeid'];
      } else {
        threadTypeID = null;
      }
      return RecognizedRoute(
        ScreenPaths.forum,
        pathParameters: {'fid': "${queryParameters['fid']}"},
        queryParameters: {
          'threadTypeID': ?threadTypeID,
          // FIXME: The FilterType originally is for showing the thread type name, but now the name is unknown when
          // parsing route in url. For now it's safe to add empty thread type name to let the page apply initial filter
          // state. If the name field not present, typeid is also discarded, this is the more one we we dont want.
          if (threadTypeID != null) 'threadTypeName': '-',
        },
      );
    }

    // The history of the exchanged content of a thread: the app's page where the plugin has it (the gate opens the web
    // page otherwise). A thread page with anything else is the thread.
    if (mod == 'viewthread' &&
        queryParameters['hhhistory'] == '1' &&
        queryParameters.containsKey('tid') &&
        queryParameters.keys.every(_exchangeHistoryKeys.contains)) {
      return RecognizedRoute(ScreenPaths.exchangeHistory, pathParameters: {'tid': queryParameters['tid']!});
    }

    if (mod == 'viewthread' && queryParameters.containsKey('tid')) {
      final order = queryParameters['ordertype']?.parseToInt();

      // When anchor is used, means need to scroll to a target post by its pid.
      //
      // In this situation, do NOT override page order because the page number
      // is also provided, overriding post sort order will go into the wrong
      // page which does not contain the target post.
      return RecognizedRoute(
        ScreenPaths.threadV1,
        queryParameters: {
          'tid': "${queryParameters['tid']}",
          if (queryParameters.containsKey('page')) 'pageNumber': "${queryParameters['page']}",
          if (anchor != null) 'overrideReverseOrder': 'false',
          if (order != null) 'overrideWithExactOrder': '$order',
          'pid': ?anchor,
          if (queryParameters.containsKey('authorid')) 'onlyVisibleUid': "${queryParameters['authorid']}",
        },
      );
    }

    if (mod == 'space' && queryParameters['do'] == 'thread' && queryParameters['view'] == 'me') {
      // A member's own list names nobody ("我的帖子"). One that names a member ("TA的主题" of a profile or a floor) is
      // that member's threads (`type=thread`, the default, also for a type the forum does not know) or replies
      // (`type=reply`), by uid and/or by name as the forum takes them (the name first; the uid as PHP's `intval`, 0
      // naming nobody): the member's page, which opens the account's own list when the member is the current user
      // (see `memberThreadRedirect`). Their comments (`type=postcomment`) are always the viewer's own on the forum,
      // and open as an unsupported forum link (the web page). The own list opens on the tab the link names.
      final uid = forumIntval(queryParameters['uid']);
      final username = queryParameters['username'];
      final hasUid = uid > 0;
      final hasUsername = username != null && username.isNotEmpty;
      final type = queryParameters['type'];
      final tab = myThreadTabOf(queryParameters);
      if (!hasUid && !hasUsername) {
        return RecognizedRoute(ScreenPaths.myThread, queryParameters: {'tab': ?tab});
      }
      if (type == 'postcomment') {
        return null;
      }
      return RecognizedRoute(
        ScreenPaths.memberThread,
        queryParameters: {
          if (hasUid) 'uid': '$uid',
          if (hasUsername) 'username': username,
          if (type == 'reply') 'tab': 'reply',
          if (tab == 'drafts') 'filter': 'save',
        },
      );
    }

    // Favorites list, with or without uid: home.php?mod=space[&uid=xxx]&do=favorite[&view=me][&type=thread|forum]
    // Only the list of the current user is visible; `type=forum` opens the forums tab, anything else the threads.
    if (mod == 'space' && queryParameters['do'] == 'favorite') {
      return RecognizedRoute(
        ScreenPaths.favorite,
        queryParameters: {if (queryParameters['type'] == 'forum') 'type': 'forum'},
      );
    }

    // These routes fetch the url itself: always the canonical https forum host, whatever the link said.
    if (mod == 'forum' && queryParameters['srchfrom'] != null) {
      return RecognizedRoute(ScreenPaths.latestThread, queryParameters: {'url': canonicalForumUrl()});
    }

    // Discuz! built-in guide pages: 最新回复 (view=new), 最新发表 (view=newthread), 热门 (view=hot), 精华 (view=digest).
    if (mod == 'guide') {
      return RecognizedRoute(ScreenPaths.latestThread, queryParameters: {'url': canonicalForumUrl()});
    }

    if (mod == 'redirect' && queryParameters['tid'] != null) {
      // `goto=lastpost` (the "last reply" links of the forum lists and the notices) lands on the last floor: the last
      // page in the thread's own order, scrolled to its end.
      final lastPost = queryParameters['goto'] == 'lastpost';
      return RecognizedRoute(
        ScreenPaths.threadV1,
        queryParameters: {
          'tid': "${queryParameters['tid']}",
          if (lastPost) ...{'lastPost': '1', 'overrideReverseOrder': 'false'},
          if (queryParameters.containsKey('authorid')) 'onlyVisibleUid': "${queryParameters['authorid']}",
        },
      );
    }

    if (mod == 'redirect' && queryParameters['goto'] == 'findpost' && queryParameters['pid'] != null) {
      return RecognizedRoute(
        ScreenPaths.threadV1,
        queryParameters: {
          'pid': "${queryParameters['pid']}",
          // Disable reverse order when go with findpost.
          // Find post will always return a non-reversed thread, so disable it
          // to avoid incorrect page loaded when loading more pages.
          'overrideReverseOrder': 'false',
          if (queryParameters.containsKey('authorid')) 'onlyVisibleUid': "${queryParameters['authorid']}",
        },
      );
    }

    // Friends list: home.php?mod=space&uid=xxx&do=friend[&view=me][&page=N], home.php?mod=space&username=xxx&do=friend
    // or home.php?mod=space&do=friend (the current user).
    if (mod == 'space' && queryParameters['do'] == 'friend') {
      return RecognizedRoute(
        ScreenPaths.friend,
        queryParameters: {
          if (queryParameters['uid'] != null) 'uid': queryParameters['uid']!,
          if (queryParameters['username'] != null) 'username': queryParameters['username']!,
          // Only the own visitors list exists: the forum answers another member's list of friends for a uid.
          if (queryParameters['view'] == 'visitor' &&
              queryParameters['uid'] == null &&
              queryParameters['username'] == null)
            'view': 'visitor',
          // The members online now, the "在线会员" link of the forum's homepage.
          if (queryParameters['view'] == 'online' &&
              queryParameters['type'] == 'member' &&
              queryParameters['uid'] == null &&
              queryParameters['username'] == null)
            'view': 'online',
        },
      );
    }

    // A member's blogs and albums: home.php?mod=space&uid=N&do=blog|album, a blog (&id=M), an album (&id=M).
    if (mod == 'space' &&
        (queryParameters['do'] == 'blog' || queryParameters['do'] == 'album') &&
        int.tryParse(queryParameters['uid'] ?? '') != null) {
      final uid = queryParameters['uid']!;
      final id = int.tryParse(queryParameters['id'] ?? '');
      final blog = queryParameters['do'] == 'blog';
      if (id != null && (blog ? id > 0 : id != 0)) {
        return blog
            ? RecognizedRoute(ScreenPaths.spaceBlog, queryParameters: {'uid': uid, 'blogId': '$id'})
            : RecognizedRoute(ScreenPaths.spaceAlbum, queryParameters: {'uid': uid, 'albumId': '$id'});
      }
      if (queryParameters['id'] == null && queryParameters['picid'] == null) {
        return RecognizedRoute(ScreenPaths.space, queryParameters: {'uid': uid, 'tab': blog ? 'blog' : 'album'});
      }
    }

    // A wall: home.php?mod=space[&uid=N]&do=wall[&cid=C] (the account in use without uid), one message with `cid` (the
    // link of a wall notice).
    if (mod == 'space' && queryParameters['do'] == 'wall') {
      final uid = int.tryParse(queryParameters['uid'] ?? '');
      final cid = int.tryParse(queryParameters['cid'] ?? '');
      return RecognizedRoute(
        ScreenPaths.space,
        queryParameters: {
          if (uid != null && uid > 0) 'uid': '$uid',
          'tab': 'wall',
          if (cid != null && cid > 0) 'cid': '$cid',
        },
      );
    }

    // Greetings: home.php?mod=spacecp&ac=poke[&op=reply|ignore&uid=N] are the ones received (the links of a poke
    // notice); a greeting to a member (`op=send&uid=N`) is sent from their profile.
    if (mod == 'spacecp' && queryParameters['ac'] == 'poke') {
      final uid = int.tryParse(queryParameters['uid'] ?? '');
      if (queryParameters['op'] == 'send' && uid != null && uid > 0) {
        return RecognizedRoute(ScreenPaths.profile, queryParameters: {'uid': '$uid'});
      }
      return const RecognizedRoute(ScreenPaths.spacePokes);
    }

    // The records: home.php?mod=space[&uid=N]&do=doing[&view=…][&doid=M]. A record alone with `doid` (the link of a
    // reply notice; its `uid` is the member notified, not the author of the record, so it is dropped: the forum finds
    // the record of anyone when no member is named); a member's own with `uid`; else the lists of the account in use.
    if (mod == 'space' && queryParameters['do'] == 'doing') {
      final uid = int.tryParse(queryParameters['uid'] ?? '');
      final doid = int.tryParse(queryParameters['doid'] ?? '');
      return RecognizedRoute(
        ScreenPaths.doing,
        queryParameters: {
          if (doid != null && doid > 0) 'doid': '$doid' else if (uid != null && uid > 0) 'uid': '$uid',
        },
      );
    }

    // Following: home.php?mod=follow&do=following|follower[&uid=N] are the members a member follows and their
    // followers; home.php?mod=follow[&view=…] the broadcasts of the account in use, with `uid` those of a member. Of
    // `home.php` only: a plugin's page may name a `mod` of its own so.
    if (mod == 'follow' && uri.isForumScript('home.php')) {
      final uid = int.tryParse(queryParameters['uid'] ?? '');
      final member = {if (uid != null && uid > 0) 'uid': '$uid'};
      return switch (queryParameters['do']) {
        'following' => RecognizedRoute(ScreenPaths.followMembers, queryParameters: member),
        'follower' => RecognizedRoute(ScreenPaths.followMembers, queryParameters: {...member, 'tab': 'follower'}),
        _ => RecognizedRoute(ScreenPaths.followFeed, queryParameters: member),
      };
    }

    // FIXME: Do NOT glob access user profile page by uid.
    if (mod == 'space' && queryParameters['do'] != 'friend') {
      // Access by uid.
      if (queryParameters['uid'] != null) {
        return RecognizedRoute(ScreenPaths.profile, queryParameters: {'uid': '${queryParameters["uid"]}'});
      }

      // Access by username.
      if (queryParameters['username'] != null) {
        return RecognizedRoute(ScreenPaths.profile, queryParameters: {'username': '${queryParameters["username"]}'});
      }
    }

    // Edit post.
    if (mod == 'post' &&
        queryParameters['action'] == 'edit' &&
        queryParameters['fid'] != null &&
        queryParameters['tid'] != null &&
        queryParameters['pid'] != null) {
      return RecognizedRoute(
        ScreenPaths.editPost,
        pathParameters: {'editType': '${PostEditType.editPost.index}', 'fid': '${queryParameters["fid"]}'},
        queryParameters: {'tid': '${queryParameters["tid"]}', 'pid': '${queryParameters["pid"]}'},
      );
    }

    // The exchange messages of the forum's exchange plugin: the list, or one message (`hhid`). Only those: the pages of
    // the authors' and moderators' tools there (the mirrors to review, the broken-link reports, the rankings…) carry
    // other parameters and stay web pages.
    if (mod == 'space' && queryParameters['do'] == 'pm' && queryParameters['filter'] == 'hhmsg') {
      // The mirrors an author received, or the review of one: the app's pages where the plugin has them (the gate
      // opens the web page otherwise).
      if (queryParameters['hhreviews'] == '1') {
        if (queryParameters.keys.any((k) => !_exchangeMirrorKeys.contains(k))) {
          return null;
        }
        final id = queryParameters['hhsubmission'];
        return id == null
            ? const RecognizedRoute(ScreenPaths.exchangeMirrors)
            : RecognizedRoute(ScreenPaths.exchangeMirrorReview, pathParameters: {'hhsubmission': id});
      }
      // The tools (plugin 4.5.0): the app's pages where the plugin has them (the gate opens the web page otherwise).
      final tool = queryParameters['hhmine'] == '1'
          ? ScreenPaths.exchangeMyMirrors
          : queryParameters['hhrank'] == '1'
          ? ScreenPaths.exchangeRanking
          : queryParameters['hhalerts'] == '1'
          ? ScreenPaths.exchangeAlerts
          : const {'pending', 'invalid'}.contains(queryParameters['hhmanage'])
          ? ScreenPaths.exchangeStaff
          : null;
      if (tool != null) {
        if (queryParameters.keys.any((k) => !_exchangeToolKeys.contains(k))) {
          return null;
        }
        final alert = queryParameters['hhalert'];
        return switch (tool) {
          ScreenPaths.exchangeAlerts when alert != null => RecognizedRoute(
            ScreenPaths.exchangeAlertDetail,
            pathParameters: {'hhalert': alert},
          ),
          ScreenPaths.exchangeStaff => RecognizedRoute(tool, queryParameters: {'mode': queryParameters['hhmanage']!}),
          _ => RecognizedRoute(tool),
        };
      }
      if (queryParameters.keys.any((k) => !_exchangeMessageKeys.contains(k))) {
        return null;
      }
      final hhid = queryParameters['hhid'];
      return hhid == null
          ? const RecognizedRoute(ScreenPaths.exchangeMessages)
          : RecognizedRoute(ScreenPaths.exchangeMessageDetail, pathParameters: {'hhid': hhid});
    }

    // Broadcast message detail page.
    if (mod == 'space' &&
        queryParameters['do'] == 'pm' &&
        queryParameters['subop'] == 'viewg' &&
        queryParameters.containsKey('pmid')) {
      return RecognizedRoute(ScreenPaths.broadcastMessageDetail, pathParameters: {'pmid': queryParameters['pmid']!});
    }

    // Chat page.
    //
    // Two formats:
    //
    // 1. $HOST/home.php?mod=spacecp&ac=pm&op=showmsg&
    //    handlekey=showmsg_${UID}&touid=${UID}&pmid=0&daterange=2
    // 2. $HOST/home.php?mod=spacecp&ac=pm&op=showmsg&
    //    handlekey=showmsg_${UID}&handlekey=showMsgBox&touid=${UID}&pmid=0&
    //    daterange=2&infloat=yes&inajax=1&ajaxtarget=fwin_content_showMsgBox
    if (mod == 'spacecp' &&
        queryParameters['ac'] == 'pm' &&
        queryParameters['op'] == 'showmsg' &&
        queryParameters.containsKey('handlekey') &&
        queryParameters.containsKey('touid') &&
        queryParameters.containsKey('pmid') &&
        queryParameters.containsKey('daterange')) {
      return RecognizedRoute(ScreenPaths.chat, pathParameters: {'uid': queryParameters['touid']!});
    }

    /// Chat history.
    if (mod == 'space' &&
        queryParameters['do'] == 'pm' &&
        queryParameters['subop'] == 'view' &&
        queryParameters['touid'] != null) {
      return RecognizedRoute(ScreenPaths.chatHistory, pathParameters: {'uid': queryParameters['touid']!});
    }

    // The forum's statistics: misc.php?mod=stat[&op=...], shown in the app's read only page of them.
    if (mod == 'stat' && uri.isForumScript('misc.php')) {
      return RecognizedRoute(
        ScreenPaths.siteStats,
        queryParameters: {'url': Uri.parse('$baseUrl/misc.php').replace(queryParameters: queryParameters).toString()},
      );
    }

    // Tags: the threads of one (`misc.php?mod=tag&id=N` or `&name=xx`; the full, paged list is `type=thread`) or the
    // cloud of all (`misc.php?mod=tag`). The other kinds of the tag page (articles, blogs, doings) and the tag
    // tools (`op=add|manage|set|search`) stay with the web page.
    // (`op` list and detail are the forum's own names of the two tag pages.)
    if (mod == 'tag' && const {null, '', 'list', 'detail'}.contains(queryParameters['op'])) {
      final id = forumIntval(queryParameters['id']);
      final name = queryParameters['name']?.trim() ?? '';
      if (id > 0 || name.isNotEmpty) {
        if (!const {null, '', 'thread'}.contains(queryParameters['type'])) {
          return null;
        }
        final page = forumIntval(queryParameters['page']);
        final url = Uri.parse('$baseUrl/misc.php').replace(
          queryParameters: {
            'mod': 'tag',
            if (id > 0) 'id': '$id' else 'name': name,
            'type': 'thread',
            if (page > 1) 'page': '$page',
          },
        );
        return RecognizedRoute(ScreenPaths.latestThread, queryParameters: {'url': url.toString()});
      }
      if (queryParameters['type'] == null) {
        return const RecognizedRoute(ScreenPaths.tagCloud);
      }
    }

    // Collections (淘专辑): one (`mod=collection&action=view&ctid=N`) and its comments (`op=comment`), the lists (no
    // `action`; `op=all`, `op=my`). The other pages of the collections (edit, invite, the subscribers, the collections
    // of a thread) stay with the web page.
    if (mod == 'collection') {
      final action = queryParameters['action'] ?? '';
      final op = queryParameters['op'] ?? '';
      final ctid = forumIntval(queryParameters['ctid']);
      if (action == 'view' && ctid > 0 && (op.isEmpty || op == 'comment')) {
        return RecognizedRoute(
          op.isEmpty ? ScreenPaths.collectionDetail : ScreenPaths.collectionComments,
          pathParameters: {'ctid': '$ctid'},
        );
      }
      if (action.isEmpty && queryParameters['tid'] == null && const {'', 'all', 'my'}.contains(op)) {
        return RecognizedRoute(
          ScreenPaths.collections,
          queryParameters: {if (op == 'all') 'tab': 'all' else if (op == 'my') 'tab': 'mine'},
        );
      }
    }

    if (mod == null && queryParameters.containsKey('gid')) {
      return RecognizedRoute(ScreenPaths.forumGroup, pathParameters: {'gid': queryParameters['gid']!});
    }

    return null;
  }

  /// Parse self as an uri and return the value of parameter [name].
  String? uriQueryParameter(String name) {
    return tryParseAsUri().tryGetQueryParameters()?[name];
  }

  /// Check a string is pattern of user space url.
  ///
  /// A string is a valid user space url ONLY if
  ///
  /// 1. Is a valid url.
  /// 2. In query parameters, 'mod' == 'space'.
  /// 3. In query parameters, contains key 'uid' or 'username'. (email ignored).
  /// 4. In query parameters, value of 'ac' is neither 'usergroup' nor 'credit'.
  bool get isUserSpaceUrl {
    // Asked of every link of a post as it is built: one that does not parse, or whose query does not decode (`%D6` of
    // an old GBK link), is none, without an error logged for it at each build.
    final uri = Uri.tryParse(this);
    final args = uri == null ? null : safeQueryParameters(uri);
    if (args == null) {
      return false;
    }

    if (args['mod'] != 'space') {
      return false;
    }

    if (args['uid'] == null && args['username'] == null) {
      return false;
    }

    final ac = args['ac'];
    if (ac == 'usergroup' || ac == 'credit') {
      return false;
    }

    return true;
  }

  /// Parse as url.
  ///
  /// Return null if any exception is thrown in the parsing process. And log an error message if so.
  Uri? tryParseAsUri() {
    try {
      return Uri.parse(this);
    } on Exception catch (e, st) {
      talker.handle('failed to parse maybe user space url: $e', st);
      return null;
    }
  }
}

/// Extension on [String] that enhances modification.
extension EnhanceModification on String {
  /// Prepend [prefix].
  String? prepend(String prefix) {
    return '$prefix$this';
  }

  /// This url as an absolute url on the canonical forum host (`https://www.tsdm39.com`).
  ///
  /// Relative urls are prepended with the host like [prependHost]; absolute forum urls (http, or the host without www)
  /// are rebased. Foreign urls are returned unchanged.
  String canonicalForumUrl() {
    final uri = tryParseAsUri();
    if (uri == null) {
      return prependHost();
    }
    if (!uri.hasScheme && !uri.hasAuthority) {
      return prependHost();
    }
    return uri.isForumHost ? uri.toCanonicalForumUri().toString() : this;
  }

  /// Prepend host url.
  String prependHost() {
    // Attribute values scraped from html may carry stray whitespace; an absolute url must stay absolute.
    final s = trim();
    if (s.startsWith('https://') || s.startsWith('http://') || s.startsWith('mailto:')) {
      return s;
    }
    return '$baseUrl/$s';
  }

  /// Prepend [suffix].
  String? append(String suffix) {
    return '$this$suffix';
  }

  /// Truncate string at position [size].
  ///
  /// If [length] is smaller than [size], return the whole string.
  String truncate(int size, {bool ellipsis = false}) {
    return length > size ? '${substring(0, size)}${ellipsis ? "..." : ""}' : this;
  }

  /// Trim the trailing web page title.
  String trimTitle() {
    return replaceFirst(' -  天使动漫论坛 - 梦开始的地方  -  Powered by Discuz!', '');
  }

  /// Parse html escaped text into normal text.
  String? unescapeHtml() {
    return h.parseFragment(this).text;
  }
}

/// Extension on [String] that parses [String] to other types.
extension ParseStringTo on String {
  /// Try to parse [String] to [int].
  ///
  /// Return null if is invalid [int].
  int? parseToInt() {
    return int.tryParse(this);
  }

  /// Parse "yyyy-MM-DD HH:mm:ss" or "yyyy-MM-DD" format to string.
  /// Allow "yyyy-M-D", fill to "yyyy-MM-DD" format.
  DateTime? parseToDateTimeUtc8() {
    final list = split(' ');
    if (list.isEmpty || list.length > 2) {
      return null;
    }
    final timePart = list.elementAtOrNull(1);

    final datePartList = list[0].split('-');
    if (datePartList.length != 3) {
      // Should not happen.
      return DateTime.tryParse(this);
    }
    final formattedDateString =
        '${datePartList[0]}-'
        '${datePartList[1].padLeft(2, '0')}-'
        '${datePartList[2].padLeft(2, '0')}';
    return DateTime.tryParse(timePart == null ? formattedDateString : '$formattedDateString $timePart');
  }

  /// Parse the string bytes size in utf-8 encoding.
  int get parseUtf8Length => utf8.encode(this).length;
}

/// Extension on [String] that provides info used in caching images.
extension ImageCacheFileName on String {
  /// Return a valid UUID-v5 format string of current string.
  String fileNameV5() {
    return _uuid.v5(Namespace.url.value, this);
  }
}

/// Make string secure.
extension ObsecureStringExt on String {
  /// Convert first [length] characters into "*".
  String obscured([int length = 8]) {
    if (isEmpty) {
      return '<empty string>';
    }

    if (this.length <= length) {
      return List.generate(this.length, (_) => '*').join();
    }

    return replaceRange(0, length, List.generate(length, (_) => '*').join());
  }
}

/// The query of [uri] without its `highlight` pairs, when they are what does not decode; null when the query has none,
/// or another pair does not decode either.
///
/// `highlight` holds the words of the search a link to a thread came from, which the thread page only marks; an old
/// search wrote them in GBK (`forum.php?mod=viewthread&tid=1&highlight=%D6%D0`), and its links are in old posts. Such a
/// link still leads to its thread, as on the web page. No other pair is left out: one that says where a link leads
/// (a member's name, a tag, the words of a search) would then lead elsewhere.
Map<String, String>? _queryWithoutHighlight(Uri uri) {
  final pairs = uri.query.split('&');
  final rest = pairs.where((pair) => pair.split('=').first != 'highlight').toList();
  return rest.length == pairs.length ? null : safeQueryParameters(uri.replace(query: rest.join('&')));
}
