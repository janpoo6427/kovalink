import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/screen_awake.dart';
import 'package:kovalink/src/models/road_scene.dart';
import 'package:kovalink/src/models/road_travel.dart';
import 'package:kovalink/src/settings/app_settings.dart';

void main() {
  test('road phase follows speed and skips stale time', () {
    final travel = RoadTravel();
    expect(travel.update(1000000000, 10), 0);
    expect(travel.update(1100000000, 10), closeTo(1, 0.001));
    expect(travel.update(1200000000, 20), closeTo(3, 0.001));
    expect(travel.update(1300000000, 0), 3);
    expect(travel.update(5000000000, 20), 3);
    expect(travel.update(5100000000, 10, reverse: true), 2);
    travel.reset();
    expect(travel.update(1000000000, 20), 0);
  });

  test('crossing heading rotates around the observed center', () {
    for (final sign in [-1, 1]) {
      final object = TrackedObject.fromJson({
        'distanceMeters': 10,
        'leftMeters': 4,
        'lane': 'right',
        'motionHeadingRadians': sign * math.pi / 2,
        'motionSpeedMps': 7,
      });
      final heading = object.crossingHeading!;
      final rear = object.crossingRear(heading, 4);
      expect(rear.x, closeTo(12, 0.001));
      expect(rear.y, closeTo(4 - sign * 2, 0.001));
    }
  });

  test('settings display flag defaults off and persists', () {
    expect(AppSettings.fromJson({}).keepSettingsScreenOn, isFalse);
    final value = const AppSettings().copyWith(keepSettingsScreenOn: true);
    expect(AppSettings.fromJson(value.toJson()).keepSettingsScreenOn, isTrue);
  });

  testWidgets('only the visible foreground route keeps the display on', (
    tester,
  ) async {
    final calls = <bool>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ScreenAwake.channel, (
      MethodCall call,
    ) async {
      calls.add(call.arguments as bool);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ScreenAwake.channel, null),
    );
    final awake = ScreenAwake()..setForeground(true);
    Route<void> route(String name) => MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (_) => const SizedBox(),
    );
    awake.didChangeTop(route('/'), null);
    awake.didChangeTop(route('/settings/app'), null);
    awake.setKeepSettingsOn(true);
    awake.setForeground(false);
    awake.setForeground(true);
    awake.didChangeTop(route('/connect'), null);
    await tester.pump();
    expect(calls, [true, false, true, false, true, false]);
  });
}
