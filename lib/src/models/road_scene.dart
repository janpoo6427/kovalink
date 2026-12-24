import 'dart:math' as math;
import 'package:kovalink/src/models/model_identity.dart';

class ScenePoint {
  const ScenePoint({
    required this.forwardMeters,
    required this.leftMeters,
    this.upMeters = 0,
  });

  final double forwardMeters;
  final double leftMeters;
  final double upMeters;

  factory ScenePoint.fromJson(Map<String, dynamic> json) => ScenePoint(
    forwardMeters: (json['x'] as num).toDouble(),
    leftMeters: (json['y'] as num).toDouble(),
    upMeters: (json['z'] as num? ?? 0).toDouble(),
  );
}

class CameraProjection {
  const CameraProjection({
    required this.matrix,
    required this.sourceWidth,
    required this.sourceHeight,
  }) : assert(matrix.length == 12);

  final List<double> matrix;
  final double sourceWidth;
  final double sourceHeight;

  factory CameraProjection.fromJson(Map<String, dynamic> json) {
    final matrix = (json['matrix3x4'] as List<dynamic>)
        .map((value) => (value as num).toDouble())
        .toList(growable: false);
    if (matrix.length != 12) {
      throw const FormatException(
        'cameraProjection.matrix3x4 must contain 12 values',
      );
    }
    return CameraProjection(
      matrix: matrix,
      sourceWidth: (json['sourceWidth'] as num).toDouble(),
      sourceHeight: (json['sourceHeight'] as num).toDouble(),
    );
  }
}

enum TrackedObjectKind {
  vehicle,
  pedestrian,
  unknown,
  truck,
  cyclist,
  trafficCone,
}

/// Lane of a radar vehicle as kovapilot reports it (gateway `lane`): the own
/// lane or the lane on either side.
enum TrackedObjectLane { ego, left, right }

/// Road context reported by the gateway (map/navigation derived). Drives
/// display choices only, such as roadside scenery.
enum RoadType { highway, city, unknown }

enum LaneLineColor { white, yellow, blue, unknown }

enum LaneLineStyle { solid, dashed, doubleSolid, unknown }

/// One painted lane line in the vehicle frame (`x` forward, `y` left, m).
class LaneLine {
  const LaneLine({
    required this.points,
    this.probability = 1,
    this.color = LaneLineColor.white,
    this.style = LaneLineStyle.solid,
    this.index,
    this.fade = 1,
  });

  final List<ScenePoint> points;

  /// Model confidence 0..1. The renderer fades low-confidence lines.
  final double probability;
  final LaneLineColor color;
  final LaneLineStyle style;

  /// Model lane slot (0 far left, 1 ego left, 2 ego right, 3 far right),
  /// when the gateway reports it.
  final int? index;

  /// Display fade 0..1 (lines ease in and out instead of popping).
  final double fade;

  LaneLine withGeometry(List<ScenePoint> points, {double? fade}) => LaneLine(
    points: points,
    probability: probability,
    color: color,
    style: style,
    index: index,
    fade: fade ?? this.fade,
  );

  factory LaneLine.fromJson(Map<String, dynamic> json, {bool mirror = false}) =>
      LaneLine(
        points: _pointList(json['points'], mirror: mirror),
        probability: _unit(json['probability']) ?? 1,
        index: switch (json['index']) {
          final int value when value >= 0 && value < 4 => value,
          _ => null,
        },
        color: _enumByName(
          LaneLineColor.values,
          json['color'] as String?,
          LaneLineColor.unknown,
        ),
        style: _enumByName(
          LaneLineStyle.values,
          json['style'] as String?,
          LaneLineStyle.unknown,
        ),
      );
}

double? _unit(Object? value) => switch (value) {
  final num n when n.isFinite => n.toDouble().clamp(0.0, 1.0),
  _ => null,
};

/// Display-only point list: malformed or non-finite points are dropped and
/// only strictly increasing forward distances are kept, so one bad sample
/// can neither throw away the frame nor fold a line back on itself.
/// [mirror] flips a right-positive source (schema 1 gateways sent the
/// model's `y` as is) into this app's left-positive frame.
List<ScenePoint> _pointList(Object? value, {bool mirror = false}) {
  if (value is! List) return const [];
  final out = <ScenePoint>[];
  for (final item in value) {
    if (item is! Map) continue;
    final x = item['x'], y = item['y'], z = item['z'];
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) continue;
    if (y.abs() > 1000 || x.abs() > 1000) continue;
    if (out.isNotEmpty && x <= out.last.forwardMeters) continue;
    final up = z is num && z.isFinite ? z.toDouble() : 0.0;
    out.add(
      ScenePoint(
        forwardMeters: x.toDouble(),
        leftMeters: mirror ? -y.toDouble() : y.toDouble(),
        upMeters: mirror ? -up : up,
      ),
    );
  }
  return List.unmodifiable(out);
}

enum VehicleGear { park, reverse, neutral, drive, unknown }

enum TbtManeuver {
  straight,
  turnLeft,
  turnRight,
  slightLeft,
  slightRight,
  uTurn,
  arrive,
  unknown,
}

class TbtInstruction {
  const TbtInstruction({
    required this.maneuver,
    required this.distanceMeters,
    this.roadName,
    this.nextManeuver,
    this.nextDistanceMeters,
    this.remainingDistanceMeters,
    this.remainingSeconds,
    this.mainText,
  });

