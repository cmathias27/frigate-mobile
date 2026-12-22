import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../app/theme.dart';
import '../../core/frigate/capabilities.dart';
import '../../core/storage/preferences.dart';
import '../../l10n/app_localizations.dart';
import '../live/live_controller.dart';
import '../live/live_pane.dart';
import '../live/live_tools.dart';
import '../live/photo.dart';
import '../live/ptz_pad.dart';
import 'calendar_sheet.dart';
import 'camera_toolbar.dart';
import 'clip_sheet.dart';
import 'motion_passages.dart';
import 'recording_history.dart';
import 'recording_player.dart';
import 'review_seek.dart';
import 'timeline_bands.dart';
import 'timeline_data.dart';

/// The same clock time [days] later, not [days] × 24 h: across a change
/// of the clocks the two differ by an hour.
DateTime shiftDay(DateTime t, int days) => DateTime(
  t.year,
  t.month,
  t.day + days,
  t.hour,
  t.minute,
  t.second,
  t.millisecond,
);

abstract final class TimelineScreenDefaults {
  /// Where the timeline opens: just behind the live edge.
  static const startBehindNow = Duration(minutes: 1);

  /// The newest few seconds are not written to disk yet.
  static const liveMargin = Duration(seconds: 10);

  /// Length of recording opened at once in the player.
  static const window = Duration(hours: 1);

  /// Jump of the back and forward buttons.
  static const jump = Duration(seconds: 10);

  /// Previous and next passage look at every camera rather than only the
  /// camera played (a setting kept on the phone).
  static const seekAllCameras = false;

  /// Previous and next go to Frigate's alerts and detections rather than
  /// to motion, when the server has them (a setting kept on the phone).
  static const seekReviews = false;

  /// Zoom chosen when the screen opens (index in [timelineZooms]).
  static const zoom = 1;

  /// Delay after a drag before the player opens the new time.
  static const settle = Duration(milliseconds: 350);

  /// The timeline opens on the live of the camera, like DS cam, rather than
  /// paused just behind it.
  static const openLive = true;

  /// Dragging or playing this close to the live edge goes live.
  static const liveSnap = Duration(seconds: 2);

  /// Playback speeds offered, and the one used when nothing was chosen.
  static const speeds = [0.5, 1.0, 2.0, 4.0, 8.0];
  static const speed = 1.0;
}

/// Timeline tab (mock-up screen 4): recordings of one camera played under
/// two bands, every camera and the camera played, with a common playhead.
abstract final class TimelineLayout {
  /// Most of the screen height given to the video, the rest to the controls.
  static const maxVideoShare = 0.6;

  /// A phone, not a tablet: turned, it shows the video alone.
  static const phoneShortestSide = 600.0;

  /// Most a pinch enlarges the video.
  static const maxZoom = 6.0;
}

class TimelineScreen extends StatefulWidget {
  final List<CameraCapabilities> cameras;
  final TimelineData data;
  final RecordingPlayer Function() playerFactory;
  final DateTime Function()? clock;

  /// Reads every day recorded, for the calendar; no calendar without it.
  final Future<RecordingHistory> Function()? loadHistory;

  /// A passage opened from the Alerts tab, played as the timeline opens;
  /// otherwise the first camera, just behind the live edge.
  final MotionPassage? openAt;

  /// Clip and photo of the recording; neither is offered without it.
  final RecordingExport? export;

  /// Keeps the passage navigation mode; not kept without it.
  final Preferences? preferences;

  /// Live of the camera at the right end of the timeline; without it the
  /// timeline stops just behind now.
  final LiveSource? live;

  /// Alerts and detections for previous and next; motion only without it.
  final ReviewSeeker? reviews;

  /// In full screen the live opens the lightest stream rather than the main
  /// one (the view under the bars follows [LiveSource.lightStreamFirst]).
  final bool fullScreenLightFirst;

  /// Told when the video goes full screen and back, so the screen around it
  /// can hide its bars.
  final ValueChanged<bool>? onFullScreen;

  /// The camera opened live, a tile tapped in the Direct tab; the first
  /// camera without it. [cameras] may then hold cameras that do not record
  /// ([data] knows only those that do): they show live alone.
  final String? initialCamera;

