# EOR ↔ PDM: RabbitMQ integration contract (design)

Status: **Design proposal — not implemented; no runtime settings changed.**  
Branch: `design/rabbitmq-eor-pdm-contract`

## 1. Decision

Use the existing RabbitMQ broker as the primary transport between EOR and PDM_TEST. Do not require IIS, HTTP publication, or the EOR HTTP API for this integration path. Keep the existing HTTP API and HTTP Outbox delivery as a separate transport until the RabbitMQ path is proven; do not run both transports for the same recipient/event.

The business transaction core and transactional Outbox remain authoritative. RabbitMQ is a transport, not the system of record.

## 2. What exists today (verified in main)

### EOR

- `EOR_Outbox.ПоставитьСообщениеВОчередь` writes the immutable event and one delivery task per recipient inside the caller's business transaction.
- `EOR_ДоставкаOutbox.ВыполнитьЦиклДоставки` claims up to 50 tasks with a 900-second lease, then performs HTTP POST outside the transaction, and fences the result update by handler ID.
- Retry policy is already implemented for HTTP (up to 10 attempts, backoff, 408/429/5xx and network errors).
- Scheduled job `EOR_ДоставкаOutbox` currently has `Use=false`.
- HTTP API exposes RegisterEntity, LinkSourceObject, CreateRevision, ChangeRevisionStatus and ApplyChange. The gateway calls the transaction core and supplies API idempotency/hash/audit context.

### PDM Enhanced

- `ПДМ_ИнтеграцияRabbitMQ` already connects using native add-in `ОбщийМакет.PinkRabbitMQ` / `AddIn.BITERP.PinkRabbitMQ`.
- Verified methods used by source code: `Connect`, `BasicPublish`, `GetLastError`.
- Current publisher sends existing PDM nomenclature messages to exchange `1c_integration`, routing key `nomenclature_key`.
- Current settings register defaults to broker `192.168.50.173:5672`, vhost `/`; credentials are read from the PDM settings register.
- No RabbitMQ consumer, ack/nack, queue declaration, publisher-confirm or reconnect API is used by the inspected PDM module. The add-in implementation is stored as a binary common template, so its full API cannot be inferred from the repository source.

## 3. Critical design constraint / capability gate

Before production implementation, inspect the installed `PinkRabbitMQ` native add-in documentation/version and establish whether it supports:
- durable exchange/queue/binding declaration;
- consuming messages (push callback or BasicGet);
- manual ACK/NACK/reject;
- publisher confirms;
- persistent message properties and headers;
- reconnect and heartbeat;
- safe use in 1C server context / external connection.

Do **not** assume these methods exist. If the add-in cannot reliably consume and ACK, implement a supported adapter (a small .NET worker using the official RabbitMQ client, with a narrowly scoped, authenticated local handoff to the 1C server) or replace/extend the add-in. Do not build against guessed method names.

## 4. Topology proposal

Use a dedicated virtual host for EOR/PDM if broker administration permits. If the existing vhost must be reused, use a dedicated exchange and queue namespace and dedicated least-privilege credentials. Do not reuse the current `1c_integration/nomenclature_key` route.

Exchange: `eor.pdm` (topic, durable).

Queues:
- `eor.pdm.commands` — commands from PDM to EOR; bind routing key `command.#`.
- `eor.pdm.command-results` — command results addressed to PDM; bind `result.pdm_test`.
- `eor.pdm.events.pdm_test` — EOR domain events addressed to PDM_TEST; bind `event.pdm_test.#`.
- `eor.pdm.commands.dlq` and `eor.pdm.events.pdm_test.dlq` — dead-letter queues.

Routing keys:
- `command.register-entity`
- `command.link-source-object`
- `command.create-revision`
- `command.change-revision-status`
- `command.apply-change`
- `result.pdm_test`
- `event.pdm_test.entity-created`
- `event.pdm_test.source-object-linked`
- `event.pdm_test.revision-created`
- `event.pdm_test.revision-status-changed`
- `event.pdm_test.change-applied`

Use durable queues, persistent messages, bounded prefetch, manual consumer acknowledgements and publisher confirms. Queue topology must be provisioned explicitly and verified before consumers are enabled. Configure DLX/dead-letter routing and alerting for dead-letter growth.

## 5. Message envelope (JSON UTF-8)

All messages use an envelope. The examples below are illustrative; field names and validation are normative for the implementation.

### Command

```json
{
  "contract": "eor-pdm",
  "schemaVersion": "1.0",
  "messageId": "UUID",
  "correlationId": "UUID",
  "idempotencyKey": "stable-client-generated-key",
  "sourceInstance": "PDM_TEST",
  "target": "EOR",
  "command": "RegisterEntity",
  "sentAtUtc": "2026-12-08T00:00:00Z",
  "payload": {}
}
```

