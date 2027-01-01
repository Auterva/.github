#!/usr/bin/env bash
# ok и bad всегда возвращают 0, поэтому «условие && ok || bad» здесь — то же, что if-then-else.
# shellcheck disable=SC2015
# Тест задачи app-distribution в android-release.yml (PLG-297): проверка параметров и загрузка APK в Firebase
# App Distribution. Берёт run шагов из workflow и прогоняет их с заглушкой curl, которая отвечает как REST API
# App Distribution (тело ответа, затем строка с HTTP-кодом — как curl -w '\n%{http_code}').
#
#   tests/app-distribution-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
step_script() { # имя шага → run
  if python3 -c 'import yaml' 2>/dev/null; then
    python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["app-distribution"]["steps"] if s.get("name", "") == sys.argv[2])["run"])
' "$wf" "$1"
  else
    yq ".jobs.\"app-distribution\".steps[] | select(.name == \"$1\") | .run" "$wf"
  fi
}
params="$(step_script 'Проверить параметры App Distribution')"
upload="$(step_script 'Загрузить APK в App Distribution')"
[[ "$params" == *firebase-app-id* && "$upload" == *releases:upload* ]] || { echo "Не нашёл шаги app-distribution в $wf" >&2; exit 2; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/app-distribution-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/work/dist"
printf 'apk\n' > "$tmp/work/dist/hello-0.2.0.apk"
(cd "$tmp/work/dist" && sha256sum hello-0.2.0.apk > SHA256SUMS.txt)
TOKEN_VALUE='ya29.test-token-value'

# Заглушка curl. Пишет вызов в $tmp/calls (метод, адрес, тело; аргументы — в $tmp/args), отвечает по STUB:
# ok — всё хорошо; upload403 — загрузка запрещена; rejected — операция с ошибкой; version — в сборке другая версия;
# pending — операция не завершается; distribute400 — группа не найдена; neterr — curl упал.
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
method=GET body='' url='' headers_file=''
printf '%s\n' "$*" >> "$STUB_DIR/args"
while (( $# )); do
  case "$1" in
    -X) method="$2"; shift ;;
    --data|--data-binary) body="$2"; shift ;;
    -H) [[ "$2" == @* ]] && headers_file="${2#@}"; shift ;;
    -w|--connect-timeout|--max-time|--retry) shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
printf '%s %s %s\n' "$method" "${url#https://firebaseappdistribution.googleapis.com}" "$body" >> "$STUB_DIR/calls"
[[ -n "$headers_file" ]] && cp "$headers_file" "$STUB_DIR/headers"
[[ "$STUB" == neterr ]] && exit 7
reply() { printf '%s\n%s' "$2" "$1"; }
release='{"name":"projects/123/apps/1:123:android:ab/releases/r1","displayVersion":"'"${STUB_DISPLAY:-0.2.0}"'","buildVersion":"6","firebaseConsoleUri":"https://console.firebase.google.com/r1","testingUri":"https://appdistribution.firebase.google.com/testerapps/r1"}'
case "$method $url" in
  "POST "*releases:upload)
    [[ "$STUB" == upload403 ]] && { reply 403 '{"error":{"code":403,"message":"The caller does not have permission"}}'; exit 0; }
    reply 200 '{"name":"projects/123/apps/1:123:android:ab/releases/-/operations/op1"}' ;;
  "GET "*operations/op1)
    n=$(( $(cat "$STUB_DIR/polls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB_DIR/polls"
    if [[ "$STUB" == pending || "$n" == 1 ]]; then reply 200 '{"name":"op1"}'; exit 0; fi
    [[ "$STUB" == rejected ]] && { reply 200 '{"name":"op1","done":true,"error":{"code":3,"message":"APK is invalid"}}'; exit 0; }
    reply 200 '{"name":"op1","done":true,"response":{"result":"RELEASE_CREATED","release":'"$release"'}}' ;;
  "PATCH "*"releases/r1?updateMask=release_notes.text") reply 200 "$release" ;;
  "POST "*"releases/r1:distribute")
    [[ "$STUB" == distribute400 ]] && { reply 400 '{"error":{"code":400,"message":"group not found: nobody"}}'; exit 0; }
    reply 200 '{}' ;;
  *) echo "curl-заглушка: неожиданный вызов $method $url" >&2; exit 99 ;;
esac
EOF
chmod +x "$tmp/bin/curl"

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

