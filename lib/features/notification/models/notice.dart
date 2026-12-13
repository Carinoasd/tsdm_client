part of 'models.dart';

/// TODO: Refactor with sealed class.
/// Different notice types.
enum NoticeType {
  /// Another user replied current user's thread or post.
  reply,

  /// Another user rated current user's thread or post.
  rate,

  /// Another user rated current user's thread or post using batch task.
  ///
  /// Usually the plugin is "Project Minerva" but do not reply on it.
  batchRate,

  /// Another mentioned current user in a post.
  mention,

  /// Another user invited the current user to take part in specified thread.
  invite,

  /// Another user has became the friend of current user.
  ///
  /// xxx 和您成为了好友
  newFriend,
}

/// A single notice for current user.
@MappableClass()
class Notice with NoticeMappable {
  /// Constructor.
  const Notice({
    required this.userAvatarUrl,
    required this.username,
    required this.userSpaceUrl,
    required this.noticeTime,
    required this.noticeTimeString,
    required this.noticeThreadUrl,
    required this.noticeThreadTitle,
    required this.redirectUrl,
    required this.ignoreCount,
    required this.noticeType,
    required this.score,
    required this.quotedMessage,
    required this.taskId,
    this.ignoreType,
    this.authorId,
  });

  /// User avatar.
  ///
  /// User is who triggered this notice.
  /// Following "user"s are the same.
  final String? userAvatarUrl;

  /// Username.
  final String? username;

  /// Link to that user's user space.
  final String? userSpaceUrl;

  /// [DateTime] format notice time.
  ///
  /// Use this instead of [noticeTimeString].
  final DateTime? noticeTime;

  /// String format notice time.
  ///
  /// May not be used, better to use [noticeTime];
  final String noticeTimeString;

  /// Url to the thread that contains this notice's reply.
  /// Following "thread"'s are the same.
  final String? noticeThreadUrl;

  /// Thread title.
  final String? noticeThreadTitle;

  /// Link directly to the notice related reply in thread.
  ///
  /// This is helpful when redirecting to the related post in thread, though
  /// not used yet.
  final String? redirectUrl;

  /// Number of ignored same notice.
  ///
  /// Will be null when there is no ignored notice.
  final int? ignoreCount;

  /// Type of current notice.
  final NoticeType noticeType;

  /// Score received.
  final String? score;

  /// Comment when scoring.
  final String? quotedMessage;

  /// Task id of batch operation.
  ///
  /// Only useful when NoticeType is batchRate.
  final String? taskId;

  /// Notice type from the notice's own ignore link (`post`, `at`, `rate`, `system`...), the same `type` the forum's
  /// app API gives; null when the link is absent.
  final String? ignoreType;

  /// Uid of the user who triggered the notice, from the notice's own ignore link; null when the link is absent.
  final int? authorId;

  /// Parse the notice id from the `<dl>` node.
  ///
  /// ```html
  /// <dl class="cl" notice="1331" id="notice_1331">
  /// ```
  static int? parseNoticeId(uh.Element element) =>
      element.attributes['notice']?.parseToInt() ?? element.id.split('_').elementAtOrNull(1)?.parseToInt();

  /// Parse the notice time from the `<dl>` node.
  ///
  /// ```html
  /// <dt>
  ///   <a class="d b" ...>屏蔽</a>
  ///   <span class="xg1 xw0"><span title="2026-9-4 19:50">半小时前</span></span>
  /// </dt>
  /// ```
  ///
  /// The outer span may be missing when notice time is more than 7 days ago, so fallback to the outer span's text.
  static DateTime? parseNoticeTime(uh.Element element) {
    final outer = element.querySelector('dt > span.xg1') ?? element.querySelector('dt > span');
    if (outer == null) {
      return null;
    }
    final inner = outer.querySelector('span[title]');
    if (inner != null) {
      return inner.attributes['title']?.parseToDateTimeUtc8();
    }
    return outer.attributes['title']?.parseToDateTimeUtc8() ?? outer.innerText.trim().parseToDateTimeUtc8();
  }