The payload is the operation-specific data already defined by the EOR HTTP API contract. The transport adapter must map it to the existing transaction-core call; it must not duplicate business logic.

### Command result

```json
{
  "contract": "eor-pdm",
  "schemaVersion": "1.0",
  "messageId": "new-result-message-UUID",
  "inReplyTo": "command-message-UUID",
  "correlationId": "same-correlation-UUID",
  "sourceInstance": "EOR",
  "target": "PDM_TEST",
  "operation": "RegisterEntity",
  "success": true,
  "errorCode": "",
  "errorMessage": "",
  "payload": {
    "objectId": "UUID",
    "eventSequence": 1,
    "outboxMessageId": "UUID"
  }
}
```

### Domain event

```json
{
  "contract": "eor-pdm",
  "schemaVersion": "1.0",
  "messageId": "same-UUID-as-EOR-Outbox-message",
  "correlationId": "UUID",
  "sourceInstance": "EOR",
  "target": "PDM_TEST",
  "entityId": "UUID",
  "entitySequence": 1,
  "eventType": "EntityCreated",
  "occurredAtUtc": "2026-12-08T00:00:00Z",
  "payload": {}
}
```

For domain events, preserve the EOR Outbox `ИдентификаторСообщения`, entity sequence, event type, schema version, correlation ID and payload. Do not generate a new event identity during transport.

## 6. Command processing and idempotency

1. PDM creates a unique `messageId`, stable `idempotencyKey` and `correlationId`, persists the outbound command in a local PDM integration outbox, then publishes it.
2. EOR consumer validates envelope, source instance, target, schema version, command allowlist and payload before invoking any business method.
3. EOR resolves the authenticated system instance from trusted integration configuration/credentials; never trust a sender-supplied instance ID alone.
4. EOR invokes the existing `EOR_ТранзакционноеЯдро` operation with a stable idempotency key and canonical payload hash. The exact mapping of the API gateway's JCS hash/idempotency context must be preserved. If direct reuse cannot be safely exposed, extract a shared application-service layer used by both HTTP and RabbitMQ adapters.
5. EOR persists the command result/deduplication record transactionally with the business result, so redelivery cannot repeat the business action.
6. Publish a result message using publisher confirms. A command is ACKed only after its result is durably recorded and can be recovered/re-published. A crash between DB commit and publish must be recoverable from an EOR command-result outbox; do not ACK and lose the response.
7. Invalid/permanent commands are recorded and routed to DLQ or a terminal-rejection flow; transient infrastructure errors are NACK/requeued with bounded retry. Avoid infinite hot requeue.

The existing HTTP idempotency register must not be bypassed or weakened. Verify operation-specific idempotency semantics, including scope and canonical hash, before implementation.

## 7. Event delivery from EOR Outbox

Replace only the transport phase of the EOR Outbox dispatcher; preserve the existing three-phase claim / network-send / fenced-result pattern.

- Claim delivery tasks transactionally and outside the transaction publish the immutable Outbox payload to `eor.pdm`.
- Use `ИдентификаторСообщения` as RabbitMQ message identity and `ИдентификаторСообщения` + recipient as the delivery-task key.
- Mark a delivery as Sent only after publisher confirmation from RabbitMQ.
- If publish outcome is unknown (connection loss before confirm), retry the same message identity. Consumer deduplication makes this safe.
- Keep retry count, backoff, lease, fencing and manual retry semantics. Revisit the current 50 × 15-second HTTP assumptions; use broker-operation timeouts and measured batch sizing.
- Add a transport discriminator/configuration so a recipient is delivered by exactly one active transport (RabbitMQ or HTTP), never both.
- Do not enable the current HTTP scheduled job while the RabbitMQ dispatcher is being validated. The existing scheduled job is currently disabled in repository metadata.

## 8. PDM event receiver and local persistence

PDM needs a durable inbox register keyed by `MessageId`, storing at least source, schema version, entity ID, entity sequence, event type, correlation ID, payload/hash, receive time, processing state, attempt count and last error.

Receiver flow:
1. Receive with manual ACK.
2. Validate schema, source and target.
3. In a short transaction, insert/check inbox identity. A duplicate already completed message is ACKed without reapplying.
4. Apply the event through a dedicated PDM application service and persist completion atomically with local business changes.
5. ACK only after commit. If processing fails transiently, NACK/retry; permanent/schema/contract failures go to DLQ.
6. Enforce per-entity ordering using `entitySequence`. Detect gaps and defer/request replay; never silently apply sequence N+1 before N.
7. Keep raw message and processing outcome available for diagnostics.

