import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/feed_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/video_settings_provider.dart';
import '../notifications/notifications_screen.dart';
import '../profile/profile_screen.dart';
import '../search/search_screen.dart';
import '../media/media_browser_screen.dart';
import '../../widgets/video/mx_video_page.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  final PageController _pageController = PageController();
  bool _bottomBarVisible = true;
  double _lastFeedPage = 0;
  bool _feedPageKnown = false;
  bool _showIntroTour = false;

  @override
  void initState() {
    super.initState();
    _applyChrome();
    _checkIntroTour();
  }

  Future<void> _checkIntroTour() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _showIntroTour = !(preferences.getBool('intro_tour_completed_v1') ?? false));
  }

  Future<void> _finishIntroTour() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('intro_tour_completed_v1', true);
    if (mounted) setState(() => _showIntroTour = false);
  }

  void _applyChrome() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _setBottomBarVisible(bool visible) {
    if (_bottomBarVisible == visible || !mounted) return;
    setState(() => _bottomBarVisible = visible);
  }

  void _onFeedPageChanged(double page) {
    if (!_feedPageKnown) {
      _lastFeedPage = page;
      _feedPageKnown = true;
      return;
    }
    final delta = page - _lastFeedPage;
    if (delta.abs() >= .04) {
      _setBottomBarVisible(delta < 0);
      _lastFeedPage = page;
    }
  }

  void _onTabTapped(int index) {
    if (index == 2) {
      final previousIndex = _currentIndex;
      setState(() => _currentIndex = 2);
      _pageController.jumpToPage(2);
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const MediaBrowserScreen()))
          .whenComplete(() {
        if (!mounted) return;
        setState(() => _currentIndex = previousIndex);
        _pageController.jumpToPage(previousIndex);
      });
      return;
    }
    _setBottomBarVisible(true);
    setState(() => _currentIndex = index);
    _pageController.animateToPage(index, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          extendBody: true,
          body: Stack(
            fit: StackFit.expand,
            children: [
              PageView(
            controller: _pageController,
            physics: const NeverScrollableScrollPhysics(),
            onPageChanged: (index) {
              setState(() => _currentIndex = index);
              _setBottomBarVisible(true);
            },
            children: [
              FeedScreen(onVerticalPageChanged: _onFeedPageChanged, isTabActive: _currentIndex == 0),
              const SearchScreen(),
              const SizedBox.shrink(),
              const NotificationsScreen(),
              const ProfileScreen(),
              ],
              ),
              if (_showIntroTour) _GlassIntroTour(onFinish: _finishIntroTour),
            ],
          ),
          bottomNavigationBar: _bottomBarVisible
              ? _buildBottomNavBar()
              : const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _buildBottomNavBar() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SafeArea(
      top: false,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          color: dark ? AppColors.darkBg : Colors.white,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .10), blurRadius: 10, offset: const Offset(0, -2))],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _navItem(0, Icons.home_rounded, 'الرئيسية'),
            _navItem(1, Icons.search_rounded, 'اكتشف'),
            _centerButton(),
            _navItemWithBadge(3, Icons.notifications_rounded, 'التنبيهات'),
            _navItem(4, Icons.person_rounded, 'الملف'),
          ],
        ),
      ),
    );
  }

  Widget _navItem(int index, IconData icon, String label) {
    final selected = _currentIndex == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _onTabTapped(index),
      child: SizedBox(
        width: 64,
        height: 54,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 20, color: selected ? AppColors.primary : AppColors.textSecondary),
          const SizedBox(height: 2),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? AppColors.primary : AppColors.textSecondary)),
        ]),
      ),
    );
  }

  Widget _navItemWithBadge(int index, IconData icon, String label) {
    final count = context.watch<NotificationProvider>().unreadCount;
    final selected = _currentIndex == index;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _onTabTapped(index),
      child: SizedBox(
        width: 64,
        height: 54,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Stack(clipBehavior: Clip.none, children: [
            Icon(icon, size: 20, color: selected ? AppColors.primary : AppColors.textSecondary),
            if (count > 0) Positioned(right: -7, top: -6, child: Container(constraints: const BoxConstraints(minWidth: 14, minHeight: 14), padding: const EdgeInsets.symmetric(horizontal: 2), alignment: Alignment.center, decoration: const BoxDecoration(color: AppColors.secondary, shape: BoxShape.circle), child: Text(count > 99 ? '99+' : '$count', style: const TextStyle(color: Colors.white, fontSize: 7, fontWeight: FontWeight.bold)))),
          ]),
          const SizedBox(height: 2),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? AppColors.primary : AppColors.textSecondary)),
        ]),
      ),
    );
  }

  Widget _centerButton() => GestureDetector(
    onTap: () => _onTabTapped(2),
    child: Container(width: 42, height: 42, decoration: BoxDecoration(gradient: AppColors.primaryGradient, shape: BoxShape.circle, boxShadow: [BoxShadow(color: AppColors.primary.withValues(alpha: .28), blurRadius: 8, offset: const Offset(0, 2))]), child: const Icon(Icons.video_library_rounded, color: Colors.white, size: 21)),
  );
}

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.onVerticalPageChanged, this.isTabActive = true});
  final ValueChanged<double>? onVerticalPageChanged;
  final bool isTabActive;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  late final PageController _controller;
  bool _following = false;
  bool _isScrolling = false;
  int _activeIndex = 0;
  bool _routeCovered = false;
  bool _shufflePlayback = false;
  bool _landscapeMode = false;

  Future<void> _toggleLandscapeMode() async {
    // Use the actual viewport orientation so the control always reverses.
    final isCurrentlyLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final shouldLandscape = !isCurrentlyLandscape;
    _landscapeMode = shouldLandscape;
    if (shouldLandscape) {
      await SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _controller = PageController()..addListener(_handleVerticalScroll);
  }

  @override
  void dispose() {
    if (_landscapeMode) {
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _controller.removeListener(_handleVerticalScroll);
    _controller.dispose();
    super.dispose();
  }

  void _handleVerticalScroll() {
    if (_controller.hasClients && _controller.page != null) widget.onVerticalPageChanged?.call(_controller.page!);
  }

  Future<void> _openMediaBrowser() async {
    if (!mounted || _routeCovered) return;
    setState(() => _routeCovered = true);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const MediaBrowserScreen()),
      );
    } finally {
      if (mounted) setState(() => _routeCovered = false);
    }
  }

  void _openNext(VideoProvider videos) {
    if (videos.videos.isEmpty || !_controller.hasClients) return;
    var next = _activeIndex + 1;
    if (_shufflePlayback && videos.videos.length > 1) {
      final choices = List<int>.generate(videos.videos.length, (index) => index)
        ..remove(_activeIndex);
      next = choices[math.Random().nextInt(choices.length)];
    }
    if (next < videos.videos.length) {
      _controller.animateToPage(next, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) => Consumer<VideoProvider>(
    builder: (context, videos, _) {
      if (videos.isLoading && videos.videos.isEmpty) return const ColoredBox(color: Colors.black, child: Center(child: CircularProgressIndicator(color: Colors.white70)));
      return ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          if (videos.videos.isEmpty) _emptyState(context, videos)
          else NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth != 0) return false;
              if (notification is ScrollStartNotification) {
                if (!_isScrolling && mounted) setState(() => _isScrolling = true);
              } else if (notification is ScrollEndNotification) {
                final index = _controller.hasClients
                    ? (_controller.page?.round() ?? _activeIndex)
                    : _activeIndex;
                final next = index.clamp(0, videos.videos.length - 1);
                if (mounted) {
                  setState(() {
                    _activeIndex = next;
                    _isScrolling = false;
                  });
                  videos.setCurrentIndex(next);
                }
              }
              return false;
            },
            child: PageView.builder(
              controller: _controller,
              scrollDirection: Axis.vertical,
              physics: const BouncingScrollPhysics(parent: PageScrollPhysics()),
              itemCount: videos.videos.length,
              allowImplicitScrolling: false,
              onPageChanged: (index) {
                if (!mounted) return;
                setState(() => _activeIndex = index);
                videos.setCurrentIndex(index);
              },
              itemBuilder: (_, i) => MxVideoPage(
                key: ValueKey(videos.videos[i].id),
                video: videos.videos[i],
                isActive: widget.isTabActive && !_routeCovered && i == _activeIndex,
                showSocialOverlay: true,
                onShuffleChanged: (enabled) { if (mounted) setState(() => _shufflePlayback = enabled); },
                onCompleted: context.read<VideoSettingsProvider>().autoNext ? () => _openNext(videos) : null,
              ),
            ),
          ),
          Positioned(
            bottom: MediaQuery.paddingOf(context).bottom + 62,
            left: 10,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: (MediaQuery.orientationOf(context) == Orientation.landscape || _landscapeMode)
                    ? 'العودة للوضع العمودي'
                    : 'عرض الفيديو أفقياً',
                onPressed: _toggleLandscapeMode,
                icon: Icon(
                  (MediaQuery.orientationOf(context) == Orientation.landscape || _landscapeMode)
                      ? Icons.fullscreen_exit_rounded
                      : Icons.screen_rotation_rounded,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: _topBar(context, videos),
              ),
            ),
          ),
        ]),
      );
    },
  );

  Widget _topBar(BuildContext context, VideoProvider videos) => SizedBox(
    height: 68,
    child: Stack(alignment: Alignment.topCenter, children: [
      PositionedDirectional(start: 10, top: 6, child: _topIconButton(tooltip: 'تحديث فيديوهات الهاتف', icon: videos.isRefreshing ? null : Icons.sync_rounded, onPressed: videos.isRefreshing ? null : videos.refreshDeviceVideos, child: videos.isRefreshing ? const SizedBox(width: 19, height: 19, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)) : null)),
      PositionedDirectional(end: 10, top: 6, child: _topIconButton(tooltip: 'مكتبة الفيديو', icon: Icons.video_library_rounded, onPressed: _openMediaBrowser)),
      Center(child: Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4), decoration: BoxDecoration(color: Colors.black.withValues(alpha: .28), borderRadius: BorderRadius.circular(22), border: Border.all(color: Colors.white.withValues(alpha: .10))), child: Row(mainAxisSize: MainAxisSize.min, children: [_tab(context, 'لك', !_following, () => setState(() => _following = false)), const SizedBox(width: 2), _tab(context, 'أتابع', _following, () => setState(() => _following = true))]))),
    ]),
  );

  Widget _topIconButton({required String tooltip, required IconData? icon, required VoidCallback? onPressed, Widget? child}) => Tooltip(message: tooltip, child: Material(color: Colors.black.withValues(alpha: .30), shape: const CircleBorder(), child: InkWell(customBorder: const CircleBorder(), onTap: onPressed, child: SizedBox(width: 44, height: 44, child: Center(child: child ?? Icon(icon, color: Colors.white, size: 21))))));
  Widget _tab(BuildContext context, String text, bool selected, VoidCallback onTap) => Semantics(button: true, selected: selected, label: selected ? '$text، محدد' : text, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: AnimatedContainer(duration: const Duration(milliseconds: 180), padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7), decoration: BoxDecoration(color: selected ? Colors.white.withValues(alpha: .14) : Colors.transparent, borderRadius: BorderRadius.circular(18)), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(text, style: TextStyle(color: Colors.white, fontSize: 15, height: 1.05, fontWeight: selected ? FontWeight.w800 : FontWeight.w500)), const SizedBox(height: 4), AnimatedContainer(duration: const Duration(milliseconds: 180), width: selected ? 26 : 0, height: 2.5, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(3)))]))));
  Widget _emptyState(BuildContext context, VideoProvider videos) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Icon(Icons.video_library_rounded, color: Colors.white, size: 74), const SizedBox(height: 18), const Text('مكتبة الفيديو فارغة', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w800)), const SizedBox(height: 8), Text(videos.error ?? 'سيبحث التطبيق تلقائيًا عن فيديوهات الهاتف ويعرضها هنا.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.5)), const SizedBox(height: 26), FilledButton.icon(onPressed: videos.refreshDeviceVideos, icon: const Icon(Icons.sync), label: const Text('تحديث مكتبة الهاتف'))])));
}



