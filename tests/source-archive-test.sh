#!/usr/bin/env bash
# ok и bad всегда возвращают 0, поэтому «условие && ok || bad» здесь — то же, что if-then-else.
# shellcheck disable=SC2015
# Тест шага «Архив исходников» в android-release.yml (PLG-115): git archive коммита выпуска вместе с подмодулями,
# включая вложенные. Берёт run шага из workflow и прогоняет его на временных репозиториях.
#
#   tests/source-archive-test.sh [.github/workflows/android-release.yml]
set -uo pipefail
wf="$(realpath "${1:-.github/workflows/android-release.yml}")"
step='Архив исходников'
if python3 -c 'import yaml' 2>/dev/null; then
  run="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["build"]["steps"] if s.get("name", "").startswith(sys.argv[2]))["run"])
' "$wf" "$step")"
else
  run="$(yq ".jobs.build.steps[] | select(.name | test(\"^$step\")) | .run" "$wf")"
fi
[[ "$run" == *"git archive"* ]] || { echo "Не нашёл шаг «$step» с git archive в $wf" >&2; exit 2; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/source-archive-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main
git config --global protocol.file.allow always   # подмодули из локальных папок
git config --global advice.detachedHead false

pass=0 failed=0
ok() { pass=$((pass + 1)); }
bad() { failed=$((failed + 1)); echo "FAIL: $1"; }

# Запуск шага: $1 — папка репозитория, $2 — GITHUB_REPOSITORY, $3 — версия, $4 — source-archive-script (пусто —
# встроенный архив). Код возврата шага.
step_run() {
  rm -rf "$tmp/runner" && mkdir -p "$tmp/runner"
  : > "$tmp/runner/output"
  (cd "$1" && GITHUB_REPOSITORY="$2" VERSION_NAME="$3" SOURCE_ARCHIVE_SCRIPT="${4:-}" RUNNER_TEMP="$tmp/runner" \
    GITHUB_OUTPUT="$tmp/runner/output" bash -e -c "$run") > "$tmp/runner/log" 2>&1
}
out() { sed -n "s/^$1=//p" "$tmp/runner/output"; }

# Три репозитория: app → lib (подмодуль) → deep (подмодуль внутри lib).
mk() { mkdir -p "$tmp/$1" && git -C "$tmp/$1" init -q && printf '%s\n' "$1" > "$tmp/$1/$1.txt" && git -C "$tmp/$1" add . \
  && git -C "$tmp/$1" commit -qm "$1"; }
mk deep
mk lib
git -C "$tmp/lib" submodule -q add "$tmp/deep" vendor/deep && git -C "$tmp/lib" commit -qm 'deep'
mk app
git -C "$tmp/app" submodule -q add "$tmp/lib" core/lib && git -C "$tmp/app" commit -qm 'lib'
git -C "$tmp/app" submodule -q update --init --recursive

# 1. Архив с подмодулями, имя и префикс из имени репозитория.
if step_run "$tmp/app" Auterva/famvpn-android 1.0.1; then ok; else bad "шаг упал: $(cat "$tmp/runner/log")"; fi
name="$(out name)"; file="$(out file)"
[[ "$name" == famvpn-android-1.0.1-source.tar.gz ]] && ok || bad "имя архива «$name»"
[[ -f "$file" && "$file" == */"$name" ]] && ok || bad "файл архива «$file»"
list="$(tar -tzf "$file" 2>/dev/null)"
for want in famvpn-android-1.0.1/app.txt famvpn-android-1.0.1/.gitmodules famvpn-android-1.0.1/core/lib/lib.txt \
  famvpn-android-1.0.1/core/lib/vendor/deep/deep.txt; do
  grep -qxF "$want" <<<"$list" && ok || bad "в архиве нет $want"
done
grep -qv '^famvpn-android-1\.0\.1/' <<<"$list" && bad "файлы вне префикса: $(grep -v '^famvpn-android-1\.0\.1/' <<<"$list" | head -3)" || ok
grep -qE '(^|/)\.git(/|$)' <<<"$list" && bad "в архиве есть .git" || ok
[[ "$(tar -xzOf "$file" famvpn-android-1.0.1/core/lib/vendor/deep/deep.txt)" == deep ]] && ok || bad "содержимое вложенного подмодуля"
first="$(sha256sum "$file" | awk '{print $1}')"

# 2. Повтор на том же коммите — тот же архив побайтно; незакоммиченное в архив не попадает.
echo changed > "$tmp/app/app.txt"
echo extra > "$tmp/app/untracked.txt"
if step_run "$tmp/app" Auterva/famvpn-android 1.0.1; then ok; else bad "повтор упал: $(cat "$tmp/runner/log")"; fi
[[ "$(sha256sum "$(out file)" | awk '{print $1}')" == "$first" ]] && ok || bad "архив не повторился побайтно"
[[ "$(tar -xzOf "$(out file)" famvpn-android-1.0.1/app.txt)" == app ]] && ok || bad "в архив попала незакоммиченная правка"
git -C "$tmp/app" checkout -q -- app.txt && rm "$tmp/app/untracked.txt"

# 3. Репозиторий без подмодулей; имя .github → github-….
mk plain
if step_run "$tmp/plain" Auterva/.github 0.1.7; then ok; else bad "без подмодулей упал: $(cat "$tmp/runner/log")"; fi
[[ "$(out name)" == github-0.1.7-source.tar.gz ]] && ok || bad "имя для .github «$(out name)»"
grep -qxF github-0.1.7/plain.txt <<<"$(tar -tzf "$(out file)")" && ok || bad "в архиве без подмодулей нет plain.txt"

# 4. Подмодуль не получен — ошибка, а не архив без него.
git clone -q "$tmp/app" "$tmp/app-noinit"
if step_run "$tmp/app-noinit" Auterva/famvpn-android 1.0.1; then bad "не получен подмодуль, а шаг прошёл"; else ok; fi
grep -q 'Подмодули не получены' "$tmp/runner/log" && ok || bad "нет понятной ошибки: $(cat "$tmp/runner/log")"

# 5. Подмодуль сдвинут с записанного коммита — ошибка.
echo moved > "$tmp/app/core/lib/lib.txt"
git -C "$tmp/app/core/lib" commit -qam moved
if step_run "$tmp/app" Auterva/famvpn-android 1.0.1; then bad "подмодуль не на записанном коммите, а шаг прошёл"; else ok; fi

# 6. Разные пути, совпадающие после замены «/» на «_» (a/b и a_b), — в архиве оба подмодуля целиком.
mk one
mk two
mk pair
git -C "$tmp/pair" submodule -q add "$tmp/one" a/b && git -C "$tmp/pair" submodule -q add "$tmp/two" a_b \
  && git -C "$tmp/pair" commit -qm 'a/b и a_b'
if step_run "$tmp/pair" Auterva/pair 2.0.0; then ok; else bad "a/b и a_b: шаг упал: $(cat "$tmp/runner/log")"; fi
[[ "$(tar -xzOf "$(out file)" pair-2.0.0/a/b/one.txt 2>/dev/null)" == one ]] && ok || bad "в архиве нет a/b/one.txt или он не тот"
[[ "$(tar -xzOf "$(out file)" pair-2.0.0/a_b/two.txt 2>/dev/null)" == two ]] && ok || bad "в архиве нет a_b/two.txt или он не тот"
grep -q 'подмодулей 2' "$tmp/runner/log" && ok || bad "в сводке не 2 подмодуля: $(cat "$tmp/runner/log")"

# 7. source-archive-script (FVP-49): архив строит скрипт приложения — из подмодуля только часть.
mk part
printf 'internal\n' > "$tmp/part/README.md" && git -C "$tmp/part" add . && git -C "$tmp/part" commit -qm readme
mk fork
mkdir -p "$tmp/fork/scripts"
cat > "$tmp/fork/scripts/src.sh" <<'SH'
#!/usr/bin/env bash
# Тестовый скрипт архива: $MODE — ok (как надо), name (не то имя), outside (файл вне префикса), git (.git), fail.
set -euo pipefail
v="$1" out="$2" p="fork-$1"
case "${MODE:-ok}" in
  fail) exit 3;;
  name) echo x > "$out/other.tar.gz"; exit 0;;