  /// Build the html data of a notice, the html content in `dd.ntc_body` with all urls converted to absolute ones.
  ///
  /// Return null if body not found.
  static String? buildBodyHtml(uh.Element element) {
    final body = element.querySelector('dd.ntc_body');
    if (body == null) {
      return null;
    }
    final clone = body.clone(true) as uh.Element;
    for (final a in clone.querySelectorAll('a[href]')) {
      final href = a.attributes['href'];
      if (href != null && !href.startsWith('http') && !href.startsWith('javascript')) {
        a.attributes['href'] = href.unescapeHtml()?.prependHost() ?? href;
      }
    }
    for (final img in clone.querySelectorAll('img')) {
      final src = _imgUrl(img);
      if (src != null) {
        img.attributes['src'] = src;
      }
    }
    return clone.innerHtml?.trim();
  }

  /// Whether the server rendered the notice `<dl>` node as unread.
  ///
  /// Discuz! X3 adds an extra class to the node (`{if $value[new]}`); Discuz! X5 keeps `<dl class="cl ">` without any
  /// extra class and renders the flag as an inline bold style on the body instead:
  /// `<dd style="color:#000;font-weight:bold;" class="ntc_body">`. The marker is only there until the notice page is
  /// listed once, the server flips it to read on that first listing.
  static bool isUnreadNoticeNode(uh.Element element) {
    if (element.classes.any((e) => e != 'cl' && e != 'bbda')) {
      return true;
    }
    final style = element.querySelector('dd.ntc_body')?.attributes['style'] ?? '';
    return style.replaceAll(' ', '').contains('font-weight:bold');
  }

  /// Parse the notice type and author from the notice's own ignore link in `<dt>`:
  ///
  /// ```html
  /// <dt><a class="d b" href="home.php?mod=spacecp&amp;ac=common&amp;op=ignore&amp;authorid=1000&amp;type=post&amp;handlekey=noticeignore">屏蔽</a>
  /// ```
  ///
  /// Null when there is no such link (system notices) or it is not exactly the forum's ignore operation; links in the
  /// notice body are never used.
  static NoticeIgnoreTarget? parseIgnoreTarget(uh.Element element) {
    for (final a in element.querySelectorAll('dt > a[href]')) {
      final target = NoticeIgnoreTarget.tryParse(a.attributes['href']);
      if (target != null) {
        return target;
      }
    }
    return null;
  }

  /// The name of the user [authorId] in the notice body [body]: the text of the first link to that user's space
  /// (`home.php?mod=space&uid=N`), which is how every notice of a user names its author.
  ///
  /// Null for a system notice (author 0), an unknown author or when no such link is there: other links of the body
  /// name other users (the rater of a batch rate, the member a rate track is about) and are never taken.
  static String? parseAuthorName(uh.Element? body, int? authorId) {
    if (body == null || authorId == null || authorId <= 0) {
      return null;
    }
    for (final a in body.querySelectorAll('a[href]')) {
      final href = a.attributes['href'];
      // A link with `do=` is a page of the space (the wall of a wall notice), not the user.
      if (uidOfProfileUrl(href) != authorId || href!.contains('do=')) {
        continue;
      }
      final name = a.innerText.trim();
      if (name.isNotEmpty) {
        return name;
      }
    }
    return null;
  }

  /// Convert a `<dl>` notice node in the notice page into [NoticeV2].
  ///
  /// Return null if any of id, time or body not found.
  static NoticeV2? toV2(uh.Element element) {
    final id = parseNoticeId(element);
    final time = parseNoticeTime(element);
    final data = buildBodyHtml(element);
    if (id == null || time == null || data == null) {
      talker.error('failed to build notice v2: id=$id, time=$time, hasData=${data != null}');
      return null;
    }
    final alreadyRead = !isUnreadNoticeNode(element);
    final target = parseIgnoreTarget(element);
    return NoticeV2(
      id: id,
      timestamp: time.millisecondsSinceEpoch ~/ 1000,
      data: data,
      alreadyRead: alreadyRead,
      ignoreType: target?.type,
      authorId: target?.authorId,
      author: parseAuthorName(element.querySelector('dd.ntc_body'), target?.authorId),
    );
  }

