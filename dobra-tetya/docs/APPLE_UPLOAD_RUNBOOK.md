# Загрузка без собственного Mac — подготовлено 12.11.2026

Оплата и активация членства — разные этапы. Дальше нужен активный Apple Developer
и доступ к Certificates, Identifiers & Profiles и App Store Connect. Покупать Mac
для этой сборки не требуется: используется приватный macOS runner GitHub Actions.
Физический iPhone всё равно нужен для фактической проверки фона, push и камеры.

## Что готово независимо от Apple

- Симуляторный pipeline закреплён на Xcode26.2 / iOS26SDK. Раньше проверки шли с
  Xcode16.4; те результаты не доказывали пригодность SDK для загрузки в 2026 году.
- Отдельная проверка компилирует arm64 Release archive без подписи. Она использует
  явно синтетический Firebase config только для проверки resource build phase.
  Этот архив не экспортируется в IPA и не загружается. В CI сохраняются логи/result.
- `.github/workflows/ios-distribution.yml` подготовлен для ручного запуска на
  проверенном iOS commit, с временным keychain, проверкой профиля, ручной подписью/export.
  Подписанный путь пока не выполнен: сертификата и профиля Apple нет.
- В `store/ru-RU.json` — проекты описания и полей карточки, проверенные по длинам.
- Зашифрованный RSA2048 ключ и проверенный публичный CSR созданы вне Git/webroot:
  `/home/tyotya/secrets/ios-tyotya/signing/`. Их не публиковать в галерее.
  Apple Distribution certificate ещё не выпущен.

## После активации членства

1. Проверить владельца/Team ID, доступность точного Bundle ID `ru.tyotya.nanny.ios`.
   Это пока временно выбранный ID; Android ID не подтверждает регистрацию iOS ID.
   Если ID нужно менять — синхронно изменить Xcode, Firebase app/config, проверки
   и Store record до первого upload. Включить Push Notifications для App ID.
2. Выпустить Apple Distribution certificate по подготовленному CSR. Полученный
   `.cer` соединить с соответствующим приватным ключом в защищённый `.p12`, проверив
   совпадение public key. Ключ/пароли не отправлять в чат. Никакой чужой сертификат
   без его приватного ключа не годится.
3. Создать App Store distribution provisioning profile именно для этого App ID,
   выбранного сертификата и production APNs. Не Development/Ad Hoc/Enterprise.
4. Создать APNs authentication key и добавить в Firebase iOS app с правильными
   Team ID/Key ID. Это отдельный ключ: App Store Connect API key не заменяет APNs.
5. Создать App Store Connect app record (iOS, русский язык, тот же Bundle ID,
   уникальный SKU, например `tyotya-nanny-ios`). До доступа/поручения запись не создана.
6. Настроить приватное GitHub Environment `ios-release`, по возможности с required
   reviewer и ограничением ветки. Положить значения ниже через Settings →
   Environments → ios-release. Подключённый GitHub connector не умеет записывать
   Actions secrets; для этого нужен доступ владельца в интерфейс GitHub.

Variables:

| Имя | Значение |
|---|---|
| IOS_TEAM_ID | Team ID активного владельца |
| IOS_BUILD_NUMBER | Следующий уникальный положительный build number, например47 |
| ASC_API_KEY_ID | ID scoped App Store Connect API key, для upload |
| ASC_ISSUER_ID | Issuer ID, для upload |

Secrets:

| Имя | Содержимое |
|---|---|
| IOS_DISTRIBUTION_P12_BASE64 | Base64 сертификата вместе с приватным ключом (.p12) |
| IOS_DISTRIBUTION_P12_PASSWORD | Пароль этого .p12 |
| IOS_PROVISIONING_PROFILE_BASE64 | Base64 App Store .mobileprovision |
| IOS_FIREBASE_PLIST_BASE64 | Base64 реального iOS client plist из защищённого каталога |
| ASC_API_PRIVATE_KEY_BASE64 | Base64 .p8 App Store Connect API key, для upload |

Base64 — не шифрование. Не пользоваться онлайн-конвертерами, не коммитить значения.
Первые четыре secrets и Team ID нужны для сборки. ASC API inputs нужны для upload.
Профиль проверяется на срок, точный Bundle ID, команду, production APNs и тип
distribution; импортированный сертификат должен совпасть с сертификатом профиля.
Используется актуальный каталог профилей Xcode16+:
`~/Library/Developer/Xcode/UserData/Provisioning Profiles`, не старый MobileDevice.

7. Проверенный исходный commit: `97c391062bafd87b9c76134f6187b68881b4d7b8`
   (run43276869221, все три job успешны). При изменениях выбирать новый точный
   исходный commit из `codex/ios-nanny` с успешными CI checks.
   Создать/обновить специальную ветку `codex/ios-sign` этим commit: push запускает
   только подпись/export. Получить IPA, dSYMs и release-result из приватного artifact.
   На первом запуске подписанного пути проверить весь реальный результат: ранее
   выполнялась только unsigned compile-проверка, не подпись настоящим сертификатом.
8. Для upload задать в Environment новый уникальный `IOS_BUILD_NUMBER` и явно
   создать/обновить `codex/ios-upload` проверенным commit. Это отдельный явный запуск
   validate/upload через API key. Дождаться processing в ASC. Upload не отправляет
   review и не публикует приложение, принятие binary и review проверяются отдельно.

   `workflow_dispatch`/кнопка Run workflow не работает для нового YAML, которого нет
   в default branch. Наш default branch — web main, туда iOS дерево не переносится.
   Поэтому рабочий путь сейчас — две специальные push-ветки. Они пока не созданы,
   никакой signed/upload job не запущен. Если позже workflow отдельно добавят в
   default branch, появится и ручной UI с `upload_to_apple=false` по умолчанию.
9. Установить через TestFlight на iPhone тестировщика и выполнить device acceptance
   из RELEASE_ACCEPTANCE.md. Владелец не обязан иметь свой iPhone, но без устройства
   нельзя подтвердить настоящую передачу GPS в фоне, APNs и поведение после блокировки.

## Перед отправкой на проверку

Для самой загрузки binary не требуется уже завершённая карточка магазина. Для
review нужны описание, подходящие screenshots, questionnaire, demo nanny credentials,
контакты проверяющего, действующий процесс удаления данных и актуальная privacy policy.
Возрастной рейтинг и copyright не выдумывать: зависят от questionnaire и владельца.
Нативные снимки входа/настроек и браузерные проверки — отчёт, не полный набор витрины.
Для Store добавить реальные рабочие экраны после входа на требуемых размерах;
браузерные картинки не выдавать за iPhone screenshots.

Пока открыто: фактическое исполнение удаления связанных данных после деактивации,
полные App Privacy ответы с учётом сайта/аналитики, положительный вход через WK
password form и physical-device acceptance. Публикацию автоматически не запускать.

Источники, проверенные 12.11.2026:

- https://developer.apple.com/news/upcoming-requirements/?id=04282026a
- https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/
- https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-workflow/
- https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/
- https://developer.apple.com/help/account/membership/program-enrollment/

GitHub trigger reference: https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows

Последний commit отчёта может содержать `[skip ci]`. Для release-веток использовать
указанный проверенный source SHA, а не автоматически HEAD документации: skip-marker
в commit также пропустит push workflow подписания. GitHub create_branch поддерживает
точный `sha`; не создавать release-ветку от web main.