esac
git archive --format=tar --prefix="$p/" -o "$out/s.tar" HEAD
git -C vendor/part archive --format=tar --prefix="$p/vendor/part/" -o "$out/p.tar" HEAD -- part.txt
tar --concatenate -f "$out/s.tar" "$out/p.tar"
mkdir -p "$out/x/$p/.git" "$out/x/elsewhere"
case "${MODE:-ok}" in
  outside) echo x > "$out/x/elsewhere/f"; tar -rf "$out/s.tar" -C "$out/x" elsewhere/f;;
  git) echo x > "$out/x/$p/.git/config"; tar -rf "$out/s.tar" -C "$out/x" "$p/.git/config";;
esac
gzip -n -c "$out/s.tar" > "$out/$p-source.tar.gz"
rm -rf "$out/s.tar" "$out/p.tar" "$out/x"
SH
git -C "$tmp/fork" submodule -q add "$tmp/part" vendor/part && git -C "$tmp/fork" add . && git -C "$tmp/fork" commit -qm fork
if step_run "$tmp/fork" Auterva/fork 3.0.0 scripts/src.sh; then ok; else bad "скрипт архива: шаг упал: $(cat "$tmp/runner/log")"; fi
[[ "$(out name)" == fork-3.0.0-source.tar.gz ]] && ok || bad "скрипт архива: имя «$(out name)»"
list="$(tar -tzf "$(out file)" 2>/dev/null)"
grep -qxF fork-3.0.0/vendor/part/part.txt <<<"$list" && ok || bad "скрипт архива: нет части подмодуля"
grep -qxF fork-3.0.0/vendor/part/README.md <<<"$list" && bad "скрипт архива: подмодуль целиком, а не часть" || ok
grep -q 'Архив строит scripts/src.sh' "$tmp/runner/log" && ok || bad "скрипт архива: нет строки о скрипте"
for case in 'fail:упал' 'name:ровно fork-3.0.0-source' 'outside:вне fork-3.0.0/' 'git:есть .git'; do
  mode="${case%%:*}" want="${case#*:}"
  if MODE=$mode step_run "$tmp/fork" Auterva/fork 3.0.0 scripts/src.sh; then bad "скрипт архива, $mode: шаг прошёл"; else ok; fi
  grep -qF "$want" "$tmp/runner/log" && ok || bad "скрипт архива, $mode: нет ошибки «$want»: $(cat "$tmp/runner/log")"