  const TimelineScreen({
    super.key,
    required this.cameras,
    required this.data,
    required this.playerFactory,
    this.clock,
    this.loadHistory,
    this.openAt,
    this.export,
    this.preferences,
    this.live,
    this.reviews,
    this.fullScreenLightFirst = false,
    this.onFullScreen,
    this.initialCamera,
  });

  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen>
    with WidgetsBindingObserver {
  late final RecordingPlayer _player;
  late String _camera;
  late DateTime _playhead;
  int _zoom = TimelineScreenDefaults.zoom;
  bool _scrubbing = false;
  bool _resumeAfterScrub = false;
  bool _seeking = false;
  bool _atEnd = false;
  bool _wasPlaying = false;
  bool _takingPhoto = false;
  bool _seekAll = TimelineScreenDefaults.seekAllCameras;
  static const _keySeekAll = 'fm_timeline_seek_all';
  bool _seekReviews = TimelineScreenDefaults.seekReviews;
  static const _keySeekTarget = 'fm_timeline_seek_target';
  static const _keySpeed = 'fm_timeline_speed';
  Timer? _settle;

  /// The camera is shown live; the player stays closed meanwhile.
  bool _live = false;
  Timer? _liveTick;

  /// Images and video of the camera while live.
  LiveController? _liveCamera;

  /// The pan and tilt pad shows instead of the bands.
  bool _ptzOpen = false;

  /// The video fills the screen; [_overlay] shows the controls over it.
  bool _fullScreen = false;
  bool _overlay = false;

  /// Last orientation seen on a phone, to follow each turn.
  bool? _turned;

  late final PageController _pages;
  final _videoKey = GlobalKey();
  final _zoom2d = TransformationController();
  bool _zoomed = false;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  DateTime get _liveEdge => _now().subtract(TimelineScreenDefaults.liveMargin);

  Duration get _span =>
      timelineZooms[_zoom] ??
      historySpan(
        widget.cameras.map((c) => c.retentionDays),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final openAt = widget.openAt;
    final known = widget.cameras.any((c) => c.name == openAt?.camera);
    final initial = widget.initialCamera;
    _camera = known
        ? openAt!.camera
        : widget.cameras.any((c) => c.name == initial)
        ? initial!
        : widget.cameras.first.name;
    _pages = PageController(initialPage: _cameraIndex(_camera));
    _zoom2d.addListener(_onZoom);
    _playhead = known
        ? openAt!.start
        : _now().subtract(TimelineScreenDefaults.startBehindNow);
    _player = widget.playerFactory()..addListener(_onPlayer);
    widget.data.addListener(_onData);
    if (!known && TimelineScreenDefaults.openLive && widget.live != null) {
      _startLive();
      _ensure();
    } else {
      _ensure();
      _open(_playhead, play: known);
    }
    _readSeekMode();
  }

  Future<void> _readSeekMode() async {
    final stored = await widget.preferences?.read(_keySeekAll);
    if (stored != null && mounted) setState(() => _seekAll = stored == 'true');
    final target = await widget.preferences?.read(_keySeekTarget);
    if (target != null && mounted) {
      setState(() => _seekReviews = target == 'reviews');
    }
    final speed = double.tryParse(
      await widget.preferences?.read(_keySpeed) ?? '',
    );
    if (speed != null &&
        mounted &&
        TimelineScreenDefaults.speeds.contains(speed)) {
      await _player.setSpeed(speed);
    }
  }

  Future<void> _setSpeed(double speed) async {
    unawaited(widget.preferences?.write(_keySpeed, '$speed'));
    await _player.setSpeed(speed);
    // The player does not rebuild the screen while live.
    if (mounted) setState(() {});
  }

  void _setSeekAll(bool value) {
    setState(() => _seekAll = value);
    widget.preferences?.write(_keySeekAll, '$value');
  }

  void _setSeekReviews(bool value) {
    setState(() => _seekReviews = value);
    widget.preferences?.write(_keySeekTarget, value ? 'reviews' : 'motion');
  }

  /// Previous and next go to alerts and detections.
  bool get _onReviews => _seekReviews && widget.reviews != null;

  int _cameraIndex(String name) =>
      max(0, widget.cameras.indexWhere((c) => c.name == name));

  CameraCapabilities get _cameraCaps => widget.cameras[_cameraIndex(_camera)];

  /// The camera played records: its timeline can be played.
  bool get _recorded => widget.data.cameras.contains(_camera);

  void _onZoom() {
    final zoomed = _zoom2d.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed && mounted) setState(() => _zoomed = zoomed);
  }

  /// The live stream wanted for the size of the video.
  bool get _lightWanted => _fullScreen
      ? widget.fullScreenLightFirst
      : (widget.live?.lightStreamFirst ?? true);

