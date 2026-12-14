[CmdletBinding()]
param(
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot),
    [switch]$CheckComponentPath
)

$ErrorActionPreference = "Stop"
$failures = [System.Collections.Generic.List[string]]::new()
$checks = 0

function Assert-Check {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if ($Condition) {
        Write-Host "[PASS] $Message" -ForegroundColor Green
    }
    else {
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        $script:failures.Add($Message)
    }
}

function Read-RepoText {
    param([string]$RelativePath)
    $path = Join-Path $RepositoryRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required file not found: $RelativePath"
    }
    return Get-Content -LiteralPath $path -Raw -Encoding UTF8
}

$xmlFiles = @(
    "Configuration.xml",
    "Subsystems/ИнтеграцияИОчереди.xml",
    "CommonModules/EOR_RabbitMQInbox.xml",
    "CommonModules/EOR_RabbitMQТранспорт.xml",
    "CommonModules/EOR_RabbitMQConsumer.xml",
    "CommonModules/EOR_RabbitMQERPInbox.xml",
    "CommonModules/EOR_RabbitMQERPConsumer.xml",
    "InformationRegisters/ОчередьИсходящихСообщений.xml",
    "InformationRegisters/EOR_НастройкиИнтеграцииRabbitMQ.xml",
    "DataProcessors/НастройкиИнтеграцииRabbitMQ.xml",
    "DataProcessors/НастройкиИнтеграцииRabbitMQ/Forms/Форма.xml",
    "DataProcessors/НастройкиИнтеграцииRabbitMQ/Forms/Форма/Ext/Form.xml",
    "ScheduledJobs/EOR_ДоставкаOutbox.xml"
)

foreach ($relative in $xmlFiles) {
    try {
        $xmlDocument = [xml](Read-RepoText $relative)
        Assert-Check $true "XML is well-formed: $relative"
    }
    catch {
        Assert-Check $false "XML is well-formed: $relative ($($_.Exception.Message))"
    }
}

$config = Read-RepoText "Configuration.xml"
$subsystem = Read-RepoText "Subsystems/ИнтеграцияИОчереди.xml"
$inbox = Read-RepoText "CommonModules/EOR_RabbitMQInbox/Ext/Module.bsl"
$transport = Read-RepoText "CommonModules/EOR_RabbitMQТранспорт/Ext/Module.bsl"
$http = Read-RepoText "CommonModules/EOR_HTTPШлюз/Ext/Module.bsl"
$outbox = Read-RepoText "CommonModules/EOR_ДоставкаOutbox/Ext/Module.bsl"
$outboxCore = Read-RepoText "CommonModules/EOR_Outbox/Ext/Module.bsl"
$settingsRegister = Read-RepoText "InformationRegisters/EOR_НастройкиИнтеграцииRabbitMQ.xml"
$settingsForm = Read-RepoText "DataProcessors/НастройкиИнтеграцииRabbitMQ/Forms/Форма/Ext/Form/Module.bsl"
$settingsFormXml = Read-RepoText "DataProcessors/НастройкиИнтеграцииRabbitMQ/Forms/Форма/Ext/Form.xml"
$settingsProcessor = Read-RepoText "DataProcessors/НастройкиИнтеграцииRabbitMQ.xml"
$job = Read-RepoText "ScheduledJobs/EOR_ДоставкаOutbox.xml"

$consumer = Read-RepoText "CommonModules/EOR_RabbitMQConsumer/Ext/Module.bsl"
$erpInbox = Read-RepoText "CommonModules/EOR_RabbitMQERPInbox/Ext/Module.bsl"
$erpConsumer = Read-RepoText "CommonModules/EOR_RabbitMQERPConsumer/Ext/Module.bsl"
$erpContract = Read-RepoText "docs/architecture/erp-source-registration-contract-v1.md"

foreach ($module in @("EOR_RabbitMQInbox", "EOR_RabbitMQТранспорт", "EOR_RabbitMQConsumer", "EOR_RabbitMQERPInbox", "EOR_RabbitMQERPConsumer")) {
    Assert-Check ($config.Contains("<CommonModule>$module</CommonModule>")) "Configuration.xml registers $module"
    Assert-Check ($subsystem.Contains("CommonModule.$module")) "Integration subsystem exposes $module"
}

