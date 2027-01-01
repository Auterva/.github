#!/usr/bin/env bash
# ok и bad всегда возвращают 0, поэтому «условие && ok || bad» здесь — то же, что if-then-else.
# shellcheck disable=SC2015
# Тест шага «Проверить параметры и версию» (id: version) в android-release.yml (PLG-304, AUT-27): versionCode при
# version-code: 0 — MAJOR*1000000 + MINOR*10000 + PATCH*100 + S, S = N у кандидата -<метка>.N (1…98), 99 у выпуска;
# границы — понятная ошибка «задайте version-code явно»; явный version-code берётся как есть.
#
#   tests/version-code-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
if python3 -c 'import yaml' 2>/dev/null; then
  run="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["build"]["steps"] if s.get("id") == "version")["run"])
' "$wf")"
else
  run="$(yq '.jobs.build.steps[] | select(.id == "version") | .run' "$wf")"
fi
[[ "$run" == *"version_code"* ]] || { echo "Не нашёл шаг id: version с version_code в $wf" >&2; exit 2; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/version-code-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/work/scripts"
printf '#!/bin/sh\n' > "$tmp/work/scripts/build-android.sh"

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

# Запуск шага: $1 — version-name, $2 — version-code (по умолчанию 0). Лог — в $tmp/log, выходы — в $tmp/out.
step_run() {
  : > "$tmp/out"
  (cd "$tmp/work" && APP_NAME=hello APPLICATION_ID=com.auterva.hello INPUT_VERSION_NAME="$1" \
    INPUT_VERSION_CODE="${2:-0}" INPUT_CERT_SHA256="$(printf 'AB%.0s' {1..32})" INPUT_UPLOAD_CERT_SHA256='' \
    WORKING_DIRECTORY=. BUILD_SCRIPT=scripts/build-android.sh SOURCE_ARCHIVE=false SOURCE_ARCHIVE_SCRIPT='' \
    GITHUB_REF_TYPE=branch GITHUB_REF_NAME=main GITHUB_OUTPUT="$tmp/out" bash -e -c "$run") > "$tmp/log" 2>&1
}
code() { sed -n 's/^version-code=//p' "$tmp/out"; }

# Вычисление: version-name → versionCode.
want_code() { # version-name ожидаемый-код [version-code]
  if step_run "$1" "${3:-0}"; then
    [[ "$(code)" == "$2" ]] && ok || bad "$1: versionCode «$(code)», ожидалось $2"
  else
    bad "$1: шаг упал: $(cat "$tmp/log")"
  fi
}
want_code 1.2.3-rc.1 1020301
want_code 1.2.3-rc.2 1020302
want_code 1.2.3 1020399
want_code 0.1.0-dev.9 10009
want_code 0.1.0 10099
want_code 0.1.23-upload.1 12301
want_code 1.0.3 1000399
want_code 0.0.0 99
want_code 1.2.3-rc.98 1020398
want_code 2099.99.99 2099999999
want_code 10.0.0-beta.12 10000012
# Явный version-code не пересчитывается, даже если формула бы отказала.
want_code 1.100.0 5 5
want_code 1.2.3-rc.99 1020400 1020400

# Границы и чужие суффиксы — ошибка с подсказкой задать version-code явно.
want_fail() { # version-name что-в-ошибке
  if step_run "$1"; then
    bad "$1: прошло с versionCode «$(code)», ждали ошибку"
  else
    grep -qF -- '::error::' "$tmp/log" && grep -qF -- 'задайте version-code явно' "$tmp/log" && grep -qF -- "$2" "$tmp/log" \
      && ok || bad "$1: нет понятной ошибки со словами «$2»: $(cat "$tmp/log")"
  fi
}
want_fail 1.100.0 'MINOR и PATCH'
want_fail 1.0.100 'MINOR и PATCH'
want_fail 1.0.99999999999999999999 'MINOR и PATCH'
want_fail 2100.0.0 'MAJOR'
want_fail 99999999999999999999.0.0 'MAJOR'
want_fail 1.2.3-rc.99 'N от 1 до 98'
want_fail 1.2.3-rc.100 'N от 1 до 98'
want_fail 1.2.3-rc.0 'N от 1 до 98'
want_fail 1.2.3-rc.01 'N от 1 до 98'
want_fail 1.2.3-rc 'N от 1 до 98'
want_fail 1.2.3-rc.1.2 'N от 1 до 98'
want_fail 1.2.3-beta1 'N от 1 до 98'
want_fail 1.2.3-1 'N от 1 до 98'
want_fail 1.2.3-upload 'N от 1 до 98'

# Кандидат и выпуск одной версии — разные коды, и порядок верный: rc.1 < rc.2 < выпуск < следующий PATCH.
prev=0
for v in 1.2.3-rc.1 1.2.3-rc.2 1.2.3-rc.98 1.2.3 1.2.4-rc.1 1.2.4 1.3.0-rc.1 2.0.0; do
  step_run "$v" || { bad "$v: шаг упал"; continue; }
  (( $(code) > prev )) && ok || bad "$v: versionCode $(code) не больше предыдущего $prev"
  prev="$(code)"
done

# Переход со старой формулы (MAJOR*10000 + MINOR*100 + PATCH) — новые коды больше старых той же и прошлых версий.
for v in 0.1.0 0.1.0-dev.1 1.0.2 1.0.3-rc.1 0.9.99; do
  core="${v%%-*}"; IFS=. read -r a b c <<<"$core"
  old=$(( a * 10000 + b * 100 + c ))
  step_run "$v" || { bad "$v: шаг упал"; continue; }
  (( $(code) > old )) && ok || bad "$v: новый versionCode $(code) не больше старого $old"
done
# Выпущенные коды: Dostato 0.1.0 → 100, FamVPN v1.0.2 → 10002 и запасной 211039 в build.gradle.kts.
step_run 0.1.0-dev.1 && (( $(code) > 100 )) && ok || bad "0.1.0-dev.1: $(code) не больше 100 (Dostato)"
step_run 1.0.3-rc.1 && (( $(code) > 211039 )) && ok || bad "1.0.3-rc.1: $(code) не больше 211039 (FamVPN)"

echo "version-code: $pass ok, $failed fail"
(( failed == 0 ))
