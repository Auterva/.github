<img src=".github/icon.png" width="96" height="96" alt="Auterva">

# Auterva/.github

Общие файлы организации Auterva на GitHub.

| Что | Где |
|---|---|
| Профиль организации | [`profile/README.md`](profile/README.md) |
| Политика безопасности (для всех репозиториев) | [`SECURITY.md`](SECURITY.md) |
| Шаблоны issue и PR (для всех репозиториев) | [`.github/ISSUE_TEMPLATE`](.github/ISSUE_TEMPLATE), [`.github/PULL_REQUEST_TEMPLATE.md`](.github/PULL_REQUEST_TEMPLATE.md) |
| Сборка и выпуск Android: переиспользуемый workflow | [`.github/workflows/android-release.yml`](.github/workflows/android-release.yml), описание — [`docs/android-release.md`](docs/android-release.md) |
| Шаблон workflow для приложений | [`workflow-templates/android-release.yml`](workflow-templates/android-release.yml) |
| Новый репозиторий: что положить и включить | [`docs/new-repository.md`](docs/new-repository.md) |
| Создать ключ подписи Android (база секретов агентов + секреты Actions) | [`scripts/new-android-keystore.sh`](scripts/new-android-keystore.sh) |
| Самопроверка workflow на тестовом приложении | [`.github/workflows/selftest-android.yml`](.github/workflows/selftest-android.yml), [`tests/fixtures/android-hello`](tests/fixtures/android-hello) |

Подключение Android-приложения:

```yaml
jobs:
  release:
    uses: Auterva/.github/.github/workflows/android-release.yml@v1
    with:
      app-name: dostato
      application-id: com.dostato.app
      cert-sha256: "AB:CD:…"
      release-repository: Auterva/dostato-releases
      publish: ${{ github.ref_type == 'tag' }}
    secrets: inherit
```
