"""Static iOS app configuration checks; NOT an Xcode build or signing test."""
import plistlib
import re
import sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else '.')
project = (root / 'ios/Runner.xcodeproj/project.pbxproj').read_text()
podfile = (root / 'ios/Podfile').read_text()
info = plistlib.loads((root / 'ios/Runner/Info.plist').read_bytes())
entitlements = plistlib.loads((root / 'ios/Runner/Runner.entitlements').read_bytes())
framework = plistlib.loads((root / 'ios/Flutter/AppFrameworkInfo.plist').read_bytes())
assert entitlements == {'keychain-access-groups': []}
assert project.count('CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;') == 3
assert project.count('PRODUCT_BUNDLE_IDENTIFIER = io.kova.kovalink;') == 3
assert project.count('DEVELOPMENT_TEAM = CJDBS2VRGZ;') == 3
assert set(re.findall(r'IPHONEOS_DEPLOYMENT_TARGET = ([\d.]+);', project)) == {'15.0'}
assert framework['MinimumOSVersion'] == '15.0'
assert "platform :ios, '15.0'" in podfile
assert "config.build_settings['VALID_ARCHS[sdk=iphonesimulator*]'] = '$(ARCHS_STANDARD)' if target.name == 'bonsoir_darwin'" in podfile
for name in ('Debug', 'Profile', 'Release'):
    xc = (root / f'ios/Flutter/{name}.xcconfig').read_text()
    assert 'EXCLUDED_ARCHS[sdk=iphonesimulator*]=i386 x86_64' in xc
assert info['NSBonjourServices'] == ['_kovalink._tcp']
assert info['NSLocalNetworkUsageDescription']
assert info['NSAppTransportSecurity'] == {'NSAllowsLocalNetworking': True}
# The bundled WebRTC library references camera APIs; preserve the owner's
# App Store validation fix without enabling phone camera capture.
assert isinstance(info.get('NSCameraUsageDescription'), str) and info['NSCameraUsageDescription'].strip()
assert 'NSMicrophoneUsageDescription' not in info
assert '$SRCROOT/Flutter/embed_frameworks.sh' in project
assert 'Pods-Runner.profile.xcconfig' in (root / 'ios/Flutter/Profile.xcconfig').read_text()
print('PASS: plist parsing, 3 Runner entitlements/team/ID, iOS15, scoped Simulator override, network policy')
