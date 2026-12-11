import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum VideoFitMode { cover, contain, fill }

enum VideoEnhancement { off, light, medium, strong }

class VideoSettingsProvider extends ChangeNotifier {
  static const _speedKey = 'video_speed';
  static const _fitKey = 'video_fit';
  static const _mutedKey = 'video_muted';
  static const _autoplayKey = 'video_autoplay';
  static const _loopKey = 'video_loop';
  static const _autoNextKey = 'video_auto_next';
  static const _gesturesKey = 'video_gestures';
  static const _notificationsKey = 'video_notifications';
  static const _wakelockKey = 'video_wakelock';
  static const _backgroundPlaybackKey = 'video_background_playback';
  static const _skipKey = 'video_skip_seconds';
  static const _enhancementKey = 'video_enhancement';
  static const _hardwareDecoderKey = 'video_hardware_decoder';

  double _playbackSpeed = 1.0;
  VideoFitMode _fitMode = VideoFitMode.cover;
  bool _muted = false;
  bool _autoplay = true;
  bool _loop = false;
  bool _autoNext = true;
  bool _gesturesEnabled = true;
  bool _mediaNotifications = true;
  bool _keepScreenAwake = true;
  bool _backgroundPlayback = false;
  int _skipSeconds = 10;
  VideoEnhancement _videoEnhancement = VideoEnhancement.off;
  bool _hardwareDecoderEnabled = true;

  double get playbackSpeed => _playbackSpeed;
  VideoFitMode get fitMode => _fitMode;
  bool get muted => _muted;
  bool get autoplay => _autoplay;
  bool get loop => _loop;
  bool get autoNext => _autoNext;
  bool get gesturesEnabled => _gesturesEnabled;
  bool get mediaNotifications => _mediaNotifications;
  bool get keepScreenAwake => _keepScreenAwake;
  bool get backgroundPlayback => _backgroundPlayback;
  int get skipSeconds => _skipSeconds;
  VideoEnhancement get videoEnhancement => _videoEnhancement;
  bool get hardwareDecoderEnabled => _hardwareDecoderEnabled;

  VideoSettingsProvider() { _load(); }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _playbackSpeed = prefs.getDouble(_speedKey) ?? 1.0;
    final fit = prefs.getString(_fitKey) ?? VideoFitMode.cover.name;
    _fitMode = VideoFitMode.values.firstWhere((v) => v.name == fit, orElse: () => VideoFitMode.cover);
    _muted = prefs.getBool(_mutedKey) ?? false;
    _autoplay = prefs.getBool(_autoplayKey) ?? true;
    _loop = prefs.getBool(_loopKey) ?? false;
    _autoNext = prefs.getBool(_autoNextKey) ?? true;
    _gesturesEnabled = prefs.getBool(_gesturesKey) ?? true;
    _mediaNotifications = prefs.getBool(_notificationsKey) ?? true;
    _keepScreenAwake = prefs.getBool(_wakelockKey) ?? true;
    _backgroundPlayback = prefs.getBool(_backgroundPlaybackKey) ?? false;
    _skipSeconds = prefs.getInt(_skipKey) ?? 10;
    final enhancement = prefs.getString(_enhancementKey) ?? VideoEnhancement.off.name;
    _hardwareDecoderEnabled = prefs.getBool(_hardwareDecoderKey) ?? true;
    _videoEnhancement = VideoEnhancement.values.firstWhere(
      (value) => value.name == enhancement,
      orElse: () => VideoEnhancement.off,
    );
    notifyListeners();
  }

  Future<void> setPlaybackSpeed(double value) async {
    _playbackSpeed = value.clamp(0.25, 4.0).toDouble();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_speedKey, _playbackSpeed);
  }

  Future<void> setFitMode(VideoFitMode value) async => _saveString(_fitKey, _fitMode = value);
  Future<void> setMuted(bool value) async => _saveBool(_mutedKey, _muted = value);
  Future<void> setAutoplay(bool value) async => _saveBool(_autoplayKey, _autoplay = value);
  Future<void> setLoop(bool value) async => _saveBool(_loopKey, _loop = value);
  Future<void> setAutoNext(bool value) async => _saveBool(_autoNextKey, _autoNext = value);
  Future<void> setGesturesEnabled(bool value) async => _saveBool(_gesturesKey, _gesturesEnabled = value);
  Future<void> setMediaNotifications(bool value) async => _saveBool(_notificationsKey, _mediaNotifications = value);
  Future<void> setKeepScreenAwake(bool value) async => _saveBool(_wakelockKey, _keepScreenAwake = value);
  Future<void> setBackgroundPlayback(bool value) async => _saveBool(_backgroundPlaybackKey, _backgroundPlayback = value);

  Future<void> setHardwareDecoderEnabled(bool value) async =>
      _saveBool(_hardwareDecoderKey, _hardwareDecoderEnabled = value);

  Future<void> setVideoEnhancement(VideoEnhancement value) async =>
      _saveEnhancement(value);

  Future<void> _saveEnhancement(VideoEnhancement value) async {
    _videoEnhancement = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_enhancementKey, value.name);
  }

  Future<void> setSkipSeconds(int value) async {
    _skipSeconds = value.clamp(5, 60);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_skipKey, _skipSeconds);
  }

  Future<void> _saveBool(String key, bool value) async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _saveString(String key, VideoFitMode value) async {
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value.name);
  }

  Future<void> reset() async {
    _playbackSpeed = 1.0;
    _fitMode = VideoFitMode.cover;
    _muted = false;
    _autoplay = true;
    _loop = false;
    _autoNext = true;
    _gesturesEnabled = true;
    _mediaNotifications = true;
    _keepScreenAwake = true;
    _backgroundPlayback = false;
    _skipSeconds = 10;
    _videoEnhancement = VideoEnhancement.off;
    _hardwareDecoderEnabled = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_speedKey, _fitKey, _mutedKey, _autoplayKey, _loopKey, _autoNextKey, _gesturesKey, _notificationsKey, _wakelockKey, _backgroundPlaybackKey, _skipKey, _enhancementKey, _hardwareDecoderKey]) {
      await prefs.remove(key);
    }
  }
}