  final TbtManeuver maneuver;

  /// Guidance text of the navigation app (e.g. a junction name), if any.
  final String? mainText;
  final double distanceMeters;
  final String? roadName;
  final TbtManeuver? nextManeuver;
  final double? nextDistanceMeters;
  final double? remainingDistanceMeters;
  final int? remainingSeconds;

  factory TbtInstruction.fromJson(Map<String, dynamic> json) => TbtInstruction(
    maneuver: _enumByName(
      TbtManeuver.values,
      json['maneuver'] as String?,
      TbtManeuver.unknown,
    ),
    distanceMeters: (json['distanceMeters'] as num).toDouble(),
    roadName: json['roadName'] as String?,
    nextManeuver: switch (json['nextManeuver']) {
      String value => _enumByName(
        TbtManeuver.values,
        value,
        TbtManeuver.unknown,
      ),
      _ => null,
    },
    nextDistanceMeters: (json['nextDistanceMeters'] as num?)?.toDouble(),
    remainingDistanceMeters: (json['remainingDistanceMeters'] as num?)
        ?.toDouble(),
    remainingSeconds: (json['remainingSeconds'] as num?)?.toInt(),
    mainText: json['mainText'] as String?,
  );
}

/// Which navigation app feeds kovapilot (gateway `navigation`).
enum NavigationSource { carrotV2, carrotLegacy, none }

class NavigationLink {
  const NavigationLink({
    required this.source,
    this.appVersion,
    this.lastReceivedAgeMs,
    this.guidanceActive = false,
    this.offRoute = false,
  });

  final NavigationSource source;
  final String? appVersion;
  final int? lastReceivedAgeMs;
  final bool guidanceActive;
  final bool offRoute;

  factory NavigationLink.fromJson(Map<String, dynamic> json) => NavigationLink(
    source: _enumByName(
      NavigationSource.values,
      json['source'] as String?,
      NavigationSource.none,
    ),
    appVersion: json['appVersion'] as String?,
    lastReceivedAgeMs: (json['lastReceivedAgeMs'] as num?)?.toInt(),
    guidanceActive: json['guidanceActive'] as bool? ?? false,
    offRoute: json['offRoute'] as bool? ?? false,
  );
}

enum AutoLaneChangeSetting { on, off, unknown }

/// kovapilot lane change mode (steering.lane_change_mode, gateway `mode`):
/// off = openpilot does not change lanes, nudge = on steering input,
/// auto = automatic.
enum AutoLaneChangeMode { off, nudge, auto, unknown }

/// modelV2 lane change state as the gateway names it.
enum LaneChangePhase {
  off,
  preLaneChange,
  laneChangeStarting,
  laneChangeFinishing,
  unknown,
}

/// kovapilot automatic lane change (modelV2.meta.kovaAutoLaneChange).
enum AutoLaneChangeAuto { none, pending, waiting, returning, edgeLane, unknown }

enum LaneChangeSide { left, right }

/// Automatic lane change state (gateway `autoLaneChange`, display only).
/// Values the build does not report stay unknown / null.
class AutoLaneChangeStatus {
  const AutoLaneChangeStatus({
    this.setting = AutoLaneChangeSetting.unknown,
    this.mode = AutoLaneChangeMode.unknown,
    this.phase = LaneChangePhase.unknown,
    this.direction,
    this.auto = AutoLaneChangeAuto.unknown,
    this.blindSpotLeft,
    this.blindSpotRight,
    this.blindSpotFresh,
  });

  final AutoLaneChangeSetting setting;

  /// Builds before the three modes send only `setting`: on was automatic,
  /// off the nudge.
  final AutoLaneChangeMode mode;
  final LaneChangePhase phase;

  /// Null without a lane change.
  final LaneChangeSide? direction;
  final AutoLaneChangeAuto auto;
  final bool? blindSpotLeft;
  final bool? blindSpotRight;
  final bool? blindSpotFresh;

  factory AutoLaneChangeStatus.fromJson(Map<String, dynamic> json) {
    final setting = _enumByName(
      AutoLaneChangeSetting.values,
      json['setting'] as String?,
      AutoLaneChangeSetting.unknown,
    );
    return AutoLaneChangeStatus(
      setting: setting,
      mode: json.containsKey('mode')
          ? _enumByName(
              AutoLaneChangeMode.values,
              json['mode'] as String?,
              AutoLaneChangeMode.unknown,
            )
          : switch (setting) {
              AutoLaneChangeSetting.on => AutoLaneChangeMode.auto,
              AutoLaneChangeSetting.off => AutoLaneChangeMode.nudge,
              AutoLaneChangeSetting.unknown => AutoLaneChangeMode.unknown,
            },
      phase: _enumByName(
        LaneChangePhase.values,
        json['laneChange'] as String?,
        LaneChangePhase.unknown,
      ),
      direction: switch (json['direction']) {
        String name =>
          LaneChangeSide.values.where((side) => side.name == name).firstOrNull,
        _ => null,
      },
      auto: _enumByName(
        AutoLaneChangeAuto.values,
        json['auto'] as String?,
        AutoLaneChangeAuto.unknown,
      ),
      blindSpotLeft: json['blindSpotLeft'] as bool?,
      blindSpotRight: json['blindSpotRight'] as bool?,
      blindSpotFresh: json['blindSpotFresh'] as bool?,
    );
  }
}

