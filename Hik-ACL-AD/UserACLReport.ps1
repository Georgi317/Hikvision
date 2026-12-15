<#
UserACLReport.ps1 (v5.2) — отчёт по правам всех пользователей NVR.
Usage:
  .\UserACLReport.ps1                       # меню
  .\UserACLReport.ps1 -All
  .\UserACLReport.ps1 -All -OutFile report.csv
#>
param(
    [string]$Nvr,
    [switch]$All,
    [string]$OutFile
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $scriptDir 'HikvisionModule.psm1') -Force

# ================= Реквизиты регистраторов =================
$NvrList = @(
    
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

$rows = New-Object System.Collections.Generic.List[object]
foreach ($target in $targets) {
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
    try {
        Write-Host "Hikvision NVR: $($target.Uri)"
        $u = [uri]$target.Uri
        $port = if ($u.Port -gt 0) { $u.Port } else { 80 }
        $session = New-HikSession -ComputerName $u.Host -Port $port -Username $target.User -Password $target.Pass
        foreach ($u in (Get-HikUsers -Session $session)) {
            $name = [string]$u.userName
            if ($name -eq 'admin') { continue }
            $rights = Get-HikUserChannelRights -Session $session -UserName $name
            $on = ($rights.GetEnumerator() | Where-Object Value | Sort-Object Name | ForEach-Object Key) -join ','
            $rows.Add([pscustomobject]@{
                NVR          = $target.Name
                Пользователь = $name
                Уровень      = [string]$u.userLevel
                ЕстьПрава    = ($rights.Values -contains $true)
                Каналы       = $on
            })
        }
    } catch {
        Write-Host "[FAIL]   $($target.Name) ($($target.Uri)): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
$rows | Format-Table -AutoSize
if ($OutFile) { $rows | Export-Csv -Path $OutFile -NoTypeInformation -Encoding UTF8 }
