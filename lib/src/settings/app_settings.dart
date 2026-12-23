import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kovalink/src/features/road_view/render_quality.dart';
import 'package:kovalink/src/features/road_view/scene3d/road_world_painter.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_camera.dart';
import 'package:kovalink/src/features/road_view/scene3d/scene_palette.dart';
import 'package:kovalink/src/models/display_units.dart';
import 'package:kovalink/src/network/comma_registry.dart';
import 'package:kovalink/src/network/kovapilot_endpoints.dart';
import 'package:kovalink/src/network/local_endpoint_policy.dart';
import 'package:kovalink/src/services/demo_drive_scenario.dart';
import 'package:kovalink/src/settings/kovaweb_profiles.dart';

/// Legacy app chrome preference retained for stored-file compatibility.
/// App chrome now uses the unified bright cockpit palette.
enum AppThemeMode { system, light, dark }

/// Local settings navigation; stored by name so enum ordering can change.
// session is retained only to read legacy preferences and caller inputs.
enum SettingsTab { app, session, kovapilot, install }

SettingsTab visibleSettingsTab(SettingsTab tab) =>
    tab == SettingsTab.session ? SettingsTab.kovapilot : tab;

/// App-only settings. Nothing here is sent to the vehicle: there are no
/// actuation, engagement, safety or kovapilot developer switches, and the
/// app never writes vehicle Params.
@immutable
class AppSettings {
  const AppSettings({
    this.lastSettingsTab = SettingsTab.app,
    this.speedUnit = SpeedUnit.kph,
    this.viewpoint = SceneViewpoint.chase,
    this.sceneTheme = SceneTheme.clear,
    this.appTheme = AppThemeMode.light,
    this.brightness = 1.0,
    this.keepSettingsScreenOn = false,
    this.showLanes = true,
    this.showObjects = true,
    this.showPath = true,
    this.showScenery = true,
    this.showHud = true,
    this.showNavigation = true,
    this.birdsEyeView = true,
    this.birdsEyeVision = true,
    this.demoMode = false,
    this.demoRoute = DemoRoute.city,
    this.vehicleModelId,
    this.nativeVehicleOverlay = false,
    this.renderQuality = RenderQuality.auto,
    this.autoConnect = true,
    this.lastDeviceEndpoint,
    this.registeredComma,
    this.kovawebProfiles = KovawebProfileTable.empty,
    List<RegisteredComma> otherCommas = const [],
    Set<String> favoriteSettingKeys = const {},
    // Keep the public argument name while exposing only an unmodifiable view.
    // ignore: prefer_initializing_formals
  }) : _otherCommas = otherCommas,
       // ignore: prefer_initializing_formals
       _favoriteSettingKeys = favoriteSettingKeys;

  static const schemaVersion = 1;

  /// Address fields older versions saved. They are ignored when read and
  /// dropped from the file ([SettingsController.load] writes it again).
  static const legacyEndpointKeys = [
    'telemetryEndpoint',
    'signalingEndpoint',
    'settingsEndpoint',
  ];
  static const minBrightness = 0.4;

  /// Last opened settings tab; old/invalid files default to the app tab.
  final SettingsTab lastSettingsTab;
  final SpeedUnit speedUnit;
  final SceneViewpoint viewpoint;
  final SceneTheme sceneTheme;
  final AppThemeMode appTheme;

  /// Road-view brightness 0.4–1.0 (dims the scene for night driving).
  final double brightness;
  final bool keepSettingsScreenOn;
  final bool showLanes;
  final bool showObjects;
  final bool showPath;

  /// Legacy preference retained for file compatibility; lightweight driving
  /// omits scenery and the showroom has its own scene. Not user-editable.
  final bool showScenery;
  final bool showHud;
  final bool showNavigation;

  /// Builds with the bird's-eye module only: use it as the drive scene, and
  /// recognise cars and people in the comma's camera video on this phone.
  final bool birdsEyeView;
  final bool birdsEyeVision;
  final bool demoMode;
  final DemoRoute demoRoute;

