import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/friend/models/models.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/html/adaptive_color.dart';
import 'package:tsdm_client/utils/html/css_parser.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';
import 'package:tsdm_client/widgets/heroes.dart';

/// Card of one friend: avatar, colored username, user group and credits, and a button to message this user.
///
/// Tapping the card opens the user's profile page. With [visitor] the card is a row of the visitors list: the time of
/// the visit under the name, no message button. [online] marks the avatar of a member online now, [invisible] the
/// name of one online invisibly (shown to the forum's administrators and super moderators only).
class FriendCard extends StatelessWidget {
  /// Constructor.
  const FriendCard(this.friend, {this.visitor = false, this.online = false, this.invisible = false, super.key});

  /// Whether the card shows a visitor.
  final bool visitor;

  /// The member is online now.
  final bool online;

  /// The member is online invisibly.
  final bool invisible;

  /// Friend to show.
  final Friend friend;

  static const _avatarRadius = 22.0;
  static const _groupIconHeight = 18.0;

  /// Forum colors (e.g. `Red`, `blue`) are chosen for the light web page; in dark mode they are adapted the same way
  /// the post renderer does.
  Color? _color(BuildContext context, String? cssColor) {
    final color = cssColor == null ? null : parseCssString('color:$cssColor')?.color;
    if (color == null) {
      return null;
    }
    return Theme.of(context).brightness == Brightness.dark ? color.adaptiveDark() : color;
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.friendPage;
    final theme = Theme.of(context);
    final secondaryStyle = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final groupName = friend.groupName;
    final groupIconUrl = friend.groupIconUrl;
    final credits = friend.credits;
    final visitTime = friend.visitedAt?.yyyyMMDDHHMM() ?? friend.visitedText;

    return AppSurface(
      padding: edgeInsetsL12T12R12B12,
      onTap: () async => context.pushNamed(ScreenPaths.profile, queryParameters: {'uid': friend.uid}),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              HeroUserAvatar(
                username: friend.username,
                avatarUrl: friend.avatarUrl,
                minRadius: _avatarRadius,
                maxRadius: _avatarRadius,
                disableHero: true,
              ),
              if (online)
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Tooltip(
                    message: context.t.profilePage.online,
                    child: Container(
                      key: const ValueKey('friend-online-dot'),
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.brightness == Brightness.dark ? Colors.green[400] : Colors.green[700],
                        border: Border.all(color: theme.colorScheme.surface, width: 2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        friend.username,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: _color(context, friend.nameColor),
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (invisible) ...[
                      sizedBoxW4H4,
                      Tooltip(
                        message: tr.online.invisible,
                        child: Icon(
                          Icons.visibility_off_outlined,
                          key: const ValueKey('friend-invisible'),
                          size: 16,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                if (visitor) ...[
                  if (visitTime != null) ...[sizedBoxW4H4, Text(visitTime, style: secondaryStyle)],
                ] else ...[
                  sizedBoxW4H4,
                  // Group and credits; a long group name pushes the credits to the next line instead of being cut.
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (groupIconUrl != null || groupName != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (groupIconUrl != null) ...[
                              CachedImage(groupIconUrl, height: _groupIconHeight, maxWidth: 64),
                              sizedBoxW4H4,
                            ],
                            if (groupName != null)
                              Flexible(
                                child: Text(
                                  context.displayText(groupName),
                                  style: secondaryStyle?.copyWith(
                                    color: _color(context, friend.groupColor) ?? secondaryStyle.color,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                      // The last activity the web page of the members online prints (no group there).
                      if (visitTime != null) Text(visitTime, style: secondaryStyle),
                      if (credits != null)
                        AppInfoPill(
                          icon: Icons.stars_outlined,
                          label: tr.credits(count: credits),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (!visitor) ...[
            sizedBoxW8H8,
            IconButton.filledTonal(
              icon: const Icon(Icons.email_outlined),
              tooltip: tr.sendMessage,
              style: IconButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(appInnerRadius)),
              ),
              onPressed: () async => context.pushNamed(
                ScreenPaths.chat,
                pathParameters: {'uid': friend.uid},
                extra: <String, dynamic>{'username': friend.username},
              ),
            ),
          ],
        ],
      ),
    );
  }
}