class TrackedObject {
  const TrackedObject({
    required this.distanceMeters,
    required this.leftMeters,
    required this.relativeSpeedMps,
    this.kind = TrackedObjectKind.vehicle,
    this.id,
    this.lengthMeters,
    this.widthMeters,
    this.heightMeters,
    this.isLead = false,
    this.brakeLights = false,
    this.lane,
    this.moving,
    this.approximate = false,
    this.blindSpot = false,
    this.motionHeadingRadians,
    this.motionSpeedMps,
    this.displayHoldUntilNanos,
    this.displayEstimated = false,
    this.displayAppearanceId,
    this.displaySedan = false,
  });

  /// Shared CPU/GPU body blink: 2Hz, never fully hidden. No text overlay.
  int displayPaint(int argb, int monotonicNanos) {
    if (!displayEstimated || (monotonicNanos ~/ 250000000).isOdd) return argb;
    int channel(int shift) => (((argb >> shift) & 255) * .38).round();
    return (argb & 0xFF000000) |
        (channel(16) << 16) |
        (channel(8) << 8) |
        channel(0);
  }

  /// Gap from the ego front bumper to the object's rear, meters.
  final double distanceMeters;
  final double leftMeters;
  final double relativeSpeedMps;
  final TrackedObjectKind kind;
  final int? id;
  final double? lengthMeters;
  final double? widthMeters;
  final double? heightMeters;

  /// True when the planner/radar marks this object as the lead.
  final bool isLead;
  final bool brakeLights;

  /// Lane from the kovapilot radar (`lane`); null when the source sends none.
  final TrackedObjectLane? lane;

  /// Moving over the ground (`moving`, kovapilot radar); null when unknown.
  final bool? moving;

  /// Placed from an approximate source (`approximate`, kovapilot stock rear
  /// cells: distance only, no speed); drawn as a plain sedan.
  final bool approximate;
  final bool blindSpot;

  /// A BSM occupancy has no measured position: paint a side region, not a car.
  /// Rear-cell distance observations and measured radar remain vehicle meshes.
  bool get displayAsSideZone => approximate && blindSpot && !isLead;

  /// Local presentation metadata, never parsed from telemetry.
  final int? displayHoldUntilNanos;
  final bool displayEstimated;
  final int? displayAppearanceId;
  final bool displaySedan;

  /// Presentation-only clone. Source identity, flags and velocities survive.
  TrackedObject atDisplayPosition(
    double x,
    double y, {
    int? holdUntilNanos,
    bool? estimated,
    int? appearanceId,
    bool? sedan,
  }) => TrackedObject(
    distanceMeters: x,
    leftMeters: y,
    relativeSpeedMps: relativeSpeedMps,
    kind: kind,
    id: id,
    lengthMeters: lengthMeters,
    widthMeters: widthMeters,
    heightMeters: heightMeters,
    isLead: isLead,
    brakeLights: brakeLights,
    lane: lane,
    moving: moving,
    approximate: approximate,
    blindSpot: blindSpot,
    motionHeadingRadians: motionHeadingRadians,
    motionSpeedMps: motionSpeedMps,
    displayHoldUntilNanos: holdUntilNanos,
    displayEstimated: estimated ?? displayEstimated,
    displayAppearanceId: appearanceId ?? displayAppearanceId,
    displaySedan: sedan ?? displaySedan,
  );

  /// Estimated ground motion for a radar track crossing the road.
  final double? motionHeadingRadians;
  final double? motionSpeedMps;

  double? get crossingHeading =>
      approximate || isLead ? null : motionHeadingRadians;

  /// Preserve the observed center when turning the mesh across the road.
  ({double x, double y}) crossingRear(double heading, double bodyLength) => (
    x: distanceMeters + bodyLength / 2 * (1 - math.cos(heading)),
    y: leftMeters - bodyLength / 2 * math.sin(heading),
  );

  /// Box size used for drawing. Reported sizes win; otherwise a typical
  /// size for the kind.
  double get length => lengthMeters ?? _defaultSize.$1;
  double get width => widthMeters ?? _defaultSize.$2;
  double get height => heightMeters ?? _defaultSize.$3;

  (double, double, double) get _defaultSize => switch (kind) {
    TrackedObjectKind.vehicle => (4.6, 1.85, 1.45),
    TrackedObjectKind.truck => (9.0, 2.5, 3.2),
    TrackedObjectKind.pedestrian => (0.5, 0.5, 1.7),
    TrackedObjectKind.cyclist => (1.8, 0.6, 1.7),
    TrackedObjectKind.trafficCone => (0.4, 0.4, 0.7),
    TrackedObjectKind.unknown => (1.0, 1.0, 1.0),
  };