  /// Opens the camera live, images and video.
  void _openLiveCamera() {
    _closeLiveCamera();
    final source = widget.live;
    if (source == null) return;
    _liveCamera =
        LiveController(
            camera: _cameraCaps,
            source: source,
            lightStreamFirst: _lightWanted,
          )
          ..onTalkProblem = _talkProblem
          ..open()
          ..addListener(_onLiveCamera);
  }

  void _closeLiveCamera() {
    _liveCamera
      ?..removeListener(_onLiveCamera)
      ..dispose();
    _liveCamera = null;
    _ptzOpen = false;
  }

  void _onLiveCamera() {
    if (mounted) setState(() {});
  }

  void _talkProblem(LiveTalkProblem problem) {
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    showLiveMessage(
      context,
      problem == LiveTalkProblem.microphone
          ? l.liveTalkMicrophoneFailed
          : l.liveTalkRefused,
    );
  }

  void _ptzFailed() {
    if (mounted) {
      showLiveMessage(context, AppLocalizations.of(context).ptzFailed);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A phone turned shows the video alone, upright the whole screen; each
    // turn decides, the full screen button in between.
    final size = MediaQuery.sizeOf(context);
    if (defaultTargetPlatform != TargetPlatform.android ||
        size.shortestSide >= TimelineLayout.phoneShortestSide) {
      return;
    }
    final turned = size.width > size.height;
    if (turned == _turned) return;
    final first = _turned == null;
    _turned = turned;
    if (first && !turned) return;
    _setFullScreen(turned, rebuild: false);
    // Opened turned: the live opens straight on the full screen stream
    // rather than on the view's, dropped at once.
    if (first && _liveCamera != null) _openLiveCamera();
  }

  void _setFullScreen(bool value, {bool rebuild = true}) {
    if (value == _fullScreen) return;
    void apply() {
      _fullScreen = value;
      _overlay = false;
    }

    void tell() {
      if (!mounted) return;
      _liveCamera?.preferLight(_lightWanted);
      widget.onFullScreen?.call(value);
    }

    SystemChrome.setEnabledSystemUIMode(
      value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    if (rebuild) {
      setState(apply);
      tell();
    } else {
      // From inside a build: the screen around is told after it.
      apply();
      WidgetsBinding.instance.addPostFrameCallback((_) => tell());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_fullScreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _closeLiveCamera();
    _pages.dispose();
    _zoom2d.dispose();
    _settle?.cancel();
    _liveTick?.cancel();
    widget.data.removeListener(_onData);
    _player
      ..removeListener(_onPlayer)
      ..dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _player.pause();
  }

  void _onData() {
    if (mounted) setState(() {});
  }

  /// Shows the camera live, the playhead following now.
  void _startLive() {
    _live = true;
    _atEnd = false;
    _playhead = _now();
    _liveTick?.cancel();
    _liveTick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _playhead = _now());
    });
    _openLiveCamera();
  }

  Future<void> _goLive() async {
    if (widget.live == null) return;
    setState(_startLive);
    _ensure();
    await _player.pause();
  }

  void _stopLive() {
    if (!_live) return;
    _live = false;
    _closeLiveCamera();
    _liveTick?.cancel();
    _liveTick = null;
    if (_playhead.isAfter(_liveEdge)) _playhead = _liveEdge;
  }

  /// [time] is at the live edge, where the live takes over.
  bool _atLive(DateTime time) =>
      widget.live != null &&
      !time.isBefore(_liveEdge.subtract(TimelineScreenDefaults.liveSnap));

  void _onPlayer() {
    if (!mounted) return;
    if (_live) return setState(() {});
    final time = _player.time;
    if (!_scrubbing &&
        _player.camera == _camera &&
        _player.status == PlayerStatus.ready &&
        time != null) {
      _playhead = time;
    }
    // Played to the end of the range opened (not paused there by hand).
    final ended = _wasPlaying && _player.completed && !_player.playing;
    _wasPlaying = _player.playing;
    if (ended && !_scrubbing) _continueAfter(_player.end);
    setState(() {});
  }

  /// The range opened has been played: open the next one, unless the live
  /// edge is reached.
  void _continueAfter(DateTime? end) {
    if (end == null || _player.status != PlayerStatus.ready) return;
    if (_liveEdge.difference(end) < TimelineScreenDefaults.jump) {
      if (widget.live != null) {
        _goLive();
      } else {
        _atEnd = true;
      }
      return;
    }
    _open(end, play: true);
  }

