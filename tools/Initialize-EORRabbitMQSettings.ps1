[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ServiceAccount,

    [string]$Path = "C:\1C\EOR\RabbitMQ.json"
)

$ErrorActionPreference = "Stop"

function Read-RequiredValue {
    param([string]$Prompt)
    $value = Read-Host $Prompt
    if ([string]::IsNullOrWhiteSpace($value)) {
        throw "A required value was not supplied: $Prompt"
    }
    return $value.Trim()
}

$server = Read-RequiredValue "RabbitMQ host/IP"
$portText = Read-Host "RabbitMQ port [5672]"
if ([string]::IsNullOrWhiteSpace($portText)) { $portText = "5672" }
$port = 0
if (-not [int]::TryParse($portText, [ref]$port) -or $port -lt 1 -or $port -gt 65535) {
    throw "RabbitMQ port must be between 1 and 65535."
}

$username = Read-RequiredValue "RabbitMQ username"
$securePassword = Read-Host "RabbitMQ password" -AsSecureString
$vhost = Read-RequiredValue "RabbitMQ virtual host (usually /)"
$eorInstance = Read-RequiredValue "Exact EOR SourceSystemInstance code from EOR catalog"
$pdmCode = Read-RequiredValue "Exact InformationSystems.Code for PDM in EOR"
$erpCode = Read-RequiredValue "Exact InformationSystems.Code for ERP in EOR"

$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword)
try {
    $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
}

$settings = [ordered]@{
    Server = $server
    Port = $port
    Username = $username
    Password = $password
    VirtualHost = $vhost
    SourceSystemInstance = $eorInstance
    PDMSystemCode = $pdmCode
    ERPSystemCode = $erpCode
}

$directory = Split-Path -Parent $Path
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$json = $settings | ConvertTo-Json -Depth 4
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)

# Replace inherited permissions. The 1C service identity can read and update
# this file only; SYSTEM and local Administrators retain full control.
$serviceSid = ([System.Security.Principal.NTAccount]$ServiceAccount).Translate([System.Security.Principal.SecurityIdentifier])
$systemSid = [System.Security.Principal.SecurityIdentifier]::new("S-1-5-18")
$administratorsSid = [System.Security.Principal.SecurityIdentifier]::new("S-1-5-32-544")
$acl = New-Object System.Security.AccessControl.FileSecurity
$acl.SetAccessRuleProtection($true, $false)

$fullControl = [System.Security.AccessControl.FileSystemRights]::FullControl
$serviceFileRights = [System.Security.AccessControl.FileSystemRights]::Read -bor [System.Security.AccessControl.FileSystemRights]::Write
$allow = [System.Security.AccessControl.AccessControlType]::Allow
$inheritance = [System.Security.AccessControl.InheritanceFlags]::None
$propagation = [System.Security.AccessControl.PropagationFlags]::None

$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($systemSid, $fullControl, $inheritance, $propagation, $allow))
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($administratorsSid, $fullControl, $inheritance, $propagation, $allow))
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($serviceSid, $serviceFileRights, $inheritance, $propagation, $allow))
Set-Acl -LiteralPath $Path -AclObject $acl

# Verify the resulting ACL without displaying the secret.
$verified = Get-Acl -LiteralPath $Path
$serviceRead = $verified.Access | Where-Object {
    $_.IdentityReference -eq $serviceSid -and
    $_.AccessControlType -eq "Allow" -and
    (($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::Write) -eq [System.Security.AccessControl.FileSystemRights]::Write) -and
    (($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::Read) -eq [System.Security.AccessControl.FileSystemRights]::Read)
}
if (-not $serviceRead) {
    throw "The 1C service account does not have the required read/write permissions."
}

Write-Host "Created protected EOR RabbitMQ settings: $Path"
Write-Host "1C service account with read/write access to the settings file: $ServiceAccount"
Write-Host "Password was not printed."