  factory TrackedObject.fromJson(Map<String, dynamic> json) {
    final kindName = json['kind'] as String? ?? 'unknown';
    final heading = json['motionHeadingRadians'];
    return TrackedObject(
      distanceMeters: (json['distanceMeters'] as num).toDouble(),
      leftMeters: (json['leftMeters'] as num).toDouble(),
      relativeSpeedMps: (json['relativeSpeedMps'] as num? ?? 0).toDouble(),
      kind: TrackedObjectKind.values.firstWhere(
        (value) => value.name == kindName,
        orElse: () => TrackedObjectKind.unknown,
      ),
      id: (json['id'] as num?)?.toInt(),
      lengthMeters: _positive(json['lengthMeters']),
      widthMeters: _positive(json['widthMeters']),
      heightMeters: _positive(json['heightMeters']),
      isLead: json['isLead'] as bool? ?? false,
      brakeLights: json['brakeLights'] as bool? ?? false,
      lane: switch (json['lane']) {
        String name =>
          TrackedObjectLane.values
              .where((value) => value.name == name)
              .firstOrNull,
        _ => null,
      },
      moving: json['moving'] as bool?,
      approximate: json['approximate'] as bool? ?? false,
      blindSpot: json['blindSpot'] as bool? ?? false,
      motionHeadingRadians:
          heading is num && heading.isFinite && heading.abs() <= math.pi
          ? heading.toDouble()
          : null,
      motionSpeedMps: _positive(json['motionSpeedMps']),
    );
  }
}

double? _positive(Object? value) {
  final number = (value as num?)?.toDouble();
  return number != null && number.isFinite && number > 0 ? number : null;
}

/// Fresh producer-confirmed cluster display state; not a safety guarantee.
/// Arrows are retained as metadata; existing driver blinker UI is unchanged.
class ClusterLaneChange {
  const ClusterLaneChange({
    required this.leftArrow,
    required this.rightArrow,
    required this.leftTargetLane,
    required this.rightTargetLane,
    this.leftAvailable,
    this.rightAvailable,
  });

  final bool leftArrow;
  final bool rightArrow;
  final bool leftTargetLane;
  final bool rightTargetLane;
  final bool? leftAvailable;
  final bool? rightAvailable;

  static ClusterLaneChange? fromJson(Map<String, dynamic> json) {
    const keys = [
      'leftArrow',
      'rightArrow',
      'leftTargetLane',
      'rightTargetLane',
    ];
    final validProgress =
        keys.every((key) => json[key] is bool) &&
        !(json['leftTargetLane'] == true && json['rightTargetLane'] == true);
    bool? available(String key) => json[key] is bool ? json[key] as bool : null;
    final left = available('leftAvailable'),
        right = available('rightAvailable');
    // Only genuinely absent optional availability keys are backward compatible.
    // A malformed present value or contradictory progression invalidates the
    // whole observation, never allowing the other side to retain emphasis.
    if (!validProgress ||
        [
          'leftAvailable',
          'rightAvailable',
        ].any((key) => json.containsKey(key) && json[key] is! bool)) {
      return null;
    }
    return ClusterLaneChange(
      leftArrow: json['leftArrow'] == true,
      rightArrow: json['rightArrow'] == true,
      leftTargetLane: validProgress && json['leftTargetLane'] == true,
      rightTargetLane: validProgress && json['rightTargetLane'] == true,
      leftAvailable: left,
      rightAvailable: right,
    );
  }
}

/// kovapilot section (average speed) enforcement state, gateway
/// `sectionAverage.state`. Values this build does not know read as [unknown].
enum SectionAverageState { ok, cannotMeet, startUnknown, unknown }

/// Where the reported section average comes from (`averageSource`): the
/// car's own navigation average or comma's count from the section start.
enum SectionAverageSource { car, comma }

/// Section enforcement average (gateway `sectionAverage`, display only).
/// The gateway sends it only inside a section and drops the key outside.
/// Every number is real-speed based; null means unknown. The app never
/// sends anything back and never acts on [targetKph].
class SectionAverage {
  const SectionAverage({
    required this.limitKph,
    this.targetAverageKph,
    this.averageKph,
    this.averageSource,
    this.remainingMeters,
    this.elapsedSeconds,
    this.traveledMeters,
    this.targetKph,
    this.state = SectionAverageState.unknown,
    this.applied = false,
  });

  /// Section speed limit.
  final double limitKph;

  /// Average the car aims for (limit minus a small margin).
  final double? targetAverageKph;

  /// Current section average.
  final double? averageKph;
  final SectionAverageSource? averageSource;

  /// Distance left to the section end (navigation app).
  final double? remainingMeters;

  /// Time and distance since the section start, when comma saw the start.
  final double? elapsedSeconds;
  final double? traveledMeters;

  /// Speed that would meet [targetAverageKph] within kovapilot's bounds.
  final double? targetKph;
  final SectionAverageState state;

  /// The car uses [targetKph]. False (step 1: always) = shown only.
  final bool applied;

  /// Null without a usable `limitKph`. Any other malformed, non-finite or
  /// negative value reads as unknown (null) on its own; an unknown or
  /// malformed `state` reads as [SectionAverageState.unknown].
  static SectionAverage? fromJson(Map<String, dynamic> json) {
    double? number(String key, {bool positive = false}) {
      final value = json[key];
      if (value is! num || !value.isFinite) return null;
      final number = value.toDouble();
      return number < 0 || (positive && number == 0) ? null : number;
    }

    final limit = number('limitKph', positive: true);
    if (limit == null) return null;
    return SectionAverage(
      limitKph: limit,
      targetAverageKph: number('targetAverageKph', positive: true),
      averageKph: number('averageKph'),
      averageSource: switch (json['averageSource']) {
        'car' => SectionAverageSource.car,
        'comma' => SectionAverageSource.comma,
        _ => null,
      },
      remainingMeters: number('remainingM'),
      elapsedSeconds: number('elapsedS'),
      traveledMeters: number('traveledM'),
      targetKph: number('targetKph', positive: true),
      state: switch (json['state']) {
        'ok' => SectionAverageState.ok,
        'cannot_meet' => SectionAverageState.cannotMeet,
        'start_unknown' => SectionAverageState.startUnknown,
        _ => SectionAverageState.unknown,
      },
      applied: json['applied'] == true,
    );
  }
}