  void _ensure() {
    final half = _span ~/ 2;
    widget.data.ensure(
      _playhead.subtract(half),
      _playhead.add(half),
      focus: _camera,
    );
  }

  Future<void> _open(DateTime time, {bool play = false}) async {
    _stopLive();
    final edge = _liveEdge;
    if (time.isAfter(edge)) time = edge;
    _playhead = time;
    _atEnd = false;
    var end = time.add(TimelineScreenDefaults.window);
    if (end.isAfter(_now())) end = _now();
    await _player.open(_camera, time, end);
    if (play && mounted && _player.status == PlayerStatus.ready) {
      await _player.play();
    }
  }

  /// Moves the playhead to [time], seeking inside the range already open.
  Future<void> _goTo(DateTime time, {bool? play}) async {
    final shouldPlay = play ?? (_player.playing || _live);
    _stopLive();
    final start = _player.start;
    final end = _player.end;
    if (time.isAfter(_liveEdge)) time = _liveEdge;
    setState(() => _playhead = time);
    _ensure();
    if (_player.camera == _camera &&
        _player.status == PlayerStatus.ready &&
        start != null &&
        end != null &&
        !time.isBefore(start) &&
        time.isBefore(end)) {
      await _player.seek(time);
      if (shouldPlay) await _player.play();
    } else {
      await _open(time, play: shouldPlay);
    }
  }

  void _selectCamera(String camera, {DateTime? at}) {
    final changed = camera != _camera;
    if (changed) {
      _zoom2d.value = Matrix4.identity();
      setState(() {
        _camera = camera;
        _ptzOpen = false;
      });
    }
    _showPage();
    _ensure();
    // Nothing recorded to play: its live.
    if (!_recorded && widget.live != null) {
      if (!_live) {
        _goLive();
      } else if (changed) {
        setState(_openLiveCamera);
      }
      return;
    }
    if (_live && at == null) {
      // The same camera again: the live goes on (talk, pad, quality kept).
      if (changed) setState(_openLiveCamera);
      return;
    }
    _open(at ?? _playhead, play: _player.playing || at != null);
  }

  /// The video area shows the camera chosen elsewhere (menu, passage).
  void _showPage() {
    final index = _cameraIndex(_camera);
    if (_pages.hasClients && _pages.page?.round() != index) {
      _pages.jumpToPage(index);
    }
  }

  /// Swiped to another camera: live stays live, a recording goes on at the
  /// same time.
  void _onPage(int index) {
    final camera = widget.cameras[index].name;
    if (camera == _camera) return;
    _selectCamera(camera, at: _live ? null : _playhead);
  }

