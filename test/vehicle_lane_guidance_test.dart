import 'dart:ui' as ui;
import 'support/active_road_surface.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_road_painter.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/hud/vehicle_lane_guidance.dart';
import 'package:kovalink/src/features/road_view/hud/drive_hud.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/models/ego_vehicle_profile.dart';
import 'package:kovalink/src/models/vehicle_model_manifest.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'lane_guidance_strip_test.dart' as fixture;

void main() {
  for (final size in [
    const Size(320, 530),
    const Size(412, 811),
    const Size(915, 308),
    const Size(640, 288),
  ]) {
    for (final dims in [
      VehicleDimensions.reference,
      const VehicleDimensions(
        length: 5.5,
        width: 2.1,
        height: 2.0,
        wheelbase: 3.2,
      ),
      const VehicleDimensions(
        length: 3.5,
        width: 1.5,
        height: 1.3,
        wheelbase: 2.2,
      ),
    ]) {
      test('projection envelope $size ${dims.length}', () {
        final vehicle = EgoVehicleProfile(
          displayName: 'fixture',
          dimensions: dims,
          appearance: const VehicleAppearance(),
        );
        final camera = SceneCamera.forViewpoint(
          SceneViewpoint.chase,
          size,
          vehicle,
        );
        final frame = DirectorFrame(camera: camera);
        final bounds = VehicleLaneGuidance.projectEgo(frame, size, vehicle)!;
        final recorder = ui.PictureRecorder();
        Rect? painted;
        RoadWorldPainter(
          scene: fixture.scene('picture'),
          vehicle: vehicle,
          viewpoint: SceneViewpoint.chase,
          theme: SceneTheme.clear,
          layers: const SceneLayers(),
          director: frame,
          onVehicleDrawn: (object, pose, stats) {
            if (object == null) painted = stats.bounds;
          },
        ).paint(Canvas(recorder), size);
        recorder.endRecording().dispose();
        expect(painted, isNotNull);
        expect(bounds.inflate(1).contains(painted!.topLeft), isTrue);
        expect(bounds.inflate(1).contains(painted!.bottomRight), isTrue);
        for (final roll in [-.08, 0.0, .08]) {
          final envelope = VehicleLaneGuidance.projectEgo(
            DirectorFrame(camera: camera, rollRadians: roll),
            size,
            vehicle,
          )!;
          final layout = HudLayout(
            size,
            compact: true,
            showNumbers: true,
            bottomControlsReserved: true,
            navigationSize: Size.zero,
          );
          final rect = VehicleLaneGuidance.placement(envelope, layout, 4, 1.75);
          if (rect != null) {
            expect(rect.top, greaterThan(envelope.bottom));
            expect(rect.bottom, lessThanOrEqualTo(size.height));
            expect(rect.overlaps(envelope), isFalse);
          }
        }
      });
    }
  }
  test('space and density guards never clip or make tiny unlimited cells', () {
    final layout = HudLayout(
      const Size(320, 530),
      compact: true,
      showNumbers: true,
      bottomControlsReserved: true,
      navigationSize: Size.zero,
    );
    expect(
      VehicleLaneGuidance.placement(
        const Rect.fromLTWH(130, 480, 60, 45),
        layout,
        4,
        2,
      ),
      isNull,
    );
    expect(
      VehicleLaneGuidance.placement(
        const Rect.fromLTWH(130, 330, 60, 45),
        layout,
        16,
        2,
      ),
      isNull,
    );
    expect(VehicleLaneGuidance.placement(Rect.zero, layout, 4, 1), isNull);
  });
  testWidgets(
    'Canvas HUD uses actual road camera; camera/overlay/showroom hide badge',
    (t) async {
      t.view.physicalSize = const Size(412, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final controller = GatewayController()..mode = GatewayMode.demo;
      RoadScene data(String gear) => RoadScene.fromJson({
        ...fixture.frames['picture'] as Map<String, dynamic>,
        'gear': gear,
      });
      controller.scene = data('drive');
      addTearDown(controller.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(412, 915),
              disableAnimations: true,
            ),
            child: RoadViewScreen(
              enableLegacyRoadForTesting: true,
              controller: controller,
              bottomControlsReserved: true,
              gpuSurfaceBuilder: (_, request) =>
                  const SizedBox(key: ValueKey('fake-gpu')),
            ),
          ),
        ),
      );
      void expectCanvasGuidance() {
        expect(find.byKey(const ValueKey('fake-gpu')), findsNothing);
        final surface = activeRoadSurface(t);
        expect(surface.painter, isA<FreshRoadPainter>());
        final painter = surface.painter as FreshRoadPainter;
        expect(surface.director.showroom, 0);
        expect(surface.scene, same(controller.scene));
        final hud = t.widget<DriveHud>(find.byType(DriveHud));
        expect(
          hud.projectedEgo,
          FreshLiveAdapter.egoBounds(
            const Size(412, 915),
            viewport: painter.viewport,
          ),
        );
        final projected = <Offset>[
          for (final x in [-4.6, 0.0])
            for (final y in [-.925, .925])
              for (final z in [0.0, 1.45])
                surface.camera.project(V3(x, y, z))!.offset,
        ];
        for (final point in projected) {
          expect(hud.projectedEgo!.inflate(.001).contains(point), isTrue);
        }
      }

      expectCanvasGuidance();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      await t.tap(find.byTooltip('카메라 화면으로 바꾸기'));
      await t.pump();
      expect(find.byKey(const ValueKey('vehicle-lane-guidance')), findsNothing);
      await t.tap(find.byTooltip('카메라에 도로 겹쳐 보기'));
      await t.pump();
      expect(find.byKey(const ValueKey('vehicle-lane-guidance')), findsNothing);
      await t.tap(find.byTooltip('3D 화면으로 바꾸기'));
      await t.pump();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      expectCanvasGuidance();
      controller.scene = data('park');
      controller.notifyListeners();
      await t.pump();
      expect(find.byKey(const ValueKey('vehicle-lane-guidance')), findsNothing);
      expect(find.byKey(const ValueKey('fake-gpu')), findsOneWidget);
      controller.scene = data('drive');
      controller.notifyListeners();
      await t.pump();
      expect(
        find.byKey(const ValueKey('vehicle-lane-guidance')),
        findsOneWidget,
      );
      expectCanvasGuidance();
      controller.scene = RoadScene.fromJson({
        ...fixture.frames['picture'] as Map<String, dynamic>,
        'gear': 'drive',
        'laneGuidance': [],
      });
      controller.notifyListeners();
      await t.pump();
      expect(find.byKey(const ValueKey('vehicle-lane-guidance')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}
