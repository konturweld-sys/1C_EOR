# RabbitMQ transport EOR — реализованный контур Gate 2

**Статус:** реализовано в исходниках `main`; сквозная работоспособность PDM–EOR–ERP подтверждена владельцем проекта.  
**Актуализация:** 2026-12-24.  
**Область:** EOR Consumer для PDM и ERP, EOR transactional Inbox/Outbox и RabbitMQ Outbox delivery.

> Документ заменяет первоначальный план транспортного пакета от 10.12.2026. Старые утверждения о том, что PDM/ERP-потоки не реализованы или сквозной обмен не замкнут, более не актуальны.

## 1. Фактические маршруты

| Направление | Очередь | EventType |
|---|---|---|
| PDM → EOR | `pdm_to_eor_events` | `RegisterEntityRequested` |
| EOR → PDM | `eor_to_pdm_events` | `EntityRegistrationConfirmed` |
| ERP → EOR | `erp_to_eor_events` | `ERPSourceObjectRegistrationRequested` |
| EOR → ERP | `eor_to_erp_events` | `ERPSourceObjectRegistrationConfirmed` |

Полный снимок PDM → ERP идёт напрямую по `pdm_to_erp_events` и не проходит через EOR.

EOR использует RabbitMQ default exchange: Exchange — пустая строка, routing key — имя целевой очереди. Приложение не объявляет очереди, exchange, bindings или DLX policies.

## 2. Входящий PDM поток

Модуль: `EOR_RabbitMQInbox`; Consumer: `EOR_RabbitMQConsumer`.

1. Consumer читает ограниченную пачку сообщений из `pdm_to_eor_events` с manual ACK и prefetch 10.
2. Inbox проверяет обязательные поля Envelope, `SchemaVersion = "1.0"`, `EntityType = "Nomenclature"`, `EventType = "RegisterEntityRequested"` и согласованность Payload.
3. Бизнес-регистрация выполняется через `EOR_ТранзакционноеЯдро.RegisterEntity`.
4. В той же транзакции фиксируются результат операции, запись идемпотентности/транспортного Inbox и исходящее подтверждение EOR Outbox.
5. Только после успешного возврата ядра Consumer вызывает BasicAck.

При исключении или неуспешном результате Consumer не ACK-ает сообщение, освобождает соединение и завершает текущую обработку. Повторная доставка зависит от поведения RabbitMQ при закрытии соединения и настроек очереди.

## 3. Входящий ERP поток

Модуль: `EOR_RabbitMQERPInbox`; Consumer: `EOR_RabbitMQERPConsumer`.

1. Consumer читает `erp_to_eor_events` с manual ACK и prefetch 10.
2. Проверяет Envelope и `ERPSourceObjectRegistrationRequested`, сверяет верхнеуровневые и вложенные идентификаторы.
3. Проверяет, что SourceSystemInstance является активным экземпляром ERP, EntityId существует и имеет тип `Nomenclature`.
4. Вызывает `EOR_ТранзакционноеЯдро.LinkSourceObject`; EOR регистрирует ERP-объект для существующей корпоративной сущности и не создаёт новую сущность.
5. В одной транзакции фиксируются связь, Inbox и исходящее подтверждение `ERPSourceObjectRegistrationConfirmed`.
6. BasicAck выполняется после успешного возврата ядра.

## 4. Исходящий EOR Outbox

Модули:
- `EOR_Outbox` — постановка исходящих сообщений внутри активной бизнес-транзакции;
- `EOR_ДоставкаOutbox` — lease, захват пачки, формирование Envelope, публикация и фиксация результата;
- `EOR_RabbitMQТранспорт` — подключение PinkRabbitMQ 2.2.0.53, Publisher Confirms, manual ACK/Reject.

Dispatcher определяет очередь по информационной системе получателя:
- PDM → `eor_to_pdm_events`;
- ERP → `eor_to_erp_events`.

Публикация выполняется через default exchange с именем очереди как routing key. Успех требует подтверждённого Publisher Confirm, маршрутизации и определённого результата. При timeout/lost/error текущая пачка прекращается; повтор использует исходный MessageId.

Сетевые вызовы выполняются вне транзакции базы. Захват lease и фиксация результата доставки выполняются отдельными транзакциями.

## 5. Ошибки, ACK и DLQ

- ACK — только после commit бизнес-операции и Inbox.
- Повтор с тем же MessageId и тем же содержимым не должен повторять бизнес-эффект.
- MessageId с другим содержимым является конфликтом целостности.
- BasicReject в PinkRabbitMQ 2.2.0.53 не имеет отдельного параметра requeue.
- Для временной технической ошибки ACK/Reject не отправляется; сообщение остаётся unacked, текущий цикл завершается.
- Для постоянного Reject попадание в DLQ зависит от фактических DLX bindings/policies. EOR не меняет эти настройки автоматически.

## 6. ScheduledJob в репозитории

| Задание | Метод | Значение XML `Use` |
|---|---|---|
| `EOR_ПриемИзPDM` | `EOR_RabbitMQConsumer.ВыполнитьЦиклПриемаPDM` | `true` |
| `EOR_ПриемИзERP` | `EOR_RabbitMQERPConsumer.ВыполнитьЦиклПриемаERP` | `true` |
| `EOR_ДоставкаOutbox` | `EOR_ДоставкаOutbox.ВыполнитьЦиклДоставки` | `false` |

Это значения экспортированных XML-метаданных. Фактическое состояние регламентных заданий в конкретной информационной базе проверяется отдельно. Нельзя считать, что `Use=true` в репозитории доказывает, что задание запущено в runtime.

## 7. Основные объекты

- `EOR_RabbitMQТранспорт`
- `EOR_RabbitMQConsumer`
- `EOR_RabbitMQInbox`
- `EOR_RabbitMQERPConsumer`
- `EOR_RabbitMQERPInbox`
- `EOR_Outbox`
- `EOR_ДоставкаOutbox`
- `EOR_ТранзакционноеЯдро`
- `EOR_InboxИнтеграции`
- `ОчередьИсходящихСообщений`, `ДоставкиИсходящихСообщений` и связанные регистры идемпотентности/истории.

## 8. Внешняя документация

Актуальная сквозная документация ведётся в [1C_Document / Интеграции](https://github.com/konturweld-sys/1C_Document/tree/main/Интеграции):
- [Фактическая архитектура PDM–EOR–ERP](https://github.com/konturweld-sys/1C_Document/blob/main/Интеграции/Фактическая-архитектура-PDM-EOR-ERP.md)
- [Топология RabbitMQ](https://github.com/konturweld-sys/1C_Document/blob/main/Интеграции/Утверждённая-топология-RabbitMQ-PDM-EOR-ERP.md)
- [Канонический контракт v1.0](https://github.com/konturweld-sys/1C_Document/tree/main/Интеграции/Контракты/EOR-v1.0)
