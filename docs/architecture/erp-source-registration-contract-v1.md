# ERP → EOR: контракт регистрации локального объекта v1.0

## Статус

Контракт реализован в обеих сторонах потока: ERP формирует `ERPSourceObjectRegistrationRequested` в Outbox и публикует его в `erp_to_eor_events`; EOR принимает его через `EOR_RabbitMQERPInbox` / `EOR_RabbitMQERPConsumer`, регистрирует локальный объект через `LinkSourceObject` и отправляет `ERPSourceObjectRegistrationConfirmed`; ERP принимает подтверждение и сверяет его с исходной Outbox-записью. Работоспособность сквозной интеграции подтверждена владельцем проекта.

Топология RabbitMQ создаётся и обслуживается инфраструктурно; приложения используют существующие очереди и не объявляют bindings.

## Маршрут

- Очередь: `erp_to_eor_events`.
- EventType: `ERPSourceObjectRegistrationRequested`.
- Ответная очередь: `eor_to_erp_events`.
- Ответный EventType: `ERPSourceObjectRegistrationConfirmed`.
- SchemaVersion: `1.0`.
- EntityType: `Nomenclature`.

## Envelope

| Поле | Тип | Правило |
|---|---|---|
| MessageId | string | GUID, уникален для события |
| CreatedAtUtc | string | UTC timestamp |
| EventTimestampUtc | string | UTC timestamp события |
| SourceSystemInstance | string | Код активного экземпляра ERP в EOR |
| SourceObjectId | string | ERP ID локального объекта, до 150 символов |
| EntityType | string | Только `Nomenclature` |
| EventType | string | Только `ERPSourceObjectRegistrationRequested` |
| EntityVersion | number | Положительное число |
| SchemaVersion | string | `1.0` |
| CorrelationId | string | Сквозной ID операции, до 64 символов |
| CausationId | string | MessageId события PDM → ERP, до 64 символов |
| Payload | object | Состав ниже |

## Payload запроса

| Поле | Тип | Правило |
|---|---|---|
| EntityId | string | GUID корпоративной сущности, полученный ERP от EOR через PDM |
| ERPSourceObjectId | string | Точное совпадение с Envelope.SourceObjectId |
| ERPSourceObjectType | string | Для сценария номенклатуры — `Nomenclature` |
| EntityVersion | number | Совпадает с Envelope.EntityVersion |
| InitialSnapshot | object | Снимок ERP-объекта на момент привязки |

Пример:

```json
{
  "MessageId": "11111111-2222-4333-8444-555555555555",
  "CreatedAtUtc": "2026-12-10T12:00:00Z",
  "EventTimestampUtc": "2026-12-10T12:00:00Z",
  "SourceSystemInstance": "ERP-PROD-01",
  "SourceObjectId": "000000123",
  "EntityType": "Nomenclature",
  "EventType": "ERPSourceObjectRegistrationRequested",
  "EntityVersion": 1,
  "SchemaVersion": "1.0",
  "CorrelationId": "11111111-2222-4333-8444-555555555555",
  "CausationId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
  "Payload": {
    "EntityId": "99999999-8888-4777-8666-555555555555",
    "ERPSourceObjectId": "000000123",
    "ERPSourceObjectType": "Nomenclature",
    "EntityVersion": 1,
    "InitialSnapshot": {
      "Наименование": "Пример номенклатуры"
    }
  }
}
```

Идентификаторы и снимок в примере условные.

## Бизнес-обработка EOR

1. Проверить envelope, GUID, EventType, SchemaVersion и согласованность идентификаторов.
2. Разрешить SourceSystemInstance только в активный экземпляр информационной системы, код которой совпадает с защищённой настройкой `ERPSystemCode`.
3. Проверить, что EntityId существует, не помечен на удаление и относится к активному типу `Nomenclature`.
4. Вычислить hash исходного envelope и вызвать `EOR_ТранзакционноеЯдро.LinkSourceObject`.
5. Использовать MessageId как ключ идемпотентности. Привязка, история, Outbox и журнал идемпотентности фиксируются ядром в одной транзакции.
6. Не переносить и не перезаписывать существующие связи. Конфликт уникальности не должен приводить к частичной записи.
7. ACK брокеру разрешён только после успешного результата ядра. При временной ошибке сообщение остаётся unacked; фактическая retry/DLX policy должна быть проверена до запуска Consumer.

## Ответ EOR → ERP

EOR создаёт Outbox-событие `ERPSourceObjectRegistrationConfirmed` для ERP. Payload содержит:

- `RequestMessageId` и `CausationId` — MessageId исходного запроса;
- `EntityId` — корпоративная сущность;
- `SourceSystemInstance` — код экземпляра ERP;
- `ERPSourceObjectId` — ID ERP-объекта;
- `EntityType` — `Nomenclature`;
- `EntityVersion` — версия сущности;
- `Linked` — `true`.

Outbox использует существующий механизм доставки EOR. Публикация выполняется вне бизнес-транзакции.

## Границы

- Контракт не создаёт новую корпоративную сущность: она уже зарегистрирована PDM.
- Полный снимок PDM продолжает передаваться напрямую PDM → ERP через `pdm_to_erp_events`.
- EOR не создаёт и не изменяет RabbitMQ topology.
- Consumer не назначается регламентным заданием и не запускается автоматически.
