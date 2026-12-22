import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../app/theme.dart';
import '../../core/frigate/capabilities.dart';
import '../../l10n/app_localizations.dart';
import 'camera_feed.dart';
import 'feed_tile.dart';
import 'live_controller.dart';
import 'live_pane.dart';
import 'live_tools.dart';
import 'live_video.dart';
import 'photo.dart';
import 'ptz_pad.dart';

/// One camera in full screen (mock-up screen 3): live video when
/// [videoFactory] is given and the server answers, otherwise full-resolution
/// images every second. Pinch to zoom, swipe to the next camera, tap to hide
/// the bars.
///
/// Images show at once and keep refreshing until the first video frame, and
/// again if the video drops, so the screen is never empty.
class CameraFullScreen extends StatefulWidget {
  final List<CameraCapabilities> cameras;
  final String initialCamera;
  final ImageFetcher fetch;
  final LiveVideoFactory? videoFactory;
  final PhotoActions photoActions;
  final VoidCallback? onAuthError;

  /// Opens each camera on its lightest stream rather than the main one.
  final bool lightStreamFirst;

  /// A failed stream hands over to the camera's next one.
  final bool tryOtherStreams;

  /// No images: the video alone, with a retry button when it fails. Ignored
  /// for a camera without video.
  final bool videoOnly;

  const CameraFullScreen({
    super.key,
    required this.cameras,
    required this.initialCamera,
    required this.fetch,
    this.videoFactory,
    this.photoActions = const DevicePhotoActions(),
    this.onAuthError,
    this.lightStreamFirst = false,
    this.tryOtherStreams = LiveVideoDefaults.tryOtherStreams,
    this.videoOnly = false,
    this.talkAllowed,
    this.ptz,
  });

  /// Whether the "Talk" button may show for a camera that accepts sound
  /// (settings); null hides it everywhere.
  final bool Function(String camera)? talkAllowed;

  /// Pan, tilt and zoom of the cameras Frigate controls over ONVIF; null
  /// hides the controls.
  final PtzSource? ptz;

  @override
  State<CameraFullScreen> createState() => _CameraFullScreenState();
}

class _CameraFullScreenState extends State<CameraFullScreen> {
  late final PageController _pageController;
  late final LiveSource _source;
  late int _index;
  late LiveController _live;
  bool _immersive = false;
  bool _takingPhoto = false;

  /// Pan and tilt controls shown over the picture.
  bool _ptzOpen = false;

  CameraCapabilities get _camera => widget.cameras[_index];

  @override
  void initState() {
    super.initState();
    _source = LiveSource(
      fetch: widget.fetch,
      videoFactory: widget.videoFactory,
      onAuthError: widget.onAuthError,
      lightStreamFirst: widget.lightStreamFirst,
      tryOtherStreams: widget.tryOtherStreams,
      videoOnly: widget.videoOnly,
      talkAllowed: widget.talkAllowed,
      ptz: widget.ptz,
    );
    _index = widget.cameras.indexWhere((c) => c.name == widget.initialCamera);
    if (_index < 0) _index = 0;
    _pageController = PageController(initialPage: _index);
    _live = _controller();
  }

  LiveController _controller() =>
      LiveController(camera: _camera, source: _source)
        ..onTalkProblem = _talkProblem
        ..addListener(_onLive)
        ..open();

  void _onLive() {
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
    if (!mounted) return;
    showLiveMessage(context, AppLocalizations.of(context).ptzFailed);
  }

  void _showCamera(int index) {
    _live
      ..removeListener(_onLive)
      ..dispose();
    _index = index;
    _ptzOpen = false;
    _live = _controller();
  }

  Future<void> _takePhoto() async {
    if (_takingPhoto) return;
    setState(() => _takingPhoto = true);
    await takeLivePhoto(context, _live, widget.photoActions);
    if (mounted) setState(() => _takingPhoto = false);
  }

