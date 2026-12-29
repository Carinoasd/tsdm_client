part of 'widgets.dart';

/// Corner radius of a picture of the swiper: a little tighter than the cards around it, so the corners of a banner
/// (often text right to its edges) are not cut away.
const double _bannerRadius = 16;

/// Gap between the pictures shown side by side.
const double _bannerGap = 8;

/// Least width of a picture shown beside others.
const double _bannerMinWidth = 320;

/// Most pictures side by side.
const int _bannerMaxColumns = 3;

/// How long a page of the swiper stays.
const _bannerInterval = Duration(seconds: 4);

/// Width over height of the swiper's pictures before one told its own.
const double homeBannerDefaultRatio = 16 / 9;

/// The ratios (width over height) a picture may give the swiper: from 4:3 to 4:1. A picture outside of them (a tall
/// poster, a thin strip) does not shape the swiper, it is shown whole in the box of the others.
const double homeBannerMinRatio = 4 / 3;

/// See [homeBannerMinRatio].
const double homeBannerMaxRatio = 4;

/// Most height of the swiper: a single picture across a desktop column would push the threads off the screen.
const double homeBannerMaxHeight = 320;

/// Whether a picture of [size] may shape the swiper ([homeBannerMinRatio] to [homeBannerMaxRatio]).
bool homeBannerRatioAccepted(Size size) {
  if (size.width <= 0 || size.height <= 0) {
    return false;
  }
  final ratio = size.width / size.height;
  return ratio >= homeBannerMinRatio && ratio <= homeBannerMaxRatio;
}

/// How many of [count] pictures a swiper [width] wide shows side by side.
int homeBannerColumns(double width, int count) => ((width + _bannerGap) / (_bannerMinWidth + _bannerGap)).floor().clamp(
  1,
  math.max(1, math.min(count, _bannerMaxColumns)),
);

/// Width of each of [columns] pictures side by side in a swiper [width] wide.
double homeBannerPictureWidth(double width, int columns) => (width - _bannerGap * (columns - 1)) / columns;

/// Height of the swiper whose pictures are [width] wide and [ratio] (width over height; null before a picture told
/// it, or one out of range) in shape, at most [homeBannerMaxHeight].
double homeBannerHeight({required double width, double? ratio}) {
  final used = ratio != null && ratio >= homeBannerMinRatio && ratio <= homeBannerMaxRatio
      ? ratio
      : homeBannerDefaultRatio;
  return math.min(width / used, homeBannerMaxHeight);
}

/// Index of the first picture on [page] of [count] pictures, [columns] a page: the last page is filled up with
/// pictures of the page before instead of leaving a hole.
int homeBannerFirstOfPage(int page, int count, int columns) => math.min(page * columns, math.max(0, count - columns));

/// A section of homepage, contains swiper and user info.
class WelcomeSection extends StatefulWidget {
  /// Constructor.
  const WelcomeSection({
    required this.forumStatus,
    required this.loggedUserInfo,
    required this.swiperUrlList,
    super.key,
  });

  /// Forum status.
  final ForumStatus forumStatus;

  /// Current logged user info.
  ///
  /// Null if no one logged.
  final LoggedUserInfo? loggedUserInfo;

  /// All urls used in swiper.
  final List<SwiperUrl> swiperUrlList;

  @override
  State<WelcomeSection> createState() => _WelcomeSectionState();
}

class _WelcomeSectionState extends State<WelcomeSection> {
  /// The shape of the first picture that loaded with one the swiper takes ([homeBannerRatioAccepted]); null before.
  final _bannerRatio = ValueNotifier<double?>(null);

