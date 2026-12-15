#Запуск таймера
$watch = [System.Diagnostics.Stopwatch]::StartNew()
$watch.Start()

#Авторизация
#Автоматическое подставление логина и пароля
$user_ = "admin"
$pass_ = "пароль от камеры"
$secpasswd_ = ConvertTo-SecureString $pass_ -AsPlainText -Force
$cred_ = New-Object System.Management.Automation.PSCredential($user_, $secpasswd_)

# Получаем текущую дату
$currentDate = Get-Date -Format "dd-MM-yyyy"


#Хутор  /24
$IPL = '10.0.20.'
$Mask = '255.255.255.0'
$Gateway = '10.0.20.1'
$DNS = '10.0.20.1' 


$logFile = "С:\путь к вашему лог файлу\logfile_Cam_Hik$(Get-Date -Format 'dd-MM-yyyy').txt"

for ($i = 9; $i -le 50; $i++) {
  # Переменная для подставления IP адреса
  $IP = $IPL + $i

  try {
    # Отправляем запрос и берем параметры StatusCode
    $Response = Invoke-WebRequest -Uri "http://$IP/ISAPI/System/deviceInfo" -Credential $cred_
    $StatusCode = $Response.StatusCode
    Add-Content -Path $logFile -Value "[$(Get-Date)] Запрос к $IP успешен. StatusCode: $StatusCode."
  }
  catch {
    $StatusCode = $_.Exception.Response.StatusCode.value__
    Add-Content -Path $logFile -Value "[$(Get-Date)] Ошибка при запросе к $IP : StatusCode: $StatusCode."
  }

  # Если StatusCode равен 200, то выполняем все команды указанные ниже
  if (200 -eq $StatusCode) {
    # Вывод IP адреса
    Write-host $IP
    Add-Content -Path $logFile -Value "[$(Get-Date)] Обрабатываем IP адрес: $IP."

    # Указание IP адреса, маски, шлюза и DNS
    Write-host "Сеть"
    $xmlIPAddresses = @"
        <IPAddress>
            <ipVersion>dual</ipVersion>
            <addressingType>static</addressingType>
            <ipAddress>$IP</ipAddress>
            <subnetMask>$Mask</subnetMask>
            <ipv6Address>::</ipv6Address>
            <bitMask>0</bitMask>
            <DefaultGateway>
                <ipAddress>$Gateway</ipAddress>
                <ipv6Address>::</ipv6Address>
            </DefaultGateway>
            <PrimaryDNS>
                <ipAddress>$DNS</ipAddress>
            </PrimaryDNS>
            <SecondaryDNS>
                <ipAddress>10.0.17.7</ipAddress>
            </SecondaryDNS>
            <Ipv6Mode>
                <ipV6AddressingType>ra</ipV6AddressingType>
                <ipv6AddressList>
                    <v6Address>
                        <id>1</id>
                        <type>manual</type>
                        <address>::</address>
                        <bitMask>0</bitMask>
                    </v6Address>
                </ipv6AddressList>
            </Ipv6Mode>
        </IPAddress>
"@
    try {
      # Отправляем запрос и берем параметры StatusCode
      $Response = Invoke-WebRequest -Uri "http://$IP/ISAPI/System/Network/interfaces/1/ipAddress" -Credential $cred_ -Method PUT -ContentType "application/xml" -Body $xmlIPAddresses
      $StatusDescription = $Response.StatusDescription
      Add-Content -Path $logFile -Value "[$(Get-Date)] IP адрес, маска, шлюз и DNS успешно установлены для $IP. Status: $StatusDescription."
    }
    catch {
      $StatusDescription = $_.Exception.Response.StatusDescription.value__
      Add-Content -Path $logFile -Value "[$(Get-Date)] Ошибка при установке IP адреса для $IP : $StatusDescription."
    }

    # Включение NTP и указание временной зоны
    Write-host "Временная зона"
    $xmlTime = @"
        <Time>
            <timeMode>NTP</timeMode>
            <localTime>2024-04-08T11:24:21+03:00</localTime>
            <timeZone>CST-3:00:00</timeZone>
        </Time>
"@
    try {
      # Отправляем запрос и берем параметры StatusCode
      $Response = Invoke-WebRequest -Uri "http://$IP/ISAPI/System/time" -Credential $cred_ -Method PUT -ContentType "application/xml" -Body $xmlTime
      $StatusDescription = $Response.StatusDescription
      Add-Content -Path $logFile -Value "[$(Get-Date)] Временная зона успешно установлена для $IP. Status: $StatusDescription."
    }
    catch {
      $StatusDescription = $_.Exception.Response.StatusDescription.value__
      Add-Content -Path $logFile -Value "[$(Get-Date)] Ошибка при установке временной зоны для $IP : $StatusDescription."
    }
    # Указание NTP адреса
    Write-host "NTP"
    $xmlNTP = @"
<NTPServerList>
  <NTPServer>
    <id>1</id>
    <addressingFormatType>ipaddress</addressingFormatType>
    <ipAddress>10.0.17.5</ipAddress>
    <portNo>123</portNo>
    <synchronizeInterval>60</synchronizeInterval>
  </NTPServer>
</NTPServerList>
"@

    try {
      # Отправляем запрос и берем параметры StatusCode и StatusDescription
      $Response = Invoke-WebRequest -Uri "http://$IP/ISAPI/System/time/ntpServers" -Credential $cred_ -Method PUT -ContentType "application/xml" -Body $xmlNTP
      $StatusDescription = $Response.StatusDescription
      Add-Content -Path $logFile -Value "[$(Get-Date)] Установлен NTP сервер: 10.0.17.5. Status: $StatusDescription."
    }
    catch {
      $StatusDescription = $_.Exception.Response.StatusDescription.value__
      Add-Content -Path $logFile -Value "[$(Get-Date)] Ошибка при установке NTP сервера: $StatusDescription."
    }
    # Указание формата времени и даты
    Write-host "Формат даты"
    $xmloverlays = @"
<VideoOverlay>
  <normalizedScreenSize>
    <normalizedScreenWidth>704</normalizedScreenWidth>
    <normalizedScreenHeight>576</normalizedScreenHeight>
  </normalizedScreenSize>
  <attribute>
    <transparent>false</transparent>
    <flashing>false</flashing>
  </attribute>
  <fontSize>32*32</fontSize>
  <TextOverlayList size="1"> </TextOverlayList>
  <DateTimeOverlay>
    <enabled>true</enabled>
    <positionX>400</positionX>
    <positionY>576</positionY>
    <dateStyle>DD-MM-YYYY</dateStyle>
    <timeStyle>24hour</timeStyle>
    <displayWeek>false</displayWeek>
  </DateTimeOverlay>
  <channelNameOverlay>
    <enabled>false</enabled>
    <positionX>512</positionX>
    <positionY>64</positionY>
  </channelNameOverlay>
  <frontColorMode>auto</frontColorMode>
  <frontColor>000000</frontColor>
</VideoOverlay>
"@

    try {
      # Отправляем запрос и берем параметры StatusCode и StatusDescription
      $Response = Invoke-WebRequest -Uri "http://$IP/ISAPI/System/Video/inputs/channels/1/overlays" -Credential $cred_ -Method PUT -ContentType "application/xml" -Body $xmloverlays
      $StatusDescription = $Response.StatusDescription
      Add-Content -Path $logFile -Value "[$(Get-Date)] Установлен формат времени и даты. Status: $StatusDescription."
    }
    catch {
      $StatusDescription = $_.Exception.Response.StatusDescription.value__
      Add-Content -Path $logFile -Value "[$(Get-Date)] Ошибка при установке формата времени и даты: $StatusDescription."
    }
  }
  else {
    Add-Content -Path $logFile -Value "[$(Get-Date)] Пропускаем IP адрес $IP, так как StatusCode не равен 200."
  }
}


#Остановка таймера и вывод времени выполнения скрипта
$watch.Stop() 
Write-Host "Время выполнения скрипта $($watch.Elapsed)" 