$inboxReady = $inbox.Contains("Функция ОбработатьСобытиеRabbitMQ") -and $inbox.Contains("EOR_ТранзакционноеЯдро.RegisterEntity") -and $inbox.Contains("EOR_Идемпотентность.ВычислитьХешКаноническогоJSON")
Assert-Check $inboxReady "PDM registration handler uses EOR transaction core and idempotency journal"
Assert-Check ($inbox.Contains("EntityVersionИзPayload") -and $inbox.Contains("EntityVersion <> 1")) "PDM registration payload version matches the root envelope version"
Assert-Check (-not $http.Contains("ОбработатьСобытиеRabbitMQ")) "HTTP gateway no longer owns RabbitMQ business handler"

foreach ($api in @("BasicConsume", "BasicConsumeMessage", "BasicAck", "BasicReject", "BasicPublishConfirmed")) {
    Assert-Check ($transport.Contains($api)) "PinkRabbitMQ API is wired: $api"
}

$confirmReady = $transport.Contains("publisherConfirmed") -and $transport.Contains("outcomeCertain") -and $transport.Contains("routed")
Assert-Check $confirmReady "Publisher Confirm requires ACK, certain outcome and mandatory routing"
Assert-Check ($transport.Contains("Ошибка чтения RabbitMQ Consumer") -and $transport.Contains("RabbitMQ ACK не выполнен") -and $transport.Contains("RabbitMQ Reject не выполнен")) "Consumer receive and acknowledgement errors are surfaced"
Assert-Check (-not [regex]::IsMatch($transport, "\.\s*DeclareQueue\s*\(") -and -not [regex]::IsMatch($transport, "\.\s*DeclareExchange\s*\(")) "Transport does not mutate RabbitMQ topology"
Assert-Check ($consumer.Contains("pdm_to_eor_events") -and $consumer.Contains("EOR_RabbitMQInbox.ОбработатьСобытиеRabbitMQ") -and $consumer.Contains("ПодтвердитьСообщение")) "PDM Consumer processes the approved queue and ACKs only successful business results"
$pdmConfirmationReady = $inbox.Contains('"EntityRegistrationConfirmed"') -and $inbox.Contains('PayloadПодтверждения.Вставить("RequestMessageId", MessageId)') -and $inbox.Contains('PayloadПодтверждения.Вставить("SourceObjectId", SourceObjectId)') -and $inbox.Contains('PayloadПодтверждения.Вставить("CausationId", MessageId)')
Assert-Check $pdmConfirmationReady "PDM registration emits an EntityRegistrationConfirmed payload with request/source identity"

$erpConfirmationReady = $erpInbox.Contains('"ERPSourceObjectRegistrationConfirmed"') -and $erpInbox.Contains('PayloadПодтверждения.Вставить("RequestMessageId", MessageId)') -and $erpInbox.Contains('PayloadПодтверждения.Вставить("ERPSourceObjectId", ERPSourceObjectId)') -and $erpInbox.Contains('PayloadПодтверждения.Вставить("Linked", Истина)')
Assert-Check $erpConfirmationReady "ERP registration emits a durable confirmation payload for the ERP source object"

Assert-Check (-not $config.Contains("<ScheduledJob>EOR_RabbitMQConsumer</ScheduledJob>")) "PDM Consumer is not registered as an automatic scheduled job"

$erpInboxReady = $erpInbox.Contains("ERPSourceObjectRegistrationRequested") -and $erpInbox.Contains("EOR_ТранзакционноеЯдро.LinkSourceObject") -and $erpInbox.Contains("ВычислитьХешКаноническогоJSON") -and $erpInbox.Contains("ERPSourceObjectRegistrationConfirmed")
Assert-Check $erpInboxReady "ERP Inbox validates the registration contract and uses transactional LinkSourceObject"
Assert-Check ($erpInbox.Contains("erp_to_eor_events") -eq $false) "ERP Inbox remains transport-independent; queue consumption belongs to the Consumer"
Assert-Check ($erpConsumer.Contains("erp_to_eor_events") -and $erpConsumer.Contains("EOR_RabbitMQERPInbox.ОбработатьСобытиеRabbitMQ") -and $erpConsumer.Contains("ПодтвердитьСообщение")) "ERP Consumer reads the approved queue and ACKs only successful business results"
Assert-Check ($erpContract.Contains("ERPSourceObjectRegistrationRequested") -and $erpContract.Contains("ERPSourceObjectRegistrationConfirmed") -and $erpContract.Contains("EntityId") -and $erpContract.Contains("ERPSourceObjectId")) "ERP registration contract documents request and confirmation payloads"
Assert-Check (-not $config.Contains("<ScheduledJob>EOR_RabbitMQERPConsumer</ScheduledJob>")) "ERP Consumer is not registered as an automatic scheduled job"