/// Values reported by the gateway; absence never means off.
class VehicleSignals {
  const VehicleSignals({
    this.left,
    this.right,
    this.brake,
    this.door,
    this.steering,
    this.latActive,
    this.longActive,
    this.aEgo,
    this.gasPressed,
  });
  final bool? left, right, brake, door;
  final double? steering;

  /// Independent control observations, never inferred from overall engaged.
  final bool? latActive, longActive;

  /// Wheel-speed acceleration estimate (m/s²), positive acceleration/negative
  /// deceleration. Availability/gear gating belongs to the server.
  final double? aEgo;

  /// Pedal pressed, not pedal travel (%); may be reported in any gear.
  final bool? gasPressed;
  factory VehicleSignals.fromJson(Map<String, dynamic> json) {
    bool? bit(String name) => switch (json[name]) {
      final bool v => v,
      _ => null,
    };
    final angle = json['steeringAngleDegrees'];
    final acceleration = json['aEgo'];
    return VehicleSignals(
      left: bit('leftBlinker'),
      right: bit('rightBlinker'),
      brake: bit('brakeActive'),
      door: bit('doorOpen'),
      steering: angle is num && angle.isFinite ? angle.toDouble() : null,
      latActive: bit('latActive'),
      longActive: bit('longActive'),
      aEgo: acceleration is num && acceleration.isFinite
          ? acceleration.toDouble()
          : null,
      gasPressed: bit('gasPressed'),
    );
  }
}

class RoadScene {
  const RoadScene({
    required this.monotonicTimeNanos,
    required this.speedMps,
    required this.setSpeedMps,
    required this.steeringAngleDegrees,
    required this.engaged,
    this.preparing = false,
    this.engagementKnown = true,
    this.setSpeedKnown = true,
    this.telemetryFresh = true,
    this.signals = const VehicleSignals(),
    this.plannedPathReported = true,
    this.navigationReported = true,
    this.objectsReported = true,
    required this.plannedPath,
    required this.leftLane,
    required this.rightLane,
    required this.objects,
    this.gear = VehicleGear.unknown,
    this.leftBlinker = false,
    this.rightBlinker = false,
    this.brakeActive = false,
    this.speedLimitKph,
    this.tbt,
    this.cameraProjection,
    List<LaneLine>? laneLines,
    this.roadEdges = const [],
    this.roadType = RoadType.unknown,
    this.odometerMeters = 0,
    this.roadName,
    this.trafficSignal,
    this.roadAlerts = const [],
    this.laneGuidance = const [],
    this.navigation,
    this.autoLaneChange,
    this.clusterLaneChange,
    this.sectionAverage,
    this.drivingModel,
    this.roadEdgeStds = const [],
    this.modelFrameId,
    this.displayObjectHeadings = const {},
    this.displayObjects,
    // Kept private so callers read [laneLines], which applies the fallback.
    // ignore: prefer_initializing_formals
  }) : _laneLines = laneLines;

  final int monotonicTimeNanos;

  /// Model uncertainty (m) of each [roadEdges] entry, when reported.
  final List<double> roadEdgeStds;

  /// modelV2 frame the geometry came from (null: not reported). The same
  /// id twice means the gateway sent the same model output again.
  final int? modelFrameId;

  /// Current road name from navigation (display only).
  final String? roadName;
  final TrafficSignal? trafficSignal;

  /// Upcoming enforcement/toll points, nearest first.
  final List<RoadAlert> roadAlerts;

  /// Lanes at the next maneuver, left to right.
  final List<LaneGuide> laneGuidance;

  /// The navigation app kovapilot receives (null: the gateway sent none,
  /// e.g. the demo). Turn-by-turn is drawn only from a connected app.
  final NavigationLink? navigation;
  final AutoLaneChangeStatus? autoLaneChange;
  final ClusterLaneChange? clusterLaneChange;

  /// Section enforcement average (null: not in a section, or an older
  /// gateway that does not send `sectionAverage`).
  final SectionAverage? sectionAverage;

  /// Display truth expires independently of cached/smoothed lane geometry.
  LaneChangeSide? get targetLaneSide {
    final state = clusterLaneChange;
    if (!telemetryFresh ||
        state == null ||
        state.leftTargetLane == state.rightTargetLane) {
      return null;
    }
    return state.leftTargetLane ? LaneChangeSide.left : LaneChangeSide.right;
  }

  /// Independent upstream eligibility; false does not identify a blocker.
  bool? laneChangeAvailable(LaneChangeSide side) => !telemetryFresh
      ? null
      : side == LaneChangeSide.left
      ? clusterLaneChange?.leftAvailable
      : clusterLaneChange?.rightAvailable;

  final DrivingModel? drivingModel;
  final double speedMps;
  final double setSpeedMps;
  final double steeringAngleDegrees;
  final bool engaged;

