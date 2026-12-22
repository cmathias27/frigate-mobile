import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frigate_mobile/app/theme.dart';
import 'package:frigate_mobile/core/frigate/capabilities.dart';
import 'package:frigate_mobile/core/frigate/client.dart';
import 'package:frigate_mobile/core/frigate/recordings.dart';
import 'package:frigate_mobile/core/frigate/reviews.dart';
import 'package:frigate_mobile/core/storage/preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:frigate_mobile/core/frigate/ptz.dart';
import 'package:frigate_mobile/features/live/photo.dart';
import 'package:frigate_mobile/features/live/live_pane.dart';
import 'package:frigate_mobile/features/live/ptz_pad.dart';

import '../support/fake_live.dart';

import 'package:frigate_mobile/features/timeline/clip_sheet.dart';
import 'package:frigate_mobile/features/timeline/motion_passages.dart';
import 'package:frigate_mobile/features/timeline/recording_history.dart';
import 'package:frigate_mobile/features/timeline/recording_player.dart';
import 'package:frigate_mobile/features/timeline/review_seek.dart';
import 'package:frigate_mobile/features/timeline/timeline_bands.dart';
import 'package:frigate_mobile/features/timeline/timeline_data.dart';
import 'package:frigate_mobile/features/timeline/timeline_screen.dart';
import 'package:frigate_mobile/l10n/app_localizations.dart';

final _now = DateTime(2026, 1, 10, 12);

RecordingSegment _seg(DateTime start, int motion, {int seconds = 10}) =>
    RecordingSegment(
      start: start,
      end: start.add(Duration(seconds: seconds)),
      motion: motion,
    );

/// Segments every 10 s from [from] to [to] with a [base] motion, and
/// [spikes] (start → motion) replacing it.
List<RecordingSegment> _recording(
  DateTime from,
  DateTime to, {
  int base = 0,
  Map<DateTime, int> spikes = const {},
}) => [
  for (var t = from; t.isBefore(to); t = t.add(const Duration(seconds: 10)))
    _seg(t, spikes[t] ?? base),
];

/// Serves fixed recordings per camera and records the hours asked.
class _FakeRecordings {
  final Map<String, List<RecordingSegment>> byCamera;
  final calls = <(String, DateTime)>[];
  bool expired = false;

  _FakeRecordings(this.byCamera);

  Future<List<RecordingSegment>> fetch(
    String camera,
    DateTime after,
    DateTime before,
  ) async {
    calls.add((camera, after));
    if (expired) throw const FrigateAuthException('expired');
    return [
      for (final s in byCamera[camera] ?? const <RecordingSegment>[])
        if (!s.end.isBefore(after) && !s.start.isAfter(before)) s,
    ];
  }
}

class _FakePlayer extends RecordingPlayer {
  final opened = <(String, DateTime, DateTime)>[];
  final seeks = <DateTime>[];
  @override
  PlayerStatus status = PlayerStatus.idle;
  @override
  String? camera;
  @override
  DateTime? start;
  @override
  DateTime? end;
  @override
  DateTime? time;
  @override
  bool playing = false;
  @override
  bool completed = false;
  bool disposed = false;
  @override
  bool imagePlayback = false;
  @override
  String? videoError;
  int videoRetries = 0;
  @override
  double speed = 1;

  @override
  Future<void> setSpeed(double speed) async {
    this.speed = speed;
    notifyListeners();
  }

  @override
  Future<void> retryVideo() async {
    videoRetries++;
    imagePlayback = false;
    notifyListeners();
  }

  @override
  Future<void> open(String camera, DateTime start, DateTime end) async {
    opened.add((camera, start, end));
    this.camera = camera;
    this.start = start;
    this.end = end;
    time = start;
    playing = false;
    status = PlayerStatus.ready;
    notifyListeners();
  }

  @override
  Future<void> play() async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> seek(DateTime time) async {
    seeks.add(time);
    this.time = time;
    notifyListeners();
  }

  @override
  Widget buildView() => const SizedBox(key: ValueKey('player'));

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

CameraCapabilities _camera(
  String name,
  String label, {
  List<String>? streams,
  bool talk = false,
  bool ptz = false,
}) => CameraCapabilities(
  name: name,
  label: label,
  objectDetection: false,
  trackedObjects: const [],
  recording: true,
  continuousDays: 3,
  motionDays: 0,
  alertDays: 0,
  audioDetection: false,
  ptz: ptz,
  talk: talk,
  talkStream: talk ? (streams ?? [name]).first : null,
  sound: false,
  liveStreams: streams ?? [name],
);

class _FakePhotos implements PhotoActions {
  final saved = <String>[];

  @override
  Future<void> save(Uint8List jpeg, String name) async => saved.add(name);

