<#
UpdateUsersACL.ps1 (v5.2)

Синхронизирует права каналов Hikvision NVR из групп AD.
Пользователь получает канал N, если состоит (прямо или вложенно, -Recursive)
в группе с описанием hik://<серийник>/channel/N или hik://<серийник>/channel/all.

Usage:
  .\UpdateUsersACL.ps1                       # меню, dry-run
  .\UpdateUsersACL.ps1 -Nvr NSN109-5-NVR1    # dry-run по одному
  .\UpdateUsersACL.ps1 -Nvr NSN109-5-NVR1 -Apply
  .\UpdateUsersACL.ps1 -All -Apply -Recursive
#>
param(
    [string]$Nvr,
    [switch]$All,
    [switch]$Apply,
    [switch]$Recursive,
    [string[]]$SkipUsers = @('admin', 'zbx'),
    [switch]$DeleteUnknownUsers,
    [switch]$CreateMissingUsers
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $scriptDir 'HikvisionModule.psm1') -Force
Import-Module ActiveDirectory -ErrorAction Stop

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

function Get-GrantedChannels([string]$UserDn, [string]$Sam, [string]$Serial, $ChannelIds, [bool]$Recurse) {
    if ($Recurse) {
        $groups = Get-ADGroup -LDAPFilter "(member:1.2.840.113556.1.4.1941:=$UserDn)" -ErrorAction SilentlyContinue
    } else {
        $groups = Get-ADPrincipalGroupMembership -Identity $Sam -ErrorAction SilentlyContinue
    }
    $granted = @{}
    foreach ($g in $groups) {
        $d = (Get-ADGroup -Identity $g.DistinguishedName -Properties Description).Description
        if ($d -match '^hik://(.+?)/channel/(\d+)$' -and $Matches[1] -eq $Serial) { $granted[[int]$Matches[2]] = $true }
        if ($d -match '^hik://(.+?)/channel/all$'   -and $Matches[1] -eq $Serial) {
            foreach ($id in $ChannelIds) { $granted[[int]$id] = $true }
        }
    }
    return $granted
}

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
        Write-Host ('=' * 70)

        $u = [uri]$target.Uri
        $port = if ($u.Port -gt 0) { $u.Port } else { 80 }
        $session = New-HikSession -ComputerName $u.Host -Port $port -Username $target.User -Password $target.Pass

        $dev = Get-HikDeviceInfo -Session $session
        $serial = [string]$dev.serialNumber
        Write-Host "Модель: $($dev.model); серийник: $serial"

        $channels = Get-HikChannels -Session $session | Where-Object { $_.Id -gt 0 }
        $channelIds = @($channels | ForEach-Object Id)
        $nvrUsers = Get-HikUsers -Session $session
        Write-Host "Каналов: $($channels.Count); пользователей на NVR: $($nvrUsers.Count)"

        foreach ($nu in $nvrUsers) {
            $name = [string]$nu.userName
            if ($SkipUsers -contains $name) { Write-Host "[SKIP] $name (служебная)"; continue }

            $adUser = Get-ADUser -Filter "SamAccountName -eq '$name'" -ErrorAction SilentlyContinue
            if (-not $adUser) {
                Write-Host "[WARN] $name — не найден в AD"
                if ($DeleteUnknownUsers) {
                    if ($Apply) { Remove-HikUser -Session $session -UserName $name; Write-Host "[DEL]  $name удалён на NVR" }
                    else        { Write-Host "[DRY]  Удалил бы '$name' на NVR" }
                }
                continue
            }

            $granted = Get-GrantedChannels -UserDn $adUser.DistinguishedName -Sam $name -Serial $serial -ChannelIds $channelIds -Recurse $Recursive.IsPresent

            $rights = @{}
            foreach ($id in $channelIds) { $rights[$id] = $granted.ContainsKey($id) }

            $current = Get-HikUserChannelRights -Session $session -UserName $name
            $toAdd    = @($rights.Keys | Where-Object {     $rights[$_] -and -not $current[$_] } | Sort-Object)
            $toRemove = @($rights.Keys | Where-Object { -not $rights[$_] -and     $current[$_] } | Sort-Object)

            if (-not $toAdd -and -not $toRemove) {
                Write-Host "[OK ]  $name — без изменений"
                continue
            }

            if ($toAdd)    { Write-Host ("[PLAN] {0}: дать каналы   [{1}]" -f $name, ($toAdd -join ',')) }
            if ($toRemove) { Write-Host ("[PLAN] {0}: снять каналы [{1}]" -f $name, ($toRemove -join ',')) }

            if ($Apply) {
                Set-HikUserChannelRights -Session $session -UserName $name -ChannelRights $rights | Out-Null
                Write-Host "[SET]  $name — применено" -ForegroundColor Green
            }
        }

        if ($CreateMissingUsers) {
            $adUsers = Get-ADUser -Filter 'Enabled -eq $true' -Properties MemberOf
            foreach ($au in $adUsers) {
                if ($SkipUsers -contains $au.SamAccountName) { continue }
                if ($nvrUsers.userName -contains $au.SamAccountName) { continue }
                $granted = Get-GrantedChannels -UserDn $au.DistinguishedName -Sam $au.SamAccountName -Serial $serial -ChannelIds $channelIds -Recurse $true
                if ($granted.Count -gt 0) {
                    $pwdNew = New-HikPassword
                    if ($Apply) {
                        New-HikUser -Session $session -UserName $au.SamAccountName -Password $pwdNew | Out-Null
                        Write-Host "[NEW]  $($au.SamAccountName) создан на NVR. Пароль: $pwdNew" -ForegroundColor Yellow
                    } else {
                        Write-Host "[DRY]  Создал бы '$($au.SamAccountName)' на NVR ($($granted.Count) каналов)"
                    }
                }
            }
        }
    } catch {
        Write-Host "[FAIL]   $($target.Name) ($($target.Uri)): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
Write-Host ''
Write-Host 'Обработка завершена.' -ForegroundColor Green
