#!/usr/bin/env bash
# Тест проверки alias в android-release.yml (PLG-114): GitHub маскирует секрет ANDROID_KEY_ALIAS во всех
# выходах, поэтому alias не должен входить в имя APK, имя артефакта, версию, отпечаток и ссылку на релиз.
# Берёт run шага «Разложить keystore…» до «umask 077» и прогоняет его на наборе случаев.
#
#   tests/alias-guard-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="${1:-.github/workflows/android-release.yml}"
step='Разложить keystore'
if python3 -c 'import yaml' 2>/dev/null; then
  run="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["build"]["steps"] if s.get("name", "").startswith(sys.argv[2]))["run"])
' "$wf" "$step")"
else
  run="$(yq ".jobs.build.steps[] | select(.name | test(\"^$step\")) | .run" "$wf")"
fi
[[ "$run" == *"umask 077"* ]] || { echo "Не нашёл шаг «$step» с umask 077 в $wf" >&2; exit 2; }
guard="${run%%umask 077*}"

pass=0 failed=0
check() { # ожидание alias app версия versionCode отпечаток репозиторий-релизов
  local want="$1"; shift
  local got=ok
  ANDROID_KEY_ALIAS="$1" APP_NAME="$2" VERSION_NAME="$3" VERSION_CODE="$4" EXPECTED_CERT="$5" RELEASE_REPOSITORY="$6" \
    bash -c "$guard" >/dev/null 2>&1 || got=fail
  if [[ "$got" == "$want" ]]; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: ждали $want, вышло $got: alias «$1», app «$2»"
  fi
}

c=0D:7B:A9:23:F0:AB:CC:AE:33:57:51:08:7B:0E:9B:1A:AD:08:D0:90:3E:6F:99:A7:42:62:28:1A:EA:1B:5A:B2
check fail famvpn              famvpn  1.0.1 10001 "$c" Auterva/famvpn-releases   # FVP-5: alias = имя приложения
check fail dostato             dostato 1.0.0 10000 "$c" Auterva/dostato-releases
check fail hello               hello   0.1.7 107   "$c" Auterva/.github
check fail android             hello   0.1.7 107   "$c" Auterva/.github           # входит в artifact-name
check fail releases            dostato 1.0.0 10000 "$c" Auterva/dostato-releases  # входит в release-url
check fail 7B                  hello   0.1.7 107   "$c" Auterva/.github           # входит в отпечаток
check fail ""                  hello   0.1.7 107   "$c" Auterva/.github           # пустой
check ok   famvpn-release-key  famvpn  1.0.1 10001 "$c" Auterva/famvpn-releases
check ok   dostato-release-key dostato 1.0.0 10000 "$c" Auterva/dostato-releases
check ok   hello-release-key   hello   0.1.7 107   "$c" Auterva/.github
echo "Проверка alias: прошло $pass, упало $failed"
(( failed == 0 ))
