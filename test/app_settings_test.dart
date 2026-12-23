import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kovalink/src/app/kovalink_app.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/road_view_screen.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/features/settings/settings_screen.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/services/gateway_controller.dart';
import 'package:kovalink/src/settings/app_settings.dart';
import 'package:kovalink/src/vehicle_pack/vehicle_model_library.dart';
import 'package:kovalink/src/vehicle_pack/zip_writer.dart';

/// Valid pack built from the bundled CC0 example GLB.
Uint8List _validPack({String id = 'my-import-car'}) => ZipWriter.build([
  ZipWriterEntry(
    'vehicle.json',
    utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'id': id,
        'displayName': '가져온 차',
        'author': 'Tester',
        'license': 'CC0-1.0',
        'asset': 'vehicle.glb',
        'coordinateSystem': 'RH_Y_UP_Z_FORWARD',
        'dimensionsMeters': {
          'length': 4.9,
          'width': 1.95,
          'height': 1.7,
          'wheelbase': 2.9,
        },
        'appearance': {'paintColor': '#C8102E'},
      }),
    ),
  ),
  ZipWriterEntry(
    'vehicle.glb',
    File('assets/vehicles/kovalink_basic/vehicle.glb').readAsBytesSync(),
  ),
  ZipWriterEntry('LICENSE.md', utf8.encode('CC0-1.0')),
]);

Uint8List _traversalPack() => ZipWriter.build([
  ZipWriterEntry('vehicle.json', utf8.encode('{}')),
  const ZipWriterEntry('../evil.sh', [0x23, 0x21]),
]);

/// Lets real file IO started from widgets finish (IO completes only in the
/// real event loop; continuations then run on the next pump).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
}

