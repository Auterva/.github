#!/usr/bin/env bash
# ok и bad всегда возвращают 0, поэтому «условие && ok || bad» здесь — то же, что if-then-else.
# shellcheck disable=SC2015
# Тест вариантов APK по каналам (channel-apks, PLG-265): берёт из android-release.yml run шагов «Проверить APK/AAB…»
# и «Собрать заметки к выпуску» и прогоняет их на настоящих APK — aapt2 собирает пустое приложение, apksigner
# подписывает одноразовыми ключами, варианты — копия + assets/<файл канала>, zipalign, та же подпись.
# Ждём: годные варианты попадают в файлы выпуска со строками в SHA256SUMS.txt, site-update.json называет основной APK;
# неверное имя, другой ключ, без подписи, только v1, другой пакет или версия, debuggable, изменённый или
# добавленный вне assets/ файл, посторонний файл в channels/, пустой channels/ — отказ; без входа — как раньше.
# Нужны JDK (keytool), zip, jq, python3 и Android SDK (build-tools с aapt2, apksigner, zipalign; platforms/android-*).
#
#   tests/channel-apks-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
step_run_of() { # задача префикс-имени-шага
  python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"][sys.argv[2]]["steps"] if s.get("name", "").startswith(sys.argv[3]))["run"])
' "$wf" "$1" "$2"
}
dist_run="$(step_run_of build 'Проверить APK/AAB')"
notes_run="$(step_run_of publish 'Собрать заметки к выпуску')"
[[ "$dist_run" == *CHANNEL_APKS* && "$notes_run" == *CHANNEL_COUNT* ]] || { echo "Не нашёл шаги с channel-apks в $wf" >&2; exit 2; }

build_tools="$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1)"
platform="$(find "$ANDROID_HOME/platforms" -mindepth 2 -maxdepth 2 -name android.jar 2>/dev/null | sort -V | tail -1)"
[[ -x "$build_tools/apksigner" && -x "$build_tools/aapt2" && -x "$build_tools/zipalign" && -f "$platform" ]] \
  || { echo "Нужен Android SDK с build-tools и platforms в $ANDROID_HOME" >&2; exit 2; }

work="$(mktemp -d "${TMPDIR:-/tmp}/channel-apks-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cd "$work" || exit 2

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

genkey() { # файл alias → печатает SHA-256 (AA:BB:…)
  keytool -genkeypair -noprompt -storetype PKCS12 -keystore "$1" -alias "$2" -keyalg EC -groupname secp256r1 \
    -validity 365 -dname "CN=$2" -storepass testpass -keypass testpass >/dev/null 2>&1
  keytool -list -v -keystore "$1" -storepass testpass -alias "$2" | grep -m1 -E '^\s*SHA256:' | sed -E 's/^\s*SHA256:\s*//'
}
cert="$(genkey app.p12 hello-release-key)"
other_cert="$(genkey other.p12 hello-release-key)"
[[ -n "$cert" && -n "$other_cert" && "$cert" != "$other_cert" ]] || { echo "Не создались ключи" >&2; exit 2; }

sign() { # вход выход [ключ] [доп. флаги apksigner]
  local in="$1" out="$2" key="${3:-app.p12}"
  shift 3 2>/dev/null || shift $#
  "$build_tools/zipalign" -p -f 4 "$in" "$in.aligned" >/dev/null
  "$build_tools/apksigner" sign --ks "$key" --ks-pass pass:testpass --ks-key-alias hello-release-key "$@" \
    --out "$out" "$in.aligned" && rm -f "$in.aligned" "$out.idsig"
}
unsigned_apk() { # выход [versionCode] [package] [debuggable] — пустое приложение с assets/web/index.html
  local out="$1" code="${2:-6}" package="${3:-com.auterva.hello}" debuggable="${4:-false}"
  mkdir -p "src-$code-$package-$debuggable/assets/web"
  cat > "src-$code-$package-$debuggable/AndroidManifest.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="$package"
  android:versionCode="$code" android:versionName="0.2.0">
  <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="35"/>
  <application android:hasCode="false" android:label="Hello" android:debuggable="$debuggable"/>
</manifest>
EOF
  echo '<p>hello</p>' > "src-$code-$package-$debuggable/assets/web/index.html"
  "$build_tools/aapt2" link -I "$platform" --manifest "src-$code-$package-$debuggable/AndroidManifest.xml" \
    -A "src-$code-$package-$debuggable/assets" -o "$out" 2>/dev/null
}
unsigned_apk base.unsigned.apk && sign base.unsigned.apk base.apk || { echo "Не собрался основной APK" >&2; exit 2; }

variant() { # выход канал [ключ] [флаги apksigner] — тот же APK с assets/dostato-source, как scripts/android-channel-variants.sh Dostato
  local out="$1" channel="$2" key="${3:-app.p12}"
  shift 3 2>/dev/null || shift $#
  rm -rf "v-$channel" && mkdir -p "v-$channel/assets"
  printf '%s' "$channel" > "v-$channel/assets/dostato-source"
  cp base.apk "v-$channel/unsigned.apk"
  (cd "v-$channel" && zip -q -X -0 unsigned.apk assets/dostato-source)
  sign "v-$channel/unsigned.apk" "$out" "$key" "$@"
}

