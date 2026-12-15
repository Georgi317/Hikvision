<#
Probe-HikDevice.ps1 (v5.2) — read-only дамп эндпоинтов, ничего не меняет.
Usage:
  .\Probe-HikDevice.ps1                 # меню выбора NVR
  .\Probe-HikDevice.ps1 -Nvr NSN109-5-NVR1
  .\Probe-HikDevice.ps1 -All
#>
param(
    [string]$Nvr,
    [switch]$All,
    [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $scriptDir 'HikvisionModule.psm1') -Force

# ================= Реквизиты регистраторов =================
$NvrList = @(
    [pscustomobject]@{ Name = 'NSN109-5-NVR1'; Uri = 'http://10.2.4.130'; User = 'admin'; Pass = 'sk10registr@tor'}
    [pscustomobject]@{ Name = 'KSM-NVR1'; Uri = 'http://10.2.6.130'; User = 'admin'; Pass = 'SK10-Reg-1998'}
    [pscustomobject]@{ Name = 'SKL68-NVR1'; Uri = 'http://192.168.68.10'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'SKL68-NVR2'; Uri = 'http://192.168.68.11'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'SKL68-NVR3'; Uri = 'http://192.168.68.12'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'PHK-NVR1'; Uri = 'http://192.168.10.10'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'NSN109-2-NVR1'; Uri = 'http://192.168.2.10'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'NSN109-2-NVR2'; Uri = 'http://192.168.2.11'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    [pscustomobject]@{ Name = 'LNN-NVR1'; Uri = 'http://192.168.46.10'; User = 'zbx'; Pass = 'h3pQ973W-v'}
    # Новые регистраторы добавляйте сюда по образцу:
    # [pscustomobject]@{ Name = 'XXX-NVR1'; Uri = 'http://10.x.x.x'; User = 'admin'; Pass = '...' }
)

# ================= Выбор регистратора =================
$targets = @()
if ($All) {
    $targets = $NvrList
} elseif ($Nvr) {
    $n = $Nvr.Trim()
    $targets = @($NvrList | Where-Object { $_.Name -eq $n -or $_.Uri -match [regex]::Escape($n) })
    if ($targets.Count -eq 0) {
        throw "Не найден регистратор по запросу '$Nvr'. Доступные: $($NvrList.Name -join ', ')"
    }
} else {
    Write-Host 'Выберите регистратор:' -ForegroundColor Cyan
    for ($i = 0; $i -lt $NvrList.Count; $i++) {
        Write-Host ("  [{0}] {1,-16} {2}" -f ($i + 1), $NvrList[$i].Name, $NvrList[$i].Uri)
    }
    Write-Host ("  [A] Все ({0} шт.)" -f $NvrList.Count)
    $choice = Read-Host 'Номер (или A)'
    if ($choice -match '^[AaАа]$') {
        $targets = $NvrList
    } elseif ($choice -match '^\d+$' -and [int]$choice -ge 1 -and [int]$choice -le $NvrList.Count) {
        $targets = @($NvrList[[int]$choice - 1])
    } else {
        throw 'Некорректный выбор.'
    }
}

foreach ($target in $targets) {
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
    try {
        Write-Host "Hikvision NVR: $($target.Uri)"
        $u = [uri]$target.Uri
        $port = if ($u.Port -gt 0) { $u.Port } else { 80 }
        $session = New-HikSession -ComputerName $u.Host -Port $port -Username $target.User -Password $target.Pass
        $dev = Get-HikDeviceInfo -Session $session
        Write-Host "Модель: $($dev.model); серийник: $($dev.serialNumber)"

        if (-not $OutDir) {
            $OutDir = Join-Path $scriptDir ('probe_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
        }
        New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
        Write-Host "Выходная папка: $OutDir"

        $endpoints = @(
            @{ Path = '/ISAPI/System/deviceInfo';                    File = 'ISAPI_System_deviceInfo.xml' },
            @{ Path = '/ISAPI/System/capabilities';                  File = 'ISAPI_System_capabilities.xml' },
            @{ Path = '/ISAPI/Security/users';                       File = 'ISAPI_Security_users.xml' },
            @{ Path = '/ISAPI/Security/UserPermission?userID=admin'; File = 'ISAPI_Security_UserPermission.xml' },
            @{ Path = '/ISAPI/ContentMgmt/InputProxy/channels';      File = 'ISAPI_ContentMgmt_InputProxy_channels.xml' },
            @{ Path = '/ISAPI/System/Video/inputs/channels';         File = 'ISAPI_System_Video_inputs_channels.xml' }
        )

        $report = foreach ($e in $endpoints) {
            try {
                $r = Invoke-HikRequest -Session $session -UriPath $e.Path -Method 'GET'
                if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) {
                    Set-Content -Path (Join-Path $OutDir ($target.Name + '_' + $e.File)) -Value $r.Content -Encoding UTF8
                    Write-Host ("[OK]  {0}" -f $e.Path)
                    [pscustomobject]@{ Endpoint = $e.Path; Status = 'OK (200)' }
                } elseif ($r.StatusCode -eq 403) {
                    Write-Host ("[--]  {0} (403 — эндпоинт недоступен, не сбой)" -f $e.Path)
                    [pscustomobject]@{ Endpoint = $e.Path; Status = '403 (нет поддержки)' }
                } else {
                    Write-Host ("[ERR] {0} -> HTTP $($r.StatusCode)" -f $e.Path)
                    [pscustomobject]@{ Endpoint = $e.Path; Status = "HTTP $($r.StatusCode)" }
                }
            } catch {
                Write-Host ("[ERR] {0}`n{1}" -f $e.Path, $_.Exception.Message)
                [pscustomobject]@{ Endpoint = $e.Path; Status = $_.Exception.Message }
            }
        }
        ''
        '--- Сводка ---'
        $report | Format-Table -AutoSize
    } catch {
        Write-Host "[FAIL]   $($target.Name) ($($target.Uri)): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
Write-Host ''
Write-Host 'Обработка завершена.' -ForegroundColor Green