  /// Availability is separate from a confirmed false/empty observation.
  final bool engagementKnown;
  final bool setSpeedKnown;
  final bool telemetryFresh;
  final VehicleSignals signals;
  final bool plannedPathReported;
  final bool navigationReported;
  final bool objectsReported;

  /// Comma is getting ready after ignition and cannot engage yet (kovapilot
  /// selfdriveState.kovaPreparing; false from older kovapilot).
  final bool preparing;
  final List<ScenePoint> plannedPath;
  final List<ScenePoint> leftLane;
  final List<ScenePoint> rightLane;
  final List<TrackedObject> objects;

  /// Display-only orientation; raw tracked objects are never rewritten.
  final Map<TrackedObject, double> displayObjectHeadings;
  final List<TrackedObject>? displayObjects;
  List<TrackedObject> get renderedObjects => displayObjects ?? objects;
  TrackedObject? get renderedLeadObject {
    final lead = leadObject;
    if (lead == null || displayObjects == null) return lead;
    final index = objects.indexOf(lead);
    return index >= 0 && index < renderedObjects.length
        ? renderedObjects[index]
        : lead;
  }

  final VehicleGear gear;
  final bool leftBlinker;
  final bool rightBlinker;
  final bool brakeActive;
  final double? speedLimitKph;
  final TbtInstruction? tbt;
  final CameraProjection? cameraProjection;
  final List<LaneLine>? _laneLines;

  /// Road boundaries (curbs/barriers), outermost first-left then right.
  final List<List<ScenePoint>> roadEdges;
  final RoadType roadType;

  /// Distance driven, used only to scroll dashes and scenery smoothly.
  final double odometerMeters;

  /// Typed lane lines. Frames without `laneLines` fall back to the legacy
  /// `leftLane`/`rightLane` pair as solid white, full-confidence lines.
  List<LaneLine> get laneLines =>
      _laneLines ??
      [
        if (leftLane.length >= 2) LaneLine(points: leftLane),
        if (rightLane.length >= 2) LaneLine(points: rightLane),
      ];

  /// Lane lines exactly as received (null: the frame had no `laneLines`).
  List<LaneLine>? get reportedLaneLines => _laneLines;

  /// The same frame with display geometry replaced (smoothing output).
  RoadScene withGeometry({
    required List<ScenePoint> plannedPath,
    required List<LaneLine> laneLines,
    required List<List<ScenePoint>> roadEdges,
    Map<TrackedObject, double>? displayObjectHeadings,
    List<TrackedObject>? displayObjects,
  }) => RoadScene(
    monotonicTimeNanos: monotonicTimeNanos,
    speedMps: speedMps,
    setSpeedMps: setSpeedMps,
    steeringAngleDegrees: steeringAngleDegrees,
    engaged: engaged,
    engagementKnown: engagementKnown,
    setSpeedKnown: setSpeedKnown,
    telemetryFresh: telemetryFresh,
    signals: signals,
    plannedPathReported: plannedPathReported,
    navigationReported: navigationReported,
    objectsReported: objectsReported,
    preparing: preparing,
    plannedPath: plannedPath,
    leftLane: const [],
    rightLane: const [],
    objects: objects,
    gear: gear,
    leftBlinker: leftBlinker,
    rightBlinker: rightBlinker,
    brakeActive: brakeActive,
    speedLimitKph: speedLimitKph,
    tbt: tbt,
    cameraProjection: cameraProjection,
    laneLines: laneLines,
    roadEdges: roadEdges,
    roadType: roadType,
    odometerMeters: odometerMeters,
    roadName: roadName,
    trafficSignal: trafficSignal,
    roadAlerts: roadAlerts,
    laneGuidance: laneGuidance,
    navigation: navigation,
    autoLaneChange: autoLaneChange,
    clusterLaneChange: clusterLaneChange,
    sectionAverage: sectionAverage,
    drivingModel: drivingModel,
    modelFrameId: modelFrameId,
    roadEdgeStds: roadEdgeStds,
    displayObjectHeadings: displayObjectHeadings ?? this.displayObjectHeadings,
    displayObjects: displayObjects ?? this.displayObjects,
  );

  /// The lead object: explicitly marked by the gateway, else (objects
  /// without a lane) the nearest vehicle-like object within the ego corridor
  /// along the planned path.
  TrackedObject? get leadObject {
    for (final object in objects) {
      if (object.isLead) return object;
    }
    // kovapilot radar vehicles carry their lane and mark the lead the car
    // follows; do not pick another one of them as the lead.
    if (objects.any((object) => object.lane != null)) return null;
    TrackedObject? best;
    for (final object in objects) {
      if (object.distanceMeters <= 0) continue;
      if (object.kind != TrackedObjectKind.vehicle &&
          object.kind != TrackedObjectKind.truck) {
        continue;
      }
      final center = pathLeftAt(object.distanceMeters);
      if ((object.leftMeters - center).abs() > 1.5) continue;
      if (best == null || object.distanceMeters < best.distanceMeters) {
        best = object;
      }
    }
    return best;
  }

  /// Lateral offset of the planned path at [forward] meters (0 if absent).
  double pathLeftAt(double forward) =>
      plannedPath.length < 2 ? 0 : interpolateLeft(plannedPath, forward);

