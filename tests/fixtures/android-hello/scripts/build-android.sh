#!/usr/bin/env bash
# Сборка тестового приложения по договору android-release.yml:
# на входе ANDROID_VERSION_NAME, ANDROID_VERSION_CODE, ANDROID_KEYSTORE_FILE,
# ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD, ANDROID_OUTPUT_DIR;
# на выходе ровно один подписанный .apk и не больше одного .aab в ANDROID_OUTPUT_DIR,
# и варианты по каналам (вход channel-apks) в ANDROID_OUTPUT_DIR/channels/: hello-X.Y.Z-<канал>.apk —
# тот же APK с файлом assets/hello-source (имя канала), подписанный тем же ключом, как у Dostato.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_OUTPUT_DIR:?ANDROID_OUTPUT_DIR не задан}"

./gradlew --no-daemon --stacktrace assembleRelease bundleRelease

apk=app/build/outputs/apk/release/app-release.apk
cp "$apk" "$ANDROID_OUTPUT_DIR/"
cp app/build/outputs/bundle/release/app-release.aab "$ANDROID_OUTPUT_DIR/"

build_tools="$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$ANDROID_OUTPUT_DIR/channels"
for channel in website habr; do
  mkdir -p "$work/$channel/assets"
  printf '%s' "$channel" > "$work/$channel/assets/hello-source"
  cp "$apk" "$work/$channel/unsigned.apk"
  (cd "$work/$channel" && zip -q -X -0 unsigned.apk assets/hello-source)
  "$build_tools/zipalign" -p -f 4 "$work/$channel/unsigned.apk" "$work/$channel/aligned.apk"
  "$build_tools/apksigner" sign --ks "$ANDROID_KEYSTORE_FILE" --ks-pass env:ANDROID_KEYSTORE_PASSWORD \
    --ks-key-alias "$ANDROID_KEY_ALIAS" --key-pass env:ANDROID_KEY_PASSWORD \
    --out "$ANDROID_OUTPUT_DIR/channels/hello-$ANDROID_VERSION_NAME-$channel.apk" "$work/$channel/aligned.apk"
done
rm -f "$ANDROID_OUTPUT_DIR/channels/"*.idsig
