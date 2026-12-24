import 'package:kovalink/src/models/road_scene.dart';

/// Existing verified gateway data -> PR4 Frame coordinates (forward/right).
/// No CAN learning and no geometry inferred from an absent observation.
Map<String, Object?> nativeBevFrame(RoadScene s) {
  List<List<double>> points(List<ScenePoint> p) => [
    for (final q in p) [q.forwardMeters, -q.leftMeters],
  ];
  final sig = s.signals;
  final bsd = s.autoLaneChange;
  final freshBsd = bsd?.blindSpotFresh == true;
  return {
    't': s.monotonicTimeNanos / 1e9,
    'fid': s.modelFrameId,
    'gateway': true,
    'ego': {
      'spd': s.speedMps,
      if (s.setSpeedKnown) 'set': (s.setSpeedMps * 3.6).round(),
      'gear': switch (s.gear) {
        VehicleGear.park => 'P',
        VehicleGear.reverse => 'R',
        VehicleGear.neutral => 'N',
        VehicleGear.drive => 'D',
        _ => 'U',
      },
      if (s.engagementKnown) 'eng': s.engaged ? 1 : 0,
      // Gateway-only strict booleans; legacy PR integer flags remain separate.
      if (sig.latActive != null) 'lat': sig.latActive!,
      if (sig.longActive != null) 'lon': sig.longActive!,
      if (sig.aEgo != null && sig.aEgo!.isFinite) 'acc': sig.aEgo!,
      if (sig.gasPressed != null) 'gas': sig.gasPressed!,
      if (sig.steering != null) 'str': sig.steering!,
      if (sig.brake != null) 'brk': sig.brake! ? 1 : 0,
      if (sig.left != null) 'bl': sig.left! ? 1 : 0,
      if (sig.right != null) 'br': sig.right! ? 1 : 0,
      if (freshBsd && bsd?.blindSpotLeft != null)
        'bsdL': bsd!.blindSpotLeft! ? 1 : 0,
      if (freshBsd && bsd?.blindSpotRight != null)
        'bsdR': bsd!.blindSpotRight! ? 1 : 0,
    },
    if (s.plannedPathReported) 'path': points(s.plannedPath),
    'lanes': [
      for (var slot = 0; slot < 4; slot++)
        () {
          final lines = s.laneLines;
          LaneLine? line;
          for (var i = 0; i < lines.length; i++) {
            final index = lines[i].index ?? (lines.length == 2 ? i + 1 : i);
            if (index == slot) line = lines[i];
          }
          return {
            'c': line == null ? 0.0 : line.probability * line.fade,
            'p': line == null ? <List<double>>[] : points(line.points),
          };
        }(),
    ],
    'edges': [
      for (var i = 0; i < s.roadEdges.length; i++)
        {
          's': i < s.roadEdgeStds.length ? s.roadEdgeStds[i] : 0,
          'p': points(s.roadEdges[i]),
        },
    ],
    // Direct objects: do not run a second radar fusion or shift coordinates.
    'gatewayObjects': [
      if (s.objectsReported)
        for (final o in s.objects.where(
          (o) =>
              o.kind == TrackedObjectKind.vehicle ||
              o.kind == TrackedObjectKind.truck ||
              o.kind == TrackedObjectKind.cyclist,
        ))
          {
            'kind': switch (o.kind) {
              TrackedObjectKind.truck => 2,
              TrackedObjectKind.cyclist => 5,
              _ => 3,
            },
            'x': o.distanceMeters,
            'y': -o.leftMeters,
            'v': o.relativeSpeedMps,
            'id': o.id,
            'lead': o.isLead,
            'approximate': o.approximate,
          },
    ],
    'seen': [
      if (s.objectsReported)
        for (final o in s.objects)
          if (o.kind == TrackedObjectKind.pedestrian)
            {
              'i': o.id ?? s.objects.indexOf(o),
              'k': 'person',
              'x': o.distanceMeters,
              'y': -o.leftMeters,
              if (o.heightMeters != null) 'h': o.heightMeters,
              if (o.motionHeadingRadians != null)
                'hd': -o.motionHeadingRadians!,
              if (o.motionSpeedMps != null) 'v': o.motionSpeedMps,
            },
    ],
    'nav': {
      if (s.speedLimitKph != null) 'lim': s.speedLimitKph!.round(),
      if (s.roadName != null) 'road': s.roadName!,
      'hw': s.roadType == RoadType.highway ? 1 : 0,
      // Additive nullable contract, never pack elapsedS into PR secTime
      // (which means remaining seconds, not elapsed time).
      if (s.sectionAverage case final section?)
        'gatewaySection': {
          'limitKph': section.limitKph,
          'averageKph': section.averageKph,
          'targetAverageKph': section.targetAverageKph,
          'targetKph': section.targetKph,
          'remainingM': section.remainingMeters,
          'elapsedS': section.elapsedSeconds,
          'traveledM': section.traveledMeters,
          'averageSource': section.averageSource?.name,
          'state': section.state.name,
          'applied': section.applied,
        },
      if (s.trafficSignal case final signal?)
        'gatewaySignal': {
          'state': signal.state.name,
          'leftArrow': signal.leftArrow,
          'remainingS': signal.remainingSeconds,
          'distanceM': signal.distanceMeters,
        },
      'gatewayAlerts': [
        for (final alert in s.roadAlerts)
          if (alert.kind == RoadAlertKind.speedCamera ||
              alert.kind == RoadAlertKind.sectionCamera)
            {
              'kind': alert.kind.name,
              'distanceM': alert.distanceMeters,
              'limitKph': alert.speedLimitKph,
            },
      ],
    },
    if (bsd != null && bsd.phase != LaneChangePhase.unknown)
      'lc': [
        switch (bsd.phase) {
          LaneChangePhase.preLaneChange => 1,
          LaneChangePhase.laneChangeStarting => 2,
          LaneChangePhase.laneChangeFinishing => 3,
          _ => 0,
        },
        switch (bsd.direction) {
          LaneChangeSide.left => 1,
          LaneChangeSide.right => 2,
          _ => 0,
        },
      ],
    if (sig.door != null) 'gatewayDoor': sig.door! ? 1 : 0,
    'missing': [
      if (sig.steering == null) '조향각',
      if (sig.brake == null) '브레이크',
      if (sig.left == null || sig.right == null) '깜빡이',
      if (sig.door == null) '문',
      if (!freshBsd ||
          bsd?.blindSpotLeft == null ||
          bsd?.blindSpotRight == null)
        '사각지대',
      if (!s.engagementKnown) '제어상태',
      if (!s.setSpeedKnown) '설정속도',
    ].join(' · '),
  };
}
