#region Vue « Serveur » (Windows Server) : vue d'ensemble, consoles d'administration, surveillance de nuit
# Surveillance de nuit : tâche planifiée (compte système, chaque nuit à 3 h) qui lance les analyses du serveur en
# lecture seule et écrit le résultat au format des diagnostics exportés (Diagnostic_*.json) dans le dossier protégé
# XPhare-Admin\Surveillance, et dans le dossier du parc (Réglage;Partage › Diagnostics) quand il est réglé. Rien n'est
# corrigé la nuit ; le résultat est signalé à l'ouverture suivante de l'outil et dans la vue Serveur.
$ServerWatchDir = Join-Path $AdminDir 'Surveillance'
$ServerWatchTask = 'XPhare - surveillance du serveur'
$ServerWatchKeep = 30          # résultats gardés sur le serveur (un par nuit)
$ServerWatchHour = '03:00'
$ServerStateColors = @{ ok = '#3FB950'; warn = '#E3A008'; err = '#FF6A60'; info = '#9A9AA3' }

# --- Surveillance de nuit ---

# Bouton d'en-tête : interface affichée (PC ou serveur) ; un clic passe à l'autre si la détection s'est trompée.
function Update-InterfaceButton {
    $InterfaceIcon.Text = [string][char]$(if ($IsServer) { 0xE968 } else { 0xE7F8 })
    $InterfaceText.Text = if ($IsServer) { 'INTERFACE SERVEUR' } else { 'INTERFACE PC' }
    $PosteLabel.Text = if ($IsServer) { 'SERVEUR' } else { 'POSTE' }
    $PosteHeader.ToolTip = "Afficher / masquer les infos du $(if ($IsServer) { 'serveur' } else { 'poste' })"
    $how = if ($InterfaceForced) { "choisie à la main (Windows détecté : $(if ($IsServerDetected) { 'serveur' } else { 'poste client' }))" } else { 'détectée automatiquement' }
    $BtnInterface.ToolTip = "Interface $(if ($IsServer) { 'serveur' } else { 'PC' }) $how.`nCliquer pour passer à l'interface $(if ($IsServer) { 'PC' } else { 'serveur' }) : XPhare se ferme et se rouvre."
}