  /// Linear interpolation of `leftMeters` at [forward]; extrapolates with
  /// the first/last segment so the road extends behind and beyond samples.
  static double interpolateLeft(List<ScenePoint> points, double forward) {
    if (points.isEmpty) return 0;
    if (points.length == 1) return points.first.leftMeters;
    var index = 0;
    while (index < points.length - 2 &&
        points[index + 1].forwardMeters < forward) {
      index++;
    }
    final a = points[index];
    final b = points[index + 1];
    final span = b.forwardMeters - a.forwardMeters;
    if (span.abs() < 1e-9) return a.leftMeters;
    final t = (forward - a.forwardMeters) / span;
    return a.leftMeters + (b.leftMeters - a.leftMeters) * t;
  }

  double get speedKph => speedMps * 3.6;

  /// Standby frame shown when neither the demo nor a gateway is active:
  /// empty road, unknown gear, nothing invented.
  static const idle = RoadScene(
    monotonicTimeNanos: 0,
    speedMps: 0,
    setSpeedMps: 0,
    steeringAngleDegrees: 0,
    engaged: false,
    plannedPath: [],
    leftLane: [],
    rightLane: [],
    objects: [],
  );

  /// No old speed, gear, warning, object or assistance truth survives expiry.
  static const unavailable = RoadScene(
    monotonicTimeNanos: 0,
    speedMps: 0,
    setSpeedMps: 0,
    steeringAngleDegrees: 0,
    engaged: false,
    engagementKnown: false,
    telemetryFresh: false,
    plannedPathReported: false,
    navigationReported: false,
    objectsReported: false,
    plannedPath: [],
    leftLane: [],
    rightLane: [],
    objects: [],
  );
  double get setSpeedKph => setSpeedMps * 3.6;

  factory RoadScene.fromJson(
    Map<String, dynamic> json, {
    double? displayOdometerMeters,
  }) {
    final speed = (json['speedMps'] as num).toDouble();
    final timestamp = (json['monotonicTimeNanos'] as num).toDouble();
    if (!speed.isFinite || !timestamp.isFinite || timestamp < 0) {
      throw const FormatException('Invalid telemetry base values');
    }
    // Optional metadata must not discard current speed/assistance data.
    T? optional<T>(String key, T? Function(Map<String, dynamic>) parse) {
      final value = json[key];
      if (value is! Map<String, dynamic>) return null;
      try {
        return parse(value);
      } on Object {
        return null;
      }
    }

    // Schema 1 gateways sent the model's right-positive `y` unchanged;
    // schema 2 sends this app's left-positive frame.
    final mirror = json['schemaVersion'] == 1;
    List<ScenePoint> points(String key) =>
        _pointList(json[key], mirror: mirror);

    return RoadScene(
      monotonicTimeNanos: (json['monotonicTimeNanos'] as num).toInt(),
      speedMps: (json['speedMps'] as num).toDouble(),
      setSpeedMps: (json['setSpeedMps'] as num? ?? 0).toDouble(),
      steeringAngleDegrees: (json['steeringAngleDegrees'] as num? ?? 0)
          .toDouble(),
      engaged: json['engaged'] as bool? ?? false,
      engagementKnown: json['engaged'] is bool,
      setSpeedKnown:
          json['setSpeedMps'] is num && (json['setSpeedMps'] as num).isFinite,
      signals: VehicleSignals.fromJson(json),
      plannedPathReported: json.containsKey('plannedPath'),
      navigationReported: json.containsKey('navigation'),
      objectsReported: json.containsKey('objects'),
      preparing: json['preparing'] as bool? ?? false,
      gear: _enumByName(
        VehicleGear.values,
        json['gear'] as String?,
        VehicleGear.unknown,
      ),
      clusterLaneChange: optional(
        'clusterLaneChange',
        ClusterLaneChange.fromJson,
      ),
      leftBlinker: json['leftBlinker'] as bool? ?? false,
      rightBlinker: json['rightBlinker'] as bool? ?? false,
      brakeActive: json['brakeActive'] as bool? ?? false,
      speedLimitKph: (json['speedLimitKph'] as num?)?.toDouble(),
      tbt: optional('tbt', (value) {
        final tbt = TbtInstruction.fromJson(value);
        return tbt.distanceMeters.isFinite && tbt.distanceMeters >= 0
            ? tbt
            : null;
      }),
      plannedPath: points('plannedPath'),
      leftLane: points('leftLane'),
      rightLane: points('rightLane'),
      objects: (json['objects'] as List<dynamic>? ?? const [])
          .map((value) => TrackedObject.fromJson(value as Map<String, dynamic>))
          .toList(growable: false),
      cameraProjection: optional('cameraProjection', CameraProjection.fromJson),
      laneLines: switch (json['laneLines']) {
        List<dynamic> value =>
          value
              .whereType<Map<String, dynamic>>()
              .map((item) => LaneLine.fromJson(item, mirror: mirror))
              .toList(growable: false),
        _ => null,
      },
      roadEdges: (json['roadEdges'] as List<dynamic>? ?? const [])
          .map((edge) => _pointList(edge, mirror: mirror))
          .toList(growable: false),
      roadEdgeStds: [
        if (json['roadEdgeStds'] case final List<dynamic> stds)
          for (final value in stds)
            value is num && value.isFinite ? value.toDouble() : double.infinity,
      ],
      modelFrameId: (json['modelFrameId'] as num?)?.toInt(),
      roadType: _enumByName(
        RoadType.values,
        json['roadType'] as String?,
        RoadType.unknown,
      ),
      odometerMeters:
          displayOdometerMeters ??
          (json['odometerMeters'] as num? ?? 0).toDouble(),
      roadName: json['roadName'] as String?,
      trafficSignal: optional('trafficSignal', TrafficSignal.fromJson),
      roadAlerts: (json['roadAlerts'] as List<dynamic>? ?? const [])
          .map((item) => RoadAlert.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
      laneGuidance: (json['laneGuidance'] as List<dynamic>? ?? const [])
          .map((item) => LaneGuide.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
      navigation: optional('navigation', NavigationLink.fromJson),
      autoLaneChange: optional('autoLaneChange', AutoLaneChangeStatus.fromJson),
      sectionAverage: optional('sectionAverage', SectionAverage.fromJson),
      drivingModel: optional('drivingModel', DrivingModel.fromJson),
    );
  }

  factory RoadScene.demo(Duration elapsed) {
    final seconds = elapsed.inMilliseconds / 1000;
    final curve = math.sin(seconds * 0.32) * 0.012;
    List<ScenePoint> line(double offset) => List.generate(25, (index) {
      final forward = index * 5.0;
      final bend = curve * forward * forward / 18;
      return ScenePoint(forwardMeters: forward, leftMeters: offset + bend);
    }, growable: false);

    return RoadScene(
      monotonicTimeNanos: elapsed.inMicroseconds * 1000,
      speedMps: 25.2 + math.sin(seconds * 0.8) * 0.5,
      setSpeedMps: 27.8,
      steeringAngleDegrees: curve * 720,
      engaged: true,
      gear: VehicleGear.drive,
      leftBlinker: seconds % 18 > 12 && seconds % 18 < 16,
      rightBlinker: false,
      brakeActive: seconds % 14 > 10.5 && seconds % 14 < 12.5,
      speedLimitKph: 100,
      tbt: const TbtInstruction(
        maneuver: TbtManeuver.turnLeft,
        distanceMeters: 420,
        roadName: '서울대학로 교차로',
        nextManeuver: TbtManeuver.turnRight,
        nextDistanceMeters: 1250,
        remainingDistanceMeters: 31700,
        remainingSeconds: 3600,
      ),
      plannedPath: line(0),
      leftLane: line(1.85),
      rightLane: line(-1.85),
      objects: [
        TrackedObject(
          distanceMeters: 38 + math.sin(seconds * 0.45) * 3,
          leftMeters: 0.12,
          relativeSpeedMps: -0.8,
        ),
        const TrackedObject(
          distanceMeters: 72,
          leftMeters: -3.7,
          relativeSpeedMps: 1.5,
        ),
      ],
    );
  }
}

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  return values.firstWhere(
    (value) => value.name == name,
    orElse: () => fallback,
  );
}

enum TrafficSignalState { red, yellow, green, unknown }

/// Next traffic signal on the route (navigation-derived, display only).
class TrafficSignal {
  const TrafficSignal({
    required this.state,
    this.leftArrow = false,
    this.remainingSeconds,
    this.distanceMeters,
  });