  void _toggleImmersive() {
    setState(() => _immersive = !_immersive);
    SystemChrome.setEnabledSystemUIMode(
      _immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    if (_immersive) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _live
      ..removeListener(_onLive)
      ..dispose();
    _pageController.dispose();
    super.dispose();
  }

  String _subtitle(AppLocalizations l) {
    final video = _live.video;
    final streams = _camera.liveStreams.length;
    if (video != null && video.status != LiveVideoStatus.failed) {
      final quality = streams > 1 ? ' · ${l.liveStream(_live.stream + 1)}' : '';
      return video.status == LiveVideoStatus.playing
          ? '${l.liveModeVideo}$quality'
          : l.liveVideoConnecting;
    }
    if (_live.videoOnly) return l.liveVideoUnavailable;
    final images = l.liveModeSnapshots(
      LiveDefaults.fullScreenInterval.inSeconds,
    );
    return video == null ? images : '${l.liveVideoUnavailable} · $images';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final live = _live;
    final video = live.video;
    final streams = _camera.liveStreams;
    final ptzInfo = live.ptzInfo;
    final playing = live.playing;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _immersive
          ? null
          : AppBar(
              backgroundColor: Colors.black.withValues(alpha: 0.5),
              centerTitle: true,
              title: Column(
                children: [
                  Text(
                    _camera.label,
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _subtitle(l),
                    style: text.bodySmall?.copyWith(color: AppColors.textDim),
                  ),
                ],
              ),
              actions: [
                if (live.videoFailed)
                  IconButton(
                    tooltip: l.liveVideoRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: live.retryVideo,
                  ),
                if (video != null && streams.length > 1)
                  LiveQualityButton(controller: live),
                IconButton(
                  tooltip: l.liveFullScreen,
                  icon: const Icon(Icons.fullscreen_rounded),
                  onPressed: _toggleImmersive,
                ),
              ],
            ),
      body: PageView.builder(
        controller: _pageController,
        itemCount: widget.cameras.length,
        onPageChanged: (i) => setState(() => _showCamera(i)),
        itemBuilder: (context, i) {
          final feed = live.feed;
          if (i != _index || feed == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleImmersive,
            child: ListenableBuilder(
              listenable: feed,
              builder: (context, _) => Stack(
                fit: StackFit.expand,
                children: [
                  InteractiveViewer(
                    maxScale: 6,
                    child: LivePane(controller: live),
                  ),
                  if (!_immersive)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12 + MediaQuery.paddingOf(context).bottom,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 10,
                        children: [
                          Row(
                            spacing: 8,
                            children: [
                              LiveBadge(stale: !playing && feed.isStale),
                              if (!playing && feed.updatedAt != null)
                                Text(
                                  DateFormat.yMd(
                                    Localizations.localeOf(context).toString(),
                                  ).add_Hms().format(feed.updatedAt!),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          if (_ptzOpen && ptzInfo != null && ptzInfo.any)
                            Align(
                              alignment: Alignment.centerRight,
                              child: PtzPad(
                                camera: _camera.name,
                                info: ptzInfo,
                                source: widget.ptz!,
                                onError: _ptzFailed,
                              ),
                            ),
                          _Controls(
                            children: [
                              _ControlButton(
                                icon: Icons.photo_camera_outlined,
                                label: l.livePhoto,
                                busy: _takingPhoto,
                                onPressed: feed.image != null || playing
                                    ? _takePhoto
                                    : null,
                              ),
                              // Sound only when the stream carries some.
                              if (playing && video!.hasAudio)
                                _ControlButton(
                                  icon: video.muted
                                      ? Icons.volume_off_rounded
                                      : Icons.volume_up_rounded,
                                  label: l.liveSound,
                                  tooltip: video.muted
                                      ? l.liveSoundOn
                                      : l.liveSoundOff,
                                  active: !video.muted,
                                  onPressed: () => video.muted = !video.muted,
                                ),
                              if (live.talkShown)
                                _ControlButton(
                                  icon: live.talking
                                      ? Icons.mic_rounded
                                      : Icons.mic_none_rounded,
                                  label: l.liveTalk,
                                  tooltip: live.talking
                                      ? l.liveTalkStop
                                      : l.liveTalkStart,
                                  active: live.talking,
                                  busy: live.talkBusy,
                                  onPressed: live.toggleTalk,
                                ),
                              if (ptzInfo != null && ptzInfo.any)
                                _ControlButton(
                                  icon: Icons.open_with_rounded,
                                  label: l.ptz,
                                  tooltip: _ptzOpen ? l.ptzHide : l.ptzShow,
                                  active: _ptzOpen,
                                  onPressed: () =>
                                      setState(() => _ptzOpen = !_ptzOpen),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Row of buttons under the picture (mock-up screen 3).
class _Controls extends StatelessWidget {
  final List<Widget> children;

  const _Controls({required this.children});

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 6,
      children: [for (final c in children) Expanded(child: c)],
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltip;
  final bool active;
  final bool busy;
  final VoidCallback? onPressed;

  const _ControlButton({
    required this.icon,
    required this.label,
    this.tooltip,
    this.active = false,
    this.busy = false,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final color = active
        ? AppColors.accent
        : enabled
        ? Colors.white
        : AppColors.textDim;
    return Tooltip(
      message: tooltip ?? label,
      child: Material(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: enabled ? onPressed : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (busy)
                  const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(icon, color: color),
                Text(label, style: TextStyle(fontSize: 11, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