# Choix gardé pour le compte (revenir au type détecté efface le choix : détection automatique), puis l'outil se relance.
function Switch-Interface {
    if ($script:Running -or $script:RunStarting) { Show-Toast 'Attendre la fin du panier pour changer d''interface' 'warn'; return }
    $toServer = -not $IsServer
    $name = if ($toServer) { 'serveur' } else { 'PC (poste client)' }
    $msg = "Passer à l'interface $name ?`nXPhare se ferme et se rouvre ; le panier en cours n'est pas gardé.$(if ($toServer -ne $IsServerDetected) { "`n`nWindows est détecté comme $(if ($IsServerDetected) { 'serveur' } else { 'poste client' }) : ce choix reste mémorisé jusqu'à un nouveau clic." })"
    if ((Show-XMessage $msg 'XPhare · Interface' 'YesNo' 'Question') -ne 'Yes') { return }
    try {
        if ($toServer -eq $IsServerDetected) { Remove-ItemProperty -LiteralPath $InterfaceKey -Name Interface -ErrorAction SilentlyContinue }
        else {
            if (-not (Test-Path -LiteralPath $InterfaceKey)) { New-Item -Path $InterfaceKey -Force -ErrorAction Stop | Out-Null }
            Set-ItemProperty -LiteralPath $InterfaceKey -Name Interface -Value $(if ($toServer) { 'Serveur' } else { 'Poste' }) -ErrorAction Stop
        }
        Start-Process powershell.exe -ErrorAction Stop -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Get-LaunchPath)`""
    }
    catch { Write-Log "Changement d'interface impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Changement d''interface impossible (voir le journal)' 'err'; return }
    Write-Log "Interface $name choisie : XPhare se relance."
    $Window.Close()
}

# Thèmes du serveur et services, lancés la nuit (définitions de $DiagThemes : clé, libellé, fonction, fonctions dont elle a besoin).
function Get-ServerWatchThemes {
    @(foreach ($k in $DiagThemes.Keys) { $t = $DiagThemes[$k]; if ($t.Server -or $k -eq 'Services') { [pscustomobject]@{ Key = $k; Label = $t.Label; Fn = $t.Fn; Needs = @($t.Needs) } } })
}

# Script lancé chaque nuit : fonctions des analyses recopiées (il ne dépend pas de XPhare.ps1), résultat au format du
# parc, $ServerWatchKeep derniers gardés, copie dans le dossier du parc (erreur de copie notée dans Copie_parc.txt).
function New-ServerWatchRunner($Themes, [string]$OutDir, [string]$ShareDir) {
    $fns = @(@($Themes | ForEach-Object { $_.Fn; $_.Needs }) + $DiagHelpers + @('Get-MainIPv4') | Where-Object { $_ } | Sort-Object -Unique)
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine("# XPhare $ToolVersion · surveillance de nuit du serveur (lecture seule) · généré le $('{0:dd/MM/yyyy HH:mm}' -f (Get-Date))")
    [void]$sb.AppendLine("`$ErrorActionPreference = 'Continue'; `$ProgressPreference = 'SilentlyContinue'")
    [void]$sb.AppendLine("`$IsAdmin = `$true; `$IsServer = `$true; `$NetServices = @(); `$RootPath = ''; `$KeyScanEnabled = `$false; `$CatalogChecks = @(); `$ServerWatchRun = `$true")
    foreach ($f in $fns) { [void]$sb.AppendLine("function $f {`r`n$((Get-Item "function:$f").Definition)`r`n}") }
    $list = ($Themes | ForEach-Object { "@{ Key = $(ConvertTo-PsLiteral $_.Key); Label = $(ConvertTo-PsLiteral $_.Label); Fn = $(ConvertTo-PsLiteral $_.Fn) }" }) -join ",`r`n    "
    [void]$sb.AppendLine("`$dir = $(ConvertTo-PsLiteral $OutDir); `$share = $(ConvertTo-PsLiteral $ShareDir); `$keep = $ServerWatchKeep; `$tool = $(ConvertTo-PsLiteral "XPhare $ToolVersion (surveillance de nuit)")")
    [void]$sb.AppendLine("`$themes = @(`r`n    $list)")
    [void]$sb.Append(@'
$results = @(foreach ($t in $themes) {
    $rows = @(try { & $t.Fn | ForEach-Object { $_ } } catch { New-DiagRow 'Analyse impossible' 'warn' $_.Exception.Message })
    [ordered]@{ Cle = $t.Key; Libelle = $t.Label; Heure = (Get-Date).ToString('s')
                Points = @($rows | Where-Object { $_ } | ForEach-Object { [ordered]@{ Id = $_.Id; Libelle = $_.Label; Etat = $_.State; Detail = $_.Detail; Correction = $_.Fix; Solution = '' } }) }
})
$cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
$doc = [ordered]@{ Outil = $tool; Poste = $env:COMPUTERNAME; Client = "$(if ($cs.PartOfDomain) { $cs.Domain })"; Date = (Get-Date).ToString('s')
                   Windows = "$((Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption)"; Modele = "$($cs.Manufacturer) $($cs.Model)".Trim()
                   Probleme = 'Surveillance de nuit'; Surveillance = $true; Themes = $results }
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
$file = Join-Path $dir ('Diagnostic_{0}_{1:yyyyMMdd_HHmm}.json' -f $env:COMPUTERNAME, (Get-Date))
[IO.File]::WriteAllText($file, ($doc | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding $false))
Get-ChildItem -LiteralPath $dir -Filter 'Diagnostic_*.json' -File | Sort-Object Name -Descending | Select-Object -Skip $keep | Remove-Item -Force -ErrorAction SilentlyContinue
$copyErr = Join-Path $dir 'Copie_parc.txt'
if ($share) {
    try {
        $d = Join-Path $share 'Diagnostics'
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force -ErrorAction Stop | Out-Null }
        Copy-Item -LiteralPath $file -Destination $d -Force -ErrorAction Stop
        Remove-Item -LiteralPath $copyErr -Force -ErrorAction SilentlyContinue
    }
    catch { Set-Content -LiteralPath $copyErr -Value ('{0:s}|{1}' -f (Get-Date), $_.Exception.Message) -Encoding UTF8 }
}
'@)
    $sb.ToString()
}

