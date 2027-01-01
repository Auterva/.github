# Выпуск Android-приложений Auterva

Один общий workflow — [`.github/workflows/android-release.yml`](../.github/workflows/android-release.yml).
Каждое приложение подключает его одной задачей и своим сборочным скриптом.

## Как устроено

| Где | Что |
|---|---|
| `Auterva/<app>` (приватный) | код, `scripts/build-android.sh`, workflow-вызов, секреты подписи |
| `Auterva/<app>-releases` (публичный) | только релизы: APK, AAB, `SHA256SUMS.txt`, `<app>-site-update.json`, подписи Sigstore; README с отпечатком сертификата |
| `Auterva/.github` (публичный) | этот workflow, шаблоны, `SECURITY.md`, профиль организации |

Тег `vX.Y.Z` в репозитории приложения → сборка → проверки → релиз `vX.Y.Z` в `<app>-releases`.

## Подключить приложение

1. Скопировать [`workflow-templates/android-release.yml`](../workflow-templates/android-release.yml)
   в `.github/workflows/` приложения (или «Actions → New workflow → Auterva Android release») и заменить `CHANGE-ME`.
2. Написать `scripts/build-android.sh` по договору ниже. Им же собирать локально.
3. Завести секреты репозитория (Settings → Secrets and variables → Actions):

   | Секрет | Что |
   |---|---|
   | `ANDROID_KEYSTORE_BASE64` | `base64 -w0 app.keystore` |
   | `ANDROID_KEYSTORE_PASSWORD` | пароль keystore |
   | `ANDROID_KEY_ALIAS` | alias ключа — `<app>-release-key`, **не имя приложения** (см. ниже) |
   | `ANDROID_KEY_PASSWORD` | пароль ключа, если отличается от пароля keystore |
   | `ANDROID_UPLOAD_KEYSTORE_BASE64`, `ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS`, `ANDROID_UPLOAD_KEY_PASSWORD` | ключ загрузки Google Play — только вместе со входом `upload-cert-sha256` (см. [Google Play](#google-play)); alias — `<app>-upload-key` |
   | `RELEASE_APP_ID`, `RELEASE_APP_PRIVATE_KEY` | GitHub App организации с правом `contents: write` в `<app>-releases` |
   | `RELEASE_TOKEN` | вместо GitHub App — fine-grained токен с тем же правом |

4. Создать публичный `Auterva/<app>-releases` с README (отпечаток сертификата, как проверить, Obtainium).

> **Alias ключа не должен входить в выходы workflow.** GitHub маскирует значение секрета во всех логах и выходах:
> если `ANDROID_KEY_ALIAS` равен имени приложения (`dostato`), имя превращается в `***`, а выходы задачи сборки
> с ним (`artifact-name` `<app>-X.Y.Z-android`, `apk-name`, `release-url`) GitHub отбрасывает — публикация не найдёт
> артефакт. То же, если alias — часть версии, отпечатка, ссылки на релиз или слова `android`. Правило — alias
> `<app>-release-key` (так делает `scripts/new-android-keystore.sh`). Workflow проверяет это до сборки и падает
> с ошибкой. Переименовать alias готового ключа можно без смены отпечатка:
> `keytool -changealias -keystore <файл> -alias <старый> -destalias <app>-release-key`, затем обновить вложение
> в базе секретов, `ANDROID_KEYSTORE_BASE64` и `ANDROID_KEY_ALIAS` (PLG-114).

## Параметры

| Параметр | По умолчанию | Что |
|---|---|---|
| `app-name` | — | имя в файлах: `<app>-X.Y.Z.apk` |
| `app-title` | `app-name` | заголовок релиза |
| `application-id` | — | обязан совпасть с пакетом APK |
| `version-name` | из тега | `X.Y.Z[-pre]`; при запуске из тега обязан совпасть с ним |
| `version-code` | `MAJOR*1000000 + MINOR*10000 + PATCH*100 + S` | обязан расти: публикация сверяет с последним релизом; формула — ниже, «versionCode» |
| `cert-sha256` | — | ожидаемый отпечаток ключа приложения; keystore, APK и (без ключа загрузки) AAB сверяются с ним |
| `upload-cert-sha256` | пусто | отпечаток ключа загрузки Google Play: задан — AAB переподписывается ключом из секретов `ANDROID_UPLOAD_*` и сверяется с ним; пусто — AAB подписан ключом приложения, как раньше |
| `build-script` | `scripts/build-android.sh` | путь относительно `working-directory` |
| `working-directory` | `.` | |
| `java-version` | `17` | Temurin |
| `node-version` | пусто | поставить Node.js (Capacitor) |
| `release-repository` | этот репозиторий | `owner/name` |
| `publish` / `draft` | `false` / `false` | версия с `-pre` публикуется как pre-release |
| `notes-file` | пусто | заметки ru/en; к ним добавляется блок проверки |
| `latest-asset` | `false` | ещё копия APK под постоянным именем `<app>-latest.apk` — для ссылки «последняя версия» (ниже) |
| `source-archive` | `false` | архив исходников версии `<repo>-X.Y.Z-source.tar.gz` вместе с подмодулями — для GPL-форков (ниже) |
| `source-archive-script` | пусто | скрипт приложения строит этот архив вместо встроенного (ниже) |
| `private-submodules` | `false` | подмодули своей организации — токеном GitHub App на чтение (ниже, «Приватный подмодуль») |
| `channel-apks` | `false` | варианты APK по каналам продвижения `<app>-X.Y.Z-<канал>.apk` из `ANDROID_OUTPUT_DIR/channels/` (ниже, «Варианты по каналам») |
| `firebase-app-id` | пусто | App ID приложения в Firebase: задан — проверенный APK уходит в Firebase App Distribution (ниже, «Тестовая сборка на телефон») |
| `firebase-groups` | `owner` | группы тестировщиков App Distribution через запятую; пусто — только загрузить, без приглашений |
| `firebase-release-notes` | пусто | заметка к сборке после строки «<название> X.Y.Z (versionCode)»: ключ задачи и что смотреть |
| `firebase-service-account`, `firebase-workload-identity-provider` | проект `auterva-test-builds` | куда входить; менять не нужно |

Выходы: `version-name`, `version-code`, `apk-name`, `apk-sha256`, `cert-sha256`, `upload-cert-sha256` (пусто без ключа загрузки),
`artifact-name`, `release-url`, `source-archive-name` (пусто без `source-archive`), `channel-apk-count` (0 без `channel-apks`),
`firebase-release-url` и `firebase-testing-url` (пусто без `firebase-app-id`).

### versionCode

С `version-code: 0` (по умолчанию) код считается из версии (AUT-27, PLG-304):

```
versionCode = MAJOR*1000000 + MINOR*10000 + PATCH*100 + S
S = N  — кандидат с суффиксом -<метка>.N (N от 1 до 98), например -rc.N
S = 99 — выпуск без суффикса
```

| Версия | versionCode |
|---|---|
| `1.2.3-rc.1` | `1020301` |
| `1.2.3-rc.2` | `1020302` |
| `1.2.3` | `1020399` |
| `0.1.0-dev.9` | `10009` |
| `0.1.0` | `10099` |

Кандидат и выпуск одной версии получают разные коды: Google Play не принимает вторую загрузку с тем же кодом. Порядок
верный: `-rc.1` < `-rc.2` < выпуск < кандидат следующей версии. Номер кандидата больше 98 — следующий `PATCH`; пропуски
кодов (кандидат не загружен в Play) допустимы. Метка — латинская буква и дальше буквы или цифры.

Границы — `MAJOR` не больше 2099, `MINOR` и `PATCH` не больше 99 (потолок Google Play — 2100000000). За ними, а также с
N вне 1…98 или другим суффиксом (`-rc`, `-beta1`, `-rc.1.2`, `-rc.01`) workflow останавливается с ошибкой «…задайте
version-code явно». Явный `version-code` берётся как есть, но тоже должен расти.

Переход со старой формулы `MAJOR*10000 + MINOR*100 + PATCH` (до `v1.2.0`) совместим: новый код той же версии — старый,
умноженный на 100, плюс `S`, поэтому он больше кода любого выпуска по старой формуле той же или прошлой версии
(Dostato `0.1.0`: `100` → `10099`; FamVPN `1.0.2` выпущен с `10002`, `1.0.3-rc.1` → `1000301`). Проверка «больше, чем у
последнего релиза» сравнивает числа и проходит без настройки.

### Тестовая сборка на телефон (`firebase-app-id`)

До внутреннего теста Google Play сборки-кандидаты попадают на телефоны тестировщиков — прежде всего владельца —
через Firebase App Distribution (решение владельца 01.01.2027, PLG-297). С `firebase-app-id` отдельная задача после
сборки берёт **тот же проверенный APK**, что идёт в релиз (`<app>-X.Y.Z.apk`: подпись, пакет, версия уже сверены),
загружает его в приложение Firebase, пишет заметку и рассылает группам `firebase-groups`. Тестировщику приходит
письмо-приглашение, сборку он ставит из приложения Firebase App Tester. Публикация релиза (`publish`) от этого не
зависит: можно загрузить сборку прогоном `workflow_dispatch` с `version-name` кандидата и без `publish`.

```yaml
jobs:
  release:
    uses: Auterva/.github/.github/workflows/android-release.yml@v1.1.0
    with:
      app-name: dostato
      application-id: com.dostato.app
      cert-sha256: "AB:CD:…"
      release-repository: Auterva/dostato-releases
      publish: ${{ github.ref_type == 'tag' }}
      firebase-app-id: "1:918538791425:android:0123456789abcdef"   # Firebase → Project settings → Your apps
      firebase-release-notes: "DST-60: экран оплаты"                # ключ задачи и что смотреть
      # firebase-groups: owner                                     # по умолчанию — владелец
    secrets: inherit
```

Заметка к сборке — три строки: `<app-title> X.Y.Z (versionCode)`, `firebase-release-notes`, `<репозиторий>@<коммит>`.
Итог задачи — ссылки в summary прогона и выходах `firebase-release-url` (сборка в консоли Firebase) и
`firebase-testing-url` (открыть сборку в App Tester — её и давать владельцу).

Устройство:

- проект Firebase `auterva-test-builds` («Auterva Test Builds», номер 918538791425, организация auterva.com,
  бесплатный план Spark, без Google Analytics), владелец проекта — admin@auterva.com; группа `owner` — личная почта
  владельца (одна);
- вход **без ключа**: задача получает OIDC-токен прогона GitHub (`id-token: write` — вызывающий workflow его уже
  даёт), `google-github-actions/auth` меняет его через Workload Identity Federation (пул `github`, провайдер
  `auterva-release`) на токен сервисного аккаунта `github-app-distribution@auterva-test-builds.iam.gserviceaccount.com`
  на 30 минут; у аккаунта одна роль — Firebase App Distribution Admin в этом проекте;
- провайдер пускает только организацию Auterva (`repository_owner_id` 306691151) и только этот workflow
  (`job_workflow_ref` начинается с `Auterva/.github/.github/workflows/android-release.yml@`): другой workflow
  организации, форк или чужой репозиторий токен не получат. Ключа сервисного аккаунта нет: в организации auterva.com
  действует политика Google «Secure by Default» `iam.managed.disableServiceAccountKeyCreation`, и ключ не нужен —
  секретов в репозиториях и секретах Actions для App Distribution нет;
- приложение подключается так: в консоли Firebase проекта `auterva-test-builds` → «Add app» → Android, пакет
  `applicationId` (для тестовой сборки `.dev` — свой пакет), App ID из настроек проекта — во вход
  `firebase-app-id`. Там же, в App Distribution → приложение → Contact email, поставить `support@auterva.com` и
  подтвердить ссылкой из письма (приходит в ящик admin@): контактный адрес у каждого приложения свой, и без этого
  тестировщик видит адрес сервисного аккаунта. Больше у приложения ничего не нужно.

Шаги App Distribution: загрузка (`releases:upload`, ждёт обработки до 5 минут), сверка версии сборки в Firebase с
выпуском, заметка, рассылка. Токен — только в файле заголовков на раннере, не в аргументах команд; файл удаляется в
конце шага. Отказ API (нет прав, группа не найдена, APK отклонён) останавливает задачу с текстом ошибки; релиз
GitHub к этому времени уже мог быть опубликован — задачи независимы.

Как агенту выложить сборку и дать владельцу ссылку — справка в базе знаний владельца (`firebase-app-distribution-auterva`).

### Ссылка «последняя версия» (`latest-asset`)

У версионного файла `<app>-X.Y.Z.apk` ссылка меняется с каждым выпуском. С `latest-asset: true` в релиз кладётся
побайтно тот же APK ещё и под именем `<app>-latest.apk`, со своей строкой в `SHA256SUMS.txt`, подписью Sigstore
и attestation. Постоянная ссылка:

```
https://github.com/Auterva/<app>-releases/releases/latest/download/<app>-latest.apk
```

Она ведёт на последний релиз, помеченный «Latest»: черновики и pre-release (`X.Y.Z-pre`) её не меняют.
Ссылка добавляется в заметки к выпуску. `<app>-site-update.json` по-прежнему называет версионный файл.
В релизе теперь два APK — в Obtainium задать фильтр APK `^<app>-\d` (или исключить `-latest`); с `channel-apks` —
`^<app>-\d+\.\d+\.\d+\.apk$`.

### Варианты по каналам (`channel-apks`)

Чтобы сайт знал, откуда пришла установка (Dostato, DST-34: `/download?src=<канал>`), сборочный скрипт делает из
одного подписанного APK варианты по каналам продвижения: копия того же APK + файл с именем канала в `assets/`,
`zipalign`, подпись тем же ключом. Они кладутся в `ANDROID_OUTPUT_DIR/channels/` под именами `<app>-X.Y.Z-<канал>.apk`
(канал — строчные латинские буквы, цифры и дефис, с буквы, до 32 знаков). С `channel-apks: true` workflow у каждого
варианта проверяет то же, что у основного APK — подпись v2/v3, один подписант, сертификат `cert-sha256`, пакет,
`versionCode`, `versionName`, не debuggable, — и сверх того содержимое: все файлы основного APK на месте и не изменены
(CRC-32 и размер), добавлены только файлы в `assets/`; файлы подписи `META-INF` не сравниваются. Любое расхождение,
другое имя, посторонний файл или подкаталог в `channels/`, пустой или отсутствующий `channels/` — отказ до публикации.

Варианты идут в выпуск и в артефакт прогона (в том числе при `publish: false`) тем же именем, **без каталога**: файлы
релиза GitHub плоские, а сайт ищет в `SHA256SUMS.txt` строку `<сумма>  <app>-X.Y.Z-<канал>.apk` и сверяет её с
`digest` файла. У каждого — своя строка в `SHA256SUMS.txt`, подпись Sigstore и attestation; в заметках к выпуску —
список каналов. `<app>-site-update.json` по-прежнему называет основной `<app>-X.Y.Z.apk`. Без входа варианты из
`channels/` в выпуск не попадают, workflow предупреждает об этом.

В релизе несколько APK — в Obtainium фильтр APK `^<app>-\d+\.\d+\.\d+\.apk$` (только основной файл версии).

### Архив исходников (`source-archive`)

Для приложений-форков под GPL (FamVPN — форк ClashMetaForAndroid и mihomo, GPL-3.0): код приватный, а к каждому
публичному выпуску прикладывается архив исходников этой версии (решение владельца 28.12, FVP-5). С
`source-archive: true` workflow:

- получает код вместе с подмодулями (`submodules: recursive`) и до сборки проверяет, что каждый подмодуль,
  включая вложенные, получен и стоит на коммите, записанном в коммите выпуска;
- собирает `git archive` коммита выпуска и каждого подмодуля под одним префиксом `<repo>-X.Y.Z/` (имя репозитория
  кода строчными, без ведущей точки) — без `.git`, без незакоммиченного и без того, что меняет сборочный скрипт;
  сверяет, что в архив попали все подмодули (их число равно числу строк `git submodule status --recursive`);
- сжимает `gzip -n`: архив одного коммита повторяется побайтно, его можно пересобрать и сверить;
- кладёт `<repo>-X.Y.Z-source.tar.gz` в релиз со строкой в `SHA256SUMS.txt`, подписью Sigstore и attestation;
  имя архива — в заметках к выпуску.

> **Архив публичен целиком и навсегда.** Перед включением и перед каждым выпуском всё дерево коммита — README,
> комментарии, тесты, конфиги, подмодули — должно быть пригодно к публикации: без секретов, адресов серверов и
> подсказок о закрытой инфраструктуре (так FVP-27 чистил архив FamVPN 1.0.1). Опубликованный архив не отзовёшь.
> Приватные подмодули скачиваются токеном прогона; если его прав не хватает, checkout упадёт — тогда нужен
> `private-submodules: true` (ниже).

Если из подмодуля публикуется только часть (FamVPN: из закрытого форка dpi-checkers — только пакеты, которые входят
в сборку, FVP-35/FVP-49), архив строит скрипт приложения: `source-archive-script: scripts/source-archive.sh`.
Workflow после проверки подмодулей и до сборки запускает `bash <скрипт> X.Y.Z <папка>` из корня репозитория и
проверяет, что в папке ровно `<repo>-X.Y.Z-source.tar.gz`, всё внутри — под `<repo>-X.Y.Z/` и нет `.git`; дальше
архив идёт в релиз так же, как встроенный. Инструменты, которые нужны скрипту (Go и т. п.), он берёт сам — до
шага сборки на раннере есть только то, что в образе `ubuntu-latest`. За состав архива отвечает скрипт.

### Приватный подмодуль (`private-submodules`)

Токен прогона читает только сам репозиторий, приватный подмодуль из другого репозитория организации он не
получит, а deploy keys в организации Auterva выключены политикой. С `private-submodules: true`:

- checkout не берёт подмодули;
- из `.gitmodules` берутся репозитории своей организации (URL `https://github.com/<организация>/…`);
- `actions/create-github-app-token` выпускает токен GitHub App из секретов `RELEASE_APP_ID` и
  `RELEASE_APP_PRIVATE_KEY` (App организации `auterva-release`, ключ — `ahq-secret`, `GitHub/auterva-release-app`)
  только на эти репозитории и только `contents: read`; токен отзывается в конце задачи;
- `git submodule update --init --recursive --depth=1`: адресам своей организации заголовок с токеном
  передаётся через окружение (`GIT_CONFIG_*`, не в `.git/config` и не в аргументах), сторонние публичные —
  анонимно.

Что нужно один раз: App установлен на приватные подмодули (настройки организации → GitHub Apps →
`auterva-release` → Configure → Repository access, нужен sudo-режим GitHub), у репозитория приложения — секреты
`RELEASE_APP_ID` и `RELEASE_APP_PRIVATE_KEY`. Публикации они сами не включают: она — по входу `publish`.

## Договор со сборочным скриптом

Workflow запускает `bash <build-script>` из `working-directory` с переменными:

| Переменная | Что |
|---|---|
| `ANDROID_VERSION_NAME`, `ANDROID_VERSION_CODE` | версия, которую надо зашить в APK/AAB |
| `ANDROID_KEYSTORE_FILE` | путь к keystore (файл удаляется сразу после сборки) |
| `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | подпись |
| `ANDROID_OUTPUT_DIR` | куда положить результат |

Результат: **ровно один** подписанный `.apk` (раздача с сайта, канал `site`) и не больше одного `.aab` (Google Play)
в `ANDROID_OUTPUT_DIR`; с `channel-apks` — ещё варианты по каналам в `ANDROID_OUTPUT_DIR/channels/` (выше). Пример —
[`tests/fixtures/android-hello`](../tests/fixtures/android-hello) (кладёт и варианты `website`, `habr`).
AAB скрипт подписывает тем же ключом приложения, что и APK; ключ загрузки Google Play скрипту не передаётся —
если он задан, AAB после сборки переподписывает сам workflow, поэтому скрипт менять не нужно.

Локально тот же скрипт запускается с теми же переменными (keystore — из базы секретов агентов:
`ahq-secret export "Android/<app>-signing-key" <app>.keystore <файл>`).

## Что проверяется до публикации

- версия в формате SemVer, тег совпадает с версией, `versionCode` в пределах и больше, чем у последнего релиза (нет
  релизов — «Релизов ещё нет — это первый.»; ошибка API, кроме 404, останавливает выпуск);
- alias ключа (и ключа загрузки) не пуст и не входит в имя APK, имя артефакта, версию, отпечатки и ссылку на релиз (иначе GitHub замаскирует выходы);
- keystore открывается, alias — приватный ключ, не отладочный, отпечаток совпадает с `cert-sha256`;
- с `upload-cert-sha256`: отпечаток отличается от `cert-sha256`, секреты ключа загрузки есть, его keystore проходит те же проверки
  и совпадает с `upload-cert-sha256`; секреты ключа загрузки без входа не мешают — предупреждение, AAB подписан ключом приложения;
- APK подписан схемой v2/v3, один подписант, тот же сертификат; пакет, `versionCode`, `versionName` совпадают; не debuggable;
- AAB подписан ровно одним сертификатом: ключа загрузки, если задан `upload-cert-sha256`, иначе ключа приложения;
- с `channel-apks` — у каждого варианта имя `<app>-X.Y.Z-<канал>.apk`, те же проверки, что у APK, все файлы основного APK
  без изменений и новые файлы только в `assets/`;
- с `source-archive` — все подмодули получены и стоят на коммитах, записанных в коммите выпуска; с
  `source-archive-script` — имя, префикс и отсутствие `.git` в архиве скрипта;
- релиз с этим тегом ещё не существует (перезапись запрещена).

## Что попадает в релиз

- `<app>-X.Y.Z.apk`, `<app>-X.Y.Z.aab`;
- `<app>-site-update.json` — для проверки обновлений приложением с сайта (DST-32), `schemaVersion: 1`:
  `applicationId`, `channel: "site"`, `versionCode`, `versionName`, `apkAssetName`, `sha256`;
- `<app>-latest.apk` — с `latest-asset`;
- `<repo>-X.Y.Z-source.tar.gz` — с `source-archive`;
- `<app>-X.Y.Z-<канал>.apk` — с `channel-apks`;
- `SHA256SUMS.txt`;
- `*.sigstore.json` — подпись Sigstore (keyless, сертификат выдан на этот workflow) для каждого файла;
- в публичных репозиториях — ещё attestation GitHub (`gh attestation verify`).
  Для приватных репозиториев на тарифе Free attestation GitHub недоступен, поэтому основной способ — Sigstore.
  Запись о подписи попадает в публичный журнал Rekor, в ней видны имя репозитория и тег.

## Verifying a download

Проверка скачанного APK:

```sh
# 1. Контрольная сумма
sha256sum -c SHA256SUMS.txt --ignore-missing

# 2. Сертификат подписи: SHA-256 должен совпасть с отпечатком из README репозитория релизов
apksigner verify --print-certs dostato-1.0.0.apk

# 3. Файл собран общим workflow Auterva на GitHub Actions
cosign verify-blob --bundle dostato-1.0.0.apk.sigstore.json \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '(?i)^https://github\.com/auterva/\.github/\.github/workflows/android-release\.yml@' \
  dostato-1.0.0.apk
```

На телефоне сертификат показывает, например, [AppVerifier](https://github.com/soupslurpr/AppVerifier).

### Obtainium

Добавить источник `https://github.com/Auterva/<app>-releases`. Без `latest-asset` и `channel-apks` в релизе один APK,
фильтр не нужен; с `latest-asset` — фильтр APK `^<app>-\d`; с `channel-apks` — `^<app>-\d+\.\d+\.\d+\.apk$`. Подпись обновления сверяет с установленной версией сам Android при установке.

## Ключи подписи

- Свой keystore на каждое приложение: PKCS12, RSA 4096 (или EC P-256), срок ≥ 25 лет (`-validity 10000`).
- Хранение: база KeePass агентов `~/OneDrive/auterva-agents.kdbx`, команда `ahq-secret`, запись `Android/<app>-signing-key`
  (keystore вложением, пароль в записи); база синхронизируется в OneDrive — копия вне машины.
  В CI — только секреты Actions; в git — никогда.
- Отпечаток SHA-256 публикуется в README `<app>-releases` и на сайте продукта.

Создать ключ одной командой (база открывается файлом-ключом, пароль не спрашивается; JDK не обязателен — без него
keytool запускается в docker):

```sh
scripts/new-android-keystore.sh dostato Auterva/dostato
```

Скрипт создаёт PKCS12 RSA 4096 на 10000 дней со случайным паролем и alias `<app>-release-key` (alias не должен
совпадать с именем приложения: GitHub маскирует секрет `ANDROID_KEY_ALIAS` во всех выводах), кладёт пароль и keystore (вложением)
в запись `Android/<app>-signing-key` через `ahq-secret` (отпечаток — в заметке записи), сверяет вложение с файлом, записывает секреты
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` в репозиторий и печатает отпечаток.
Файл с диска удаляется. Второй ключ для того же приложения не создаётся.

### Google Play

Чтобы APK с сайта и сборка из Play обновляли друг друга без переустановки, Play должен подписывать приложение
**этим же ключом**: при включении Play App Signing выбрать «Use a key from Java keystore» и загрузить ключ
через PEPK. Для загрузки AAB в Play — отдельный **ключ загрузки** (upload key): его можно сбросить через поддержку
Play, ключ приложения — нет; утечка ключа загрузки не даёт подписать обновление для телефонов.

1. Завести ключ загрузки — тот же скрипт с `--upload`:

   ```sh
   scripts/new-android-keystore.sh --upload dostato Auterva/dostato
   ```

   Ключ — RSA 4096 на 10000 дней, alias `<app>-upload-key`, в базе секретов агентов запись `Android/<app>-upload-key`
   (вложение `<app>-upload.keystore`, пароль в записи, отпечаток в заметке); секреты `ANDROID_UPLOAD_KEYSTORE_BASE64`,
   `ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `ANDROID_UPLOAD_KEY_ALIAS` — в репозиторий приложения. Скрипт печатает отпечаток.
2. В Play Console при включении Play App Signing загрузить ключ приложения через PEPK и сертификат ключа загрузки
   (`keytool -export -rfc -keystore <app>-upload.keystore -alias <app>-upload-key -file upload_certificate.pem`).
3. Передать отпечаток во вход `upload-cert-sha256` workflow-вызова приложения. Дальше AAB в релизе и в артефакте
   прогона подписан ключом загрузки — его и загружать в Play; APK для сайта по-прежнему подписан ключом приложения.

Без `upload-cert-sha256` AAB подписан ключом приложения (так можно загружать, пока Play App Signing не включён
с отдельным ключом загрузки).

## Самопроверка

[`selftest-android.yml`](../.github/workflows/selftest-android.yml) на каждое изменение workflow собирает тестовое приложение
с одноразовым ключом (alias `hello-release-key` секретом, как у приложений) и с `latest-asset`, `source-archive` и `channel-apks`,
сверяет выходы workflow — версию, имя APK, имя артефакта и архива исходников, — публикует черновик релиза, проверяет
суммы, подпись APK, метаданные, Sigstore и attestation, что `hello-latest.apk` побайтно равен версионному APK, а архив
исходников — из коммита прогона, под одним префиксом и без `.git`, у вариантов `website` и `habr` — строки в `SHA256SUMS.txt`
без каталога, тот же сертификат, пакет и версия, метка канала, Sigstore и attestation; проверяет файлы и ссылку в черновике, затем удаляет
его. Вне pull request первый вызов ещё загружает сборку в App Distribution (приложение `com.auterva.hello` проекта
`auterva-test-builds`, без рассылки) и сверяет выходы `firebase-*`; ручной запуск с `app-distribution-groups: owner`
рассылает её владельцу. Версия первого вызова — `0.1.<номер прогона>` (`versionCode` с `S` = 99),
второго — кандидат `0.1.<номер прогона>-upload.1` (`S` = 1); оба кода сверяются с формулой. Второй вызов — с одноразовым ключом загрузки и входом `upload-cert-sha256` (только артефакты прогона): APK должен
быть подписан ключом приложения, AAB — ровно одним сертификатом, ключом загрузки; без `channel-apks` вариантов из
`channels/` в файлах нет. Отдельная задача прогоняет
`tests/alias-guard-test.sh` (проверки до сборки: alias, режим ключа загрузки), `tests/upload-resign-test.sh`
(переподпись синтетического AAB) и `tests/source-archive-test.sh` (шаг архива на временных репозиториях с вложенными
подмодулями: состав, повторяемость, незакоммиченное, ошибки, подмодули `a/b` и `a_b` в одном репозитории;
`source-archive-script` — архив с частью подмодуля и отказы: скрипт упал, не то имя, файл вне префикса, `.git`, путь
с `..`, нет скрипта, подмодуль не получен), `tests/app-distribution-test.sh` (параметры и запросы App Distribution с
заглушкой `curl`: загрузка, опрос операции, заметка, рассылка, токен не в аргументах; отказы — 403, APK отклонён, другая
версия, операция не завершилась, группа не найдена, сбой сети) и `tests/latest-release-test.sh` (последний релиз с заглушкой `gh`:
первый выпуск без предупреждения, рост `versionCode`, в том числе после релиза по старой формуле, сбой API),
`tests/version-code-test.sh` (`versionCode` из версии: кандидаты и выпуск, границы и чужие суффиксы, переход со старой
формулы) и `tests/channel-apks-test.sh` (варианты по каналам на настоящих
APK, собранных `aapt2` и подписанных одноразовыми ключами: годные, без входа, и отказы — имя, другой ключ, без подписи, только v1,
пакет, версия, debuggable, изменённый файл, файл вне `assets/`, посторонний файл; нужен Android SDK с `build-tools` и `platforms`)
— их же можно запустить локально, нужны JDK, zip и unzip. Тот же
тест проверяет выбор репозиториев организации для `private-submodules`; получение подмодулей с токеном App
проверяет прогон приложения (FamVPN, FVP-49).

## Версии workflow

Приложения подключают `@v1`. Несовместимые изменения — новый тег `v2`; `v1` двигается только на совместимые правки.
Кроме `v1` каждая выпущенная правка получает неподвижный тег `v1.Y.Z` (защищён тем же ruleset): его можно подключить,
пока `v1` на неё не передвинут. `v1.1.0` — App Distribution (`firebase-app-id`, PLG-297); `v1.2.0` — `versionCode` с
номером кандидата (PLG-304).

Теги `v*` защищены ruleset «release tags» (запрет удаления и перезаписи, исключений нет). Чтобы передвинуть `v1`
на совместимую правку: прогнать самопроверку на новом коммите, выключить ruleset
(`gh api -X PUT repos/Auterva/.github/rulesets/<id> -f enforcement=disabled`), `git push --force origin <commit>:refs/tags/v1`,
сразу включить обратно (`enforcement=active`) и записать в задаче, с какого коммита на какой передвинут тег.
