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

  test('capture takes the video frame when there is one', () async {
    videos.single
      ..frame = Uint8List.fromList([7])
      ..play();
    fetched.clear();
    expect(await live.capture(), [7]);
    expect(fetched, isEmpty);
  });

  test('images until the video plays, again when it drops', () async {
    expect(live.feed!.isRunning, isTrue);
    videos.single.play();
    expect(live.playing, isTrue);
    expect(live.feed!.isRunning, isFalse);
  });

  test(
    'a failed stream hands over to the next one once, then images',
    () async {
      videos.single.fail();
      await pumpEventQueue();
      expect(videos.last.stream, 'cam_a_main');
      videos.last.fail();
      await pumpEventQueue();
      expect(videos, hasLength(2));
      expect(live.videoFailed, isTrue);
      expect(live.feed!.isRunning, isTrue);
      live.retryVideo();
      expect(videos, hasLength(3));
    },
  );

  group('talk and video only', () {
    final door = CameraCapabilities(
      name: 'cam_d',
      label: 'Allée',
      objectDetection: false,
      trackedObjects: const [],
      recording: false,
      continuousDays: 0,
      motionDays: 0,
      alertDays: 0,
      audioDetection: false,
      ptz: false,
      talk: true,
      talkStream: 'cam_d_main',
      sound: false,
      liveStreams: const ['cam_d_main', 'cam_d_sub'],
    );

    LiveController controller({bool talk = true, bool videoOnly = false}) {
      final c = LiveController(
        camera: door,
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
          talkAllowed: (_) => talk,
          videoOnly: videoOnly,
        ),
      )..open();
      addTearDown(c.dispose);
      return c;
    }

    test(
      'talk only where allowed, on the talk stream, with the microphone',
      () {
        expect(controller(talk: false).talkShown, isFalse);
        videos.clear();
        final c = controller();
        expect(c.talkShown, isTrue);
        c.toggleTalk();
        expect(videos.first.disposed, isTrue);
        expect(videos.last.stream, 'cam_d_main');
        expect(videos.last.withTalk, isTrue);
        expect(c.talking, isTrue);
        // The same connection then turns the microphone off and on.
        c.toggleTalk();
        expect(c.talking, isFalse);
        expect(videos, hasLength(2));
        // Another stream stops talking.
        c.selectStream(1);
        expect(videos.last.withTalk, isFalse);
      },
    );

    test('a refused microphone is told once per video', () {
      final c = controller();
      final told = <LiveTalkProblem>[];
      c.onTalkProblem = told.add;
      c.toggleTalk();
      videos.last
        ..microphoneFailed = true
        ..play();
      videos.last.play();
      expect(told, [LiveTalkProblem.microphone]);
    });

    test('video only reads no image', () async {
      fetched.clear();
      final c = controller(videoOnly: true);
      expect(c.videoOnly, isTrue);
      expect(c.feed!.isRunning, isFalse);
      videos.last.fail();
      await pumpEventQueue();
      expect(c.feed!.isRunning, isFalse);
    });
  });
}
