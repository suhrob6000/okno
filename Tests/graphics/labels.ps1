param($name='labels',$n=60)
# Пропавшие надписи: каждое окно открывает новый процесс. BAD — надписей нет и через 6 секунд, slow — окно дорисовалось само.
. $PSScriptRoot\windows.ps1
Start-Sleep 2; $o=@("build $([Environment]::OSVersion.Version) ubr $((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR)","pref: "+(Get-ItemProperty 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences' -ErrorAction SilentlyContinue).'C:\Windows\explorer.exe'); CloseAll
$bad=0; $slow=0; $sw=[Diagnostics.Stopwatch]::StartNew(); $p0=(Get-Process explorer|measure CPU -Sum).Sum
for($i=0;$i -lt $n;$i++){ $h=OpenOne $i; if($h -eq [IntPtr]::Zero){$o+="$i none";continue}; $v=[X]::Look($h); $b=Bad $v; $w=''; if($b){ Start-Sleep 6; $v2=[X]::Look($h); if(Bad $v2){$bad++; $w='BAD'}else{$slow++; $w="slow -> $($v2 -join ' ')"} }; $o+="$i pid $((Get-Process explorer).Id -join ',') : $($v -join ' ') $w"
 if($i -eq 1){ $m=@(Get-Process explorer|%{ $_.Modules }|%{$_.ModuleName}|sort -Unique|?{$_ -match 'neptune|warp|Xaml'}); $o+="modules: $($m -join ' ')" }
 Send $name $o; CloseAll }
$o+="bad $bad of $n; slow $slow; explorer cpu $([math]::Round((Get-Process explorer|measure CPU -Sum).Sum-$p0,1)) s in $([math]::Round($sw.Elapsed.TotalSeconds)) s"; Send $name $o
