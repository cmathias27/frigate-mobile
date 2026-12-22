import 'package:flutter/material.dart';

import 'feed_tile.dart';
import 'live_controller.dart';
import 'live_video.dart';

export 'live_controller.dart' show LiveSource, LivePaneDefaults;

/// What a [LiveController] shows: images at once, the video over them from
/// its first frame; in video only, a waiting sign and a retry button.
class LivePane extends StatelessWidget {
  final LiveController controller;
  final BoxFit fit;

  const LivePane({
    super.key,
    required this.controller,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final feed = controller.feed;
        final video = controller.video;
        if (feed == null) return const ColoredBox(color: Colors.black);
        return ListenableBuilder(
          listenable: feed,
          builder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              // The video renders underneath from the start, the images
              // cover it until its first frame.
              if (video != null && video.status != LiveVideoStatus.failed)
                video.buildView(fit),
              if (!controller.playing)
                ColoredBox(
                  color: Colors.black,
                  child: controller.videoOnly
                      ? VideoWaiting(
                          failed: controller.videoFailed,
                          onRetry: controller.retryVideo,
                        )
                      : FeedImage(feed: feed, fit: fit),
                ),
            ],
          ),
        );
      },
    );
  }
}
