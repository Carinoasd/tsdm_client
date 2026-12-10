import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_last_values_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/models/special_thread_form.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/repository/sec_check_repository.dart';
import 'package:tsdm_client/features/post/utils/edit_attachments.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/utils/verification.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/logger.dart';

part 'post_edit_bloc.mapper.dart';

part 'post_edit_event.dart';

part 'post_edit_state.dart';

/// Emitter for post edit.
typedef _Emit = Emitter<PostEditState>;

/// Bloc of editing a post.
final class PostEditBloc extends Bloc<PostEditEvent, PostEditState> with LoggerMixin {
  /// Constructor.
  ///
  /// [formPostRepository] asks the forum for the form of its forms plugin when a new ordinary thread is written; none
  /// leaves every new thread to the forum's editor.
  PostEditBloc({
    required PostEditRepository postEditRepository,
    Stream<AuthStatus>? authenticationChanges,
    FormPostRepository? formPostRepository,
  }) : _repo = postEditRepository,
       _formRepo = formPostRepository,
       super(const PostEditState()) {
    on<PostEditLoadDataRequested>(_onPostEditLoadDataRequested);
    on<PostEditCompleteEditRequested>(_sending(_onPostEditCompleteEditRequested));
    on<ThreadPubFetchInfoRequested>((event, emit) => _onFetchNewThreadInfo(event.fid, emit, kind: event.kind));
    on<ThreadPubFormPostRequested>(_onFormPostRequested);
    on<ThreadPubPostThread>(_sending(_onPostNewThread));
    on<PostEditIdentityChanged>((event, emit) => emit(const PostEditState(status: PostEditStatus.identityChanged)));
    on<PostEditAttachmentDeleted>(_onAttachmentDeleted);
    _authenticationSubscription = authenticationChanges?.listen((status) {
      if (status is AuthStatusAuthed && _repo.belongsTo(status.userInfo.uid)) return;
      if ((status is AuthStatusLoading || status is AuthStatusUnknown) && _repo.isCurrent) return;
      _repo.invalidate();
      add(const PostEditIdentityChanged());
    });
  }

  static final _tidRe = RegExp(r'tid=(?<tid>\d+)');

  final PostEditRepository _repo;
  final FormPostRepository? _formRepo;
  StreamSubscription<AuthStatus>? _authenticationSubscription;
  bool _submitting = false;

  /// The loaded form can only be used by its original account. Not while the form of the forms plugin is asked again
  /// ([FormPostQuery.asking]): its answer decides what the thread is sent with.
  bool get canSubmit =>
      _repo.isCurrent &&
      !_submitting &&
      state.content != null &&
      state.formPostQuery != FormPostQuery.asking &&
      (state.status == PostEditStatus.editing || state.status == PostEditStatus.failedToUpload);

  @override
  Future<void> close() async {
    await _authenticationSubscription?.cancel();
    return super.close();
  }

  bool _active(_Emit emit) {
    if (emit.isDone) return false;
    if (_repo.isCurrent) return true;
    emit(const PostEditState(status: PostEditStatus.identityChanged));
    return false;
  }

  /// The forum deleted an attachment of the edited post: the form left as the website's edit page leaves it
  /// ([editFormWithoutAttachment]), so saving the edit updates the post's attachment mark. Taken while the edit is
  /// being sent as well: the form sent already is not changed, the one kept for another try is.
  void _onAttachmentDeleted(PostEditAttachmentDeleted event, _Emit emit) {
    final content = state.content;
    if (content == null || !_active(emit)) return;
    final json = content.postForm;
    emit(
      state.copyWith(
        content: content.copyWith(
          delattachop: '1',
          postForm: json == null ? null : editFormWithoutAttachment(json, event.aid),
        ),
      ),
    );
  }

  Future<void> _onPostEditLoadDataRequested(PostEditLoadDataRequested event, _Emit emit) async {
    if (!_active(emit) || _submitting) return;
    emit(state.copyWith(status: PostEditStatus.loading, notice: null));
    final answer = await _repo.fetchForm(event.editUrl).run();
    if (!_active(emit)) return;
    _onFormLoaded(answer, emit, action: 'edit');
  }

