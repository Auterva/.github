#!/usr/bin/env bash
# Создать ключ подписи Android-приложения Auterva, сохранить его в KeePass и (по желанию) в секреты GitHub Actions.
#
#   scripts/new-android-keystore.sh <app> [owner/repo]
#
#   <app>        короткое имя приложения (dostato) — alias ключа и имя записи KeePass android/<app>/signing-key
#   owner/repo   если указан — записать секреты ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS
#                в этот репозиторий (нужен gh с правом на репозиторий)
#
# Переменные: KDBX — база KeePass (по умолчанию ~/OneDrive/keebase.kdbx).
# Пароль базы KeePass спрашивается один раз (или берётся из stdin, если он не терминал).
# Ключ: PKCS12, RSA 4096, срок 10000 дней (~27 лет). Файл keystore после записи в KeePass удаляется с диска.
set -euo pipefail

app="${1:-}"
repo="${2:-}"
kdbx="${KDBX:-$HOME/OneDrive/keebase.kdbx}"
entry="android/$app/signing-key"

[[ "$app" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] || { echo "Использование: $0 <app> [owner/repo]" >&2; exit 2; }
[[ -z "$repo" || "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || { echo "owner/repo «$repo» не в формате owner/name" >&2; exit 2; }
[[ -f "$kdbx" ]] || { echo "Нет базы KeePass: $kdbx" >&2; exit 1; }
command -v keepassxc-cli >/dev/null || { echo "Нужен keepassxc-cli" >&2; exit 1; }

workdir="$(mktemp -d)"
chmod 700 "$workdir"
trap 'rm -rf "$workdir"' EXIT
keystore="$workdir/$app.keystore"

keytool_run() {
  if command -v keytool >/dev/null; then
    keytool "$@"
  else
    command -v docker >/dev/null || { echo "Нужен keytool (JDK) или docker" >&2; exit 1; }
    docker run --rm -i -u "$(id -u):$(id -g)" -v "$workdir:$workdir" -w "$workdir" eclipse-temurin:21-jre keytool "$@"
  fi
}

if [[ -t 0 ]]; then
  read -rs -p "Пароль базы KeePass $kdbx: " kp_password; echo
else
  IFS= read -r kp_password
fi
kpx() { local cmd="$1"; shift; printf '%s\n' "$kp_password" | keepassxc-cli "$cmd" -q "$kdbx" "$@"; }

kpx ls "android" >/dev/null 2>&1 || kpx mkdir "android" >/dev/null
kpx ls "android/$app" >/dev/null 2>&1 || kpx mkdir "android/$app" >/dev/null
if kpx show "$entry" >/dev/null 2>&1; then
  echo "Запись $entry уже есть в $kdbx — второй ключ для того же приложения не создаю." >&2
  exit 1
fi

password="$(openssl rand -base64 30 | tr -d '/+=' | cut -c1-36)"
(( ${#password} >= 30 )) || { echo "Не удалось сгенерировать пароль" >&2; exit 1; }

echo "Создаю ключ (RSA 4096, 10000 дней)…"
keytool_run -genkeypair -noprompt -storetype PKCS12 -keystore "$keystore" -alias "$app" \
  -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 10000 \
  -dname "CN=Auterva, O=Auterva" -storepass "$password" -keypass "$password" >/dev/null 2>&1
listing="$(keytool_run -list -v -keystore "$keystore" -storepass "$password" -alias "$app")"
fingerprint="$(grep -m1 -E '^\s*SHA256:' <<<"$listing" | sed -E 's/^\s*SHA256:\s*//')"
[[ "$fingerprint" =~ ^([0-9A-F]{2}:){31}[0-9A-F]{2}$ ]] || { echo "Не удалось прочитать отпечаток" >&2; exit 1; }

echo "KeePass: создаю запись $entry"
printf '%s\n%s\n' "$kp_password" "$password" | keepassxc-cli add -q "$kdbx" "$entry" --username "$app" --password-prompt \
  --notes "Ключ подписи Android $app (PKCS12, RSA 4096, alias $app). SHA-256: $fingerprint. Создан $(date -u +%F) скриптом Auterva/.github/scripts/new-android-keystore.sh" >/dev/null
[[ "$(kpx show -s -a Password "$entry")" == "$password" ]] || { echo "Пароль в KeePass не совпал с паролем ключа" >&2; exit 1; }

echo "KeePass: вкладываю keystore в запись"
kpx attachment-import "$entry" "$app.keystore" "$keystore" >/dev/null
kpx attachment-export "$entry" "$app.keystore" "$workdir/check.keystore" >/dev/null
[[ "$(sha256sum < "$workdir/check.keystore")" == "$(sha256sum < "$keystore")" ]] \
  || { echo "Вложение в KeePass не совпало с keystore — файл не удаляю: $keystore" >&2; trap - EXIT; exit 1; }

if [[ -n "$repo" ]]; then
  base64 -w0 "$keystore" | gh secret set ANDROID_KEYSTORE_BASE64 --repo "$repo"
  printf '%s' "$password" | gh secret set ANDROID_KEYSTORE_PASSWORD --repo "$repo"
  printf '%s' "$app" | gh secret set ANDROID_KEY_ALIAS --repo "$repo"
  echo "Секреты Actions записаны в $repo"
fi

echo
echo "Готово. Ключ: KeePass $kdbx → $entry (вложение $app.keystore, пароль в записи)."
echo "SHA-256 сертификата (публиковать в README релизов и на сайте, передать в cert-sha256):"
echo "$fingerprint"