  /// Every kovapilot address, from the comma found or entered last
  /// ([lastDeviceEndpoint]); null until there is one. Not editable.
  KovapilotEndpoints? get endpoints =>
      KovapilotEndpoints.fromOrigin(lastDeviceEndpoint);
  String? get telemetryEndpoint => endpoints?.telemetry;
  String? get signalingEndpoint => endpoints?.signaling;
  String? get settingsEndpoint => endpoints?.settings;

  /// Selected vehicle model pack id; null = default built-in.
  final String? vehicleModelId;

  /// Legacy preference retained for file compatibility, not a driving switch.
  final bool nativeVehicleOverlay;

  /// Showroom quality only; driving always uses the lightweight renderer.
  final RenderQuality renderQuality;

  /// 자동 연결: look for the kovapilot device on the phone's Wi-Fi /
  /// hotspot until it answers (on by default).
  final bool autoConnect;

  /// Settings origin of the last device connected (tried first next time;
  /// every address follows it): `https://<IP>:8082` for a comma on Wi-Fi.
  /// Only the app sets it, under the local-only policy.
  final String? lastDeviceEndpoint;

  /// The comma registered on this phone: certificate pin and last address.
  /// Its token is in the phone's secure storage, never here.
  final RegisteredComma? registeredComma;
  final List<RegisteredComma> _otherCommas;

  /// kovalink_webtab_fix4: each comma's own Android WebView profile for its
  /// kovaweb login, and the retired ones ([KovawebProfileTable]). Not
  /// secret (certificate fingerprints and random names), never sent anywhere.
  final KovawebProfileTable kovawebProfiles;

  /// Preferred registration first. Addresses are hints, never identities.
  List<RegisteredComma> get registeredCommas => List.unmodifiable([
    ?registeredComma,
    ..._otherCommas.where((comma) => comma.pin != registeredComma?.pin),
  ]);

  AppSettings withoutComma(RegisteredComma comma) {
    final rest = registeredCommas.where((c) => c.pin != comma.pin).toList();
    return copyWith(
      registeredComma: rest.firstOrNull,
      clearRegisteredComma: rest.isEmpty,
      otherCommas: rest.skip(1).toList(),
      // kovalink_webtab_fix4: its kovaweb profile is retired in this very
      // write - never bound again; a new registration gets a new one.
      // fix5 (비서실장님 c955f94 검토 (3)): its profiles retired before (an
      // A->B->A rotation) are gated too, so none opens again uncleaned
      kovawebProfiles: kovawebProfiles.retiringAll(comma.pin.hex),
    );
  }

  /// User-picked catalog identifiers only; never values or vehicle writes.
  /// Keep absent/hidden keys so reconnecting to a different catalog is safe.
  final Set<String> _favoriteSettingKeys;
  Set<String> get favoriteSettingKeys => Set.unmodifiable(_favoriteSettingKeys);

  SceneLayers get layers => SceneLayers(
    lanes: showLanes,
    objects: showObjects,
    path: showPath,
    scenery: showScenery,
  );

