#!/usr/bin/env bash
# Сборка тестового приложения по договору android-release.yml:
# на входе ANDROID_VERSION_NAME, ANDROID_VERSION_CODE, ANDROID_KEYSTORE_FILE,
# ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD, ANDROID_OUTPUT_DIR;
# на выходе ровно один подписанный .apk и не больше одного .aab в ANDROID_OUTPUT_DIR.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_OUTPUT_DIR:?ANDROID_OUTPUT_DIR не задан}"

./gradlew --no-daemon --stacktrace assembleRelease bundleRelease

cp app/build/outputs/apk/release/app-release.apk "$ANDROID_OUTPUT_DIR/"
cp app/build/outputs/bundle/release/app-release.aab "$ANDROID_OUTPUT_DIR/"
