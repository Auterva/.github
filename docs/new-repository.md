# Новый репозиторий в организации Auterva

Код продуктов — приватные репозитории `Auterva/<app>`; релизы — публичные `Auterva/<app>-releases`
(решение владельца 2026-12-27).

## Что положить

- `README.md` — что это, как собрать и запустить.
- `LICENSE` — для кода продуктов: `Copyright (c) <год> Auterva. All rights reserved.` (proprietary).
- `SECURITY.md` — не нужен: GitHub показывает общий из `Auterva/.github`. Свой — только если правила другие.
- `.github/CODEOWNERS` — не кладём: обязательного ревью по владельцам кода нет, а в публичном репозитории
  файл показывает личный логин (решение владельца 2026-12-28).
- Шаблоны issue/PR — общие из `Auterva/.github`, свои не нужны.
- Android — `.github/workflows/android-release.yml` из `workflow-templates/` (см. [android-release.md](android-release.md)).

## Настройки

- Ветка по умолчанию `main`; ruleset «main» (цель `~DEFAULT_BRANCH`): запрет удаления и force push.
  Слияние только через PR с зелёными проверками — для репозиториев кода, где есть CI и больше одного автора;
  в `*-releases` и `.github` агенты коммитят прямо в `main`, PR там не требуем. На Free rulesets для приватных
  репозиториев недоступны — включить, когда репозиторий публичный или тариф Team.
  Проверка: `gh api repos/Auterva/<r>/rules/branches/main --jq '.[].type'` → `deletion`, `non_fast_forward`.
- Если в репозитории есть теги, на которые ссылаются другие (`@v1`), — ruleset «release tags» на `refs/tags/v*`:
  запрет удаления, перезаписи и force push, без исключений (как в `Auterva/.github`).
- Безопасность включается конфигурацией организации (Settings → Advanced Security → Configurations):
  Dependabot alerts и security updates — во всех; secret scanning, push protection и приватные сообщения
  об уязвимостях — в публичных (в приватных на Free недоступны).

## Перенос существующего репозитория

1. Проверить историю на секреты: `gitleaks git --redact .`
2. Settings → Transfer → `Auterva` (или создать пустой `Auterva/<app>` и `git push --mirror`).
3. В локальных клонах: `git remote set-url origin https://github.com/Auterva/<app>.git`.
4. Перенести секреты Actions, деплойные ключи, вебхуки; обновить ссылки в docs и базе знаний.