  AppSettings copyWith({
    SettingsTab? lastSettingsTab,
    SpeedUnit? speedUnit,
    SceneViewpoint? viewpoint,
    SceneTheme? sceneTheme,
    AppThemeMode? appTheme,
    double? brightness,
    bool? keepSettingsScreenOn,
    bool? showLanes,
    bool? showObjects,
    bool? showPath,
    bool? showScenery,
    bool? showHud,
    bool? showNavigation,
    bool? birdsEyeView,
    bool? birdsEyeVision,
    bool? demoMode,
    DemoRoute? demoRoute,
    String? vehicleModelId,
    bool clearVehicleModel = false,
    bool? nativeVehicleOverlay,
    RenderQuality? renderQuality,
    bool? autoConnect,
    String? lastDeviceEndpoint,
    RegisteredComma? registeredComma,
    bool clearRegisteredComma = false,
    List<RegisteredComma>? otherCommas,
    Set<String>? favoriteSettingKeys,
    KovawebProfileTable? kovawebProfiles,
  }) => AppSettings(
    favoriteSettingKeys: Set.unmodifiable(
      favoriteSettingKeys ?? this.favoriteSettingKeys,
    ),
    lastSettingsTab: lastSettingsTab ?? this.lastSettingsTab,
    speedUnit: speedUnit ?? this.speedUnit,
    viewpoint: viewpoint ?? this.viewpoint,
    sceneTheme: sceneTheme ?? this.sceneTheme,
    appTheme: appTheme ?? this.appTheme,
    brightness: _clampBrightness(brightness ?? this.brightness),
    keepSettingsScreenOn: keepSettingsScreenOn ?? this.keepSettingsScreenOn,
    showLanes: showLanes ?? this.showLanes,
    showObjects: showObjects ?? this.showObjects,
    showPath: showPath ?? this.showPath,
    showScenery: showScenery ?? this.showScenery,
    showHud: showHud ?? this.showHud,
    showNavigation: showNavigation ?? this.showNavigation,
    birdsEyeView: birdsEyeView ?? this.birdsEyeView,
    birdsEyeVision: birdsEyeVision ?? this.birdsEyeVision,
    demoMode: demoMode ?? this.demoMode,
    demoRoute: demoRoute ?? this.demoRoute,
    vehicleModelId: clearVehicleModel
        ? null
        : vehicleModelId ?? this.vehicleModelId,
    nativeVehicleOverlay: nativeVehicleOverlay ?? this.nativeVehicleOverlay,
    renderQuality: renderQuality ?? this.renderQuality,
    autoConnect: autoConnect ?? this.autoConnect,
    lastDeviceEndpoint: lastDeviceEndpoint ?? this.lastDeviceEndpoint,
    otherCommas: clearRegisteredComma
        ? const []
        : otherCommas ??
              (registeredComma == null
                  ? _otherCommas
                  : registeredCommas
                        .where((c) => c.pin != registeredComma.pin)
                        .toList()),
    registeredComma: clearRegisteredComma
        ? null
        : registeredComma ?? this.registeredComma,
    kovawebProfiles: kovawebProfiles ?? this.kovawebProfiles,
  );

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'lastSettingsTab': lastSettingsTab.name,
    'favoriteSettingKeys': favoriteSettingKeys.toList()..sort(),
    'speedUnit': speedUnit.name,
    'viewpoint': viewpoint.name,
    'sceneTheme': sceneTheme.name,
    'appTheme': appTheme.name,
    'brightness': brightness,
    'keepSettingsScreenOn': keepSettingsScreenOn,
    'showLanes': showLanes,
    'showObjects': showObjects,
    'showPath': showPath,
    'showScenery': showScenery,
    'showHud': showHud,
    'showNavigation': showNavigation,
    'birdsEyeView': birdsEyeView,
    'birdsEyeVision': birdsEyeVision,
    'demoMode': demoMode,
    'demoRoute': demoRoute.name,
    'vehicleModelId': ?vehicleModelId,
    'nativeVehicleOverlay': nativeVehicleOverlay,
    'renderQuality': renderQuality.name,
    'autoConnect': autoConnect,
    'lastDeviceEndpoint': ?lastDeviceEndpoint,
    // Older builds read only this key: keep the preferred registration
    // there so installing one of them does not hide every registration.
    'registeredComma': ?registeredComma?.toJson(),
    if (registeredComma != null)
      'registeredCommas': [
        for (final comma in registeredCommas) comma.toJson(),
      ],
    if (!kovawebProfiles.isEmpty) 'kovawebProfiles': kovawebProfiles.toJson(),
  };

  /// Tolerant parser: each unknown or invalid field falls back to its
  /// default instead of discarding the whole file. The stored device
  /// address is re-checked against the local-only policy; addresses saved
  /// by older versions ([legacyEndpointKeys]) are ignored.
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    const defaults = AppSettings();
    T pick<T extends Enum>(List<T> values, String key, T fallback) {
      final name = json[key];
      return values.firstWhere(
        (value) => value.name == name,
        orElse: () => fallback,
      );
    }

    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key] as bool : fallback;

    final brightness = json['brightness'];
    final modelId = json['vehicleModelId'];
    final lastDevice = json['lastDeviceEndpoint'];
    final favorites = json['favoriteSettingKeys'];
    final entries = json['registeredCommas'];
    final seen = <String>{};
    final commas = [
      for (final raw in [
        ...(entries is List ? entries : const []),
        json['registeredComma'],
      ])
        if (RegisteredComma.fromJson(raw) case final comma?)
          if (seen.add(comma.pin.hex)) comma,
    ];
    return AppSettings(
      favoriteSettingKeys: Set.unmodifiable(
        favorites is List
            ? favorites.whereType<String>().where(
                (key) => key.trim().isNotEmpty,
              )
            : const <String>[],
      ),
      lastSettingsTab: visibleSettingsTab(
        pick(SettingsTab.values, 'lastSettingsTab', defaults.lastSettingsTab),
      ),
      speedUnit: pick(SpeedUnit.values, 'speedUnit', defaults.speedUnit),
      viewpoint: pick(SceneViewpoint.values, 'viewpoint', defaults.viewpoint),
      sceneTheme: pick(SceneTheme.values, 'sceneTheme', defaults.sceneTheme),
      appTheme: pick(AppThemeMode.values, 'appTheme', defaults.appTheme),
      brightness: brightness is num && brightness.isFinite
          ? _clampBrightness(brightness.toDouble())
          : defaults.brightness,
      keepSettingsScreenOn: flag(
        'keepSettingsScreenOn',
        defaults.keepSettingsScreenOn,
      ),
      showLanes: flag('showLanes', defaults.showLanes),
      showObjects: flag('showObjects', defaults.showObjects),
      showPath: flag('showPath', defaults.showPath),
      showScenery: flag('showScenery', defaults.showScenery),
      showHud: flag('showHud', defaults.showHud),
      showNavigation: flag('showNavigation', defaults.showNavigation),
      birdsEyeView: flag('birdsEyeView', defaults.birdsEyeView),
      birdsEyeVision: flag('birdsEyeVision', defaults.birdsEyeVision),
      demoMode: flag('demoMode', defaults.demoMode),
      demoRoute: pick(DemoRoute.values, 'demoRoute', defaults.demoRoute),
      vehicleModelId:
          modelId is String &&
              RegExp(r'^[a-z0-9][a-z0-9-]{1,47}$').hasMatch(modelId)
          ? modelId
          : null,
      nativeVehicleOverlay: flag(
        'nativeVehicleOverlay',
        defaults.nativeVehicleOverlay,
      ),
      renderQuality: pick(
        RenderQuality.values,
        'renderQuality',
        defaults.renderQuality,
      ),
      autoConnect: flag('autoConnect', defaults.autoConnect),
      lastDeviceEndpoint:
          lastDevice is String &&
              LocalEndpointPolicy.validateSettings(lastDevice) == null
          ? lastDevice.trim()
          : null,
      registeredComma: commas.firstOrNull,
      otherCommas: List.unmodifiable(commas.skip(1)),
      kovawebProfiles: KovawebProfileTable.fromJson(json['kovawebProfiles']),
    );
  }

  static double _clampBrightness(double value) =>
      value.clamp(minBrightness, 1.0);

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

