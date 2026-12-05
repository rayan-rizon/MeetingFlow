param([string]$Script,[string]$Exe,[string]$Out,[string]$Mode = "minimize",[string]$Style = "classic")
$name = 'MFVerifyBarMorph'
Remove-Item $Out -ErrorAction SilentlyContinue
$arg = "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" -Exe `"$Exe`" -Out `"$Out`" -Mode `"$Mode`" -Style `"$Style`""
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName $name
$deadline = (Get-Date).AddSeconds(150)
while (-not (Test-Path $Out) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
Unregister-ScheduledTask -TaskName $name -Confirm:$false
if (Test-Path $Out) { Get-Content $Out } else { 'no output' }
