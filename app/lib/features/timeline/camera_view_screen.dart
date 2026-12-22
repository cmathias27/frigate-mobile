import 'package:flutter/material.dart';

/// One camera opened from the Direct tab, like DS cam: its timeline on the
/// live, with every live tool, over the grid; back returns to the grid.
class CameraViewScreen extends StatefulWidget {
  final String title;

  /// The timeline, told how to report its full screen.
  final Widget Function(ValueChanged<bool> onFullScreen) timeline;

  const CameraViewScreen({
    super.key,
    required this.title,
    required this.timeline,
  });

  @override
  State<CameraViewScreen> createState() => _CameraViewScreenState();
}

class _CameraViewScreenState extends State<CameraViewScreen> {
  bool _fullScreen = false;

  void _onFullScreen(bool value) {
    if (mounted && value != _fullScreen) setState(() => _fullScreen = value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _fullScreen ? null : AppBar(title: Text(widget.title)),
      body: widget.timeline(_onFullScreen),
    );
  }
}
