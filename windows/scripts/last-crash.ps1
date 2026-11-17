# Prints the newest Application-log entries that mention the app (a crash's exception and faulting module).
Get-WinEvent -LogName Application -MaxEvents 60 |
    Where-Object { $_.Message -match 'MeetingFlow' } |
    Select-Object -First 2 |
    ForEach-Object { $_.TimeCreated.ToString('s'); $_.Message.Substring(0, [Math]::Min(1500, $_.Message.Length)) }
