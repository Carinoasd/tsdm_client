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

/// Where the question for the form of the forms plugin stands, for a new ordinary thread written with the post form
/// of the forum's app API ([PostEditState.formPost]).
@MappableEnum()
enum FormPostQuery {
  /// Nothing to ask: the form is there, the forum has none for the app, or it was never asked for.
  settled,

  /// The plugin did not answer ([FormPostUnanswered]), or the forum refused a thread for lack of a form the editor has
  /// not got: the forum may have a form. The forum's editor is used meanwhile and the form may be asked for again
  /// ([ThreadPubFormPostRequested]).
  unanswered,

  /// Asked again, not answered yet: nothing is sent meanwhile.
  asking,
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
    this.ownThreadsChecked = false,
    this.foundInOwnThreads = false,
    this.notice,
    this.formPost,
    this.formPostQuery = FormPostQuery.settled,
    this.formPostRefusal,
  });

  /// The form of the forms plugin for this new thread (`formpost`, plugin 2.9.0): its templates, its tags; null when
  /// the forum has none for the app (the forum's editor alone), or did not tell ([formPostQuery]).
  final FormPostDefinition? formPost;

  /// Whether [formPost] is still an open question.
  final FormPostQuery formPostQuery;

  /// What the forms plugin said when it refused the form asked again ([ThreadPubFormPostRequested]: the session
  /// ended, the member may not post here), null otherwise.
  final String? formPostRefusal;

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

  /// A new thread [maybeSent], and the account's own threads were read for it: none of them is the thread (not
  /// posted, or not listed yet: the forum not done with it). False when they could not be read.
  final bool ownThreadsChecked;

  /// A new thread sent with no answer telling whether the forum took it, then found among the account's own threads
  /// ([PostEditStatus.success], [redirectTid] the thread found).
  final bool foundInOwnThreads;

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
