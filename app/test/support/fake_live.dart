import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:frigate_mobile/features/live/live_video.dart';

/// Live video whose state the test drives.
class FakeVideo extends LiveVideo {
  @override
  final String stream;
  @override
  LiveVideoStatus status = LiveVideoStatus.connecting;
  @override
  bool hasAudio;
  bool _muted = LiveVideoDefaults.startMuted;
  bool disposed = false;

  @override
  final bool withTalk;
  @override
  bool canTalk = true;
  @override
  bool microphoneFailed = false;
  bool _talking;

  /// Frame returned by [captureFrame]; null means capture unsupported.
  Uint8List? frame;

  FakeVideo(this.stream, {this.hasAudio = false, this.withTalk = false})
    : _talking = withTalk;

  @override
  bool get talking => _talking;
  @override
  set talking(bool value) {
    _talking = value;
    notifyListeners();
  }

  @override
  bool get muted => _muted;
  @override
  set muted(bool value) {
    _muted = value;
    notifyListeners();
  }

  void play() {
    status = LiveVideoStatus.playing;
    notifyListeners();
  }

  void fail() {
    status = LiveVideoStatus.failed;
    notifyListeners();
  }

  @override
  Future<Uint8List?> captureFrame() async => frame;

  @override
  Future<void> start() async {}

  @override
  Widget buildView(BoxFit fit) => SizedBox(key: ValueKey('video-$stream'));

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