  /// A picture was decoded: the first one of a usable shape gives the swiper its height. Told while the image
  /// builds, so the height changes after the frame.
  void _onBannerSize(Size size) {
    if (_bannerRatio.value != null || !homeBannerRatioAccepted(size)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _bannerRatio.value == null) {
        _bannerRatio.value = size.width / size.height;
      }
    });
  }

  /// The pictures as wide as the cards around them, all in one box: its height comes from the shape of the first
  /// picture and stays, so the threads below never move when the page changes.
  Widget _buildSwiper(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final count = widget.swiperUrlList.length;
      final columns = homeBannerColumns(constraints.maxWidth, count);
      final pictureWidth = homeBannerPictureWidth(constraints.maxWidth, columns);
      return ValueListenableBuilder(
        valueListenable: _bannerRatio,
        builder: (context, ratio, _) => _BannerPages(
          // Other pages: start over with a controller of their own.
          key: ValueKey((count, columns)),
          slides: widget.swiperUrlList,
          columns: columns,
          pictureSize: Size(pictureWidth, homeBannerHeight(ratio: ratio, width: pictureWidth)),
          onPictureSize: _onBannerSize,
        ),
      );
    },
  );

  /// Forum status row, shown when the swiper is not available.
  Widget _buildForumStatusRow(BuildContext context, ForumStatus forumStatus) {
    final tr = context.t.homepage.forumStatus;
    final style = TextStyle(color: Theme.of(context).colorScheme.secondary);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: edgeInsetsL12T12R12B12,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Text('${tr.today}: ${forumStatus.todayCount}', style: style),
            Text('${tr.yesterday}: ${forumStatus.yesterdayCount}', style: style),
            Text('${tr.threads}: ${forumStatus.threadCount}', style: style),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(BuildContext context) {
    if (!context.mounted) {
      return sizedBoxEmpty;
    }

    // The swiper contents come from a customized block in forum homepage which no longer exists after the server
    // upgraded to Discuz! X5. Keep the swiper in case it comes back one day, show forum status instead when empty.
    if (widget.swiperUrlList.isEmpty) {
      return _buildForumStatusRow(context, widget.forumStatus);
    }

    return _buildSwiper(context);
  }

  @override
  void dispose() {
    _bannerRatio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildSection(context);
}

/// The pages of the swiper, [columns] pictures each, going round by themselves, and the dots under them.
class _BannerPages extends StatefulWidget {
  const _BannerPages({
    required this.slides,
    required this.columns,
    required this.pictureSize,
    required this.onPictureSize,
    super.key,
  });

  final List<SwiperUrl> slides;
  final int columns;

  /// The box of each picture.
  final Size pictureSize;

  /// Told the size of each picture once decoded, maybe while building.
  final ValueChanged<Size> onPictureSize;

  @override
  State<_BannerPages> createState() => _BannerPagesState();
}

class _BannerPagesState extends State<_BannerPages> {
  /// The count and the columns never change in one state: they are its key.
  late final int _pageCount = (widget.slides.length / widget.columns).ceil();

  /// The pages repeat without end, the last one is followed by the first; started far from the edge so they can be
  /// swiped back as well.
  late int _page = _pageCount * 1000;

  late final PageController _controller = PageController(initialPage: _page);
  Timer? _timer;
  bool _dragging = false;

  /// Wait for the next page, from now on; not at all when nothing should move by itself.
  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (_pageCount < 2 ||
        _dragging ||
        // Paused while another tab shows, told by the shell route builder.
        !context.read<HomepageBloc>().state.scrollSwiper ||
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _timer = Timer.periodic(_bannerInterval, (_) {
      if (_controller.hasClients) {
        unawaited(_controller.nextPage(duration: duration200, curve: Curves.ease));
      }
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification && notification.dragDetails != null) {
      _dragging = true;
      _restartTimer();
    } else if (notification is ScrollEndNotification && _dragging) {
      _dragging = false;
      _restartTimer();
    }
    return false;
  }

  Future<void> _open(SwiperUrl slide) async {
    final parseResult = slide.linkUrl.parseUrlToRoute();
    if (parseResult == null) {
      return;
    }
    await context.pushNamed(
      parseResult.screenPath,
      pathParameters: parseResult.pathParameters,
      queryParameters: parseResult.queryParameters,
    );
  }

  Widget _buildPage(BuildContext context, int page) {
    final first = homeBannerFirstOfPage(page % _pageCount, widget.slides.length, widget.columns);
    return Row(
      children: [
        for (var i = 0; i < widget.columns; i++) ...[
          if (i > 0) const SizedBox(width: _bannerGap),
          Expanded(
            child: _BannerPicture(
              // The same picture may come twice (a slide for each of its threads).
              key: ValueKey((first + i, widget.slides[first + i].coverUrl)),
              url: widget.slides[first + i].coverUrl,
              boxRatio: widget.pictureSize.aspectRatio,
              onSize: widget.onPictureSize,
              onTap: () async => _open(widget.slides[first + i]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDots(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          key: const ValueKey('home-banner-dots'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < _pageCount; i++)
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == _page % _pageCount ? colorScheme.primary : colorScheme.outlineVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also when the system settings read by it change.
    _restartTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<HomepageBloc, HomepageState>(
      listenWhen: (prev, curr) => prev.scrollSwiper != curr.scrollSwiper,
      listener: (context, state) => _restartTimer(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            key: const ValueKey('home-banner'),
            height: widget.pictureSize.height,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: PageView.builder(
                controller: _controller,
                // A mouse drags it as well, a desktop has no other way to turn the page.
                scrollBehavior: AllDraggableScrollBehavior(),
                itemCount: _pageCount < 2 ? 1 : null,
                onPageChanged: (page) => setState(() => _page = page),
                itemBuilder: _buildPage,
              ),
            ),
          ),
          if (_pageCount > 1) _buildDots(context),
        ],
      ),
    );
  }
}

/// A picture of the swiper, whole: where its shape leaves room in the box, the same picture blurred fills it.
class _BannerPicture extends StatefulWidget {
  const _BannerPicture({
    required this.url,
    required this.boxRatio,
    required this.onSize,
    required this.onTap,
    super.key,
  });

  final String url;

  /// Width over height of the box.
  final double boxRatio;

  final ValueChanged<Size> onSize;
  final VoidCallback onTap;

  @override
  State<_BannerPicture> createState() => _BannerPictureState();
}

class _BannerPictureState extends State<_BannerPicture> {
  /// Width over height of the picture, null until decoded.
  double? _ratio;

  void _onSize(Size size) {
    widget.onSize(size);
    if (size.isEmpty || size.aspectRatio == _ratio) {
      return;
    }
    // Told while the image builds: shown after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _ratio = size.aspectRatio);
      }
    });
  }

  Widget _buildPlaceholder(BuildContext context) =>
      ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const SizedBox.expand());

  @override
  Widget build(BuildContext context) {
    final ratio = _ratio;
    // A couple of pixels off is no room worth filling.
    final filled = ratio != null && (ratio / widget.boxRatio - 1).abs() > 0.02;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_bannerRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (filled)
            RepaintBoundary(
              key: const ValueKey('backdrop'),
              child: ClipRect(
                child: ImageFiltered(
                  // Clamped: the edges would fade into the page otherwise.
                  imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18, tileMode: TileMode.clamp),
                  child: CachedImage(
                    widget.url,
                    fit: BoxFit.cover,
                    placeholderBuilder: (context, _) => _buildPlaceholder(context),
                  ),
                ),
              ),
            ),
          CachedImage(
            widget.url,
            key: const ValueKey('picture'),
            fit: BoxFit.contain,
            // Needed for the size to be told at all, see [CachedImage.onImageSize].
            placeholderBuilder: (context, _) => _buildPlaceholder(context),
            onImageSize: (size, {required downscaled}) => _onSize(size),
          ),
          Material(
            key: const ValueKey('tap'),
            type: MaterialType.transparency,
            child: InkWell(onTap: widget.onTap),
          ),
        ],
      ),
    );
  }
}