  /// Convert a notice of the `notify` answer of the forum's app API (plugin 1.9.0) into [NoticeV2], the same as
  /// [toV2] gives for that notice on the notice page.
  ///
  /// The answer's `note` is the html the notice page prints in `dd.ntc_body` as it is, and the page prints the ignore
  /// link from the notice's `authorid` and `type`. Both are put in a notice node of the same shape and read by the
  /// same parsers ([buildBodyHtml], [parseIgnoreTarget]): the body gets the same absolute urls and image sources, a
  /// system notice (author 0) the same target. The time is the one the page path reads ([apiTimeOf], with the
  /// [timeOffset] of the answer). Unread is the answer's `new`. Return null if id, time or note is missing.
  static NoticeV2? toV2FromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final id = json['id'];
    final dateline = json['dateline'];
    final note = json['note'];
    if (id is! int || dateline is! int || note is! String) {
      talker.error('failed to build notice v2 from the app api: id=$id, dateline=$dateline, hasNote=${note is String}');
      return null;
    }
    final authorId = json['authorid'] is int ? json['authorid'] : '';
    final type = json['type'] is String ? json['type'] : '';
    // The markup of the notice page (`template/default/home/space_notice.php`): the template compiler escapes the `&`
    // of the link, the values are printed as they are.
    const ignore = 'home.php?mod=spacecp&amp;ac=common&amp;op=ignore';
    final ignoreUrl = '$ignore&amp;authorid=$authorId&amp;type=$type&amp;handlekey=noticeignore';
    final element = parseHtmlDocument(
      '<html><body><div class="nts"><dl class="cl" notice="$id" id="notice_$id"><dt><a class="d b" '
      'href="$ignoreUrl" id="a_note_$id">屏蔽</a></dt><dd class="ntc_body">$note</dd></dl></div></body></html>',
    ).querySelector('div.nts > dl');
    final data = element == null ? null : buildBodyHtml(element);
    if (element == null || data == null) {
      talker.error('failed to build notice v2 from the app api: no body for notice $id');
      return null;
    }
    final target = parseIgnoreTarget(element);
    final author = json['author'];
    final fromId = json['from_id'];
    final fromIdType = json['from_idtype'];
    return NoticeV2(
      id: id,
      timestamp: apiTimeOf(dateline, timeOffset),
      data: data,
      alreadyRead: json['new'] == 0,
      ignoreType: target?.type,
      authorId: target?.authorId,
      // The name of the author's link in the body first, as the notice page path reads it: the forum writes the
      // `author` column with the name of whoever made the request, which is not always the author (a reply held for
      // moderation is announced by the moderator's request, `authorid` is still the replier). The column is only
      // taken when the body links no such user; a system notice (author 0) has none.
      author:
          parseAuthorName(element.querySelector('dd.ntc_body'), target?.authorId) ??
          (author is String && author.trim().isNotEmpty && (target?.authorId ?? 0) > 0 ? author.trim() : null),
      fromId: fromId is int && fromId > 0 ? fromId : null,
      fromIdType: fromIdType is String && fromIdType.isNotEmpty ? fromIdType : null,
    );
  }

  /// Build a [Notice] from html node [element] :
  /// div#ct > div.mn > div.bm.bw0 > div.xld.xlda > div.nts > dl (Discuz X5)
  /// div#ct > div.mn > div.bm.bw0 > div.xld.xlda > div.nts > div.cl (Discuz X3)
  ///
  /// This css selector may work in all web page styles.
  static Notice? fromClNode(uh.Element element) {
    final userAvatarUrl = _imgUrl(element.querySelector('dd.avt > a > img'));
    var userSpaceUrl = element.querySelector('dd.avt > a')?.firstHref()?.unescapeHtml()?.prependHost();

    final noticeNode = element.querySelector('dt > span > span') ?? element.querySelector('dt > span');
    final noticeTime = parseNoticeTime(element);
    final noticeTimeString = noticeNode?.firstEndDeepText();

    String? score;
    String? quotedMessage;
    String? taskId;

    // score:
    // <dd class="ntc_body" style="">
    //   您在主题
    //   <a href="...mod=redirect&goto=findpost&pid=xxx&ptid=&&&">${THREAD_TITLE}</a>
    //   的帖子被
    //   <a hrefe="...mod=userspace&uid=xxx">${USERNAME}</a>
    //   评价 xxx +xx
    //   <div class="quote">
    //     <blockquote>${REASON}</blockquote>
    //   </div>
    // </dd>
    //
    // mention:
    // <dd class="ntc_body" style="">
    //   您好！xxx邀请（在帖子中提到了您），具体内容（
    //   <a class="lit" href="...mod=redirecet&goto=findpost&pid=xxx&ptd=xxx">查看更多内容</a>
    //   ）
    //   <blockquote>${POST_DATA}</blockquote>
    //   您也可以直接回复：
    //   <a class="lit" href="...mode=post&action=reply&tid=xxx&repquote=xxx"></a>
    // </dd>
    //
    // batchRate:
    // <dd class="ntc_body" style="">
    //   您在主题 <a href="" target="_blank"> $ThreadTitle</a> 的帖子被 <a href="$UserSpace" target="_blank">$Username</a> 评分 $rate<br>
    //   <b>执行者：</b><a href="$UserSpace" target="_blank">$Username</a><br><b>理由：</b>$Reason<br><b>任务ID：</b>TaskID
    // </dd>
    final quoteNode = element.querySelector('dd.ntc_body > div.quote');
    final mentionNode = element.querySelector('dd.ntc_body > blockquote');
    final litNode = element.querySelector('dd.ntc_body > a.lit');
    late final NoticeType noticeType;
    if (quoteNode != null) {
      noticeType = NoticeType.rate;
      final n = element.querySelector('dd.ntc_body');
      score = n?.nodes[n.nodes.length - 2].text?.trim().replaceFirst('评分 ', '');
      quotedMessage = quoteNode.innerText;
    } else if (mentionNode != null) {
      noticeType = NoticeType.mention;
    } else if (litNode?.attributes['href']?.contains('&tid=') ?? false) {
      noticeType = NoticeType.invite;
    } else if (element.querySelectorAll('dd.ntc_body > a').length == 1 &&
        (element.querySelector('dd.ntc_body')?.innerText.contains('好友') ?? false)) {
      noticeType = NoticeType.newFriend;
    } else if (element.querySelectorAll('dd.ntc_body > b').lastOrNull?.innerText.contains('任务ID') ?? false) {
      noticeType = NoticeType.batchRate;
    } else {
      noticeType = NoticeType.reply;
    }

    String? username;
    String? noticeThreadUrl;
    String? noticeThreadTitle;
    String? redirectUrl;

    final a1Node = element.querySelector('dd.ntc_body > a:nth-child(1)');
    final a2Node = element.querySelector('dd.ntc_body > a:nth-child(2)');
    if (noticeType == NoticeType.reply || noticeType == NoticeType.invite) {
      username = a1Node?.firstEndDeepText();
      noticeThreadUrl = a2Node?.firstHref()?.unescapeHtml()?.prependHost();
      noticeThreadTitle = a2Node?.firstEndDeepText();
      redirectUrl = element.querySelector('dd.ntc_body > a:nth-child(3)')?.firstHref()?.prependHost();
    } else if (noticeType == NoticeType.mention) {
      final n = element.querySelector('dd.ntc_body')?.nodes.firstOrNull?.text?.trim();
      const usernameBeginOffset = 3;
      final usernameEndOffset = n?.indexOf('邀请');
      username = usernameEndOffset == null ? '' : n?.substring(usernameBeginOffset, usernameEndOffset);
      redirectUrl = a1Node?.firstHref()?.prependHost();
      quotedMessage = mentionNode!.firstEndDeepText()?.trim();
    } else if (noticeType == NoticeType.newFriend) {
      username = a1Node?.firstEndDeepText();
      userSpaceUrl = a1Node?.attributes['href']?.unescapeHtml()?.prependHost();
    } else if (noticeType == NoticeType.batchRate) {
      noticeThreadTitle = a1Node?.firstEndDeepText();
      redirectUrl = a1Node?.firstHref()?.prependHost();
      // Here we should use `:last-of-type` but dart html package does not
      // support it, and we also dont want to use `querySelectorAll.lastOrNull`.
      //
      // Assume the user node is always the 5th child.
      final a3Node = element.querySelector('dd.ntc_body > a:nth-child(5)');
      userSpaceUrl = a3Node?.firstHref()?.unescapeHtml()?.prependHost();
      username = a3Node?.firstEndDeepText();
      final n = element.querySelector('dd.ntc_body');
      score = n?.nodes.elementAtOrNull(4)?.text?.trim().replaceFirst('评分 ', '');
      taskId = n?.nodes.lastOrNull?.text?.trim();
      final bList = n?.querySelectorAll('b');
      if (bList?.length == 3) {
        quotedMessage = bList!.elementAt(1).nextNode?.text;
      }
    } else {
      noticeThreadTitle = a1Node?.firstEndDeepText();
      redirectUrl = a1Node?.firstHref()?.prependHost();
      // Fix user space url here.
      userSpaceUrl = a2Node?.firstHref()?.unescapeHtml()?.prependHost();
      username = a2Node?.firstEndDeepText();
    }

    final ignoreCount = element
        .querySelector('dd.xg1.xw0')
        ?.firstEndDeepText()
        ?.split(' ')
        .elementAtOrNull(1)
        ?.parseToInt();

    // Validate
    if (noticeType == NoticeType.mention) {
      if (username == null || userSpaceUrl == null || redirectUrl == null) {
        talker.error(
          'failed to parse mention notice: hasUsername=${username != null}, hasUserSpaceUrl=${userSpaceUrl != null}, '
          '$noticeTime, $redirectUrl',
        );
        return null;
      }
    } else if (noticeType == NoticeType.newFriend) {
      if (username == null || userSpaceUrl == null) {
        talker.error(
          'failed to parse new friend notice: '
          'hasUsername=${username != null}, hasUserSpaceUrl=${userSpaceUrl != null}',
        );
        return null;
      }
    } else if (noticeType == NoticeType.batchRate) {
      if (username == null || userSpaceUrl == null || taskId == null) {
        talker.error(
          'failed to parse batch rate notice: '
          'hasUsername=${username != null}, hasUserSpaceUrl=${userSpaceUrl != null}, $taskId',
        );
        return null;
      }
    } else if (username == null ||
        userSpaceUrl == null ||
        noticeTime == null ||
        noticeThreadTitle == null ||
        redirectUrl == null) {
      talker.error(
        'failed to parse $noticeType notice: hasUsername=${username != null}, hasUserSpaceUrl=${userSpaceUrl != null}, '
        '$noticeTime, $noticeThreadUrl, $noticeThreadTitle, $redirectUrl',
      );
      return null;
    }

    final ignoreTarget = parseIgnoreTarget(element);
    return Notice(
      ignoreType: ignoreTarget?.type,
      authorId: ignoreTarget?.authorId,
      userAvatarUrl: userAvatarUrl,
      noticeTime: noticeTime,
      noticeTimeString: noticeTimeString ?? '',
      userSpaceUrl: userSpaceUrl,
      username: username,
      noticeThreadUrl: noticeThreadUrl,
      noticeThreadTitle: noticeThreadTitle,
      redirectUrl: redirectUrl,
      ignoreCount: ignoreCount,
      noticeType: noticeType,
      score: score,
      quotedMessage: quotedMessage,
      taskId: taskId,
    );
  }
}