abstract class SettingsStore {
  Future<Map<String, dynamic>?> read();
  Future<void> write(Map<String, dynamic> json);
}

class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.data]);

  Map<String, dynamic>? data;
  int writes = 0;

  @override
  Future<Map<String, dynamic>?> read() async => data;

  @override
  Future<void> write(Map<String, dynamic> json) async {
    writes++;
    data = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
  }
}

/// JSON file in the app's private support directory. Writes go to a temp
/// file first and are renamed so a crash never leaves a half-written file.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore(this.directory);

  static const fileName = 'kovalink_settings.json';
  final Future<Directory> Function() directory;

  Future<File> _file() async => File('${(await directory()).path}/$fileName');

  @override
  Future<Map<String, dynamic>?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  @override
  Future<void> write(Map<String, dynamic> json) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(json),
      flush: true,
    );
    await temp.rename(file.path);
  }
}

class SettingsController extends ChangeNotifier {
  SettingsController({
    required this.store,
    AppSettings initial = const AppSettings(),
  }) : _value = initial;

  final SettingsStore store;
  AppSettings _value;
  bool loaded = false;

  /// Last storage problem (shown in settings); the app keeps working with
  /// in-memory settings.
  String? storageError;
  Future<void> _pending = Future.value();
  Future<void>? _loading;

