#!/usr/bin/env bash
# Создать ключ подписи Android-приложения Auterva (или ключ загрузки Google Play), сохранить его в базу
# секретов агентов (ahq-secret) и (по желанию) в секреты GitHub Actions.
#
#   scripts/new-android-keystore.sh [--upload] <app> [owner/repo]
#
#   --upload     ключ загрузки AAB в Google Play (upload key, PLG-61), а не ключ приложения: запись
#                Android/<app>-upload-key, alias <app>-upload-key, секреты ANDROID_UPLOAD_*; отпечаток передаётся
#                во вход upload-cert-sha256 общего workflow и регистрируется в Play Console как сертификат загрузки
#   <app>        короткое имя приложения (dostato) — запись Android/<app>-signing-key, alias ключа <app>-release-key
#                (alias не равен имени приложения: GitHub маскирует секрет ANDROID_KEY_ALIAS во всех выводах, FVP-5)
#   owner/repo   если указан — записать секреты ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS
#                (с --upload — ANDROID_UPLOAD_KEYSTORE_BASE64, ANDROID_UPLOAD_KEYSTORE_PASSWORD, ANDROID_UPLOAD_KEY_ALIAS)
#                в этот репозиторий (нужен gh с правом на репозиторий)
#
# Ключ и пароль хранятся в базе KeePass агентов через команду ahq-secret (~/OneDrive/auterva-agents.kdbx,
# открывается файлом-ключом без пароля; AHQ_SECRET_DB / AHQ_SECRET_KEY — другая база, например для проверки).
# Ключ: PKCS12, RSA 4096, срок 10000 дней (~27 лет). Файл keystore после записи в базу удаляется с диска.
# Пароль нигде не печатается: только отпечаток сертификата.
set -euo pipefail

upload=false
if [[ "${1:-}" == --upload ]]; then upload=true; shift; fi
app="${1:-}"
repo="${2:-}"
if $upload; then
  entry="Android/$app-upload-key"
  alias="$app-upload-key"
  file="$app-upload.keystore"
  secret_prefix=ANDROID_UPLOAD_
  what="Ключ загрузки Google Play (upload key)"
else
  entry="Android/$app-signing-key"
  alias="$app-release-key"
  file="$app.keystore"
  secret_prefix=ANDROID_
  what="Ключ подписи Android"
fi

[[ "$app" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] || { echo "Использование: $0 [--upload] <app> [owner/repo]" >&2; exit 2; }
[[ -z "$repo" || "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || { echo "owner/repo «$repo» не в формате owner/name" >&2; exit 2; }
command -v ahq-secret >/dev/null || { echo "Нужна команда ahq-secret (навык ahq-secrets)" >&2; exit 1; }
command -v keepassxc-cli >/dev/null || { echo "Нужен keepassxc-cli" >&2; exit 1; }

if ahq-secret get "$entry" username >/dev/null 2>&1; then
  echo "Запись $entry уже есть в базе секретов — второй ключ для того же приложения не создаю." >&2
  exit 1
fi

workdir="$(mktemp -d)"
chmod 700 "$workdir"
trap 'rm -rf "$workdir"' EXIT
keystore="$workdir/$file"

keytool_run() {
  if command -v keytool >/dev/null; then
    keytool "$@"
  else
    command -v docker >/dev/null || { echo "Нужен keytool (JDK) или docker" >&2; exit 1; }
    docker run --rm -i -u "$(id -u):$(id -g)" -v "$workdir:$workdir" -w "$workdir" eclipse-temurin:21-jre keytool "$@"
  fi
}

password="$(openssl rand -base64 30 | tr -d '/+=' | cut -c1-36)"
(( ${#password} >= 30 )) || { echo "Не удалось сгенерировать пароль" >&2; exit 1; }

echo "Создаю ключ (RSA 4096, 10000 дней)…"
keytool_run -genkeypair -noprompt -storetype PKCS12 -keystore "$keystore" -alias "$alias" \
  -keyalg RSA -keysize 4096 -sigalg SHA256withRSA -validity 10000 \
  -dname "CN=Auterva, O=Auterva" -storepass "$password" -keypass "$password" >/dev/null 2>&1
listing="$(keytool_run -list -v -keystore "$keystore" -storepass "$password" -alias "$alias")"
fingerprint="$(grep -m1 -E '^\s*SHA256:' <<<"$listing" | sed -E 's/^\s*SHA256:\s*//')"
[[ "$fingerprint" =~ ^([0-9A-F]{2}:){31}[0-9A-F]{2}$ ]] || { echo "Не удалось прочитать отпечаток" >&2; exit 1; }

echo "База секретов: создаю запись $entry"
printf '%s\n' "$password" | ahq-secret add "$entry" "$app" >/dev/null
[[ "$(ahq-secret get "$entry")" == "$password" ]] || { echo "Пароль в базе не совпал с паролем ключа" >&2; exit 1; }
# Заметка с отпечатком: у ahq-secret нет команды для notes — keepassxc-cli с той же базой и файлом-ключом.
keepassxc-cli edit -q --no-password -k "${AHQ_SECRET_KEY:-$HOME/.config/auterva-keepass/auterva-agents.keyx}" \
  "${AHQ_SECRET_DB:-$HOME/OneDrive/auterva-agents.kdbx}" "$entry" \
  --notes "$what $app: PKCS12, RSA 4096, alias $alias, 10000 дней. SHA-256: $fingerprint. Создан $(date -u +%F) скриптом Auterva/.github/scripts/new-android-keystore.sh. Вложение $file; пароль keystore = пароль ключа = пароль записи." >/dev/null

echo "База секретов: вкладываю keystore в запись"
ahq-secret attach "$entry" "$file" "$keystore" >/dev/null
ahq-secret export "$entry" "$file" "$workdir/check.keystore" >/dev/null
[[ "$(sha256sum < "$workdir/check.keystore")" == "$(sha256sum < "$keystore")" ]] \
  || { echo "Вложение в базе не совпало с keystore — файл не удаляю: $keystore" >&2; trap - EXIT; exit 1; }

if [[ -n "$repo" ]]; then
  base64 -w0 "$keystore" | gh secret set "${secret_prefix}KEYSTORE_BASE64" --repo "$repo"
  printf '%s' "$password" | gh secret set "${secret_prefix}KEYSTORE_PASSWORD" --repo "$repo"
  printf '%s' "$alias" | gh secret set "${secret_prefix}KEY_ALIAS" --repo "$repo"
  echo "Секреты Actions записаны в $repo"
fi

echo
echo "Готово. Ключ: ahq-secret «$entry» (вложение $file, пароль в записи)."
if $upload; then
  echo "SHA-256 сертификата загрузки (передать в upload-cert-sha256; в Play Console — сертификат ключа загрузки):"
else
  echo "SHA-256 сертификата (публиковать в README релизов и на сайте, передать в cert-sha256):"
fi
echo "$fingerprint"
