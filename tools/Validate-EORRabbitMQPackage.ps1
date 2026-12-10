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
    "CommonModules/EOR_RabbitMQТранспорт.xml"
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
$consumer = Read-RepoText "CommonModules/EOR_RabbitMQConsumer/Ext/Module.bsl"

foreach ($module in @("EOR_RabbitMQInbox", "EOR_RabbitMQТранспорт")) {
    Assert-Check ($config.Contains("<CommonModule>$module</CommonModule>")) "Configuration.xml registers $module"
    Assert-Check ($subsystem.Contains("CommonModule.$module")) "Integration subsystem exposes $module"
}

$inboxReady = $inbox.Contains("Функция ОбработатьСобытиеRabbitMQ") -and $inbox.Contains("EOR_ТранзакционноеЯдро.RegisterEntity") -and $inbox.Contains("EOR_Идемпотентность.ВычислитьХешКаноническогоJSON")
Assert-Check $inboxReady "PDM registration handler uses EOR transaction core and idempotency journal"
Assert-Check (-not $http.Contains("ОбработатьСобытиеRabbitMQ")) "HTTP gateway no longer owns RabbitMQ business handler"

foreach ($api in @("BasicConsume", "BasicConsumeMessage", "BasicAck", "BasicReject", "BasicPublishConfirmed")) {
    Assert-Check ($transport.Contains($api)) "PinkRabbitMQ API is wired: $api"
}

$confirmReady = $transport.Contains("publisherConfirmed") -and $transport.Contains("outcomeCertain") -and $transport.Contains("routed")
Assert-Check $confirmReady "Publisher Confirm requires ACK, certain outcome and mandatory routing"
Assert-Check (-not [regex]::IsMatch($transport, "\.\s*DeclareQueue\s*\(") -and -not [regex]::IsMatch($transport, "\.\s*DeclareExchange\s*\(")) "Transport does not mutate RabbitMQ topology"
Assert-Check ($consumer.Contains("pdm_to_eor_events") -and $consumer.Contains("EOR_RabbitMQInbox.ОбработатьСобытиеRabbitMQ") -and $consumer.Contains("ПодтвердитьСообщение")) "PDM Consumer processes the approved queue and ACKs only successful business results"
Assert-Check ($outbox.Contains("HTTP-доставка Outbox отключена") -and $outbox.Contains("Процедура ВыполнитьЦиклДоставки")) "Legacy HTTP Outbox entry point remains disabled"

if ($CheckComponentPath) {
    $dll = "C:\1C\ExternalComponents\PinkRabbitMQ\PinkRabbitMQ64.dll"
    Assert-Check (Test-Path -LiteralPath $dll -PathType Leaf) "PinkRabbitMQ DLL exists: $dll"
}

Write-Host ""
Write-Host "Checks: $checks; failures: $($failures.Count)"
if ($failures.Count -gt 0) { exit 1 }
exit 0