  /// Take the post form [answer] of an edit or a new thread ([action] `edit` or `newthread`) into the editor.
  ///
  /// The web page is read as it always was ([PostEditContent.supportsDocument], [PostEditContent.fromDocument]), the
  /// post form of the forum's app API (plugin 2.9.0) from its fields ([PostForm.editorSupport],
  /// [PostEditContent.fromPostForm]); the forum's message instead of the form is a failure with its text. Either way
  /// a form asking for a captcha or a security question is edited here when it tells their ids
  /// ([PostEditContent.secCheck]: the page asks the user before sending), else it goes to the website before anything
  /// is typed ([PostEditStatus.verificationRequired]).
  ///
  /// [formPost] is what the forms plugin said of the forum of a new ordinary thread: its form goes with the post form
  /// of the app API ([PostEditState.formPost]) when the editor takes that one. Its refusal for a session that ended
  /// (`login`) is a failed load with its words; any other refusal is no form: the forum's own form decides (`perm` is the
  /// plugin's own reading of the permission to post, which the forum's form answers itself). No answer
  /// ([FormPostUnanswered]) opens the forum's editor all the same and leaves the question open
  /// ([FormPostQuery.unanswered]); not on the web page, which cannot post the plugin's form.
  void _onFormLoaded(
    Either<AppException, PostEditFormAnswer> answer,
    _Emit emit, {
    required String action,
    FormPostProbe? formPost,
  }) {
    if (formPost case FormPostRefused(code: 'login', :final message) when answer.isRight()) {
      emit(state.copyWith(status: PostEditStatus.failedToLoad, errorText: message.isEmpty ? null : message));
      return;
    }
    final definition = switch (formPost) {
      FormPostAvailable(:final definition) when definition.isUsed => definition,
      _ => null,
    };
    switch (answer) {
      case Left():
        emit(state.copyWith(status: PostEditStatus.failedToLoad, errorText: null));
      case Right(value: PostEditFormRefused(:final message)):
        emit(state.copyWith(status: PostEditStatus.failedToLoad, errorText: message.isEmpty ? null : message));
      case Right(value: PostEditFormPage(:final document)):
        SecCheck? check;
        if (documentAsksVerification(document)) {
          check = SecCheck.fromElement(document.querySelector('form#postform') ?? document.querySelector('#ct'));
          if (check == null) {
            emit(const PostEditState(status: PostEditStatus.verificationRequired));
            return;
          }
        }
        if (!PostEditContent.supportsDocument(document)) {
          emit(const PostEditState(status: PostEditStatus.unsupported));
          return;
        }
        final content = PostEditContent.fromDocument(document, requireThreadInfo: action == 'edit')?.copyWith(
          secCheck: check,
        );
        if (content == null) {
          error('failed to build edit content');
          emit(state.copyWith(status: PostEditStatus.failedToLoad));
          return;
        }
        emit(
          state.copyWith(
            status: PostEditStatus.editing,
            content: content,
            forumName: document
                .querySelectorAll(
                  action == 'edit' ? 'div#pt > div.z > a[href*="fid="]' : 'div#pt > div.z > a[href*="&fid="]',
                )
                .lastOrNull
                ?.text,
          ),
        );
      case Right(value: PostEditFormApi(form: final served)):
        var form = served;
        // The tags of the forms plugin are fields of the web page too (hook_fields): when the page did not give them,
        // the form of the plugin draws them and posts them itself.
        if (definition?.bookTag case final tag?
            when form.hookValues == null && form.hookFields.isNotEmpty && form.hookFields.every(tag.names.contains)) {
          form = form.withHookValues(const []);
        }
        switch (form.editorSupport(action)) {
          case PostFormSupport.verification:
            emit(const PostEditState(status: PostEditStatus.verificationRequired));
            return;
          case PostFormSupport.unsupported:
            emit(const PostEditState(status: PostEditStatus.unsupported));
            return;
          case PostFormSupport.supported:
            break;
        }
        final content = PostEditContent.fromPostForm(form);
        if (content == null) {
          emit(state.copyWith(status: PostEditStatus.failedToLoad));
          return;
        }
        // Only for an ordinary thread: a special thread has its own fields.
        final ordinary = form.special == 0 && !form.isHongbao;
        emit(
          state.copyWith(
            status: PostEditStatus.editing,
            content: content,
            forumName: form.forumName,
            formPost: ordinary ? definition : null,
            formPostQuery: ordinary && formPost is FormPostUnanswered
                ? FormPostQuery.unanswered
                : FormPostQuery.settled,
          ),
        );
    }
  }

