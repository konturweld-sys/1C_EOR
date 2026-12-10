# Этап 6.1. RabbitMQ transport EOR — первый согласованный пакет

## Статус и границы

Документ фиксирует первый пакет реализации RabbitMQ-транспорта EOR. Изменения выполняются в `main`; отдельные ветки и PR не создаются.

Пакет не включает подключение к рабочей базе, запуск регламентных заданий в production, изменение bindings/policies RabbitMQ или миграцию существующих записей. Сначала готовятся исходники и проверки в репозитории.

## Фактический статус реализации

На 10.12.2026 в `main` реализована транспортная основа EOR и первый входящий/исходящий поток:

- обработчик `RegisterEntityRequested` вынесен из `EOR_HTTPШлюз` в `EOR_RabbitMQInbox`;
- обработчик проверяет обязательные поля envelope, `SchemaVersion=1.0`, GUID MessageId, тип сущности и согласованность SourceObjectId/EntityType в payload;
- регистрация использует `EOR_ТранзакционноеЯдро.RegisterEntity`; MessageId передаётся как ключ идемпотентности, SHA-256/JCS hash исходного envelope — как hash запроса. Бизнес-результат и журнал идемпотентности фиксируются внутри одной транзакции ядра;
- `EOR_RabbitMQТранспорт` реализует подключение PinkRabbitMQ, manual-ack Consumer primitives, ACK/Reject и строгую проверку Publisher Confirm;
- `EOR_RabbitMQConsumer` реализует ограниченный пакетный PDM → EOR Consumer для `pdm_to_eor_events`. ACK выполняется только после успешного возврата RegisterEntity. При ошибке сообщение остаётся unacked, соединение освобождается для повторной доставки;
- `EOR_ДоставкаOutbox` переведён с HTTP на RabbitMQ Publisher Confirm. Сохранены lease, retry и fencing; используется стабильный MessageId и persistent delivery;
- для Outbox добавлено неизменяемое поле `ДатаСозданияUTC`; при создании события сохраняется UTC timestamp;
- EOR Outbox направляет PDM-сообщения в `eor_to_pdm_events`, ERP-сообщения — в `eor_to_erp_events`. Используется стандартный default exchange RabbitMQ и routing key, равный точному имени очереди; `mandatory=true` обнаруживает отсутствие очереди. Топология брокера не объявляется и не меняется;
- добавлено чтение защищённого файла `C:\1C\EOR\RabbitMQ.json` и скрипт `tools/Initialize-EORRabbitMQSettings.ps1`, который создаёт файл без BOM и ограничивает ACL указанной учётной записью сервера 1С;
- модули зарегистрированы в `Configuration.xml` и подсистеме `ИнтеграцияИОчереди`. Регламентное задание Outbox по-прежнему имеет `Use=false`;
- добавлен read-only скрипт `tools/Validate-EORRabbitMQPackage.ps1`; GitHub Actions статическая проверка прошла успешно: [run 48510875093](https://github.com/konturweld-sys/1C_EOR/actions/runs/48510875093).

**Оставшаяся работа и межсистемные блокеры:**

- В EOR реализованы `EOR_RabbitMQERPInbox` и пакетный `EOR_RabbitMQERPConsumer` для `ERPSourceObjectRegistrationRequested` из `erp_to_eor_events`. Контракт v1.0 зафиксирован в `docs/architecture/erp-source-registration-contract-v1.md`. Consumer не назначен регламентным заданием и не запускался.
- В `main` репозитория PDM добавлен ручной Consumer `ПДМ_RabbitMQConsumer` для `eor_to_pdm_events`, Inbox и два регистра для идемпотентности/связи `EntityId`. Он принимает только `EntityRegistrationConfirmed`, сверяет EOR/PDM instance, MessageId и CausationId, фиксирует связь и Inbox в одной транзакции и ACK-ает после commit. Автоматического задания нет. PDM → EOR Outbox/Dispatcher и PDM → ERP Publisher ещё не реализованы; сквозной поток пока не замкнут.
- В `main` EOR реализованы входящие `EOR_RabbitMQERPInbox` / `EOR_RabbitMQERPConsumer` для `erp_to_eor_events` и исходящий маршрут `eor_to_erp_events`. В `main` ERP теперь добавлены `ERP_RabbitMQOutbox`, `ERP_RabbitMQInbox`, `ERP_RabbitMQConsumer`, `ERP_RabbitMQТранспорт` и три регистра для Outbox, связи и Inbox. Producer формирует `ERPSourceObjectRegistrationRequested`, сохраняет неизменяемый envelope в Outbox, публикует через Publisher Confirms с lease/retry; Consumer принимает `ERPSourceObjectRegistrationConfirmed`, проверяет соответствующий Outbox-запрос и сохраняет связь `EntityId` с ERP-объектом. Вызов `ERP_RabbitMQOutbox.ЗаписатьЗапросРегистрацииEORВТранзакции` предусмотрен внутри транзакции импорта PDM, но сам PDM → ERP Consumer/импортёр в текущем ERP `main` ещё не реализован и пока не вызывает эту функцию автоматически. PDM → ERP полный снимок поэтому пока не замкнут. Экспорт фактически используемой PDM-конфигурации и сравнения версий на этом этапе не выполняются; работа продолжается от GitHub `main`.
- PDM и ERP исходники ещё не импортировались/компилировались на целевых платформах. Статические проверки репозитория не являются доказательством компиляции BSL или работоспособности Native DLL.
- Необходимо настроить защищённый файл на сервере EOR с точными кодами экземпляра EOR и кодами информационных систем PDM/ERP. Сам скрипт настроек пока не запускался: нужны фактическая учётная запись процесса сервера 1С и параметры RabbitMQ.

Старые Outbox-записи, созданные до появления `ДатаСозданияUTC`, требуют отдельной проверки/миграции до включения задания: диспетчер не подменяет отсутствующий UTC timestamp локальным временем и переводит некорректную запись в Failed, сохраняя исходное событие.

До завершения проверки DLL, настроек и DLX/TTL Consumer не запускать. Ошибочное входящее сообщение оставляется unacked и будет повторно доставлено после закрытия соединения; автоматический запуск пока не включён.

PinkRabbitMQ 2.2.0.53 остаётся обязательной Native-компонентой. Используется совместимый API:
- `Connect`;
- `BasicConsume` и `BasicConsumeMessage`;
- `BasicAck` и `BasicReject`;
- `BasicPublishConfirmed`;
- свойство `MessageId`;
- `GetLastError`.

Старый `BasicPublish` сохраняется для совместимости, но для межсистемного Outbox EOR не используется.

## Утверждённая топология

| Направление | Очередь | Назначение |
|---|---|---|
| PDM → EOR | `pdm_to_eor_events` | Первичная регистрация сущности |
| EOR → PDM | `eor_to_pdm_events` | Возврат `EntityId` и уведомления PDM |
| PDM → ERP | `pdm_to_erp_events` | Полный снимок номенклатуры |
| ERP → EOR | `erp_to_eor_events` | Регистрация ERP-локального объекта |
| EOR → ERP | `eor_to_erp_events` | Подтверждение регистрации/связи |

Очередь `pdm_to_erp_nomenclature` и старый маршрут `nomenclature_key` не используются. EOR не публикует полный снимок PDM в ERP: этот поток идёт напрямую PDM → ERP.

## Входящие события

### PDM → EOR: RegisterEntityRequested

Consumer читает только из `pdm_to_eor_events`. Обработчик проверяет:
- обязательные поля envelope: `MessageId`, `CreatedAtUtc`, `EventTimestampUtc`, `SourceSystemInstance`, `SourceObjectId`, `EntityType`, `EventType`, `EntityVersion`, `SchemaVersion`, `CorrelationId`, `CausationId`, `Payload`;
- допустимую версию схемы и формат идентификаторов;
- активность экземпляра PDM и допустимость типа сущности;
- совпадение `SourceObjectId` и `EntityType` в envelope и payload;
- обязательный `Payload.InitialSnapshot`.

Бизнес-операция выполняется существующим `EOR_ТранзакционноеЯдро.RegisterEntity`. Регистрация и запись Inbox-результата должны иметь одну транзакционную границу. Повтор того же MessageId с тем же хешем возвращает сохранённый результат; тот же MessageId с другим хешем отклоняется.

Успешная регистрация создаёт EOR Outbox-событие с `EntityId` для PDM. Broker ACK разрешён только после фиксации бизнес-результата и Inbox.

### ERP → EOR: ERPSourceObjectRegistrationRequested

Consumer читает только из `erp_to_eor_events`. Обработчик проверяет envelope, активность ERP-экземпляра, `EntityId`, `ERPSourceObjectId` и тип локального объекта. Операция связывания выполняется через существующий `EOR_ТранзакционноеЯдро.LinkSourceObject`; существующие связи не переносятся автоматически и не перезаписываются.

Успешная операция создаёт подтверждение для ERP через EOR Outbox. Если контракт ERP-сообщения не содержит обязательных полей или не проходит проверку, событие не должно приводить к частичной записи.

## Inbox и подтверждение брокеру

Для первичной регистрации PDM используется существующий `ЖурналИдемпотентностиЗапросов` как транзакционная основа Inbox. В нём ключом служит `SourceSystemInstance + MessageId`, а операция, hash исходного envelope, статус обработки и сохранённый ответ фиксируются в той же транзакции, что и бизнес-операция. Отдельный дублирующий регистр Inbox для этого сценария не создаётся.

ERP → EOR должен использовать тот же принцип после согласования полного контракта события и его бизнес-идемпотентного ключа.

Правила:
- ACK — только после успешного commit бизнес-транзакции и Inbox;
- повтор уже завершённого сообщения с тем же хешем — ACK после возврата сохранённого результата без повторного бизнес-действия;
- конфликт хеша, неизвестный EventType, некорректная схема или запрещённый источник — постоянный отказ с записью диагностики и reject в соответствии с DLX-политикой очереди;
- временная внутренняя/инфраструктурная ошибка — без ACK; повторная доставка должна выполняться через согласованную retry/DLX-топологию, а не через бесконечный tight loop;
- ACK не подтверждает публикацию исходящего события; исходящее событие обрабатывается независимо через Outbox.

PinkRabbitMQ `BasicReject` не предоставляет отдельного параметра requeue в текущем API. Поэтому поведение reject/retry должно быть согласовано с фактическими DLX/TTL bindings RabbitMQ до включения Consumer. Consumer не должен самостоятельно объявлять или менять топологию брокера.

## Исходящий EOR Outbox

Существующие `EOR_Outbox`, `ОчередьИсходящихСообщений`, `ДоставкиИсходящихСообщений` и `ОчередьДоставкиOutbox` сохраняются как персистентная модель. Устаревшая HTTP-реализация удалена; исходящие события публикуются только через RabbitMQ Outbox.

Реализация в `EOR_ДоставкаOutbox`:

1. В короткой транзакции захватывает до 50 задач с арендой и GUID обработчика.
2. Вне транзакции формирует envelope из неизменяемой записи Outbox и публикует через `BasicPublishConfirmed`, persistent delivery и `mandatory=true`.
3. Использует default exchange (`Exchange=""`) и routing key, равный имени очереди: `eor_to_pdm_events` или `eor_to_erp_events`. Имена системных кодов получателей берутся из защищённого файла настроек, не угадываются в исходниках.
4. Считает задачу доставленной только при `status=confirmed`, `publisherConfirmed=true`, `routed=true`, `outcomeCertain=true`.
5. При `returned`, `nack`, `lost`, `timeout`, `error` оставляет тот же MessageId и планирует повтор с ограниченной задержкой. При неопределённом состоянии канала прекращает текущую пачку и переподключается на следующем запуске.
6. В отдельной короткой транзакции фиксирует результат только при совпадении lease owner/fencing token. Устаревший обработчик не меняет запись, уже перехваченную другим запуском.

`EntityVersion` формируется из монотонного `НомерПоследовательности` EOR; `SourceObjectId` берётся из Payload, а при отсутствии — из EntityId. `CausationId` берётся из Payload (`CausationId`/`RequestMessageId`), затем из CorrelationId; если все отсутствуют, используется MessageId.

Dispatcher не вызывает DeclareQueue/DeclareExchange и не меняет RabbitMQ bindings. Отсутствующая очередь обнаруживается через mandatory Basic.Return. Неизвестный код получателя — постоянная диагностируемая ошибка.

## Объекты первого пакета

1. `EOR_RabbitMQТранспорт` — подключение PinkRabbitMQ, чтение конфигурации, confirmed publish, consumer API и разбор результата публикации.
2. `EOR_RabbitMQInbox` — регистрация входящего сообщения, проверка повторов/конфликтов и атомарная фиксация результата.
3. `EOR_RabbitMQConsumer` — пакетное чтение `pdm_to_eor_events`; подключение `erp_to_eor_events` и обработчик ERP → EOR остаются следующим этапом.
4. `EOR_ДоставкаOutbox` — RabbitMQ Publisher Confirm при сохранении lease/retry/fencing; legacy HTTP sender удалён.
5. Настройки подключения EOR к RabbitMQ в защищённом файле с ACL; подготовлен bootstrap-скрипт.
6. XML метаданных и включение объектов в подсистему интеграции; регламентное задание Outbox остаётся отключённым до отдельной проверки.
7. Автономные read-only проверки контрактов/исходников; CI статическая проверка включена.

Обработчик `ОбработатьСобытиеRabbitMQ` перенесён из `EOR_HTTPШлюз` в `EOR_RabbitMQInbox`; HTTP API больше не владеет RabbitMQ-бизнес-логикой.

## Критерии приёмки

- PinkRabbitMQ: Windows x64 Release / MSVC v143 build; тесты ACK, NACK, Basic.Return/NO_ROUTE, mandatory=false, активный BasicConsume, совместимость старого BasicPublish.
- EOR: обе входящие очереди читаются независимо; повтор сообщения не создаёт повторную сущность/связь; конфликт одного MessageId с другим payload отклоняется.
- ACK никогда не отправляется до commit.
- Outbox не теряет запись при NACK/RETURN/timeout/разрыве соединения; повтор использует тот же MessageId.
- При конкурентном захвате устаревший worker не может зафиксировать результат поверх новой аренды.
- Нет HTTP-доставки, прямой публикации мимо Outbox, бесконечных повторов или автоматического relink.
- Никаких изменений production и RabbitMQ topology в рамках сборки исходного пакета.

## Открытые release gates

До включения EOR Consumer необходимо сверить фактические RabbitMQ bindings, DLX/TTL retry policy, учётные данные и точные коды экземпляров PDM/ERP. Дополнительно необходимо установить DLL PinkRabbitMQ 2.2.0.53 на сервер EOR и проверить её SHA-256. До завершения этих проверок нельзя запускать Consumer или регламентное задание Outbox. До первой сборки конфигурации необходимо проверить XML метаданных на платформе EOR 8.3.27.1859. Отсутствие этих проверок не компенсируется успешной компиляцией BSL-текста или успешными тестами PinkRabbitMQ.
