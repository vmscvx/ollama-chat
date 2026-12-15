import 'package:cupertino_ui/cupertino_ui.dart' as ios;
import 'package:material_ui/material_ui.dart';
import 'platform_widgets.dart';

class PlatformIconButton extends StatelessWidget {
  const PlatformIconButton({
    super.key,
    required this.icon,
    this.iosIcon,
    required this.tooltip,
    required this.onPressed,
    this.prominent = false,
    this.tonal = false,
    this.iosColor,
  });

  final Widget icon;
  final IconData? iosIcon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool prominent;
  final bool tonal;
  final Color? iosColor;

  @override
  Widget build(BuildContext context) {
    if (usesCupertino) {
      final content = Semantics(
        label: tooltip,
        child: iosIcon == null
            ? icon
            : Icon(iosIcon, size: 20, color: iosColor),
      );
      return ios.CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        child: SizedBox.square(dimension: 44, child: Center(child: content)),
      );
    }
    if (tonal) {
      return IconButton.filledTonal(
        icon: icon,
        tooltip: tooltip,
        onPressed: onPressed,
      );
    }
    return prominent
        ? IconButton.filled(icon: icon, tooltip: tooltip, onPressed: onPressed)
        : IconButton(icon: icon, tooltip: tooltip, onPressed: onPressed);
  }
}
