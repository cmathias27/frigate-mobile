import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/frigate/capabilities.dart';
import '../../core/frigate/ptz.dart';
import 'camera_feed.dart';
import 'live_video.dart';
import 'ptz_pad.dart';

/// Where a screen reads cameras live: images, video and what the settings
/// allow on them.
class LiveSource {
  final ImageFetcher fetch;

  /// Live video; images only without it.
  final LiveVideoFactory? videoFactory;
  final VoidCallback? onAuthError;

  /// Starts on the camera's lightest stream.
  final bool lightStreamFirst;

  /// A failed stream hands over to the camera's next one.
  final bool tryOtherStreams;

  /// No images: the video alone, with a retry button when it fails. Ignored
  /// for a camera without video.
  final bool videoOnly;

  /// Whether "Talk" may show for a camera that accepts sound (settings);
  /// null hides it everywhere.
  final bool Function(String camera)? talkAllowed;

  /// Pan, tilt and zoom of the cameras Frigate controls over ONVIF; null
  /// hides the controls.
  final PtzSource? ptz;

  const LiveSource({
    required this.fetch,
    this.videoFactory,
    this.onAuthError,
    this.lightStreamFirst = LivePaneDefaults.lightStreamFirst,
    this.tryOtherStreams = LiveVideoDefaults.tryOtherStreams,
    this.videoOnly = false,
    this.talkAllowed,
    this.ptz,
  });
}

abstract final class LivePaneDefaults {
  /// A small pane starts on the camera's lightest stream (its last one,
  /// often the sub-stream), which every phone decodes, rather than the main
  /// quality.
  static const lightStreamFirst = true;
}

/// Why talking does not work, told once per video.
enum LiveTalkProblem { microphone, refused }

/// One camera live: images at once and while the video does not play, the
/// video over them, the camera's other streams tried once each when one
/// fails, "Talk" and the camera's ONVIF controls.
///
/// The owner calls [open] and [close]; while open, nothing is read when the
/// app goes to the background, and everything comes back with it.
class LiveController extends ChangeNotifier with WidgetsBindingObserver {
  final CameraCapabilities camera;
  final LiveSource source;
  final Duration interval;

  /// Told once per video why talking does not work.
  ValueChanged<LiveTalkProblem>? onTalkProblem;

  LiveController({
    required this.camera,
    required this.source,
    bool? lightStreamFirst,
    this.interval = LiveDefaults.fullScreenInterval,
  }) : _light = lightStreamFirst ?? source.lightStreamFirst {
    WidgetsBinding.instance.addObserver(this);
  }

  CameraFeed? _feed;
  LiveVideo? _video;
  bool _light;
  int? _chosen;
  bool _manual = false;
  bool _talk = false;
  bool _active = false;
  bool _disposed = false;
  final _failed = <int>{};
  LiveVideo? _talkWarned;
  PtzInfo? _ptzInfo;
  bool _ptzAsked = false;

  List<String> get _streams => camera.liveStreams;

  CameraFeed? get feed => _feed;
  LiveVideo? get video => _video;

  /// Index of the stream played in the camera's live streams.
  int get stream {
    final chosen = _chosen;
    if (chosen != null) return chosen;
    return _light && _streams.isNotEmpty ? _streams.length - 1 : 0;
  }

  bool get playing => _video?.status == LiveVideoStatus.playing;
  bool get videoFailed => _video?.status == LiveVideoStatus.failed;

  /// The stream was chosen by hand: the automatic quality leaves it.
  bool get manualStream => _manual;

  bool get videoOnly =>
      source.videoOnly && source.videoFactory != null && _streams.isNotEmpty;

  bool get talkShown =>
      source.videoFactory != null &&
      camera.talk &&
      _streams.isNotEmpty &&
      (source.talkAllowed?.call(camera.name) ?? false);

  bool get talking => _video?.talking ?? false;

  /// The video with the microphone is connecting.
  bool get talkBusy =>
      _video != null &&
      _video!.withTalk &&
      _video!.status == LiveVideoStatus.connecting;

  /// What the camera's ONVIF control offers, once read; null without it.
  PtzInfo? get ptzInfo => source.ptz != null && camera.ptz ? _ptzInfo : null;

  /// Opens images and video.
  void open() {
    _active = true;
    _start();
  }

  /// Closes images and video; [open] brings them back.
  void close() {
    _active = false;
    _stop();
  }

