import 'package:flutter/material.dart';
import 'package:kovalink/src/widgets/liquid_glass.dart';

/// Round glass button floating over the road view and the pages (drive
/// screen buttons, page back button).
class GlassNavButton extends StatelessWidget {
  const GlassNavButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.flat = false,
    super.key,
  });

  final bool flat;
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (flat) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: const Color(0xFFF4F6F8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFD5DFE6)),
          ),
          child: IconButton(
            onPressed: onPressed,
            icon: Icon(icon, color: const Color(0xFF14202B)),
            iconSize: 22,
          ),
        ),
      );
    }
    return Tooltip(
      message: tooltip,
      child: LiquidGlass(
        radius: 24,
        blur: 18,
        tint: const Color(0x8CFFFFFF),
        padding: EdgeInsets.zero,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, color: const Color(0xFF15191E)),
          iconSize: 21,
        ),
      ),
    );
  }
}
