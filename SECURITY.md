# Security policy · Политика безопасности

This policy applies to all repositories and apps of the Auterva organization unless a repository has its own `SECURITY.md`.
Политика действует для всех репозиториев и приложений Auterva, если в репозитории нет своего `SECURITY.md`.

## Reporting a vulnerability · Как сообщить об уязвимости

Please do **not** open a public issue. · Пожалуйста, **не** открывайте публичный issue.

1. Preferred: GitHub private vulnerability reporting — the **Security → Report a vulnerability** button in the affected repository.
   Лучше всего — приватное сообщение на GitHub: кнопка **Security → Report a vulnerability** в нужном репозитории.
2. Or email **security@auterva.com**. · Или письмом на **security@auterva.com**.

Include the app and version, steps to reproduce and the impact you expect. · Укажите приложение и версию, шаги воспроизведения и возможные последствия.

## What to expect · Что будет дальше

- We aim to acknowledge your report within 5 business days. · Стараемся ответить, что получили сообщение, в течение 5 рабочих дней.
- We keep you informed while we investigate and fix, and credit you in the release notes if you wish.
  Держим в курсе проверки и исправления; по желанию упомянем вас в заметках к выпуску.
- Please give us reasonable time to release a fix before disclosing details publicly.
  Пожалуйста, дайте время выпустить исправление, прежде чем раскрывать детали.

## Supported versions · Поддерживаемые версии

Security fixes are released for the latest published version of each app. · Исправления выходят для последней опубликованной версии каждого приложения.

## Verifying Android downloads · Проверка APK

Each release lists the signing certificate SHA-256 fingerprint, `SHA256SUMS.txt` and a Sigstore bundle for every file.
How to check — [docs/android-release.md](docs/android-release.md#verifying-a-download).
В каждом релизе — отпечаток сертификата подписи, `SHA256SUMS.txt` и подпись Sigstore для каждого файла. Как проверить — по ссылке выше.