  /// [handler] sending the content, its unexpected failure (an exception, not a failed request) made a failed upload:
  /// the page stayed "uploading" for good, and leaving it was refused while sending.
  EventHandler<E, PostEditState> _sending<E extends PostEditEvent>(EventHandler<E, PostEditState> handler) =>
      (event, emit) async {
        try {
          await handler(event, emit);
        } on Object catch (e, st) {
          handleRaw(e, st);
          final wasSending = _submitting;
          _submitting = false;
          if (wasSending && _active(emit)) {
            emit(
              state.copyWith(
                status: PostEditStatus.failedToUpload,
                errorText: null,
                needsBrowser: false,
                secCheck: null,
                wrongAnswer: false,
              ),
            );
          }
        }
      };

  Future<void> _onPostEditCompleteEditRequested(PostEditCompleteEditRequested event, _Emit emit) async {
    if (!canSubmit || !_active(emit)) return;
    if (event.save == '1' && !state.content!.canSaveDraft) return;
    _submitting = true;
    emit(state.copyWith(status: PostEditStatus.uploading));
    final form = state.content!.form;
    final result = form != null
        ? (await _repo
                  .submitForm(
                    form,
                    PostFormEdits(
                      message: event.data,
                      subject: event.threadTitle,
                      typeId: event.threadType?.typeID,
                      perm: event.perm,
                      price: event.price,
                      options: {for (final option in event.options) option.name: option.checked},
                      save: event.save,
                      attachNew: event.attachNew,
                      rewardPrice: event.rewardPrice,
                      activity: event.activity,
                      debate: event.debate,
                      poll: event.poll,
                    ),
                    expectedTid: event.tid,
                  )
                  .run())
              .map((_) {})
        : await _repo
              .postEditedContent(
                formHash: event.formHash,
                postTime: event.postTime,
                delattachop: event.delattachop,
                wysiwyg: event.wysiwyg,
                fid: event.fid,
                tid: event.tid,
                pid: event.pid,
                page: event.page,
                threadType: event.threadType?.typeID,
                threadTitle: event.threadTitle,
                data: event.data,
                save: event.save,
                perm: event.perm,
                price: event.price,
                tags: state.content!.tags,
                options: Map.fromEntries(
                  event.options.where((e) => !e.disabled && e.checked).map((e) => MapEntry(e.name, e.value)),
                ),
              )
              .run();
    switch (result) {
      case Right():
        // Taken: whatever the page does now (it may be gone), the local draft goes.
        _taken(event.draftKey);
      case Left(:final value):
        _markMaybeSent(value, event.draftKey);
    }
    if (!_active(emit)) {
      _submitting = false;
      return;
    }
    if (result.isLeft()) {
      final error = result.unwrapErr();
      _submitting = false;
      emit(_uploadFailed(error));
      return;
    }
    final threadUrl = '$baseUrl/forum.php?mod=viewthread&tid=${event.tid}';
    final confirmed = event.save != '1' || await _repo.confirmsDraft(threadUrl);
    // A draft published from a post form of the app API (its first post: the thread itself): the forum may keep it a
    // draft (a scheduled publication, a plugin) although it took the edits; the thread tells. A reply edited in one's
    // own draft thread publishes nothing.
    final stillDraft =
        event.save != '1' &&
        (form?.first ?? false) &&
        (form?.isDraftThread ?? false) &&
        await _repo.confirmsDraft(threadUrl);
    _submitting = false;
    if (_active(emit)) {
      emit(
        state.copyWith(
          status: stillDraft
              ? PostEditStatus.stillDraft
              : (confirmed ? PostEditStatus.success : PostEditStatus.draftUnconfirmed),
          redirectTid: event.tid,
          needsBrowser: false,
        ),
      );
    }
  }

