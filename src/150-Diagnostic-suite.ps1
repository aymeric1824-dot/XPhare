
# Historique du poste : chaque analyse, pour comparer d'une visite à l'autre. Même règles d'accès que le journal.
$DiagHistoryFile = Join-Path $env:ProgramData 'XPhare\Diagnostics.csv'
function Save-DiagHistory([string]$Key, $Rows) {
    if ($SelfTest) { return }
    try {
        $new = -not (Test-Path -LiteralPath $DiagHistoryFile)
        if (-not $new -and -not (Test-TrustedFile $DiagHistoryFile)) { return }
        New-Item -ItemType Directory -Path (Split-Path $DiagHistoryFile) -Force -ErrorAction SilentlyContinue | Out-Null
        $now = (Get-Date).ToString('s')
        $Rows | ForEach-Object { [pscustomobject]@{ Date = $now; Theme = $Key; Label = $_.Label; State = $_.State; Detail = $_.Detail } } |
            Export-Csv -LiteralPath $DiagHistoryFile -Delimiter ';' -Encoding UTF8 -NoTypeInformation -Append -ErrorAction Stop
        if ($new) { Grant-SessionAccess $DiagHistoryFile }
        # Au-delà de 2 Mo (des années de visites), seules les 8 000 dernières lignes sont gardées.
        if ((Get-Item -LiteralPath $DiagHistoryFile).Length -gt 2MB) {
            $keep = @(Get-Content -LiteralPath $DiagHistoryFile -Encoding UTF8 -ErrorAction Stop)
            Write-StateFile $DiagHistoryFile (((@($keep[0]) + @($keep | Select-Object -Last 8000)) -join "`r`n") + "`r`n") -Bom
        }
    }
    catch { Write-Log "Historique du diagnostic non mis à jour : $($_.Exception.Message)" 'WARN' }
}

# Dernière analyse du thème lors d'une visite précédente (plus de 12 h) : Date et lignes par libellé.
function Get-DiagVisit([string]$Key) {
    if (-not (Test-Path -LiteralPath $DiagHistoryFile) -or -not (Test-TrustedFile $DiagHistoryFile)) { return }
    $limit = (Get-Date).AddHours(-12)
    $old = @(Import-Csv -LiteralPath $DiagHistoryFile -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Theme -eq $Key -and $_.Date -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$' -and [datetime]$_.Date -lt $limit })
    if (-not $old.Count) { return }
    $last = ($old | Sort-Object Date | Select-Object -Last 1).Date
    $map = @{}; foreach ($r in $old | Where-Object Date -eq $last) { $map[$r.Label] = $r.State }
    @{ Date = [datetime]$last; States = $map }
}

function Set-PrivacyAllow([string]$Cap) {
    $k = "SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$Cap"
    foreach ($p in "HKCU:\$k", "HKCU:\$k\NonPackaged") { if (Test-Path $p) { Set-ItemProperty $p Value 'Allow' -ErrorAction Stop } }
    if ((Get-ItemProperty "HKLM:\$k" -ErrorAction SilentlyContinue).Value -eq 'Deny') {
        if ((Invoke-Elevated "Set-ItemProperty 'HKLM:\$k' Value 'Allow'") -ne 0) { throw "accès refusé pour tout le poste, non modifié$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
    }
}

# Panier en cours : analyses, corrections et outils du diagnostic refusés avec un message (pas d'attente longue en plein panier).
function Test-RunBusy {
    if (-not ($script:Running -or $script:RunStarting)) { return $false }
    Show-Toast 'Panier en cours : disponible à la fin du panier' 'warn'
    $true
}