done
if step_run "$tmp/fork" Auterva/fork 3.0.0 ../src.sh; then bad "скрипт архива с «..»: шаг прошёл"; else ok; fi
if step_run "$tmp/fork" Auterva/fork 3.0.0 scripts/none.sh; then bad "нет скрипта архива: шаг прошёл"; else ok; fi
git clone -q "$tmp/fork" "$tmp/fork-noinit"
if step_run "$tmp/fork-noinit" Auterva/fork 3.0.0 scripts/src.sh; then bad "скрипт архива без подмодуля: шаг прошёл"; else ok; fi
grep -q 'Подмодули не получены' "$tmp/runner/log" && ok || bad "скрипт архива без подмодуля: нет понятной ошибки"

# 8. private-submodules (FVP-49): из .gitmodules — только репозитории своей организации, без .git и «/» в конце.
if python3 -c 'import yaml' 2>/dev/null; then
  priv="$(python3 -I -c '
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(next(s for s in wf["jobs"]["build"]["steps"] if s.get("id") == "private")["run"])
' "$wf")"
else
  priv="$(yq '.jobs.build.steps[] | select(.id == "private") | .run' "$wf")"
fi
priv_run() {   # $1 — содержимое .gitmodules (пусто — файла нет); код возврата шага, выход — в $tmp/runner/output
  rm -rf "$tmp/priv" "$tmp/runner" && mkdir -p "$tmp/priv" "$tmp/runner" && : > "$tmp/runner/output"
  [[ -z "$1" ]] || printf '%s' "$1" > "$tmp/priv/.gitmodules"
  (cd "$tmp/priv" && GITHUB_REPOSITORY_OWNER=Auterva GITHUB_OUTPUT="$tmp/runner/output" bash -e -c "$priv") \
    > "$tmp/runner/log" 2>&1
}
mods='[submodule "clash"]
	path = core/clash
	url = https://github.com/MetaCubeX/mihomo
[submodule "dpich"]
	path = core/dpich
	url = https://github.com/Auterva/dpi-checkers
[submodule "two"]
	path = two
	url = https://github.com/Auterva/two.git
[submodule "lookalike"]
	path = lookalike
	url = https://github.com/AutervaX/evil
'
if priv_run "$mods"; then ok; else bad "private: шаг упал: $(cat "$tmp/runner/log")"; fi
[[ "$(out repositories)" == dpi-checkers,two ]] && ok || bad "private: repositories «$(out repositories)»"
if priv_run "$(head -3 <<<"$mods")"; then bad "private: без подмодулей организации шаг прошёл"; else ok; fi
grep -q 'нет подмодулей с адресом' "$tmp/runner/log" && ok || bad "private: нет понятной ошибки: $(cat "$tmp/runner/log")"
if priv_run ''; then bad "private: без .gitmodules шаг прошёл"; else ok; fi

echo "Проверка архива исходников: прошло $pass, упало $failed"
(( failed == 0 ))
