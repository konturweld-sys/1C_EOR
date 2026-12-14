[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ServiceAccount,

    [string]$Path = "C:\1C\EOR\RabbitMQ.json"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "RabbitMQ settings file does not exist: $Path"
}

$serviceSid = ([System.Security.Principal.NTAccount]$ServiceAccount).Translate([System.Security.Principal.SecurityIdentifier])
$systemSid = [System.Security.Principal.SecurityIdentifier]::new("S-1-5-18")
$administratorsSid = [System.Security.Principal.SecurityIdentifier]::new("S-1-5-32-544")

$acl = New-Object System.Security.AccessControl.FileSecurity
$acl.SetAccessRuleProtection($true, $false)

$fullControl = [System.Security.AccessControl.FileSystemRights]::FullControl
$serviceRights = [System.Security.AccessControl.FileSystemRights]::Read -bor [System.Security.AccessControl.FileSystemRights]::Write
$allow = [System.Security.AccessControl.AccessControlType]::Allow
$inheritance = [System.Security.AccessControl.InheritanceFlags]::None
$propagation = [System.Security.AccessControl.PropagationFlags]::None

$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($systemSid, $fullControl, $inheritance, $propagation, $allow))
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($administratorsSid, $fullControl, $inheritance, $propagation, $allow))
$acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($serviceSid, $serviceRights, $inheritance, $propagation, $allow))

Set-Acl -LiteralPath $Path -AclObject $acl

$verified = Get-Acl -LiteralPath $Path
$serviceRule = $verified.Access | Where-Object {
    $_.IdentityReference -eq $serviceSid -and
    $_.AccessControlType -eq "Allow" -and
    (($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::Write) -eq [System.Security.AccessControl.FileSystemRights]::Write) -and
    (($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::Read) -eq [System.Security.AccessControl.FileSystemRights]::Read)
}
if (-not $serviceRule) {
    throw "The 1C service account does not have the required read/write permissions."
}

Write-Host "Updated RabbitMQ settings file permissions: $Path"
Write-Host "1C service account can read and modify this file: $ServiceAccount"
Write-Host "The file content and password were not read or changed."
