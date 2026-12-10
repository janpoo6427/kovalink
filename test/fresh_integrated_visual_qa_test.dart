import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/fresh_road/fresh_live_adapter.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart'
    show SceneLayers;
import 'telemetry_freshness_test.dart' as live;
import 'cluster_lane_change_test.dart' as cluster;
import 'lane_guidance_strip_test.dart' as nav;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['FRESH_INTEGRATED_QA_OUT'];
  if (output == null) return;
  for (final size in [const Size(800, 600), const Size(800, 1200)]) {
    testWidgets('integrated capture $size', (t) async {
      for (final family in ['Ahem', 'Roboto', 'NotoQA']) {
        final loader = FontLoader(family)
          ..addFont(
            Future.value(
              ByteData.sublistView(
                File(
                  '/usr/share/fonts/google-noto-cjk/NotoSansCJKkr-Regular.otf',
                ).readAsBytesSync(),
              ),
            ),
          );
        await loader.load();
      }
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        );
      await icons.load();
      await t.binding.setSurfaceSize(size);
      addTearDown(() => t.binding.setSurfaceSize(null));
      final pair = await t.runAsync(live.connect);
      final (g, ws) = pair!;
      final key = GlobalKey();
      final root = Directory(output)..createSync(recursive: true);
      final records = <Map<String, dynamic>>[];
      Map<String, dynamic> packet(
        int ms, {
        bool tbt = true,
        bool lanes = true,
        bool clusterOn = true,
        List<Map<String, dynamic>>? objects,
      }) => {
        ...nav.frames['picture'] as Map<String, dynamic>,
        ...cluster.frame(
          ms: ms,
          cluster: clusterOn
              ? {...cluster.state(left: true), 'rightAvailable': true}
              : null,
        ),
        'gear': 'drive',
        'navigation': {'source': 'carrotV2'},
        'tbt': tbt
            ? {
                'maneuver': 'turnRight',
                'distanceMeters': 400,
                'roadName': '다음 교차로',
              }
            : null,
        'laneGuidance': lanes
            ? (nav.frames['picture'] as Map<String, dynamic>)['laneGuidance']
            : [],
        'objects':
            objects ??
            [
              {
                'id': 7,
                'kind': 'vehicle',
                'distanceMeters': 18,
                'leftMeters': 0,
                'relativeSpeedMps': 0,
                'isLead': true,
              },
              {
                'id': 8,
                'kind': 'vehicle',
                'distanceMeters': -2,
                'leftMeters': 3.5,
                'relativeSpeedMps': 0,
              },
              {
                'id': 9,
                'kind': 'vehicle',
                'distanceMeters': 28,
                'leftMeters': -3.5,
                'relativeSpeedMps': -35,
                'lane': 'right',
              },
            ],
      };
      Future<void> send(Map<String, dynamic> p) async {
        await t.runAsync(() => live.send(g, ws, p));
        await t.pump();
      }

      Future<void> capture(String name) async {
        await t.pump();
        final b =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final im = (await t.runAsync(() => b.toImage(pixelRatio: 1)))!;
        final data = await t.runAsync(
          () => im.toByteData(format: ui.ImageByteFormat.png),
        );
        final filename =
            '${size.width.toInt()}x${size.height.toInt()}-$name.png';
        File(
          '${root.path}/$filename',
        ).writeAsBytesSync(data!.buffer.asUint8List());
        im.dispose();
        final fresh = find
            .byKey(const ValueKey('fresh-road-development-surface'))
            .evaluate()
            .isNotEmpty;
        records.add({
          'file': filename,
          'freshSelected': fresh,
          'telemetryFresh': g.scene.telemetryFresh,
          'telemetryStale': g.telemetryStale,
          'rawCount': g.scene.objects.length,
          'displayCount': g.scene.renderedObjects.length,
          'heldCount': g.scene.renderedObjects
              .where((o) => o.displayHoldUntilNanos != null)
              .length,
          'headingCount': g.scene.displayObjectHeadings.length,
          'lead': g.scene.leadObject?.distanceMeters,
          'egoBounds': FreshLiveAdapter.egoBounds(size).toString(),
          'tbt': g.scene.tbt != null,
          'cluster': g.scene.clusterLaneChange != null,
        });
        File(
          '${root.path}/${size.width.toInt()}x${size.height.toInt()}-manifest.json',
        ).writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(records),
        );
      }

      await send(packet(1000));
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'NotoQA'),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: MediaQuery(
                data: MediaQueryData(size: size, disableAnimations: true),
                child: RoadViewScreen(
                  controller: g,
                  enableFreshRoadDevelopment: Platform.environment['FRESH_QA_OFF'] != '1',
                  layers: const SceneLayers(scenery: false),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await capture('01-nav-lead-bsm-cluster');
      await send(packet(1050, tbt: false));
      await capture('02-lane-only');
      await send(packet(1100));
      await capture('03-nav-restored');
      await send(
        packet(1150, tbt: false, lanes: false, clusterOn: false, objects: []),
      );
      await capture('04-warning-clear-first');
      for (final ms in [1350, 1550, 1750, 1950, 2150, 2350]) {
        await send(
          packet(ms, tbt: false, lanes: false, clusterOn: false, objects: []),
        );
      }
      await capture('05-warning-clear-settled');
      Map<String, dynamic> rear(double x) => {
        'id': -1,
        'kind': 'vehicle',
        'lane': 'left',
        'distanceMeters': x,
        'leftMeters': 3.5,
        'relativeSpeedMps': 0,
        'approximate': true,
      };
      await send(
        packet(
          2400,
          tbt: false,
          lanes: false,
          clusterOn: false,
          objects: [rear(-12)],
        ),
      );
      await send(
        packet(
          2450,
          tbt: false,
          lanes: false,
          clusterOn: false,
          objects: [rear(-11)],
        ),
      );
      await capture('06-rear-observed');
      await send(
        packet(2500, tbt: false, lanes: false, clusterOn: false, objects: []),
      );
      await capture('07-held');
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 230)),
      );
      await t.pump();
      await capture('08-held-expired');
      await send(packet(2700));
      await capture('09-before-timeout');
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await t.pump();
      await capture('10-after-timeout');
      await t.pumpWidget(const SizedBox());
    });
  }
}
