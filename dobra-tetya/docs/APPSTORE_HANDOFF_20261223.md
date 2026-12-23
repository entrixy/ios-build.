# «Добрая Тётя»: передача для App Store, 23.12.2026

Кандидат1.1.66(70), provisional Bundle ID ru.tyotya.nanny.ios. Это не заявление о готовности публикации. Team/зарегистрированный Bundle ID/занятые build numbers требуется сверить с оператором App Store Connect. Пароли и ключи в репозитории отсутствуют.

Перенесены из Android1.1.66: постоянный platform view при ошибке; машинка с бесконечной анимацией и согласованной фразой восстановления; версия снизу; нет кнопки повтора и технических секунд; внутренняя навигация не закрывается нативной заставкой; поздняя ошибка не закрывает готовую форму; автоматически повторяется только начальный GET до появления пригодного документа, не POST.

CI `.github/workflows/dobraya-tetya-appstore-check.yml` проверяет Dart/Flutter/JS/config, чистую Swift policy и компиляцию симулятора на macOS. Результат данного SHA смотреть в Actions, не переносить результат старой сборки на новый commit.
Manual signing/upload: `.github/workflows/dobraya-tetya-appstore-distribution.yml`, environment ios-release, перед запуском проверить параметры и секреты. По умолчанию upload=false, нет автоматической отправки на ревью.

Блокеры: native gateway/App Check адаптеры существуют, но основной запуск всё ещё использует прежние app-домены. Полная Android-parity единого origin dobraya.tyotya.ru/нового native UI не завершена. Нельзя исправлять это выключением проверки подписи, пакета, App Attest или подделкой native cookies. Нужны подтверждённые Apple Team/Bundle ID, Firebase iOS App Check/APNs и физический iPhone для приёмки. Новые серверные формы доступны в нативном защищённом контексте; не заявлять их работу в старом iOS-транспорте автоматически.

Подпись App Store, upload в App Store Connect и физические push/GPS/детский pairing в этой работе не выполнены. Подробный внешний отчёт с точным SHA и ссылкой CI передаётся отдельно; прежние source instructions/readme местами исторические.
