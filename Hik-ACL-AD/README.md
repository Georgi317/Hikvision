# Hikvision-AD-NVR

Синхронизация прав доступа на каналы Hikvision NVR с Active Directory.
Схема и стиль — по образцу [trassir-ad-sync]: каждый канал регистратора
отражается группой безопасности в AD, членство пользователя в группах
определяет его права на каналах.

## Как это работает

1. `CreateGroupByChannels.ps1` читает каналы с каждого NVR и создаёт в AD
   OU-структуру и группы безопасности с описанием вида
   `hik://<серийник>/channel/<N>`.
2. Администратор добавляет пользователей в нужные группы камер
   (вручную или через свою логику назначения ролей).
3. `UpdateUsersACL.ps1` по расписанию синхронизирует права на NVR из AD:
   канал открыт, если пользователь (прямо или через вложенные группы)
   состоит в группе с описанием этого канала.

## Структура AD

```
OU=Hikvision,OU=NVR,OU=Группы,DC=thd,DC=local
└── OU=<Имя регистратора>          <- Name из $NvrList
    ├── OU=Channels                <- по группе на каждый канал
    |   └── HIK-<имя>-NN-<имя камеры>   desc: hik://<серийник>/channel/NN
    ├── OU=Rights
    |   └── HIK-<имя>-ALL              desc: hik://<серийник>/channel/all
    └── OU=Sys
        └── HIK-<имя>-FullAdmin        desc: hik://<серийник>/sys;right=full
```

Сопоставление группы с регистратором идёт по **серийному номеру** устройства
(не по имени — имена могут переименовывать, серийник неизменен).

## Файлы

| Файл | Назначение |
|---|---|
| `HikvisionModule.psm1` | Модуль: Digest/Basic-аутентификация, сессии, ISAPI-запросы, чтение и запись прав по каналам |
| `CreateGroupByChannels.ps1` | Создание OU-структуры и групп AD по каналам NVR |
| `UpdateUsersACL.ps1` | Синхронизация прав каналов NVR из групп AD |
| `CheckUser.ps1` | Сводка по пользователю: группы AD + права на каналах NVR |
| `DeleteUsersWithEmptyACL.ps1` | Удаление учёток NVR без прав ни на один канал |
| `UserACLReport.ps1` | Отчёт по всем пользователям NVR |
| `Probe-HikDevice.ps1` | Read-only дамп ISAPI-эндпоинтов (диагностика прошивки) |

## Регистраторы

Список реквизитов задаётся в секции `$NvrList` каждого скрипта
(у всех файлов список одинаковый):

```powershell
$NvrList = @(
    [pscustomobject]@{ Name = 'NSN109-5-NVR1'; Uri = 'http://10.2.4.130'; User = 'admin'; Pass = '...' }
    # ... по образцу
)
```

Имя OU берётся из поля `Name`, серийник — с устройства.

## Использование

```powershell
# Планирование (dry-run, ничего не создаёт)
.\CreateGroupByChannels.ps1                # меню выбора
.\CreateGroupByChannels.ps1 -Nvr NSN109-5-NVR1
.\CreateGroupByChannels.ps1 -All

# Создание
.\CreateGroupByChannels.ps1 -All -Apply

# Синхронизация прав
.\UpdateUsersACL.ps1                       # dry-run
.\UpdateUsersACL.ps1 -All -Apply -Recursive
#  -Recursive          учитывать вложенные группы
#  -CreateMissingUsers создавать отсутствующие на NVR учётки из AD
#  -DeleteUnknownUsers удалять учётки NVR без учётки в AD

# Проверка и отчёты
.\CheckUser.ps1 -UserName ivanov -All
.\UserACLReport.ps1 -All
.\DeleteUsersWithEmptyACL.ps1 -All -DryRun   # или -Apply
```

`SkipUsers` по умолчанию: `admin`, `zbx` — служебные учётки не трогаются.

## Требования

- Windows PowerShell 5.1
- Модуль ActiveDirectory (RSAT)
- На NVR включён ISAPI; учётка в `$NvrList` — с правами на чтение deviceInfo,
  каналов, пользователей и **запись UserPermission** (учётка уровня Viewer
  не сможет применять права — нужна admin/оператор).

## Безопасность

- Пароли в `$NvrList` хранятся открытым текстом — ограничьте NTFS-доступ
  к файлам и не выкладывайте заполненный список в публичный репозиторий
  (можно вынести реквизиты в отдельный файл и добавить его в `.gitignore`).
- Скрипты по умолчанию работают в режиме dry-run: изменения только с `-Apply`.
- Все обращения к NVR логируются в консоль: `[DRY]`, `[OK]`, `[SET]`, `[DEL]`.