class _GlassIntroTour extends StatefulWidget {
  const _GlassIntroTour({required this.onFinish});
  final VoidCallback onFinish;

  @override
  State<_GlassIntroTour> createState() => _GlassIntroTourState();
}

class _GlassIntroTourState extends State<_GlassIntroTour> {
  int _step = 0;

  static const _steps = <({IconData icon, String tab, String title, String body})>[
    (icon: Icons.home_rounded, tab: 'الرئيسية', title: 'الفيديوهات في مكان واحد', body: 'مرّر للأعلى والأسفل للتنقل بين الفيديوهات، واضغط على الفيديو للإيقاف أو التشغيل.'),
    (icon: Icons.search_rounded, tab: 'اكتشف', title: 'اكتشف محتوى جديداً', body: 'ابحث عن الفيديوهات والحسابات واستكشف المحتوى الذي يهمك.'),
    (icon: Icons.video_library_rounded, tab: 'مكتبة الفيديو', title: 'مكتبتك المحلية', body: 'افتح فيديوهات جهازك وتصفح المجلدات وشغّل ملفاتك بالمشغل المدمج.'),
    (icon: Icons.notifications_rounded, tab: 'التنبيهات', title: 'ابقَ على اطلاع', body: 'تابع التنبيهات والتفاعلات الجديدة من مكان واحد.'),
    (icon: Icons.person_rounded, tab: 'الملف الشخصي', title: 'مساحتك الشخصية', body: 'اعرض ملفك الشخصي ومحتواك وإعدادات حسابك.'),
  ];

