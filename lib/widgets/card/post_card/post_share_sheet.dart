part of 'post_card.dart';

/// The ways to share and copy a floor, on a sheet of their own.
extension _PostCardShareSheet on _PostCardState {
  /// Ask which way to share or copy the floor; null when the sheet was dismissed.
  ///
  /// The ways of the icon row need the floor's link; the copies need its content or id only, so a floor without a
  /// link has them too. The text to select and copy is in the floor's menu itself.
  Future<_PostCardActions?> _pickShareAction(BuildContext context) {
    final linked = widget.post.shareLink != null;
    return showActionSheet<_PostCardActions>(
      context: context,
      title: context.t.postCard.shareAndCopy,
      primary: [
        if (linked) ...[
          ActionSheetItem(value: _PostCardActions.share, icon: Symbols.share_rounded, label: context.t.postCard.share),
          ActionSheetItem(
            value: _PostCardActions.shareAsImage,
            icon: Symbols.image_rounded,
            label: context.t.postCard.shareAsImage,
          ),
          ActionSheetItem(
            value: _PostCardActions.openInBrowser,
            icon: Symbols.open_in_browser_rounded,
            label: context.t.postCard.openInBrowser,
          ),
        ],
      ],
      secondary: [
        ActionSheetItem(
          value: _PostCardActions.copyAsPlainText,
          icon: Symbols.notes_rounded,
          label: context.t.threadExport.copyPlain,
        ),
        ActionSheetItem(
          value: _PostCardActions.copyAsMarkdown,
          icon: Symbols.code_rounded,
          label: context.t.threadExport.copyMarkdown,
        ),
        if (_netdiskLinks().isNotEmpty)
          ActionSheetItem(
            value: _PostCardActions.copyNetdisk,
            icon: Symbols.cloud_download_rounded,
            label: context.t.netdisk.copyAll,
          ),
        if (galleryImagesOfPost(widget.post).isNotEmpty)
          ActionSheetItem(
            value: _PostCardActions.saveImages,
            icon: Symbols.download_for_offline_rounded,
            label: context.t.imageBottomSheet.saveAllImages,
          ),
        ActionSheetItem(
          value: _PostCardActions.copyPid,
          icon: Symbols.numbers_rounded,
          label: context.t.postCard.copyPid(pid: widget.post.postID),
        ),
      ],
    );
  }
}