# Шаг проверки параметров: $1 — firebase-app-id, $2 — firebase-groups. Код — шага, лог — $tmp/log.
params_run() {
  rm -rf "$tmp/runner" && mkdir -p "$tmp/runner"
  : > "$tmp/runner/output"
  (cd "$tmp/work" && APP_ID="$1" FIREBASE_GROUPS="$2" APK_NAME=hello-0.2.0.apk GITHUB_OUTPUT="$tmp/runner/output" \
    bash -e -c "$params") > "$tmp/log" 2>&1
}
# Шаг загрузки: $1 — STUB, $2 — группы, $3 — заметка. Код — шага, лог — $tmp/log, выходы — $tmp/runner/output.
upload_run() {
  rm -rf "$tmp/runner" "$tmp/stub" && mkdir -p "$tmp/runner" "$tmp/stub"
  : > "$tmp/runner/output"; : > "$tmp/runner/summary"
  (cd "$tmp/work" && PATH="$tmp/bin:$PATH" STUB="$1" STUB_DIR="$tmp/stub" STUB_DISPLAY="${STUB_DISPLAY:-0.2.0}" \
    TOKEN="$TOKEN_VALUE" APP_ID=1:123:android:ab PROJECT_NUMBER=123 FIREBASE_GROUPS="$2" RELEASE_NOTES="$3" \
    APP_TITLE='Auterva Hello' APK_NAME=hello-0.2.0.apk VERSION_NAME=0.2.0 VERSION_CODE=6 POLL_SECONDS=0 POLL_TRIES=5 \
    GITHUB_REPOSITORY=Auterva/hello GITHUB_SHA=0123456789abcdef RUNNER_TEMP="$tmp/runner" \
    GITHUB_OUTPUT="$tmp/runner/output" GITHUB_STEP_SUMMARY="$tmp/runner/summary" bash -e -c "$upload") > "$tmp/log" 2>&1
}

# --- Проверка параметров ---
params_run 1:918538791425:android:8e27ba47aaf830e3b6ee00 owner \
  && grep -qx 'project-number=918538791425' "$tmp/runner/output" && grep -qx 'groups=owner' "$tmp/runner/output" \
  && ok || { bad "годные параметры не прошли"; cat "$tmp/log"; }
params_run 1:123:android:ab ' owner, qa-team ' && grep -qx 'groups=owner,qa-team' "$tmp/runner/output" \
  && ok || { bad "группы с пробелами не нормализованы"; cat "$tmp/log"; }
params_run 1:123:android:ab '' && grep -qx 'groups=' "$tmp/runner/output" && grep -q 'только загрузка' "$tmp/log" \
  && ok || { bad "пустые группы — только загрузка"; cat "$tmp/log"; }
for id in '1:123:ios:ab' 'com.auterva.hello' '1:abc:android:ab' '1:123:android:AB;rm'; do
  ! params_run "$id" owner && grep -q '::error::firebase-app-id' "$tmp/log" && ok || bad "App ID «$id» принят"
done
for groups in 'Owner' 'owner;x' 'a,,b'; do
  ! params_run 1:123:android:ab "$groups" && grep -q '::error::firebase-groups' "$tmp/log" && ok || bad "группы «$groups» приняты"
done
cp "$tmp/work/dist/SHA256SUMS.txt" "$tmp/sums"
echo "0000000000000000000000000000000000000000000000000000000000000000  hello-0.2.0.apk" > "$tmp/work/dist/SHA256SUMS.txt"
! params_run 1:123:android:ab owner && grep -q 'Суммы файлов не сошлись' "$tmp/log" && ok || bad "чужая сумма не остановила"
cp "$tmp/sums" "$tmp/work/dist/SHA256SUMS.txt"

