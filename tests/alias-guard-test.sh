#!/usr/bin/env bash
# Тест проверок до сборки в android-release.yml — run шага «Разложить keystore…» до «umask 077»:
# - alias (PLG-114): GitHub маскирует секреты ANDROID_KEY_ALIAS и ANDROID_UPLOAD_KEY_ALIAS во всех выходах,
#   поэтому alias не должен входить в имя APK, имя артефакта, версию, отпечатки и ссылку на релиз;
# - режим ключа загрузки (PLG-61): задан upload-cert-sha256 — секреты ключа загрузки обязательны;
#   не задан — секреты ключа загрузки не мешают (предупреждение), поведение прежнее.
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
  # Ключ загрузки — из переменных UPLOAD_CERT, UPLOAD_KEYSTORE_BASE64, ANDROID_UPLOAD_KEYSTORE_PASSWORD,
  # ANDROID_UPLOAD_KEY_ALIAS (по умолчанию пусто: как у приложения без ключа загрузки).
  local want="$1"; shift
  local got=ok log
  log="$(ANDROID_KEY_ALIAS="$1" APP_NAME="$2" VERSION_NAME="$3" VERSION_CODE="$4" EXPECTED_CERT="$5" RELEASE_REPOSITORY="$6" \
    UPLOAD_CERT="${UPLOAD_CERT:-}" UPLOAD_KEYSTORE_BASE64="${UPLOAD_KEYSTORE_BASE64:-}" \
    ANDROID_UPLOAD_KEYSTORE_PASSWORD="${ANDROID_UPLOAD_KEYSTORE_PASSWORD:-}" ANDROID_UPLOAD_KEY_ALIAS="${ANDROID_UPLOAD_KEY_ALIAS:-}" \
    bash -c "$guard" 2>&1)" || got=fail
  [[ "$got" == ok && "$log" == *"::warning::"* ]] && got=warn
  if [[ "$got" == "$want" ]]; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    echo "FAIL: ждали $want, вышло $got: alias «$1», app «$2», upload-cert «${UPLOAD_CERT:-}», upload alias «${ANDROID_UPLOAD_KEY_ALIAS:-}»"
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

# Ключ загрузки Google Play (PLG-61).
u=5F:1E:2D:3C:4B:5A:69:78:87:96:A5:B4:C3:D2:E1:F0:0F:1E:2D:3C:4B:5A:69:78:87:96:A5:B4:C3:D2:E1:F0
up_ok() { UPLOAD_CERT="$u" UPLOAD_KEYSTORE_BASE64=AAAA ANDROID_UPLOAD_KEYSTORE_PASSWORD=p ANDROID_UPLOAD_KEY_ALIAS="${UP_ALIAS:-hello-upload-key}" check "$@"; }
up_ok ok hello-release-key hello 0.1.7 107 "$c" Auterva/.github                                   # полный набор
UP_ALIAS=hello up_ok fail hello-release-key hello 0.1.7 107 "$c" Auterva/.github                   # alias загрузки = имя приложения
UP_ALIAS=upload up_ok fail hello-release-key hello 0.1.7-upload 107 "$c" Auterva/.github           # alias загрузки входит в версию
UP_ALIAS=5F:1E up_ok fail hello-release-key hello 0.1.7 107 "$c" Auterva/.github                   # alias загрузки входит в отпечаток загрузки
UPLOAD_CERT="$u" check fail hello-release-key hello 0.1.7 107 "$c" Auterva/.github                 # вход есть, секретов нет
UPLOAD_CERT="$u" UPLOAD_KEYSTORE_BASE64=AAAA ANDROID_UPLOAD_KEYSTORE_PASSWORD=p \
  check fail hello-release-key hello 0.1.7 107 "$c" Auterva/.github                               # нет alias ключа загрузки
UPLOAD_CERT="$u" UPLOAD_KEYSTORE_BASE64=AAAA ANDROID_UPLOAD_KEY_ALIAS=hello-upload-key \
  check fail hello-release-key hello 0.1.7 107 "$c" Auterva/.github                               # нет пароля ключа загрузки
UPLOAD_KEYSTORE_BASE64=AAAA ANDROID_UPLOAD_KEYSTORE_PASSWORD=p ANDROID_UPLOAD_KEY_ALIAS=hello-upload-key \
  check warn hello-release-key hello 0.1.7 107 "$c" Auterva/.github                               # секреты есть, входа нет — как раньше
ANDROID_UPLOAD_KEY_ALIAS=hello \
  check warn hello-release-key hello 0.1.7 107 "$c" Auterva/.github                               # без входа alias загрузки не проверяется
echo "Проверка ключей до сборки: прошло $pass, упало $failed"
(( failed == 0 ))
