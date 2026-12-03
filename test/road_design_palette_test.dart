import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_palette.dart";
import "package:kovalink/src/models/road_scene.dart";

void main() {
  test(
    "driving palette preserves semantic lane colors and night luminance",
    () {
      for (final theme in SceneTheme.values) {
        final base = ScenePalette.resolve(theme, RoadType.city);
        final drive = ScenePalette.driving(theme, RoadType.city);
        expect(drive.laneYellow, base.laneYellow);
        expect(drive.laneBlue, base.laneBlue);
        expect(drive.groundNear, drive.fog);
        expect(drive.asphaltSeam.a, 0);
        expect(
          drive.laneWhite.computeLuminance(),
          greaterThan(drive.asphaltNear.computeLuminance()),
        );
      }
      final day = ScenePalette.driving(SceneTheme.clear, RoadType.city);
      final night = ScenePalette.driving(SceneTheme.night, RoadType.city);
      expect(
        night.skyTop.computeLuminance(),
        lessThan(day.skyTop.computeLuminance()),
      );
      expect(
        night.asphaltNear.computeLuminance(),
        lessThan(day.asphaltNear.computeLuminance()),
      );
    },
  );
}
