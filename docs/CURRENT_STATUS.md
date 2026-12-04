## 04.12.2026 — опубликована IPA 0.1.1(5), 2ef9e09; последняя визуальная правка проверяется

[IPA](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-0.1.1-5-2ef9e09.ipa)
и [пакет Windows](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-Windows11-0.1.1-5-2ef9e09.zip)
собраны из `2ef9e096487d40162e4dacdf3d1a464cc4097610`.
[Полный Apple-прогон 47247919460](https://github.com/entrixy/ios-build./actions/runs/47247919460)
прошёл: 358 Core, 72 hosted + 5 UI предварительных, 12 hosted + 4 UI резервных копий
с двумя повторениями, полный набор 289 hosted + 45 UI, обычный Store Release,
изоляция тестовых данных и приватности, архив arm64 personal Release.
Скачанные артефакты и сама IPA независимо проверены; публичные IPA и ZIP
повторно скачаны полностью и совпадают по SHA256.
IPA SHA256: `ea4202cac81ff5f3575cca56cbb6be51ad096feaa6072797cd4b4d7d82da427b`.

Просмотрены 71 исходный кадр XCTest; [галерея](https://entrixy.com/ios-design.php)
показывает эту сборку. Название объекта 13pt; источник и расстояние 11pt,
в одной строке под названием, расстояние после «Мой/Гостевой», как в Android.
Табы сохраняют размеры. На кадре GEO показаны настоящие для тестового сценария
149 м и оранжевая карточка; надпись «Скопировано» полностью видна.

Визуальная проверка выявила оставшийся дефект: текст «Закрыть» в окне сведений
BLE ошибочно использует квадратный стиль и переносится. В native `b88e6fc` /
public `19242397fb7dcf2c35261590e66daea380c8579e` исправлены широкая текстовая
кнопка и компактные шрифты отдельного UIKit-окна согласия на отчёты.
Регрессия проверяет действительную ширину и высоту кнопки до прежнего нажатия.
Синтаксическая проверка Swift прошла в Docker; полный Apple-прогон
[47259017565](https://github.com/entrixy/ios-build./actions/runs/47259017565)
ещё выполняется. Эти последние изменения не входят в опубликованную IPA 2ef9e09.

IPA требует локальной подписи Sideloadly; устанавливать поверх существующего
приложения. Проверка на физическом iPhone, BLE/GPS/звук/тактильный отклик
на устройстве и полная приёмка Android не подтверждены. Personal IPA без APNs
не обеспечивает доставку владельцу после приостановки процесса самой iOS.

Ниже — исторические записи; их «пока нет IPA» относится к предыдущим этапам.

## 03.12.2026 — исправления после проверки на настоящем iPhone, сборка 5 в работе

Промежуточная сборка 4 (`3e21fb7`) предоставлена по отдельному запросу для
ручной проверки: [тестовая IPA](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-TEST-0.1.1-4-3e21fb7.ipa).
Она не прошла полную приёмку и не содержит последних исправлений ролей и фона.
Следующая полная версия получает номер сборки 5, чтобы их нельзя было перепутать.

Проверка пользователем сборки 3 выявила функциональные и визуальные ошибки.
Её предыдущий зелёный CI подтверждал автоматические сценарии, а не аппаратную
приёмку. Готовой исправленной IPA пока нет.

В исходнике исправлены текстовое WebSocket-приветствие владельца (сервер Go
игнорирует бинарное), отдельный запрос разрешения GEO, медиарежим звуков с
проверяемым запуском, получение ревизии восстановленного объекта до создания
черновика редактора. Ревизии/CAS и защита от повторной физической команды сохранены.
Роли соединений разделены: при сворачивании сохраняется сокет владельца,
гостевые соединения закрываются. Для GEO гостя открывается временное соединение
до результата или истечения разрешённого окна. На одном телефоне могут быть
обе роли; закрытие гостевого сокета не закрывает сокет владельца.
Ручной доступ в фоне остаётся закрытым. Подписанные входящие запросы владельца
сохраняются до исходного срока и показывают уведомление, не запуская звонок без
нажатия владельца. События ключей обновляют проверенные данные и связки также
в фоне, пока iOS предоставляет приложению время исполнения. Просыпание после
приостановки самой ОС через APNs в personal IPA не обеспечено. Это ограничение
не снимается сохранением сокета и ещё требует отдельного решения доставки.
Обновление данных сервера больше не отбрасывает запрошенное изменение ключа:
редактирование ждёт завершения чтения. Новый исходник требует проверки Apple. Для настроенного GEO-события добавлен ограниченный
серверный путь владельца и гостя: разрешение конкретного объекта, подключение,
повторная проверка свежих координат, одна подписанная команда и настоящий ответ.
PIN и подтверждение не обходятся, просроченное событие не становится отложенным
открытием. Фоновая геолокация с разрешением «Всегда» включается ещё до
сворачивания; таймер разрешения, отзыв и неизвестный результат запрещают повтор.
Обновлены компактные розовые предупреждения, квадратные значки без рамок,
корзины, размеры текста, встроенные статусы ошибок, расстояние и оранжевая
зона GEO, копирование с подтверждением, движение строки при сортировке.
Сокет также сохраняется после подтверждённого завершения команды. В полный
интеграционный тест включён обмен с отдельным виртуальным контроллером:
реальные серверные онлайн/офлайн, свежий nonce, HMAC и подтверждённый результат.
Полный прогон сохраняет исходные кадры интерфейса для визуальной проверки.
Оригинальные пиксели логотипа помещены в один матовый Icon Composer слой
без теней, бликов и полупрозрачности; результат Home Screen ещё требует просмотра.

Локально: 358 Core, 48 Python, синтаксическая проверка Swift прошли.
Новые hosted/UI-регрессии, SDK, полный Apple-набор, Release и IPA ещё не проверены.
Отдельная проверка действующего сервера на удалённом затем синтетическом объекте:
числовая ревизия присутствует, сохранение phone→server с CAS успешно.
Физические сокет/BLE-команды инструментами не отправлялись. Сообщённая кнопка
«Протестировать» пока не найдена в форме iOS; её назначение не выдумано.

## 3 December: final personal IPA 0.1.1 (3) verified and published

Full Apple run [47040842424](https://github.com/entrixy/ios-build./actions/runs/47040842424) SUCCESS on public `312d2d7516323105dd3d88b4d051c943e36853bc` / native `8528ce2`. Actual retained logs confirm 357 core, 268 hosted and all 41 UI tests with zero failures, including both formerly failing confirmation-field cases. The separate two-iteration backup preflight also passed: 12 hosted tests and 4 UI executions, with encrypted Files export/import, replacement and wrong-password preservation assertions retained. Normal Store Release/privacy/fixture-isolation checks and the real iphoneos arm64 personal archive/package succeeded.

Both original artifact ZIPs passed API digest/size, CRC and safe-path verification. The downloaded 23982445-byte IPA was independently inspected: real platform-iOS arm64 application and VLCKit images, version/build 0.1.1/3, bundle com.entrixy.ios, iOS16 minimum, unsigned personal services boundary, privacy manifest, no test/bootstrap markers, and all1472 Product strings in each of seven languages equal the exact source. The package log verifies original source and compiled icon geometry. All four retained native regression screenshots were inspected.

[Windows ZIP](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-Windows11-0.1.1-3-312d2d7.zip) and [direct IPA](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-0.1.1-3-312d2d7.ipa) are immutable publications. Both public HTTPS files were fully downloaded and matched the verified local bytes. IPA SHA256 `e40a754910c2de539ce9dc862dd637eeffe70f8c44438e065e67b1b114e643ea`; ZIP SHA256 `8b9e0fc7a3844f3a2cc8625ed44628895e4c32bf3f46a1b5469416b68c5716bb`. ZIP includes the exact IPA, package metadata, checksums, Windows instructions and verification record. All earlier candidate links remain intact.

The input correction observes completion of the single actual keyboard fill before the unchanged exact-length assertions; no retyping, injected secret, relaxed assertion or product change was needed. Physical-device installation/interoperability remains unconfirmed and local Sideloadly signing is required. App Store/TestFlight/signing and hardware checks remain separate. Earlier pending/failure notes below are historical and do not describe this completed package.

## 3 December: full-suite password input observation
Full Apple run46973142819 on public6bb511f compiled the application and test products, passed357 core tests, the two-iteration backup/Files preflight, and all268 hosted tests. The complete41 UI tests finished with39 passes and2 failures at the immediate confirmation-field length checks (3 and6 instead of18). In both actual failure hierarchies, collected afterwards, both secure fields already contain18 bullets and Save is enabled. This differs from the earlier native password-generation interruption: the first field passed its length and Return assertions in both failed cases.

The UI driver now waits up to10 seconds for the actual secure-field accessibility value to reflect the single typed passphrase before retaining the existing exact length checks. There is no second fill, injected value, fixture change, or relaxed length/Return/Save/encrypted-roundtrip assertion. This change addresses the observed asynchronous input/snapshot boundary; it still requires a new complete Apple run. Product source and all Release/package gates are unchanged. No new IPA was produced by the failed run.

The original35803952-byte evidence ZIP was downloaded and SHA256-verified as f71d59fb2913aebdbbb233ed0e52844d7da87a8e7c0e5e56eaac91ab342dd91d; ZIP CRC and paths passed validation. Actual logs and both failure screenshots/hierarchies were inspected.

## 2 December: native password offer isolated
Independent Apple control public5d99195, run46475965710/job143453621242 passed compilation and four UI executions. Both own-password cases retained 18 characters in both actual UIKit secure fields with new-password content type; Return and confirmation preserved values and enabled Save. Baseline nil hint retained only one character under the native generation offer. Artifact15604705042 SHA25690af032647a2d76435e90e16300a9dc45411b9d10e739fa7be636a8eeeba87c8 verified locally (size, CRC, safe paths, actual traits and screenshot).
Main application restores original newPassword semantics; UI tests explicitly close the real native generation offer before entering their chosen fixture. Existing length, Return, confirmation, encrypted Files roundtrip and wrong-password assertions remain. This is a test interaction correction, not proof that the full product already passes. Full268 hosted/41UI, Release/isolation and new physical arm64 IPA remain mandatory for the current batch.

## Текущий пакет исправления сохранения — 30.11.2026

Опубликованный установочный кандидат остаётся 0.1.1 (2), public2ce52f0.
В подготовленном исходнике сборки3 системный экспорт заменён выбором папки
и согласованной атомарной записью с отдельным подтверждением замены.
Имя файла задаётся в форме резервной копии. Отмена и запоздалые callbacks
не должны менять ключи или дату успешного сохранения.

Основание: независимый UIKit EIB-контроль public0a75942, run46440673151,
job141924514930: Apple SDK и два настоящих UI-прохода прошли; во втором
подтверждена замена, оба повторных чтения вернули новые байты без изменений.
Это проверка способа записи, а не окончательная приёмка Entrixy.
Зашифрованные копии, полный hosted/UI-набор и Release/isolation/arm64 IPA
подготовленного приложения ещё требуют Apple-проверки. Аппаратная приёмка
не подтверждена. Ниже сохранены предыдущие результаты и ограничения.

Independent UIKit control829e647/run46430973962 BOTH NEGATIVE (expected diagnostic failures).
TXTjob141890340141: first actualSave/import PASS91.979s; second FAIL49.511s
ControlTests.swift42 missingSaved30s afterReplace. EIBjob141890340745 firstPASS38.686s,
secondFAIL48.287s same assertion. UIKit-only/noSwiftUI/Core/keys/AES app, retained
all sourcefiles, freshmatrixsimulators. Thus reproducible with ordinaryTXT and
EIB outsideEntrixy; doNOT keep guessingcrypto/model/presentation/sourcecleanup.
TXTactualgeneratedControlApp.swift byte-equal829generator, failurePNG601B...VIEWED;
providerlog also collisionPOSIX17→FPTrashOperation6306C63F→FileProviderControl.txt
movehintto.Trash/noSavedcallback. EIBsamefailedacknowledgement. These establish
system exporter replacement path failure, not a unique proprietary implementation bug.
TXTevidence15385745487,4708742B SHAede3f34a523cb461dade4e7321e852b90b64f2bc3e69eefd943e6aa359d4883e
EIB15386640864,4032163B SHA1c2b4d67072f902a5db81c1cc96a7ad1c51b7cdcd8384f3397fe604c6efb149e
both outerverified/safeZIP/extracted .local-checks/provider-txt-evidence andprovider-eib-evidence.
Next CONTROL workaround (no productApp changes yet): directory picker grantsselected
folder; FoundationNSFileCoordinator writes/new-file stagedmove without overwrite,
explicitownReplaceconfirmation thenData.atomic forreplacement. NeverOSexporterTrash.
Samefreshpayload/perlaunch/importbyteequality/tworounds/TXT+EIB independentjobs.
Per-launch JSONreceipts preserve destinationlastcomponent/read_matches/newlaunchID
withoutcache-clearingrace. Need actualUIreceipt toprove selectedfolder location.
Apple supportedfolder+coordinator docs:
https://developer.apple.com/documentation/uikit/providing-access-to-directories
https://developer.apple.com/documentation/foundation/nsfilecoordinator/writingoptions/forreplacing
Atomic+withoutOverwriting MUSTNOTcombine; newfile stagedData+moveItemrefusesexisting;
explicitreplace usesData.atomic. FSconsent/invalidnames/directory/cancellation checked
locally viaEXACTwriter3Swiftcases PASS with FAKEscope+coordinator, REALfileIO only;
NOTApplecoordination/permissionproof. TemporaryCoretest removedfinally. Initial
privateharness escapedbackslashbadly, fixedrawstring; finalPASS afterOptionSetchange.
CurrentSwiftparse/generatedJSON/48Python PASS; actualAppleAtomicControlpending.
OriginalEntrixyfull264/41/Release/finalIPA goal remainsactive/unfulfilled.

Apple012709e/run46426881122/job141876009573 TERMINAL FAILURE on actualARM64.
prepared-device.json provesarm64/iOS26.2;357Core/SDK/preflightPASS.4hosted executions
PASS. Files1stPASS79.575s;2ndFAIL78.931s unchangedline501 Saveacknowledgement30s.
Actualsystemlog ALSO EEXIST→FPTrashOperation733E18D3→oldEIBmovehintto.Trash,
no finish record. SamefailureacrossIntel/ARM; hostchange doesNOTfixit. Donot
claimOSrootunique ordeadlock fromidledaemon samples/absenceoflogalone.
Artifact15384176696,17482335B,outerSHA
369c2c20430ae882787b44a104e85bb6aa045a862f182cab631dcea2b422edcd
verified/extracted78files native.local-checks/012709-arm-files-evidence.
Next independent UIKit control, NOT substitute for Entrixy acceptance: generated
small app has NO Entrixy/Core/storage/SwiftUI code; directly presents UIKit
UIDocumentPicker export/import, retains all sourcefiles, checks fresh randombytes.
Two separate clean job/simulators TXT and EIB (sameUTI declarationsforEIB), each
2actualroundtrips+Replace with SAME30s callback assertion. This distinguishes
app/presentation/UTI dependencies before another productguess. Logs/samples/
actualfailure screenshots retained; no IPA/userinstallation/data involved.
Localgenerator actuallyran, JSON/matrix validated, bothSwift sources parsePASS
(NOTAppleSDK). Existing48Python PASS. ActualcontrolSDK/UI resultpending.
Originalfullgoal/264hosted/41UI/Release/finalIPA unchanged andstillmandatory.
Delivered2ce52candidateunchanged; no newEntrixyappfixoracceptedreleaseclaimed.

Applef7a7e3b/run46416149673/job141839230815 TERMINAL FAILURE.
357Core/healthySim/Debug+alltestproducts SDK PASS.4hosted lifecycle executions PASS.
Files first complete round PASS522.818s; second FAIL394.853s at unchangedline501
«Files save was not acknowledged» after Save+Replace. Full264/41/Release skipped.
Actual provider diagnostics FINALLY retained+read:904438B/5434loglines,2service
samples,collector errors=[]/logexit0. Artifact15380782124,20199643B outerSHA
4dcdd5330d8431eacd996f02f99ea181e6671b317e000da2fd20a5234c4538a8
verified/extracted66files native.local-checks/f7a7-files-evidence. FailurePNG viewed.
Observed boundary:13:05:20 EEXIST/POSIX17 collision+FP-1001;13:05:50 system
DocumentManager starts FPTrashOperation A892ECA6; FileCoordination reports move
hint oldEIB→.Trash. NO finish record for that operation before teardown; repeated
DocumentManager Failed openingURL:2. This localizes failure but does NOT prove
unique OS root cause. CONTAINER_NOT_FOUND class2 falls back successfully toclass4;
not proof of app entitlement error. XPC interruptions occur13:07:08 aftertest,
not evidence they caused hang. Daemon samples are idle, NOT proof of deadlock.
Next controlled environment comparison: ONLY fullworkflow runner label switches
Intel→macos-15 (AppleSilicon). Same App/Core, Xcode26.3/iOS26.2 target, generic
build architecture settings, two realFilesrounds/Replace/30s, all264/41 and all
finalgates unchanged. Official available image verified:
https://docs.github.com/en/actions/reference/runners/github-hosted-runners
https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md
This is a diagnostic comparison, NOT an appfix/acceptance claim or test waiver.
Candidate2ce52 remains delivered/unaccepted; originalgoal staysactive.

Fullauditb6e88ed run46406825779/job141807230470 TERMINAL FAILURE confirmedREST.
Annotations explicitly confirm Debug step timed out30minutes; no compilererror
atretainedtail. Actual simulatorprepare log finalbootstatus timedout300s after
2coldattempts. So Files/full/Release/IPA acceptance did NOT execute inthisrun.
Real CI defect: continue-on-error:true suppressed preflight failure and allowed
30minutes of compile on a known-unhealthy runner. Removed suppression; normal
GitHub success gating now skips tools/projects/SDK on failed readiness. Always
cleanup/evidence/finalhealthgate retained; no test waivers/timeout increases.
Regression on existingworkflowcontract FAIL-before at suppression flag; all48
Python PASS afterfix. App/Core unchanged from delivered2ce52 candidate. Original
fullgoal active; final acceptance and Files root cause still outstanding.

User again explicitly demands packaging after nearly a day. Prepare a separate
INSTALL CANDIDATE while retaining the FULL original goal and unchanged full CI.
New workflow only ci/install-candidate: genuine AppleCore, Debug reference,
normal StoreRelease/privacy/isolation, genuinearm64 personal archive, normal IPA
inspection + explicit application_acceptance=pending / complete checks=false
and known simulator Files Replace hang in TEST-STATUS.txt. No physical/UI claim.
Existing functional-port.yml byte-exact to b6e88ed; NO gates weakened, NO useful
run cancelled. Candidate does NOT complete goal/substitute final accepted IPA.
48localPython PASS incl candidate checksum/source preservation, rejection of
changed/external payload, and independent workflow contract. Actual candidate
IPA still pending; do not claim built/published until actual artifact verified.
User was told this is an installation candidate, not final accepted release.

Apple21a4521/run46399292578/job141781252354 FAILED:357Core/SDK/preflight PASS,
4hosted executions PASS; Files1st PASS315.428s,2nd FAIL169.833s line501 after
Replace (same30s acknowledgment assertion). Actual failure PNG viewed: empty
provider/spinner. Full/Release/IPA skipped. Artifact15371774372,16537674B,outerSHA
07aca6e82ca1402abe00e095a6914c693d6fd2997f9f2d6e5f16be42da133d6d verified,
66files native.local-checks/21a452-files-evidence.
IMPORTANT AGENT ERROR: collector directory backup-files-diagnostics was NOT in
workflow upload allowlist, so actual system logs/samples were NOT retained and
cannot be recovered from this downloaded artifact. Do not pretend they were read.
Fix adds exact directory to evidence upload and prints safe collection summary.
Meaningful regression runs mocked read-only collector creating all4real local
output files, then checks EACH against actual workflow upload paths. BEFORE fix
FAIL: provider-services.txt missing; AFTER fix45Python PASS. Checks original
XCTest result/read-only bounds remain; no product/UI/assertion/gate change.
Next Apple run must actually retain and inspect system evidence before app edits.

Apple7767a52/run46392497692/job141758169272 FAILURE: Core357/SDK/preflight PASS;
4hosted executions PASS, including actual temp-file bytes/lifetime/cleanup.
Actual Files first round PASS233.440s; second FAIL192.803s line501 after Replace,
missing acknowledgement30s. Safe trace shows separate AUT pids54727/60344, first
completion + import sandbox copy=true; second prepared1045bytes/no completion.
Failure PNG viewed: same empty provider/spinner, no outstanding Replace alert.
Thus explicit UIKit export ALSO did not resolve it; unique system cause unproved.
Artifact15369401856,17085210B,outerSHA
 d8bdff2f74d782dc67bbb4b741e62e11a138b03c88471edb795989789c12d744
verified/extracted67files native.local-checks/7767-files-evidence. Full/Release/IPA skipped.
Next source changes diagnostics only: immediately after exact Files testcase
failure, before simulator cleanup, retain bounded15m unified log filtered to
FileProvider/FileCoordination and up to4 simulated service samples from launchctl.
Only GitHubActions disposable simulator, read-only/no service restart/no retry/
no provider file edits. Collection failures cannot replace original XCTest result.
No additional product guess or weakened acceptance; same test/gates retained.
Local44Python PASS; actual collected system evidence pending next Apple run.

Apple2e32b76/run46386865670/job141739286472 TERMINAL FAILURE.
357Core/SDK/preflight PASS; focused4hosted executions PASS. Files1st PASS182.488s;
2nd FAIL133.337s line501 after Save+Replace, unchanged30s missing acknowledgement.
Actual safe app trace proves import sandbox copy=true in first round, and separate
AUT pids49019/53964 for the two rounds. Second records prepared1045bytes, no
completion. Thus import-copy did NOT resolve replacement hang. Screenshot viewed:
provider empty/spinner/no remaining alert. No unique OS cause established.
Artifact15365645553,19698282B,outerSHA
c080414e40107b2e35c36311d2a8e7f96d555decb12221ec8ff03f9292905ba1
verified/extracted74files native.local-checks/2e32-files-evidence. Full/Release/IPA skipped.
Next source exports an already-written atomic EIB through UIKit document picker
forExporting:[url],asCopy:true, replacing SwiftUI fileExporter/FileDocument provider
bridge. Same default filename, real Replace, 2roundtrips and30s assertion unchanged.
Owned unique temp directory retained through binding reset/cancel until matching
delegate result, removed afterward; stale callback cannot remove another source.
Active pending export blocks repeated preparation/new operations. No user source
files deleted. Native Cancel remains; swipe dismissal disabled during export.
Existing hosted case adds real temp-file content/lifetime/removal/duplicate checks.
Apple UIKit behavior remains UNVERIFIED until same real Files scenario passes.

Apple8c95308/run46377905293 TERMINAL FAILURE:357Core/SDK/симулятор PASS.
Focused BackupPresentationTests:4/4 executions PASS (2methods twice).
Files first round PASS268.783s; second FAIL314.169s after Save+Replace:
«Files save was not acknowledged» within unchanged30s. Full264/41/Release/IPA
SKIPPED. Lifecycle protection is verified by hosted tests but does NOT fix
FileProvider replacement hang. Artifact15359254257 verified outerSHA
5117af553b96b581c47f853d39a334b5633cb24573418eb84aedd963dafc5bf5;
failure frame viewed: empty provider grid/spinner/filename, no outstanding alert.
Next source uses UIDocumentPickerViewController(forOpeningContentTypes:asCopy:true)
for backup import, not an open-in-place provider URL. Apple docs specify selected
file copy: https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller/init(foropeningcontenttypes:ascopy:)
One-shot delegate ignores late cancel/duplicate selection. Existing hosted reader
case additionally checks routing/cancellation; same Files roundtrip/Replace twice,
30s assertion and all final gates remain unchanged. No unique OS root cause claim.
Safe DEBUG/simulator/stage-two trace now retained for ownerObjects route and at
Files case completion before later cache reset; no passwords, URLs or contents.
Local43Python PASS + Swift parse PASS (not Apple typecheck/runtime).
New iOS behavior/complete acceptance/arm64 IPA still UNVERIFIED.

Apple d13cf5f/run46370712690: Core/SDK/симулятор PASS. Первый настоящий Files
round-trip ПОЛНОСТЬЮ PASS166.176s: Save→Browse→выбор EIB→неверный пароль отказ→
верный пароль preview1owner/0guest→Cancel→исходныйобъект. Второй159.595s FAIL:
Save и Replace нажаты, затем системный export spinner без callback/«Копия сохранена»
за30s. Кадр/AX просмотрены. Полный набор/Release/IPA не запускались.
Уникальная первопричина внутри FileProvider не установлена; нельзя выдавать это за
доказанную потерю данных. Найден самостоятельный дефект жизненного цикла:
removeSharedFile даже без активного share очищал manager.exportData, используемую
fileExporter. Regression на ТОЧНОМ controller-коде с fake manager/observable вLinux
воспроизвёл nil-вместо-20bytes ДО и прошёл после; UIKit этим не проверен.
Теперь каждая явная операция имеет новый UI-context, immutable exportDocument
живёт до завершения даже после isPresented=false/Cancel, stale callbacks другой
операции игнорируются, неактивный share-dismissal не очищает экспорт. Apple id()
сбрасывает состояние view: https://developer.apple.com/documentation/swiftui/view/id(_:)
Тот же hosted cancellation-case усилен реальным ciphertext/password и двухсеансовыми
assertions; число264/41 не меняется. Этот класс (2hostedcases) теперь входит в
раннюю проверку вместе с2Filesраундами. Полный набор остаётся нефильтрованным.
Добавлена толькоDEBUG/simulator/stage-two диагностика числа bytes/событий/UUID
контекста, без паролей/ключей/телефонов/содержимого. Новый UI ещё НЕ выполнен;
повторная замена не объявлена исправленной до PASS прежнего сценария.

Apple0d237ce/run46364845329 прошёл357Core/SDK/подготовку симулятора и остановился
на обоих focusedFiles до Save:189.812s и167.208s,2/2FAIL. Actual error line484:
чтение navigationBars.staticTexts.allElementsBoundByIndex.map(label) ломается
из-за UILabel modern/legacy AX type mismatch. Оба кадра/дерево сохранены; один
кадр просмотрен, provider root точноимеетидентификатор
DOC.browsingRoot Source: com.apple.FileProvider.LocalStorage, Title: На iPhone.
Локальный driver теперь читает название из стабильного root identifier через
any-element query; обход массива UILabel/StaticText устранён. Сценарии/пароли/
проверки/гейты не изменены. Повторный запуск ещё НЕ выполнен и НЕ разрешён этим
описанием. Пользователь обеспокоен неограниченными повторами; предложено обсудить
результат текущего запуска перед следующей сборкой. Выбор пока не получен.

Apple800ac9b/run46360646839 завершён отказом focusedFiles до полного набора.
SDK/Core/симулятор прошли. ActualPNG/AX просмотрены: системное окно выбора папки
«На iPhone», Save доступна, filename TextField отсутствует. Требование поля было
ошибочным предположением driver; данные не устанавливают потерю exportData,
поэтому продуктовый код наугад не меняется.
Driver использует настоящее стандартное имя, Browse и локальный provider; учитывает
NBSP и подтверждение Replace. Каждый раунд вводит НОВЫЙ пароль через UI: старая
копия не может пройти правильный пароль. Если provider добавляет номер копии,
выбирается последнее имя в natural order; без новой успешной расшифровки PASS нет.
FocusedFiles выполняется2раза для последовательных сохранений, не как retry после
неудачи; любой отказ оставляет job failed. Затем — весь нефильтрованный264/41.
43Python/Swiftparse прошли; реальное новое выполнение UI ещё требуется.

Финальный8ced1ea на новомrunner(run46350661390/job141623176248) прошёл357Core,
Debug SDK и264/264hosted. Все3новые recovery-сценария PASS; actualUI report0/0
показывает честное отсутствие автоматического восстановления (кадр просмотрен).
40/41UI PASS. Единственный отказ — новый Files driver после УСПЕШНОГО реального
сохранения: он выбрал «Недавние», где на actualкадре/AX нет недавно открытых
документов, и не перешёл к папке. Это ошибка навигации теста, не доказательство
потери файла приложением. Пароль/импорт в этом проходе ещё НЕ проверены черезUI.
Исправлен driver: уникальное имя через настоящий editing menu (исключает старые
копии при focus+full), «Обзор» → локальный provider/папка назначения; все проверки
пароля, содержимого и сохранности оставлены. Краткое назначение экспорта сохраняется
отдельным test attachment. Один focused Files-case теперь сначала проверяет этот
ранее отказавший путь, затем при успехе исполняется прежний НЕФИЛЬТРОВАННЫЙ
полный264hosted/41UI. Неуспешный focus не может дать зелёный final/package.
Это осознанная ранняя проверка известного отказа, без повтора после неудачи.
Продуктовый код после8ced не изменён; новое выполнение настоящего UI ещё впереди.

Пакет сообщения восстановления и настоящего Files UI подготовлен для следующего
полного Apple-прохода. Фактический screenshot547 доказывает исходную ошибку;
3изолированные проверки Summary-кода/синтаксис/семь таблиц1467ключей проверены.
Новые264hosted/41UI ожидают выполнения. Полезный27095a3 продолжает работу;
concurrency cancel-in-progress=false позволяет поставить следующий пакет в очередь
без отмены текущего. Следующие записи о локальных изменениях — история подготовки.

В том же локальном пакете добавлен настоящий UI-сценарий Files: экспорт
синтетического owner-objects в зашифрованный EIB через системный диалог, выбор
этого файла обратно, отклонение неверного пароля, проверка содержимого верным
паролем и отмена до серверного переноса. Проверяет исходный объект после отмены;
сетевых/физических команд не выполняет. Это новый41-й UI-case, пока НЕ ВЫПОЛНЕН
на Apple; успешный swift parse не считается доказательством работы Files.
Следующий финальный Apple-набор должен исполнить264hosted/41UI без фильтров.
Текущий27095a3 (261/40) этих изменений не содержит; не отменять его.

Новая находка по фактическому кадру547 owner-recovery-report: восстановлено0
объектов/0ключей, но показано «Доступ восстановлен». Причина: сообщение выбиралось
только по needsReview, без количества подтверждённых восстановлений. Подготовлено
общее completionMessageKey для сообщения операции и отчёта: отдельно0+ручная
проверка, пустой источник, частичное и полное восстановление. Добавлены2ключа во
все7таблиц (теперь1467), частичный результат без указания открыть уже открытый отчёт.
3изолированные проверки ТОГО ЖЕ Summary-кода выполнены Swift/Linux PASS (временный
тестовый файл удалён; stub только ProductText fallback). Swift parse PASS.
Добавлены3hosted-сценария/проверки и усилен существующий реальный UI-case.
Apple hosted/UI этого исправления ЕЩЁ НЕ ВЫПОЛНЕНЫ. Текущий полезный27095a3CI
не отменяется; эти изменения пока локальные, в него не входят. Не выдавать его
возможный IPA за окончательное исправление этой новой находки.

Apple public547bdec/run46323635819 завершён FAILURE только на лимите Release:
GitHub annotation: Store Release остановлен после30минут; retained release-build.log
заканчивается CompileSwift arm64, ошибки компилятора не содержит. Предыдущий
успешный такой этап81c занял28мин35с. Не установлен отдельный дефект приложения.
357Core,261/261hosted и40/40UI прошли. Сохранена полная контактная квитанция:
registration/create/edit/delete=true, один UUID/ID275, journal0. Нынешняя фиксация
квитанции пережила последующий LocalReset. Строгие проверки не ослабляются.
Теперь после сохранения xcresult-кадров удаляется только собственный одноразовый
симулятор; прежний final cleanup сохранён и допускает уже отсутствующее устройство.
Это освобождает ресурсы перед оптимизированной компиляцией; влияние нагрузки на
предыдущий тайм-аут отдельно не доказано. Release получает60мин вместо30,
общий job240 вместо180; все архитектуры, privacy/isolation, тесты и IPA-gates те же.
Исходники приложения/ресурсы/XCTest не меняются. Новая IPA пока не собрана.

Apple public81c14cc/run46307353279 завершён FAILURE после успешных тестов:
357Core,51hosted/7UI раннего этапа, затем261/261hosted и40/40UI общего набора
прошли. Оба запуска рисования карты прошли без изменения кода карты. Debug SDK,
Store Release/privacy/isolation и arm64 archive/package тоже прошли.
Отказал последующий сборочный контроль отчёта контакта: он читал Caches уже после
успешного LocalReset UI-теста, который по назначению очищает весь кэш приложения.
Отчёт раннего контактного UI сохранён, отчёт общего прохода был удалён сбросом.
Это установленная ошибка момента сохранения доказательства; поведение сброса
не изменяется. IPA не был сохранён для выдачи, поэтому его файл не объявлен
независимо проверенным по одному package.json.
Теперь строгий отчёт настоящего сервера сохраняется вне приложения сразу после
успешного контактного XCTest-case, до последующих сценариев. В конце проверяются
та же запись и её неизменность; старые отчёты удаляются перед запуском. Отсутствие
контактного case, любое неполное подтверждение или ошибка наблюдателя оставляют
запуск неуспешным. Исходная ошибка XCTest имеет приоритет над ошибкой диагностики.
Regression воспроизвёл удаление отчёта поздним сбросом, после исправления43Python
PASS. Общий набор теперь выполняется один раз перед Release и IPA, без выборочных
фильтров; ни один hosted/UI-case не исключён. Ручной диагностический CLI сохранён.
Автоматическая отмена полезного текущего CI отключена. Новый Apple-проход ещё
предстоит; исходники приложения и сами XCTest-сценарии в этом пакете не менялись.

Apple public61aa079/run46292988126 завершён FAILURE.357Core, Debug SDK,
51/51выборочных hosted и6/6UI, Store Release/privacy/isolation и arm64 archive/
package прошли. Контактный отчёт скачан: регистрация/создание/правка/удаление
подтверждены настоящими снимками сервера, один UUID/ID, журнал0. Просмотрены
исходные PNG значка, отступов и обоих состояний восстановления.
Общий набор:261hosted,3ошибки в одном сценарии копии после сетевого тайм-аута
host_claim/meta. В UI первый сценарий прошёл, проверка рисования маршрута не
дождалась нового маршрута; следующий тест остановился на Terminate приложения
и оставался без новых действий до общего лимита5400с. Цельный xcresult не был
закрыт, кадр/стек причины зависания потерян. Готовый IPA не сохранён для выдачи.
Добавлен отдельный предел300с БЕЗ НОВЫХ ДЕЙСТВИЙ одного XCTest-case; активные
действия продлевают только этот предел, общий5400с сохранён. Перед остановкой
сохраняются ограниченные снимок/стек своего приложения/службы симулятора.
Новый regression сначала воспроизвёл ошибочное завершение активного теста по
общей длительности, после учёта действий38Python PASS. Повтор сценариев не
добавлен; отсутствие диагностики не превращает отказ в успех. Карта включена
в ранний выборочный набор. Причина её зависания пока НЕ установлена/исправлена.
Живой тест копии теперь проверяет обязательное сохранение исходного плана,
личности и нулевых перемещений при сетевом отказе preflight, затем допускает
ровно одно явное продолжение и требует прежний полный результат. Другие причины
не повторяются. Проверка синтаксиса Swift PASS; новый Apple runtime ещё впереди.
Три русские подписи камеры и актуализация карты сценариев уже в native54fd3.

Apple public61aa079/run46292988126:357Core, Debug SDK и этап выборочных
сценариев PASS. В него включены51hosted и6UI; обязательная проверка отчёта
контакт → регистрация → создание/правка/удаление на сервере также завершилась
успешно. Сохранение кадров компоновки PASS. Store Release/isolation выполняется;
полный общий hosted/UI и arm64 IPA пока не приняты. Подробный журнал и отчёт
ещё предстоит скачать и проверить после завершения job141440562842.
Это результат кода до трёх новых русских подписей камеры: «снапшот»/JPEG snapshot
заменены на «снимок». Ключи всех1465строк сохранены; новые значения ещё не вошли
в Apple-сборку. Перед выпуском требуется проверка окончательного исходника.
Настоящий отдельный WSS-замер с временным синтетическим ключом: первый guest_ok
за7мс, повторный с тем же ключом за5000мс, после паузы5.1с — за41мс. Все три
входа приняты; ключ отозван, команд0. Это подтверждает задержку повторного входа,
а не поведение quiet-close из локального серверного исходника. Успешный текущий
цикл ключей подтверждает сценарий с общим допуском hello; один проход не доказывает
единственную причину всех прежних ENOTCONN/CancellationError.

Ниже сохранена история предыдущих проходов; её pending-статусы не заменяют
результат конкретного исходника выше.

Apple publicc08e87e/run46288778903 завершён FAILURE:354Core/Debug SDK PASS,
50/51hosted и4/6UI PASS. В живом цикле только CancellationError без прежней
ошибки имени; точный этап броска не был записан. Новая диагностика сохраняет
только имя этапа/domain/code/Task.isCancelled, без ключей и тел ответов.
Сервер w/server.php HELLO_MIN_INTERVAL_S=5 закрывает повторный hello того же
key_id/device_id без ответа. Клиент выполнял snapshot и запуск watcher подряд,
в том числе через разные GuestAPI. Добавлен общий отменяемый допуск перед
отправкой hello: раздельно по серверу/гостевому ключу или владельцу, с проверкой
конкурентных ожидающих. Deadline чтения запускается после допуска; команды
управления не повторяются. Связь ограничения с конкретным CancellationError
ещё требует подтверждения на настоящем iOS/сервере; это не объявление его
исправленным. Локально357Core и34Python PASS; синтаксис app/UI-тестов PASS.
Просмотренные исходные кадры: Contacts показывает один Single, но AX содержит
два remote-view дерева; тест выбирает последний hittable элемент и по-прежнему
проверяет точные имя/номер и серверные создание/правку/удаление. Wi-Fi текст
правильный, строка домашней сети ещё ниже viewport; тест прокручивает к ней
перед проверкой существования/доступности. Неполный контактный receipt сохранён,
все четыре подтверждения false: текущий UI не дошёл до сохранения.
Новые изменения ещё не прошли Apple SDK/runtime/full/Release/isolation/IPA.

# Исправления после проверки на iPhone —29.11.2026

Apple public719ee85/run46285556489:354Core и Debug SDK PASS; все6UI PASS,
включая полный контакт → создание → редактирование → удаление (193.669с).
Живой гостевой refresh отказал с NSPOSIXErrorDomain:57, taskCancelled=false;
метаданные не были обновлены, состояние offline. Изоляция сессий этот отказ
НЕ устранила. Данные владельца подтверждали новое имя, поэтому отказ чтения
нельзя считать доказательством неверно сохранённого имени.
Документация Apple URLSessionWebSocketTask прямо указывает очередь отправок до
handshake; гипотеза о необходимости задержки перед hello не подтверждается.
Теперь живой тест проверяет реальное поведение при разрыве: только точный
ENOTCONN57 без отмены задачи допускает наблюдение существующего production
reconnect, без дополнительного refresh/rename из теста. До12с должны появиться
connected, свежий checkedAt и точное новое имя; прежние ключи и пустой журнал
обязательны. После успешного чтения прежнее немедленное требование сохранено.
Это проверка самостоятельного восстановления после сетевого отказа, не заявление
о починке ENOTCONN. Новый путь ещё не выполнен на Apple.
Серверный allowlisted отчёт контактного UI теперь сохраняется также при сбое
другого hosted-теста. Исходная ошибка всё равно возвращается; неполный отчёт не
делает проход успешным. Regression воспроизвёл пропуск отчёта до исправления,
после —34Python PASS. Swift syntax нового hosted-теста PASS. Core не изменялся.
Полный набор/Release/isolation/arm64 IPA после focusfailure ещё впереди.
Источник: https://developer.apple.com/documentation/foundation/urlsessionwebsockettask


Apple publicc27f150/run46281327897 завершён FAILURE:352Core/Debug SDK PASS.
Сбой немедленного guest refresh воспроизведён: старое имя, checkedAt не обновлён,
connection=offline, busy=false. Значит, чтение не завершилось; это не доказательство
неверно сохранённого имени. HTTP API200/WSS101 без429/503; серверные лимиты не
объясняют отказ. Подготовлена изоляция времени жизни каждого гостевого WebSocket:
отдельный ServerHTTPSession для snapshot/live, сохраняемый до закрытия. Глобальная
смена сетевых правил по-прежнему отменяет все соединения. Пока это проверяемое
исправление возможного взаимного влияния закрытия/повторного подключения, а не
доказанная причина исходного сбоя; обязательна проверка на Apple с прежним
немедленным assertion без задержек и повторов. DEBUG сохраняет только domain/code
ошибки чтения и признак отмены задачи для диагностики перед первой ошибкой теста.
Две новые проверки выполняют настоящие URLSession-запросы с управляемым URLProtocol:
закрытие отдельного соединения не отменяет соседний запрос; сетевой запрет отменяет
оба и запрещает новые. Локально354Core и33Python PASS; Swift syntax app/test PASS.
В UI контакт дошёл до редактирования с правильным номером, но тест поставил курсор
перед последним словом и удалил только префикс. Просмотрен исходный кадр. Ввод
исправлен на системное «Выбрать всё», точное новое имя и неизменный номер обязательны.
Эти новые изменения ещё не прошли Apple SDK/runtime. Full/Release/isolation/IPA
после c27 focusfailure не выполнялись, нового установочного файла пока нет.


Apple publicbaf0185/run46276661469 завершён FAILURE:352Core, Debug/alltestproducts
и51/51выборочных hosted PASS;5/6UI PASS. Просмотренный кадр контактного теста
показывает созданный объект в «Управлении». Форма закрылась, сетевой запрет исчез.
Тест искал object-settings-owner на вкладке «Управление», хотя эта строка находится
в «Настройках». Исправлен явный переход после завершения сохранения; далее
сохранены проверки редактирования, удаления и настоящих серверных снимков.
Живой цикл гостя прошёл с дополнительными чтениями, но прежний сбой имени ещё
не закрыт: эти чтения добавляли задержку. Непосредственная проверка имени после
rename+refresh возвращена ПЕРЕД ними, без ожиданий и повторов; последующие
строгие чтения сохраняют диагностику владельца и сервера даже при её неуспехе.
Новые изменения тестов прошли Swift syntax/diff; повтор Apple ещё впереди.
Release/isolation/full/IPA в baf не выполнялись после неуспешного UI.


Apple public8715fed/run46273667656 завершён FAILURE:352Core и Debug/alltestproducts
PASS. Выборочный набор фактически выполнен:50/51hosted и5/6UI прошли. Исправленный
запуск xctestrun больше не тратит старт тестов на повторное разрешение пакетов.
Все19Backup,3AndroidMigration,4OwnerRecoveryModel и настоящие Android owner+guest,
перенос копии с восстановлением сервера и регистрация прошли. Иконка, отступы,
объяснение Wi-Fi и оба экрана восстановления прошли UI.
Контактная форма подставила имя/выбранный номер, но сохранение было заблокировано:
просмотренный PNG показывает network_policy_blocked. Причина тестового профиля:
StageTwoRoot создал настоящий router, но не вызвал prepareServerRouting, который
есть в LiveAppRoot. Добавлен тот же запуск только для явного синтетического
contact-профиля; проверка создания/правки/удаления на сервере сохранена целиком.
Второй сбой остаётся открытым: гость после rename+refresh показал прежнее имя.
Живой access log подтвердил number_update200 и последующие guest API200, не429.
Добавлены отдельные строгие чтения owner metadata и fresh GuestAPI WSS snapshot,
а также безопасные признаки refresh в сообщении ошибки; прежняя проверка нового
имени не ослаблена и не заменена ожиданием. Причина пока не установлена.
Новые изменения прошли Swift syntax; это ещё не Apple SDK/runtime. Release,
isolation, полный набор и новый IPA после неуспешного focus не выполнялись.


Дополнительная проверка UI → настоящий сервер подготовлена отдельным пакетом:
системный контакт → «Сохранить» → автоматическая регистрация → изменение имени
→ удаление. Профиль использует случайную синтетическую идентичность, настоящие
OwnerAPI/ServerPrivacyRouter и обычные экраны; звонков и команд управления нет.
Невидимый наблюдатель DEBUG/simulator сверяет сохранённые данные с фактически
полученными снимками сервера. Строка в локальном списке сама по себе не считается
успехом. CI требует подтверждённые создание, изменение и удаление одного UUID/ID,
нулевой журнал действий; устаревший отчёт удаляется перед каждым проходом.
В отчёт не входят реквизиты, ключи, номера телефонов или тела ответов.
Пока подтверждены только локальные unit-проверки наблюдателя/формата:26Python,
исполняемый Swift с синтетическими снимками и210app/test syntax. Настоящий iOS/UI/
HTTPS-проход нового пакета ещё НЕ выполнялся. Запуск da4b2b9/run46268758285
завершён:352Core и Debug/alltestproducts Apple SDK PASS. Тесты не стартовали:
команда test-without-building повторно открыла проект и разрешала пакеты почти
весь предел запуска300с. Это не успешная runtime-проверка. Выборочные тесты теперь
используют точный собранный xctestrun, как полный набор; предел300с, assertions и
запрет повтора сценариев сохранены. Новый regression сначала воспроизвёл прежнюю
команду и упал; после исправления33Python pipeline/package/process проверки PASS.
Фокусный и полный xcresult разделены, кадры берутся из точного фокусного результата.
Следующий общий Apple-проход включает этот запуск и новый UI → сервер сценарий.

Apple run46251431029/publice88ddf4 завершён SUCCESS:333Core,239hosted,
35UI, Debug/Store Release/isolation и настоящий arm64 personal archive прошли.
Xcode26.3; SDKiphoneos26.2 по package.json. Это предыдущий исходник, до новых
исправлений иконки, отступов, Android-копий и подготовки восстановления сервера.
Его IPA не выдаётся как результат последнего пакета. Скачанные build evidence
проверены SHA256009cfae9ffe9ae97acec4ea540bdf45076d3553060b34a8412386bffc979ba7b.

Готовится следующий пакет0.1.1/build2. Apple run46261611459/public693e73a
завершился FAILURE:350Core PASS, Debug/alltestproducts PASS,34из35hosted и4UI
PASS. Единственный неуспешный сценарий ожидал403/disabled после отзыва вместо
реального404/not_found: сервер атомарно удаляет родительский ключ и потомков.
Проверка исправлена на точный404 и усилена настоящими снимками владельца:
до отзыва должны существовать2ключа, после — ни одного. Доступ обоих гостей
непосредственно до отзыва по-прежнему обязателен. Проверки не ослаблены.
Просмотрены исходные PNG домашнего экрана и отступов из этого запуска: знак
сохраняет исходные пропорции, разделы разделены. Контактный UI-сценарий прошёл.
Release/isolation/IPA и полный набор в этом запуске не выполнялись после ошибки.
Последующие изменения восстановления в этот запуск не входят. Локально352Core
PASS. Следующий run46265045878/publicf8c1ade прошёл352Core Apple CryptoKit,
но не собрал Debug из-за неоднозначного выбора транспорта в DEBUG-only профиле
симулятора. Вложенное условное выражение заменено явным присваиванием типа
OwnerTransport; исходная ошибка и исправление отдельно воспроизведены Swift
проверкой типов. Это не успешная сборка iOS: весь SDK/hosted/UI/Release/isolation
на исправленном исходнике ещё обязателен.

Run46267316705/public92024da также не прошёл: в новом OwnerRecoveryModelTests
обнаружен обычный import вместо @testable import для внутреннего конструктора
ошибки Core. Исправление отдельно проверено типизатором Swift; публичный API
не расширялся. Кроме того, холодная служба симулятора дважды превысила минутный
срок получения списка runtime. Второе ожидание после единственного допустимого
перезапуска службы увеличено до180с; третьей попытки нет, проверки renderer и
принадлежности симулятора не обходятся.24проверки инфраструктуры прошли; работа
самого симулятора и новые native-тесты требуют следующего полного Apple-прогона.
 Предыдущий опубликованный ZIP ниже остаётся версией0.1.0; новая ссылка
ещё не опубликована.

Подготовлен следующий пакет: явное восстановление через «Систему», продолжение
с сохранённого этапа и отчёт о данных для ручной проверки. Исходные реквизиты,
ключи и полный исходный снимок сохраняются. Для копии с ещё не отправленной
регистрацией используется отдельная проверка без записи на сервер; общий отказ
авторизации не разрешает перенос. Серверная проверка испытана настоящим HTTPS
на синтетических данных, ядро — выполняемыми проверками. Работа нового маршрута
через модель и интерфейс iOS ещё должна пройти Apple hosted/UI-набор.

Исправлено прерывание обычного переноса: ответ уже выполненной операции
сохраняется, следующие переносы ждут явного продолжения. Дефект и исправление
воспроизведены выполнением исходного метода с заглушками транспорта/хранилища;
это не проверка iOS. Добавлены обязательные native-регрессии отмены, фона,
сохранения ответа и продолжения Android-переноса без повторного перемещения.
Все208app/test Swift-файлов прошли синтаксическую проверку; SDK-проверка нового
пакета и итоговая установка остаются впереди.1465ключей перевода совпадают во
всех7языках, подстановка и сообщения проверены выполняемым ProductText.

Исправлены в исходниках: импорт имени/номера через системный выбор контакта;
завершение первоначального подключения из сохранения объекта; повтор одного
сохранённого запроса регистрации после потери ответа без смены локальной личности
или ключа шифрования. Обычные сети используют системное подключение URLSession;
ограничения домашней сети сохраняют обязательный защищённый маршрут.

Старую незавершённую регистрацию можно преобразовать только при отсутствии
объектов, ключей, Bluetooth-привязок и привязки к учётной записи. Старый серверный
ответ без сохранённых реквизитов восстановить невозможно: такой пустой начальный
запрос заменяется восстанавливаемым подключением, с теми же локальными данными.
Прежняя пустая запись на сервере при этом может остаться неиспользуемой. Для уже
существующих данных или неподтверждённой привязки к аккаунту этот путь запрещён.

Сервер entrixy.com поддерживает повтор с сохранёнными случайными реквизитами.
Реальный HTTPS: создание200, повтор200 с тем же host/ответом, неверный секрет409.
Старый формат запроса Android сохранён. Серверный тест проверяет также сохранность
привязанного аккаунта и отказ при совпавшем ID с другим секретом.

В Apple-проверки добавлены настоящий сервер/производственный сетевой маршрут,
восстановление после перезапуска, создание и удаление тестового телефонного
объекта без звонка, а также системный выбор контакта с одним/несколькими номерами.
Тестовые контакты создаются только на одноразовом симуляторе в Debug.
Локально:333Core/0ошибок,30Python/0ошибок, Swift syntax parse всех App/hosted/UI
исходников прошёл. Эти проверки не заменяют Apple SDK и работу интерфейса.
Исправлены русские «ключи живут», «токен доживёт», «ключ оседает».

## Первый запуск исправлений: ae78db3, 29.11.2026

Apple run46249302259:333Core прошли, все Debug app/test products скомпилированы.
Настоящий HTTPS-тест регистрации/восстановления/создания/удаления объекта прошёл.
Системный выбор контакта с одним и несколькими номерами прошёл через UIKit UI.
Из15выбранных hosted tests14прошли, один выявил преждевременный accountLogin при
неподтверждённой старой регистрации. Защита исправлена до нового запуска:
старое неопределённое подключение не начинает вход в другую учётную запись.
Для пустого начального подключения убрана лишняя карточка «Изменить сервер»;
его завершает «Сохранить» в форме объекта. Assertions существующего теста сохранены.
Release/IPA/полный набор на этом запуске не выполнялись; установочный файл не выдан.

# Готовый IPA для личной проверки на iPhone 11 —22.11.2026

[Скачать IPA и инструкцию Windows 11](https://entrixy.com/uploads/ios-builds/Entrixy-iPhone11-Windows11-ff107bb.zip).
24.11.2026: прямая ссылка заменяет GitHub artifact URL, который отдаёт404.
Полное HTTPS-скачивание без авторизации: HTTP200,23,896,388bytes, SHA256 совпал.
Сам IPA не пересобирался; ZIP содержит прежние IPA, инструкцию и контрольные суммы.
[Установка через Sideloadly](IPHONE11_WINDOWS_INSTALL.md): свой Apple Account,
USB, бесплатная подпись на7дней, собственного Mac/платного Developer не требуется.
Минимальная версия iOS16. Физическая проверка на телефоне пользователя — следующий шаг.

Apple run45041835321 завершился SUCCESS. Скачаны и проверены настоящие байты IPA:
23,948,017bytes, com.entrixy.ios, version0.1.0/build1, arm64/iphoneos, unsigned.
IPA SHA256 `4a97f6cbb2fcf4bd0771c97f13ab953b5b9b2675ab8fbda9e8d53a05dbf380d4`.
Исходник IPA public`ff107bb3a4c5921a66d24cb85b24a9a19b91941f` / native`32db6b0`.
Внешний ZIP SHA256 `40d6e99234e2744073054c7211ac358133351dfed1436aa71dde876ff32acbbf`.
Проверены package.json/source, внутренний SHA/размер/SHA256SUMS, настоящий
Mach-O PLATFORM_IOS (не Simulator), framework камеры/лицензия, privacy manifest,
отсутствие provisioning/signature, платных extensions и тестовых fixtures/bootstrap.

Доказательства runtime составные, НЕ новый полный прогон при ff107bb:

- c8b3b63/run45022342509:330Core/232hosted прошли;32из34UI прошли.
- eebde4a/run45034724769: обе исправленные UI-ситуации (быстрый штрих маршрута,
  ползунок срока BLE) прошли по2итерации с полными checkpoint assertions;
  Core330, все SDK-продукты, обычный Store Release/privacy/isolation и physical
  personal archive также прошли. Итог run failure связан со сборочным guard.
- ff107bb/run45041835321: неизменность кода приложения/тестов и точные хеши обоих
  архивов результатов проверены ДО генераторов; новый Debug comparison product,
  physical arm64 Release/IPA/isolation и upload прошли. Без новых UI/галереи.
  `runtime-coverage.json` явно хранит current_full_suite_rerun=false/current_ui_rerun=false.

Бесплатный personal-профиль не включает APNs, widget/App Groups, Associated Domains
и Access Wi-Fi Information. Обязательные проверки доступа не обходятся.
Это готовый установочный пакет для личной проверки, не подписанный App Store выпуск.
Остаются реальный iPhone/контроллеры/камера/фон, Developer/signing/Store,
APNs/AASA и операционные условия server deletion из APP_STORE_READINESS.
Обычный полный CI восстановлен после выдачи пакета, чтобы следующие сборки
не зависели от временных архивов этой разовой проверки. Документирующий commit
[skip ci] не меняет код приложения и не создаёт другой IPA.

Ниже — история; старые pending/no-checks статусы не действуют.

## Verified UI and physical archive; packaging delivery correction

Apple run45034724769/publiceebde4a9b3deb2a9d617e112151e3e16f3e6eae2:
330core, allDebugSDKproducts, both affectedUI scenarios twice (4passes),
normalStoreRelease/privacy/isolation, physicalarm64personalIPA archive all PASS.
Final evidence guard failed; IPA was not retained. Evidence14761867849 outerSHA
4633d449b61d3e542628f02cfa7eebf49290594a3f5b41f18480890dda3376b3
verified and downloaded. UI log SHA1d1f088cc9f2dc87191cd2b96a2989dc9dce85a92a47e6ab766e4fa56d559388.
New packaging-only follow-up fixes extraction directories, checks immutable build
and UI evidence and unchanged committed application/test source BEFORE generators.
No new full runtime run claimed: c8 complete232hosted/32otherUI plus eeb2UI×2.
Only fresh Debug app comparison and physical arm64 Release/IPA are rebuilt, then
actual file download/source/hash/platform/privacy validation is still required.
No new screenshots/gallery. Personal profile lacks APNs/widget/associated domains/
WiFi-info; no access checks bypass. Physical iPhone acceptance remains pending.

## Current: complete Apple run finished; two bounded UI corrections pending

Run45022342509/publicc8b3b63/native186a467 finished:330Core PASS,
232hosted PASS,34UI with32PASS and2FAIL (route stroke dropped, slider ended2h).
Deletion20char/auth/pendingUI PASS; normalStoreRelease/privacy/isolation PASS;
physicaliphoneosarm64personalarchive/IPA PASS on runner but package upload gated
and NOT retained. No downloadable IPA yet. Evidence14758179556 verified outerSHA
1933be569e712a8ff2d4136f0085cf7dacebddada9aef1b90f4a32081eb426e4,
.local-checks/iphone11-c8b-evidence. New bounded fixes: preserve UIPan origin
like Android onDragStart; test slider drag reaches actual leading edge.
Follow-up will compile all SDK products, run both affected UI scenarios twice
with complete checkpoint assertions, fresh StoreRelease/deviceIPA, and strictly
verify old log hashes/source whitelist + new4passes. Other232native/32UI evidence
reused for unchanged code; do NOT claim whole suite rerun at new SHA. Script fails
closed for unrelated app/core/resource/dependency/test source changes.
Next: local pipeline/parse, commit mirror, run followup, download actual IPA and
verify source/hash/realplatform/privacy/VLCKit/no-fixtures, deliver Windows11 guide.
No new screenshot/gallery/site changes. No active CI until newsourcepush.

## PROVEN deletion failure:20typedchars became2bytes; keyboard fixed —12:24UTC

Run45020052264/public0e8a6c5COMPLETEDFAIL solelydeletionUI975. Core330PASS,
Debug/alltestproductsSDKPASS; UIactuallystarted sohealthySimconfirmed. Artifact
14754361948 SHAb4f00b9c3283c57c3ec340fd2b7090d06842ff90d470aa66ad7b7fcce292a31a
verified/extracted .local-checks/iphone11-0e8-evidence. ACTUALfocused-native-input.jsonl:
passwordinputbytes2; formsubmitpasswordBytes2 scopeaccount; modelprepared;
fixtureloginserverMatchesTRUE,emailMatchesTRUE,passwordMatchesFALSE,passwordBytes2;
modelerrorGuestCrypto.invalidEnvelope. NOinactivephase/clearwhiletypingevents.
Thisisactualinput/fixtureauthfailure, NOTserver/resultvalidation/credentialrotation.
Do NOTchangeauth/receiptlogic, phaseclearing oracceptshorterpassword.

ComparedexistingPASSbackupUI: ituses.keyboardType(.asciiCapable) andassertsfull
secureAXlength aftertypingLatinpassword. Account/deletionSecureFields lackedthat
keyboardtrait. AddedASCIICapablepresentationtobothaccountpasswordfields, retains
String/Unicode/nomodification/noautocap/noautocorrect; removedownredundantduplicate
traitsfrombackuphelper(existingASCIInoAutoalreadybelow). DeletionUI nowasserts
ALL20typedchars retained BEFOREPOST, thenstrictexactauth/pendingassertunchanged.
Parse/diffPASS (NOTSDK); core/pipelineunchanged30lastPASS, don'trerunlocally.
NeednextsourcepreflightdeletionONLY→normalRelease/privacy/isolation→physicalIPA→
WHOLE232hosted/34UI→actualartifact+SHA/download/Windowsguide. NoIPAyet. Persistuntil
actualfile, no gallery/site/subagents. Finaldocsonly[skip ci].

## Actual45015094443/public460a826:5/6PASS; credentials cause stillunknown

Apple330Core/healthySim/DebugPASS; DASH/WebM/readabort+503/avatar/phoneallPASS.
Deletionstillline975pendingstatusFAIL afterrealconfirmation/submit. Passwordtraits
fixdoesNOTresolveonitsown. StageAPIprintdiagnosticnotinjoblogs becauseUIapplication
stdoutnotstreamedtoXCTesttee; don'tpretendpasswordmatchknown. Artifact14752232154
SHAaa0f47c10bd403607ee8c6a24fada86618d052ae2ce802c4209c0e9652c6faa3 verified/extracted
.local-checks/iphone11-460-evidence; onlyAX/screen/eventattachments, noappstdout.

Source diagnostic fix: existing StageTwoInputTrace nowallowsONLYisolateddata-deletion
route inadditiondiagnostics/networkprivacy. Formrecordsinputbytecounts/phase/submit;
modelrecordsreceipt/auth/result/errorTYPE, safecryptoenumonly; fakeAPIrecordsboolean
matches/presence, NEVERsecret/token/identityvalue. CrossactorAPIrecordsuseMainActor.run.
Workflowretains*.jsonl (omittedbyearlierpersonalrewriteso oldtracewouldn'tupload).
Helperalreadycopiesfocused-native-input.jsonl afterexactselectedtest. Nextpreflight
ONLYremainingdeletionUI (prior5alreadyPASS, no unneededrepeats); normalRelease/device
IPA+WHOLE232hosted/34UI stillMANDATORYbeforeinstallartifact. No sourceauthweakened.
30PythonPASS,Swiftparse/diffPASS; actualApplepending. NoIPAyet. Finishpackage+SHA+
Windowsguide/download, no gallery/site/subagents. Don'tchangeproductlogicuntilactual
trace provesfailure. Finaldocsonly[skip ci].

## Actual45012683504/public4c9541e:5/6focusPASS; deletion submit diagnostic

Apple330CorePASS, healthySimPASS, Debug/allproductsSDKPASS. ActualDASHframesPASS,
WebMframesPASS, localreadabort/nextrequest/upstream503PASS, avatarPASS, phonePASS.
UIviewportfixWORKS: deletionformopens,password+DELETEtyped, realenabledsubmittapped.
Onlyline975pendingstatusmissing. ActualPNG/AXshows PREPARED receipt andgeneric
server-confirmationfailure; notsubmittedresult. Cause NOTYETproven; likelyfixture
passworddiffersafterkeyboardinput. Model deletion tests previouslyallPASS butreal
UI mustpass too; don'tweaken auth orpendingstatusassertions. Evidence14750508672
SHA95a4b2c93b7247742714cbd85e398dcc29207fbabd752522e2e8e2274efded4e verified/extracted
.local-checks/iphone11-4c9-evidence; actualPNGseen.

Fixbatch inputtraits: accountpasswords (deletion/servers) andbackuppassphrases
explicitnoautocap/noautocorrection, preserveUnicode andexactsecret. DEBUGsim-only
StageDeletionAPI nowlogs ONLY booleans server/email/passwordmatch andbytecount,
plusrequestsubmit/credentialpresence/tokenmatch; NEVERpassword/token itself. This
makesnextactualauthfailurediagnosablewithoutguessing. Strictfixturechecksretained.
Parse/diffPASS (NOTSDK), noCore/pipelinechanges so doNOTrerununchangedlocaltests.
Neednew6focus thenRelease/deviceIPA/WHOLE suite. NoIPAyet. No furtherchangesuntil
actualAppleevidence. No gallery/sitechanges/subagents. Windows11/iPhone11/free
localSideloadlysigning, finishfile+SHA+usablelink. Finaldocsonly[skip ci].

## Actual row-fix run45006375794:4/5PASS; test viewport bug fixed

Publicd84ba8f/native1708508: Apple330CorePASS, healthySimPASS, DebugSDK/allproducts
PASS. ActualDASH andWebM frames/aspectBOTH PASS; avatar andphoneBOTH PASS. WebM
passingbeforecleanupfix confirms decoderisavailable; priorfailureintermittent,
don'tclaimlibrarymissing orsoleRangecauseproven. Robustcleanup/range/newcanceltest
remainusefulandqueued. Full-rowcontentShapeWORKS: serverformopens, realpassword
andDELETEtyped. UItestFAILatNavigationUITests169: scrollhelperkeepsindex2while
keyboarddismissremovesnode. ActualAX showsvalidpassword/DELETE/enabledsubmit.
Artifact14749774433 SHA4f4dc348ed01abd5ee62ce90fe90760d2e162aa5f2f718ed2591a66a29814320
verified/extracted .local-checks/iphone11-d84-evidence; currentactualUIissueknown.

Fix testhelper: waitstableonlyvisibleanchor, bindAXelementsbyidentity (NOTindex),
resolveforegroundverticalviewportaftereachscroll. PreserveallrealUI gestures,
confirmation/enabled/resultassertions; noactivation/model-shortcuts. FullUIwhole
mustvalidatesharedhelper. Local30PythonPASS, SwiftparsePASS (NOTSDK). CIcancel-
in-progress changedtrue soKNOWNOBSOLETEsource ea7ece5 doesn'tspendfullbuildon
confirmedrunnerbug; newSHA supersedesit. Oldrowrunalreadycompleted, no useful
runtimecanceled. Finaldocs-onlyevidencecommit should[skip ci] toavoidredundantCI.
NoIPAyet. UserWindows11/iPhone11, no gallery, finishactualpackage+SHA+download.

## Actual corrected run45006050619:3/5 passed, WebM investigation/fix

Nativecd05d2b/public6a950d9: Apple330CorePASS, healthySimPASS, DebugSDK/allproducts
PASS. FocusDASH actualframes/aspectPASS, avatarCancel/uploadgeometry/dismissPASS,
phoneDecline/nohandoffPASS: actual hosted boundary fixed bothmodal failures.
ServerformstillFAIL fieldabsent, actualdiagnosticshowsserverlistunchanged;
thatrunpredates full-row contentShape alreadyin nat1708508/publicd84ba8f.
WebMFAIL actualframes/aspect withnetworkmessage andcannot-seek/VP80 logs.
Evidence14748534664 SHAea872a38ee8a8a36b74d05932a411d7d54d92c769b3a9877a4fdc489b077f1b8
verified/extracted .local-checks/iphone11-6a9-evidence; actualPNG inspected.

Checked pinned OFFICIAL VLCKit artifact910171154bytes SHA
1fec7232f88e706f44d9a015133e08d742166eb2666cb44915c9f570bf339463:
bothactualiPhone/simulator containVP8 decoder/vpx; simulatorlibvpx buildconfig
explicitlyenable-vp8-decoder. Do NOTswaplibraries/inventabsence. Upstreamsource
f7caf7922 modules/codec/vpx.c andbuild.conf confirm expecteddecoder. Actualmock
WebMserverignoredRange; loopbackproxy treatedlocalreaderresetaswholecamerafailure.
Fix pendingbatch: WebMfixtureimplementsreal206/ranges +Accept-Ranges; proxyignores
ONLYlocalNWError.posixEPIPE/ECONNRESET/ECANCELED/ENOTCONN whileupstreamfailures
remainfatal. NewtestabortsrealHTTPreadbeforeupstreambody, verifiesnextrequestworks
and503stillfailscamera. Existingactualframe/aspectassertionsunchanged.
LocalSwiftparsePASS (NOTSDK),30PythonpipelinePASS. Queueaftercurrentd84runwhich
canprovefull-rowfix. PluginhasREAD/rerunbutnocanceltool; don'tseeksecretsforCLI.
NoIPAyet. UserWindows11/iPhone11, no gallery, finishactualIPA notstatus.

## iPhone11: completed run44998500441 and concrete fixes —22.11.2026

Public66f2068/nativebf2c19c: Apple330CorePASS; PersonalDebug/alltestproducts SDK
PASS; normalStoreRelease actual BUILD SUCCEEDED. Isolation verifier rejected the
Debug hosted PlugIns/EntrixyAppTests.xctest, NOT a Release compiler error. IPA step
SKIPPED, no install file yet. Full runtime: 31/34UI PASS; avatarCancel/phoneDecline
not hittable despite visible actual frames; server row tap did not present form.
Two actual VLC decoder tests CRASH with unsupported --no-lua; other hosted tests
continue after XCTest restart, do not claim whole native PASS. Evidence artifact
14747381594 SHA2562b859983c84d82b56735ff54b0049ea5531c95be05c231d5e1b200394de5da51
verified and extracted native .local-checks/iphone11-66f-evidence; PNG/AX inspected.

Fix batch: remove unsupported VLC flag; permit ONLY exact hosted XCTest bundle
in Debug personal, reject all distribution PlugIns and paid integrations; regression
2new packaging boundaries. Avatar/phone use actual overFullScreen hosting plus
existing NativeModalAccessibilityBoundary, update hosted root on state changes.
Other dialogs unchanged. Server UI scenario waits for stable hittable row before
actual tap; do not weaken confirmation/result assertions. Source parse PASS;
30Python pipeline tests PASS; core unchanged, not rerun locally.
Next CI first checks 2actual decoders +3failedUI against same compiled products,
then StoreRelease/deviceIPA/WHOLE hosted+UI. Never cancel useful runs or claimIPA
until actual verified artifact. Windows11 user/free Sideloadly local signing;
no screenshots/gallery requested; no subagents. Source batch Apple pending.

## Новый приоритет22.11: проверка и установочный IPA для iPhone11

Пользователь явно разрешил собрать приложение сейчас, чтобы завтра установить
на iPhone11 с Windows11 без своего Mac и оплаты Developer Program. Предыдущий
запрет проверок отменён этой командой. Новые скриншоты/Store JPEG/галерея больше
не нужны: полный hosted/UI suite сохраняет assertions без product capture/export.

Добавлен производный personal project: те же app source/библиотеки, физическая
сборка app-only/minimumiOS16 с пустыми personal entitlements. APNs/AppGroups/
WiFi-info/associated domains и widget не входят; проверка условий доступа не
ослабляется. Simulator сохраняет прежние ad-hoc Keychain entitlements. Полный
обычный Store Release также собирается и проверяется отдельно. IPA упаковывается
только из настоящего iphoneos arm64 Release, с лицензией камеры/privacy/isolation,
SHA256 и инструкцией docs/IPHONE11_WINDOWS_INSTALL.md. Подпись своим AppleAccount
и установка через Sideloadly выполняются пользователем на Windows11. Пароль/2FA
агенту не передавать. Это не TestFlight/AppStore и не физическая приёмка.

Локально ядро330/0fail, Swift parse (НЕ SDK) прошёл. Новые pipeline/spec boundaries
проверяются общим набором. Новый Apple SDK/hosted/UI/device/package результат
пока ожидается. Все старые no-checks/pending-counts ниже — история.

# Продолжение по исходникам —22.11.2026; проверки запрещены пользователем

Действующее указание: **«не запускай проверку до моей команды. доделывай все»**.
После него не запускались тесты, lint/parse/build, simulator, снимки или CI;
новый source остаётся локальным. Public source c54f0c4 и старая принятая галерея
62кадра не обновлены. Source, тесты и будущие capture routes ниже НЕ проверены.

По реальным Android SettingsScreen/ShareIn/Prefs добавлены:

- Ключи — одна запись на передачу со всеми её частями, имя передавшего/локальная
  подпись/имя владельца, объекты и состояние; удалена придуманная KeyDetailScreen.
- Удаление всей записи атомарно очищает её части, ожидания/receipts, сообщения и
  настройки, затем останавливает runtime; запоздалые сетевые ответы не возвращают
  удалённую группу. Ошибка записи сохраняет все исходные данные.
- Android backup сохраняет прежнюю RSA-пару, group secret, имя передавшего,
  подпись и номер. Получение следующих частей использует прежнюю пару и сначала
  сохраняет список уже принятых Android частей; прежние signing keys не заменяются.
- Начальное сообщение передачи проверяется fragment secret и ставится в очередь
  один раз; серверный delivery/read ACK для него не отправляется, как в Android.
- Android порядок своих/полученных/BLE-карточек, локальные имена, скрытие и
  встроенные иконки преобразуются в scoped ObjectCatalogPreferences. Совпадающие
  номера разных серверов/ключей не смешиваются; выбор текущего iPhone сохраняется.
  Абсолютные пути к фото Android не являются байтами фото и не читаются на iPhone.
- Конфликты group/recipient проверяются до remote move; при write failure откат
  метаданных и receipts идёт вместе с доступами. Обновлены источники регрессий и
  оригинальных capture checkpoints. Добавлен лимит объёма DASH URL при rewrite.

Старые количества322/223/34/66+4 ниже относятся к прежнему source/плану, а не к
этим дополнениям. Никакой новый PASS или процент готовности не заявляется.
Последняя фактическая Apple-проверка остаётся c54:322core PASS, Debug FAILURE на
двух @State декларациях, уже исправленных локально. Проверка исправления и весь
итоговый набор ждут команды пользователя. Подпись/реальные IDs/APNs/AASA,
активация обработки server deletion, оборудование и Store остаются отдельными
внешними условиями. Не считать наличие кода готовым релизом App Store.

## Исходящие передачи из Android — дополнительный source-only результат

Второй пропуск закрыт по PassOnSection.reload/Prefs: Android не сохраняет
отдельный список исходящих передач; он собирает его из keyDelegateList, а
passed_wk/passed_name сохраняет локально. AndroidPassedAccessMaterial и
PassManager теперь соединяют эти данные только для исходной signing identity
и актуальных частей того же сервера. Сохраняются прежние group/secret/name;
существующие части помечены отправленными и не запрашиваются повторно.
Несколько исходных ключей восстанавливаются в одну запись. Write failure оставляет
архив/сохранённые ключи и откладывает запись без повторной выдачи.

Копию первоначального welcome Android здесь не сохраняет: поле welcomeCipher
допускает отсутствие только у уже созданной группы. Сообщение не выдумывается;
создание новой группы по-прежнему требует настоящего зашифрованного welcome.
Без исходного секрета ссылка не создаётся. Добавлены исходники регрессий на
same-secret/same-link/две части/server scope/write failure/relaunch/no create;
НИ ОДИН НЕ ЗАПУСКАЛСЯ. Иконки карточки передачи переведены на общие48pt квадраты
с центрированным переносом, действия блокируются на время изменения менеджера.
Устаревшие capture aliases теперь открывают реальный список ключей.

Ниже — ранее полученные результаты и история.

## Фактическая Apple-проверка c54 —22.11, исправление SDK-ошибки

Run44955536505 завершён failure: все322core на macOS прошли, собственный iOS26.2
симулятор реально подготовлен. Debug app/test build упал на двух объявлениях
@State в новом DataDeletionScreen: wrapper нельзя применять сразу к двум var.
Декларации разделены; иные такие объявления в App/Tests не найдены. Синтаксис,
YAML/diff и14pipeline contracts прошли; это НЕ новый SDK/runtime success.
До новой проверки включена ранее зафиксированная RTSP-защита: до верной локальной
capability не открывается origin connection/авторизация; pre-auth wildcard/RTP
отклоняются и не обрывают легитимный сеанс. Следующий preflight —6 случаев:
slider/deletionUI, WebM/DASH decoder и2 RTSP cases. Весь223hosted/34UI/66PNG+4JPEG
остаётся обязательным. Неполные/старые кадры не публиковать.

# Полный объём iOS — 22.11.2026

Позднее требование пользователя: внести ВСЁ доступное без физического iPhone,
затем один итоговый Apple-прогон и полная галерея. Последний пакет не заменяет
весь объём. Результат source-аудита: [NO_IPHONE_AUDIT.md](NO_IPHONE_AUDIT.md).

Текущие дополнения ещё НЕ прошли Apple SDK/runtime: RTSP/DASH/WebM/MKV через
прикреплённый официальный VLCKit с защищёнными loopback-мостами; запрос alert
permission для гостя с сообщениями; настоящий Go native_only contract и корректный
текст отказа; инициирование удаления серверных данных с защищённой квитанцией,
подтверждением DELETE и новым входом для всего аккаунта. По всем7языкам1441ключ.

Локально322core PASS, включая3 новых deletion и6 camera/contract;14проверок
pipeline PASS; Swift syntax (НЕ SDK), YAML/Python и7-language parity PASS.
План общего набора:223hosted/34UI/66оригинальныхPNG +4StoreJPEG, Debug/Release/
privacy/isolation и unsigned physical-iPhone archive с динамической camera library.
Это ожидаемое покрытие, не выполненная Apple-проверка и не процент готовности.

Backend website ea599ec:16изолированных deletion checks/PHP-l PASS. ПубличныйAPI
реально возвращает503deletion_unavailable, CLI URL404. Migration не применялась,
реальных заявок/удалений нет. Активация требует согласованного оператора, срока и
инвентаря удаления/законного хранения: install/DATA_DELETION.md сайта. Не выдавать
ручную обработку заявки за автоматическую очистку или действующий сервис.

Предыдущий полезный CI44943637451/public9167004 не отменён:313core/Debug и2реальные
UI-регрессии PASS; общий212hosted PASS, UI32из33/63из64PNG, failure. Единственная
ошибка — жест XCTest не переместил ползунок TTL (rawAXvalue5 вместо процентов).
Артефакт14726745908/SHAce95d05d проверен, отказ неполной публикации сохранён.
Теперь тест двигает видимый thumb по actualframe/rawvalue и требует «1 час»,
не ослабляя проверку. Шесть адресных случаев (slider/deletionUI/WebM/DASH/дваRTSP)
идут перед целым223hosted/34UI; прежние reset/English уже прошли и отдельно не
повторяются. Release/archive предшествующего source ещё исполняются. Его исходник НЕ
содержит текущие дополнения; изображения не публиковать как финальные. Галерея
остаётся62кадра принятогоd4915bb, пользовательская загрузка файлов остаётся сверху.

Ниже — история пакета21.11; её pending/количества не заменяют сводку выше.

# Текущий статус iOS — 21.11.2026

Это краткая текущая сводка. Датированные записи в остальных документах — история.
Задание: полный перенос Android10.90, commit
`56155352b0e9f36ef3685aa071a6aafdb2ef6622`, с утверждённым дизайном, затем App Store.
Порядок работы: [AUTONOMOUS_WORK.md](AUTONOMOUS_WORK.md).

## Новый пакет без физического iPhone — два UI исправления ожидают проверки

Исправленный source00573f0/publicfa6f665, run44941648937:313core, Debug,
Release/privacy/isolation и unsigned arm64 iPhone app/widget archive прошли.
Но UI вообще не запускался: начальный `simctl list runtimes --json` превысил60с.
Общий run неуспешен по обязательному simulator-health gate;2 UI-исправления
этим запуском НЕ проверены. Нельзя выводить готовность из REST conclusion шага
с continue-on-error: нужны prepared-device evidence и действительный UI result.

Вместо слепого полного повтора выполнен отдельный run44942724439/source3445040:
Intel и ARM оба прошли. Оба SHA-verified artifacts содержат source-owned iOS26.2
prepared-device reports и1179×2556 native health frames; это НЕ снимки приложения.
Добавлено ограниченное восстановление только обнаруженного metadata timeout:
один restart CoreSimulator на disposable GHA host ДО создания устройства/сценариев,
затем один повтор того же запроса. На Mac разработчика, при иных ошибках или
повторном timeout восстановление не выполняется/ошибка не скрывается. Проверено
тремя новыми boundary cases (всего14pipeline). Reuse/cleanup после UI службу
не перезапускает. Полный preparation log сохраняется сразу, до компиляции.

Source `de3e44d` / public `dbd5e1d`, run44931604741: Apple313core, Debug app/widget/
test bundles,212hosted и9focused прошли. Общий UI:31из33 прошли; два новых сценария
не прошли. Получены62из64PNG, complete=false/tests_succeeded=false; не опубликованы.
Store capture после ошибки пропущен; Release/privacy/isolation и unsigned
iPhone app/widget archive прошли, upload_ready=false.

Причины и следующий цельный fix:
- Reset sheet был прикреплён к Group из нескольких List Sections и не открывался.
  Владение sheet перенесено в стабильный SettingsScreen/AppEntryLockSettings;
  Section вызывает переданный callback. Та же форма/дизайн/защита сброса сохранены.
- DEBUG SettingsScreen.task повторно применял начальный capture route при возврате
  из Messages и переключал System на Objects. Настройка fixture теперь выполняется
  один раз на экземпляр; обычный settingsRequest обрабатывается по-прежнему.
  Английский тест дополнительно проверяет сохранение выбранной System.
- В следующем Apple batch сначала исполняются именно эти2 регрессии, затем весь
  набор212hosted/33UI/64PNG. Прежние9 focused уже прошли; соответствующие сценарии
  остаются в общем наборе, без отдельного повторения. Assertions не ослаблены.
- После завершения UI/Store-фазы job-owned симулятор освобождается до Release/
  archive, включая ошибочный UI. Эти SDK-only сборки не требуют запущенного
  симулятора. Это освобождение ресурсов, не доказанный диагноз медленной сборки.

Состав пакета: явный атомарный local reset/PIN recovery с durable cleanup marker,
запрет старых записей/очистки новых данных;9 reset contracts прошли. Native-only
refusal прекращает одинаковый reconnect и сохраняет ключи/BLE; рабочий Go-контракт client=app подтверждён по source22.11.1423 Product keys во всех7 языках, активный UI и известные
системные результаты переводятся при отображении; raw protocol и пользовательские
данные сохраняются. Три localization hosted cases прошли; английские import/messages
положительные проверки прошли до описанной ошибки возврата в fixture.
Есть прямой privacy link System/Help и даты выбранного языка.

App/Widget IDs/App Group параметризованы, генератор release inputs не принимает
неподтверждённые значения. Privacy flow inventory/manifests, RU/EN metadata и
review handoff подготовлены. RU keywords исправлены до94 UTF8bytes/EN55; Support/
marketing/privacy URLs добавлены отдельным metadata/docs-only `9d86cef` (в bundle
не входят). Публичный guide на всех7языках уточняет recovery/Keychain/ограничения
и содержит contact email; политика дополнена фактическими iOS flows/retention.
Production APNs schema создана пустой, provider отключён.

Первый `cc5f616` / public `dd51a32`, run44924160939 остановился на simulator UI
service до Debug. Новый fresh host эту ошибку не воспроизвёл. Это отдельный
инфраструктурный сбой, не причина двух UI failures выше.

Локально для исправлений: Swift syntax parse PASS (не SDK typecheck),14 pipeline
contracts/Python AST/YAML/diff PASS. Новый Apple runtime ещё не исполнен. Ожидаемый итог:
313core/212hosted/33UI +2focused,64nativePNG +4originalJPEG на том же симуляторе.
До complete CI и просмотра всех новых кадров галерея сохраняет62 d4915bb.
Материалы: [RELEASE_HANDOFF.md](RELEASE_HANDOFF.md),
[PRIVACY_DATA_FLOWS.md](PRIVACY_DATA_FLOWS.md), `release/metadata/`.

## Выполненный пакет замечаний — 21.11.2026

Вторая серия: все9 замечаний и дополнительный показ глубины/количества ключей
реализованы. Подробности: [REVIEW_FIXES_20261121.md](REVIEW_FIXES_20261121.md).
62 настоящих кадра просмотрены и опубликованы вместо58 прежних в
[галерее](https://entrixy.com/ios-design.php). Один светлый iPhone16 на состояние.
Передача владельцем и дальнейшая передача гостем показаны с глубиной3 и пулом7.

## Проверенная версия

- Native app/source `b18d37f` → public `d4915bb27e3ef1a436d8f8c270e6488e96fd1c07`,
  branch `ci/review-batch`.
- [Apple CI44909437420](https://github.com/entrixy/ios-build./actions/runs/44909437420),
  job136861889924: **success**. Apple312core,198hosted,31UI — без ошибок.
  Перед полным проходом6 switch-focused и3 адресных сценария также прошли.
  Debug, Release/privacy/isolation, unsigned physical-iPhone app/widget archive прошли.
- Все62 оригинальных XCTest PNG получены из того же успешного полного прохода;
  source и SHA256 сверены, просмотрены все кадры и дополнительно6 оригиналов.
  Без ретуши/обрезки/дубликатов вариантов. Прежние58 сняты с сайта с приватной копией.
  HTTPS-хеши всех62 совпали; desktop/mobile, поиск, next/previous, клавиатура/фокус/
  Escape, zoom/swipe проверены; JS ошибок и горизонтального overflow нет.
- Full artifact14711262844 SHA256
  `e39ab5585b31c08321ef37811cc619bf47c2981fe2287186a2385bb951cc47a7`.
  Device evidence14711489262 SHA256
  `606536e982e8b31c3113ff57fec14d4609a30a9359f8fb9c3891f14aafeef83d`.
- Ранние неуспешные прогоны и промежуточные визуальные отклонения сохранены
  в истории и не публиковались. Native Stepper проверяется реальным нажатием
  на пределе, поскольку AX может сообщать isEnabled=true для серой кнопки.
  Прежняя точная причина intermittent input failures не доказана;
  успешный симулятор не заменяет устройство/Release input acceptance.
- Backend native push: website `d9ec3b6`,23provider/22изолированных DB+HTTP
  контрактов прошли. Production migration выполнена21.11 с пустыми таблицами и отключённым provider;
  credentials/worker и реальная APNs доставка не настроены/не проверены. Существующий Android FCM сохранён.

Успешный baseline не означает полный перенос или готовность к App Store.
Снимки показывают viewports тестовых профилей; hardware/реальные аккаунты ими
не проверяются. Архив unsigned; PNG1178×2556 пока не приняты как Store assets.

## Остаток: связанные пакеты и критерии

| Пакет | Работа и критерий завершения |
| --- | --- |
| A. Оставшиеся программные расхождения | Пройти незакрытые ветви 62-узловой структуры/50 сценариев с Android source. Закрыть доступные программные пробелы: оставшиеся UI/локализация/справка, iOS recovery/PIN и контракты. По каждому пункту записать источник, реализацию и проверку. Не переписывать уже зелёные функции. |
| B. Подготовка выпуска | Свести фактические data flows/retention в iOS privacy policy и Store answers; завершить ru/en metadata, reviewer checklist и оригинальные Store assets правильного размера. Подготовить signing/APNs/AASA/worker инструкции с подтверждёнными идентификаторами. Секреты и итоговые ответы не выдумывать. |
| C. Живая совместимость и устройства | Успешный account link; Android↔iOS выдача/передача/отзыв/ротация/backup; реальный BLE pair/fire/revocation; камера, cellular, permissions, background/locked/force-quit/reboot, Widget/App Group, APNs и deep links. Исправить выявленные дефекты одним пакетом. Симулятор не заменяет эту приёмку. |
| D. Кандидат и выпуск | Точный финальный source проходит общий Apple набор и визуальную проверку; signed archive/IPA, установка/TestFlight, privacy/review metadata, submission после требуемой приёмки/доступов. |

Начать пакет A с адресного аудита оставшихся пунктов; пакет B можно готовить
пока ожидается необходимый доступ к C. Нового тестового прогона ради этой
документации не нужно. Детали: ANDROID_IOS_PARITY.md и APP_STORE_PACKAGE.md.

## Конкретные незакрытые вопросы

- Проверка22.11: рабочий `/ws` обслуживает Go-сервер (private/ws-go), а не
  legacy w/server.php. Его native_only проверяет client=app; iOS уже посылает
  этот признак вместе с подписью hello. Go сохраняет press при relay/подтверждении.
  Прежний вывод о необходимости HMAC/App Attest относился к неработающему PHP.
  Не добавлять новый протокол и не менять рабочую проверку подлинности.
- Новый reset/recovery и локализация ожидают Apple hosted/UI acceptance. Исходные
  пользовательские имена и сообщения не переводятся; количество Product keys
  само по себе не подтверждает полноту всех сценариев.
- Публичная privacy policy обновлена; final Store answers, account/deletion
  classification, export compliance и reviewer access ещё не подтверждены.
- TeamID/BundleID вопрос ранее задан, ответа нет; provisional IDs не считать
  подтверждёнными. Не переспрашивать на каждом шаге и не придумывать доступы.

## Локальные доказательства

`.local-checks/batch-d4-full-evidence/`: логи и62 оригинальных screenshots/review.json,
включая6+3 focused,198hosted/31UI. `.local-checks/batch-d4-device-evidence/`:
arm64 iphoneos SDK26.2, min iOS16 app/17 widget, unsigned; privacy manifests и
fixture isolation passed, upload_ready=false. Website private:
`native-d4-full-visual/` (62-state visual record/CI verification),
`screenshot-gallery-qa/results.json`, backup `before-native-ui-20261121-145830`.
Старые неуспешные пакеты не публиковались. Public main `069d20b` и private origin
не изменялись. Генерируемые файлы, снимки, конфигурация и секреты в Git не входят.
