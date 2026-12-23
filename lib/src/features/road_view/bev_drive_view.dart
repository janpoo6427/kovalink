import 'package:flutter/foundation.dart';
import 'package:kovalink/src/services/bev_feed.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// The native bird's-eye view (services/bev_feed.dart) as the drive scene.
/// It draws its own speed, navigation and warnings, so it replaces the road
/// view and its HUD together. Hybrid composition: the renderer is an OpenGL
/// surface view, which a texture-based platform view cannot show.
class BevDriveView extends StatelessWidget {
  const BevDriveView({super.key});

  static const viewType = 'kovalink/bev-view';

  @override
  Widget build(BuildContext context) => Semantics(
    label: '버드아이뷰',
    child: PlatformViewLink(
      viewType: viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
        },
      ),
      onCreatePlatformView: (params) =>
          PlatformViewsService.initExpensiveAndroidView(
              id: params.id,
              viewType: viewType,
              layoutDirection: TextDirection.ltr,
              onFocus: () => params.onFocusChanged(true),
            )
            ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
            ..create(),
    ),
  );
}

/// Native availability is explicit; missing channels never select a painter.
class NativeBevScene extends StatelessWidget {
  const NativeBevScene({super.key, this.feed});
  final BevFeed? feed;
  @override
  Widget build(BuildContext context) {
    final available =
        feed?.available == true &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    final live = feed?.phase == BevPhase.live;
    return ColoredBox(
      key: const ValueKey('native-bev'),
      color: const Color(0xffe7edf1),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Don't mount a renderer containing another device's prior world.
          // Stale/unbound removes the native surface, not a Flutter substitute.
          if (available && live)
            BevDriveView(key: ValueKey('native-bev-platform-${feed?.peer}')),
          if (!available || !live)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  feed?.message ?? '네이티브 BEV 사용 불가 · Android 8(API 26) 이상 필요',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
