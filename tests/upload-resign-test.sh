#!/usr/bin/env bash
# Тест шага «Подписать AAB ключом загрузки Google Play» в android-release.yml (PLG-61): берёт run шага
# из workflow и прогоняет его на синтетическом AAB (zip), подписанном ключом приложения, как его кладёт сборка.
# Ждём: подпись сборки снята, AAB подписан ровно одним сертификатом — ключом загрузки, вложенные META-INF
# модулей (base/root/META-INF) на месте; без .aab или с двумя .aab шаг падает. Нужны JDK (keytool, jarsigner), zip, unzip.
#
#   tests/upload-resign-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
step='Подписать AAB ключом загрузки'
if python3 -c 'import yaml' 2>/dev/null; then
  run="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["build"]["steps"] if s.get("name", "").startswith(sys.argv[2]))["run"])
' "$wf" "$step")"
else
  run="$(yq ".jobs.build.steps[] | select(.name | test(\"^$step\")) | .run" "$wf")"
fi
[[ "$run" == *jarsigner* ]] || { echo "Не нашёл шаг «$step» в $wf" >&2; exit 2; }

work="$(mktemp -d "${TMPDIR:-/tmp}/upload-resign-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work" || exit 2

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

genkey() { # файл alias пароль → печатает SHA-256 (hex, строчные)
  keytool -genkeypair -noprompt -storetype PKCS12 -keystore "$1" -alias "$2" -keyalg EC -groupname secp256r1 \
    -validity 365 -dname "CN=$2" -storepass "$3" -keypass "$3" >/dev/null 2>&1
  keytool -list -v -keystore "$1" -storepass "$3" -alias "$2" | grep -m1 -E '^\s*SHA256:' \
    | sed -E 's/^\s*SHA256:\s*//' | tr -d ':' | tr '[:upper:]' '[:lower:]'
}
app_cert="$(genkey app.p12 hello-release-key apppass1)"
upload_cert="$(genkey upload.p12 hello-upload-key uppass12)"
[[ -n "$app_cert" && -n "$upload_cert" && "$app_cert" != "$upload_cert" ]] || { echo "Не создались ключи" >&2; exit 2; }

make_aab() { # файл [sign] — синтетический AAB; sign — подписать ключом приложения, как сборка
  rm -rf src && mkdir -p src/base/manifest src/base/root/META-INF src/BUNDLE-METADATA
  echo pb > src/BundleConfig.pb
  echo manifest > src/base/manifest/AndroidManifest.xml
  echo module > src/base/root/META-INF/lib.kotlin_module
  echo meta > src/BUNDLE-METADATA/x.txt
  local out; out="$(realpath -m "$1")"
  (cd src && zip -q -r "$out" .)
  if [[ "${2:-}" == sign ]]; then
    jarsigner -keystore app.p12 -storepass apppass1 "$1" hello-release-key >/dev/null 2>&1 || { echo "Не подписал $1" >&2; exit 2; }
  fi
}

resign() { # каталог-RUNNER_TEMP → код возврата шага
  cp upload.p12 "$1/upload.keystore"
  RUNNER_TEMP="$1" ANDROID_UPLOAD_KEYSTORE_PASSWORD=uppass12 ANDROID_UPLOAD_KEY_ALIAS=hello-upload-key \
    ANDROID_UPLOAD_KEY_PASSWORD='' bash -c "$run" >"$1/log" 2>&1
}

aab_certs() { keytool -printcert -jarfile "$1" | grep -E '^\s*SHA256:' | sed -E 's/^\s*SHA256:\s*//' | tr -d ':' | tr '[:upper:]' '[:lower:]' | sort -u; }

for kind in sign unsigned; do
  rt="$work/rt-$kind"; mkdir -p "$rt/android-out"
  aab="$rt/android-out/app-release.aab"
  make_aab "$aab" "$kind"
  [[ "$kind" == unsigned ]] || [[ "$(aab_certs "$aab")" == "$app_cert" ]] || bad "$kind: исходный AAB не подписан ключом приложения"
  if resign "$rt"; then ok; else bad "$kind: шаг упал: $(cat "$rt/log")"; continue; fi
  if jarsigner -verify "$aab" 2>&1 | grep -q 'jar verified'; then ok; else bad "$kind: jarsigner -verify не прошёл"; fi
  mapfile -t certs < <(aab_certs "$aab")
  if (( ${#certs[@]} == 1 )) && [[ "${certs[0]}" == "$upload_cert" ]]; then ok; else bad "$kind: сертификаты AAB: ${certs[*]:-нет}, ждали $upload_cert"; fi
  entries="$(unzip -Z1 "$aab")"
  if grep -qx 'base/root/META-INF/lib.kotlin_module' <<<"$entries" && grep -qx 'BUNDLE-METADATA/x.txt' <<<"$entries"; then ok
  else bad "$kind: пропали файлы модуля"; fi
  n_sf="$(grep -cE '^META-INF/[^/]+\.SF$' <<<"$entries")"
  if [[ "$n_sf" == 1 ]]; then ok; else bad "$kind: файлов .SF в META-INF $n_sf, ждали 1"; fi
done

rt="$work/rt-none"; mkdir -p "$rt/android-out"
if resign "$rt"; then bad "без .aab шаг не упал"; else ok; fi
rt="$work/rt-two"; mkdir -p "$rt/android-out"
make_aab "$rt/android-out/a.aab" sign; make_aab "$rt/android-out/b.aab" sign
if resign "$rt"; then bad "с двумя .aab шаг не упал"; else ok; fi

echo "Переподпись AAB ключом загрузки: прошло $pass, упало $failed"
(( failed == 0 ))