# Installation (administrateur) : le script préparé hors du dossier protégé y est copié à côté (.new), vérifié par
# l'empreinte calculée en mémoire avant l'écriture (un fichier remplacé entre-temps est refusé), puis mis à la place
# de l'ancien : une copie refusée laisse la surveillance déjà installée intacte.
# Trop gros pour une ligne de commande encodée : il passe par ce fichier.
function New-ServerWatchInstallScript([string]$Staged, [string]$Hash) {
    @"
$AdminDirScript
`$dir = $(ConvertTo-PsLiteral $ServerWatchDir)
if (-not (Test-Path -LiteralPath `$dir)) { New-Item -ItemType Directory -Path `$dir | Out-Null }
`$runner = Join-Path `$dir 'Surveillance.ps1'
`$new = "`$runner.new"
Copy-Item -LiteralPath $(ConvertTo-PsLiteral $Staged) -Destination `$new -Force
if ((Get-FileHash -LiteralPath `$new -Algorithm SHA256).Hash -ne $(ConvertTo-PsLiteral $Hash)) { Remove-Item -LiteralPath `$new -Force; throw 'Script de surveillance modifié avant la copie : installation annulée' }
Move-Item -LiteralPath `$new -Destination `$runner -Force
`$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "' + `$runner + '"')
`$t = New-ScheduledTaskTrigger -Daily -At $(ConvertTo-PsLiteral $ServerWatchHour)
`$p = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
`$s = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
Register-ScheduledTask -TaskName $(ConvertTo-PsLiteral $ServerWatchTask) -Description $(ConvertTo-PsLiteral "Analyses du serveur en lecture seule, chaque nuit (XPhare). Résultats : $ServerWatchDir") -Action `$a -Trigger `$t -Principal `$p -Settings `$s -Force | Out-Null
"@
}

function Install-ServerWatch {
    if ((Test-AuditBlocked 'la surveillance de nuit') -or (Test-RunBusy)) { return }
    $text = New-ServerWatchRunner (Get-ServerWatchThemes) $ServerWatchDir "$SolutionShare"
    # Préparé dans le dossier temporaire du compte (fermé aux autres comptes standard) ; empreinte prise sur le texte
    # en mémoire, pas sur le fichier relu : un fichier remplacé avant la copie ne correspond plus et est refusé.
    $enc = New-Object Text.UTF8Encoding $true
    $bytes = [byte[]]($enc.GetPreamble() + $enc.GetBytes($text))
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = -join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('X2') }) } finally { $sha.Dispose() }
    $staged = Join-Path ([IO.Path]::GetTempPath()) ('XPhare_Surveillance_{0}.ps1' -f [guid]::NewGuid().ToString('N').Substring(0, 8))
    try { [IO.File]::WriteAllBytes($staged, $bytes) }
    catch { Write-Log "Surveillance de nuit : script non préparé : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Surveillance non activée (voir le journal)' 'err'; return }
    Write-Log "Surveillance de nuit du serveur : installation (chaque nuit à $ServerWatchHour, résultats dans $ServerWatchDir$(if ($SolutionShare) { " et $SolutionShare\Diagnostics" }))"
    Invoke-QueuedAction 'Surveillance de nuit' {
        param($d)
        try { if ((Invoke-Elevated (New-ServerWatchInstallScript $d.Staged $d.Hash) -Plan 'Surveillance de nuit') -ne 0) { throw "activation impossible$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" } }
        finally { Remove-Item -LiteralPath $d.Staged -Force -ErrorAction SilentlyContinue; if ($script:View -eq 'Server') { Update-ServerWatchBox } }
        "Surveillance de nuit activée : chaque nuit à $ServerWatchHour"
    } @{ Staged = $staged; Hash = $hash }
}

function Invoke-ServerWatchCommand([string]$Name, [string]$Script, [string]$Done) {
    if ((Test-AuditBlocked $Name) -or (Test-RunBusy)) { return }
    Invoke-QueuedAction $Name {
        param($d)
        try { if ((Invoke-Elevated $d.Script -Plan $d.Name) -ne 0) { throw "$($d.Name) impossible$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" } }
        finally { if ($script:View -eq 'Server') { Update-ServerWatchBox } }
        $d.Done
    } @{ Name = $Name; Script = $Script; Done = $Done }
}

# Dernier résultat de la nuit (fichier du dossier protégé, écrit par le compte système) : date et points à voir.
function Get-ServerWatchLast {
    $f = Get-ChildItem -LiteralPath $ServerWatchDir -Filter 'Diagnostic_*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if (-not $f -or -not (Test-TrustedFile $f.FullName)) { return $null }
    $doc = try { Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    if (-not $doc -or -not $doc.Date) { return $null }
    $bad = @(foreach ($t in @($doc.Themes)) { foreach ($p in @($t.Points)) { if ($p -and $p.Etat -ne 'ok') { [pscustomobject]@{ Theme = "$($t.Libelle)"; Label = "$($p.Libelle)"; State = "$($p.Etat)"; Detail = "$($p.Detail)" } } } })
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParse("$($doc.Date)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$when)) { return $null }
    [pscustomobject]@{ Date = $when; File = $f.FullName; Bad = $bad; Err = @($bad | Where-Object State -eq 'err').Count; Warn = @($bad | Where-Object State -eq 'warn').Count }
}

# État de la surveillance : tâche (lisible en administrateur), version du script installé, dernier résultat, copie vers le parc.
function Get-ServerWatchState {
    $task = try { Get-ScheduledTask -TaskName $ServerWatchTask -ErrorAction Stop } catch { $null }
    $info = if ($task) { try { Get-ScheduledTaskInfo -InputObject $task -ErrorAction Stop } catch { $null } }
    $runner = Join-Path $ServerWatchDir 'Surveillance.ps1'
    $ver = if (Test-Path -LiteralPath $runner) { $first = "$(Get-Content -LiteralPath $runner -TotalCount 1 -Encoding UTF8 -ErrorAction SilentlyContinue)"; if ($first -match 'XPhare (\S+)') { $Matches[1] } else { '?' } }
    $copyErr = Join-Path $ServerWatchDir 'Copie_parc.txt'
    $copy = if (Test-Path -LiteralPath $copyErr) { "$(Get-Content -LiteralPath $copyErr -Encoding UTF8 -TotalCount 1 -ErrorAction SilentlyContinue)" -replace '^[^|]*\|', '' }
    [pscustomobject]@{ Task = $task; Info = $info; Installed = [bool]($task -or $ver); Version = $ver; Last = Get-ServerWatchLast; CopyError = $copy }
}

# Au lancement (serveur) : résultat de la nuit pas encore vu (repère dans le registre du compte), signalé dans le
# journal et par une bulle s'il reste des points à voir.
function Read-ServerWatchResult {
    if (-not $IsServer) { return }
    $last = Get-ServerWatchLast
    if (-not $last) { return }
    $stamp = $last.Date.ToString('s')
    $seen = "$((Get-ItemProperty $ScheduledReadKey -ErrorAction SilentlyContinue).SurveillanceLue)"
    if ($stamp -le $seen) { return }
    try { if (-not (Test-Path $ScheduledReadKey)) { New-Item -Path $ScheduledReadKey -Force -ErrorAction Stop | Out-Null }; Set-ItemProperty $ScheduledReadKey SurveillanceLue $stamp -ErrorAction Stop } catch { }
    if (-not $last.Bad.Count) { Write-Log ('Surveillance de nuit du {0:dd/MM à HH:mm} : rien à signaler' -f $last.Date); return }
    Write-Log ('Surveillance de nuit du {0:dd/MM à HH:mm} : {1} erreur(s), {2} point(s) à vérifier · voir la vue Serveur' -f $last.Date, $last.Err, $last.Warn) $(if ($last.Err) { 'ERROR' } else { 'WARN' })
    foreach ($b in @($last.Bad | Sort-Object { if ($_.State -eq 'err') { 0 } else { 1 } } | Select-Object -First 15)) { Write-Log "  $($b.Theme) · $($b.Label) : $($b.Detail)" 'WARN' }
    Show-Toast ('Surveillance de nuit : {0} erreur(s), {1} à vérifier (vue Serveur)' -f $last.Err, $last.Warn) $(if ($last.Err) { 'err' } else { 'warn' })
}

# --- Vue d'ensemble (calculée à côté, sans figer la fenêtre) ---

# Fonctions des cartes communes, copiées dans le fil d'arrière-plan.
$OverviewFunctions = @('New-OverviewCard', 'Get-OverviewSystemCards', 'Get-WindowsSupportEnd', 'Get-ServerSupportEnd', 'Get-BitLockerState')
# Thèmes des cartes de la vue d'ensemble, dans l'ordre d'affichage.
$OverviewGroups = @('RÔLES ET SAUVEGARDE', 'SÉCURITÉ', 'MATÉRIEL', 'SYSTÈME')

# Carte de la vue d'ensemble : thème (voir $OverviewGroups), titre, valeur, détail, état (ok, warn, err, info).
function New-OverviewCard([string]$Group, [string]$Title, $Value, $Detail, [string]$State) {
    [pscustomobject]@{ Group = $Group; Title = $Title; Value = "$Value"; Detail = "$Detail"; State = $State }
}

# Serveur : rôles et dernière sauvegarde réussie, cartes communes, sessions ouvertes.
function Get-ServerOverview {
    $byName = @{}
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) { $byName[$s.Name] = $s }
    $roles = @(Get-ServerDetectedRoles $byName)
    # Rôles = fonctions assurées par le serveur pour le réseau (annuaire, DNS, DHCP, partage de fichiers, impression…).
    New-OverviewCard 'RÔLES ET SAUVEGARDE' 'RÔLES DU SERVEUR' $(if ($roles.Count) { $roles.Count } else { 'Aucun' }) $(if ($roles.Count) { ($roles | ForEach-Object { $_.Label }) -join ' · ' } else { 'aucune fonction de serveur détectée (annuaire, DNS, DHCP, fichiers, impression, Bureau à distance…)' }) 'info'
    $last = $null; $how = ''
    if (Get-Command Get-WBSummary -ErrorAction SilentlyContinue) {
        try { $wb = Get-WBSummary -ErrorAction Stop; if ($wb.LastSuccessfulBackupTime -and $wb.LastSuccessfulBackupTime.Year -gt 2000) { $last = $wb.LastSuccessfulBackupTime; $how = 'Sauvegarde Windows Server' } } catch { }
    }
    $veeam = @(foreach ($log in 'Veeam Agent', 'Veeam Backup') { Get-DiagEvents $log -Id 190 -Days 30 }) | Where-Object { "$($_.Message)" -notmatch '(?i)failed|échec|error' } | Sort-Object TimeCreated -Descending | Select-Object -First 1
    if ($veeam -and (-not $last -or $veeam.TimeCreated -gt $last)) { $last = $veeam.TimeCreated; $how = 'Veeam' }
    if ($last) {
        $age = ((Get-Date) - $last).TotalDays
        New-OverviewCard 'RÔLES ET SAUVEGARDE' 'DERNIÈRE SAUVEGARDE RÉUSSIE' ('{0:dd/MM HH:mm}' -f $last) "$how · il y a $([int][math]::Floor($age)) jour(s)" $(if ($age -gt 3) { 'err' } elseif ($age -gt 1.5) { 'warn' } else { 'ok' })
    }
    else { New-OverviewCard 'RÔLES ET SAUVEGARDE' 'DERNIÈRE SAUVEGARDE RÉUSSIE' 'Inconnue' 'ni Sauvegarde Windows Server ni Veeam réussie (autre logiciel : voir sa console)' 'warn' }
    Get-OverviewSystemCards -Server
    $ses = @(ConvertFrom-QuserOutput @(& quser.exe 2>$null))
    New-OverviewCard 'SYSTÈME' 'SESSIONS OUVERTES' $ses.Count ('{0} active(s), {1} déconnectée(s)' -f @($ses | Where-Object { -not $_.Disconnected }).Count, @($ses | Where-Object { $_.Disconnected }).Count) 'info'
}

# Cartes communes au serveur et au poste. Sur un serveur : redémarrage signalé après 60 jours (30 sur un poste),
# BitLocker désactivé seulement indiqué (rarement utilisé sur un serveur).
function Get-OverviewSystemCards([switch]$Server) {
    $support = Get-WindowsSupportEnd
    if ($support.End) {
        $left = ($support.End.Date - (Get-Date).Date).Days
        $detail = if ($left -lt 0) { 'plus de mises à jour de sécurité depuis le {0:dd/MM/yyyy}' -f $support.End } else { 'supportée jusqu''au {0:dd/MM/yyyy}' -f $support.End }
        New-OverviewCard 'SÉCURITÉ' 'WINDOWS' $support.Label $detail $(if ($left -lt 0) { 'err' } elseif ($left -lt 90) { 'warn' } else { 'ok' })
    }
    else { New-OverviewCard 'SÉCURITÉ' 'WINDOWS' $support.Label 'date de fin de support inconnue' 'warn' }
    $hf = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($hf) {
        $d = ((Get-Date).Date - $hf.InstalledOn.Date).Days
        New-OverviewCard 'SÉCURITÉ' 'DERNIÈRE MISE À JOUR' ('il y a {0} j' -f $d) ('{0} le {1:dd/MM/yyyy}' -f $hf.HotFixID, $hf.InstalledOn) $(if ($d -gt 60) { 'err' } elseif ($d -gt 35) { 'warn' } else { 'ok' })
    }
    else { New-OverviewCard 'SÉCURITÉ' 'DERNIÈRE MISE À JOUR' 'Inconnue' 'aucun correctif Windows lisible' 'warn' }
    $bl = "$(Get-BitLockerState)"
    $blState = if ($bl -like 'Activé*') { 'ok' } elseif ($bl -like 'Inconnu*' -or $Server) { 'info' } else { 'warn' }
    New-OverviewCard 'SÉCURITÉ' 'BITLOCKER (C:)' ($bl -replace '\s*\(code \d+\)$', '') $(if ($bl -match '\(code \d+\)') { 'lu sans droits administrateur' } else { 'chiffrement du disque système' }) $blState
    $vols = @(Get-CimInstance Win32_Volume -Filter 'DriveType = 3' -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.Capacity -gt 1GB } |
              ForEach-Object { [pscustomobject]@{ Letter = $_.DriveLetter; Pct = 100 * $_.FreeSpace / $_.Capacity; Free = $_.FreeSpace } } | Sort-Object Pct)
    if ($vols.Count) {
        $w = $vols[0]
        New-OverviewCard 'MATÉRIEL' 'DISQUES' ('{0:N0} % libres' -f $w.Pct) ('le plus plein : {0} ({1:N0} Go libres) · {2} volume(s)' -f $w.Letter, ($w.Free / 1GB), $vols.Count) $(if ($w.Pct -lt 10) { 'err' } elseif ($w.Pct -lt 15) { 'warn' } else { 'ok' })
    }
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os -and $os.TotalVisibleMemorySize) {
        $used = 100 * (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize)
        New-OverviewCard 'MATÉRIEL' 'MÉMOIRE' ('{0:N0} Go' -f ($os.TotalVisibleMemorySize / 1MB)) ('utilisée à {0:N0} % en ce moment' -f $used) $(if ($used -gt 90) { 'warn' } else { 'ok' })
    }
    if ($os) {
        $up = (Get-Date) - $os.LastBootUpTime
        $limit = if ($Server) { 60 } else { 30 }
        New-OverviewCard 'SYSTÈME' 'DERNIER REDÉMARRAGE' ('il y a {0} j' -f [int][math]::Floor($up.TotalDays)) ('le {0:dd/MM/yyyy à HH:mm}' -f $os.LastBootUpTime) $(if ($up.TotalDays -gt $limit) { 'warn' } else { 'ok' })
    }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs) {
        $entra = -not $cs.PartOfDomain -and (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo\*')
        $title = if ($cs.PartOfDomain) { 'DOMAINE' } elseif ($entra) { 'ANNUAIRE' } else { 'GROUPE DE TRAVAIL' }
        $value = if ($cs.PartOfDomain) { $cs.Domain } elseif ($entra) { 'Entra ID (Azure AD)' } else { $cs.Workgroup }
        $role = switch ([int]$cs.DomainRole) { 5 { 'contrôleur principal du domaine' } 4 { 'contrôleur de domaine' } 3 { 'serveur membre du domaine' } 2 { 'serveur autonome' } 1 { 'poste membre du domaine' } default { 'poste autonome' } }
        New-OverviewCard 'SYSTÈME' $title $value $role 'info'
    }
}

# Cartes rangées par thème : le titre de chaque thème présent, puis ses cartes. $Box est vidé puis rempli.
function Add-OverviewCards($Box, $Cards, [string]$EmptyText) {
    $Box.Children.Clear()
    $all = @($Cards | Where-Object { $_ })
    foreach ($g in $OverviewGroups) {
        $mine = @($all | Where-Object { $_.Group -eq $g })
        if (-not $mine.Count) { continue }
        $h = New-ServerText $g '#6A6A74' 10
        $h.FontFamily = 'Consolas'; $h.FontWeight = 'Bold'; $h.Margin = '2,6,0,8'
        [void]$Box.Children.Add($h)
        $wrap = New-Object Windows.Controls.WrapPanel
        foreach ($c in $mine) { [void]$wrap.Children.Add((New-ServerCard $c)) }
        [void]$Box.Children.Add($wrap)
    }
    if (-not $Box.Children.Count) { [void]$Box.Children.Add((New-ServerText $EmptyText '#E3A008')) }
}

# Consoles d'administration présentes sur ce serveur (selon les rôles et outils installés).
function Get-ServerConsoles {
    $sys = Join-Path $env:windir 'System32'
    $list = @(
        @('Gestionnaire de serveur', 'ServerManager.exe'), @('Utilisateurs et ordinateurs AD', 'dsa.msc'), @('Stratégies de groupe', 'gpmc.msc'),
        @('Sites et services AD', 'dssite.msc'), @('DNS', 'dnsmgmt.msc'), @('DHCP', 'dhcpmgmt.msc'), @('Hyper-V', 'virtmgmt.msc'), @('IIS', 'inetsrv\InetMgr.exe'),
        @('Licences Bureau à distance', 'licmgr.exe'), @('Gestion de l''impression', 'printmanagement.msc'), @('Dossiers partagés', 'fsmgmt.msc'), @('Gestion DFS', 'dfsmgmt.msc'),
        @('Ressources du serveur de fichiers', 'fsrm.msc'), @('Autorité de certification', 'certsrv.msc'), @('Certificats de l''ordinateur', 'certlm.msc'), @('NPS', 'nps.msc'),
        @('Sauvegarde Windows Server', 'wbadmin.msc'), @('Gestion de l''ordinateur', 'compmgmt.msc'), @('Services', 'services.msc'), @('Observateur d''événements', 'eventvwr.msc'),
        @('Gestion des disques', 'diskmgmt.msc'), @('Planificateur de tâches', 'taskschd.msc'))
    $out = @(foreach ($c in $list) { $p = Join-Path $sys $c[1]; if (Test-Path -LiteralPath $p) { [pscustomobject]@{ Label = $c[0]; Path = $p } } })
    $wsus = Join-Path $env:ProgramFiles 'Update Services\AdministrationSnapin\wsus.msc'
    if (Test-Path -LiteralPath $wsus) { $out += [pscustomobject]@{ Label = 'WSUS'; Path = $wsus } }
    $out
}

# --- Vue ---

function New-ServerCard($Card) {
    $c = New-Xaml @"
<Border XMLNS Width="262" Margin="0,0,12,12" Padding="16,12" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <StackPanel>
    <StackPanel Orientation="Horizontal"><Ellipse Name="D" Width="8" Height="8" Margin="0,0,8,0" VerticalAlignment="Center"/><TextBlock Name="T" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#8A8A94" TextTrimming="CharacterEllipsis"/></StackPanel>
    <TextBlock Name="V" FontSize="22" FontWeight="Bold" Foreground="#F4F4F6" Margin="0,6,0,0" TextTrimming="CharacterEllipsis"/>
    <TextBlock Name="B" FontSize="11.5" Foreground="#9A9AA3" Margin="0,4,0,0" TextWrapping="Wrap" LineHeight="16"/>
  </StackPanel>
</Border>
"@
    $c.FindName('D').Fill = Get-Brush $ServerStateColors["$($Card.State)"]
    $c.FindName('T').Text = $Card.Title; $c.FindName('V').Text = $Card.Value; $c.FindName('B').Text = $Card.Detail
    $c
}

function New-ServerButton([string]$Text, [scriptblock]$OnClick, [string]$Tip) {
    $b = New-Xaml '<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="0,0,8,8"/>'
    $b.Content = $Text
    if ($Tip) { $b.ToolTip = $Tip }
    $b.Add_Click($OnClick)
    $b
}

function New-ServerText([string]$Text, [string]$Color = '#B4B4BC', [double]$Size = 12.5) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.TextWrapping = 'Wrap'; $t.FontSize = $Size; $t.Margin = '0,0,12,6'
    $t.Foreground = Get-Brush $Color
    $t
}

function Show-Server {
    $script:View = 'Server'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = 'SERVEUR'
    $TitleMain.Text = 'Serveur, '
    $TitleSub.Text = 'vue d''ensemble.'
    $Subtitle.Text = "$env:COMPUTERNAME · état du serveur, consoles d'administration, surveillance de nuit."
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    Add-AnimatedContent (New-SectionHeader '01' 'Vue d''ensemble' 'E9D2')
    $cards = New-Object Windows.Controls.StackPanel
    [void]$cards.Children.Add((New-ServerText 'Lecture de l''état du serveur…' '#8A8A94'))
    Add-AnimatedContent $cards
    Add-AnimatedContent (New-SectionHeader '02' 'Consoles d''administration' 'E8A7')
    $wrap = New-Object Windows.Controls.WrapPanel
    foreach ($c in Get-ServerConsoles) {
        $path = $c.Path; $label = $c.Label
        [void]$wrap.Children.Add((New-ServerButton $label { try { Start-Process -FilePath $path -ErrorAction Stop } catch { Write-Log "$label : ouverture impossible : $($_.Exception.Message)" 'WARN'; Show-Toast "$label : ouverture impossible" 'err' } }.GetNewClosure() $path))
    }
    Add-AnimatedContent $wrap
    Add-AnimatedContent (New-SectionHeader '03' 'Surveillance de nuit' 'E823')
    $script:ServerWatchBox = New-Object Windows.Controls.StackPanel
    Add-AnimatedContent $script:ServerWatchBox
    Update-ServerWatchBox
    Add-AnimatedContent (New-SectionHeader '04' 'Analyses du serveur' 'E9D9')
    $an = New-Object Windows.Controls.StackPanel
    [void]$an.Children.Add((New-ServerText "Rôles, sauvegarde et stockage, sécurité, annuaire Active Directory, SQL / WSUS / DFS, Bureau à distance : dans Diagnostic, avec une correction pour chaque point (les plus risquées demandent toujours confirmation)."))
    $sb = New-Object Windows.Controls.WrapPanel
    [void]$sb.Children.Add((New-ServerButton 'Ouvrir le diagnostic' { if ($script:DiagNode) { Select-Node $script:DiagNode } }))
    [void]$sb.Children.Add((New-ServerButton 'Coupures Bureau à distance' { Start-RdsAnalysis } 'Déconnexions RDS d''un utilisateur sur les hôtes de session (et la passerelle) : liste des comptes vus, compte à choisir, rapport HTML · lecture seule'))
    [void]$an.Children.Add($sb)
    Add-AnimatedContent $an
    $ContentScroll.ScrollToTop()
    # Vue d'ensemble calculée à côté : la fenêtre reste utilisable ; une autre vue choisie entre-temps rend ce calcul obsolète.
    $token = [guid]::NewGuid()
    $script:ServerToken = $token
    $script:ServerOverviewDone = $false
    Start-InBackground -Functions @($OverviewFunctions + 'Get-ServerOverview', 'Get-ServerRoleTable', 'Get-ServerDetectedRoles', 'ConvertFrom-QuserOutput', 'Get-DiagEvents') `
        -Variables @{ IsAdmin = $IsAdmin; WindowsSupportEnd = $WindowsSupportEnd } `
        -Script { Get-ServerOverview } -State @{ Token = $token; Box = $cards } -OnDone {
            param($Result, $State)
            if ($script:ServerToken -ne $State.Token -or $script:View -ne 'Server') { return }
            Add-OverviewCards $State.Box $Result 'État du serveur illisible (voir le journal)'
            $script:ServerOverviewDone = $true
        }
}

# Bloc « Surveillance de nuit » : état, dernier résultat, boutons (activer / mettre à jour, lancer, désactiver, dossier).
function Update-ServerWatchBox {
    $box = $script:ServerWatchBox
    if (-not $box) { return }
    $box.Children.Clear()
    $st = Get-ServerWatchState
    $dest = "$ServerWatchDir$(if ($SolutionShare) { " et dossier du parc $SolutionShare\Diagnostics" })"
    [void]$box.Children.Add((New-ServerText "Chaque nuit à $ServerWatchHour, les analyses du serveur tournent seules, en lecture seule (rien n'est corrigé). Résultat : $dest ; signalé à l'ouverture suivante de l'outil."))
    if (-not $st.Installed) { [void]$box.Children.Add((New-ServerText 'Non activée.' '#E3A008' 13)) }
    else {
        $when = if ($st.Info -and $st.Info.LastRunTime -and $st.Info.LastRunTime.Year -gt 2000) { 'dernière exécution le {0:dd/MM à HH:mm} (code {1})' -f $st.Info.LastRunTime, $st.Info.LastTaskResult } elseif ($st.Task) { 'pas encore exécutée' } else { 'état de la tâche lisible en administrateur' }
        $next = if ($st.Info -and $st.Info.NextRunTime) { ' · prochaine le {0:dd/MM à HH:mm}' -f $st.Info.NextRunTime } else { '' }
        [void]$box.Children.Add((New-ServerText "Activée · $when$next" '#3FB950' 13))
        if ($st.Version -and $st.Version -ne $ToolVersion) { [void]$box.Children.Add((New-ServerText "Script installé par la version $($st.Version) de l'outil : le mettre à jour pour profiter des dernières analyses." '#E3A008')) }
        if ($st.CopyError) { [void]$box.Children.Add((New-ServerText "Copie dans le dossier du parc impossible : $($st.CopyError) (la tâche tourne sous le compte de l'ordinateur : lui donner le droit d'écrire dans le dossier Diagnostics)." '#E3A008')) }
    }
    if ($st.Last) {
        $l = $st.Last
        $color = if ($l.Err) { '#FF6A60' } elseif ($l.Warn) { '#E3A008' } else { '#3FB950' }
        [void]$box.Children.Add((New-ServerText ('Nuit du {0:dd/MM/yyyy à HH:mm} : {1}' -f $l.Date, $(if ($l.Bad.Count) { "$($l.Err) erreur(s), $($l.Warn) point(s) à vérifier" } else { 'rien à signaler' })) $color 13))
        foreach ($b in @($l.Bad | Sort-Object { if ($_.State -eq 'err') { 0 } else { 1 } } | Select-Object -First 12)) {
            [void]$box.Children.Add((New-ServerText "• $($b.Theme) · $($b.Label) : $($b.Detail)" $ServerStateColors["$($b.State)"] 12))
        }
        if ($l.Bad.Count -gt 12) { [void]$box.Children.Add((New-ServerText "… et $($l.Bad.Count - 12) autre(s) : voir Diagnostic." '#8A8A94' 12)) }
    }
    $btns = New-Object Windows.Controls.WrapPanel
    $btns.Margin = '0,6,0,0'
    $label = if (-not $st.Installed) { 'Activer la surveillance de nuit' } elseif ($st.Version -and $st.Version -ne $ToolVersion) { 'Mettre à jour la surveillance' } else { 'Réinstaller la surveillance' }
    [void]$btns.Children.Add((New-ServerButton $label { Install-ServerWatch } 'Tâche planifiée du compte système, chaque nuit, analyses en lecture seule (autorisation administrateur demandée)'))
    if ($st.Installed) {
        [void]$btns.Children.Add((New-ServerButton 'Lancer maintenant' { Invoke-ServerWatchCommand 'Surveillance lancée maintenant' "Start-ScheduledTask -TaskName $(ConvertTo-PsLiteral $ServerWatchTask)" 'Analyse de nuit lancée : résultat dans quelques minutes (rouvrir la vue Serveur)' } 'Lance tout de suite l''analyse de la nuit (en arrière-plan, quelques minutes)'))
        [void]$btns.Children.Add((New-ServerButton 'Désactiver' {
            if ((Show-XMessage "Supprimer la tâche de surveillance de nuit ?`nLes résultats déjà enregistrés sont gardés." 'XPhare · Surveillance de nuit' 'YesNo' 'Question') -ne 'Yes') { return }
            Invoke-ServerWatchCommand 'Surveillance désactivée' "Unregister-ScheduledTask -TaskName $(ConvertTo-PsLiteral $ServerWatchTask) -Confirm:`$false -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $(ConvertTo-PsLiteral (Join-Path $ServerWatchDir 'Surveillance.ps1')) -Force -ErrorAction SilentlyContinue" 'Surveillance de nuit désactivée'
        }))
    }
    if (Test-Path -LiteralPath $ServerWatchDir) { [void]$btns.Children.Add((New-ServerButton 'Dossier des résultats' { Start-Process explorer.exe $ServerWatchDir })) }
    [void]$box.Children.Add($btns)
}
#endregion
