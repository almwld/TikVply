import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../models/video/video_model.dart';
import '../../providers/feed_provider.dart';
import '../../providers/video_settings_provider.dart';
import '../../services/video_playback_state_service.dart';
import '../../services/video_playback_coordinator.dart';
import '../../services/media_playback_service.dart';
import 'video_actions.dart';
import 'video_info.dart';

class VideoPage extends StatefulWidget {
  final VideoModel video;
  final VoidCallback? onCompleted;
  final bool isActive;
  const VideoPage({super.key, required this.video, this.onCompleted, this.isActive = true});
  @override State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> with WidgetsBindingObserver {
  static const _platform = MethodChannel('com.tikvply/player');
  VideoPlayerController? _controller;
  final _playback = VideoPlaybackStateService();
  Timer? _saveTimer;
  Timer? _hideTimer;
  Timer? _sleepTimer;
  bool _loading = true;
  bool _showControls = true;
  bool _locked = false;
  bool _fullscreen = false;
  bool _completionSent = false;
  bool _like = false;
  double _zoom = 1.0;
  late final TransformationController _zoomController;
  bool _lastPlaying = false;
  bool _inPip = false;
  Offset _likePosition = Offset.zero;
  Duration? _a;
  Duration? _b;
  int? _sleepMinutes;
  double? _scrubPositionMs;
  bool _abSeeking = false;
  final Object _mediaOwner = Object();
  int _openGeneration = 0;
  Future<void> _controlQueue = Future<void>.value();
  Future<void> _pendingDeactivation = Future<void>.value();
  Future<void> _lifecycleQueue = Future<void>.value();
  bool _resumeAfterLifecycle = false;

  VideoSettingsProvider get settings => context.read<VideoSettingsProvider>();
  bool get _network => widget.video.videoUrl.startsWith('http://') || widget.video.videoUrl.startsWith('https://');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _zoomController = TransformationController();
    _zoomController.addListener(_onZoomChanged);
    settings.addListener(_applySettings);
    _open();
  }

