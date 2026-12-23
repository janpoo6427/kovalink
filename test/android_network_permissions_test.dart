import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release manifest declares WebRTC normal network permissions', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    for (final name in [
      'INTERNET',
      'ACCESS_NETWORK_STATE',
      'CHANGE_NETWORK_STATE',
    ]) {
      expect(
        RegExp(
          '<uses-permission\\s+android:name="android\\.permission\\.$name"\\s*/>',
        ).allMatches(manifest),
        hasLength(1),
        reason: '$name must be declared once in the release main manifest',
      );
    }
  });
}
