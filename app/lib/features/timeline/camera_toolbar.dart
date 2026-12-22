import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// Row of tools under the video, like DS cam: what can be done with the
/// picture on screen, live or recorded. Every tool gets the same width.
class CameraToolbar extends StatelessWidget {
  final List<Widget> children;

  const CameraToolbar({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Row(children: [for (final c in children) Expanded(child: c)]);
  }
}

/// A tool of the [CameraToolbar]: an icon and a short name.
class ToolbarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? tooltip;
  final bool active;
  final bool busy;
  final VoidCallback? onPressed;

  const ToolbarButton({
    super.key,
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
    return Tooltip(
      message: tooltip ?? label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onPressed : null,
        child: ToolbarFace(
          icon: icon,
          label: label,
          active: active,
          enabled: enabled,
          busy: busy,
        ),
      ),
    );
  }
}

/// A tool of the [CameraToolbar] that opens a choice.
class ToolbarMenu<T> extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final bool active;
  final T? initialValue;
  final List<(T, String)> items;
  final ValueChanged<T> onSelected;

  const ToolbarMenu({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.initialValue,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: initialValue,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final (value, text) in items)
          PopupMenuItem(value: value, child: Text(text)),
      ],
      child: ToolbarFace(icon: icon, label: label, active: active),
    );
  }
}

/// Icon over its name, coloured by the tool's state.
class ToolbarFace extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
  final bool busy;

  const ToolbarFace({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
    this.enabled = true,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = active
        ? AppColors.accent
        : enabled
        ? null
        : AppColors.textDim;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          if (busy)
            const SizedBox.square(
              dimension: 24,
              child: Padding(
                padding: EdgeInsets.all(3),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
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
    );
  }
}
