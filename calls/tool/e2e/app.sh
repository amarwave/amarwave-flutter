#!/bin/bash
# Builds a new app with this package: app.sh android, app.sh simulator or app.sh iphone.
set -eo pipefail
here=$(cd "$(dirname "$0")" && pwd); package=$(cd "$here/../.." && pwd)
cd "${RUNNER_TEMP:-/tmp}"
flutter create --org io.amarwave.test --platforms android,ios --project-name calltest calltest > /dev/null
cd calltest
rm -r test
printf 'dependency_overrides:\n  amarwave:\n    path: %s\n' "$(dirname "$package")" > pubspec_overrides.yaml
flutter pub add "amarwave_calls:{\"path\":\"$package\"}" amarwave http livekit_client
cp "$here/main.dart" lib/main.dart
if [ "$1" = android ]; then
  # The server of the test has no TLS, and Android refuses that by default.
  sed -i 's/<application/<application android:usesCleartextTraffic="true"/; s/<\/activity>/&<receiver android:name=".Knock" android:exported="true" \/>/' android/app/src/main/AndroidManifest.xml
  cp "$here/Knock.kt" android/app/src/main/kotlin/io/amarwave/test/calltest/
  flutter build apk --release --target-platform android-arm64,android-x64
  cp build/app/outputs/flutter-apk/app-release.apk ../calltest.apk
  exit
fi
plist=ios/Runner/Info.plist
/usr/libexec/PlistBuddy -c 'Add :UIBackgroundModes array' -c 'Add :UIBackgroundModes:0 string audio' -c 'Add :UIBackgroundModes:1 string voip' \
  -c 'Add :NSMicrophoneUsageDescription string calls' -c 'Add :NSCameraUsageDescription string calls' \
  -c 'Add :NSAppTransportSecurity dict' -c 'Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true' $plist
# As in the README: an iPhone that rings starts the app without its screen.
/usr/libexec/PlistBuddy -c 'Delete :UIMainStoryboardFile' \
  -c 'Delete :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneStoryboardFile' $plist
cp "$here/AppDelegate.swift" "$here/SceneDelegate.swift" ios/Runner/
cat "$here/Finger.swift" >> ios/Runner/AppDelegate.swift
if [ "$1" = iphone ]; then flutter build ios --release --no-codesign
else flutter build ios --simulator --debug; tar -czf ../calltest.tgz -C build/ios/iphonesimulator Runner.app; fi
[ -f ios/Podfile.lock ] && echo 'with CocoaPods' && cat ios/Podfile.lock | head -30 || echo 'with Swift packages'