  void _start() {
    _stop();
    _talk = false;
    _failed.clear();
    if (!_manual) _chosen = null;
    _loadPtz();
    _feed = CameraFeed(
      camera: camera.name,
      fetch: source.fetch,
      interval: interval,
      onAuthError: source.onAuthError,
    );
    _startImages();
    _openVideo();
    _notify();
  }

  void _stop() {
    _closeVideo();
    _feed?.dispose();
    _feed = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_active) return;
    if (state == AppLifecycleState.resumed) {
      if (_feed == null) _start();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_feed != null) {
        _stop();
        _notify();
      }
    }
  }

  /// Images refresh while the video does not play, unless video only.
  void _startImages() {
    if (!videoOnly) _feed?.start();
  }

  void _openVideo() {
    final factory = source.videoFactory;
    if (factory == null || _streams.isEmpty) return;
    final name = _streams[stream.clamp(0, _streams.length - 1)];
    final video = factory(name, talk: _talk)..addListener(_onVideo);
    _video = video;
    unawaited(video.start());
  }

  void _closeVideo() {
    _video
      ?..removeListener(_onVideo)
      ..dispose();
    _video = null;
  }

  void _onVideo() {
    if (_disposed) return;
    final video = _video;
    if (video?.status == LiveVideoStatus.failed) {
      _failed.add(stream);
      final next = _nextStream();
      if (next != null) {
        // Not from inside the failed video's own notification.
        Future.microtask(() {
          if (!_disposed && identical(_video, video)) _switchStream(next);
        });
      }
    }
    if (playing) {
      _feed?.stop();
    } else {
      _startImages();
    }
    if (video != null) _warnTalk(video);
    _notify();
  }

  void _warnTalk(LiveVideo video) {
    if (!video.withTalk || identical(_talkWarned, video)) return;
    final LiveTalkProblem problem;
    if (video.microphoneFailed) {
      problem = LiveTalkProblem.microphone;
    } else if (video.status == LiveVideoStatus.playing && !video.canTalk) {
      problem = LiveTalkProblem.refused;
    } else {
      return;
    }
    _talkWarned = video;
    onTalkProblem?.call(problem);
  }

  int? _nextStream() {
    if (!source.tryOtherStreams) return null;
    final count = _streams.length;
    for (var step = 1; step < count; step++) {
      final index = (stream + step) % count;
      if (!_failed.contains(index)) return index;
    }
    return null;
  }

  /// Another stream has no backchannel: talking stops.
  void _switchStream(int index) {
    _talk = false;
    _chosen = index;
    _closeVideo();
    _startImages();
    _openVideo();
    _notify();
  }

  /// Chosen by hand: kept until the controller goes away.
  void selectStream(int index) {
    _manual = true;
    _failed.clear();
    _switchStream(index);
  }

  void retryVideo() {
    _failed.clear();
    _closeVideo();
    _openVideo();
    _notify();
  }

  /// Lightest or main stream, as the screen's size asks; left alone after a
  /// choice by hand and while talking (reconnecting cuts the microphone).
  void preferLight(bool light) {
    if (_light == light) return;
    _light = light;
    if (_manual || _talk || (_video?.withTalk ?? false)) return;
    if (_chosen != null) return;
    if (_feed == null) return;
    _failed.clear();
    _closeVideo();
    _startImages();
    _openVideo();
    _notify();
  }

  /// Turns the microphone on or off; the first press reopens the video on
  /// the stream that carries the backchannel, with the microphone.
  void toggleTalk() {
    final video = _video;
    if (video != null &&
        video.withTalk &&
        !video.microphoneFailed &&
        video.status != LiveVideoStatus.failed) {
      video.talking = !video.talking;
      return;
    }
    final index = _streams.indexOf(camera.talkStream ?? _streams.first);
    _talk = true;
    _failed.clear();
    _chosen = index < 0 ? 0 : index;
    _closeVideo();
    _startImages();
    _openVideo();
    _notify();
  }

  /// The picture on screen: the video frame at the stream's resolution when
  /// the video plays, otherwise Frigate's latest image.
  Future<Uint8List> capture() async {
    return await _video?.captureFrame() ?? await source.fetch(camera.name);
  }

  /// Reads the camera's controls once; a failure hides them.
  Future<void> _loadPtz() async {
    final ptz = source.ptz;
    if (ptz == null || !camera.ptz || _ptzAsked) return;
    _ptzAsked = true;
    try {
      _ptzInfo = await ptz.info(camera.name);
    } catch (e) {
      debugPrint('PTZ info ${camera.name}: $e');
      return;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }
}
