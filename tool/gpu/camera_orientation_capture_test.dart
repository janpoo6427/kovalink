// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_director.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/gpu_scene/gpu_road_renderer.dart';
import 'package:kovalink/src/models/road_scene.dart';
import '../../test/nav_cards_test.dart' as fixture;
import 'headless_gpu.dart';
import 'package:vector_math/vector_math_64.dart' show Vector4;

void main() {
  test(
    'native Filament and software same deterministic camera scene',
    () async {
      final out = Platform.environment['KOVA_SHOT_DIR']!;
      Directory(out).createSync(recursive: true);
      final scene = RoadScene.fromJson({
        ...fixture.frame(navigation: fixture.v2, tbt: fixture.turn),
        'objects': <Object>[],
        'engaged': true,
        'setSpeedMps': 16.67,
        'speedLimitKph': 120,
        'gear': 'drive',
      });
      expect(HeadlessGpu.available, isTrue);
      final gpu = await HeadlessGpu.create(412, 811);
      final renderer = GpuRoadRenderer(gpu.viewer);
      for (final size in const [
        Size(412, 811),
        Size(915, 308),
        Size(320, 536),
        Size(640, 288),
      ]) {
        final w = size.width.toInt(), h = size.height.toInt();
        final frame = SceneDirector().update(scene, size);
        final c = frame.camera as PerspectiveCamera;
        Rect? bounds;
        final rec = PictureRecorder();
        RoadWorldPainter(
          scene: scene,
          director: frame,
          onVehicleDrawn: (o, p, s) {
            if (o == null) bounds = s.bounds;
          },
        ).paint(Canvas(rec), size);
        final pic = rec.endRecording();
        final image = await pic.toImage(w, h);
        final data = await image.toByteData(format: ImageByteFormat.png);
        File('$out/cpu-$w-$h.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
        pic.dispose();
        print(
          'CAMERA $size eye=${c.eye.x},${c.eye.y},${c.eye.z} pitch=${c.pitchRadians} focal=${c.focalPixels} center=${c.center} fov=${c.verticalFov(size.height)} ego=$bounds',
        );
        await gpu.resize(w, h);
        final stats = await renderer.update(
          GpuFrameInput(scene: scene, director: frame, width: w, height: h),
        );
        final native = await gpu.viewer.getActiveCamera();
        final matrix =
            (await native.getProjectionMatrix()) *
            (await native.getViewMatrix());
        for (final point in const [
          V3(-4.5, 0, 0),
          V3(0, 0, 1.48),
          V3(12, 3.6, 0),
          V3(40, -3.6, 1),
        ]) {
          final clip = matrix.transform(
            Vector4(-point.y, point.z, -point.x, 1),
          );
          final actual = Offset(
            (clip.x / clip.w + 1) * w / 2,
            (1 - clip.y / clip.w) * h / 2,
          );
          final expected = c.project(point)!.offset;
          expect(
            (actual - expected).distance,
            lessThan(0.02),
            reason: 'native matrix vs CPU $point $size',
          );
        }
        print('NATIVE_MATRIX_PARITY $size error<0.02px');
        final bytes = await gpu.capture(warmup: 3);
        expect(bytes.any((b) => b > 0), isTrue);
        final im = img.Image.fromBytes(
          width: w,
          height: h,
          bytes: bytes.buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        File('$out/gpu-$w-$h.png').writeAsBytesSync(img.encodePng(im));
        print(
          'NATIVE_FILAMENT $size triangles=${stats.worldTriangles} vehicles=${stats.vehicles} bytes=${bytes.length}',
        );
      }
      await renderer.dispose();
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
