import 'package:flutter/material.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/services/gateway_controller.dart';

class VehicleSignalsView extends StatelessWidget {
  const VehicleSignalsView({super.key, required this.controller});
  final GatewayController controller;
  static String bit(bool? v, String on, String off) => switch (v) {
    true => on,
    false => off,
    null => '미수신',
  };
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (_, _) {
      final scene = controller.hasLiveCommaScene ? controller.scene : null;
      final sig = scene?.signals;
      final bsd = scene?.autoLaneChange;
      final steering = sig?.steering;
      final rows = <String, String>{
        '차속': scene == null
            ? '미수신'
            : '${scene.speedKph.toStringAsFixed(0)} km/h',
        '조향각': steering == null ? '미수신' : '${steering.toStringAsFixed(1)}°',
        '기어': switch (scene?.gear) {
          VehicleGear.drive => 'D',
          VehicleGear.park => 'P',
          VehicleGear.reverse => 'R',
          VehicleGear.neutral => 'N',
          _ => '미수신',
        },
        '왼쪽 깜빡이': bit(sig?.left, '켜짐', '꺼짐'),
        '오른쪽 깜빡이': bit(sig?.right, '켜짐', '꺼짐'),
        '브레이크 페달': bit(sig?.brake, '밟음', '뗌'),
        '문 열림': bit(sig?.door, '열림', '닫힘'),
        '왼쪽 사각지대': bit(
          bsd?.blindSpotFresh == true ? bsd?.blindSpotLeft : null,
          '감지',
          '감지 없음',
        ),
        '오른쪽 사각지대': bit(
          bsd?.blindSpotFresh == true ? bsd?.blindSpotRight : null,
          '감지',
          '감지 없음',
        ),
      };
      return ListView(
        children: [
          for (final row in rows.entries)
            ListTile(title: Text(row.key), trailing: Text(row.value)),
        ],
      );
    },
  );
}