  @override
  Widget build(BuildContext context) {
    final step = _steps[_step];
    final size = MediaQuery.sizeOf(context);
    return Material(
      color: Colors.black.withValues(alpha: .58),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  width: 440,
                  constraints: BoxConstraints(maxHeight: size.height * .72),
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xDD172322)
                        : const Color(0xDDF8FFFF),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: Colors.white.withValues(alpha: .34), width: 1.2),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 34, offset: const Offset(0, 18))],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.auto_awesome_rounded, color: Color(0xFF13B8A6), size: 19),
                          const SizedBox(width: 8),
                          const Expanded(child: Text('جولة سريعة في Plytired', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                          TextButton(onPressed: widget.onFinish, child: const Text('تخطي')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 260),
                        child: Container(
                          key: ValueKey(_step),
                          width: 78,
                          height: 78,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF13B8A6).withValues(alpha: .13),
                            border: Border.all(color: const Color(0xFF13B8A6).withValues(alpha: .35)),
                          ),
                          child: Icon(step.icon, size: 38, color: const Color(0xFF13B8A6)),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(step.tab, style: const TextStyle(color: Color(0xFF13B8A6), fontSize: 13, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 7),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Text(step.title, key: ValueKey('title$_step'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                      ),
                      const SizedBox(height: 9),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Text(step.body, key: ValueKey('body$_step'), textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.65, color: Theme.of(context).textTheme.bodyMedium?.color?.withValues(alpha: .78))),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(_steps.length, (i) => AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _step ? 22 : 7,
                          height: 7,
                          decoration: BoxDecoration(color: i == _step ? const Color(0xFF13B8A6) : Colors.grey.withValues(alpha: .38), borderRadius: BorderRadius.circular(8)),
                        )),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          if (_step > 0)
                            Expanded(child: OutlinedButton(onPressed: () => setState(() => _step--), child: const Text('السابق'))),
                          if (_step > 0) const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0A8F83), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 13)),
                              onPressed: () {
                                if (_step == _steps.length - 1) {
                                  widget.onFinish();
                                } else {
                                  setState(() => _step++);
                                }
                              },
                              child: Text(_step == _steps.length - 1 ? 'ابدأ الاستخدام' : 'التالي'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text('${_step + 1} من ${_steps.length}', style: TextStyle(fontSize: 11, color: Theme.of(context).textTheme.bodySmall?.color?.withValues(alpha: .6))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