  final TrafficSignalState state;

  /// Protected left-turn arrow lit.
  final bool leftArrow;
  final int? remainingSeconds;
  final double? distanceMeters;

  factory TrafficSignal.fromJson(Map<String, dynamic> json) => TrafficSignal(
    state: _enumByName(
      TrafficSignalState.values,
      json['state'] as String?,
      TrafficSignalState.unknown,
    ),
    leftArrow: json['leftArrow'] as bool? ?? false,
    remainingSeconds: (json['remainingSeconds'] as num?)?.toInt(),
    distanceMeters: (json['distanceMeters'] as num?)?.toDouble(),
  );
}

enum RoadAlertKind { speedCamera, sectionCamera, tollgate, schoolZone, unknown }

class RoadAlert {
  const RoadAlert({
    required this.kind,
    required this.distanceMeters,
    this.speedLimitKph,
  });

  final RoadAlertKind kind;
  final double distanceMeters;
  final double? speedLimitKph;

  factory RoadAlert.fromJson(Map<String, dynamic> json) => RoadAlert(
    kind: _enumByName(
      RoadAlertKind.values,
      json['kind'] as String?,
      RoadAlertKind.unknown,
    ),
    distanceMeters: (json['distanceMeters'] as num).toDouble(),
    speedLimitKph: (json['speedLimitKph'] as num?)?.toDouble(),
  );
}

enum LaneDirection { straight, left, right, uTurn }

class LaneGuide {
  const LaneGuide({required this.directions, this.recommended = false});

  final List<LaneDirection> directions;
  final bool recommended;

  factory LaneGuide.fromJson(Map<String, dynamic> json) => LaneGuide(
    directions: (json['directions'] as List<dynamic>? ?? const [])
        .whereType<String>()
        // Unknown directions are not straight-ahead instructions. Keep the
        // lane (and its recommendation) while omitting unsupported arrows.
        .where(
          (name) => LaneDirection.values.any((value) => value.name == name),
        )
        .map(
          (name) =>
              LaneDirection.values.firstWhere((value) => value.name == name),
        )
        .toList(growable: false),
    recommended: json['recommended'] as bool? ?? false,
  );
}
