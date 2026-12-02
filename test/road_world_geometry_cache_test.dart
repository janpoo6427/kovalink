import "package:flutter_test/flutter_test.dart";
import "package:kovalink/src/features/road_view/scene3d/road_world_painter.dart";
import "package:kovalink/src/features/road_view/scene3d/scene_theme.dart";
import "package:kovalink/src/gpu_scene/road_world_glb.dart";
import "package:kovalink/src/gpu_scene/scene_look.dart";
import "package:kovalink/src/models/road_scene.dart";

RoadScene scene({
  double odo = 0,
  double curve = 0,
  double fade = 1,
  double lead = 25,
  int time = 0,
  bool brake = false,
  RoadType road = RoadType.city,
  LaneLineStyle style = LaneLineStyle.dashed,
  LaneLineColor color = LaneLineColor.white,
}) {
  List<ScenePoint> line(double y) => [
    ScenePoint(forwardMeters: 0, leftMeters: y),
    ScenePoint(forwardMeters: 100, leftMeters: y + curve),
  ];
  return RoadScene(
    monotonicTimeNanos: time,
    speedMps: 10,
    setSpeedMps: 10,
    steeringAngleDegrees: 0,
    engaged: true,
    plannedPath: line(0),
    leftLane: const [],
    rightLane: const [],
    roadType: road,
    odometerMeters: odo,
    brakeActive: brake,
    laneLines: [
      for (final y in [1.8, -1.8])
        LaneLine(points: line(y), fade: fade, style: style, color: color),
    ],
    roadEdges: [line(5), line(-5)],
    objects: [
      TrackedObject(
        distanceMeters: lead,
        leftMeters: 0,
        relativeSpeedMps: 0,
        kind: TrackedObjectKind.vehicle,
        isLead: true,
      ),
    ],
  );
}

void main() {
  final look = SceneLook.resolve(SceneTheme.clear, RoadType.city);
  const worldLayers = SceneLayers(path: false);
  RoadWorldGeometryKey key(RoadScene s) =>
      RoadWorldGeometryKey.capture(s, look, layers: worldLayers);
  test(
    "equal-value fresh frames reuse; clock/brake/lead do not rebuild world",
    () {
      expect(key(scene()), key(scene(time: 40000000, brake: true, lead: 20)));
      expect(key(scene()).hashCode, key(scene()).hashCode);
    },
  );
  test("every moving odometer/curve/lane/edge/material input invalidates", () {
    for (final s in [
      scene(odo: .00001),
      scene(curve: .001),
      scene(fade: .8),
      scene(style: LaneLineStyle.solid),
      scene(color: LaneLineColor.yellow),
      scene(road: RoadType.highway),
    ]) {
      expect(key(s), isNot(key(scene())));
      expect(
        RoadWorldGlb.build(s, look, layers: worldLayers).glb,
        isNot(RoadWorldGlb.build(scene(), look, layers: worldLayers).glb),
      );
    }
    expect(
      RoadWorldGeometryKey.capture(
        scene(),
        look,
        layers: const SceneLayers(lanes: false, path: false),
      ),
      isNot(key(scene())),
    );
    expect(
      RoadWorldGeometryKey.capture(
        scene(),
        look,
        layers: const SceneLayers(scenery: false, path: false),
      ),
      isNot(key(scene())),
    );
    expect(
      RoadWorldGeometryKey.capture(
        scene(),
        SceneLook.resolve(SceneTheme.rain, RoadType.city),
        layers: worldLayers,
      ),
      isNot(key(scene())),
    );
  });
  test(
    "ribbon excludes odometer but includes lead, geometry, style and transition",
    () {
      RoadWorldGeometryKey ribbon(
        RoadScene s, {
        PathStyle path = const PathStyle(),
        double studio = 0,
      }) => RoadWorldGeometryKey.capture(
        s,
        look,
        ribbonOnly: true,
        path: path,
        showroom: studio,
      );
      final base = ribbon(scene());
      expect(ribbon(scene(odo: 40)), base);
      expect(ribbon(scene(lead: 18)), isNot(base));
      expect(ribbon(scene(curve: 1)), isNot(base));
      for (final style in [
        const PathStyle(leadTone: .2),
        const PathStyle(sweep: .5),
        const PathStyle(intensity: .7),
        const PathStyle(engaged: false),
      ]) {
        expect(ribbon(scene(), path: style), isNot(base));
      }
      expect(ribbon(scene(), studio: .5), isNot(base));
    },
  );
  test(
    "showroom ignores road motion but transitions and dimensions invalidate",
    () {
      final base = RoadWorldGeometryKey.capture(scene(), look, showroom: 1);
      expect(
        RoadWorldGeometryKey.capture(
          scene(odo: 1, curve: 2),
          look,
          showroom: 1,
        ),
        base,
      );
      expect(
        RoadWorldGeometryKey.capture(scene(), look, showroom: .99),
        isNot(base),
      );
      expect(
        RoadWorldGeometryKey.capture(scene(), look, showroom: 1, egoLength: 5),
        isNot(base),
      );
    },
  );
  test(
    "cache snapshots caller lists rather than retaining mutable geometry",
    () {
      final points = [
        const ScenePoint(forwardMeters: 0, leftMeters: 0),
        const ScenePoint(forwardMeters: 50, leftMeters: 0),
      ];
      final s = scene().withGeometry(
        plannedPath: points,
        laneLines: const [],
        roadEdges: const [],
      );
      final before = key(s);
      points[1] = const ScenePoint(forwardMeters: 50, leftMeters: 3);
      expect(key(s), isNot(before));
    },
  );
}
