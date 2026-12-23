import 'package:flutter/foundation.dart';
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
