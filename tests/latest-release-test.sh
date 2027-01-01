#!/usr/bin/env bash
# ok и bad всегда возвращают 0, поэтому «условие && ok || bad» здесь — то же, что if-then-else.
# shellcheck disable=SC2015
# Тест шага «Проверить, что версия новая» в android-release.yml (PLG-116): последний релиз и рост versionCode.
# Берёт run шага из workflow и прогоняет его с заглушкой gh, которая отвечает как настоящий gh 2.x: при 404
# код 1, тело ответа JSON — в stdout, «gh: Not Found (HTTP 404)» — в stderr.
#
#   tests/latest-release-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
step='Проверить, что версия новая'
if python3 -c 'import yaml' 2>/dev/null; then
  run="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["publish"]["steps"] if s.get("name", "") == sys.argv[2])["run"])
' "$wf" "$step")"
else
  run="$(yq ".jobs.publish.steps[] | select(.name == \"$step\") | .run" "$wf")"
fi
[[ "$run" == *"releases/latest"* ]] || { echo "Не нашёл шаг «$step» с releases/latest в $wf" >&2; exit 2; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/latest-release-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/work/dist"
printf 'apk\n' > "$tmp/work/dist/hello-0.2.0.apk"
(cd "$tmp/work/dist" && sha256sum hello-0.2.0.apk > SHA256SUMS.txt)

# Заглушка gh. STUB_EXISTS=1 — релиз версии уже есть; STUB_API: тег, 404 или 500; STUB_PREV — versionCode в
# <app>-site-update.json последнего релиза (пусто — файла нет).
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "release view") [[ "${STUB_EXISTS:-0}" == 1 ]] && exit 0 || { echo 'release not found' >&2; exit 1; } ;;
  "api "*)
    case "$STUB_API" in
      404) echo '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/releases/releases#get-the-latest-release","status":"404"}'
           echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
      500) echo '{"message":"Server Error"}'; echo 'gh: Server Error (HTTP 500)' >&2; exit 1 ;;
      *) echo "$STUB_API" ;;
    esac ;;
  "release download")
    [[ -n "${STUB_PREV:-}" ]] || { echo 'no assets match the file pattern' >&2; exit 1; }
    while (( $# )); do [[ "$1" == --dir ]] && dir="$2"; shift; done
    printf '{"versionCode":%s}\n' "$STUB_PREV" > "$dir/hello-site-update.json" ;;
  *) echo "gh-заглушка: неожиданный вызов $*" >&2; exit 99 ;;
esac
EOF
chmod +x "$tmp/bin/gh"

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

# Запуск шага: $1 — STUB_API, $2 — STUB_PREV, $3 — STUB_EXISTS. Лог — в $tmp/log, код возврата — шага.
step_run() {
  rm -rf "$tmp/runner" && mkdir -p "$tmp/runner"
  (cd "$tmp/work" && PATH="$tmp/bin:$PATH" STUB_API="$1" STUB_PREV="$2" STUB_EXISTS="${3:-0}" \
    RELEASE_REPOSITORY=Auterva/hello-releases APP_NAME=hello VERSION_NAME=0.2.0 VERSION_CODE="${VC:-6}" \
    RUNNER_TEMP="$tmp/runner" bash -e -c "$run") > "$tmp/log" 2>&1
}
log_has() { grep -qF -- "$1" "$tmp/log"; }

# 1. Релизов нет (404): «это первый», без предупреждения и без JSON ответа в логе.
if step_run 404 ''; then ok; else bad "404: шаг упал: $(cat "$tmp/log")"; fi
log_has 'Релизов ещё нет — это первый.' && ok || bad "404: нет строки «Релизов ещё нет»: $(cat "$tmp/log")"
log_has '::warning::' && bad "404: лишнее предупреждение: $(cat "$tmp/log")" || ok
log_has 'Not Found' && bad "404: в логе тело ответа: $(cat "$tmp/log")" || ok

# 2. Последний релиз с site-update.json, versionCode растёт.
if step_run v0.1.0 5; then ok; else bad "рост: шаг упал: $(cat "$tmp/log")"; fi
log_has 'Последний релиз v0.1.0, versionCode 5 → 6' && ok || bad "рост: нет строки о версиях: $(cat "$tmp/log")"

# 3. versionCode не вырос — стоп.
if step_run v0.1.0 6; then bad "тот же versionCode прошёл"; else ok; fi
log_has '::error::versionCode 6 не больше' && ok || bad "тот же versionCode: нет ошибки: $(cat "$tmp/log")"

# 4. У последнего релиза нет site-update.json — предупреждение (честное) и успех.
if step_run v0.1.0 ''; then ok; else bad "без json: шаг упал: $(cat "$tmp/log")"; fi
log_has '::warning::У последнего релиза v0.1.0 нет hello-site-update.json' && ok || bad "без json: нет предупреждения: $(cat "$tmp/log")"

# 5. API ответил не 404 (сбой) — стоп, а не «это первый».
if step_run 500 ''; then bad "ошибка API 500 прошла: $(cat "$tmp/log")"; else ok; fi
log_has '::error::Не удалось узнать последний релиз Auterva/hello-releases' && ok || bad "500: нет ошибки: $(cat "$tmp/log")"
log_has 'Релизов ещё нет' && bad "500: принято за первый релиз" || ok

# 6. Релиз этой версии уже есть — стоп.
if step_run 404 '' 1; then bad "повтор версии прошёл"; else ok; fi
log_has '::error::Релиз v0.2.0 уже есть' && ok || bad "повтор версии: нет ошибки: $(cat "$tmp/log")"

# 7. Последний релиз со старой формулой versionCode (MAJOR*10000 + MINOR*100 + PATCH), новый — по новой (PLG-304):
# FamVPN v1.0.2 → 10002, кандидат 1.0.3-rc.1 → 1000301; Dostato 0.1.0 → 100, 0.1.1-rc.1 → 10101.
if VC=1000301 step_run v1.0.2 10002; then ok; else bad "старая формула FamVPN: шаг упал: $(cat "$tmp/log")"; fi
log_has 'Последний релиз v1.0.2, versionCode 10002 → 1000301' && ok || bad "старая формула FamVPN: нет строки о версиях: $(cat "$tmp/log")"
if VC=10101 step_run v0.1.0 100; then ok; else bad "старая формула Dostato: шаг упал: $(cat "$tmp/log")"; fi

echo "latest-release-test: прошло $pass, упало $failed"
(( failed == 0 ))