  Future<void> _onFetchNewThreadInfo(String fid, _Emit emit, {ThreadKind kind = ThreadKind.normal}) async {
    if (!_active(emit) || _submitting) return;
    emit(state.copyWith(status: PostEditStatus.loading, notice: null));
    // The form of the forms plugin, asked beside the forum's: only for an ordinary thread.
    final formRepo = _formRepo;
    final formPost = kind == ThreadKind.normal && formRepo != null ? _probeFormPost(formRepo, fid) : null;
    final answer = await _repo.prepareForm(fid, kind: kind).run();
    final probe = await formPost;
    if (!_active(emit)) return;
    if (probe == null && formPost != null) {
      // Asked for another account.
      emit(const PostEditState(status: PostEditStatus.identityChanged));
      return;
    }
    _onFormLoaded(answer, emit, action: 'newthread', formPost: probe);
  }

  /// What the forms plugin says of forum [fid], its words in English when the app is; null when the account changed
  /// meanwhile, [FormPostUnanswered] when the question failed.
  Future<FormPostProbe?> _probeFormPost(FormPostRepository repo, String fid) async {
    try {
      return await repo.probe(fid, en: LocaleSettings.currentLocale == AppLocale.en);
    } on IdentityChangedException {
      return null;
    } on Object catch (e, st) {
      handleRaw(e, st);
      return const FormPostUnanswered();
    }
  }

  /// Ask the forms plugin again for the form it did not answer for ([FormPostQuery.unanswered]). The forum's own form
  /// is not loaded again and the status stays: only [PostEditState.formPost] and what is known of it change, so the
  /// editor keeps what was typed and takes the form when it comes.
  ///
  /// No answer again leaves the question open, and so does a refusal for a session that ended (`login`: the member
  /// signs in and asks again). Anything else settles it: the form; no plugin, another refusal or a forum without a
  /// form, where the forum's own form decides as when the editor opened. A refusal is told in the plugin's words
  /// ([PostEditState.formPostRefusal]).
  Future<void> _onFormPostRequested(ThreadPubFormPostRequested event, _Emit emit) async {
    final formRepo = _formRepo;
    if (formRepo == null || state.formPostQuery != FormPostQuery.unanswered || !canSubmit || !_active(emit)) return;
    emit(state.copyWith(formPostQuery: FormPostQuery.asking, formPostRefusal: null));
    final probe = await _probeFormPost(formRepo, event.fid);
    // Another state took over meanwhile (the account changed): its question is not this one.
    if (!_active(emit) || state.formPostQuery != FormPostQuery.asking) return;
    if (probe == null) {
      // Asked for another account.
      emit(const PostEditState(status: PostEditStatus.identityChanged));
      return;
    }
    final refusal = probe is FormPostRefused ? probe : null;
    emit(
      state.copyWith(
        formPost: switch (probe) {
          FormPostAvailable(:final definition) when definition.isUsed => definition,
          _ => null,
        },
        formPostQuery: probe is FormPostUnanswered || refusal?.code == 'login'
            ? FormPostQuery.unanswered
            : FormPostQuery.settled,
        formPostRefusal: refusal == null || refusal.message.isEmpty ? null : refusal.message,
      ),
    );
  }

  /// How long the member waits for the own threads ([PostEditRepository.findPostedThread]) once a new thread was sent
  /// with no answer: the sending may have waited the client's whole minute already. Past it, the result is not known.
  static const _ownThreadsWait = Duration(seconds: 15);

  /// Whether the post may have been taken although [error] came back: the request left and no answer came, or one
  /// that could not be read. A [ThreadPostedWithNoticeException] (the forum took the thread, then a plugin's notice)
  /// must stay true: the local draft kept for it is marked as maybe sent through this.
  static bool _mayHaveSent(AppException error) =>
      error is! PostEditFailedToUploadResult &&
      error is! PostVerificationRequiredException &&
      error is! IdentityChangedException &&
      !isNoNetworkFailure(error);

