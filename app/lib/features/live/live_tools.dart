import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import 'live_controller.dart';
import 'photo.dart';

/// A short message at the bottom, replacing the one shown.
void showLiveMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..removeCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Saves the live picture on screen (the video frame at the stream's
/// resolution, otherwise Frigate's latest image) and offers to share it.
Future<void> takeLivePhoto(
  BuildContext context,
  LiveController live,
  PhotoActions photos,
) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final camera = live.camera.name;
  try {
    final jpeg = await live.capture();
    final name = photoName(camera, DateTime.now());
    await photos.save(jpeg, name);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l.livePhotoSaved(DevicePhotoActions.album)),
        action: SnackBarAction(
          label: l.livePhotoShare,
          onPressed: () => photos.share(jpeg, name),
        ),
      ),
    );
  } catch (e) {
    debugPrint('Photo $camera: $e');
    messenger.showSnackBar(SnackBar(content: Text(l.livePhotoFailed)));
  }
}

/// Menu of the camera's live streams, the main one named.
class LiveQualityButton extends StatelessWidget {
  final LiveController controller;
  final Color? color;

  const LiveQualityButton({super.key, required this.controller, this.color});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final streams = controller.camera.liveStreams;
    return PopupMenuButton<int>(
      tooltip: l.liveQuality,
      icon: Icon(Icons.hd_outlined, color: color),
      initialValue: controller.stream,
      onSelected: controller.selectStream,
      itemBuilder: (context) => [
        for (var i = 0; i < streams.length; i++)
          PopupMenuItem(
            value: i,
            child: Text(i == 0 ? l.liveStreamMain(i + 1) : l.liveStream(i + 1)),
          ),
      ],
    );
  }
}