  AppSettings get value => _value;

  /// The last [load], running or done; null before any (kovaweb profiles
  /// wait for it, so their table is the store's and not the defaults).
  Future<void>? get loading => _loading;

  Future<void> load() => _loading = _load();

  Future<void> _load() async {
    try {
      final json = await store.read();
      if (json != null) {
        _value = AppSettings.fromJson(json);
        // Addresses typed into older versions are not used any more; take
        // them out of the file too.
        if (AppSettings.legacyEndpointKeys.any(json.containsKey) ||
            (json.containsKey('registeredComma') &&
                !json.containsKey('registeredCommas')) ||
            json['lastSettingsTab'] == 'session') {
          _write(_value.toJson());
        }
      }
      storageError = null;
    } on Object {
      storageError = '저장된 설정을 불러오지 못해 기본값으로 시작했어요.';
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> update(AppSettings Function(AppSettings current) change) {
    final next = change(_value);
    if (next == _value) return _pending;
    _value = next;
    final written = _write(next.toJson());
    notifyListeners();
    return written.then<void>((_) {});
  }

  /// Like [update], but writes even an unchanged value and reports whether
  /// this very snapshot reached the store (kovaweb profiles: a profile is
  /// used, and a retirement counts, only after such a write succeeded).
  Future<bool> updateConfirmed(
    AppSettings Function(AppSettings current) change,
  ) {
    final next = change(_value);
    _value = next;
    final result = _write(next.toJson());
    notifyListeners();
    return result;
  }

  /// Local presentation preference; independent of catalog availability.
  Future<void> setSettingFavorite(String key, bool selected) => update((s) {
    final keys = s.favoriteSettingKeys.toSet();
    if (selected) {
      keys.add(key);
    } else {
      keys.remove(key);
    }
    return s.copyWith(favoriteSettingKeys: keys);
  });

  Future<bool> _write(Map<String, dynamic> snapshot) {
    final written = _pending.then((_) async {
      try {
        await store.write(snapshot);
        storageError = null;
        return true;
      } on Object {
        storageError = '설정을 저장하지 못했어요. 다시 바꿔 주세요.';
        notifyListeners();
        return false;
      }
    });
    _pending = written.then<void>((_) {});
    return written;
  }

  /// A device at [host]:[port] was connected: remember it. The settings,
  /// telemetry and camera addresses all follow it ([AppSettings.endpoints]);
  /// [secure] for a comma on Wi-Fi (HTTPS/WSS). Refused unless the
  /// local-only policy accepts the origin.
  String? rememberDevice(String host, int port, {bool secure = false}) {
    final origin = Uri(
      scheme: secure ? 'https' : 'http',
      host: host,
      port: port,
    ).toString();
    final error = LocalEndpointPolicy.validateSettings(origin);
    if (error != null) return error;
    update((s) => s.copyWith(lastDeviceEndpoint: origin));
    return null;
  }
}