# Каталог сборки: основной APK наверху, варианты — в channels/.
fresh_out() { rm -rf runner && mkdir -p runner/android-out/channels && cp base.apk runner/android-out/app-site-release.apk; }

# Запуск шага сборки: $1 — CHANNEL_APKS. Лог — в log, выходы — в runner/output.
dist_step() {
  : > runner/output
  APP_NAME=hello APPLICATION_ID=com.auterva.hello VERSION_NAME=0.2.0 VERSION_CODE=6 EXPECTED_CERT="$cert" \
    UPLOAD_CERT='' LATEST_ASSET=false SOURCE_ARCHIVE='' CHANNEL_APKS="$1" RUNNER_TEMP="$work/runner" \
    GITHUB_OUTPUT="$work/runner/output" bash -e -c "$dist_run" > log 2>&1
}
log_has() { grep -qF -- "$1" log; }
dist_files() { (cd runner/dist && find . -type f -printf '%P\n' | LC_ALL=C sort | paste -sd' ' -); }

# 1. Два годных варианта: в файлах выпуска рядом с основным, у каждого строка в SHA256SUMS.txt, json — про основной.
fresh_out
variant runner/android-out/channels/hello-0.2.0-habr.apk habr
variant runner/android-out/channels/hello-0.2.0-website.apk website
if dist_step true; then ok; else bad "годные варианты: шаг упал: $(cat log)"; fi
[[ "$(dist_files)" == "SHA256SUMS.txt hello-0.2.0-habr.apk hello-0.2.0-website.apk hello-0.2.0.apk hello-site-update.json" ]] \
  && ok || bad "годные варианты: файлы выпуска $(dist_files)"
for name in hello-0.2.0-habr.apk hello-0.2.0-website.apk hello-0.2.0.apk; do
  awk -v n="$name" '$2 == n' runner/dist/SHA256SUMS.txt | grep -q . && ok || bad "нет строки $name в SHA256SUMS.txt"
done
(cd runner/dist && sha256sum -c --strict --quiet SHA256SUMS.txt) && ok || bad "суммы не сходятся"
# Имена без «/»: сайт Dostato (ReleaseFiles.ChecksumLine) принимает только такие строки.
grep -Eqv '^[0-9a-f]{64}  [^/[:space:]]+$' runner/dist/SHA256SUMS.txt && bad "в SHA256SUMS.txt строка не «сумма  имя»" || ok
jq -e '.apkAssetName == "hello-0.2.0.apk"' runner/dist/hello-site-update.json >/dev/null && ok || bad "site-update.json называет не основной APK"
cmp -s runner/android-out/app-site-release.apk runner/dist/hello-0.2.0.apk && ok || bad "основной APK в выпуске не тот"
grep -qx 'channel-apk-count=2' runner/output && ok || bad "channel-apk-count: $(grep channel runner/output)"
log_has '::warning::' && bad "годные варианты: лишнее предупреждение: $(cat log)" || ok

# 1а. Заметки к выпуску называют каналы.
mkdir -p notes && rm -rf notes/dist && cp -r runner/dist notes/dist
notes_step() { # $1 — CHANNEL_COUNT; заметки — в notes/notes.md
  (cd notes && APP_TITLE=Hello APK_NAME=hello-0.2.0.apk APK_SHA256=x CERT="$cert" VERSION_NAME=0.2.0 VERSION_CODE=6 \
    APP_NAME=hello LATEST_ASSET=false SOURCE_NAME='' NOTES_FILE='' CHANNEL_COUNT="$1" \
    RELEASE_REPOSITORY=Auterva/hello-releases RUNNER_TEMP="$work/notes" GITHUB_ENV=/dev/null bash -e -c "$notes_run") > log 2>&1
}
if notes_step 2; then ok; else bad "заметки: шаг упал: $(cat log)"; fi
# shellcheck disable=SC2016 # обратные кавычки — текст заметок
grep -qF 'Channel builds (2): `hello-0.2.0-<канал>.apk`, каналы / channels habr, website;' notes/notes.md 2>/dev/null \
  && ok || bad "в заметках нет каналов: $(cat notes/notes.md 2>/dev/null)"
if notes_step 3; then bad "заметки: число вариантов не сверено"; else log_has 'Вариантов по каналам в файлах выпуска 2, а сборка проверила 3' && ok || bad "заметки 3: $(cat log)"; fi
if notes_step 0; then ok; else bad "заметки без вариантов: шаг упал: $(cat log)"; fi
grep -q 'Channel builds' notes/notes.md && bad "без вариантов в заметках строка о каналах" || ok

