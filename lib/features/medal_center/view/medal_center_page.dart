import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart' show Left, Right;
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/utils/account_changes.dart';
import 'package:tsdm_client/features/authentication/utils/login_again.dart';
import 'package:tsdm_client/features/keyboard/utils/focus_through_reload.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/medal_center/cubit/medal_center_cubit.dart';
import 'package:tsdm_client/features/medal_center/models/medal_catalog.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/retry_button.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// Category browsing, keyword search and acquisition details. The purchase, application and claim forms the forum
/// offers are submitted natively after confirmation; anything unsupported opens in the browser.
class MedalCenterPage extends StatefulWidget {
  /// Optional controller/image renderer for deterministic tests.
  const MedalCenterPage({super.key, this.controller, this.imageBuilder});

  /// Caller-owned controller when provided.
  final MedalCenterCubit? controller;

  /// Optional image renderer; production reuses [CachedImage].
  final Widget Function(String? url)? imageBuilder;
  @override
  State<MedalCenterPage> createState() => _MedalCenterPageState();
}

class _MedalCenterPageState extends State<MedalCenterPage> {
  late final MedalCenterCubit _cubit;
  StreamSubscription<AuthStatus>? _authSubscription;
  bool _actionInProgress = false;
  final _searchController = TextEditingController();

  /// The focus of the pager's previous and next buttons, the same on every page: pressed from the keyboard, the focus
  /// goes to the button of the page that came ([turnPageFromPager]).
  final _previousPageFocus = FocusNode(debugLabel: 'medal center previous page');
  final _nextPageFocus = FocusNode(debugLabel: 'medal center next page');

  @override
  void initState() {
    super.initState();
    if (widget.controller case final controller?) {
      _cubit = controller;
    } else {
      final auth = context.read<AuthenticationRepository>();
      _cubit = MedalCenterCubit(
        currentUid: () => auth.effectiveCurrentUid,
        // JSON mode of the forum's app API when the forum has it (see TsdmAppApi); the web page otherwise.
        fetchPage: (url) => fetchTsdmAppPageHtml(getIt.get<NetClientProvider>(), url),
        fetchApi: (query) => TsdmAppApi.askWaiting(getIt.get<NetClientProvider>(), 'medals', query),
        // The write result of the forum's app API (plugin 2.6.0) is read as the page it stands for.
        submitForm: (url, data) async {
          final result = await getIt.get<NetClientProvider>().postForm(url, data: data).run();
          return switch (result) {
            Right(:final value) => tsdmAppWriteAnswerHtml(value.data),
            Left(:final value) => throw value,
          };
        },
      );
      _authSubscription = listenAccountChanges(
        auth,
        onLoggingIn: _cubit.invalidate,
        onChanged: () {
          _cubit.invalidate();
          unawaited(_cubit.load());
        },
      );
    }
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    unawaited(_authSubscription?.cancel());
    if (widget.controller == null) unawaited(_cubit.close());
    _searchController.dispose();
    _previousPageFocus.dispose();
    _nextPageFocus.dispose();
    super.dispose();
  }

  /// The page at [url], as the pager's button [pressed] asks ([other] is the other one): nothing while a page loads.
  Future<void> _turnPage(String? url, FocusNode pressed, FocusNode other) async {
    if (_cubit.state.loading) return;
    await turnPageFromPager(pressed: pressed, other: other, load: () => _cubit.load(url));
  }

  /// The page shown again, as the app bar's refresh asks: nothing while a page loads.
  void _refresh() {
    if (_cubit.state.loading) return;
    unawaited(_cubit.load());
  }

