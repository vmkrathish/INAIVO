#!/bin/sh
# Builds a release APK that installs as an UPDATE over the app already on the phone.
# Android accepts an update only when the app ID and signing key are the same and the build number is not lower, so every run raises the build number.
# Usage:  sh scripts/build_apk.sh           (build number +1, same version name)
#         sh scripts/build_apk.sh 0.4.0     (also set a new version name)
set -eu
cd "$(dirname "$0")/../apps/mobile"
[ -f android/key.properties ] || { echo "android/key.properties is missing: without the same signing key, phones will refuse the update."; exit 1; }
line=$(grep -E '^version: [0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$' pubspec.yaml) || { echo "pubspec.yaml needs a line like: version: 0.3.0+3"; exit 1; }
current=${line#version: }
name=${1:-${current%+*}}
echo "$name" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "Version name must look like 0.4.0"; exit 1; }
number=$(( ${current#*+} + 1 ))
cp pubspec.yaml /tmp/inaivo_pubspec.bak; cp lib/features/about/about_screen.dart /tmp/inaivo_about.bak
restore() { cp /tmp/inaivo_pubspec.bak pubspec.yaml; cp /tmp/inaivo_about.bak lib/features/about/about_screen.dart; echo "Build failed: version left at $current."; }
trap restore EXIT
sed -i.tmp "s/^version: .*/version: $name+$number/" pubspec.yaml
sed -i.tmp "s/^const kAppVersion = '.*';/const kAppVersion = '$name';/" lib/features/about/about_screen.dart
sed -i.tmp "s/^const kAppBuild = .*;/const kAppBuild = '$number';/" lib/features/about/about_screen.dart
rm -f pubspec.yaml.tmp lib/features/about/about_screen.dart.tmp
flutter build apk --release
trap - EXIT
echo "Built version $name (build $number): apps/mobile/build/app/outputs/flutter-apk/app-release.apk"
