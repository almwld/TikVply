import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cross_file/cross_file.dart';

import '../../models/video/video_model.dart';
import '../../providers/video_settings_provider.dart';
import '../../providers/feed_provider.dart';
import '../../services/media_playback_service.dart';
import '../../services/video_playback_coordinator.dart';
import 'video_actions.dart';
import 'video_info.dart';

/// Stable local-media player backed directly by libmpv through media_kit.
/// This is intentionally separate from the legacy video_player screen so a
/// broken/unsupported file can never leave the browser's shimmer mounted forever.
class MxVideoPage extends StatefulWidget {
  final VideoModel video;
  final VoidCallback? onCompleted;
  final bool isActive;
  final bool showSocialOverlay;
  final ValueChanged<bool>? onShuffleChanged;

  const MxVideoPage({super.key, required this.video, this.onCompleted, this.isActive = true, this.showSocialOverlay = false, this.onShuffleChanged});

  @override
  State<MxVideoPage> createState() => _MxVideoPageState();
}

class _MxVideoPageState extends State<MxVideoPage> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final Player _player;
  late final VideoController _videoController;
  StreamSubscription<bool>? _completedSubscription;
  StreamSubscription<String>? _errorSubscription;
  Timer? _wakeTimer;
  bool _loading = true;
  bool _failed = false;
  bool _softwareFallbackAttempted = false;
  bool _completedSent = false;
  String? _error;
  double _subtitleFontSize = 20;
  String? _edgeGestureMode;
  double _edgeGestureStartValue = 0.5;
  double _edgeGestureValue = 0.5;
  bool _brightnessChanged = false;
  int _openGeneration = 0;
  Future<void> _pendingDeactivation = Future<void>.value();
  final Object _mediaOwner = Object();
  late final AnimationController _enhancementController;
  bool _showEnhancementEffect = false;
  bool _toolsExpanded = false;
  bool _shuffleEnabled = false;
  bool _lifecycleBackgrounded = false;
  bool _wasPlayingBeforeBackground = false;
  Future<void> _lifecycleQueue = Future<void>.value();
  final GlobalKey _playerCaptureKey = GlobalKey();

  VideoSettingsProvider get settings => context.read<VideoSettingsProvider>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enhancementController = AnimationController(vsync: this, duration: const Duration(milliseconds: 1250))
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _showEnhancementEffect = false);
        }
      });
    settings.addListener(_applySettings);
    _player = Player(
      configuration: const PlayerConfiguration(
        muted: false,
        libass: true,
      ),
    );
    _videoController = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        // Let libmpv select a compatible decoder per stream. Forcing MediaCodec
        // can reject files that the software decoder could otherwise play.
        enableHardwareAcceleration: true,
        hwdec: 'auto',
        scale: 1.0,
      ),
    );
    _completedSubscription = _player.stream.completed.listen((completed) {
      if (completed && widget.isActive && !_completedSent) {
        _completedSent = true;
        widget.onCompleted?.call();
      }
    });
    _errorSubscription = _player.stream.error.listen((message) {
      if (!mounted || !widget.isActive || message.isEmpty) return;
      debugPrint('TikVply media_kit error: $message');
      if (!_softwareFallbackAttempted) {
        unawaited(_retryWithSoftwareDecoder(message));
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
        _error = _friendlyPlaybackError(message);
      });
    });
    if (widget.isActive) {
      MediaPlaybackService.setActiveHandler(_handleMediaAction, owner: _mediaOwner);
      unawaited(_open());
    }
  }

  @override
  void didUpdateWidget(covariant MxVideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive == widget.isActive) return;
    if (widget.isActive) {
      unawaited(_activatePlayer());
    } else {
      _openGeneration++;
      _pendingDeactivation = _deactivatePlayer();
      _updateWakeLock(false);
    }
  }

  Future<void> _deactivatePlayer() async {
    await VideoPlaybackCoordinator.release(_mediaOwner);
    if (_brightnessChanged) {
      try {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
      } catch (error) {
        debugPrint('TikVply brightness reset failed: $error');
      }
      _brightnessChanged = false;
    }
    _updateWakeLock(false);
  }

  Future<void> _stopForHandoff() async {
    _openGeneration++;
    _wakeTimer?.cancel();
    var safeToHandoff = false;
    try {
      await _player.pause();
      safeToHandoff = true;
    } catch (error) {
      debugPrint('TikVply media_kit handoff pause failed: $error');
    }
    try {
      await _player.stop();
      safeToHandoff = true;
    } catch (error) {
      debugPrint('TikVply media_kit handoff stop failed: $error');
    }
    try {
      await MediaPlaybackService.stopAndClear(_mediaOwner);
    } catch (error) {
      debugPrint('TikVply media session cleanup failed: $error');
    } finally {
      _updateWakeLock(false);
    }
    if (!safeToHandoff) {
      throw StateError('تعذر إيقاف المشغل السابق؛ تم منع تشغيل مشغل آخر لتجنب التداخل');
    }
  }

  Future<void> _activatePlayer() async {
    if (!await _settlePendingDeactivation()) return;
    if (!mounted || !widget.isActive) return;
    MediaPlaybackService.setActiveHandler(_handleMediaAction, owner: _mediaOwner);
    await _open();
  }

  /// A failed release future remains failed forever. Recover it once, clear
  /// the coordinator lease explicitly, and replace the failed future so the
  /// next _open() does not immediately fail on the same stale Future.
  Future<bool> _settlePendingDeactivation() async {
    try {
      await _pendingDeactivation;
      _pendingDeactivation = Future<void>.value();
      return true;
    } catch (error, stackTrace) {
      debugPrint('TikVply tab deactivation failed; recovering player: $error');
      debugPrintStack(stackTrace: stackTrace);
      try {
        await _player.stop();
        await VideoPlaybackCoordinator.release(_mediaOwner);
        _pendingDeactivation = Future<void>.value();
        return true;
      } catch (recoveryError, recoveryStack) {
        debugPrint('TikVply player reactivation recovery failed: $recoveryError');
        debugPrintStack(stackTrace: recoveryStack);
        if (mounted && widget.isActive) {
          setState(() {
            _loading = false;
            _failed = true;
            _error = 'تعذر إعادة تهيئة المشغّل بعد تبديل التبويب. اضغط إعادة المحاولة.';
          });
        }
        return false;
      }
    }
  }

  Future<void> _handleMediaAction(String action) async {
    if (!mounted || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;
    switch (action) {
      case 'toggle':
        await _togglePlay();
        break;
      case 'play':
        if (!_player.state.playing && !_failed) {
          await _player.play();
          _updateWakeLock(true);
          await _syncMediaSession(true);
        }
        break;
      case 'next':
        widget.onCompleted?.call();
        break;
      case 'open':
        break;
    }
  }

  Future<void> _applySettings() async {
    if (!mounted || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner) || _failed) return;
    try {
      await _player.setRate(settings.playbackSpeed);
      await _player.setVolume(settings.muted ? 0 : 100);
      await _player.setPlaylistMode(settings.loop ? PlaylistMode.single : PlaylistMode.none);
      final nativePlayer = _player.platform;
      if (nativePlayer is NativePlayer) {
        await nativePlayer.setProperty('hwdec', settings.hardwareDecoderEnabled ? 'auto' : 'no');
      }
      await _applyVideoEnhancement();
      if (_player.state.playing) _updateWakeLock(true);
    } catch (error) {
      debugPrint('TikVply media settings update failed: $error');
    }
  }


  /// Applies optional libmpv filters to decoded frames. Hardware decoding
  /// remains enabled, but lavfi post-processing may use CPU resources.
  Future<void> _applyVideoEnhancement() async {
    if (!mounted || !widget.isActive) return;
    final filter = switch (settings.videoEnhancement) {
      VideoEnhancement.off => '',
      VideoEnhancement.light =>
        'lavfi=[hqdn3d=1.0:1.0:3.0:3.0,unsharp=5:5:0.35:5:5:0.0]',
      VideoEnhancement.medium =>
        'lavfi=[hqdn3d=1.5:1.5:5.0:5.0,unsharp=5:5:0.55:5:5:0.0]',
      VideoEnhancement.strong =>
        'lavfi=[hqdn3d=2.0:2.0:7.0:7.0,unsharp=5:5:0.75:5:5:0.0]',
    };
    try {
      final platformPlayer = _player.platform;
      if (platformPlayer is NativePlayer) {
        await platformPlayer.setProperty('vf', filter);
      }
    } catch (error) {
      // Optional processing must never interrupt video playback.
      debugPrint('TikVply video enhancement unavailable: $error');
    }
  }

  Future<void> _syncMediaSession(bool playing) async {
    if (!settings.mediaNotifications) {
      await MediaPlaybackService.stopAndClear(_mediaOwner);
      return;
    }
    if (playing) {
      await MediaPlaybackService.start(
        title: widget.video.caption ?? 'Plytired video',
        playing: true,
        owner: _mediaOwner,
      );
    } else {
      await MediaPlaybackService.update(playing: playing, owner: _mediaOwner);
    }
  }

  Future<void> _open() async {
    final generation = ++_openGeneration;
    if (!await _settlePendingDeactivation()) return;
    if (!mounted || !widget.isActive || generation != _openGeneration) return;
    await VideoPlaybackCoordinator.acquire(_mediaOwner, _stopForHandoff);
    if (!mounted || !widget.isActive || generation != _openGeneration) {
      await VideoPlaybackCoordinator.release(_mediaOwner);
      return;
    }
    _completedSent = false;
    _softwareFallbackAttempted = false;
    setState(() {
      _loading = true;
      _failed = false;
      _error = null;
    });
    final path = widget.video.videoUrl;
    try {
      if (!path.startsWith('http://') && !path.startsWith('https://')) {
        final file = File(path);
        if (!await file.exists()) {
          throw StateError('الملف غير موجود');
        }
      }

      await _player.setPlaylistMode(PlaylistMode.none);
      await _player.setRate(settings.playbackSpeed);
      await _player.setVolume(settings.muted ? 0 : 100);
      await _player.setPlaylistMode(settings.loop ? PlaylistMode.single : PlaylistMode.none);

      // Respect the user's hardware-decoder preference.
      final platformPlayer = _player.platform;
      if (platformPlayer is NativePlayer) {
        await platformPlayer.setProperty('hwdec', settings.hardwareDecoderEnabled ? 'auto' : 'no');
      }
      // Bound open() so unreadable media never leaves the loading shimmer stuck.
      await _player.open(Media(path), play: false).timeout(const Duration(seconds: 25));

      if (!mounted || !widget.isActive || generation != _openGeneration) {
        await _player.stop();
        return;
      }
      // Apply frame filters after the media is loaded so libmpv has an
      // active video chain to attach them to.
      await _applyVideoEnhancement();
      if (!mounted || !widget.isActive || generation != _openGeneration) return;

      setState(() {
        _loading = false;
        _failed = false;
      });

      // Keep the social feed counters and aspect-ratio metadata in sync with
      // the MX playback engine just as the legacy feed player did.
      try {
        final provider = context.read<VideoProvider>();
        final width = _player.state.width ?? 0;
        final height = _player.state.height ?? 0;
        await provider.updateVideoMetadata(
          widget.video.id,
          duration: _player.state.duration,
          aspectRatio: width > 0 && height > 0
              ? width / height
              : widget.video.aspectRatio,
        );
        await provider.incrementViews(widget.video.id);
      } catch (error) {
        debugPrint('TikVply feed metadata update skipped: $error');
      }

      if (settings.autoplay) {
        await _player.play();
        if (!mounted || !widget.isActive || generation != _openGeneration) {
          await _player.pause();
          return;
        }
        _updateWakeLock(true);
        await _syncMediaSession(true);
      }
    } catch (error, stack) {
      debugPrint('TikVply media_kit open failed: $error');
      debugPrintStack(stackTrace: stack);
      if (!mounted || !widget.isActive || generation != _openGeneration) return;
      if (!_softwareFallbackAttempted) {
        await _retryWithSoftwareDecoder(error.toString());
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
        _error = _friendlyPlaybackError(error.toString());
      });
      _completeAfterFailure(generation);
    }
  }

  String _friendlyPlaybackError(String message) {
    final value = message.toLowerCase();
    if (value.contains('permission') || value.contains('denied') || value.contains('access')) {
      return 'لا يملك التطبيق صلاحية قراءة هذا الفيديو. تحقق من إذن الصور والفيديوهات.';
    }
    if (value.contains('network') || value.contains('http') || value.contains('connection') || value.contains('timeout')) {
      return 'تعذر الوصول إلى الفيديو. تحقق من الاتصال أو صلاحية الرابط.';
    }
    if (value.contains('codec') || value.contains('decoder') || value.contains('format') || value.contains('unsupported')) {
      return 'ترميز هذا الفيديو أو تنسيقه غير مدعوم على هذا الجهاز.';
    }
    return 'تعذر تشغيل الفيديو. قد يكون الملف تالفاً أو بصيغة/ترميز غير مدعوم.';
  }

  Future<void> _retryWithSoftwareDecoder(String reason) async {
    if (_softwareFallbackAttempted || !mounted || !widget.isActive) return;
    _softwareFallbackAttempted = true;
    final generation = ++_openGeneration;
    debugPrint('TikVply retrying media with software decoding: $reason');
    setState(() {
      _loading = true;
      _failed = false;
      _error = null;
    });
    try {
      await _player.stop();
      final platformPlayer = _player.platform;
      if (platformPlayer is NativePlayer) {
        await platformPlayer.setProperty('hwdec', settings.hardwareDecoderEnabled ? 'auto' : 'no');
      }
      await _player.open(Media(widget.video.videoUrl), play: false)
          .timeout(const Duration(seconds: 25));
      if (!mounted || !widget.isActive || generation != _openGeneration) return;
      await _applyVideoEnhancement();
      if (!mounted || !widget.isActive || generation != _openGeneration) return;
      setState(() {
        _loading = false;
        _failed = false;
      });
      if (settings.autoplay) {
        await _player.play();
        if (!mounted || !widget.isActive || generation != _openGeneration) {
          await _player.pause();
          return;
        }
        _updateWakeLock(true);
        await _syncMediaSession(true);
      }
    } catch (error, stack) {
      debugPrint('TikVply software decoder retry failed: $error');
      debugPrintStack(stackTrace: stack);
      if (!mounted || !widget.isActive || generation != _openGeneration) return;
      setState(() {
        _loading = false;
        _failed = true;
        _error = _friendlyPlaybackError(error.toString());
      });
      _completeAfterFailure(generation);
    }
  }

  void _completeAfterFailure(int generation) {
    if (_completedSent || widget.onCompleted == null) return;
    _completedSent = true;
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (mounted && widget.isActive && generation == _openGeneration) {
        widget.onCompleted?.call();
      }
    });
  }

  void _updateWakeLock(bool playing) {
    _wakeTimer?.cancel();
    if (playing && settings.keepScreenAwake) {
      WakelockPlus.enable();
    } else {
      _wakeTimer = Timer(const Duration(milliseconds: 100), WakelockPlus.disable);
    }
  }

  Future<void> _togglePlay() async {
    if (_failed || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;
    await _player.playOrPause();
    final playing = _player.state.playing;
    _updateWakeLock(playing);
    await _syncMediaSession(playing);
  }

  Future<void> _seekBy(int seconds) async {
    if (_failed || !widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;
    final target = _player.state.position + Duration(seconds: seconds);
    final duration = _player.state.duration;
    final bounded = target < Duration.zero
        ? Duration.zero
        : target > duration
            ? duration
            : target;
    await _player.seek(bounded);
  }

  Future<void> _beginEdgeGesture(DragStartDetails details) async {
    final width = MediaQuery.sizeOf(context).width;
    _edgeGestureMode = details.globalPosition.dx < width / 2
        ? 'brightness'
        : 'volume';
    try {
      _edgeGestureStartValue = _edgeGestureMode == 'brightness'
          ? await ScreenBrightness.instance.application
          : (_player.state.volume / 100).clamp(0.0, 1.0).toDouble();
    } catch (_) {
      _edgeGestureStartValue = _edgeGestureMode == 'brightness'
          ? 0.5
          : (_player.state.volume / 100).clamp(0.0, 1.0);
    }
    _edgeGestureValue = _edgeGestureStartValue;
    if (mounted) setState(() {});
  }

  void _updateEdgeGesture(DragUpdateDetails details) {
    if (_edgeGestureMode == null || !widget.isActive) return;
    final height = MediaQuery.sizeOf(context).height;
    final change = -details.delta.dy / height;
    _edgeGestureValue = (_edgeGestureValue + change).clamp(0.0, 1.0).toDouble();
    if (_edgeGestureMode == 'brightness') {
      _brightnessChanged = true;
      unawaited(ScreenBrightness.instance.setApplicationScreenBrightness(_edgeGestureValue));
    } else {
      unawaited(_player.setVolume(_edgeGestureValue * 100));
    }
    if (mounted) setState(() {});
  }

  void _endEdgeGesture(DragEndDetails details) {
    if (mounted) setState(() => _edgeGestureMode = null);
  }


  Future<void> _pickExternalSubtitle() async {
    if (!widget.isActive || _failed) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'srt', 'ass', 'ssa', 'smi', 'sami', 'sub', 'idx',
          'mpl', 'mpl2', 'txt', 'pjs', 'vtt', 'webvtt', 'sup',
        ],
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.single.path;
      if (path == null || path.isEmpty) {
        throw StateError('تعذر الوصول إلى ملف الترجمة المحدد');
      }
      final file = File(path);
      if (!await file.exists()) {
        throw StateError('ملف الترجمة غير موجود');
      }
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(
          Uri.file(file.path).toString(),
          title: file.uri.pathSegments.isEmpty
              ? 'ترجمة خارجية'
              : file.uri.pathSegments.last,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تحميل مسار الترجمة')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تحميل الترجمة: $error')),
      );
    }
  }

  Future<void> _showSubtitleMenu() async {
    if (!widget.isActive || _failed) return;
    final tracks = _player.state.tracks.subtitle;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'الترجمة',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                ListTile(
                  leading: const Icon(Icons.subtitles_off_outlined),
                  title: const Text('إيقاف الترجمة'),
                  onTap: () async {
                    await _player.setSubtitleTrack(SubtitleTrack.no());
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('اختيار تلقائي'),
                  onTap: () async {
                    await _player.setSubtitleTrack(SubtitleTrack.auto());
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
                if (tracks.isNotEmpty) ...[
                  const Divider(),
                  const Text('المسارات المدمجة', style: TextStyle(fontWeight: FontWeight.w700)),
                  ...tracks.map((track) => ListTile(
                    dense: true,
                    leading: const Icon(Icons.closed_caption_outlined),
                    title: Text(track.title?.isNotEmpty == true
                        ? track.title!
                        : 'مسار ${track.id}'),
                    subtitle: track.language == null ? null : Text(track.language!),
                    trailing: _player.state.track.subtitle.id == track.id
                        ? const Icon(Icons.check_circle, color: Colors.teal)
                        : null,
                    onTap: () async {
                      await _player.setSubtitleTrack(track);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  )),
                ],
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('تحميل ترجمة من الجهاز'),
                  subtitle: const Text('SRT · ASS · SSA · SMI · VobSub · PGS · VTT وغيرها'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickExternalSubtitle();
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.text_fields),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('حجم نص الترجمة')),
                    Text('${_subtitleFontSize.round()}'),
                  ],
                ),
                Slider(
                  min: 14,
                  max: 34,
                  divisions: 10,
                  value: _subtitleFontSize,
                  onChanged: (value) {
                    setState(() => _subtitleFontSize = value);
                    setSheetState(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _enhancementLabel(VideoEnhancement value) => switch (value) {
        VideoEnhancement.off => 'إيقاف التحسين',
        VideoEnhancement.light => 'تحسين خفيف',
        VideoEnhancement.medium => 'تحسين متوسط',
        VideoEnhancement.strong => 'تحسين قوي',
      };

  void _showEnhancementMenu() {
    if (!widget.isActive || _loading || _failed) return;
    setState(() => _showEnhancementEffect = true);
    _enhancementController.forward(from: 0);
    unawaited(_openEnhancementOptions());
  }

  Future<void> _openEnhancementOptions() async {
    const options = <VideoEnhancement, String>{
      VideoEnhancement.off: 'إيقاف التحسين',
      VideoEnhancement.light: 'تحسين خفيف',
      VideoEnhancement.medium: 'تحسين متوسط',
      VideoEnhancement.strong: 'تحسين قوي',
    };
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.auto_awesome),
              title: Text('Smart Enhance'),
              subtitle: Text('تحسين الصورة أثناء التشغيل دون تعديل الملف الأصلي. قد تستهلك المستويات الأعلى طاقة معالجة أكبر.'),
            ),
            ...options.entries.map((entry) => ListTile(
              title: Text(entry.value),
              trailing: settings.videoEnhancement == entry.key
                  ? const Icon(Icons.check_circle, color: Colors.teal)
                  : null,
              onTap: () async {
                await settings.setVideoEnhancement(entry.key);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            )),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showPlaybackSpeedMenu() async {
    if (!widget.isActive || _loading || _failed) return;
    const speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0];
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.speed_rounded),
              title: Text('سرعة التشغيل'),
            ),
            ...speeds.map((speed) => ListTile(
              title: Text(speed == 1.0 ? '1x · عادي' : '${speed}x'),
              trailing: (settings.playbackSpeed - speed).abs() < 0.001
                  ? const Icon(Icons.check_circle, color: Colors.teal)
                  : null,
              onTap: () async {
                await settings.setPlaybackSpeed(speed);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
            )),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _retry() async {
    if (!widget.isActive) return;
    _completedSent = false;
    setState(() {
      _loading = true;
      _failed = false;
      _error = null;
    });
    await _player.stop();
    await _open();
  }

  Future<void> _enqueueLifecycleOperation(
    Future<void> Function() operation,
  ) {
    final next = _lifecycleQueue.then((_) => operation());
    _lifecycleQueue = next.catchError((Object error, StackTrace stackTrace) {
      debugPrint('TikVply playback lifecycle operation failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    });
    return next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.isActive || !VideoPlaybackCoordinator.owns(_mediaOwner)) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      // Android may emit inactive and paused back-to-back. Capture the
      // pre-background state only once, before the queued pause is executed.
      if (!_lifecycleBackgrounded) {
        _lifecycleBackgrounded = true;
        _wasPlayingBeforeBackground = _player.state.playing;
      }

      unawaited(_enqueueLifecycleOperation(() async {
        if (!mounted ||
            !widget.isActive ||
            !VideoPlaybackCoordinator.owns(_mediaOwner)) {
          return;
        }

        if (!settings.backgroundPlayback) {
          if (_player.state.playing) await _player.pause();
          _updateWakeLock(false);
          await MediaPlaybackService.stopAndClear(_mediaOwner);
        } else if (_player.state.playing) {
          await _syncMediaSession(true);
          _updateWakeLock(true);
        }
      }));
      return;
    }

    if (state == AppLifecycleState.resumed && _lifecycleBackgrounded) {
      unawaited(_enqueueLifecycleOperation(() async {
        if (!mounted ||
            !widget.isActive ||
            !VideoPlaybackCoordinator.owns(_mediaOwner)) {
          return;
        }

        // This runs after every queued background pause. Never decide whether
        // to resume from a stale pre-pause playing flag.
        final shouldResume =
            _wasPlayingBeforeBackground || settings.autoplay;
        _lifecycleBackgrounded = false;
        _wasPlayingBeforeBackground = false;

        if (shouldResume && !_failed) {
          if (!_player.state.playing) await _player.play();
          if (!mounted ||
              !widget.isActive ||
              !VideoPlaybackCoordinator.owns(_mediaOwner)) {
            return;
          }
          final playing = _player.state.playing;
          _updateWakeLock(playing);
          await _syncMediaSession(playing);
        } else {
          _updateWakeLock(false);
          await MediaPlaybackService.stopAndClear(_mediaOwner);
        }
      }));
    }
  }

  @override
  void dispose() {
    _enhancementController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    settings.removeListener(_applySettings);
    _completedSubscription?.cancel();
    _errorSubscription?.cancel();
    _wakeTimer?.cancel();
    WakelockPlus.disable();
    unawaited(_disposePlayer());
    super.dispose();
  }

  Future<void> _disposePlayer() async {
    await VideoPlaybackCoordinator.release(_mediaOwner);
    if (_brightnessChanged) {
      try {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
      } catch (error) {
        debugPrint('TikVply brightness reset during dispose failed: $error');
      }
      _brightnessChanged = false;
    }
    await MediaPlaybackService.stopAndClear(_mediaOwner);
    await _player.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final sourceWidth = _player.state.width ?? 0;
    final sourceHeight = _player.state.height ?? 0;
    final wideVideoInPortrait = sourceWidth > sourceHeight &&
        sourceHeight > 0 &&
        viewport.height > viewport.width;
    final videoFit = settings.fitMode == VideoFitMode.cover && wideVideoInPortrait
        ? BoxFit.contain
        : switch (settings.fitMode) {
            VideoFitMode.cover => BoxFit.cover,
            VideoFitMode.contain => BoxFit.contain,
            VideoFitMode.fill => BoxFit.fill,
          };

    return Scaffold(
      backgroundColor: Colors.black,
      body: RepaintBoundary(
        key: _playerCaptureKey,
        child: Stack(
        fit: StackFit.expand,
        children: [
          // Do not attach an inactive PageView neighbour to a native video
          // surface. Keeping only the active page attached reduces Surface /
          // GPU work and avoids competing decoder/render pipelines while swiping.
          if (!_failed && widget.isActive)
            GestureDetector(
              onHorizontalDragEnd: settings.gesturesEnabled
                  ? (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity.abs() > 300) {
                        unawaited(_seekBy(
                          velocity < 0 ? settings.skipSeconds : -settings.skipSeconds,
                        ));
                      }
                    }
                  : null,
              onTap: _togglePlay,
              onDoubleTap: widget.showSocialOverlay
                  ? () {
                      if (!widget.video.isLiked) {
                        context.read<VideoProvider>().likeVideo(widget.video.id);
                      }
                    }
                  : null,
              child: RawGestureDetector(
                // Edge brightness/volume gestures must never steal navigation
                // swipes from the lower screen. In the local-media viewer
                // (showSocialOverlay == false), leave vertical gestures entirely
                // to the surrounding PageView so swiping works edge-to-edge.
                gestures: widget.showSocialOverlay
                    ? {
                        _EdgeVerticalDragGestureRecognizer:
                            GestureRecognizerFactoryWithHandlers<
                                _EdgeVerticalDragGestureRecognizer>(
                          () => _EdgeVerticalDragGestureRecognizer()
                            ..shouldClaim = (position) {
                              final size = MediaQuery.sizeOf(context);
                              final inSideEdge = position.dx < size.width * 0.24 ||
                                  position.dx > size.width * 0.76;
                              final inUpperGestureZone = position.dy <
                                  size.height * 0.68;
                              return inSideEdge && inUpperGestureZone;
                            },
                          (instance) => instance
                            ..onStart = _beginEdgeGesture
                            ..onUpdate = _updateEdgeGesture
                            ..onEnd = _endEdgeGesture,
                        ),
                      }
                    : const {},
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 3,
                  scaleEnabled: true,
                  panEnabled: false,
                  child: Video(
                  controller: _videoController,
                  fit: videoFit,
                  controls: AdaptiveVideoControls,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                style: TextStyle(
                  fontSize: _subtitleFontSize,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  backgroundColor: const Color(0x99000000),
                  shadows: const [
                    Shadow(color: Colors.black, blurRadius: 4, offset: Offset(1, 1)),
                  ],
                ),
                textAlign: TextAlign.center,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 44),
                  ),
                  ),
                ),
              ),
            ),
          // Show the loading shimmer only for the active player. PageView marks
          // every page inactive during a swipe, so no shimmer flashes between videos.
          if (_edgeGestureMode != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.68),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _edgeGestureMode == 'brightness'
                                ? Icons.brightness_6_rounded
                                : Icons.volume_up_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${(_edgeGestureValue * 100).round()}%',
                            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_loading && widget.isActive) const _VideoLoadingShimmer(),
          if (_showEnhancementEffect)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _enhancementController,
                  builder: (_, __) => CustomPaint(
                    painter: _EnhancementRipplePainter(_enhancementController.value),
                    child: Align(
                      alignment: const Alignment(0, -0.18),
                      child: Opacity(
                        opacity: (1 - _enhancementController.value).clamp(0.0, 1.0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: .48),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: Colors.tealAccent.withValues(alpha: .55)),
                          ),
                          child: const Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.auto_awesome_rounded, color: Colors.tealAccent, size: 17),
                            SizedBox(width: 7),
                            Text('جارٍ تحسين الصورة', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_failed) _FailureOverlay(message: _error, onRetry: _retry),
          if (widget.showSocialOverlay && !_loading && !_failed) ...[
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
          ],

          Positioned(
            top: MediaQuery.paddingOf(context).top + 6,
            right: 6,
            child: IconButton(
              tooltip: 'إغلاق',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.close_rounded, color: Colors.white, size: 30),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 18,
            left: 8,
            child: IconButton.filledTonal(
              tooltip: 'الترجمة',
              onPressed: _loading || _failed ? null : _showSubtitleMenu,
              icon: const Icon(Icons.subtitles_outlined),
              style: IconButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 72,
            left: 8,
            child: IconButton.filledTonal(
              tooltip: 'Smart Enhance: ${_enhancementLabel(settings.videoEnhancement)}',
              onPressed: _loading || _failed ? null : _showEnhancementMenu,
              icon: const Icon(Icons.auto_awesome_outlined),
              style: IconButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 126,
            left: 8,
            child: _buildToolsPanel(),
          ),
          Positioned(
            bottom: MediaQuery.paddingOf(context).bottom + 10,
            right: 10,
            child: IconButton.filledTonal(
              tooltip: 'سرعة التشغيل ${settings.playbackSpeed}x',
              onPressed: _loading || _failed ? null : _showPlaybackSpeedMenu,
              style: IconButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
              icon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.speed_rounded, size: 22),
                  const SizedBox(width: 4),
                  Text(
                    '${settings.playbackSpeed}x',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: MediaQuery.paddingOf(context).bottom + 10,
            left: 10,
            child: StreamBuilder<bool>(
              stream: _player.stream.playing,
              initialData: false,
              builder: (_, snapshot) => DecoratedBox(
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(28)),
                child: IconButton(
                  tooltip: snapshot.data == true ? 'إيقاف مؤقت' : 'تشغيل',
                  onPressed: _togglePlay,
                  icon: Icon(snapshot.data == true ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 30),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildToolsPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _toolButton(
          icon: _toolsExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
          label: _toolsExpanded ? 'إخفاء الأدوات' : 'أدوات المشغل',
          active: _toolsExpanded,
          onTap: () => setState(() => _toolsExpanded = !_toolsExpanded),
          strong: true,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeInOutCubic,
          alignment: Alignment.topCenter,
          child: _toolsExpanded
              ? ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .58),
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: BackdropFilter(
                          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                          child: Container(
                            width: 204,
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .42),
                              border: Border.all(color: Colors.white.withValues(alpha: .18)),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: Column(children: [
                              _toolButton(icon: Icons.subtitles_outlined, label: 'الترجمة', onTap: _showSubtitleMenu),
                              _toolButton(icon: Icons.auto_awesome_outlined, label: 'تحسين الصورة', active: settings.videoEnhancement != VideoEnhancement.off, onTap: _showEnhancementMenu),
                              _toolButton(icon: Icons.ios_share_rounded, label: 'تصدير الفيديو', onTap: _exportVideo),
                              _toolButton(icon: Icons.play_circle_outline, label: 'التشغيل التلقائي', active: settings.autoplay, onTap: () => settings.setAutoplay(!settings.autoplay)),
                              _toolButton(icon: Icons.headphones_rounded, label: 'التشغيل بالخلفية', active: settings.backgroundPlayback, onTap: () => settings.setBackgroundPlayback(!settings.backgroundPlayback)),
                              _toolButton(icon: settings.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, label: settings.muted ? 'إلغاء الكتم' : 'كتم الصوت', active: settings.muted, onTap: () => settings.setMuted(!settings.muted)),
                              _toolButton(icon: Icons.repeat_rounded, label: 'تكرار الفيديو', active: settings.loop, onTap: () => settings.setLoop(!settings.loop)),
                              _toolButton(icon: Icons.shuffle_rounded, label: 'التشغيل العشوائي', active: _shuffleEnabled, onTap: () { setState(() => _shuffleEnabled = !_shuffleEnabled); widget.onShuffleChanged?.call(_shuffleEnabled); }),
                              _toolButton(icon: Icons.memory_rounded, label: 'HW فك الترميز بالعتاد', active: settings.hardwareDecoderEnabled, onTap: () => settings.setHardwareDecoderEnabled(!settings.hardwareDecoderEnabled)),
                              _toolButton(icon: Icons.speed_rounded, label: 'سرعة التشغيل', onTap: _showPlaybackSpeedMenu),
                              _toolButton(icon: Icons.tune_rounded, label: 'أدوات التخصيص', onTap: _showCustomizationMenu),
                              _toolButton(icon: Icons.cast_rounded, label: 'عكس الشاشة', onTap: () => _showToolNotice('يتطلب عكس الشاشة تكامل بث واستقبال وصلاحية عرض الشاشة على Android.')),
                              _toolButton(icon: Icons.screenshot_monitor_rounded, label: 'لقطة شاشة', onTap: _captureScreenshot),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox(width: 204, height: 0),
        ),
      ],
    );
  }

  Widget _toolButton({required IconData icon, required String label, required VoidCallback onTap, bool active = false, bool strong = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: (active || strong ? Colors.teal : Colors.white).withValues(alpha: active || strong ? .24 : .10),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Opacity(
            opacity: active || strong ? 1 : .78,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              child: Row(children: [
                Icon(icon, color: active ? Colors.tealAccent : Colors.white, size: 19),
                const SizedBox(width: 9),
                Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))),
                if (active) const Icon(Icons.check_circle, color: Colors.tealAccent, size: 15),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCustomizationMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(leading: Icon(Icons.tune_rounded), title: Text('أدوات التخصيص')),
          ListTile(leading: const Icon(Icons.aspect_ratio_rounded), title: const Text('طريقة عرض الفيديو'), subtitle: Text(settings.fitMode.name), onTap: () {
            final modes = VideoFitMode.values;
            final next = modes[(modes.indexOf(settings.fitMode) + 1) % modes.length];
            settings.setFitMode(next);
            Navigator.pop(sheetContext);
          }),
          ListTile(leading: const Icon(Icons.text_fields_rounded), title: const Text('حجم الترجمة'), subtitle: Text('${_subtitleFontSize.round()} px'), onTap: () {
            setState(() => _subtitleFontSize = (_subtitleFontSize + 2).clamp(14, 36).toDouble());
            Navigator.pop(sheetContext);
          }),
          ListTile(leading: const Icon(Icons.speed_rounded), title: const Text('سرعة التشغيل'), onTap: () {
            Navigator.pop(sheetContext);
            _showPlaybackSpeedMenu();
          }),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Future<void> _exportVideo() async {
    final path = widget.video.videoUrl;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      _showToolNotice('تصدير الفيديو من رابط الشبكة يحتاج تنزيل الملف أولاً.');
      return;
    }
    try {
      final file = File(path);
      if (!await file.exists()) throw StateError('ملف الفيديو غير موجود');
      await Share.shareXFiles([XFile(file.path)], text: 'فيديو من Plytired video');
    } catch (error) {
      if (mounted) _showToolNotice('تعذر تصدير الفيديو: $error');
    }
  }

  Future<void> _captureScreenshot() async {
    if (!mounted || _loading || _failed) return;
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = _playerCaptureKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) throw StateError('تعذر الوصول إلى إطار الفيديو');
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('تعذر إنشاء الصورة');
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/plytired_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      await Share.shareXFiles([XFile(file.path)], text: 'لقطة من Plytired video');
    } catch (error) {
      if (mounted) _showToolNotice('تعذر التقاط الشاشة: $error');
    }
  }

  void _showToolNotice(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 4)));
  }

}

class _EdgeVerticalDragGestureRecognizer
    extends VerticalDragGestureRecognizer {
  bool Function(Offset position)? shouldClaim;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (shouldClaim?.call(event.position) ?? false) {
      super.addAllowedPointer(event);
    }
  }
}

class _VideoLoadingShimmer extends StatelessWidget {
  const _VideoLoadingShimmer();

  @override
  Widget build(BuildContext context) => Shimmer.fromColors(
        baseColor: const Color(0xFF101817),
        highlightColor: const Color(0xFF2B3836),
        child: const ColoredBox(color: Color(0xFF171F1E)),
      );
}

class _FailureOverlay extends StatelessWidget {
  final String? message;
  final VoidCallback onRetry;

  const _FailureOverlay({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.video_file_outlined, color: Colors.white54, size: 58),
                const SizedBox(height: 14),
                const Text('تعذر تشغيل الفيديو', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                if (message != null) ...[
                  const SizedBox(height: 6),
                  Text(message!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('إعادة المحاولة')),
              ],
            ),
          ),
        ),
      );
}


class _EnhancementRipplePainter extends CustomPainter {
  final double progress;
  const _EnhancementRipplePainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.longestSide * .78;
    final fade = (1 - progress).clamp(0.0, 1.0);
    for (var i = 0; i < 3; i++) {
      final phase = ((progress + i * .22) % 1.0).clamp(0.0, 1.0);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 - phase * 1.2
        ..color = Colors.tealAccent.withValues(alpha: fade * (1 - phase) * .52);
      canvas.drawCircle(center, 24 + maxRadius * phase, paint);
    }
    final sweepX = size.width * (progress * 1.35 - .15);
    final rect = Rect.fromLTWH(sweepX - 90, 0, 180, size.height);
    final sweepPaint = Paint()..shader = LinearGradient(
      colors: [Colors.transparent, Colors.tealAccent.withValues(alpha: fade * .22), Colors.white.withValues(alpha: fade * .48), Colors.tealAccent.withValues(alpha: fade * .22), Colors.transparent],
      stops: const [0, .35, .5, .65, 1],
    ).createShader(rect);
    canvas.drawRect(rect, sweepPaint);
  }

  @override
  bool shouldRepaint(covariant _EnhancementRipplePainter oldDelegate) => oldDelegate.progress != progress;
}