  Widget _searchBar(MedalCenterState state, TranslationsMedalCenterEn tr) => AppCenteredList(
    builder: (context, padding, _) => Padding(
      padding: padding.copyWith(top: 8, bottom: 4),
      child: TextField(
        key: const ValueKey('medal-search'),
        controller: _searchController,
        enabled: state.searchForm != null,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr.searchHint,
          prefixIcon: const Icon(Icons.search),
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(appInnerRadius),
            borderSide: BorderSide.none,
          ),
          isDense: true,
          suffixIcon: state.query == null
              ? null
              : IconButton(
                  tooltip: tr.clearSearch,
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchController.clear();
                    unawaited(_cubit.clearSearch());
                  },
                ),
        ),
        onSubmitted: (text) => unawaited(_cubit.search(text)),
      ),
    ),
  );

  /// Medal artwork in a fixed square, contained and never cropped.
  Widget _image(String? url, {double size = 56}) => AppInsetBlock(
    padding: const EdgeInsets.all(4),
    child: SizedBox(
      width: size,
      height: size,
      child:
          widget.imageBuilder?.call(url) ??
          (url == null
              ? Icon(Icons.image_not_supported_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant)
              : CachedImage(url, width: size, height: size, fit: BoxFit.contain)),
    ),
  );

  /// Dialog title with the icon tile of the app's dialogs.
  Widget _dialogTitle(IconData icon, String text) => Row(
    children: [
      AppIconTile(icon, size: 36),
      sizedBoxW12H12,
      Expanded(child: Text(text)),
    ],
  );

  Future<void> _runAction(CatalogMedal medal, CatalogMedalAction action) async {
    if (_actionInProgress) return;
    setState(() => _actionInProgress = true);
    final tr = context.t.medalCenter;
    try {
      String? reason;
      if (action.type == MedalActionType.manualReview) {
        reason = await showDialog<String>(
          context: context,
          builder: (context) {
            final controller = TextEditingController();
            return AlertDialog(
              scrollable: true,
              title: _dialogTitle(Icons.rate_review_outlined, tr.applicationTitle),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.displayText(medal.name),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  sizedBoxW12H12,
                  TextField(
                    controller: controller,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: tr.applicationReason,
                      filled: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(appInnerRadius)),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.cancel)),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(controller.text.trim()),
                  child: Text(tr.submit),
                ),
              ],
            );
          },
        );
        if (!mounted || reason == null) return;
      }
      var confirmed = true;
      if (action.type == MedalActionType.purchase) {
        // Prefer the server's own confirmation sentence: it carries the exact price.
        final confirmText = action.confirmText;
        confirmed =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                scrollable: true,
                title: _dialogTitle(Icons.shopping_cart_outlined, tr.purchaseTitle),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _image(medal.imageUrl, size: 48),
                        sizedBoxW12H12,
                        Expanded(
                          child: Text(
                            context.displayText(medal.name),
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    sizedBoxW12H12,
                    AppInsetBlock(
                      outlined: true,
                      child: Text(
                        confirmText?.isNotEmpty ?? false
                            ? context.displayText(confirmText!)
                            : tr.purchaseConfirm(name: context.displayText(medal.name)),
                      ),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(context.t.general.cancel),
                  ),
                  FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr.purchase)),
                ],
              ),
            ) ??
            false;
      }
      if (!confirmed || !mounted) return;
      final result = await _cubit.performAction(action, reason: reason);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message ?? (result.success ? tr.actionSuccess : tr.actionFailed))));
      if (result.success) await _cubit.load();
    } finally {
      if (mounted) setState(() => _actionInProgress = false);
    }
  }

  /// One acquisition button; the server disables ineligible actions and labels the reason on the control.
  Widget _actionButton(CatalogMedal medal, CatalogMedalAction action, TranslationsMedalCenterEn tr) {
    final button = FilledButton.tonalIcon(
      onPressed: _actionInProgress || action.disabledReason != null ? null : () => _runAction(medal, action),
      icon: Icon(switch (action.type) {
        MedalActionType.purchase => Icons.shopping_cart_outlined,
        MedalActionType.manualReview => Icons.rate_review_outlined,
        MedalActionType.signIn => Icons.event_available_outlined,
        MedalActionType.apply => Icons.assignment_outlined,
      }),
      label: Text(switch (action.type) {
        MedalActionType.purchase => tr.purchase,
        MedalActionType.manualReview => tr.manualReview,
        MedalActionType.signIn => tr.signIn,
        MedalActionType.apply => tr.apply,
      }),
    );
    if (action.disabledReason?.isNotEmpty ?? false) {
      return Tooltip(
        message: context.displayText(action.disabledReason!),
        triggerMode: TooltipTriggerMode.tap,
        child: button,
      );
    }
    return button;
  }

  /// Name, image and method of a medal; tapping it shows the details and the acquisition actions.
  Widget _medalCard(MedalCenterState state, CatalogMedal medal, TranslationsMedalCenterEn tr) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // The reasons of disabled actions are shown as text too: a tooltip alone is hard to find on touch screens.
    final reasons = <String>{
      for (final action in medal.actions)
        if (action.disabledReason?.isNotEmpty ?? false) ?action.disabledReason,
    };
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: ValueKey('${state.url}-${medal.id}'),
        collapsedShape: const Border(),
        shape: const Border(),
        tilePadding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        leading: _image(medal.imageUrl),
        title: Text(
          context.displayText(medal.name),
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          medal.method.isEmpty ? tr.notProvided : context.displayText(medal.method),
          style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (medal.description.isNotEmpty) ...[
            Text(context.displayText(medal.description), style: textTheme.bodyMedium),
            sizedBoxW8H8,
          ],
          if (medal.accountStatus != null) ...[
            AppNoticeBanner(message: context.displayText(medal.accountStatus!), icon: Icons.person_outline),
            sizedBoxW8H8,
          ],
          AppInsetBlock(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (medal.details.isEmpty)
                  Text(tr.noDetails, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
                for (final (index, detail) in medal.details.indexed)
                  Padding(
                    padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(Icons.chevron_right, size: 16, color: colorScheme.primary),
                        ),
                        sizedBoxW4H4,
                        Expanded(child: Text(context.displayText(detail))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (medal.actions.isNotEmpty) ...[
            sizedBoxW12H12,
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final action in medal.actions) _actionButton(medal, action, tr)],
            ),
          ],
          for (final reason in reasons) ...[
            sizedBoxW8H8,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 16, color: colorScheme.error),
                sizedBoxW4H4,
                Expanded(
                  child: Text(
                    context.displayText(reason),
                    style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Intro or search heading and the category picker.
  Widget _header(MedalCenterState state, MedalCatalog? catalog, MedalCategory? selected, TranslationsMedalCenterEn tr) {
    final query = state.query;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return AppSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (query == null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AppIconTile(Icons.military_tech_outlined, size: 36),
                sizedBoxW12H12,
                Expanded(
                  child: Text(
                    tr.browserNotice,
                    style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            )
          else
            AppSectionHeader(
              tr.searchResults(query: query),
              icon: Icons.search,
              padding: EdgeInsets.zero,
            ),
          if (catalog?.categories.isNotEmpty ?? false) ...[
            sizedBoxW12H12,
            DropdownButtonFormField<String>(
              style: AppTheme.dropdownStyle(context),
              key: ValueKey('category-${state.url}|$query'),
              initialValue: selected?.url,
              isExpanded: true,
              menuMaxHeight: 400,
              borderRadius: BorderRadius.circular(appInnerRadius),
              hint: query == null ? null : Text(tr.allResults, overflow: TextOverflow.ellipsis),
              decoration: appPickerDecoration(context, label: tr.category, icon: Icons.category_outlined),
              items: [
                for (final category in catalog!.categories)
                  DropdownMenuItem(
                    value: category.url,
                    child: Text(context.displayText(category.name), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (url) {
                if (url != null) unawaited(_cubit.load(url));
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _pager(MedalCatalog catalog, TranslationsMedalCenterEn tr) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    runSpacing: 4,
    children: [
      TextButton.icon(
        focusNode: _previousPageFocus,
        onPressed: catalog.previousUrl == null
            ? null
            : () => unawaited(_turnPage(catalog.previousUrl, _previousPageFocus, _nextPageFocus)),
        icon: const Icon(Icons.chevron_left),
        label: Text(tr.previous),
      ),
      AppInsetBlock(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(tr.page(number: catalog.page)),
      ),
      TextButton(
        focusNode: _nextPageFocus,
        onPressed: catalog.nextUrl == null
            ? null
            : () => unawaited(_turnPage(catalog.nextUrl, _nextPageFocus, _previousPageFocus)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [Text(tr.next), sizedBoxW4H4, const Icon(Icons.chevron_right, size: 18)],
        ),
      ),
    ],
  );

  // F5 and Ctrl+R do what the refresh button of the app bar does.
  @override
  Widget build(BuildContext context) => KeyboardPageActions(onRefresh: _refresh, child: _buildPage(context));

  Widget _buildPage(BuildContext context) => BlocConsumer<MedalCenterCubit, MedalCenterState>(
    bloc: _cubit,
    // Keep the box in step when the search ends elsewhere (category change, account switch) or a result link
    // carries another query; typing alone never changes the state.
    listenWhen: (previous, current) => previous.query != current.query,
    listener: (context, state) {
      final text = state.query ?? '';
      if (_searchController.text.trim() != text) _searchController.text = text;
    },
    builder: (context, state) {
      final tr = context.t.medalCenter;
      final catalog = state.catalog;
      final query = state.query;
      final type = Uri.parse(state.url).queryParameters['typeid'];
      // Search results span every category, so none is selected.
      final selected = query != null
          ? null
          : catalog?.categories.where((c) => Uri.parse(c.url).queryParameters['typeid'] == type).firstOrNull;
      final Widget body;
      if (state.loading) {
        body = query == null
            ? const CenteredCircularIndicator()
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(tr.searching(query: query), textAlign: TextAlign.center),
                  ],
                ),
              );
      } else if (state.needLogin) {
        body = AppStateView(
          icon: Icons.login,
          message: tr.loginRequired,
          action: FilledButton.tonalIcon(
            onPressed: () async {
              await pushLoginAgain(context);
              if (mounted) await _cubit.load();
            },
            icon: const Icon(Icons.login),
            label: Text(context.t.loginPage.login),
          ),
        );
      } else if (state.failed) {
        body = buildRetryButton(
          context,
          () => unawaited(_cubit.load()),
          message: query == null ? context.t.general.failedToLoad : tr.searchFailed(query: query),
        );
      } else {
        final medals = catalog?.medals ?? const <CatalogMedal>[];
        body = RefreshIndicator(
          onRefresh: _cubit.load,
          child: AppCenteredList(
            builder: (context, padding, width) {
              final columns = appColumnsFor(width);
              final gap = width < 600 ? appSurfaceGapCompact : appSurfaceGap;
              return ListView(
                key: ValueKey('${state.url}|$query'),
                padding: padding.copyWith(top: 8, bottom: 12),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  _header(state, catalog, selected, tr),
                  SizedBox(height: gap),
                  if (catalog?.supported == false)
                    AppStateView(
                      icon: Icons.military_tech_outlined,
                      message: catalog!.message?.isNotEmpty ?? false ? catalog.message! : tr.unsupported,
                      scrollable: false,
                      action: TextButton.icon(
                        onPressed: () async => context.dispatchAsUrl(state.url, external: true),
                        icon: const Icon(Icons.open_in_browser_outlined),
                        label: Text(tr.openBrowser),
                      ),
                    )
                  else if (medals.isEmpty)
                    AppStateView(
                      icon: query == null ? Icons.military_tech_outlined : Icons.search_off_outlined,
                      scrollable: false,
                      message: [
                        if (query != null) tr.searchEmpty(query: query),
                        if (catalog?.message?.isNotEmpty ?? false) catalog!.message! else if (query == null) tr.empty,
                      ].join('\n'),
                    ),
                  for (var row = 0; row < appRowCount(medals.length, columns); row++)
                    Padding(
                      padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
                      child: AppColumnsRow(
                        row: row,
                        columns: columns,
                        count: medals.length,
                        gap: gap,
                        itemBuilder: (context, index) => _medalCard(state, medals[index], tr),
                      ),
                    ),
                  if (catalog != null && catalog.supported)
                    Padding(
                      padding: EdgeInsets.only(top: gap),
                      child: _pager(catalog, tr),
                    ),
                ],
              );
            },
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            IconButton(
              tooltip: tr.refresh,
              icon: const Icon(Icons.refresh),
              // Never turned off: a button turned off hands the keyboard focus to the one before it (Back), where the
              // next Enter leaves the page. A press meanwhile does nothing (_refresh); the body shows the load.
              onPressed: _refresh,
            ),
            IconButton(
              tooltip: tr.openBrowser,
              icon: const Icon(Icons.open_in_browser_outlined),
              onPressed: () async => context.dispatchAsUrl(state.url, external: true),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (state.searchForm != null || query != null) _searchBar(state, tr),
              Expanded(child: body),
            ],
          ),
        ),
      );
    },
  );
}