  /// The local draft of [draftKey] says it may have been sent ([_mayHaveSent]), also for a page closed meanwhile.
  void _markMaybeSent(AppException error, String? draftKey) {
    final uid = _repo.ownerUid;
    final key = draftKey == null ? null : LocalDraftKey.parse(draftKey);
    if (_mayHaveSent(error) && uid != null && key != null) {
      LocalDraftStore.app?.markMaybeSent(uid, key);
    }
  }

  /// The failed upload of [error]: the forum's reason, or what it asks before taking the post ([SecCheck]: the page asks
  /// the user and sends again; none known, the website).
  PostEditState _uploadFailed(AppException error) {
    final errorText = error is PostEditFailedToUploadResult ? error.errorText : null;
    final form = state.content?.form;
    // A new ordinary thread refused for lack of the form of the forms plugin, which the editor has not got (not
    // answered, or taken as absent before): the plugin is there, and its form may be asked for again. Only with the
    // post form of the app API, which is what posts the plugin's form.
    final lacksForm =
        _formRepo != null &&
        state.formPost == null &&
        form != null &&
        form.special == 0 &&
        !form.isHongbao &&
        isFormPostRequiredRefusal(errorText);
    return state.copyWith(
      maybeSent: _mayHaveSent(error),
      status: PostEditStatus.failedToUpload,
      errorText: errorText,
      needsBrowser: error is PostVerificationRequiredException && error.check == null,
      secCheck: error is PostVerificationRequiredException ? error.check : null,
      wrongAnswer: error is PostVerificationRequiredException && error.wrongAnswer,
      formPostQuery: lacksForm ? FormPostQuery.unanswered : state.formPostQuery,
    );
  }

  /// The post was taken: the local draft of [draftKey] goes, the forum's interval between two posts counts from now.
  void _taken(String? draftKey) {
    final uid = _repo.ownerUid;
    FloodControl.notePosted(uid);
    final key = draftKey == null ? null : LocalDraftKey.parse(draftKey);
    if (uid != null && key != null) {
      LocalDraftStore.app?.delete(uid, key);
    }
  }

  /// The thread of [event] was taken: what its form sent ([ThreadPubPostThread.remember]) is kept as what the account
  /// sent last in the forum ([FormPostLastValuesStore]), here and not by the page, which may be gone.
  void _rememberSent(ThreadPubPostThread event) {
    final sent = event.remember;
    final uid = _repo.ownerUid;
    if (sent == null || uid == null) return;
    FormPostLastValuesStore.app?.remember(
      uid,
      int.tryParse(event.info.fid) ?? 0,
      template: sent.template,
      typeId: sent.typeId,
      values: sent.values,
    );
  }

