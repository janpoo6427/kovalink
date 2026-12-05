// Explicit synthetic/developer demo captures; never live vehicle evidence.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_theme.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import '../../test/cluster_lane_change_test.dart' as fixture;
import '../gpu/headless_gpu.dart';
import 'shot_support.dart';

Future<void> labeled(ui.Image image, String name) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImage(image, Offset.zero, Paint());
  final text = TextPainter(
    text: TextSpan(
      text: 'SYNTHETIC / DEMO • $name • SYSTEM STATUS, NOT SAFETY',
      style: const TextStyle(
        fontFamily: 'Roboto',
        fontSize: 13,
        color: Colors.white,
        backgroundColor: Colors.black,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 880);
  text.paint(canvas, const Offset(12, 12));
  final out = await recorder.endRecording().toImage(900, 600);
  final bytes = await out.toByteData(format: ui.ImageByteFormat.png);
  File('$shotDirectory/$name.png')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
  out.dispose();
}

Future<ui.Image> decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  return image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'CPU and persistent GPU state-only left right neutral demo day night',
    () async {
      await loadReviewFonts();
      final gpu = await HeadlessGpu.create(900, 600);
      final renderer = GpuRoadRenderer(gpu.viewer);
      addTearDown(() async {
        await renderer.dispose();
        await gpu.dispose();
      });
      final cases = <String, RoadScene>{
        'neutral-before': fixture.scene(),
        'left': fixture.scene(cluster: fixture.state(left: true)),
        'right': fixture.scene(cluster: fixture.state(right: true)),
        'both-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'left-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': true,
            'rightAvailable': false,
          },
        ),
        'right-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': false,
            'rightAvailable': true,
          },
        ),
        'neither-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': false,
            'rightAvailable': false,
          },
        ),
        'left-progress-priority': fixture.scene(
          cluster: {
            ...fixture.state(left: true),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'progress-cleared-both-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'malformed-target': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftTargetLane': 'true',
            'rightAvailable': true,
          },
        ),
        'malformed-arrow': fixture.scene(
          cluster: {...fixture.state(), 'leftArrow': 1, 'rightAvailable': true},
        ),
        'malformed-available': fixture.scene(
          cluster: {
            ...fixture.state(),
            'leftAvailable': 'true',
            'rightAvailable': true,
          },
        ),
        'contradictory-targets': fixture.scene(
          cluster: {
            ...fixture.state(left: true, right: true),
            'leftAvailable': true,
            'rightAvailable': true,
          },
        ),
        'neutral-after': fixture.scene(),
        'demo-starting': DemoDriveScenario().sceneAt(
          const Duration(seconds: 54),
        ),
        'demo-finished': DemoDriveScenario().sceneAt(
          const Duration(seconds: 56),
        ),
      };
      for (final theme in [SceneTheme.clear, SceneTheme.night]) {
        Uint8List? neutralGpu;
        for (final entry in cases.entries) {
          final s = entry.value;
          final director = SceneDirector().update(s, const Size(900, 600));
          final recorder = ui.PictureRecorder();
          RoadWorldPainter(
            scene: s,
            theme: theme,
            director: director,
          ).paint(Canvas(recorder), const Size(900, 600));
          final cpu = await recorder.endRecording().toImage(900, 600);
          await labeled(cpu, 'cpu-${theme.name}-${entry.key}');
          cpu.dispose();
          await renderer.update(
            GpuFrameInput(
              scene: s,
              director: director,
              width: 900,
              height: 600,
              theme: theme,
            ),
          );
          final rgba = await gpu.capture(
            warmup: entry.key == 'neutral-after' ? 32 : 8,
          );
          if (entry.key == 'neutral-before') {
            neutralGpu = Uint8List.fromList(rgba);
          }
          if (entry.key == 'neutral-after') {
            // Same renderer/cache and geometry: no old green survives removal.
            var greenResidual = 0;
            for (var i = 0; i < rgba.length; i += 4) {
              if (rgba[i + 1] > neutralGpu![i + 1] + 25 &&
                  rgba[i + 1] > rgba[i] + 20 &&
                  rgba[i + 1] > rgba[i + 2] + 10) {
                greenResidual++;
              }
            }
            File(
              '$shotDirectory/residual-${theme.name}.txt',
            ).writeAsStringSync('$greenResidual pixels');
            File(
              '$shotDirectory/gpu-${theme.name}-neutral-after-raw.png',
            ).writeAsBytesSync(
              img.encodePng(
                img.Image.fromBytes(
                  width: 900,
                  height: 600,
                  bytes: rgba.buffer,
                  numChannels: 4,
                  order: img.ChannelOrder.rgba,
                ),
              ),
            );
            expect(
              greenResidual,
              lessThan(40),
              reason: 'persistent GPU retained green floor',
            );
          }
          final png = img.encodePng(
            img.Image.fromBytes(
              width: 900,
              height: 600,
              bytes: rgba.buffer,
              numChannels: 4,
              order: img.ChannelOrder.rgba,
            ),
          );
          final image = await decode(png);
          await labeled(image, 'gpu-${theme.name}-${entry.key}');
          image.dispose();
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
