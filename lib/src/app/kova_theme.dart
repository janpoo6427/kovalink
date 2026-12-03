import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';

/// The same graphite-on-paper surfaces and teal used by the driving HUD.
/// Status text uses deeper amber/red so warnings remain readable on paper.
abstract final class KovaTheme {
  static const paper = HudColors.glass;
  static const ink = HudColors.ink;
  static const muted = HudColors.muted;
  static const accent = HudColors.engaged;
  // Small teal text needs slightly more contrast than the HUD control fill.
  static const accentText = Color(0xFF077580);
  static const accentTint = HudColors.engagedTint;
  static const divider = HudColors.faint;
  static const warning = Color(0xFF8A5800);
  static const danger = Color(0xFFBA2433);
  static const pending = Color(0xFF315EA8);

  static ThemeData light() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.light,
        ).copyWith(
          primary: accent,
          onPrimary: Colors.white,
          primaryContainer: accentTint,
          onPrimaryContainer: ink,
          secondary: accent,
          onSecondary: Colors.white,
          secondaryContainer: accentTint,
          onSecondaryContainer: ink,
          surface: paper,
          onSurface: ink,
          onSurfaceVariant: muted,
          surfaceDim: const Color(0xFFE4E9ED),
          surfaceBright: Colors.white,
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFEDF1F4),
          surfaceContainer: paper,
          surfaceContainerHigh: const Color(0xFFE8EDF0),
          surfaceContainerHighest: const Color(0xFFE1E7EB),
          outline: muted,
          outlineVariant: divider,
          error: danger,
          onError: Colors.white,
          errorContainer: const Color(0xFFFBE4E7),
          onErrorContainer: const Color(0xFF7C1923),
          surfaceTint: Colors.transparent,
        );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      scaffoldBackgroundColor: paper,
      canvasColor: paper,
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      iconTheme: const IconThemeData(color: ink),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: paper,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: paper,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: divider),
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: paper,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: paper,
        modalBackgroundColor: paper,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: muted,
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: paper,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: accentTint,
        contentTextStyle: TextStyle(color: ink),
        actionTextColor: accentText,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: paper,
          border: Border.all(color: divider),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: ink, fontSize: 12),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: paper,
        surfaceTintColor: Colors.transparent,
        indicatorColor: accentTint,
        height: 72,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        hintStyle: const TextStyle(color: muted),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: divider),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: divider,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: ink,
        iconColor: muted,
        contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        minVerticalPadding: 12,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accentText,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentText,
          minimumSize: const Size(48, 48),
        ),
      ),
    );
  }
}