  @override
  void didUpdateWidget(covariant VideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        unawaited(_activateAfterDeactivation());
      } else {
        _openGeneration++;
        _pendingDeactivation = _deactivateController();
        _saveTimer?.cancel();
        WakelockPlus.disable();
        if (mounted) setState(() => _loading = false);
      }
    }
  }

  Future<void> _activateAfterDeactivation() async {
    await _pendingDeactivation;
    if (!mounted || !widget.isActive) return;
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      await _open();
      return;
    }
    MediaPlaybackService.setActiveHandler(_handleMediaAction, owner: _mediaOwner);
    if (settings.autoplay && !controller.value.isPlaying) {
      await _resumeActiveController(controller);
    }
  }

  Future<void> _deactivateController() async {
    await VideoPlaybackCoordinator.release(_mediaOwner);
  }

  Future<void> _stopForHandoff() async {
    _openGeneration++;
    _saveTimer?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      try {
        controller.removeListener(_listener);
      } catch (error) {
        debugPrint('TikVply listener removal during handoff failed: $error');
      }
      var initialized = false;
      try {
        initialized = controller.value.isInitialized;
      } catch (error) {
        debugPrint('TikVply controller state during handoff unavailable: $error');
      }
      if (initialized) {
        try {
          await _savePosition(controller.value.position);
        } catch (error) {
          debugPrint('TikVply playback position save during handoff failed: $error');
        }
      }
      var safeToHandoff = !initialized;
      if (initialized) {
        try {
          await controller.pause();
          safeToHandoff = true;
        } catch (error) {
          debugPrint('TikVply controller pause during handoff failed: $error');
        }
      }
      try {
        await controller.dispose();
        safeToHandoff = true;
      } catch (error) {
        debugPrint('TikVply controller disposal during handoff failed: $error');
      }
      if (!safeToHandoff) {
        throw StateError('تعذر إيقاف المشغل السابق؛ تم منع تشغيل مشغل آخر لتجنب التداخل');
      }
    }
    try {
      await MediaPlaybackService.stopAndClear(_mediaOwner);
    } catch (error) {
      debugPrint('TikVply media session cleanup failed: $error');
    }
    try {
      await WakelockPlus.disable();
    } catch (error) {
      debugPrint('TikVply wakelock cleanup failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _resumeActiveController(VideoPlayerController c) async {
    if (!mounted || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner) || !c.value.isInitialized) return;
    await c.play();
    if (!mounted || !widget.isActive || !identical(_controller, c)) return;
    _lastPlaying = c.value.isPlaying;
    await _syncWakelock();
    await MediaPlaybackService.start(title: widget.video.caption ?? 'Plytired video', playing: _lastPlaying, owner: _mediaOwner);
  }

  Future<void> _handleMediaAction(String action) async {
    if (!widget.isActive || !mounted) return;
    switch (action) {
      case 'toggle':
        await _togglePlay();
        break;
      case 'play':
        await _playOnly();
        break;
      case 'next':
        if (_completionSent) return;
        _completionSent = true;
        _playback.clearPosition(widget.video.id);
        widget.onCompleted?.call();
        break;
      case 'open':
        break;
    }
  }

  Future<void> _open() async {
    final generation = ++_openGeneration;
    if (!widget.isActive) {
      final previous = _controller;
      _controller = null;
      if (previous != null) {
        previous.removeListener(_listener);
        await previous.dispose();
      }
      if (mounted && generation == _openGeneration) setState(() => _loading = false);
      return;
    }

    final previous = _controller;
    _controller = null;
    _saveTimer?.cancel();
    _completionSent = false;
    if (previous != null) {
      previous.removeListener(_listener);
      await previous.dispose();
    }
    if (mounted && generation == _openGeneration) setState(() => _loading = true);
    await _pendingDeactivation;
    if (!mounted || generation != _openGeneration || !widget.isActive) return;
    await VideoPlaybackCoordinator.acquire(_mediaOwner, _stopForHandoff);
    if (!mounted || generation != _openGeneration || !widget.isActive) {
      await VideoPlaybackCoordinator.release(_mediaOwner);
      return;
    }
    VideoPlayerController? controller;
    try {
      controller = _network
          ? VideoPlayerController.networkUrl(Uri.parse(widget.video.videoUrl), videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: false, mixWithOthers: false))
          : VideoPlayerController.file(File(widget.video.videoUrl), videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: false, mixWithOthers: false));
      _controller = controller;
      controller.addListener(_listener);
      await controller.initialize().timeout(const Duration(seconds: 20));
      if (!controller.value.isInitialized || controller.value.duration <= Duration.zero) throw StateError('invalid video');
      await _applySettings();
      final saved = await _playback.loadPosition(widget.video.id);
      if (saved != null && saved > Duration.zero && saved < controller.value.duration - const Duration(seconds: 2)) await controller.seekTo(saved);
      if (!mounted || generation != _openGeneration || !widget.isActive) {
        controller.removeListener(_listener);
        await controller.dispose();
        if (identical(_controller, controller)) _controller = null;
        return;
      }
      setState(() => _loading = false);
      MediaPlaybackService.setActiveHandler(_handleMediaAction, owner: _mediaOwner);
      if (settings.autoplay) {
        await controller.play();
        if (!mounted || generation != _openGeneration || !widget.isActive || !identical(_controller, controller)) {
          controller.removeListener(_listener);
          await controller.pause();
          await controller.dispose();
          if (identical(_controller, controller)) _controller = null;
          return;
        }
        _lastPlaying = controller.value.isPlaying;
        await _syncWakelock();
        if (!mounted || generation != _openGeneration || !widget.isActive || !identical(_controller, controller)) return;
        await _syncMediaSession();
      }
      if (!mounted || generation != _openGeneration || !widget.isActive || !identical(_controller, controller)) return;
      _startSaving();
      _scheduleHide();
      final provider = context.read<VideoProvider>();
      await provider.updateVideoMetadata(widget.video.id, duration: controller.value.duration, aspectRatio: controller.value.aspectRatio);
      if (!mounted || generation != _openGeneration || !widget.isActive || !identical(_controller, controller)) return;
      await provider.incrementViews(widget.video.id);
    } catch (error, stack) {
      debugPrint('TikVply player open failed: $error');
      debugPrintStack(stackTrace: stack);
      final failed = controller;
      if (identical(_controller, failed)) {
        _controller = null;
        failed?.removeListener(_listener);
        if (failed != null) await failed.dispose();
      }
      if (!mounted || generation != _openGeneration) return;
      setState(() => _loading = false);
      if (widget.onCompleted != null) {
        Future<void>.delayed(const Duration(milliseconds: 180), () {
          if (mounted && !_completionSent) {
            _completionSent = true;
            widget.onCompleted!();
          }
        });
      }
    }
  }

  void _listener() {
    final c = _controller;
    if (c == null || !mounted || !c.value.isInitialized) return;
    if (c.value.duration > Duration.zero && c.value.position >= c.value.duration * 0.8) _playback.markWatched(widget.video.id);
    if (c.value.isPlaying != _lastPlaying) {
      _lastPlaying = c.value.isPlaying;
      unawaited(_syncWakelock());
      unawaited(MediaPlaybackService.update(playing: _lastPlaying));
    }
    if (c.value.hasError) {
      if (!_completionSent && widget.onCompleted != null) {
        _completionSent = true;
        widget.onCompleted!();
      }
      return;
    }
    final position = c.value.position;
    final duration = c.value.duration;
    if (_a != null && _b != null && position >= _b! - const Duration(milliseconds: 100) && !_abSeeking) {
      _abSeeking = true;
      unawaited(_seekTo(_a!).whenComplete(() => _abSeeking = false));
      return;
    }
    if (!settings.loop && !_completionSent && duration > Duration.zero && position >= duration - const Duration(milliseconds: 250)) {
      _completionSent = true;
      _playback.clearPosition(widget.video.id);
      widget.onCompleted?.call();
    }
  }

  Future<void> _syncMediaSession() async {
    if (!mounted || !widget.isActive) return;
    if (!settings.mediaNotifications) {
      await MediaPlaybackService.stopAndClear(_mediaOwner);
      MediaPlaybackService.setActiveHandler(_handleMediaAction, owner: _mediaOwner);
      return;
    }
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await MediaPlaybackService.start(
      title: widget.video.caption ?? 'Plytired video',
      playing: c.value.isPlaying,
      owner: _mediaOwner,
    );
  }

  Future<void> _syncWakelock() async {
    final c = _controller;
    if (c != null && c.value.isInitialized && c.value.isPlaying && settings.keepScreenAwake) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.disable();
    }
  }

  Future<void> _applySettings() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    try {
      await c.setLooping(settings.loop);
      await c.setVolume(settings.muted ? 0 : c.value.volume);
      await c.setPlaybackSpeed(settings.playbackSpeed);
      await _syncWakelock();
      if (widget.isActive) await _syncMediaSession();
    } catch (_) {}
  }

  void _startSaving() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final c = _controller;
      if (c != null && c.value.isInitialized && c.value.isPlaying) _savePosition(c.value.position);
    });
  }

  Future<void> _savePosition(Duration p) async {
    final duration = _controller?.value.duration ?? Duration.zero;
    if (p <= Duration.zero || duration <= Duration.zero || p >= duration) return;
    await _playback.savePosition(widget.video.id, p);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.isActive) return;
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;

    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _savePosition(c.value.position);
      if (!settings.backgroundPlayback && !_inPip) {
        // Remember only playback that was actually running before the app left
        // the foreground. The resume callback waits for the pause to finish.
        _resumeAfterLifecycle = c.value.isPlaying;
        _lifecycleQueue = _lifecycleQueue.then((_) async {
          if (!mounted || !widget.isActive || !identical(_controller, c)) return;
          await _pauseForBackground(c);
        }).catchError((_) {});
      } else {
        unawaited(_syncWakelock());
      }
    } else if (state == AppLifecycleState.resumed) {
      _inPip = false;
      unawaited(_restoreAfterLifecycle(c));
    }
  }

  Future<void> _restoreAfterLifecycle(VideoPlayerController c) async {
    await _lifecycleQueue;
    if (!mounted || !widget.isActive || !identical(_controller, c) ||
        !c.value.isInitialized || !VideoPlaybackCoordinator.owns(_mediaOwner)) {
      return;
    }

    final shouldResume = _resumeAfterLifecycle;
    _resumeAfterLifecycle = false;
    if (shouldResume && settings.autoplay && !c.value.isPlaying) {
      await _resumeActiveController(c);
      return;
    }
    await _syncWakelock();
    await _syncMediaSession();
  }

  Future<void> _pauseForBackground(VideoPlayerController c) async {
    if (!c.value.isInitialized || !identical(_controller, c)) return;
    if (c.value.isPlaying) await c.pause();
    _lastPlaying = false;
    await _syncWakelock();
    await MediaPlaybackService.stopAndClear(_mediaOwner);
  }

  Future<void> _toggleBackgroundPlayback() async {
    final enabled = !settings.backgroundPlayback;
    await settings.setBackgroundPlayback(enabled);
    if (!enabled) {
      final c = _controller;
      if (c != null && c.value.isInitialized) await _pauseForBackground(c);
    } else if (widget.isActive) {
      final c = _controller;
      if (c != null && c.value.isInitialized && c.value.isPlaying) {
        await _syncMediaSession();
      }
    }
  }

  Future<void> _enqueueControl(Future<void> Function() operation) {
    final next = _controlQueue.then((_) => operation());
    _controlQueue = next.catchError((_) {});
    return next;
  }

  Future<void> _playOnly() => _enqueueControl(() async {
    final c = _controller;
    if (_locked || c == null || !c.value.isInitialized || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;
    if (!c.value.isPlaying) await c.play();
    if (!mounted || !widget.isActive || !identical(_controller, c)) return;
    _lastPlaying = c.value.isPlaying;
    await _syncWakelock();
    await _syncMediaSession();
    if (mounted) {
      setState(() => _showControls = true);
      _scheduleHide();
    }
  });

  Future<void> _togglePlay() => _enqueueControl(() async {
    final c = _controller;
    if (_locked || c == null || !c.value.isInitialized || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
    if (!mounted || !widget.isActive || !identical(_controller, c)) return;
    _lastPlaying = c.value.isPlaying;
    await _syncWakelock();
    await MediaPlaybackService.update(playing: _lastPlaying);
    setState(() => _showControls = true);
    _scheduleHide();
  });

  void _tap() {
    if (_locked) return;
    setState(() => _showControls = true);
    _scheduleHide();
  }

  void _onZoomChanged() {
    if (!mounted) return;
    final scale = _zoomController.value.getMaxScaleOnAxis().clamp(1.0, 3.0).toDouble();
    if ((scale - _zoom).abs() > 0.01) setState(() => _zoom = scale);
  }

  void _resetZoom() {
    _zoomController.value = Matrix4.identity();
    if (mounted && _zoom != 1.0) setState(() => _zoom = 1.0);
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_showControls || _locked) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  Future<void> _seekTo(Duration target) => _enqueueControl(() async {
    final c = _controller;
    if (!mounted || !widget.isActive || c == null || !c.value.isInitialized) return;
    final duration = c.value.duration;
    final bounded = target < Duration.zero
        ? Duration.zero
        : target > duration
            ? duration
            : target;
    await c.seekTo(bounded);
    if (!mounted || !widget.isActive || !identical(_controller, c)) return;
    setState(() {
      _scrubPositionMs = null;
      _showControls = true;
    });
    _scheduleHide();
  });

  void _seek(int seconds) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    unawaited(_seekTo(c.value.position + Duration(seconds: seconds)));
  }

  void _doubleTap(TapDownDetails details) {
    if (_locked) return;
    final width = MediaQuery.sizeOf(context).width;
    if (details.localPosition.dx < width / 3) {
      _seek(-settings.skipSeconds);
      return;
    }
    if (details.localPosition.dx > width * 2 / 3) {
      _seek(settings.skipSeconds);
      return;
    }
    if (!widget.video.isLiked) context.read<VideoProvider>().likeVideo(widget.video.id);
    setState(() {
      _like = true;
      _likePosition = details.localPosition;
    });
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _like = false);
    });
  }

  Future<void> _fullscreenToggle() async {
    _fullscreen = !_fullscreen;
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
  }

  Future<void> _pip() async {
    try {
      final available = await _platform.invokeMethod<bool>('isPipAvailable') ?? false;
      if (!available) return;
      final c = _controller;
      if (c == null || !c.value.isInitialized) return;
      final entered = await _platform.invokeMethod<bool>('enterPip') ?? false;
      if (!entered) return;
      _inPip = true;
      await _syncWakelock();
      await _syncMediaSession();
    } catch (_) {}
  }

  void _lock() {
    _hideTimer?.cancel();
    setState(() {
      _locked = !_locked;
      _showControls = true;
    });
    if (!_locked) _scheduleHide();
  }

  void _sleep(int? minutes) {
    _sleepTimer?.cancel();
    _sleepMinutes = minutes;
    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        unawaited(_enqueueControl(() async {
          final c = _controller;
          if (c != null && c.value.isInitialized && c.value.isPlaying) {
            await c.pause();
            _lastPlaying = false;
            await _syncWakelock();
            await MediaPlaybackService.update(playing: false, owner: _mediaOwner);
          }
          _sleepMinutes = null;
          if (mounted) setState(() {});
        }));
      });
    }
    setState(() {});
  }

  void _ab() {
    final position = _controller?.value.position ?? Duration.zero;
    if (_a == null) {
      setState(() {
        _a = position;
        _b = null;
      });
    } else if (_b == null && position > _a!) {
      setState(() => _b = position);
    } else {
      setState(() {
        _a = null;
        _b = null;
      });
    }
  }

  void _sleepMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.grey[900],
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('مؤقت النوم', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
            for (final minutes in [15, 30, 60, 90])
              ListTile(
                leading: const Icon(Icons.schedule, color: Colors.white),
                title: Text('$minutes دقيقة', style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(c);
                  _sleep(minutes);
                },
              ),
            ListTile(
              leading: const Icon(Icons.timer_off, color: Colors.white),
              title: const Text('إيقاف المؤقت', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(c);
                _sleep(null);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _hideTimer?.cancel();
    _sleepTimer?.cancel();
    final c = _controller;
    if (c != null && c.value.isInitialized) _savePosition(c.value.position);
    settings.removeListener(_applySettings);
    _zoomController.removeListener(_onZoomChanged);
    _zoomController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(VideoPlaybackCoordinator.release(_mediaOwner));
    WakelockPlus.disable();
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.light, statusBarBrightness: Brightness.dark, systemNavigationBarColor: Colors.black, systemNavigationBarIconBrightness: Brightness.light),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_loading || _controller == null || !_controller!.value.isInitialized) const _VideoLoadingIndicator() else _video(),
            if (!_loading && _controller != null && _controller!.value.isInitialized && !_locked) _controls(),
            if (_locked)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 8,
                left: 8,
                child: IconButton(onPressed: _lock, tooltip: 'فتح القفل', icon: const Icon(Icons.lock_rounded, color: Colors.white)),
              ),
            if (_like)
              Positioned(left: _likePosition.dx - 50, top: _likePosition.dy - 50, child: const Icon(Icons.favorite_rounded, color: AppColors.secondary, size: 100)),
          ],
        ),
      ),
    );
  }

  Widget _video() {
    final c = _controller!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _tap,
      onDoubleTapDown: _doubleTap,
      onHorizontalDragEnd: settings.gesturesEnabled
          ? (details) {
              if (_zoom > 1.05) return;
              final velocity = details.primaryVelocity ?? 0;
              if (velocity.abs() > 300) _seek(velocity < 0 ? settings.skipSeconds : -settings.skipSeconds);
            }
          : null,
      child: Center(
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: c,
          builder: (_, value, __) {
            if (!value.isInitialized) return const _VideoLoadingIndicator();
            final fit = switch (settings.fitMode) {
              VideoFitMode.cover => BoxFit.cover,
              VideoFitMode.contain => BoxFit.contain,
              VideoFitMode.fill => BoxFit.fill,
            };
            return InteractiveViewer(
              transformationController: _zoomController,
              minScale: 1.0,
              maxScale: 3.0,
              scaleEnabled: true,
              panEnabled: false,
              boundaryMargin: EdgeInsets.zero,
              clipBehavior: Clip.hardEdge,
              child: SizedBox.expand(
                child: FittedBox(
                  fit: fit,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: value.size.width,
                    height: value.size.height,
                    child: VideoPlayer(c),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _controls() {
    return Stack(
      children: [
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(child: _TopGradient()),
        ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 4,
          right: 4,
          child: Row(
            children: [
              IconButton(
                onPressed: _pip,
                tooltip: 'صورة داخل صورة',
                icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
              ),
              IconButton(
                onPressed: _fullscreenToggle,
                tooltip: 'ملء الشاشة',
                icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
              ),
              IconButton(
                onPressed: _lock,
                tooltip: 'قفل',
                icon: const Icon(Icons.lock_open_rounded, color: Colors.white),
              ),
            ],
          ),
        ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 8,
          left: 8,
          child: Row(
            children: [
              _SmallAction(
                icon: Icons.timer,
                label: _sleepMinutes == null ? 'مؤقت' : '$_sleepMinutesد',
                onTap: _sleepMenu,
              ),
              const SizedBox(width: 6),
              _SmallAction(
                icon: settings.backgroundPlayback ? Icons.headphones_rounded : Icons.headphones_outlined,
                label: 'خلفية',
                onTap: _toggleBackgroundPlayback,
              ),
              const SizedBox(width: 6),
              _SmallAction(
                icon: Icons.repeat,
                label: _b == null ? 'A-B' : 'A-B ✓',
                onTap: _ab,
              ),
            ],
          ),
        ),
        Positioned(
          left: 78,
          right: 12,
          bottom: 112,
          child: IgnorePointer(child: VideoInfo(video: widget.video)),
        ),
        Positioned(
          right: 10,
          bottom: 112,
          child: VideoActions(video: widget.video),
        ),
        if (_zoom > 1.05)
          Positioned(
            left: 12,
            bottom: 225,
            child: Material(
              color: Colors.black54,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'إعادة حجم الفيديو',
                onPressed: _resetZoom,
                icon: const Icon(Icons.fit_screen_rounded, color: Colors.white),
              ),
            ),
          ),
        if (_showControls && _controller != null)
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: _controller!,
            builder: (_, value, __) {
              final maxMs = value.duration.inMilliseconds.toDouble().clamp(1.0, double.infinity).toDouble();
              final positionMs = value.position.inMilliseconds.toDouble().clamp(0.0, maxMs).toDouble();
              return Stack(
                fit: StackFit.expand,
                children: [
                  Align(
                    alignment: Alignment.center,
                    child: AnimatedOpacity(
                      opacity: _showControls ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _togglePlay,
                        child: Icon(
                          value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 48,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    // Keep transport buttons above the bottom edge, in the
                    // lower-middle control zone rather than at screen center.
                    bottom: MediaQuery.paddingOf(context).bottom +
                        MediaQuery.sizeOf(context).height * 0.20 + 12,
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(
                            value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                          ),
                          onPressed: _togglePlay,
                        ),
                        IconButton(
                          icon: const Icon(Icons.replay_10_rounded, color: Colors.white),
                          onPressed: () => _seek(-settings.skipSeconds),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.forward_10_rounded, color: Colors.white),
                          onPressed: () => _seek(settings.skipSeconds),
                        ),
                        IconButton(
                          icon: Icon(
                            value.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () => _controller?.setVolume(value.volume == 0 ? 1 : 0),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: MediaQuery.paddingOf(context).bottom + 2,
                    child: Directionality(
                      textDirection: TextDirection.rtl,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                          overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                          activeTrackColor: AppColors.primary,
                          inactiveTrackColor: Colors.white38,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          min: 0,
                          max: maxMs,
                          value: (_scrubPositionMs ?? positionMs).clamp(0.0, maxMs),
                          onChanged: (position) => setState(() => _scrubPositionMs = position),
                          onChangeEnd: (position) => unawaited(_seekTo(Duration(milliseconds: position.round()))),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _SmallAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _SmallAction({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, color: Colors.white, size: 18), const SizedBox(width: 4), Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))]),
          ),
        ),
      );
}

class _TopGradient extends StatelessWidget {
  const _TopGradient();
  @override
  Widget build(BuildContext context) => Container(height: 140, decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black54, Colors.transparent])));
}

class _VideoLoadingIndicator extends StatelessWidget {
  const _VideoLoadingIndicator();
  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFF101817),
    child: Center(child: CircularProgressIndicator(color: Colors.white70)),
  );
}