The exact PDM target objects and mapping from EOR event payloads must be defined against the active PDM configuration and technical proposal before any write behavior is implemented.

## 9. Security and operations

- Dedicated least-privilege broker identities: PDM_TEST publisher/consumer rights only for its command/result/event queues; EOR rights only for required exchange/queues.
- Prefer TLS (AMQPS) where broker/network topology supports it; validate certificates. If current broker only exposes AMQP 5672, explicitly record the LAN trust boundary and firewall scope before enabling.
- No secrets in source control, logs, message bodies, or chat. Store credentials using the platform's approved protected configuration/secret store; the current PDM settings register stores a password as ordinary string and must be assessed before reuse.
- Restrict broker access by firewall to the required application hosts.
- Log MessageId, CorrelationId, routing key, queue, operation, result, retry count and error category; never log credentials or sensitive payload fields.
- Monitor queue depth, unacked messages, consumer count, publish confirms, redeliveries, DLQ depth, oldest message age and Outbox Pending/Failed counts.

## 10. Implementation plan (gated; no production changes)

### Phase 0 — capability and environment discovery
- Identify RabbitMQ broker version, node/cluster, vhost, existing exchange/queue/bindings, TLS status, users and permissions. Read-only inspection only.
- Identify installed `PinkRabbitMQ` add-in version, documentation and actual method list. Prove server-side availability in the 1C server execution context.
- Confirm whether the EOR and PDM application servers can reach the broker and whether both systems can use the same supported transport library.
- Produce a capability matrix. No queue declarations, settings changes or test messages yet.

### Phase 1 — contract and application-service boundary
- Finalize envelope, operation payload schemas, event schemas, routing, error taxonomy, ordering and replay policy.
- Refactor HTTP gateway mapping into shared application services without changing existing HTTP behavior; both adapters call the same transaction core.
- Add automated contract/schema validation and test vectors.

### Phase 2 — EOR RabbitMQ adapter
- Add command consumer, transactional command inbox/idempotency, result outbox and publisher.
- Add RabbitMQ Outbox dispatcher preserving leases/fencing/retry.
- Add transport configuration per recipient and operational monitor.
- Keep adapters disabled by default.

### Phase 3 — PDM RabbitMQ adapter
- Add command outbox and result inbox.
- Add event inbox/consumer, dedupe and sequence enforcement.
- Map EOR event payloads to PDM objects only after the mapping is approved.
- Preserve existing nomenclature publisher and its exchange/routing unchanged.

### Phase 4 — isolated integration verification
- Use only PDM_TEST and a dedicated test vhost/queues.
- First test broker connectivity and publish/consume/ACK with non-business diagnostic messages.
- Then test command validation/rejection, idempotent redelivery, lost-confirm recovery, duplicate event, out-of-order event, DLQ, retry and restart recovery.
- Only after all production objects exist and the user explicitly authorizes functional testing, execute business scenarios against the test base. Never test against production EOR/PDM.

### Phase 5 — controlled activation
- Enable RabbitMQ delivery for PDM_TEST only.
- Verify no duplicate delivery path is active (HTTP Outbox disabled for that recipient).
- Observe queue/Outbox metrics and audit logs before expanding scope.

## 11. Acceptance criteria

- No IIS/HTTP publication required for the RabbitMQ path.
- Each command causes at most one business effect despite duplicate delivery/restart.
- Each EOR event is durably delivered at least once and applied at most once in PDM.
- Per-entity event order is preserved or gaps are explicitly detected and repaired.
- No Outbox item is marked Sent without broker publisher confirmation.
- No command is ACKed before durable result recovery is guaranteed.
- Crash/restart at every boundary does not lose commands, results or events.
- DLQ and operational monitoring make permanent failures visible.
- Existing PDM nomenclature RabbitMQ routes remain unaffected.

## 12. Open decisions (must be resolved before coding)

1. Exact RabbitMQ host, version, vhost and network endpoints for the EOR/PDM_TEST path.
2. Whether to create a dedicated vhost or use the existing vhost with isolated names.
3. Actual PinkRabbitMQ add-in consume/ack/confirm capabilities; otherwise choose a supported .NET adapter.
4. Approved secret storage and AMQPS certificate strategy.
5. PDM mapping of each EOR event to concrete objects/registers and conflict policy.
6. Whether command replies are synchronous request/reply (preferred via correlation/reply queue) or asynchronous durable results. The contract above assumes asynchronous durable results.
7. Whether the EOR API idempotency implementation can be safely reused directly or requires a shared service boundary.

**No business data, broker topology, scheduled jobs, or runtime configuration was changed while preparing this design.**
