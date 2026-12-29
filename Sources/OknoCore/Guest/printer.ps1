# «Принтер Mac»: Windows делает PDF встроенным драйвером и отдаёт его агенту, печатает macOS.
# В некоторых образах Windows 11 24H2 этого драйвера нет, он приходит с обновлениями. Тогда проверяем после каждого включения.
$name = if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'ru') { 'Принтер Mac' } else { 'Mac Printer' }
$driver = 'Microsoft Print To PDF'
$task = 'OknoPrinter'
try {
    Start-Service Spooler -ErrorAction Stop
    if (-not (Get-PrinterPort -Name 'OknoMac' -ErrorAction SilentlyContinue)) {
        Add-PrinterPort -Name 'OknoMac' -PrinterHostAddress '127.0.0.1' -PortNumber 47812 -ErrorAction Stop
    }
    if (-not (Get-Printer -ErrorAction SilentlyContinue | Where-Object { $_.PortName -eq 'OknoMac' })) {
        if (-not (Get-PrinterDriver -Name $driver -ErrorAction SilentlyContinue)) { Add-PrinterDriver -Name $driver -ErrorAction Stop }
        Add-Printer -Name $name -DriverName $driver -PortName 'OknoMac' -ErrorAction Stop
    }
    Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
} catch {
    Write-Output "Принтер Mac пока не добавлен: $_"
    if (-not (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue)) {
        $later = New-ScheduledTaskTrigger -AtStartup
        $later.Delay = 'PT3M'
        Register-ScheduledTask -TaskName $task -Force -Trigger $later -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -RunLevel Highest) `
            -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`"") `
            -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) | Out-Null
    }
}
