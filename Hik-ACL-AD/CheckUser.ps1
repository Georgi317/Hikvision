<#
CheckUser.ps1 (v5.2) — сводка по пользователю: группы AD + права на NVR.
Usage:
  .\CheckUser.ps1 -UserName ivanov
  .\CheckUser.ps1 -UserName ivanov -Nvr NSN109-5-NVR1
  .\CheckUser.ps1 -UserName ivanov -All
#>
param(
    [Parameter(Mandatory)][string]$UserName,
    [string]$Nvr,
    [switch]$All
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $scriptDir 'HikvisionModule.psm1') -Force
Import-Module ActiveDirectory -ErrorAction SilentlyContinue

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

Write-Host "== AD: $UserName =="
$adUser = Get-ADUser -Filter "SamAccountName -eq '$UserName'" -ErrorAction SilentlyContinue
if (-not $adUser) {
    Write-Host 'В AD не найден.'
} else {
    foreach ($g in (Get-ADPrincipalGroupMembership -Identity $adUser.SamAccountName)) {
        $d = (Get-ADGroup -Identity $g.DistinguishedName -Properties Description).Description
        '{0,-28} {1}' -f $g.Name, $d
    }
}

foreach ($target in $targets) {
    Write-Host ''
    Write-Host "== NVR: $($target.Name) ($($target.Uri)) =="
    try {
        $u = [uri]$target.Uri
        $port = if ($u.Port -gt 0) { $u.Port } else { 80 }
        $session = New-HikSession -ComputerName $u.Host -Port $port -Username $target.User -Password $target.Pass
        $nvrUsers = Get-HikUsers -Session $session
        $u = $nvrUsers | Where-Object { $_.userName -eq $UserName }
        if (-not $u) { Write-Host 'На этом NVR пользователя нет.'; continue }
        $rights = Get-HikUserChannelRights -Session $session -UserName $UserName
        $on = ($rights.GetEnumerator() | Where-Object Value | Sort-Object Name | ForEach-Object Key)
        if ($on) { Write-Host ("Каналы с доступом ({0}): {1}" -f $on.Count, ($on -join ',')) }
        else     { Write-Host 'Доступных каналов нет.' }
    } catch {
        Write-Host "[FAIL] $($target.Name): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
