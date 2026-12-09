part of 'post_edit_bloc.dart';

/// Status of editing a post.
@MappableEnum()
enum PostEditStatus {
  /// Initial.
  initial,

  /// Loading data.
  loading,

  /// Failed to load data.
  failedToLoad,

  /// Authentication changed; the old private form is no longer usable.
  identityChanged,

  /// Structured editor data requires the website editor.
  unsupported,

  /// The forum asks this account for a captcha or a security question to post here, which only the website shows:
  /// continue there, nothing is posted from the app.
  verificationRequired,

  /// Waiting for user to edit.
  editing,

  /// Uploading data.
  uploading,

  /// Failed to load data.
  failedToUpload,

  /// Post edit result success.
  success,

  /// The forum took the edits of a draft the member asked to publish, but keeps the thread a draft (a scheduled
  /// publication, a plugin): it was not published (plugin 2.9.0, the thread checked after posting).
  stillDraft,

  /// Server accepted the content, but it could not be confirmed as a private draft.
  draftUnconfirmed,

  /// A new thread posted to be published later ([PostFormEdits.cronPublish]): the forum keeps it a draft until then
  /// (the thread checked after posting).
  scheduled,
}

/// State of mappable.
@MappableClass()
final class PostEditState with PostEditStateMappable {
  /// Constructor.
  const PostEditState({
    this.status = PostEditStatus.initial,
    this.forumName,
    this.content,
    this.errorText,
    this.threadPublishInfo,
    this.redirectTid,
    this.needsBrowser = false,
    this.secCheck,
    this.wrongAnswer = false,
    this.maybeSent = false,
    this.notice,
    this.formPost,
  });

  /// The form of the forms plugin for this new thread (`formpost`, plugin 2.9.0): its templates, its tags; null when
  /// the forum has none for the app (the forum's editor alone).
  final FormPostDefinition? formPost;

  /// What the forum said after it took the new thread ([PostEditStatus.success] without [redirectTid]: a red packet
  /// thread whose packet was not made), null otherwise.
  final String? notice;

  /// Status.
  final PostEditStatus status;

  /// Forum name as hint when publishing thread.
  final String? forumName;

  /// Post content.
  final PostEditContent? content;

  /// Error text html element.
  ///
  /// Use this to show the error message: the forum's reason a post was refused ([PostEditStatus.failedToUpload]), or
  /// the forum's message shown instead of the form ([PostEditStatus.failedToLoad], plugin 2.9.0).
  final String? errorText;

  /// Information used in publishing thread.
  final ThreadPublishInfo? threadPublishInfo;

  /// Thread id of new published thread after publish succeeded.
  ///
  /// Redirect to this page.
  final String? redirectTid;

  /// The forum refused the post because it asks for a captcha or a security question the app cannot show
  /// ([PostEditStatus.failedToUpload]): nothing was posted, the content stays to continue on the website.
  final bool needsBrowser;

  /// The forum refused the post for the captcha or the security question it asks ([PostEditStatus.failedToUpload]):
  /// what to answer before posting again (the editor asks the user and sends again). Null otherwise.
  final SecCheck? secCheck;

  /// The answers sent last were not taken ([secCheck]).
  final bool wrongAnswer;

  /// The post failed after the request left ([PostEditStatus.failedToUpload]): the forum may have taken it.
  final bool maybeSent;

  /// Whether the refusal is better answered on the website ([PostEditStatus.failedToUpload]): a captcha the app cannot
  /// show ([needsBrowser]), or the forum's reason while the form carries fields of other plugins the editor does not
  /// show and posts as served — a forum's required tag left empty on a new thread ("本版发帖要填写分类标签…"), or a
  /// forum whose forms plugin requires its form, which the app cannot write in (a plugin before 2.9.0,
  /// [isFormPostRequiredRefusal]); not the forum's interval between two posts, which the editor counts down itself.
  bool get offersBrowser =>
      needsBrowser ||
      (status == PostEditStatus.failedToUpload &&
          (errorText?.isNotEmpty ?? false) &&
          floodControlSeconds(errorText) == null &&
          ((content?.form?.hookFields.isNotEmpty ?? false) || isFormPostRequiredRefusal(errorText)));
}
