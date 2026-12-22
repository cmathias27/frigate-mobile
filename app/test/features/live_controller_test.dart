import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:frigate_mobile/core/frigate/capabilities.dart';
import 'package:frigate_mobile/features/live/live_controller.dart';

import '../support/fake_live.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final camera = CameraCapabilities(
    name: 'cam_a',
    label: 'Entrée',
    objectDetection: false,
    trackedObjects: const [],
    recording: true,
    continuousDays: 3,
    motionDays: 0,
    alertDays: 0,
    audioDetection: false,
    ptz: false,
    talk: false,
    sound: false,
    liveStreams: const ['cam_a_main', 'cam_a_sub'],
  );

  late List<FakeVideo> videos;
  late List<String> fetched;
  late LiveController live;

  setUp(() {
    videos = [];
    fetched = [];
    live = LiveController(
      camera: camera,
      source: LiveSource(
        fetch: (name, {height}) async {
          fetched.add(name);
          return Uint8List(0);
        },
        videoFactory: (stream, {talk = false}) {
          final video = FakeVideo(stream, withTalk: talk);
          videos.add(video);
          return video;
        },
      ),
    )..open();
  });

  tearDown(() => live.dispose());

  test('opens the light stream, the main one when asked', () {
    expect(videos.single.stream, 'cam_a_sub');
    live.preferLight(false);
    expect(videos.first.disposed, isTrue);
    expect(videos.last.stream, 'cam_a_main');
    live.preferLight(false);
    expect(videos, hasLength(2));
  });

  test('a stream chosen by hand stays', () {
    live.selectStream(0);
    expect(videos.last.stream, 'cam_a_main');
    expect(live.manualStream, isTrue);
    live.preferLight(true);
    expect(videos.last.stream, 'cam_a_main');
  });

  test('closed: nothing open, opened again: images and video', () async {
    live.close();
    expect(live.feed, isNull);
    expect(live.video, isNull);
    expect(videos.single.disposed, isTrue);
    live.open();
    expect(live.feed, isNotNull);
    expect(videos, hasLength(2));
  });

  test('capture falls back to the latest image', () async {
    await live.capture();
    expect(fetched, contains('cam_a'));
  });
}
