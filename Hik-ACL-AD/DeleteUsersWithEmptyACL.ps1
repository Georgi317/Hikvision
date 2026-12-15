<#
DeleteUsersWithEmptyACL.ps1 (v5.2) — удаляет пользователей NVR без ни одного разрешённого канала.
Usage:
  .\DeleteUsersWithEmptyACL.ps1                 # меню, dry-run по умолчанию
  .\DeleteUsersWithEmptyACL.ps1 -All
  .\DeleteUsersWithEmptyACL.ps1 -All -Apply     # реально удаляет
#>
param(
    [string]$Nvr,
    [switch]$All,
    [string[]]$SkipUsers = @('admin', 'zbx'),
    [switch]$Apply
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
            if ($SkipUsers -contains $name) { continue }
            $rights = Get-HikUserChannelRights -Session $session -UserName $name
            if (-not ($rights.Values -contains $true)) {
                if ($Apply) { Remove-HikUser -Session $session -UserName $name; Write-Host "[DEL] $name удалён" }
                else        { Write-Host "[DRY] Удалил бы '$name'" }
            }
        }
    } catch {
        Write-Host "[FAIL]   $($target.Name) ($($target.Uri)): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
Write-Host ''
Write-Host 'Обработка завершена.' -ForegroundColor Green
