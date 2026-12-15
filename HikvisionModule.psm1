#Requires -Version 5.1
# HikvisionModule.psm1 — v4: сессионная схема, Digest+Basic, серийник через regex

function Get-HikMd5Hex {
    param([string]$Text)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        ([BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))) -replace '-', '').ToLower()
    } finally { $md5.Dispose() }
}

function New-HikDigestHeader {
    param($Session, [string]$Uri, [string]$Method)
    $ha1 = Get-HikMd5Hex "$($Session.Username):$($Session.Realm):$($Session.Password)"
    $ha2 = Get-HikMd5Hex "$($Method):$Uri"
    if ($Session.Qop -match 'auth') {
        $Session.NC = $Session.NC + 1
        $nc = '{0:x8}' -f $Session.NC
        $resp = Get-HikMd5Hex "$ha1`:$($Session.Nonce):$nc`:$($Session.Cnonce):auth:$ha2"
        "Digest username=`"$($Session.Username)`", realm=`"$($Session.Realm)`", nonce=`"$($Session.Nonce)`", uri=`"$Uri`", qop=auth, nc=$nc, cnonce=`"$($Session.Cnonce)`", response=`"$resp`", opaque=`"$($Session.Opaque)`""
    } else {
        $resp = Get-HikMd5Hex "$ha1`:$($Session.Nonce):$ha2"
        "Digest username=`"$($Session.Username)`", realm=`"$($Session.Realm)`", nonce=`"$($Session.Nonce)`", uri=`"$Uri`", response=`"$resp`", opaque=`"$($Session.Opaque)`""
    }
}

function New-HikSession {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ComputerName,
        [string]$Username = 'admin',
        [Parameter(Mandatory)][string]$Password,
        [int]$Port = 80
    )
    $session = [pscustomobject]@{
        ComputerName = $ComputerName
        Port         = $Port
        Username     = $Username
        Password     = $Password
        AuthType     = 'Digest'
        Realm        = ''
        Nonce        = ''
        Opaque       = ''
        Qop          = 'auth'
        NC           = 0
        Cnonce       = '{0:x8}' -f (Get-Random -Maximum 0x7FFFFFFF)
    }
    $r = Invoke-HikRequest -Session $session -UriPath '/ISAPI/System/deviceInfo' -Method 'GET'
    if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) { return $session }
    throw "Не удалось установить сессию с $ComputerName (статус $($r.StatusCode))."
}

