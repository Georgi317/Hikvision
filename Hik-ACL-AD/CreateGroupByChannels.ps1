<#
CreateGroupByChannels.ps1 (v5.2)

Создаёт OU-структуру в AD по каналам Hikvision NVR.
Базовый путь: OU=Hikvision,OU=NVR,OU=Группы,<домен>
Имя OU берётся из Name в $NvrList. Канал 0 (zero channel) пропускается.

Usage:
  .\CreateGroupByChannels.ps1                          # меню, dry-run
  .\CreateGroupByChannels.ps1 -Nvr NSN109-5-NVR1       # dry-run по одному
  .\CreateGroupByChannels.ps1 -Nvr NSN109-5-NVR1 -Apply
  .\CreateGroupByChannels.ps1 -All -Apply
#>
param(
    [string]$Nvr,
    [switch]$All,
    [switch]$Apply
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

function Get-AdSafeName([string]$s) {
    $s = ($s -replace '[\\/:;|=\+\*?<>"{}\[\],]', '-').Trim()
    if ($s.Length -gt 60) { $s = $s.Substring(0, 60) }
    return $s
}
function Test-AdObjectExists([string]$Identity) {
    try { Get-ADObject -Identity $Identity | Out-Null; return $true } catch { return $false }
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

$domainDN = (Get-ADDomain).DistinguishedName
$ouBase   = "OU=Hikvision,OU=NVR,OU=Группы,$domainDN"
if (-not (Test-AdObjectExists $ouBase)) {
    throw "Не найдена базовая OU: $ouBase — создайте её в ADUC или поправьте путь в скрипте."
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
        $deviceName = $target.Name
        $ouAliasName = Get-AdSafeName $deviceName
        if (-not $ouAliasName) { throw 'Имя OU пустое: заполните Name в $NvrList.' }
        Write-Host "Модель: $($dev.model); серийник: $serial"
        Write-Host "Имя OU: $ouAliasName" -ForegroundColor Cyan

        $channels = Get-HikChannels -Session $session | Where-Object { $_.Id -gt 0 }
        if (-not $channels) { throw 'Каналы не получены.' }
        Write-Host "Каналов получено: $($channels.Count)"

        $ouAlias = "OU=$ouAliasName,$ouBase"
        $ouCh    = "OU=Channels,$ouAlias"
        $ouRi    = "OU=Rights,$ouAlias"
        $ouSy    = "OU=Sys,$ouAlias"

        $plan = New-Object System.Collections.Generic.List[object]
        $plan.Add([pscustomobject]@{ Kind='OU'; Name=$ouAliasName; Path=$ouBase;  Dn=$ouAlias; Desc="Hikvision NVR $($target.Uri)" })
        $plan.Add([pscustomobject]@{ Kind='OU'; Name='Channels';  Path=$ouAlias;  Dn=$ouCh;    Desc='' })
        $plan.Add([pscustomobject]@{ Kind='OU'; Name='Rights';    Path=$ouAlias;  Dn=$ouRi;    Desc='' })
        $plan.Add([pscustomobject]@{ Kind='OU'; Name='Sys';       Path=$ouAlias;  Dn=$ouSy;    Desc='' })

        foreach ($c in ($channels | Sort-Object Id)) {
            $gName = "HIK-$ouAliasName-$('{0:d2}' -f $c.Id)-$(Get-AdSafeName $c.Name)"
            $plan.Add([pscustomobject]@{
                Kind = 'Group'
                Name = $gName
                Path = $ouCh
                Dn   = "CN=$gName,$ouCh"
                Desc = "hik://$serial/channel/$($c.Id)"
            })
        }

        $plan.Add([pscustomobject]@{ Kind='Group'; Name="HIK-$ouAliasName-ALL";       Path=$ouRi; Dn="CN=HIK-$ouAliasName-ALL,$ouRi";       Desc="hik://$serial/channel/all" })
        $plan.Add([pscustomobject]@{ Kind='Group'; Name="HIK-$ouAliasName-FullAdmin"; Path=$ouSy; Dn="CN=HIK-$ouAliasName-FullAdmin,$ouSy"; Desc="hik://$serial/sys;right=full" })

        Write-Host ''
        Write-Host 'План (dry-run: только показывает. -Apply — создаёт):' -ForegroundColor Yellow
        foreach ($p in $plan) {
            $mark = if (Test-AdObjectExists $p.Dn) { '[OK]   ' } else { '[DRY]  ' }
            if ($p.Kind -eq 'OU') {
                Write-Host "$mark OU  $($p.Dn)  $($p.Desc)"
            } else {
                Write-Host "$mark GRP $($p.Dn)  ->  $($p.Desc)"
            }
        }
        Write-Host ''

        if (-not $Apply) {
            Write-Host 'Dry-run: ничего не создано. Запустите ещё раз с -Apply.' -ForegroundColor Yellow
            continue
        }

        foreach ($p in $plan) {
            if (Test-AdObjectExists $p.Dn) { Write-Host "[OK]     $($p.Dn)"; continue }
            try {
                if ($p.Kind -eq 'OU') {
                    New-ADObject -Name $p.Name -Type organizationalUnit -Path $p.Path -Description $p.Desc -ProtectedFromAccidentalDeletion:$false | Out-Null
                } else {
                    New-ADGroup -Name $p.Name -GroupScope Global -GroupCategory Security -Path $p.Path -Description $p.Desc | Out-Null
                }
                Write-Host "[CREATE] $($p.Dn)" -ForegroundColor Green
            } catch {
                Write-Host "[ERROR]  $($p.Dn): $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        Write-Host ''
        Write-Host "Готово: $ouAliasName." -ForegroundColor Green
    } catch {
        Write-Host "[FAIL]   $($target.Name) ($($target.Uri)): $($_.Exception.Message)" -ForegroundColor Red
        continue
    }
}
Write-Host ''
Write-Host 'Обработка завершена.' -ForegroundColor Green
