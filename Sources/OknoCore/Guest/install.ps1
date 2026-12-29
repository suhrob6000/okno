# Ставит драйверы и агент Okno. Запускается сам: при первом входе в Windows,
# а с ключом -AgentOnly — службой OknoUpdate, когда на диске Okno новая версия.
param([switch]$AgentOnly)
$ErrorActionPreference = 'Continue'
# Тексты для человека: по-русски в русской Windows, иначе по-английски.
$russian = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ru'
function T($ru, $en) { if ($russian) { $ru } else { $en } }
# При первом входе Windows может запустить файл без прав администратора: тогда просим их один раз.
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}
$target = Join-Path $env:ProgramFiles 'Okno'
New-Item -ItemType Directory -Force $target | Out-Null
Start-Transcript (Join-Path $target 'install.log') | Out-Null

if (-not $AgentOnly) {
    foreach ($drive in [IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'CDRom' }) {
        foreach ($name in 'NetKVM', 'viogpudo', 'Balloon', 'vioserial') {
            $folder = Join-Path $drive.RootDirectory "$name\w11\ARM64"
            if (Test-Path $folder) {
                pnputil /add-driver "$folder\*.inf" /install
                if ($name -eq 'viogpudo') { New-Item -Force (Join-Path $target 'gpu.ok') | Out-Null }
            }
        }
    }
    # Экран «Параметры конфиденциальности» файл ответов пропустил: всё необязательное выключаем и помечаем его пройденным.
    # Поменять можно в «Параметрах» Windows. Без нашей учётной записи этот экран показывает сама Windows.
    $oobe = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE'
    if ((Get-ItemProperty $oobe -ErrorAction SilentlyContinue).DisablePrivacyExperience -eq 1) {
        function Off($path, $name, $value, $type = 'DWord') {
            if (-not (Test-Path $path)) { New-Item -Force $path | Out-Null }
            Set-ItemProperty $path $name $value -Type $type
        }
        $user = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
        Off "$user\AdvertisingInfo" Enabled 0
        Off "$user\Privacy" TailoredExperiencesWithDiagnosticDataEnabled 0
        Off 'HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' HasAccepted 0
        Off 'HKCU:\Software\Microsoft\Input\TIPC' Enabled 0
        Off "$user\CapabilityAccessManager\ConsentStore\location" Value Deny String
        Off 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location' Value Deny String
        Off 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' AllowTelemetry 1   # только обязательные данные
        Off 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE' PrivacyConsentStatus 1
        Remove-ItemProperty $oobe DisablePrivacyExperience
    }
    # Установщик Windows затирает пароль в unattend.xml, но рядом оставляет исходный файл ответов с открытым паролем.
    Remove-Item "$env:WINDIR\Panther\unattend-original.xml" -Force -ErrorAction SilentlyContinue
    # Максимальная производительность, без гибернации.
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c
    powercfg /h off
    powercfg /change monitor-timeout-ac 0
    powercfg /change standby-timeout-ac 0
    # Часовой пояс как на Mac: мастер Windows может его не спросить. Название переводит библиотека ICU из Windows.
    try {
        $zone = (Get-Content (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json).zone
        Add-Type -Namespace Okno -Name Icu -MemberDefinition '[DllImport("icu.dll", CharSet = CharSet.Unicode, CallingConvention = CallingConvention.Cdecl)] public static extern int ucal_getWindowsTimeZoneID(string id, int length, System.Text.StringBuilder name, int capacity, ref int status);'
        $name = New-Object Text.StringBuilder 128
        $status = 0
        if ([Okno.Icu]::ucal_getWindowsTimeZoneID($zone, $zone.Length, $name, 128, [ref]$status) -gt 0 -and $status -le 0) { tzutil /s "$name" }
    } catch { Write-Output "Часовой пояс не изменён: $_" }
}

# Драйвер видеокарты с 3D (подписан Microsoft). Лежит на диске, только когда Okno запустил движок с 3D.
$inf = Join-Path $PSScriptRoot 'gpu3d\viogpu3d.inf'
# Если 3D в Okno выключили, драйвер убираем: без этого движка он показывает чёрный экран.
$oem = @(Get-ChildItem "$env:SystemRoot\INF\oem*.inf" | Where-Object { Select-String -Path $_.FullName -Pattern 'VioGpu3D_Inst' -SimpleMatch -Quiet })
$gpuChanged = (Test-Path $inf) -ne ($oem.Count -gt 0)
if (Test-Path $inf) { pnputil /add-driver $inf /install }
else {
    foreach ($file in $oem) { pnputil /delete-driver $file.Name /uninstall /force }
    if ($oem.Count) { pnputil /scan-devices }
}

# Аппаратный курсор: указатель рисует macOS, поэтому он не отстаёт от руки. Действует после перезагрузки.
Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}' -ErrorAction SilentlyContinue |
    Where-Object { $null -ne $_.GetValue('HWCursor') } | ForEach-Object { Set-ItemProperty $_.PSPath HWCursor 1 }

# Документы Office открываются на Mac, без вопроса «Выберите приложение» при каждом обновлении агента.
$policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
if (-not (Test-Path $policy)) { New-Item -Force $policy | Out-Null }
Set-ItemProperty $policy NoNewAppAlert 1 -Type DWord