# 2. Без входа: варианты в channels/ не попадают в выпуск — предупреждение, остальное как раньше.
if dist_step false; then ok; else bad "без входа: шаг упал: $(cat log)"; fi
[[ "$(dist_files)" == "SHA256SUMS.txt hello-0.2.0.apk hello-site-update.json" ]] && ok || bad "без входа: файлы $(dist_files)"
log_has '::warning::В ANDROID_OUTPUT_DIR/channels/ 2 вариант(ов) APK, а вход channel-apks не включён' && ok || bad "без входа: нет предупреждения: $(cat log)"
grep -qx 'channel-apk-count=0' runner/output && ok || bad "без входа: channel-apk-count $(grep channel runner/output)"

# 3. Без входа и без channels/ — прежний набор файлов, без предупреждений.
fresh_out && rm -rf runner/android-out/channels
if dist_step false; then ok; else bad "как раньше: шаг упал: $(cat log)"; fi
[[ "$(dist_files)" == "SHA256SUMS.txt hello-0.2.0.apk hello-site-update.json" ]] && ok || bad "как раньше: файлы $(dist_files)"
log_has '::warning::' && bad "как раньше: предупреждение: $(cat log)" || ok

# Отказы с входом: $1 — что, $2 — подстрока ошибки; каталог готовит вызывающий.
refuse() {
  if dist_step true; then bad "$1: прошло, а должно упасть"; return; fi
  log_has "$2" && ok || bad "$1: нет ошибки «$2»: $(cat log)"
}
fresh_out && rm -rf runner/android-out/channels
refuse "нет channels/" 'каталога ANDROID_OUTPUT_DIR/channels/ нет'
fresh_out
refuse "пустой channels/" 'нет ни одного .apk'

for name in hello-0.2.0_habr.apk hello-0.2.0-Habr.apk hello-0.1.0-habr.apk hello-0.2.0-.apk other-0.2.0-habr.apk hello-0.2.0-1habr.apk; do
  fresh_out && variant "runner/android-out/channels/$name" habr
  refuse "имя $name" 'имя должно быть hello-0.2.0-<канал>.apk'
done

fresh_out && variant runner/android-out/channels/hello-0.2.0-habr.apk habr other.p12
refuse "другой ключ" "подписан сертификатом $(tr -d ':' <<<"$other_cert" | tr '[:upper:]' '[:lower:]')"

fresh_out && variant runner/android-out/channels/hello-0.2.0-habr.apk habr app.p12 --v2-signing-enabled false --v3-signing-enabled false --min-sdk-version 21
# apksigner сам отвергает только v1 при targetSdk ≥ 30; при меньшем отвергнет проверка схемы — годится любой отказ.
if dist_step true; then bad "только v1: прошло"; else grep -Eq '::error::(apksigner: подпись вариант hello-0.2.0-habr.apk не прошла|вариант hello-0.2.0-habr.apk не подписан схемой v2/v3)' log && ok || bad "только v1: $(cat log)"; fi

fresh_out && cp base.unsigned.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "без подписи" 'apksigner: подпись вариант hello-0.2.0-habr.apk не прошла проверку'

fresh_out && unsigned_apk v7.apk 7 && sign v7.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "другой versionCode" "versionCode в вариант hello-0.2.0-habr.apk не 6"

fresh_out && unsigned_apk pkg.apk 6 com.example.other && sign pkg.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "другой пакет" "applicationId в вариант hello-0.2.0-habr.apk не com.auterva.hello"

fresh_out && unsigned_apk dbg.apk 6 com.auterva.hello true && sign dbg.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "debuggable" 'вариант hello-0.2.0-habr.apk собран как отладочный'

# Изменённый файл основного APK (тот же пакет и версия, другой index.html) и добавленный вне assets/.
fresh_out && rm -rf mod && mkdir -p mod/assets/web && echo '<p>evil</p>' > mod/assets/web/index.html && cp base.apk mod/u.apk \
  && (cd mod && zip -q -X -0 u.apk assets/web/index.html) && sign mod/u.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "изменён файл" 'изменён файл assets/web/index.html основного APK'
fresh_out && rm -rf mod && mkdir -p mod/lib && echo x > mod/lib/extra.so && cp base.apk mod/u.apk \
  && (cd mod && zip -q -X -0 u.apk lib/extra.so) && sign mod/u.apk runner/android-out/channels/hello-0.2.0-habr.apk
refuse "файл вне assets/" 'добавлен файл вне assets/: lib/extra.so'

fresh_out && variant runner/android-out/channels/hello-0.2.0-habr.apk habr && echo x > runner/android-out/channels/hello-0.2.0-habr.apk.idsig
refuse "посторонний файл" 'кроме .apk есть: hello-0.2.0-habr.apk.idsig'
fresh_out && variant runner/android-out/channels/hello-0.2.0-habr.apk habr && mkdir runner/android-out/channels/sub
refuse "подкаталог" 'кроме .apk есть: sub'

# Основной APK по-прежнему проверяется: подписан другим ключом — отказ и с входом, и без.
fresh_out && sign base.unsigned.apk runner/android-out/app-site-release.apk other.p12
if dist_step false; then bad "основной APK другим ключом прошёл"; else log_has '::error::APK подписан сертификатом' && ok || bad "основной другим ключом: $(cat log)"; fi

echo "channel-apks-test: прошло $pass, упало $failed"
(( failed == 0 ))