  Future<void> _seekPassage({required bool forward}) async {
    if (_seeking) return;
    setState(() => _seeking = true);
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final camera = _seekAll ? null : _camera;
    final reviews = _onReviews ? widget.reviews : null;
    MotionPassage? passage;
    var failed = false;
    try {
      passage = reviews != null
          ? await reviews.seek(_playhead, forward: forward, camera: camera)
          : await widget.data.seekPassage(
              _playhead,
              forward: forward,
              camera: camera,
            );
    } catch (e) {
      debugPrint('Seek: $e');
      failed = true;
    }
    if (!mounted) return;
    setState(() => _seeking = false);
    if (passage == null) {
      final hours = TimelineDefaults.seekLimit.inHours;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            failed
                ? l.reviewLoadFailed
                : reviews != null
                ? l.timelineNoReview(hours)
                : l.timelineNoPassage(hours),
          ),
        ),
      );
      return;
    }
    _jumpTo(passage);
  }

  void _jumpTo(MotionPassage passage) {
    if (passage.camera != _camera) {
      _selectCamera(passage.camera, at: passage.start);
    } else {
      _goTo(passage.start, play: true);
    }
  }

  Future<void> _togglePlay() async {
    // Pausing the live keeps the picture of now, from the recording.
    if (_live) return _open(_liveEdge);
    if (_player.playing) return _player.pause();
    if (_player.status == PlayerStatus.ready && _player.camera == _camera) {
      if (_player.completed || _atEnd) {
        return _open(_playhead, play: true);
      }
      return _player.play();
    }
    await _open(_playhead, play: true);
  }

  void _onScrubStart() {
    _settle?.cancel();
    _resumeAfterScrub = _player.playing || _live || _resumeAfterScrub;
    _scrubbing = true;
    setState(_stopLive);
    _player.pause();
  }

  void _onScrub(Duration delta) {
    var time = _playhead.add(delta);
    if (time.isAfter(_liveEdge)) time = _liveEdge;
    setState(() => _playhead = time);
  }

  void _onScrubEnd() {
    _ensure();
    _settle?.cancel();
    _settle = Timer(TimelineScreenDefaults.settle, () {
      _scrubbing = false;
      final play = _resumeAfterScrub;
      _resumeAfterScrub = false;
      if (_atLive(_playhead)) {
        _goLive();
      } else {
        _goTo(_playhead, play: play);
      }
    });
  }

  void _shiftDay(int days) => _goTo(shiftDay(_playhead, days), play: false);

  Future<void> _openCalendar() async {
    final load = widget.loadHistory;
    if (load == null) return;
    final time = await showRecordingCalendar(
      context,
      load: load,
      selected: _playhead,
      clock: widget.clock,
    );
    if (time != null && mounted) await _goTo(time, play: false);
  }

  void _setZoom(int index) {
    setState(() => _zoom = index);
    _ensure();
  }

  /// The passage of the camera played holding [time], if any.
  MotionPassage? _passageAt(DateTime time) {
    for (final p in widget.data.passages(_camera)) {
      if (!time.isBefore(p.start) && time.isBefore(p.end)) return p;
    }
    return null;
  }

  Future<void> _exportClip(RecordingExport export) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await _player.pause();
    if (!mounted) return;
    final outcome = await showClipSheet(
      context,
      export: export,
      camera: _camera,
      label: _label(_camera),
      playhead: _live ? _liveEdge : _playhead,
      liveEdge: _liveEdge,
      passage: _passageAt(_playhead),
    );
    if (outcome == ClipOutcome.saved) {
      messenger.showSnackBar(
        SnackBar(content: Text(l.clipSaved(DevicePhotoActions.album))),
      );
    }
  }

  /// Saves the recorded frame under the playhead, at full resolution.
  Future<void> _takePhoto(RecordingExport export) async {
    if (_takingPhoto) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final camera = _camera;
    final time = _live ? _liveEdge : _playhead;
    setState(() => _takingPhoto = true);
    try {
      final jpeg = await export.frame(camera, time);
      final name = photoName(camera, time);
      await export.photos.save(jpeg, name);
      messenger.showSnackBar(
        SnackBar(
          content: Text(l.livePhotoSaved(DevicePhotoActions.album)),
          action: SnackBarAction(
            label: l.livePhotoShare,
            onPressed: () => export.photos.share(jpeg, name),
          ),
        ),
      );
    } catch (e) {
      debugPrint('Photo $camera: $e');
      messenger.showSnackBar(SnackBar(content: Text(l.livePhotoFailed)));
    } finally {
      if (mounted) setState(() => _takingPhoto = false);
    }
  }

  String _label(String camera) {
    for (final c in widget.cameras) {
      if (c.name == camera) return c.label;
    }
    return camera;
  }

  bool _recordedAt(DateTime time) => widget.data
      .coverage(_camera)
      .any((c) => !time.isBefore(c.start) && time.isBefore(c.end));

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context).toString();
    final labels = {for (final c in widget.cameras) c.name: c.label};
    final now = _now();
    final playing = _player.playing || _live;
    final ptz = _ptzShown;
    final video = _videoArea(l, locale, labels);

    if (_fullScreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _setFullScreen(false);
        },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              video,
              if (_overlay)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.6),
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _toolbar(l),
                          if (ptz != null)
                            ptz
                          else if (_recorded) ...[
                            _transport(l, playing),
                            _bands(l, labels, now, locale),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 16:9 across the width, but in landscape that would push the
          // controls off the screen: the video keeps part of the height.
          SizedBox(
            height: min(
              constraints.maxWidth * 9 / 16,
              constraints.maxHeight * TimelineLayout.maxVideoShare,
            ),
            child: video,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: _toolbar(l),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                _cameraRow(l, labels, text),
                if (ptz != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(child: ptz),
                  )
                else if (!_recorded)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      l.timelineCameraNotRecorded,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(
                        color: AppColors.textDim,
                      ),
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      IconButton(
                        tooltip: l.timelinePreviousDay,
                        icon: const Icon(Icons.chevron_left_rounded),
                        onPressed: () => _shiftDay(-1),
                      ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: widget.loadHistory == null
                              ? null
                              : _openCalendar,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: DateFormat.MMMEd(locale)
                                      .format(_playhead),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                TextSpan(
                                  text:
                                      ' · ${DateFormat.Hms(locale).format(_playhead)}',
                                ),
                              ],
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      if (widget.loadHistory != null)
                        IconButton(
                          tooltip: l.timelineCalendar,
                          icon: const Icon(Icons.calendar_month_rounded),
                          onPressed: _openCalendar,
                        ),
                      IconButton(
                        tooltip: l.timelineNextDay,
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: shiftDay(_playhead, 1).isAfter(now)
                            ? null
                            : () => _shiftDay(1),
                      ),
                    ],
                  ),
                  _transport(l, playing),
                  const SizedBox(height: 12),
                  _bands(l, labels, now, locale),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          children: [
                            for (var i = 0; i < timelineZooms.length; i++)
                              ChoiceChip(
                                label: Text(
                                  timelineZooms[i] == null
                                      ? l.timelineZoomAll
                                      : l.timelineZoomHours(
                                          timelineZooms[i]!.inHours,
                                        ),
                                ),
                                selected: i == _zoom,
                                onSelected: (_) => _setZoom(i),
                              ),
                          ],
                        ),
                      ),
                      if (widget.data.loading)
                        Tooltip(
                          message: l.timelineLoading,
                          child: const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The pan and tilt pad, shown instead of the bands; null when closed.
  Widget? get _ptzShown {
    final live = _liveCamera;
    final info = live?.ptzInfo;
    final source = widget.live?.ptz;
    if (!_ptzOpen || live == null || info == null || !info.any) return null;
    if (source == null) return null;
    return PtzPad(
      camera: live.camera.name,
      info: info,
      source: source,
      onError: _ptzFailed,
    );
  }

  /// Previous, back, play, forward, next and live.
  Widget _transport(AppLocalizations l, bool playing) {
    return Row(
      children: [
        _Transport(
          icon: Icons.skip_previous_rounded,
          label: _onReviews
              ? l.timelinePreviousReview
              : l.timelinePreviousPassage,
          onPressed: _seeking ? null : () => _seekPassage(forward: false),
        ),
        _Transport(
          icon: Icons.replay_10_rounded,
          label: l.timelineSeconds(TimelineScreenDefaults.jump.inSeconds),
          tooltip: l.timelineBack(TimelineScreenDefaults.jump.inSeconds),
          onPressed: () =>
              _goTo(_playhead.subtract(TimelineScreenDefaults.jump)),
        ),
        IconButton.filled(
          iconSize: 34,
          tooltip: playing ? l.timelinePause : l.timelinePlay,
          onPressed: _togglePlay,
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
        ),
        _Transport(
          icon: Icons.forward_10_rounded,
          label: l.timelineSeconds(TimelineScreenDefaults.jump.inSeconds),
          tooltip: l.timelineForward(TimelineScreenDefaults.jump.inSeconds),
          onPressed: _live
              ? null
              : () => _goTo(_playhead.add(TimelineScreenDefaults.jump)),
        ),
        _Transport(
          icon: Icons.skip_next_rounded,
          label: _onReviews ? l.timelineNextReview : l.timelineNextPassage,
          onPressed: _seeking ? null : () => _seekPassage(forward: true),
        ),
        if (widget.live != null)
          _Transport(
            icon: Icons.sensors_rounded,
            label: l.timelineLive,
            tooltip: l.timelineGoLive,
            color: _live ? AppColors.live : null,
            onPressed: _live ? null : _goLive,
          ),
      ],
    );
  }

  /// Tools under the video: those of the live, or those of the recording.
  Widget _toolbar(AppLocalizations l) {
    final export = widget.export;
    final live = _live ? _liveCamera : null;
    final fullScreen = ToolbarButton(
      icon: _fullScreen
          ? Icons.fullscreen_exit_rounded
          : Icons.fullscreen_rounded,
      label: l.liveFullScreen,
      active: _fullScreen,
      onPressed: () => _setFullScreen(!_fullScreen),
    );
    if (live != null) {
      final video = live.video;
      final info = live.ptzInfo;
      return CameraToolbar(
        children: [
          if (export != null)
            ToolbarButton(
              icon: Icons.photo_camera_outlined,
              label: l.livePhoto,
              busy: _takingPhoto,
              onPressed: () => _takeLivePhoto(live, export.photos),
            ),
          // Sound only when the stream carries some.
          if (live.playing && video != null && video.hasAudio)
            ToolbarButton(
              icon: video.muted
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              label: l.liveSound,
              tooltip: video.muted ? l.liveSoundOn : l.liveSoundOff,
              active: !video.muted,
              onPressed: () => video.muted = !video.muted,
            ),
          if (live.talkShown)
            ToolbarButton(
              icon: live.talking ? Icons.mic_rounded : Icons.mic_none_rounded,
              label: l.liveTalk,
              tooltip: live.talking ? l.liveTalkStop : l.liveTalkStart,
              active: live.talking,
              busy: live.talkBusy,
              onPressed: live.toggleTalk,
            ),
          if (info != null && info.any && widget.live?.ptz != null)
            ToolbarButton(
              icon: Icons.open_with_rounded,
              label: l.ptz,
              tooltip: _ptzOpen ? l.ptzHide : l.ptzShow,
              active: _ptzOpen,
              onPressed: () => setState(() => _ptzOpen = !_ptzOpen),
            ),
          if (video != null && live.camera.liveStreams.length > 1)
            ToolbarMenu<int>(
              icon: Icons.hd_outlined,
              label: l.liveQuality,
              tooltip: l.liveQuality,
              active: live.manualStream,
              initialValue: live.stream,
              onSelected: live.selectStream,
              items: [
                for (var i = 0; i < live.camera.liveStreams.length; i++)
                  (i, i == 0 ? l.liveStreamMain(i + 1) : l.liveStream(i + 1)),
              ],
            ),
          fullScreen,
        ],
      );
    }
    return CameraToolbar(
      children: [
        if (export != null) ...[
          ToolbarButton(
            icon: Icons.photo_camera_outlined,
            label: l.timelinePhoto,
            busy: _takingPhoto,
            onPressed: () => _takePhoto(export),
          ),
          ToolbarButton(
            icon: Icons.movie_creation_outlined,
            label: l.timelineClip,
            onPressed: () => _exportClip(export),
          ),
        ],
        ToolbarMenu<double>(
          icon: Icons.speed_rounded,
          label: _speedText(_player.speed),
          tooltip: l.timelineSpeed,
          active: _player.speed != 1,
          initialValue: _player.speed,
          onSelected: _setSpeed,
          items: [
            for (final s in TimelineScreenDefaults.speeds) (s, _speedText(s)),
          ],
        ),
        fullScreen,
      ],
    );
  }

  Future<void> _takeLivePhoto(LiveController live, PhotoActions photos) async {
    if (_takingPhoto) return;
    setState(() => _takingPhoto = true);
    await takeLivePhoto(context, live, photos);
    if (mounted) setState(() => _takingPhoto = false);
  }

  /// The video of the camera played, swiped to the next camera and pinched
  /// to zoom; in full screen a tap shows or hides the controls.
  Widget _videoArea(
    AppLocalizations l,
    String locale,
    Map<String, String> labels,
  ) {
    final index = _cameraIndex(_camera);
    return GestureDetector(
      // Moved, not rebuilt, in and out of full screen: the page shown stays
      // the camera played.
      key: _videoKey,
      behavior: HitTestBehavior.opaque,
      onTap: _fullScreen ? () => setState(() => _overlay = !_overlay) : null,
      child: PageView.builder(
        controller: _pages,
        // A zoomed picture moves under the finger instead.
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: widget.cameras.length,
        onPageChanged: _onPage,
        itemBuilder: (context, i) => i == index
            ? _video(l, locale, labels)
            : const ColoredBox(color: Colors.black),
      ),
    );
  }

  /// "×0,5", "×2" in the language of the app.
  String _speedText(double speed) {
    final locale = Localizations.localeOf(context).toString();
    return '×${NumberFormat.decimalPattern(locale).format(speed)}';
  }

  Widget _cameraRow(
    AppLocalizations l,
    Map<String, String> labels,
    TextTheme text,
  ) {
    return Row(
      children: [
        Expanded(child: _cameraMenu(l, labels, text)),
        // An icon only: the previous and next buttons name the mode.
        if (widget.reviews != null && _recorded)
          IconButton(
            tooltip: l.timelineSeekReviewsHint,
            isSelected: _seekReviews,
            icon: const Icon(Icons.person_search_outlined),
            selectedIcon: const Icon(Icons.person_search_rounded),
            onPressed: () => _setSeekReviews(!_seekReviews),
          ),
        if (widget.data.cameras.length > 1 && _recorded)
          FilterChip(
            avatar: const Icon(Icons.grid_view_rounded, size: 18),
            label: Text(l.timelineSeekAll),
            tooltip: l.timelineSeekAllHint,
            selected: _seekAll,
            showCheckmark: false,
            onSelected: _setSeekAll,
          ),
      ],
    );
  }

  Widget _cameraMenu(
    AppLocalizations l,
    Map<String, String> labels,
    TextTheme text,
  ) {
    return Align(
      alignment: Alignment.centerLeft,
      child: PopupMenuButton<String>(
        tooltip: l.timelineCamera,
        initialValue: _camera,
        onSelected: (c) => _selectCamera(c),
        itemBuilder: (_) => [
          for (final c in widget.cameras)
            PopupMenuItem(value: c.name, child: Text(c.label)),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  l.timelinePlaying(labels[_camera] ?? _camera),
                  style: text.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.arrow_drop_down_rounded),
            ],
          ),
        ),
      ),
    );
  }

  Widget _video(
    AppLocalizations l,
    String locale,
    Map<String, String> labels,
  ) {
    final live = widget.live;
    if (_live && live != null) return _liveView(l, locale, labels, live);
    final status = _player.camera == _camera
        ? _player.status
        : PlayerStatus.opening;
    final String? message = switch (status) {
      PlayerStatus.failed
          when !_recordedAt(_playhead) &&
              widget.data.isLoaded(_camera, _playhead) =>
        l.timelineNoRecording,
      PlayerStatus.failed => l.timelinePlaybackFailed,
      _ when _atEnd => l.timelineEnd,
      _ => null,
    };
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (status == PlayerStatus.ready) _zoomable(_player.buildView()),
          if (status == PlayerStatus.opening)
            const Center(child: CircularProgressIndicator()),
          if (message != null)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(message, style: const TextStyle(color: Colors.white)),
                  if (status == PlayerStatus.failed)
                    TextButton(
                      onPressed: () => _open(_playhead),
                      child: Text(l.timelineRetry),
                    ),
                ],
              ),
            ),
          Positioned(
            left: 8,
            top: 8,
            child: _Caption(
              DateFormat('dd/MM HH:mm:ss', locale).format(_playhead),
            ),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: _Caption(labels[_camera] ?? _camera),
          ),
          if (_player.imagePlayback && status == PlayerStatus.ready)
            Positioned(
              right: 8,
              top: 8,
              child: Material(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () => _explainImagePlayback(l),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        const Icon(
                          Icons.photo_library_outlined,
                          size: 14,
                          color: Colors.white,
                        ),
                        Text(
                          l.timelineImagePlayback,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _liveView(
    AppLocalizations l,
    String locale,
    Map<String, String> labels,
    LiveSource live,
  ) {
    final camera = _liveCamera;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (camera != null) _zoomable(LivePane(controller: camera)),
          Positioned(
            left: 8,
            top: 8,
            child: _Caption(
              DateFormat('dd/MM HH:mm:ss', locale).format(_playhead),
            ),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: _Caption(labels[_camera] ?? _camera),
          ),
          Positioned(
            right: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.live,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                l.timelineLiveBadge,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _zoomable(Widget child) => InteractiveViewer(
    transformationController: _zoom2d,
    maxScale: TimelineLayout.maxZoom,
    child: child,
  );

  /// Why the recording is shown as images, and a way to try the video again.
  Future<void> _explainImagePlayback(AppLocalizations l) async {
    final error = _player.videoError;
    final retry = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.timelineImagePlaybackTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(l.timelineImagePlaybackBody),
            if (error != null && error.isNotEmpty)
              SelectableText(
                l.timelineImagePlaybackDetail(error),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textDim,
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.timelineRetryVideo),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l.ok),
          ),
        ],
      ),
    );
    if (retry == true && mounted) await _player.retryVideo();
  }

  Widget _bands(
    AppLocalizations l,
    Map<String, String> labels,
    DateTime now,
    String locale,
  ) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        TimelineBands(
          data: widget.data,
          camera: _camera,
          labels: labels,
          allLabel: l.timelineAllCameras,
          playhead: _playhead,
          span: _span,
          now: now,
          onScrubStart: _onScrubStart,
          onScrub: _onScrub,
          onScrubEnd: _onScrubEnd,
          onPassage: _jumpTo,
          onTime: (t) => _goTo(t),
        ),
        // Fixed playhead in the middle.
        Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                width: 2,
                height: TimelineBands.height - TimelineBands.ticksHeight,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Transport extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltip;
  final VoidCallback? onPressed;

  /// Colour of a button that shows a state (the live on); dimmed when
  /// disabled otherwise.
  final Color? color;

  const _Transport({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tooltip,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? (onPressed == null ? AppColors.textDim : null);
    return Expanded(
      child: Tooltip(
        message: tooltip ?? label,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  final String text;
  const _Caption(this.text);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
    );
  }
}
