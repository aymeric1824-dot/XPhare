
# Rapport Wi-Fi de Windows (3 derniers jours, sessions et déconnexions) : généré en administrateur, copié dans le dossier de travail.
function Open-WlanReport {
    if (Test-RunBusy) { return }
    $out = Join-Path $WorkDir ('Rapport_WiFi_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, (Get-Date))
    $cmd = "cmd.exe /c 'netsh wlan show wlanreport >nul 2>&1'; `$src = Join-Path `$env:ProgramData 'Microsoft\Windows\WlanReport\wlan-report-latest.html'; " +
           "if (-not (Test-Path -LiteralPath `$src)) { throw 'Rapport non généré (pas de carte Wi-Fi ?)' }; Copy-Item -LiteralPath `$src -Destination $(ConvertTo-PsLiteral $out) -Force"
    Invoke-QueuedAction 'Rapport Wi-Fi de Windows' {
        param($d)
        if ((Invoke-Elevated $d.Cmd -Plan 'Rapport Wi-Fi') -ne 0 -or -not (Test-Path -LiteralPath $d.Out)) { throw "rapport non créé$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
        Write-Log "Rapport Wi-Fi de Windows : $($d.Out)"
        Start-Process $d.Out
        'rapport ouvert'
    } @{ Cmd = $cmd; Out = $out } 'Network'
}

# Capture du trafic (pktmon, intégré à Windows 10 2004 et plus) pendant 60 s, convertie en .pcapng pour Wireshark.
function Start-NetCapture {
    if (Test-RunBusy) { return }
    $answer = Show-XMessage "Enregistre tout le trafic réseau du PC pendant 60 secondes, pour l'analyser ensuite dans Wireshark.`n`nReproduire le problème pendant la capture.`n`nLe fichier peut contenir des données du client : le garder pour l'analyse, ne pas le diffuser.`n`nContinuer ?" 'XPhare · Capture réseau' 'YesNo' 'Question'
    if ($answer -ne 'Yes') { return }
    $dir = Join-Path $WorkDir 'Captures'
    $base = Join-Path $dir ('Capture_{0}_{1:yyyyMMdd_HHmmss}' -f $env:COMPUTERNAME, (Get-Date))
    $cmd = @"
if (-not (Get-Command pktmon.exe -ErrorAction SilentlyContinue)) { throw 'pktmon absent : Windows 10 version 2004 ou plus récent requis' }
New-Item -ItemType Directory -Path $(ConvertTo-PsLiteral $dir) -Force | Out-Null
`$etl = $(ConvertTo-PsLiteral "$base.etl"); `$pcap = $(ConvertTo-PsLiteral "$base.pcapng")
cmd.exe /c 'pktmon stop >nul 2>&1'
cmd.exe /c 'pktmon filter remove >nul 2>&1'
pktmon.exe start --capture --comp nics --pkt-size 0 -f `$etl | Out-Null
if (`$LASTEXITCODE) { throw "pktmon n'a pas démarré (code `$LASTEXITCODE)" }
Write-Host '1/2 Capture (60 s)'
try { for (`$i = 60; `$i -gt 0; `$i--) { Write-Host ('Capture en cours : {0} s restantes · reproduire le problème maintenant' -f `$i); Start-Sleep -Seconds 1 } }
finally { cmd.exe /c 'pktmon stop >nul 2>&1' }
Write-Host '2/2 Conversion en .pcapng'
pktmon.exe etl2pcap `$etl --out `$pcap | Out-Null
Remove-Item -LiteralPath `$etl -Force -ErrorAction SilentlyContinue
if (-not (Test-Path -LiteralPath `$pcap)) { throw 'Conversion en .pcapng impossible' }
"@
    Invoke-QueuedAction 'Capture réseau (60 s)' {
        param($d)
        if ((Invoke-Elevated $d.Cmd -Plan 'Capture (60 s)', 'Conversion en .pcapng') -ne 0 -or -not (Test-Path -LiteralPath $d.Pcap)) { throw "capture non réalisée$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
        Write-Log "Capture réseau : $($d.Pcap)"
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = 'Capture réseau (60 s)' }) $d.Pcap $false
        Start-Process explorer.exe "/select,`"$($d.Pcap)`""
        Split-Path -Leaf $d.Pcap
    } @{ Cmd = $cmd; Pcap = "$base.pcapng" } 'Network'
}
#endregion