$dispatchStart = $outbox.IndexOf("Процедура ВыполнитьЦиклДоставки() Экспорт")
$dispatchEnd = $outbox.IndexOf("КонецПроцедуры", $dispatchStart)
$dispatchCode = if ($dispatchStart -ge 0 -and $dispatchEnd -gt $dispatchStart) { $outbox.Substring($dispatchStart, $dispatchEnd - $dispatchStart) } else { "" }
$dispatchReady = $dispatchCode.Contains("ЗахватитьПачку") -and $dispatchCode.Contains("ОтправитьСообщениеRabbitMQ") -and $dispatchCode.Contains("ЗафиксироватьРезультат") -and -not $dispatchCode.Contains("HTTPСоединение")
Assert-Check $dispatchReady "EOR Outbox uses lease, RabbitMQ publishing and fenced result persistence"
Assert-Check (-not $outbox.Contains("HTTPСоединение") -and -not $outbox.Contains("ВызватьHTTPМетод") -and -not $outbox.Contains("РазобратьURLВебхука")) "Legacy HTTP Outbox sender has been removed"
$outboxReady = $outbox.Contains("Функция ОтправитьСообщениеRabbitMQ") -and $outbox.Contains("eor_to_pdm_events") -and $outbox.Contains("eor_to_erp_events") -and $outbox.Contains("EOR_RabbitMQТранспорт.ОпубликоватьПодтвержденно")
Assert-Check $outboxReady "EOR Outbox routes to approved PDM/ERP queues with Publisher Confirms"
Assert-Check ($outboxCore.Contains("ЗаписьСообщения.ДатаСозданияUTC = ДатаСозданияUTC")) "Outbox persists immutable UTC event timestamp"
$settingsRegisterReady = $settingsRegister.Contains("<Name>EOR_НастройкиИнтеграцииRabbitMQ</Name>") -and $settingsRegister.Contains("<Name>Пароль</Name>") -and $settingsRegister.Contains("<Name>SourceSystemInstance</Name>") -and $settingsRegister.Contains("<Name>PDMSystemCode</Name>") -and $settingsRegister.Contains("<Name>ERPSystemCode</Name>") -and $settingsRegister.Contains("<WriteMode>Independent</WriteMode>")
Assert-Check $settingsRegisterReady "RabbitMQ settings register stores password and EOR/PDM/ERP identifiers"
Assert-Check ($config.Contains("<InformationRegister>EOR_НастройкиИнтеграцииRabbitMQ</InformationRegister>")) "Configuration.xml registers the EOR RabbitMQ settings register"
Assert-Check ($config.Contains("<DataProcessor>НастройкиИнтеграцииRabbitMQ</DataProcessor>") -and $subsystem.Contains("DataProcessor.НастройкиИнтеграцииRabbitMQ")) "RabbitMQ settings form is included in the integration subsystem"
Assert-Check ($transport.Contains("РегистрыСведений.EOR_НастройкиИнтеграцииRabbitMQ") -and $transport.Contains("Процедура СохранитьНастройки") -and $transport.Contains("ПрочитатьНастройки")) "RabbitMQ transport reads and writes the single 1C settings register"
Assert-Check (-not $transport.Contains("RabbitMQ.json") -and -not $settingsForm.Contains("RabbitMQ.json")) "RabbitMQ settings are not read from or written to an external JSON file"
Assert-Check ($settingsForm.Contains("EOR_RabbitMQТранспорт.ПрочитатьНастройки()") -and $settingsForm.Contains("EOR_RabbitMQТранспорт.СохранитьНастройки(") -and $settingsForm.Contains("ПарольДляПроверки")) "Settings form uses the transport register API and preserves an existing password when the field is blank"
Assert-Check ($settingsFormXml.Contains("<PasswordMode>true</PasswordMode>")) "RabbitMQ password input is visually masked"
Assert-Check ($settingsProcessor.Contains("EOR_НастройкиИнтеграцииRabbitMQ")) "RabbitMQ settings processor documents the register as its single source of truth"
Assert-Check ($job.Contains("<Use>false</Use>")) "EOR Outbox scheduled job remains disabled pending deployment gates"

if ($CheckComponentPath) {
    $dll = "C:\1C\ExternalComponents\PinkRabbitMQ\PinkRabbitMQ64.dll"
    Assert-Check (Test-Path -LiteralPath $dll -PathType Leaf) "PinkRabbitMQ DLL exists: $dll"
}

Write-Host ""
Write-Host "Checks: $checks; failures: $($failures.Count)"
if ($failures.Count -gt 0) { exit 1 }
exit 0
