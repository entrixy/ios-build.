# Добрая Тётя — iOS для автонянь

Отдельный Flutter-проект с нативными WKWebView, CoreLocation и Firebase Messaging.
Версия 1.1.44 (46), временный Bundle ID `ru.tyotya.nanny.ios`, iOS 15+.
Рабочие Android-исходники не меняются: provenance/android-source.json, 15 проверенных хешей.

## Реализовано

- Фирменный интерфейс, нативные настройки, загрузка/ошибка/повтор, back и safe areas.
- WK cookies, выбор фото, JS-диалоги, строгий HTTPS/main-frame bridge, RU → DE fallback
  только начального GET. Вход native iOS не перенаправляется через досуговый домен.
- Геолокация по серверному аккаунту и активной собственной поездке либо явному графику.
  Свежесть/точность/назначение проверяются на сервере в транзакции. Голый uid/FCM не auth.
- Фон только по согласию, с системным индикатором; начало в foreground. При выходе,
  смене пользователя, отмене/завершении и отказе сервера старый scope прекращается.
- Передача координат продолжает использовать RAM-снимок cookies в фоне без вызовов WK.
  Секреты не копируются в preferences. GPS-точка при занятом HTTP сохраняется только
  для исходных uid/поездки и повторно проверяется на свежесть перед отправкой.
- Переход в навигатор после свежего решения сервера; fallback Яндекс.Навигатора в веб.
- APNs/Firebase: разрешение, token mapping/rotation, bind prepare → activate, отзыв при
  logout, device-only Keychain, защита от запоздалых ответов предыдущего аккаунта.
  Один системный баннер/звук; callback и cold-start маршрут проверяют владельца.
- Общий серверный фильтр карты скрывает дальнюю подачу, неизвестную точку посадки,
  устаревшие координаты и данные отменённой/законченной поездки от родителя.
- Privacy manifest для собственных required-reason API и native данных; фактический
  inventory манифестов SDK сохраняется в CI.

Код фона и push реализован, но это **не подтверждение работы на физическом iPhone**.
Подписанной IPA/TestFlight версии пока нет. Нельзя выдавать simulator/ad-hoc checks
за устройство или окончательную готовность к App Store.

## Сборка и проверки

Flutter закреплён: c197ca5199e9ee5661e865596c9c07294dfab51c (3.47.9, Dart 3.13.7).
Firebase Messaging 12.19.3 через SwiftPM, Package.resolved сохранён.
Текущие проверки закреплены на Xcode 26.2 / iOS 26 SDK; старые прогоны Xcode 16.4
подтверждали совместимость, но не пригодность SDK для загрузки в App Store.
Дополнительно компилируется unsigned arm64 Release archive без создания IPA.

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
node test/bridge_test.cjs
python3 test/config_preparation_test.py
php server/tests/ios_geo_test.php
php server/tests/ios_push_test.php
php server/tests/trip_visibility_test.php
# macOS:
flutter build ios --simulator --debug
python3 scripts/build_inventory.py
python3 scripts/test_simulators.py
```

Приватная CI-ветка: simfly777/project, codex/ios-nanny. Основная web-ветка не менялась.
Симуляторные тесты используют только локальную ad-hoc подпись, не Apple Team/profile.
Обычные тестовые аккаунты проверены в браузере на обоих app origins, без admin mask.
Активные production-заказы/очереди и реальные отправки не используются для QA.

## Внешние условия готовности

Нужно подтвердить Apple Developer доступ, Team ID и регистрацию Bundle ID,
подготовить сертификат/profile, APNs/Firebase и выполнить signed device acceptance.
Firebase iOS app уже создан; client plist хранится вне Git/webroot, подставляется
через DT_FIREBASE_PLIST. Release для устройства без этого файла не собирается.
Полное удаление связанных данных существующий backend пока автоматически не выполняет.

Подробный приёмочный сценарий и ограничения: docs/RELEASE_ACCEPTANCE.md.
Деплой server-компонентов: server/DEPLOYMENT.md.
Последний полный прогон: [43276869221](https://github.com/simfly777/project/actions/runs/43276869221) — успешно. Xcode 26.2 / iOS 26.2; unsigned arm64 Release archive, 104 серверные проверки, по 13 нативных тестов на iPhone 11/16/16 Pro Max и iPad Pro 13, 3 Flutter-теста и 5 config/preflight-тестов.
В разделе «Скриншоты и файлы» — 30 снимков этапов, с подписями условий проверки.
Заставка показана рендером настоящего storyboard; ошибка сети вызвана тестом.
Симуляторные снимки не подтверждают физический GPS/push и не заменяют рабочие
экраны после входа для карточки App Store.
Exact source SHA, CI и доказательства: IOS_WORK_CONTEXT.md.

Подготовка подписи и загрузки без собственного Mac: [инструкция](docs/APPLE_UPLOAD_RUNBOOK.md).
Проекты карточки и privacy/review notes: `store/`. Ручной workflow подписания
подготовлен, но до получения сертификата и профиля Apple не выполнялся.