# --- Загрузка: всё хорошо ---
if upload_run ok owner 'PLG-297: проверка шаблона'; then
  ok
  calls="$(cat "$tmp/stub/calls")"
  [[ "$(head -1 <<<"$calls")" == "POST /upload/v1/projects/123/apps/1:123:android:ab/releases:upload @dist/hello-0.2.0.apk" ]] \
    && ok || bad "загрузка не тем запросом: $(head -1 <<<"$calls")"
  [[ "$(grep -c '^GET .*operations/op1' <<<"$calls")" == 2 ]] && ok || bad "операция опрошена не дважды"
  grep -q '^PATCH /v1/projects/123/apps/1:123:android:ab/releases/r1?updateMask=release_notes.text ' <<<"$calls" \
    && ok || bad "заметка не записана"
  notes="$(grep '^PATCH ' <<<"$calls" | sed 's/^[^{]*//' | jq -r .releaseNotes.text)"
  [[ "$notes" == $'Auterva Hello 0.2.0 (6)\nPLG-297: проверка шаблона\nAuterva/hello@0123456' ]] \
    && ok || bad "заметка не та: $notes"
  [[ "$(grep '^POST .*:distribute' <<<"$calls" | sed 's/^[^{]*//' | jq -c .groupAliases)" == '["owner"]' ]] \
    && ok || bad "рассылка не группе owner"
  grep -qx 'console-url=https://console.firebase.google.com/r1' "$tmp/runner/output" \
    && grep -qx 'testing-url=https://appdistribution.firebase.google.com/testerapps/r1' "$tmp/runner/output" \
    && ok || bad "выходы не записаны: $(cat "$tmp/runner/output")"
  grep -q 'разослана группам: owner' "$tmp/runner/summary" && ok || bad "итог не в summary"
  # Токен — только в файле заголовков, не в аргументах; файл после шага удалён.
  grep -q "$TOKEN_VALUE" "$tmp/stub/args" && bad "токен в аргументах curl" || ok
  grep -qx "Authorization: Bearer $TOKEN_VALUE" "$tmp/stub/headers" && ok || bad "токена нет в файле заголовков"
  [[ ! -e "$tmp/runner/app-distribution.headers" ]] && ok || bad "файл заголовков с токеном не удалён"
else
  bad "годная загрузка упала"; cat "$tmp/log"
fi

# Несколько групп, без заметки.
upload_run ok 'owner,qa' '' \
  && [[ "$(grep '^POST .*:distribute' "$tmp/stub/calls" | sed 's/^[^{]*//' | jq -c .groupAliases)" == '["owner","qa"]' ]] \
  && [[ "$(grep '^PATCH ' "$tmp/stub/calls" | sed 's/^[^{]*//' | jq -r .releaseNotes.text)" == $'Auterva Hello 0.2.0 (6)\nAuterva/hello@0123456' ]] \
  && ok || { bad "две группы без заметки"; cat "$tmp/log"; }

# Без групп — только загрузка, рассылки нет.
upload_run ok '' '' && ! grep -q ':distribute' "$tmp/stub/calls" && grep -q 'без рассылки' "$tmp/log" \
  && ok || { bad "без групп была рассылка"; cat "$tmp/log"; }

# --- Отказы ---
! upload_run upload403 owner '' && grep -q '::error::App Distribution: POST .*releases:upload → HTTP 403: The caller does not have permission' "$tmp/log" \
  && [[ ! -e "$tmp/runner/app-distribution.headers" ]] && ok || { bad "403 на загрузке не остановил"; cat "$tmp/log"; }
! upload_run rejected owner '' && grep -q '::error::App Distribution отклонил APK: APK is invalid' "$tmp/log" \
  && ! grep -q ':distribute' "$tmp/stub/calls" && ok || { bad "ошибка операции не остановила"; cat "$tmp/log"; }
! STUB_DISPLAY=0.1.9 upload_run version owner '' && grep -q '::error::В App Distribution сборка 0.1.9 (6), а выпускается 0.2.0 (6)' "$tmp/log" \
  && ! grep -q ':distribute' "$tmp/stub/calls" && ok || { bad "другая версия не остановила"; cat "$tmp/log"; }
! upload_run pending owner '' && grep -q '::error::App Distribution не обработал APK' "$tmp/log" \
  && [[ "$(grep -c '^GET ' "$tmp/stub/calls")" == 5 ]] && ok || { bad "вечная операция не остановила"; cat "$tmp/log"; }
! upload_run distribute400 nobody '' && grep -q '::error::App Distribution: POST .*:distribute → HTTP 400: group not found: nobody' "$tmp/log" \
  && ! grep -q '^console-url=' "$tmp/runner/output" && ok || { bad "400 на рассылке не остановил"; cat "$tmp/log"; }
! upload_run neterr owner '' && grep -q '::error::App Distribution: POST .*releases:upload — сбой сети или curl' "$tmp/log" \
  && ok || { bad "сбой curl не остановил"; cat "$tmp/log"; }

echo "app-distribution: $pass ok, $failed fail"
(( failed == 0 ))