# Отключённый драйвер папок Parallels не должен перехватывать адреса \\Mac.
$order = 'HKLM:\SYSTEM\CurrentControlSet\Control\NetworkProvider\Order'
if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\prl_fs' -ErrorAction SilentlyContinue).Start -eq 4) {
    $names = (Get-ItemProperty $order).ProviderOrder -split ',' | Where-Object { $_ -ne 'prl_fs' }
    Set-ItemProperty $order ProviderOrder ($names -join ',')
}

# Имя Mac для общих папок: \\Mac\Home.
$hosts = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
if (-not (Select-String -Path $hosts -Pattern '^\s*10\.0\.2\.4\s+Mac\b' -Quiet)) {
    Add-Content -Path $hosts -Value "`r`n10.0.2.4 Mac # Okno" -Encoding ASCII
}

# «Принтер Mac» ставит отдельный сценарий: он остаётся в Windows и при нужде повторяет попытку.
if ($PSScriptRoot -ne $target) { Copy-Item (Join-Path $PSScriptRoot 'printer.ps1') $target -Force }
& (Join-Path $target 'printer.ps1')

if ($PSScriptRoot -ne $target) { Copy-Item (Join-Path $PSScriptRoot 'config.json') $target -Force }
$csc = Get-ChildItem "$env:WINDIR\Microsoft.NET\Framework*\v4.0.30319\csc.exe" | Sort-Object { $_.FullName -notmatch 'Arm64' } | Select-Object -First 1
$exe = Join-Path $target 'OknoAgent.exe'
$new = Join-Path $target 'OknoAgent.new.exe'
Remove-Item $new -Force -ErrorAction SilentlyContinue
$source = 'OknoAgent.cs', 'Seamless.cs', 'Json.cs' | ForEach-Object { Join-Path $PSScriptRoot $_ }
$common = '/nologo', '/codepage:65001', '/target:winexe', '/optimize+', "/out:$new", '/r:System.Windows.Forms.dll', '/r:System.ServiceProcess.dll', '/r:System.Drawing.dll',
    "/lib:$($csc.DirectoryName)\WPF", '/r:UIAutomationClient.dll', '/r:UIAutomationTypes.dll', '/r:WindowsBase.dll'
# Уведомления Windows доступны через WinRT. Если сборка с ним не удалась, агент работает без них.
$meta = "$env:WINDIR\System32\WinMetadata"
$winrt = '/define:WINRT', '/r:System.Runtime.dll', '/r:System.Runtime.WindowsRuntime.dll', '/r:System.Runtime.InteropServices.WindowsRuntime.dll', '/r:System.Threading.Tasks.dll',
    "/r:$meta\Windows.UI.winmd", "/r:$meta\Windows.Foundation.winmd", "/r:$meta\Windows.ApplicationModel.winmd", "/r:$meta\Windows.Data.winmd"
if ($russian) { $common += '/define:RU' }
& $csc.FullName $common $winrt $source
if (-not (Test-Path $new)) { & $csc.FullName $common $source }
if (Test-Path $new) {
    # Работающий файл нельзя перезаписать, но можно переименовать: прежний агент заметит замену и перезапустится.
    if (Test-Path $exe) { Move-Item $exe (Join-Path $target ("old-" + [Guid]::NewGuid() + ".exe")) -Force }
    Move-Item $new $exe -Force
    Get-ChildItem $target -Filter 'old-*.exe' | Remove-Item -Force -ErrorAction SilentlyContinue
    Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'OknoAgent' "`"$exe`""
    # Автозапуск Windows откладывает секунд на пятнадцать, задачу при входе запускает сразу. Запись в Run остаётся запасной.
    try {
        Register-ScheduledTask -TaskName 'OknoAgent' -Force -ErrorAction Stop -Action (New-ScheduledTaskAction -Execute $exe) -Trigger (New-ScheduledTaskTrigger -AtLogOn) `
            -Principal (New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited) `
            -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -Priority 4) | Out-Null
    } catch { Write-Output "Быстрый запуск агента не настроен: $_" }
    if (-not (Get-Service OknoUpdate -ErrorAction SilentlyContinue)) {
        New-Service -Name OknoUpdate -DisplayName (T 'Okno: обновление агента' 'Okno: agent update') -BinaryPathName "`"$exe`" /service" -StartupType Automatic
    }
    # Сверка часов с Mac после паузы и сна.
    if (-not (Get-Service OknoTime -ErrorAction SilentlyContinue)) {
        New-Service -Name OknoTime -DisplayName (T 'Okno: сверка часов с Mac' 'Okno: clock sync with Mac') -BinaryPathName "`"$exe`" /time" -StartupType Automatic
    }
    Restart-Service OknoTime -Force
    if ($PSScriptRoot -ne $target) { Copy-Item (Join-Path $PSScriptRoot 'version.txt') $target -Force }
    if (-not $AgentOnly) { Start-Process explorer.exe "`"$exe`"" }   # через explorer: без прав администратора
}
# Драйвер, сменённый на ходу, работает не полностью. Это начало загрузки: терять ещё нечего.
if ($AgentOnly -and $gpuChanged) { shutdown /r /t 3 /c (T 'Okno: сменился драйвер видеокарты' 'Okno: the graphics driver has changed') }
Stop-Transcript | Out-Null