  @override
  Future<void> share(Uint8List jpeg, String name) async {}
}

Widget _app(Widget child) => MaterialApp(
  theme: buildDarkTheme(),
  locale: const Locale('fr'),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  group('recordings', () {
    test('parseRecordings sorts and skips unusable items', () {
      final segments = parseRecordings([
        {'start_time': 20, 'end_time': 30.5, 'motion': 4},
        {'start_time': 10, 'end_time': 20, 'motion': 0},
        {'start_time': 'x', 'end_time': 20},
        {'start_time': 40, 'end_time': 30},
        'nope',
      ]);
      expect(segments.map((s) => s.start.millisecondsSinceEpoch), [
        10000,
        20000,
      ]);
      expect(segments.last.end.millisecondsSinceEpoch, 30500);
      expect(segments.last.motion, 4);
      expect(parseRecordings({'not': 'a list'}), isEmpty);
    });
  });

  group('recording history', () {
    test('summary hours asked in UTC land on local days', () {
      final hours = parseRecordingHours([
        {
          'day': '2026-01-09',
          'hours': [
            {'hour': '23', 'duration': 3600, 'motion': 12},
            {'hour': 'x', 'duration': 10},
            {'hour': '22', 'duration': 1800.5},
          ],
        },
        {'day': 'nope', 'hours': []},
        'nope',
      ]);
      expect(hours, hasLength(2));
      expect(hours.first.start, DateTime.utc(2026, 1, 9, 22).toLocal());
      expect(hours.first.recorded, const Duration(milliseconds: 1800500));
      expect(hours.last.start, DateTime.utc(2026, 1, 9, 23).toLocal());
      expect(hours.last.motion, 12);
      expect(parseRecordingHours({'not': 'a list'}), isEmpty);
    });

    RecordingHour hour(DateTime start, int minutes) => RecordingHour(
      start: start,
      recorded: Duration(minutes: minutes),
      motion: 0,
    );

    test('a day is full when one camera recorded most of it', () {
      final history = buildHistory(
        {
          'cam_a': [
            // Oldest recording at 18:00: the evening is all that counts.
            for (var h = 18; h < 24; h++) hour(DateTime(2026, 1, 8, h), 60),
            for (var h = 0; h < 24; h++) hour(DateTime(2026, 1, 9, h), 20),
            for (var h = 0; h < 12; h++) hour(DateTime(2026, 1, 10, h), 55),
          ],
          'cam_b': [
            for (var h = 0; h < 24; h++) hour(DateTime(2026, 1, 9, h), 50),
            hour(DateTime(2026, 1, 7, 3), 0),
          ],
        },
        now: _now,
      );
      expect(history.oldest, DateTime(2026, 1, 8, 18));
      expect(history.at(DateTime(2026, 1, 8, 20)), DayRecording.full);
      expect(history.at(DateTime(2026, 1, 9)), DayRecording.full);
      // Up to now only.
      expect(history.at(DateTime(2026, 1, 10)), DayRecording.full);
      expect(history.at(DateTime(2026, 1, 7)), isNull);
      expect(history.newestDay, DateTime(2026, 1, 10));

      final strict = buildHistory(
        {
          'cam_a': [
            for (var h = 0; h < 24; h++) hour(DateTime(2026, 1, 9, h), 20),
          ],
        },
        now: _now,
        oldest: DateTime(2026, 1, 1),
      );
      expect(strict.at(DateTime(2026, 1, 9)), DayRecording.partial);
    });

    test(
      'loading skips a camera in error and finds the exact oldest',
      () async {
        final asked = <(String, DateTime)>[];
        final history = await loadRecordingHistory(
          cameras: ['cam_a', 'cam_b'],
          clock: () => _now,
          fetchHours: (camera) async {
            if (camera == 'cam_b') throw const FrigateNetworkException('down');
            return [hour(DateTime(2026, 1, 9, 6), 46)];
          },
          fetchSegments: (camera, after, before) async {
            asked.add((camera, after));
            return [_seg(DateTime(2026, 1, 9, 6, 14), 0)];
          },
        );
        expect(asked, [('cam_a', DateTime(2026, 1, 9, 6))]);
        expect(history.oldest, DateTime(2026, 1, 9, 6, 14));
        expect(history.at(DateTime(2026, 1, 9)), DayRecording.partial);

        expect(
          loadRecordingHistory(
            cameras: ['cam_a'],
            fetchHours: (_) async =>
                throw const FrigateAuthException('expired'),
            fetchSegments: (_, _, _) async => const [],
          ),
          throwsA(isA<FrigateAuthException>()),
        );
      },
    );
  });

  group('motion passages', () {
    test('threshold follows the camera, never below the floor', () {
      expect(passageThreshold([0, 0, 0, 2, 3]), 10);
      // q1 10, q3 30: 30 + 1.5 × 20.
      final noisy = [0, 10, 20, 30, 40];
      expect(passageThreshold(noisy), 60);
      expect(passageThreshold(<int>[]), 10);
      expect(
        passageThreshold(noisy, const PassageSettings(threshold: 25)),
        25,
      );
    });

    test('runs above the threshold are merged within the gap', () {
      final t0 = _now;
      final segments = [
        _seg(t0, 50),
        _seg(t0.add(const Duration(seconds: 10)), 80),
        _seg(t0.add(const Duration(seconds: 20)), 2),
        // 20 s after the first run: merged.
        _seg(t0.add(const Duration(seconds: 40)), 30),
        // Two minutes later: a new passage.
        _seg(t0.add(const Duration(minutes: 3)), 40),
      ];
      final passages = findPassages('cam_a', segments, 20);
      expect(passages, hasLength(2));
      expect(passages.first.start, t0);
      expect(passages.first.end, t0.add(const Duration(seconds: 50)));
      expect(passages.first.peak, 80);
      expect(passages.last.camera, 'cam_a');

      final long = findPassages(
        'cam_a',
        segments,
        20,
        const PassageSettings(minDuration: Duration(seconds: 30)),
      );
      expect(long, hasLength(1));
    });

    test('coverage splits on holes in the recording', () {
      final t0 = _now;
      final coverage = recordingCoverage([
        _seg(t0, 0),
        _seg(t0.add(const Duration(seconds: 11)), 0),
        _seg(t0.add(const Duration(minutes: 5)), 0),
      ]);
      expect(coverage, hasLength(2));
      expect(coverage.first.end, t0.add(const Duration(seconds: 21)));
    });
  });

  group('TimelineData', () {
    final hourAgo = _now.subtract(const Duration(hours: 1));

    test('fetches the visible hours once, the focus camera first', () async {
      final server = _FakeRecordings({
        'cam_a': _recording(hourAgo, _now),
        'cam_b': _recording(hourAgo, _now),
      });
      var now = _now;
      final data = TimelineData(
        cameras: ['cam_a', 'cam_b'],
        fetch: server.fetch,
        clock: () => now,
      );
      data.ensure(hourAgo, _now, focus: 'cam_b');
      expect(data.loading, isTrue);
      await pumpEventQueue();
      expect(server.calls.first.$1, 'cam_b');
      expect(server.calls, hasLength(2));
      expect(data.segments('cam_a'), hasLength(360));
      expect(data.isLoaded('cam_a', hourAgo), isTrue);
      expect(data.loading, isFalse);

      data.ensure(hourAgo, _now, focus: 'cam_a');
      await pumpEventQueue();
      expect(server.calls, hasLength(2));
      data.dispose();
    });

    test('an hour still being recorded is fetched again later', () async {
      final server = _FakeRecordings({'cam_a': _recording(_now, _now)});
      var now = _now.add(const Duration(minutes: 20));
      final data = TimelineData(
        cameras: ['cam_a'],
        fetch: server.fetch,
        clock: () => now,
      );
      data.ensure(_now, now, focus: 'cam_a');
      await pumpEventQueue();
      expect(server.calls, hasLength(1));
      data.ensure(_now, now, focus: 'cam_a');
      await pumpEventQueue();
      expect(server.calls, hasLength(1));
      now = now.add(TimelineDefaults.liveRefresh);
      data.ensure(_now, now, focus: 'cam_a');
      await pumpEventQueue();
      expect(server.calls, hasLength(2));
      data.dispose();
    });

    test('a wide window only fills the focus camera', () async {
      final server = _FakeRecordings({});
      final cameras = [for (var i = 0; i < 6; i++) 'cam_$i'];
      final data = TimelineData(
        cameras: cameras,
        fetch: server.fetch,
        clock: () => _now,
      );
      data.ensure(
        _now.subtract(const Duration(hours: 24)),
        _now,
        focus: 'cam_3',
      );
      await pumpEventQueue();
      expect(server.calls.map((c) => c.$1).toSet(), {'cam_3'});
      expect(server.calls, hasLength(24));
      data.dispose();
    });

    test('previous and next find passages of any camera', () async {
      final quietFrom = _now.subtract(const Duration(hours: 5));
      final early = _now.subtract(const Duration(hours: 4, minutes: 30));
      final late = _now.subtract(const Duration(minutes: 10));
      final server = _FakeRecordings({
        'cam_a': _recording(quietFrom, _now, spikes: {early: 90}),
        'cam_b': _recording(quietFrom, _now, spikes: {late: 90}),
      });
      final data = TimelineData(
        cameras: ['cam_a', 'cam_b'],
        fetch: server.fetch,
        clock: () => _now,
      );
      final from = _now.subtract(const Duration(hours: 2));

      final next = await data.seekPassage(from, forward: true);
      expect(next?.camera, 'cam_b');
      expect(next?.start, late);

      final previous = await data.seekPassage(from, forward: false);
      expect(previous?.camera, 'cam_a');
      expect(previous?.start, early);

      // Nothing after the last passage up to now.
      expect(await data.seekPassage(late, forward: true), isNull);

      // Limited to one camera.
      final ownNext = await data.seekPassage(
        from,
        forward: true,
        camera: 'cam_a',
      );
      expect(ownNext, isNull);
      final ownPrevious = await data.seekPassage(
        from,
        forward: false,
        camera: 'cam_b',
      );
      expect(ownPrevious, isNull);
      expect(
        (await data.seekPassage(from, forward: false, camera: 'cam_a'))?.start,
        early,
      );
      data.dispose();
    });

    test('an expired session is reported', () async {
      final server = _FakeRecordings({})..expired = true;
      var expired = 0;
      final data = TimelineData(
        cameras: ['cam_a'],
        fetch: server.fetch,
        clock: () => _now,
        onAuthError: () => expired++,
      );
      data.ensure(
        _now.subtract(const Duration(hours: 1)),
        _now,
        focus: 'cam_a',
      );
      await pumpEventQueue();
      expect(expired, 1);
      data.dispose();
    });

    test('historySpan covers the longest retention', () {
      expect(historySpan([0, 0.5]), const Duration(days: 1));
      expect(historySpan([3, 10, 0]), const Duration(days: 10));
    });
  });

  // check.sh runs the tests in Europe/Paris: clocks go forward on
  // 29 March 2026 and back on 25 October 2026.
  group('days the clocks change', () {
    List<DateTime> ticks(DateTime from, Duration span, Duration step) {
      final end = from.add(span);
      final all = <DateTime>[];
      for (
        var t = alignTick(from, step);
        !t.isAfter(end);
        t = nextTick(t, step)
      ) {
        all.add(t);
      }
      return all;
    }

    void expectSteady(List<DateTime> all, DateTime from, int minutes) {
      expect(all.first.isBefore(from), isFalse);
      for (var i = 1; i < all.length; i++) {
        expect(all[i].isAfter(all[i - 1]), isTrue, reason: '${all[i]}');
      }
      for (final t in all) {
        expect((t.hour * 60 + t.minute) % minutes, 0, reason: '$t');
      }
    }

    test('hour ticks keep round hours', () {
      for (final day in [DateTime(2026, 3, 29), DateTime(2026, 10, 25)]) {
        final from = day.add(const Duration(minutes: 30));
        final all = ticks(
          from,
          DateTime(day.year, day.month, day.day + 1, 0, 30).difference(from),
          const Duration(hours: 4),
        );
        expect(all.map((t) => t.hour), [4, 8, 12, 16, 20, 0], reason: '$day');
      }
    });

    test('minute ticks go through the change', () {
      final spring = DateTime(2026, 3, 29, 1, 30);
      expectSteady(
        ticks(spring, const Duration(hours: 1), const Duration(minutes: 10)),
        spring,
        10,
      );
      final autumn = DateTime(2026, 10, 25, 1, 30);
      final all = ticks(
        autumn,
        const Duration(hours: 3),
        const Duration(minutes: 10),
      );
      expectSteady(all, autumn, 10);
      expect(all.last.hour, 3);

      // In the hour lived twice, from its second pass.
      final again = DateTime.utc(2026, 10, 25, 1, 15).toLocal();
      expectSteady(
        ticks(again, const Duration(hours: 1), const Duration(minutes: 10)),
        again,
        10,
      );
    });

    test('day ticks fall at midnight', () {
      final all = ticks(
        DateTime(2026, 3, 27, 9),
        const Duration(days: 4),
        const Duration(days: 1),
      );
      expect(all.map((t) => (t.day, t.hour)), [
        (28, 0),
        (29, 0),
        (30, 0),
        (31, 0),
      ]);
    });

    test('a day later is the same time on the clock', () {
      final before = DateTime(2026, 3, 28, 12);
      expect(shiftDay(before, 1), DateTime(2026, 3, 29, 12));
      expect(shiftDay(DateTime(2026, 3, 29, 12), -1), before);
      expect(
        shiftDay(DateTime(2026, 10, 24, 22, 15), 1),
        DateTime(2026, 10, 25, 22, 15),
      );
    });
  });

  group('TimelineBands', () {
    final spike = _now.subtract(const Duration(minutes: 30));
    late TimelineData data;
    late List<MotionPassage> passages;
    late List<DateTime> times;

    Future<void> pumpBands(WidgetTester tester) async {
      final server = _FakeRecordings({
        'cam_a': _recording(_now.subtract(const Duration(hours: 1)), _now),
        'cam_b': _recording(
          _now.subtract(const Duration(hours: 1)),
          _now,
          spikes: {spike: 90},
        ),
      });
      data = TimelineData(
        cameras: ['cam_a', 'cam_b'],
        fetch: server.fetch,
        clock: () => _now,
      );
      addTearDown(data.dispose);
      passages = [];
      times = [];
      data.ensure(
        _now.subtract(const Duration(hours: 1)),
        _now,
        focus: 'cam_a',
      );
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 328,
                child: TimelineBands(
                  data: data,
                  camera: 'cam_a',
                  labels: const {'cam_a': 'Entrée', 'cam_b': 'Cour'},
                  allLabel: 'Toutes les caméras',
                  playhead: spike,
                  span: const Duration(hours: 1),
                  now: _now,
                  onScrubStart: () {},
                  onScrub: (_) {},
                  onScrubEnd: () {},
                  onPassage: passages.add,
                  onTime: times.add,
                ),
              ),
            ),
          ),
        ),
      );
      expect(data.allPassages(), isNotEmpty);
    }

    Future<void> tapBands(WidgetTester tester, double x, double y) => tester
        .tapAt(tester.getTopLeft(find.byType(TimelineBands)) + Offset(x, y));

    testWidgets('tapping the top band picks the time, not a passage', (
      tester,
    ) async {
      await pumpBands(tester);
      await tapBands(tester, 164, TimelineBands.cameraHeight / 2);
      expect(passages, isEmpty);
      expect(times, hasLength(1));
    });

    testWidgets('tapping the lower band picks the nearest passage', (
      tester,
    ) async {
      await pumpBands(tester);
      await tapBands(
        tester,
        164,
        TimelineBands.allTop + TimelineBands.allHeight / 2,
      );
      expect(times, isEmpty);
      expect(passages.single.camera, 'cam_b');
    });

    testWidgets('the lower band away from passages and the gap pick a time', (
      tester,
    ) async {
      await pumpBands(tester);
      await tapBands(
        tester,
        20,
        TimelineBands.allTop + TimelineBands.allHeight / 2,
      );
      await tapBands(
        tester,
        164,
        TimelineBands.cameraHeight + TimelineBands.gap / 2,
      );
      expect(passages, isEmpty);
      expect(times, hasLength(2));
    });

    testWidgets('the ticks do nothing', (tester) async {
      await pumpBands(tester);
      await tapBands(
        tester,
        164,
        TimelineBands.height - TimelineBands.ticksHeight / 2,
      );
      expect(passages, isEmpty);
      expect(times, isEmpty);
    });
  });

  group('TimelineScreen', () {
    late _FakeRecordings server;
    late TimelineData data;
    late _FakePlayer player;
    RecordingHistory? history;
    final passageAt = _now.subtract(const Duration(minutes: 30));

    setUp(() {
      final from = _now.subtract(const Duration(hours: 4));
      server = _FakeRecordings({
        'cam_a': _recording(from, _now, base: 1),
        'cam_b': _recording(from, _now, spikes: {passageAt: 80}),
      });
      data = TimelineData(
        cameras: ['cam_a', 'cam_b'],
        fetch: server.fetch,
        clock: () => _now,
      );
      player = _FakePlayer();
      history = null;
    });

    tearDown(() => data.dispose());

    Future<void> pumpScreen(
      WidgetTester tester, {
      MotionPassage? openAt,
      RecordingExport? export,
      Preferences? preferences,
      LiveSource? live,
      ReviewSeeker? reviews,
      Size size = const Size(1080, 2340),
      List<CameraCapabilities>? cameras,
      bool fullScreenLightFirst = false,
      ValueChanged<bool>? onFullScreen,
      String? initialCamera,
    }) async {
      // Phone-sized screen, so every control is laid out.
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          TimelineScreen(
            cameras:
                cameras ??
                [_camera('cam_a', 'Entrée'), _camera('cam_b', 'Cour')],
            fullScreenLightFirst: fullScreenLightFirst,
            onFullScreen: onFullScreen,
            initialCamera: initialCamera,
            data: data,
            playerFactory: () => player,
            clock: () => _now,
            loadHistory: history == null ? null : () async => history!,
            openAt: openAt,
            export: export,
            preferences: preferences,
            live: live,
            reviews: reviews,
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('fits a window or a tablet in landscape', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await pumpScreen(tester, size: const Size(2340, 1080));
      expect(tester.takeException(), isNull);
      // The controls below stay reachable, no automatic full screen.
      expect(find.byTooltip('Jour précédent'), findsOneWidget);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await pumpScreen(tester, size: const Size(3840, 2400));
      expect(find.byTooltip('Jour précédent'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a phone turned shows the video alone, upright not', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final told = <bool>[];
      await pumpScreen(tester, onFullScreen: told.add);
      expect(find.byType(TimelineBands), findsOneWidget);

      tester.view.physicalSize = const Size(2340, 1080);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(TimelineBands), findsNothing);
      expect(told, [true]);

      // A tap shows the controls over the video.
      await tester.tapAt(const Offset(390, 100));
      await tester.pump();
      expect(find.byType(TimelineBands), findsOneWidget);
      expect(find.byTooltip('Plein écran'), findsOneWidget);

      tester.view.physicalSize = const Size(1080, 2340);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Jour précédent'), findsOneWidget);
      expect(told, [true, false]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('full screen button: video alone, a tap shows the controls', (
      tester,
    ) async {
      final told = <bool>[];
      await pumpScreen(tester, onFullScreen: told.add);
      await tester.tap(find.byTooltip('Plein écran'));
      await tester.pumpAndSettle();
      expect(find.byType(TimelineBands), findsNothing);
      expect(told, [true]);
      await tester.tapAt(const Offset(180, 100));
      await tester.pump();
      expect(find.byType(TimelineBands), findsOneWidget);
      await tester.tap(find.byTooltip('Plein écran'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Jour précédent'), findsOneWidget);
      expect(told, [true, false]);
    });

    group('live tools', () {
      late List<FakeVideo> videos;
      var withAudio = false;

      LiveSource source({
        bool Function(String camera)? talkAllowed,
        PtzSource? ptz,
        bool lightStreamFirst = true,
      }) => LiveSource(
        fetch: (camera, {height}) async => Uint8List(0),
        videoFactory: (stream, {talk = false}) {
          final video = FakeVideo(stream, hasAudio: withAudio, withTalk: talk);
          videos.add(video);
          return video;
        },
        talkAllowed: talkAllowed,
        ptz: ptz,
        lightStreamFirst: lightStreamFirst,
      );

      final door = _camera(
        'cam_a',
        'Entrée',
        streams: ['cam_a_main', 'cam_a_sub'],
        talk: true,
      );
      final export = RecordingExport(
        open: (path, {headers = const {}}) => throw UnimplementedError(),
        frame: (camera, time) async => Uint8List(0),
        cacheDirectory: () async => Directory.systemTemp,
        photos: _FakePhotos(),
      );

      setUp(() {
        videos = [];
        withAudio = false;
      });

      testWidgets('live: photo, sound, talk, quality, full screen', (
        tester,
      ) async {
        withAudio = true;
        await pumpScreen(
          tester,
          cameras: [door, _camera('cam_b', 'Cour')],
          export: export,
          live: source(talkAllowed: (_) => true),
        );
        videos.single.play();
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Photo'), findsOneWidget);
        expect(find.byTooltip('Activer le son'), findsOneWidget);
        expect(find.byTooltip('Parler à la caméra'), findsOneWidget);
        expect(find.byTooltip('Qualité'), findsOneWidget);
        expect(find.byTooltip('Plein écran'), findsOneWidget);
        expect(find.text('Extrait'), findsNothing);
        expect(find.byTooltip('Vitesse de lecture'), findsNothing);

        await tester.tap(find.byTooltip('Activer le son'));
        await tester.pump();
        expect(videos.single.muted, isFalse);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('recording: photo, clip, speed, full screen', (
        tester,
      ) async {
        await pumpScreen(tester, cameras: [door], export: export);
        expect(find.text('Photo'), findsOneWidget);
        expect(find.text('Extrait'), findsOneWidget);
        expect(find.byTooltip('Vitesse de lecture'), findsOneWidget);
        expect(find.byTooltip('Plein écran'), findsOneWidget);
        expect(find.byTooltip('Parler à la caméra'), findsNothing);
        expect(find.byTooltip('Qualité'), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);
      });

      testWidgets('no talk nor quality without the camera or the setting', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          cameras: [_camera('cam_a', 'Entrée')],
          live: source(talkAllowed: (_) => true),
        );
        expect(find.byTooltip('Parler à la caméra'), findsNothing);
        expect(find.byTooltip('Qualité'), findsNothing);
        await pumpScreen(tester, cameras: [door], live: source());
        expect(find.byTooltip('Parler à la caméra'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('talk reopens the video with the microphone', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          cameras: [door],
          live: source(talkAllowed: (_) => true),
        );
        expect(videos.single.stream, 'cam_a_sub');
        await tester.tap(find.byTooltip('Parler à la caméra'));
        await tester.pump();
        expect(videos.first.disposed, isTrue);
        expect(videos.last.withTalk, isTrue);
        expect(videos.last.stream, 'cam_a_main');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('nothing overflows at 360 dp with every tool', (
        tester,
      ) async {
        withAudio = true;
        final ptz = PtzSource(
          info: (_) async => const PtzInfo(features: {'pt', 'zoom'}),
          send: (_, _) async {},
        );
        await pumpScreen(
          tester,
          cameras: [
            _camera(
              'cam_a',
              'Entrée',
              streams: ['cam_a_main', 'cam_a_sub'],
              talk: true,
              ptz: true,
            ),
          ],
          export: export,
          live: source(talkAllowed: (_) => true, ptz: ptz),
        );
        videos.single.play();
        await tester.pump();
        expect(
          find.byTooltip('Afficher les commandes d\'orientation'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('the PTZ pad replaces the bands until closed or played', (
        tester,
      ) async {
        final ptz = PtzSource(
          info: (_) async => const PtzInfo(features: {'pt'}),
          send: (_, _) async {},
        );
        await pumpScreen(
          tester,
          cameras: [
            _camera('cam_a', 'Entrée', ptz: true),
            _camera('cam_b', 'Cour'),
          ],
          live: source(ptz: ptz),
        );
        await tester.pump();
        await tester.tap(
          find.byTooltip('Afficher les commandes d\'orientation'),
        );
        await tester.pump();
        expect(find.byType(PtzPad), findsOneWidget);
        expect(find.byType(TimelineBands), findsNothing);
        await tester.tap(
          find.byTooltip('Masquer les commandes d\'orientation'),
        );
        await tester.pump();
        expect(find.byType(PtzPad), findsNothing);
        expect(find.byType(TimelineBands), findsOneWidget);

        // Another camera closes it.
        await tester.tap(
          find.byTooltip('Afficher les commandes d\'orientation'),
        );
        await tester.pump();
        await tester.tap(find.text('Lecture · Entrée'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cour').last);
        await tester.pump();
        expect(find.byType(PtzPad), findsNothing);
        expect(find.byType(TimelineBands), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('opens live on the camera tapped in the grid', (
        tester,
      ) async {
        await pumpScreen(tester, live: source(), initialCamera: 'cam_b');
        expect(find.text('Lecture · Cour'), findsOneWidget);
        expect(find.text('DIRECT'), findsOneWidget);
        expect(videos.single.stream, 'cam_b');
        expect(player.opened, isEmpty);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('a camera that does not record shows its live alone', (
        tester,
      ) async {
        final cameras = [
          _camera('cam_a', 'Entrée'),
          _camera('cam_b', 'Cour'),
          _camera('cam_c', 'Allée'),
        ];
        await pumpScreen(
          tester,
          cameras: cameras,
          live: source(),
          initialCamera: 'cam_c',
        );
        expect(find.text('Lecture · Allée'), findsOneWidget);
        expect(find.text('DIRECT'), findsOneWidget);
        expect(
          find.text('Cette caméra n\'enregistre pas : direct seulement'),
          findsOneWidget,
        );
        expect(find.byType(TimelineBands), findsNothing);
        expect(tester.takeException(), isNull);

        // Back to a camera that records: its timeline.
        await tester.fling(
          find.byType(PageView),
          const Offset(300, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('Lecture · Cour'), findsOneWidget);
        expect(find.byType(TimelineBands), findsOneWidget);

        // From a recording, the camera without one opens live.
        await tester.tap(find.byTooltip('Pause'));
        await tester.pump();
        expect(find.text('DIRECT'), findsNothing);
        await tester.fling(
          find.byType(PageView),
          const Offset(-300, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('Lecture · Allée'), findsOneWidget);
        expect(find.text('DIRECT'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('swiping the live opens the next camera live', (
        tester,
      ) async {
        await pumpScreen(tester, live: source());
        await tester.fling(
          find.byType(PageView),
          const Offset(-300, 0),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('Lecture · Cour'), findsOneWidget);
        expect(find.text('DIRECT'), findsOneWidget);
        expect(videos.first.disposed, isTrue);
        expect(videos.last.stream, 'cam_b');
        expect(player.opened, isEmpty);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('auto quality: light in the view, main in full screen, '
          'kept while talking', (tester) async {
        await pumpScreen(
          tester,
          cameras: [door],
          live: source(talkAllowed: (_) => true),
        );
        expect(videos.last.stream, 'cam_a_sub');
        await tester.tap(find.byTooltip('Plein écran'));
        await tester.pumpAndSettle();
        expect(videos.last.stream, 'cam_a_main');
        await tester.tapAt(const Offset(180, 100));
        await tester.pump();
        await tester.tap(find.byTooltip('Plein écran'));
        await tester.pumpAndSettle();
        expect(videos.last.stream, 'cam_a_sub');

        // Talking: the stream stays when going full screen.
        await tester.tap(find.byTooltip('Parler à la caméra'));
        await tester.pump();
        final talking = videos.length;
        await tester.tap(find.byTooltip('Plein écran'));
        await tester.pumpAndSettle();
        expect(videos, hasLength(talking));
        await tester.pumpWidget(const SizedBox());
      });
    });

    testWidgets('full screen keeps the camera chosen in the menu', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.tap(find.text('Lecture · Entrée'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cour').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Plein écran'));
      await tester.pumpAndSettle();
      // The video's caption names the camera played, not a black page.
      expect(find.text('Cour'), findsOneWidget);
      await tester.tapAt(const Offset(180, 100));
      await tester.pump();
      await tester.tap(find.byTooltip('Plein écran'));
      await tester.pumpAndSettle();
      expect(find.text('Lecture · Cour'), findsOneWidget);
      expect(find.text('Cour'), findsOneWidget);
    });

    testWidgets('choosing the camera already live keeps its live', (
      tester,
    ) async {
      final videos = <FakeVideo>[];
      await pumpScreen(
        tester,
        live: LiveSource(
          fetch: (camera, {height}) async => Uint8List(0),
          videoFactory: (stream, {talk = false}) {
            final video = FakeVideo(stream);
            videos.add(video);
            return video;
          },
        ),
      );
      await tester.tap(find.text('Lecture · Entrée'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrée').last);
      await tester.pumpAndSettle();
      expect(videos, hasLength(1));
      expect(videos.single.disposed, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('swiping a recording opens the next camera at the same time', (
      tester,
    ) async {
      await pumpScreen(tester);
      final at = player.opened.single.$2;
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      final (camera, start, _) = player.opened.last;
      expect(camera, 'cam_b');
      expect(start, at);
    });

    testWidgets('no clip nor photo without export', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Extrait'), findsNothing);
      expect(find.text('Photo'), findsNothing);
    });

    testWidgets('saves the recorded frame under the playhead', (tester) async {
      final photos = _FakePhotos();
      final asked = <(String, DateTime)>[];
      await pumpScreen(
        tester,
        export: RecordingExport(
          open: (path, {headers = const {}}) => throw UnimplementedError(),
          frame: (camera, time) async {
            asked.add((camera, time));
            return Uint8List.fromList([1, 2, 3]);
          },
          cacheDirectory: () async => Directory.systemTemp,
          photos: photos,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Photo'));
      await tester.tap(find.text('Photo'));
      await tester.pumpAndSettle();
      final (camera, time) = asked.single;
      expect(camera, 'cam_a');
      expect(time, _now.subtract(TimelineScreenDefaults.startBehindNow));
      expect(photos.saved, ['cam_a_20260110_115900']);
      expect(find.textContaining('album Frigate'), findsOneWidget);
    });

    testWidgets('opens the clip sheet on the playhead', (tester) async {
      await pumpScreen(
        tester,
        export: RecordingExport(
          open: (path, {headers = const {}}) => throw UnimplementedError(),
          frame: (camera, time) async => Uint8List(0),
          cacheDirectory: () async => Directory.systemTemp,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Extrait'));
      await tester.tap(find.text('Extrait'));
      await tester.pumpAndSettle();
      expect(find.text('Extrait · Entrée'), findsOneWidget);
      expect(find.text('11:58:45'), findsOneWidget);
      expect(find.text('11:59:15'), findsOneWidget);
    });

    testWidgets('plays a passage opened from the Alerts tab', (tester) async {
      await pumpScreen(
        tester,
        openAt: MotionPassage(
          camera: 'cam_b',
          start: passageAt,
          end: passageAt.add(const Duration(seconds: 10)),
          peak: 80,
        ),
      );
      await tester.pumpAndSettle();
      final (camera, start, _) = player.opened.single;
      expect(camera, 'cam_b');
      expect(start, passageAt);
      expect(player.playing, isTrue);
      expect(find.text('Lecture · Cour'), findsOneWidget);
    });

    testWidgets('images instead of the video are said, video can be retried', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(find.text('Images'), findsNothing);
      player
        ..imagePlayback = true
        ..videoError = 'Decoder init failed'
        ..notifyListeners();
      await tester.pump();
      await tester.tap(find.text('Images'));
      await tester.pumpAndSettle();
      expect(find.text('Lecture en images'), findsOneWidget);
      expect(find.text('Détail\u00a0: Decoder init failed'), findsOneWidget);
      await tester.tap(find.text('Réessayer la vidéo'));
      await tester.pumpAndSettle();
      expect(player.videoRetries, 1);
      expect(find.text('Images'), findsNothing);
    });

    testWidgets('opens the first camera just behind now', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Lecture · Entrée'), findsOneWidget);
      expect(find.text('Toutes les caméras'), findsNothing); // painted
      expect(find.byKey(const ValueKey('player')), findsOneWidget);
      final (camera, start, end) = player.opened.single;
      expect(camera, 'cam_a');
      expect(start, _now.subtract(TimelineScreenDefaults.startBehindNow));
      expect(end, _now);
      expect(server.calls, isNotEmpty);
      expect(find.text('6\u00a0h'), findsOneWidget);
      expect(find.text('Tout'), findsOneWidget);
    });

    testWidgets('the bands span the screen and can be dragged', (
      tester,
    ) async {
      await pumpScreen(tester);
      final bands = find.byType(TimelineBands);
      final paint = find.descendant(
        of: bands,
        matching: find.byType(CustomPaint),
      );
      // 360 logical pixels wide, less the 16 px margins.
      expect(tester.getSize(paint).width, 360 - 32);
      expect(tester.getSize(paint).height, TimelineBands.height);

      final before = player.opened.length;
      await tester.drag(bands, const Offset(120, 0));
      await tester.pump(TimelineScreenDefaults.settle);
      await tester.pump();
      expect(player.opened.length + player.seeks.length, greaterThan(before));
    });

    testWidgets('previous passage switches to its camera and plays', (
      tester,
    ) async {
      final preferences = Preferences.inMemory();
      await pumpScreen(tester, preferences: preferences);
      // Inside the range opened: a seek, not a new opening.
      await tester.tap(find.byTooltip('Avancer de 10\u00a0s'));
      await tester.pump();
      expect(player.seeks, [
        _now.subtract(const Duration(seconds: 50)),
      ]);
      expect(player.opened, hasLength(1));

      // By default only the camera played, which has no passage.
      await tester.tap(find.text('Passage préc.'));
      await tester.pumpAndSettle();
      expect(player.opened, hasLength(1));
      expect(
        find.text('Aucun passage de mouvement dans les 24\u00a0h'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Toutes'));
      await tester.pump();
      expect(preferences.read('fm_timeline_seek_all'), completion('true'));
      await tester.tap(find.text('Passage préc.'));
      await tester.pumpAndSettle();
      final (camera, start, _) = player.opened.last;
      expect(camera, 'cam_b');
      expect(start, passageAt);
      expect(player.playing, isTrue);
      expect(find.text('Lecture · Cour'), findsOneWidget);
    });

    testWidgets('the passage mode is kept', (tester) async {
      await pumpScreen(
        tester,
        preferences: Preferences.inMemory({'fm_timeline_seek_all': 'true'}),
      );
      await tester.pumpAndSettle();
      final chip = tester.widget<FilterChip>(
        find.widgetWithText(FilterChip, 'Toutes'),
      );
      expect(chip.selected, isTrue);
      await tester.tap(find.text('Passage préc.'));
      await tester.pumpAndSettle();
      expect(player.opened.last.$1, 'cam_b');
    });

    testWidgets('playback speed is chosen and kept', (tester) async {
      final preferences = Preferences.inMemory({'fm_timeline_speed': '2.0'});
      await pumpScreen(tester, preferences: preferences);
      await tester.pumpAndSettle();
      expect(player.speed, 2);
      expect(find.text('×2'), findsOneWidget);

      await tester.tap(find.byTooltip('Vitesse de lecture'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('×0,5').last);
      await tester.pumpAndSettle();
      expect(player.speed, 0.5);
      expect(find.text('×0,5'), findsOneWidget);
      expect(preferences.read('fm_timeline_speed'), completion('0.5'));
    });

    testWidgets('no detection chip without reviews', (tester) async {
      await pumpScreen(tester);
      expect(find.byIcon(Icons.person_search_outlined), findsNothing);
    });

    testWidgets('previous and next on detections, mode kept', (tester) async {
      final preferences = Preferences.inMemory();
      final item = ReviewItem(
        id: 'r1',
        camera: 'cam_b',
        start: _now.subtract(const Duration(minutes: 30)),
        end: _now.subtract(const Duration(minutes: 29)),
        severity: ReviewSeverity.detection,
        reviewed: false,
      );
      var failing = false;
      final reviews = ReviewSeeker(
        ({
          required after,
          required before,
          severity,
          cameras,
          limit,
        }) async {
          if (failing) throw const FrigateNetworkException('down');
          return [item];
        },
        cameras: ['cam_a', 'cam_b'],
        clock: () => _now,
      );
      await pumpScreen(tester, preferences: preferences, reviews: reviews);
      await tester.pumpAndSettle();

      expect(find.text('Passage préc.'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.person_search_outlined));
      await tester.pump();
      expect(
        preferences.read('fm_timeline_seek_target'),
        completion('reviews'),
      );
      expect(find.text('Détection préc.'), findsOneWidget);

      // Only the camera played by default: none.
      await tester.tap(find.text('Détection préc.'));
      await tester.pumpAndSettle();
      expect(
        find.text('Aucune alerte ni détection dans les 24\u00a0h'),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Toutes'));
      await tester.pump();
      await tester.tap(find.text('Détection préc.'));
      await tester.pumpAndSettle();
      final (camera, start, _) = player.opened.last;
      expect(camera, 'cam_b');
      expect(start, item.start.subtract(ReviewSeekDefaults.preRoll));

      failing = true;
      ScaffoldMessenger.of(
        tester.element(find.byType(TimelineScreen)),
      ).clearSnackBars();
      await tester.tap(find.text('Détection suiv.'));
      await tester.pumpAndSettle();
      expect(find.text('Les alertes n\'ont pas pu être lues.'), findsOneWidget);
    });

    testWidgets('the detection mode is kept', (tester) async {
      await pumpScreen(
        tester,
        preferences: Preferences.inMemory({
          'fm_timeline_seek_target': 'reviews',
        }),
        reviews: ReviewSeeker(
          ({required after, required before, severity, cameras, limit}) async =>
              const [],
          cameras: ['cam_a'],
          clock: () => _now,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Détection suiv.'), findsOneWidget);
    });

    testWidgets('no passage shows a message', (tester) async {
      await pumpScreen(tester);
      await tester.tap(find.text('Passage suiv.'));
      await tester.pumpAndSettle();
      expect(
        find.text('Aucun passage de mouvement dans les 24\u00a0h'),
        findsOneWidget,
      );
    });

    testWidgets('play, pause and camera menu', (tester) async {
      await pumpScreen(tester);
      await tester.tap(find.byTooltip('Lecture'));
      await tester.pump();
      expect(player.playing, isTrue);
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(player.playing, isFalse);

      await tester.tap(find.text('Lecture · Entrée'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cour').last);
      await tester.pumpAndSettle();
      expect(player.opened.last.$1, 'cam_b');

      await tester.tap(find.text('1\u00a0h'));
      await tester.pump();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1\u00a0h'))
            .selected,
        isTrue,
      );
    });

    testWidgets('opens live; dragging back plays, Direct returns', (
      tester,
    ) async {
      final asked = <String>[];
      final live = LiveSource(
        fetch: (camera, {height}) async {
          asked.add(camera);
          return Uint8List(0);
        },
      );
      await pumpScreen(tester, live: live);
      expect(find.text('DIRECT'), findsOneWidget);
      expect(player.opened, isEmpty);
      expect(asked, contains('cam_a'));

      // Another camera stays live.
      await tester.tap(find.text('Lecture · Entrée'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cour').last);
      await tester.pump();
      expect(find.text('DIRECT'), findsOneWidget);
      expect(player.opened, isEmpty);
      expect(asked, contains('cam_b'));

      await tester.drag(find.byType(TimelineBands), const Offset(120, 0));
      await tester.pump(TimelineScreenDefaults.settle);
      await tester.pump();
      expect(find.text('DIRECT'), findsNothing);
      final (camera, start, _) = player.opened.single;
      expect(camera, 'cam_b');
      expect(
        start.isBefore(_now.subtract(TimelineScreenDefaults.liveMargin)),
        isTrue,
      );
      expect(player.playing, isTrue);

      await tester.tap(find.byTooltip('Revenir au direct'));
      await tester.pump();
      expect(find.text('DIRECT'), findsOneWidget);
      expect(player.playing, isFalse);

      // Pausing the live shows the newest recorded second.
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(find.text('DIRECT'), findsNothing);
      expect(
        player.opened.last.$2,
        _now.subtract(TimelineScreenDefaults.liveMargin),
      );
      expect(player.playing, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no calendar without a history to read', (tester) async {
      await pumpScreen(tester);
      expect(find.byTooltip('Calendrier'), findsNothing);
    });

    testWidgets('calendar jumps to a chosen day and to the oldest', (
      tester,
    ) async {
      final oldest = DateTime(2026, 1, 8, 6, 14);
      history = RecordingHistory(
        days: {
          DateTime(2026, 1, 8): DayRecording.partial,
          DateTime(2026, 1, 9): DayRecording.full,
          DateTime(2026, 1, 10): DayRecording.full,
        },
        oldest: oldest,
      );
      await pumpScreen(tester);
      await tester.tap(find.byTooltip('Calendrier'));
      await tester.pumpAndSettle();
      expect(find.text('Janvier 2026'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.chevron_left_rounded).last,
            )
            .onPressed,
        isNull,
      );
      // A day without recording cannot be chosen.
      await tester.tap(find.text('5'));
      await tester.tap(find.text('9'));
      await tester.pump();
      await tester.tap(find.text('Aller'));
      await tester.pumpAndSettle();
      expect(player.opened.last.$2, DateTime(2026, 1, 9, 11, 59));

      await tester.tap(find.byTooltip('Calendrier'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Plus ancien enregistrement'), findsOneWidget);
      await tester.tap(find.text('Le plus ancien'));
      await tester.pumpAndSettle();
      expect(player.opened.last.$2, oldest);
    });

    testWidgets('releases the player when closed', (tester) async {
      await pumpScreen(tester);
      await tester.pumpWidget(_app(const SizedBox()));
      expect(player.disposed, isTrue);
    });
  });
}