/// The time (seconds) of a notification of the forum's app API that carries [seconds] (the real time) for a member
/// whose times the forum shows with an offset of [offsetHours] (`timeoffset` of the answer), the same number the web
/// page path reads for it.
///
/// The pages show a time as the member's wall clock to the minute (`Y-n-j H:i`), and the page parsers read that text
/// as the device's local time (`parseToDateTimeUtc8`, which does not apply +8: a bug of the page path, left as it is
/// here). This takes the same wall clock from [seconds] and [offsetHours] and reads it the same way, so a notice, a
/// conversation or a broadcast message has the same time whichever path fetched it, whatever the device's zone: the
/// stored copies are reconciled by time (a newer copy is a new event, unread again; an older one is dropped as
/// stale), and a copy the API gives must not be "newer" or "older" than the copy a fetch that falls back to the pages
/// (an older plugin, an answer refused as too soon) reads. It is the real time to the minute when the device's zone
/// is the member's offset, as on most devices. The bound of the next fetch is a whole minute (`nextFetchBound`).
int apiTimeOf(int seconds, num offsetHours) {
  final wall = DateTime.fromMillisecondsSinceEpoch((seconds + (offsetHours * 3600).round()) * 1000, isUtc: true);
  return DateTime(wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch ~/ 1000;
}

/// Get the image url of an `<img>` node, lazy loaded images use `data-src`.
String? _imgUrl(uh.Element? element) {
  if (element == null) {
    return null;
  }
  final dataSrc = element.attributes['data-src'];
  if (dataSrc != null && dataSrc.isNotEmpty) {
    return dataSrc.startsWith('http') ? dataSrc : '$baseUrl/${dataSrc.replaceFirst('./', '')}';
  }
  return element.imageUrl();
}