  Future<void> _onPostNewThread(ThreadPubPostThread event, _Emit emit) async {
    final info = event.info;
    if (!canSubmit || !_active(emit)) return;
    if (info.save == '1' && !state.content!.canSaveDraft) return;
    _submitting = true;
    // What the own threads told of an earlier sending no longer holds (one found ends the sending: no reset).
    emit(state.copyWith(status: PostEditStatus.uploading, ownThreadsChecked: false));
    // When the thread left: one found in the account's own threads ([PostEditRepository.findPostedThread]) is no older.
    final sentAt = DateTime.now();

    final form = state.content!.form;
    // Published later: the forum keeps the thread a draft until its time.
    final scheduled = event.cronPublish != null && info.save != '1' && (form?.offersCronPublish ?? false);
    final told = state.content!.secCheck;
    final tidEither = form != null
        ? await _repo
              .submitForm(
                form,
                PostFormEdits(
                  message: info.message,
                  subject: info.subject,
                  typeId: info.threadType?.typeID,
                  perm: info.perm,
                  price: info.price,
                  options: {for (final option in info.options) option.name: option.checked},
                  save: info.save,
                  attachNew: event.attachNew,
                  rewardPrice: event.rewardPrice,
                  hongbao: event.hongbao,
                  activity: event.activity,
                  debate: event.debate,
                  cronPublish: event.cronPublish,
                  extra: event.extraFields,
                ),
                verification: event.verification,
                told: told,
                // The forms plugin (`formpost` 2.5.1 and later) refuses the same new thread sent again in any forum
                // with templates, whatever the app knows of its form (none before 2.9.0, not answered this time, the
                // forum's editor chosen); a thread of another kind is posted before it looks and never gets its note.
                acceptsResent: true,
              )
              .run()
        : await _repo.postThread(info, verification: event.verification, told: told).run();
    if (event.verification != null) {
      // Posted with the answers: the forum is done with the cookies of the checks.
      await clearSecCheckCookies();
    }
    switch (tidEither) {
      case Right():
        // Taken: whatever the page does now (it may be gone), the local draft goes, what the form sent is kept.
        _taken(event.draftKey);
        _rememberSent(event);
      case Left(:final value) when value is ThreadPostedWithNoticeException:
        // Taken as far as the answer tells; the local draft stays, marked as maybe sent, in case it was not (a
        // plugin's refusal before the thread looks the same); the interval between two posts counts from now.
        FloodControl.notePosted(_repo.ownerUid);
        _markMaybeSent(value, event.draftKey);
        _rememberSent(event);
      case Left(:final value):
        _markMaybeSent(value, event.draftKey);
        // Refused for lack of the form of the forms plugin: the plugin is there and this forum requires its form,
        // whatever the page does now (it may be gone).
        if (value is PostEditFailedToUploadResult && isFormPostRequiredRefusal(value.errorText)) {
          _formRepo?.noteRequired(info.fid);
        }
    }
    if (!_active(emit)) {
      _submitting = false;
      return;
    }
    if (tidEither case Left(value: final ThreadPostedWithNoticeException posted)) {
      // Published, then the plugin's notice (the red packet was not made): no thread id to go to.
      _submitting = false;
      emit(
        state.copyWith(
          status: PostEditStatus.success,
          redirectTid: null,
          needsBrowser: false,
          notice: posted.notice,
          maybeSent: true,
        ),
      );
      return;
    }
    if (tidEither.isLeft()) {
      final error = tidEither.unwrapErr();
      // Sent, and the forum's answer did not tell whether it took the thread (none came, a server error or a redirect
      // came: [writeMayHaveLanded]; or an answer that tells neither a thread nor a refusal:
      // [ThreadPublishLocationNotFoundException]): the account's own threads tell, before the member is asked to go
      // and look. Not for a status the forum refused the request with (it wrote nothing), a draft saved (no thread to
      // open) or a thread published later (a draft until its time, as the list shows it).
      if (info.save != '1' &&
          !scheduled &&
          (writeMayHaveLanded(error) || error is ThreadPublishLocationNotFoundException)) {
        final found = await _repo
            .findPostedThread(fid: info.fid, subject: info.subject, since: sentAt)
            .timeout(_ownThreadsWait, onTimeout: () => null);
        if (found?.tid case final tid?) {
          debug('a new thread sent without an answer is among the own threads: taken');
          _taken(event.draftKey);
          _rememberSent(event);
          _submitting = false;
          if (_active(emit)) {
            emit(
              state.copyWith(
                status: PostEditStatus.success,
                redirectTid: tid,
                needsBrowser: false,
                foundInOwnThreads: true,
              ),
            );
          }
          return;
        }
        _submitting = false;
        if (_active(emit)) {
          emit(_uploadFailed(error).copyWith(ownThreadsChecked: found != null));
        }
        return;
      }
      _submitting = false;
      emit(_uploadFailed(error));
      return;
    }
    final tid = _tidRe.firstMatch(tidEither.unwrap())?.namedGroup('tid');
    // Published later: the thread tells whether it is still a draft (the answer is the same either way); a time
    // passed meanwhile published it now. Not told: never reported as published.
    final PostEditStatus status;
    if (scheduled) {
      status = switch (await _repo.draftStatus(tidEither.unwrap())) {
        true => PostEditStatus.scheduled,
        false => PostEditStatus.success,
        null => PostEditStatus.draftUnconfirmed,
      };
    } else {
      final confirmed = info.save != '1' || await _repo.confirmsDraft(tidEither.unwrap());
      status = confirmed ? PostEditStatus.success : PostEditStatus.draftUnconfirmed;
    }
    _submitting = false;
    if (_active(emit)) {
      emit(
        state.copyWith(
          status: status,
          redirectTid: tid,
          needsBrowser: false,
        ),
      );
    }
  }
}