function Invoke-HikRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$UriPath,
        [ValidateSet('GET','PUT','POST','DELETE')][string]$Method = 'GET',
        [string]$Body,
        [string]$ContentType = 'application/xml'
    )
    $full = "http://$($Session.ComputerName):$($Session.Port)$UriPath"

    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $req = [System.Net.HttpWebRequest]::Create($full)
        $req.Method = $Method
        $req.Timeout = 10000
        $req.ReadWriteTimeout = 10000
        $req.Accept = 'application/xml'
        if ($Session.AuthType -eq 'Digest' -and $Session.Nonce) {
            $req.Headers['Authorization'] = New-HikDigestHeader -Session $Session -Uri $UriPath -Method $Method
        } elseif ($Session.AuthType -eq 'Basic') {
            $token = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$($Session.Username):$($Session.Password)"))
            $req.Headers['Authorization'] = "Basic $token"
        }
        if ($Body) {
            $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
            $req.ContentType = "$ContentType; charset=`"UTF-8`""
            $req.ContentLength = $bytes.Length
            $rs = $req.GetRequestStream(); $rs.Write($bytes, 0, $bytes.Length); $rs.Close()
        }

        $resp = $null
        try { $resp = $req.GetResponse() }
        catch [System.Net.WebException] {
            $resp = $_.Exception.Response
            if (-not $resp) { throw "Сетевой сбой при обращении к $full : $($_.Exception.Message)" }
        }

        $status = [int]$resp.StatusCode
        if ($status -eq 401) {
            $wa = $resp.Headers['WWW-Authenticate']
            $resp.Close()
            if (-not $wa) { throw "401 без WWW-Authenticate (вероятна блокировка по IP)." }
            if ($attempt -eq 3) { throw "Аутентификация не принята после 3 попыток.`nHTTP-статус: 401`nWWW-Authenticate: $wa" }
            if ($wa -match 'nonce\s*=') {
                $Session.AuthType = 'Digest'
                $Session.Realm  = [regex]::Match($wa, 'realm\s*=\s*"?([^",\s]+)').Groups[1].Value
                $Session.Nonce  = [regex]::Match($wa, 'nonce\s*=\s*"?([^",\s]+)').Groups[1].Value
                $m = [regex]::Match($wa, 'opaque\s*=\s*"?([^",\s]+)'); if ($m.Success) { $Session.Opaque = $m.Groups[1].Value }
                $m = [regex]::Match($wa, 'qop\s*=\s*"?([^",\s]+)');    if ($m.Success) { $Session.Qop = $m.Groups[1].Value }
            } else {
                $Session.AuthType = 'Basic'
            }
            continue
        }

        $content = (New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd()
        $resp.Close()
        return [pscustomobject]@{ StatusCode = $status; Content = $content }
    }
}

function Get-HikDeviceInfo {
    param($Session)
    $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/System/deviceInfo'
    $c = $r.Content
    [pscustomobject]@{
        deviceName   = ([regex]::Match($c, '<deviceName>\s*(.*?)\s*</deviceName>')).Groups[1].Value
        model        = ([regex]::Match($c, '<model>\s*(.*?)\s*</model>')).Groups[1].Value
        serialNumber = ([regex]::Match($c, '<serialNumber>\s*(.*?)\s*</serialNumber>')).Groups[1].Value
        Raw          = $c
    }
}

function Get-HikUsers {
    param($Session)
    $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/Security/users'
    $x = [xml]($r.Content.TrimStart([char]0xFEFF))
    @($x.UserList.User)
}

function New-HikPassword {
    param([int]$Length = 16)
    $lower = 'abcdefghjkmnpqrstuvwxyz'; $upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $digits = '23456789'; $special = '!#$%&*+-.=?@_'
    $pool = [char[]]($lower + $upper + $digits + $special)
    $chars = @(
        $lower[(Get-Random -Maximum $lower.Length)],
        $upper[(Get-Random -Maximum $upper.Length)],
        $digits[(Get-Random -Maximum $digits.Length)],
        $special[(Get-Random -Maximum $special.Length)]
    )
    while ($chars.Count -lt $Length) { $chars += $pool[(Get-Random -Maximum $pool.Length)] }
    ($chars | Get-Random -Count $chars.Count) -join ''
}

function New-HikUser {
    param($Session, [Parameter(Mandatory)][string]$UserName, [string]$Password, [string]$UserLevel = 'Viewer')
    if (-not $Password) { $Password = New-HikPassword }
    $xml = @"
<User version="1.0" xmlns="http://www.hikvision.com/ver20/XMLSchema">
  <userName>$UserName</userName>
  <password>$Password</password>
  <userLevel>$UserLevel</userLevel>
</User>
"@
    $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/Security/users' -Method 'POST' -Body $xml
    if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) {
        return [pscustomobject]@{ UserName = $UserName; Password = $Password; StatusCode = $r.StatusCode; Response = $r.Content }
    }
    throw "Создание пользователя '$UserName' отклонено: $($r.StatusCode) $($r.Content)"
}

function Remove-HikUser {
    param($Session, [Parameter(Mandatory)][string]$UserName)
    $r = Invoke-HikRequest -Session $Session -UriPath "/ISAPI/Security/users/$UserName" -Method 'DELETE'
    if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) { return $true }
    $u = Get-HikUsers -Session $Session | Where-Object { $_.userName -eq $UserName }
    if ($u) {
        $r2 = Invoke-HikRequest -Session $Session -UriPath "/ISAPI/Security/users/$($u.id)" -Method 'DELETE'
        if ($r2.StatusCode -ge 200 -and $r2.StatusCode -lt 300) { return $true }
        throw "Удаление '$UserName' не принято: $($r2.StatusCode) $($r2.Content)"
    }
    throw "Удаление '$UserName' не принято: $($r.StatusCode)"
}

function Get-HikChannels {
    param($Session)
    $byId = @{}
    try {
        $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/ContentMgmt/InputProxy/channels'
        $x = [xml]($r.Content.TrimStart([char]0xFEFF))
        foreach ($c in @($x.InputProxyChannelList.InputProxyChannel)) {
            $src = [string]$c.sourceInputPortDescriptor.ipAddress
            $num = [int]$c.id
            if ($num -le 0) { continue }
            $byId[$num] = [pscustomobject]@{ Id = $num; Name = [string]$c.name; Source = "IP $src" }
        }
    } catch { }
    try {
        $r2 = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/System/Video/inputs/channels'
        $x2 = [xml]($r2.Content.TrimStart([char]0xFEFF))
        foreach ($c in @($x2.VideoInputChannelList.VideoInputChannel)) {
            $num = [int]$c.id
            if ($num -le 0) { continue }
            if (-not $byId.ContainsKey($num)) {
                $byId[$num] = [pscustomobject]@{ Id = $num; Name = [string]$c.name; Source = 'analog' }
            }
        }
    } catch { }
    return $byId.Values | Sort-Object Id
}

function Get-HikUserChannelRights {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$UserName)
    $u = Get-HikUsers -Session $Session | Where-Object { $_.userName -eq $UserName }
    if (-not $u) { throw "Пользователь '$UserName' не найден на регистраторе." }
    $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/Security/UserPermission'
    $list = [xml]($r.Content.TrimStart([char]0xFEFF))
    $perm = $list.UserPermissionList.UserPermission | Where-Object { [int]$_.userID -eq [int]$u.id } | Select-Object -First 1
    if (-not $perm) { throw "Не найден блок UserPermission для '$UserName'." }
    $local = $perm.ChildNodes | Where-Object Name -eq 'localPermission'
    $vc = $local.ChildNodes | Where-Object Name -eq 'videoChannelPermissionList'
    $result = @{}
    foreach ($entry in @($vc.ChildNodes | Where-Object Name -eq 'videoChannelPermission')) {
        $ch = 0; [void][int]::TryParse([string]$entry.id, [ref]$ch)
        $pb = $entry.ChildNodes | Where-Object Name -eq 'playBack'
        $pv = $entry.ChildNodes | Where-Object Name -eq 'preview'
        $val = $false
        if ($pb) { $val = ($pb.InnerText -eq 'true') }
        if ($pv) { $val = $val -or ($pv.InnerText -eq 'true') }
        $result[$ch] = $val
    }
    return $result
}

function Set-HikUserChannelRights {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Session,
        [Parameter(Mandatory)][string]$UserName,
        [Parameter(Mandatory)][hashtable]$ChannelRights
    )
    $u = Get-HikUsers -Session $Session | Where-Object { $_.userName -eq $UserName }
    if (-not $u) { throw "Пользователь '$UserName' не найден на регистраторе." }
    $r = Invoke-HikRequest -Session $Session -UriPath '/ISAPI/Security/UserPermission'
    $list = [xml]($r.Content.TrimStart([char]0xFEFF))
    $perm = $list.UserPermissionList.UserPermission | Where-Object { [int]$_.userID -eq [int]$u.id } | Select-Object -First 1
    if (-not $perm) { throw "Не найден блок UserPermission для '$UserName'." }

    $changed = $false
    foreach ($scopeName in @('localPermission', 'remotePermission')) {
        $scopeNode = $perm.ChildNodes | Where-Object Name -eq $scopeName
        if (-not $scopeNode) { continue }
        $vcList = $scopeNode.ChildNodes | Where-Object Name -eq 'videoChannelPermissionList'
        if (-not $vcList) { continue }
        foreach ($entry in @($vcList.ChildNodes | Where-Object Name -eq 'videoChannelPermission')) {
            $ch = 0; [void][int]::TryParse([string]$entry.id, [ref]$ch)
            if (-not $ChannelRights.ContainsKey($ch)) { continue }
            $val = [string][bool]$ChannelRights[$ch]
            $pb = $entry.ChildNodes | Where-Object Name -eq 'playBack'
            if ($pb -and $pb.InnerText -ne $val) { $pb.InnerText = $val; $changed = $true }
            $pv = $entry.ChildNodes | Where-Object Name -eq 'preview'
            if ($pv -and $pv.InnerText -ne $val) { $pv.InnerText = $val; $changed = $true }
        }
    }
    if (-not $changed) { return $false }
    $r2 = Invoke-HikRequest -Session $Session -UriPath "/ISAPI/Security/UserPermission?userID=$($u.id)" -Method 'PUT' -Body $perm.OuterXml
    if ($r2.StatusCode -ge 200 -and $r2.StatusCode -lt 300) { return $true }
    throw "PUT прав для '$UserName' не принят: $($r2.StatusCode) $($r2.Content)"
}

Export-ModuleMember -Function `
    Get-HikMd5Hex, New-HikDigestHeader, Invoke-HikRequest, New-HikSession, Get-HikDeviceInfo, `
    Get-HikUsers, New-HikPassword, New-HikUser, Remove-HikUser, `
    Get-HikChannels, Get-HikUserChannelRights, Set-HikUserChannelRights