void main() {
  group('app settings model', () {
    test("favorites tolerate old/malformed data and retain unknown keys", () {
      expect(AppSettings.fromJson({}).favoriteSettingKeys, isEmpty);
      expect(
        AppSettings.fromJson({
          "favoriteSettingKeys": "bad",
        }).favoriteSettingKeys,
        isEmpty,
      );
      final parsed = AppSettings.fromJson({
        "favoriteSettingKeys": ["future.key", "a", "a", null, 4, "", "   "],
      });
      expect(parsed.favoriteSettingKeys, {"future.key", "a"});
      expect(
        () => parsed.favoriteSettingKeys.add("mutation"),
        throwsUnsupportedError,
      );
      expect(AppSettings.fromJson(parsed.toJson()), parsed);
      expect(
        parsed.copyWith(brightness: 0.7).favoriteSettingKeys,
        parsed.favoriteSettingKeys,
      );
      expect(parsed.toJson()["favoriteSettingKeys"], ["a", "future.key"]);
      expect(parsed.copyWith(favoriteSettingKeys: {"a", "future.key"}), parsed);
    });

    test("last tab is tolerant and preserves legacy settings", () {
      for (final invalid in [null, "unknown", 3, {}, []]) {
        expect(
          AppSettings.fromJson({"lastSettingsTab": invalid}).lastSettingsTab,
          SettingsTab.app,
        );
      }
      expect(AppSettings.fromJson({}).lastSettingsTab, SettingsTab.app);
      for (final tab in SettingsTab.values) {
        final old = AppSettings.fromJson({
          "nativeVehicleOverlay": true,
          "showScenery": false,
          "favoriteSettingKeys": ["future.key"],
          "viewpoint": "topDown",
        });
        final next = old.copyWith(lastSettingsTab: tab);
        final restored = AppSettings.fromJson(next.toJson());
        final expectedTab = tab == SettingsTab.session
            ? SettingsTab.kovapilot
            : tab;
        expect(restored.lastSettingsTab, expectedTab);
        expect(restored.nativeVehicleOverlay, isTrue);
        expect(restored.showScenery, isFalse);
        expect(restored.favoriteSettingKeys, {"future.key"});
        expect(restored.viewpoint, SceneViewpoint.topDown);
        expect(restored.copyWith(brightness: 0.7).lastSettingsTab, expectedTab);
      }
    });

    test('round-trips through JSON', () {
      const settings = AppSettings(
        speedUnit: SpeedUnit.mph,
        viewpoint: SceneViewpoint.driver,
        sceneTheme: SceneTheme.overcast,
        appTheme: AppThemeMode.light,
        brightness: 0.6,
        showLanes: false,
        showHud: false,
        demoMode: false,
        demoRoute: DemoRoute.highway,
        lastDeviceEndpoint: 'http://192.168.0.10:8082',
        vehicleModelId: 'my-car',
        nativeVehicleOverlay: true,
      );
      final restored = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(restored, settings);
      expect(restored.layers.lanes, isFalse);
      expect(restored.layers.objects, isTrue);
    });

    test('invalid stored fields fall back individually', () {
      final settings = AppSettings.fromJson({
        'speedUnit': 'furlongs',
        'viewpoint': 'topDown',
        'brightness': 7,
        'showPath': 'yes',
        'telemetryEndpoint': 'ws://example.com/v1/telemetry',
        'signalingEndpoint': 'https://fdroid.org/stream',
        'vehicleModelId': '../etc',
      });
      expect(settings.speedUnit, SpeedUnit.kph);
      expect(settings.viewpoint, SceneViewpoint.topDown);
      expect(settings.brightness, 1.0);
      expect(settings.showPath, isTrue);
      // No comma found yet: no address (there is no comma.local default).
      expect(settings.telemetryEndpoint, isNull);
      expect(settings.signalingEndpoint, isNull);
      expect(settings.vehicleModelId, isNull);
      expect(
        AppSettings.fromJson({'brightness': 0.1}).brightness,
        AppSettings.minBrightness,
      );
    });

    test('exposes no vehicle-control or developer switches', () {
      final keys = const AppSettings().toJson().keys.map(
        (k) => k.toLowerCase(),
      );
      for (final forbidden in [
        'steer',
        'accel',
        'brake',
        'engage',
        'param',
        'longitudinal',
        'staging',
        'canfd',
      ]) {
        expect(
          keys.where((k) => k.contains(forbidden)),
          isEmpty,
          reason: forbidden,
        );
      }
    });
  });

  group('settings persistence', () {
    late Directory root;
    setUp(
      () async =>
          root = await Directory.systemTemp.createTemp('kovalink_settings_'),
    );
    tearDown(() async => root.delete(recursive: true));

    test('survives an app restart via the settings file', () async {
      final first = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await first.load();
      await first.update(
        (s) => s.copyWith(
          lastSettingsTab: SettingsTab.kovapilot,
          viewpoint: SceneViewpoint.topDown,
          speedUnit: SpeedUnit.mph,
        ),
      );
      expect(first.rememberDevice('10.0.0.7', 8082), isNull);
      await first.update((s) => s);
      expect(
        File('${root.path}/${FileSettingsStore.fileName}.tmp').existsSync(),
        isFalse,
      );

      final second = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await second.load();
      expect(second.value.lastSettingsTab, SettingsTab.kovapilot);
      expect(second.value.viewpoint, SceneViewpoint.topDown);
      expect(second.value.speedUnit, SpeedUnit.mph);
      expect(second.value.telemetryEndpoint, 'ws://10.0.0.7:8082/v1/telemetry');
    });

    test("favorite addition and removal survive real file restart", () async {
      final first = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await first.load();
      await first.setSettingFavorite("not.in.current.catalog", true);
      await first.setSettingFavorite("e2e.level", true);
      await first.update((s) => s.copyWith(brightness: 0.7));
      final second = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await second.load();
      expect(second.value.favoriteSettingKeys, {
        "not.in.current.catalog",
        "e2e.level",
      });
      await second.setSettingFavorite("e2e.level", false);
      final third = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await third.load();
      expect(third.value.favoriteSettingKeys, {"not.in.current.catalog"});
      expect(third.value.brightness, 0.7);
      first.dispose();
      second.dispose();
      third.dispose();
    });

    test('corrupt file keeps defaults and reports the problem', () async {
      File(
        '${root.path}/${FileSettingsStore.fileName}',
      ).writeAsStringSync('{not json');
      final controller = SettingsController(
        store: FileSettingsStore(() async => root),
      );
      await controller.load();
      expect(controller.value, const AppSettings());
      expect(controller.storageError, isNotNull);
    });
  });

  group('settings screen', () {
    late Directory root;
    late GatewayController gateway;
    late SettingsController settings;
    late VehicleModelLibrary library;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('kovalink_screen_');
      gateway = GatewayController();
      settings = SettingsController(store: MemorySettingsStore());
      library = VehicleModelLibrary(storageRoot: () async => root);
    });

    tearDown(() async {
      gateway.dispose();
      if (await root.exists()) await root.delete(recursive: true);
    });

    Future<void> pumpScreen(
      WidgetTester tester, {
      Future<Uint8List?> Function()? picker,
    }) async {
      tester.view.physicalSize = const Size(900, 3600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Build inside runAsync so the model list's file IO runs for real.
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsScreen(
                controller: gateway,
                settings: settings,
                library: library,
                modelPicker: picker ?? () async => null,
              ),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settle(tester);
    }

    // kovalink_mockup_1217 (승인 시안 01): 표시 항목, 쇼룸, 데모 and the model list
    // are on 더 많은 앱 설정. Open it like pumpScreen builds: in runAsync, so
    // the model list's file IO runs for real.
    Future<void> openMore(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('settings-open-more')));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settle(tester);
    }

    testWidgets(
      'fixed new road viewpoint; changes theme, unit, layers and demo',
      (tester) async {
        await pumpScreen(tester);
        expect(
          find.byKey(const ValueKey("setting-native-overlay")),
          findsNothing,
        );
        expect(find.byKey(const ValueKey("setting-scenery")), findsNothing);
        expect(find.byKey(const ValueKey('setting-app-theme')), findsNothing);
        for (final (key, choice) in [
          ('setting-scene-theme', '어둡게'),
          ('setting-unit', 'mph'),
        ]) {
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
          await tester.tap(find.text(choice));
          await tester.pumpAndSettle();
        }
        await openMore(tester);
        expect(find.text("쇼룸 화질"), findsOneWidget);
        expect(find.text('정차 쇼룸'), findsOneWidget);
        expect(find.text('로드뷰 시점'), findsOneWidget);
        for (final (key, choice) in [
          ('setting-render-quality', '절약'),
          ('setting-demo-route', '고속도로'),
        ]) {
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
          await tester.tap(find.text(choice));
          await tester.pumpAndSettle();
        }
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('setting-lanes')));
        await tester.tap(find.byKey(const ValueKey('setting-hud')));
        await tester.tap(find.byKey(const ValueKey('setting-demo')));
        await tester.pump();
        final value = settings.value;
        expect(find.byKey(const ValueKey('setting-viewpoint')), findsNothing);
        expect(find.text('네이티브 버드아이뷰 · 기본 로드뷰 · 기존 콤마 주행 데이터'), findsOneWidget);
        expect(value.gatewayBev, isTrue);
        expect(value.viewpoint, SceneViewpoint.chase);
        expect(value.sceneTheme, SceneTheme.night);
        expect(value.renderQuality, RenderQuality.saver);
        expect(value.speedUnit, SpeedUnit.mph);
        expect(value.demoRoute, DemoRoute.highway);
        expect(value.showLanes, isFalse);
        expect(value.showHud, isFalse);
        expect(value.demoMode, isTrue);
        expect(find.text('ENABLE_CANFD_LONGITUDINAL_STAGING'), findsNothing);
      },
    );

    testWidgets(
      'legacy weather remains readable without exposing removed weather options',
      (tester) async {
        settings.dispose();
        settings = SettingsController(
          store: MemorySettingsStore(),
          initial: const AppSettings(
            sceneTheme: SceneTheme.rain,
            appTheme: AppThemeMode.dark,
          ),
        );
        await pumpScreen(tester);
        expect(settings.value.sceneTheme, SceneTheme.rain);
        expect(find.byKey(const ValueKey('setting-app-theme')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('setting-scene-theme')));
        await tester.pumpAndSettle();
        expect(find.text('흐림'), findsNothing);
        expect(find.text('노을'), findsNothing);
        expect(find.text('비'), findsNothing);
        expect(find.text('어둡게'), findsOneWidget);
        await tester.tap(find.text('어둡게'));
        await tester.pumpAndSettle();
        expect(settings.value.sceneTheme, SceneTheme.night);
        await tester.tap(find.byKey(const ValueKey('setting-scene-theme')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('밝게'));
        await tester.pumpAndSettle();
        expect(settings.value.sceneTheme, SceneTheme.clear);
      },
    );

    testWidgets('imports, lists, selects and deletes a model pack', (
      tester,
    ) async {
      await pumpScreen(tester, picker: () async => _validPack());
      await openMore(tester);
      expect(
        find.byKey(const ValueKey('model-khronos-toy-car')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('model-kovalink-basic')),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('model-import')));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await _settle(tester);
      expect(find.text('차량 모델을 가져왔어요'), findsOneWidget);
      expect(settings.value.vehicleModelId, 'my-import-car');
      await tester.tap(find.text('확인'));
      await _settle(tester);
      expect(find.byKey(const ValueKey('model-my-import-car')), findsOneWidget);
      expect(find.byType(VehicleModelPreview), findsNWidgets(4));

      await tester.tap(find.byKey(const ValueKey('model-kovalink-sedan')));
      await tester.pump();
      expect(settings.value.vehicleModelId, 'kovalink-sedan');
      await tester.tap(find.byKey(const ValueKey('model-kovalink-basic')));
      await tester.pump();
      expect(settings.value.vehicleModelId, 'kovalink-basic');

      await tester.tap(
        find.byKey(const ValueKey('model-delete-my-import-car')),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('model-delete-confirm')));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('model-my-import-car')), findsNothing);
      expect(
        Directory('${root.path}/vehicle_models/my-import-car').existsSync(),
        isFalse,
      );
    });

    testWidgets('shows the rejection reason and stores nothing', (
      tester,
    ) async {
      await pumpScreen(tester, picker: () async => _traversalPack());
      await openMore(tester);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('model-import')));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await _settle(tester);
      expect(find.text('이 파일은 가져올 수 없어요'), findsOneWidget);
      expect(find.textContaining('폴더 밖을 가리키는'), findsOneWidget);
      expect(settings.value.vehicleModelId, isNull);
      final models = Directory('${root.path}/vehicle_models');
      expect(models.existsSync() ? models.listSync() : const [], isEmpty);
    });
  });

  group('app wiring', () {
    testWidgets('restored settings drive the road view and demo switch', (
      tester,
    ) async {
      final store = MemorySettingsStore({
        'viewpoint': 'topDown',
        'sceneTheme': 'overcast',
        'speedUnit': 'mph',
        'demoMode': false,
        'brightness': 0.6,
      });
      await tester.pumpWidget(
        KovaLinkApp(
          settingsStore: store,
          storageRoot: () async => Directory.systemTemp,
        ),
      );
      await tester.pump();
      await tester.pump();
      final road = tester.widget<RoadViewScreen>(find.byType(RoadViewScreen));
      expect(road.viewpoint, SceneViewpoint.topDown);
      expect(road.theme, SceneTheme.overcast);
      expect(road.speedUnit, SpeedUnit.mph);
      expect(find.byKey(const ValueKey('road-dimmer')), findsOneWidget);
      // Demo off: offline showroom with no live-driving indicators.
      expect(find.text('좌회전'), findsNothing);
      expect(find.text('콤마 미연결'), findsOneWidget);
      expect(find.text('조향 보조 대기'), findsNothing);
      expect(find.byTooltip('차량 모델 가져오기'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
