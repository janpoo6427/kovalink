import 'package:flutter/material.dart';
import 'package:kovalink/src/features/road_view/fresh_road_frame.dart';
import 'package:kovalink/src/services/fresh_six_demo.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_presentation_catalog.dart';

void main() => runApp(
  const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: FreshRoadPreview(),
  ),
);

/// Standalone design preview; not wired to live vehicle controls.
class FreshRoadPreview extends StatefulWidget {
  const FreshRoadPreview({super.key});
  @override
  State<FreshRoadPreview> createState() => _FreshRoadPreviewState();
}

class _FreshRoadPreviewState extends State<FreshRoadPreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 30),
  )..repeat();
  bool night = false;
  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: night ? const Color(0xff111921) : const Color(0xfff3f2ed),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Row(
              children: [
                Text(
                  'ROAD / NEW STUDY',
                  style: TextStyle(
                    color: night ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 2,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => night = !night),
                  child: Text(night ? 'DAY' : 'NIGHT'),
                ),
              ],
            ),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: clock,
              builder: (context, _) => FreshRoadFrame(
                scene: freshSixDemo(seconds: clock.value * 30),
                syntheticStyles: {
                  for (final e in FreshPresentationStyle.values.indexed)
                    e.$1: e.$2,
                },
                night: night,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'SYNTHETIC PREVIEW • NOT LIVE VEHICLE DATA',
              style: TextStyle(
                color: night ? Colors.white54 : Colors.black54,
                fontSize: 11,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
