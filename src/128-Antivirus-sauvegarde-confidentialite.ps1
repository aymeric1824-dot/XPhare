#region Second avis antivirus, sauvegarde des données, confidentialité, réparations profondes, récupération, garantie
# Outils de Microsoft seulement (usage professionnel autorisé) : Safety Scanner, Defender hors ligne, Windows File
# Recovery. Réglages de confidentialité repris de WinUtil (Chris Titus Tech, licence MIT), en stratégies machine
# (HKLM), annulables par « Annuler la dernière correction ».

# --- Second avis antivirus : Microsoft Safety Scanner ---------------------------------------------------------------
# Verdict d'après le journal msert.log (dernière analyse seulement : le journal s'allonge à chaque passage).
function Get-MsertVerdict([string]$LogText) {
    $runs = @([regex]::Split("$LogText", '(?m)^(?=Microsoft Safety Scanner v)') | Where-Object { $_ -match 'Microsoft Safety Scanner v' })
    $last = if ($runs.Count) { $runs[-1] } else { "$LogText" }
    $threats = @([regex]::Matches($last, '(?im)^\s*(?:Found|Threat detected:?|Detected:?)\s+(.+?)\s*$') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $clean = $last -match '(?i)No infection found' -and -not $threats.Count
    $code = if ($last -match '(?i)Return code:\s*(\d+)') { [int]$Matches[1] } else { $null }
    [pscustomobject]@{ Clean = $clean; Threats = $threats; Code = $code; Known = ($clean -or $threats.Count -gt 0) }
}

$SafetyScannerScript = "$AdminDirScript`r`n$SignerCheckScript" + @"

function Get-MsertVerdict { ${function:Get-MsertVerdict} }
"@ + @'

$url = if ([Environment]::Is64BitOperatingSystem) { 'https://go.microsoft.com/fwlink/?LinkId=212732' } else { 'https://go.microsoft.com/fwlink/?LinkId=212733' }
$exe = Join-Path $adm 'msert.exe'
Write-Host '1/3 Téléchargement de Microsoft Safety Scanner (200 Mo environ)…'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -Uri $url -OutFile $exe -UseBasicParsing -TimeoutSec 60
if (-not (Test-SignedBy $exe 'Microsoft Corporation')) { Remove-Item -LiteralPath $exe -Force; throw 'Fichier téléchargé sans signature valide de Microsoft : supprimé, analyse annulée' }
$log = Join-Path $env:SystemRoot 'debug\msert.log'
Write-Host '2/3 Analyse et suppression des menaces (10 à 30 minutes, le poste reste utilisable)…'
# Journal précédent mis de côté : le verdict ne vient que de cette analyse.
if (Test-Path -LiteralPath $log) { Move-Item -LiteralPath $log -Destination "$log.precedent" -Force }
$p = Start-Process -FilePath $exe -ArgumentList '/Q' -PassThru -Wait
Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
Write-Host '3/3 Résultat'
$v = Get-MsertVerdict $(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw })
if ($v.Threats.Count) { throw "$($v.Threats.Count) menace(s) trouvée(s) et traitée(s) : $(($v.Threats | Select-Object -First 3) -join ', ') · redémarrer puis lancer l'analyse hors ligne (détail : $log)" }
if (-not $v.Known) { throw "Résultat illisible (code $($p.ExitCode)) : voir $log" }
Write-Host 'Aucune menace trouvée par Microsoft Safety Scanner'
'@

# Analyse Microsoft Defender hors ligne : le PC redémarre aussitôt dans un environnement d'analyse (15 minutes).
$DefenderOfflineScript = @'
$s = Get-MpComputerStatus
if (-not $s.AntivirusEnabled) { throw 'Microsoft Defender n''est pas l''antivirus actif (autre antivirus installé) : analyse hors ligne impossible' }
Update-MpSignature -ErrorAction SilentlyContinue
Start-MpWDOScan
'@

# --- Réparations profondes --------------------------------------------------------------------------------------
# Dépôt WMI : vérifié, récupéré (salvage), réinitialisé en dernier recours ; WMI doit répondre à la fin.
$WmiRepairScript = @'
$bad = { param($t) $LASTEXITCODE -ne 0 -or "$t" -match '(?i)inconsistent|incoh' }
Write-Host '1/3 Vérification du dépôt WMI'
$t = & winmgmt.exe /verifyrepository 2>&1 | Out-String
if (& $bad $t) {
    Write-Host '2/3 Dépôt incohérent : récupération (salvage)'
    & winmgmt.exe /salvagerepository 2>&1 | Out-Null
    $t = & winmgmt.exe /verifyrepository 2>&1 | Out-String
    if (& $bad $t) { Write-Host '3/3 Toujours incohérent : réinitialisation du dépôt'; & winmgmt.exe /resetrepository 2>&1 | Out-Null }
}
else { Write-Host 'Dépôt WMI cohérent' }
$null = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
Write-Host 'WMI répond normalement'
'@

# Droits du profil de la session ouverte : propriétaire et droits hérités remis sur ses dossiers (liens non suivis),
# droits du dossier racine complétés (compte, Système, Administrateurs). Pour « Accès refusé » dans ses propres fichiers.
$ProfilePermsScript = @'
$u = (Get-CimInstance Win32_ComputerSystem).UserName
if (-not $u) { throw 'Aucune session ouverte : ouvrir la session du client, puis relancer' }
$sid = (New-Object Security.Principal.NTAccount $u).Translate([Security.Principal.SecurityIdentifier]).Value
$prof = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath)
if (-not (Test-Path -LiteralPath $prof)) { throw "Profil introuvable : $prof" }
Write-Host "1/3 Dossier racine du profil de $u"
& icacls.exe $prof /grant "*${sid}:(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /C /Q | Out-Null
if ($LASTEXITCODE) { throw "Droits du dossier $prof non modifiés (icacls, code $LASTEXITCODE)" }
Write-Host '2/3 Propriétaire des fichiers (quelques minutes)'
& icacls.exe "$prof\*" /setowner "*$sid" /T /C /L /Q | Out-Null
$c1 = $LASTEXITCODE
Write-Host '3/3 Droits hérités remis'
& icacls.exe "$prof\*" /reset /T /C /L /Q | Out-Null
if ($c1 -or $LASTEXITCODE) { throw "Droits remis en partie sur $prof : certains fichiers n'ont pas pu être traités (fichier ouvert ? session de $u encore ouverte ?)" }
Write-Host "Droits remis sur $prof"
'@

# --- Confidentialité (d'après WinUtil, licence MIT) -------------------------------------------------------------
# « chemin|valeur|donnée DWord ». Default = coché d'office. Stratégies machine : valent pour tous les comptes.
$PrivacyTweaks = [ordered]@{
    Telemetry = @{ Label = 'Données de diagnostic au minimum'; Default = $true
                   Detail = 'télémétrie réduite (minimum de l''édition), service « Expériences utilisateur connectées » arrêté, pas de demandes d''avis'
                   Values = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection|AllowTelemetry|0', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection|DoNotShowFeedbackNotifications|1',
                            'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows|CEIPEnable|0', 'HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack|Start|4' }
    AdId      = @{ Label = 'Pas d''identifiant de publicité'; Default = $true; Detail = 'les applications ne peuvent plus suivre l''utilisateur pour la publicité'
                   Values = @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo|DisabledByGroupPolicy|1') }
    Activity  = @{ Label = 'Pas d''historique d''activités'; Default = $true; Detail = 'applications et documents ouverts ni enregistrés ni envoyés à Microsoft'
                   Values = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System|EnableActivityFeed|0', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System|PublishUserActivities|0', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System|UploadUserActivities|0' }
    Inking    = @{ Label = 'Pas d''envoi de la saisie et de l''écriture'; Default = $true; Detail = 'frappe, écriture manuscrite et dictée non collectées pour la personnalisation'
                   Values = 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization|AllowInputPersonalization|0', 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization|RestrictImplicitInkCollection|1', 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization|RestrictImplicitTextCollection|1' }
    Cloud     = @{ Label = 'Pas de contenu suggéré par le cloud'; Default = $true; Detail = 'astuces et contenus optimisés téléchargés par Windows'
                   Values = @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent|DisableCloudOptimizedContent|1') }
    Copilot   = @{ Label = 'Sans Copilot ni Recall'; Default = $false; Detail = 'assistant Copilot de Windows et captures « Recall » désactivés'
                   Values = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot|TurnOffWindowsCopilot|1', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI|DisableAIDataAnalysis|1', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI|AllowRecallEnablement|0' }
    Clipboard = @{ Label = 'Presse-papiers non synchronisé'; Default = $false; Detail = 'le presse-papiers n''est plus envoyé vers les autres appareils du compte'
                   Values = @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\System|AllowCrossDeviceClipboard|0') }
    Location  = @{ Label = 'Localisation désactivée'; Default = $false; Detail = 'plus de position pour les applications (fuseau horaire automatique et cartes moins précis)'
                   Values = @('HKLM:\SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors|DisableLocation|1') }
}

# Valeurs « chemin|nom » de tous les réglages : relevées avant, remises par l'annulation.
function Get-PrivacyBackup { @($PrivacyTweaks.Values | ForEach-Object { $_.Values } | ForEach-Object { ($_ -split '\|')[0..1] -join '|' } | Select-Object -Unique) }

# Script administrateur qui applique les réglages choisis (clés de $PrivacyTweaks).
function New-PrivacyScript([string[]]$Keys) {
    $lines = @('function Set-Pol($k, $n, $v) { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty -Path $k -Name $n -Value $v -Type DWord }')
    foreach ($k in $Keys) {
        if (-not $PrivacyTweaks.Contains($k)) { throw "Réglage de confidentialité inconnu : $k" }
        $lines += "Write-Host $(ConvertTo-PsLiteral $PrivacyTweaks[$k].Label)"
        foreach ($v in $PrivacyTweaks[$k].Values) { $p, $n, $d = $v -split '\|'; $lines += "Set-Pol $(ConvertTo-PsLiteral $p) $(ConvertTo-PsLiteral $n) $([int]$d)" }
        if ($k -eq 'Telemetry') { $lines += 'Stop-Service DiagTrack -Force -ErrorAction SilentlyContinue' }
    }
    $lines -join "`r`n"
}
function Get-PrivacyDefaultKeys { @($PrivacyTweaks.Keys | Where-Object { $PrivacyTweaks[$_].Default }) }

function Get-PrivacyChoice {
    $choices = @(foreach ($k in $PrivacyTweaks.Keys) { [pscustomobject]@{ Key = $k; Label = $PrivacyTweaks[$k].Label; Detail = $PrivacyTweaks[$k].Detail; Checked = $PrivacyTweaks[$k].Default; Enabled = $true } })
    $r = Show-ChoiceDialog 'Confidentialité' 'Stratégies pour tous les comptes. Annulables : Diagnostic › Annuler la dernière correction.' @(@{ Header = 'Réglages'; Choices = $choices })
    if (-not $r) { return $null }
    @{ Keys = @($PrivacyTweaks.Keys | Where-Object { $r[$_] }) }
}

# Applique les réglages avec un relevé d'annulation (même mécanisme que les corrections du diagnostic).
function Set-PrivacyTweaks($Prep) {
    $keys = @(if ($Prep -and $Prep.Keys) { $Prep.Keys } else { Get-PrivacyDefaultKeys })
    if (-not $keys.Count) { return 'Aucun réglage choisi' }
    $res = Get-ResultFile 'Protection'
    $body = (New-ProtectionScript 'Privacy' $DiagFixes.Privacy.Label 'Security' (Get-FixProtection 'Privacy') $res) + "`r`n" + (New-PrivacyScript $keys)
    $code = Invoke-Elevated $body
    Write-ProtectionResult $DiagFixes.Privacy.Label @(Read-ResultFile $res)
    if ($code -ne 0) { throw "Confidentialité : échec$(if ($script:ElevatedError) { " ($($script:ElevatedError))" } else { " (code $code)" })" }
    "$($keys.Count) réglage(s) · annulable (Diagnostic › Annuler la dernière correction)"
}

# --- Sauvegarde des données du client -----------------------------------------------------------------------------
# Éléments proposés : clé → libellé, détail, coché d'office.
$DataBackupParts = [ordered]@{
    Folders  = @{ Label = 'Dossiers personnels'; Default = $true; Detail = 'Bureau, Documents, Images, Vidéos, Musique, Téléchargements (fichiers seulement en ligne de OneDrive ignorés : déjà dans le cloud)' }
    Browsers = @{ Label = 'Favoris des navigateurs'; Default = $true; Detail = 'Chrome, Edge (tous les profils) et Firefox (navigateur fermé)' }
    Outlook  = @{ Label = 'Outlook'; Default = $true; Detail = 'signatures, modèles et fichiers PST (Outlook fermé)' }
    Lists    = @{ Label = 'Listes pour la réinstallation'; Default = $true; Detail = 'logiciels installés, imprimantes, lecteurs réseau' }
    Wifi     = @{ Label = 'Réseaux Wi-Fi (sans les mots de passe)'; Default = $false; Detail = 'liste et profils des réseaux connus ; mots de passe jamais copiés : à retaper sur le nouveau PC' }
}

# Copies à faire : Name (dossier dans la sauvegarde), Source, Filter (fichiers), Sub (sous-dossiers).
# $Folders : Desktop, Documents, Pictures, Videos, Music, Downloads (chemins réels, OneDrive compris).
function Get-DataBackupPlan([string]$ProfileRoot, $Folders, [string[]]$Parts) {
    $plan = New-Object System.Collections.ArrayList
    $add = { param($n, $s, $f, $sub) if ($s) { [void]$plan.Add([pscustomobject]@{ Name = $n; Source = $s.TrimEnd('\'); Filter = $f; Sub = [bool]$sub }) } }
    if ($Parts -contains 'Folders') {
        $names = [ordered]@{ Desktop = 'Bureau'; Documents = 'Documents'; Pictures = 'Images'; Videos = 'Vidéos'; Music = 'Musique'; Downloads = 'Téléchargements' }
        $seen = @{}
        foreach ($k in $names.Keys) {
            $p = "$($Folders[$k])".TrimEnd('\')
            if (-not $p -or $seen.ContainsKey($p.ToLower())) { continue }
            $seen[$p.ToLower()] = $true
            & $add $names[$k] $p '*' $true
        }
    }
    $local = "$ProfileRoot\AppData\Local"; $roaming = "$ProfileRoot\AppData\Roaming"
    if ($Parts -contains 'Browsers') {
        & $add 'Navigateurs\Chrome' "$local\Google\Chrome\User Data" 'Bookmarks' $true
        & $add 'Navigateurs\Edge' "$local\Microsoft\Edge\User Data" 'Bookmarks' $true
        & $add 'Navigateurs\Firefox' "$roaming\Mozilla\Firefox\Profiles" 'places.sqlite' $true
    }
    if ($Parts -contains 'Outlook') {
        & $add 'Outlook\Signatures' "$roaming\Microsoft\Signatures" '*' $true
        & $add 'Outlook\Modèles' "$roaming\Microsoft\Templates" '*' $true
        & $add 'Outlook\PST' "$local\Microsoft\Outlook" '*.pst' $true
    }
    $plan
}

# Dossier de destination : refusé s'il est dans le profil sauvegardé ou sur le même disque (une panne les perdrait ensemble).
function Test-BackupDestination([string]$Dest, [string]$ProfileRoot) {
    if (-not $Dest) { return 'aucun dossier choisi' }
    $d = $Dest.TrimEnd('\') + '\'; $p = $ProfileRoot.TrimEnd('\') + '\'
    if ($d.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)) { return 'le dossier est dans le profil à sauvegarder' }
    if ($Dest -match '^[A-Za-z]:' -and $ProfileRoot -match '^[A-Za-z]:' -and $Dest.Substring(0, 2) -ieq $ProfileRoot.Substring(0, 2)) { return "même disque ($($Dest.Substring(0, 2))) que les données : choisir un disque externe, une clé ou un partage réseau" }
    ''
}

# Chemins réels des dossiers du compte de la session (redirection OneDrive comprise).
function Get-UserDataFolders([string]$ProfileRoot) {
    $same = $ProfileRoot -ieq [Environment]::GetFolderPath('UserProfile').TrimEnd('\')
    $f = @{}
    if ($same) {
        $f.Desktop = [Environment]::GetFolderPath('Desktop'); $f.Documents = [Environment]::GetFolderPath('MyDocuments')
        $f.Pictures = [Environment]::GetFolderPath('MyPictures'); $f.Videos = [Environment]::GetFolderPath('MyVideos'); $f.Music = [Environment]::GetFolderPath('MyMusic')
        $dl = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
        $f.Downloads = if ($dl) { [Environment]::ExpandEnvironmentVariables($dl) } else { "$ProfileRoot\Downloads" }
    }
    else { foreach ($k in 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music', 'Downloads') { $f[$k] = "$ProfileRoot\$k" } }
    $f
}

function Select-XFolder([string]$Description) {
    if ($SelfTest) { return $null }
    Add-Type -AssemblyName System.Windows.Forms
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = $Description; $d.ShowNewFolderButton = $true
    try { if ($d.ShowDialog() -eq 'OK') { $d.SelectedPath } } finally { $d.Dispose() }
}

function Get-DataBackupChoice {
    $choices = @(foreach ($k in $DataBackupParts.Keys) { [pscustomobject]@{ Key = $k; Label = $DataBackupParts[$k].Label; Detail = $DataBackupParts[$k].Detail; Checked = $DataBackupParts[$k].Default; Enabled = $true } })
    $r = Show-ChoiceDialog 'Sauvegarde des données' "Copie des données du compte de la session ouverte. Le dossier de destination est demandé ensuite." @(@{ Header = 'À sauvegarder'; Choices = $choices })
    if (-not $r) { return $null }
    $parts = @($DataBackupParts.Keys | Where-Object { $r[$_] })
    if (-not $parts.Count) { return $null }
    $root = Get-ProfileRoot
    while ($true) {
        $dest = Select-XFolder 'Dossier où copier la sauvegarde (disque externe, clé ou partage réseau)'
        if (-not $dest) { return $null }
        $why = Test-BackupDestination $dest $root
        if (-not $why) { break }
        [void](Show-XMessage "Dossier refusé : $why." 'XPhare · Sauvegarde des données' 'OK' 'Warning')
    }
    @{ Parts = $parts; Dest = $dest }
}

# Script de la sauvegarde (suivi dans « En cours ») : place libre vérifiée, robocopy par élément, listes, résumé.
function New-DataBackupScript($Plan, [string[]]$Parts, [string]$Target) {
    $lit = { param($s) ConvertTo-PsLiteral $s }
    $n = @($Plan).Count + $(if ($Parts -contains 'Lists') { 1 } else { 0 }) + $(if ($Parts -contains 'Wifi') { 1 } else { 0 })
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("`$t = $(& $lit $Target); New-Item -ItemType Directory -Path `$t -Force | Out-Null; `$fails = @(); `$log = Join-Path `$t 'Sauvegarde_robocopy.log'")
    # Taille estimée avec le même filtre que la copie (favoris seuls, PST seuls…), pas tout le dossier source.
    [void]$lines.Add('$size = 0')
    foreach ($p in @($Plan)) {
        [void]$lines.Add("if (Test-Path -LiteralPath $(& $lit $p.Source)) { `$size += (Get-ChildItem -LiteralPath $(& $lit $p.Source) -Filter $(& $lit $p.Filter) -Recurse:`$$([bool]$p.Sub) -File -Force -ErrorAction SilentlyContinue | Where-Object { -not (`$_.Attributes -band 0x401000) } | Measure-Object Length -Sum).Sum }")
    }
    [void]$lines.Add('if ($t -match ''^[A-Za-z]:'') { $free = ([IO.DriveInfo]$t.Substring(0, 2)).AvailableFreeSpace; if ($size -gt $free) { throw ("Place insuffisante : {0:N1} Go à copier, {1:N1} Go libres" -f ($size / 1GB), ($free / 1GB)) } }')
    [void]$lines.Add('Write-Host ("{0:N1} Go à copier" -f ($size / 1GB))')
    $i = 0
    foreach ($p in @($Plan)) {
        $i++
        [void]$lines.Add("Write-Host $(& $lit "$i/$n $($p.Name)")")
        [void]$lines.Add("if (Test-Path -LiteralPath $(& $lit $p.Source)) { & robocopy.exe $(& $lit $p.Source) (Join-Path `$t $(& $lit $p.Name)) $(& $lit $p.Filter) $(if ($p.Sub) { '/S' }) /COPY:DAT /DCOPY:T /R:1 /W:1 /XJ /XA:O /MT:8 /NP /NFL /NDL /XF desktop.ini thumbs.db '~`$*' /LOG+:`$log | Out-Null; if (`$LASTEXITCODE -ge 8) { `$fails += $(& $lit $p.Name) } }")
    }
    if ($Parts -contains 'Lists') {
        $i++
        [void]$lines.Add("Write-Host $(& $lit "$i/$n Listes pour la réinstallation")")
        [void]$lines.Add('$k = ''HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'', ''HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'', ''HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*''')
        [void]$lines.Add('Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent } | Sort-Object DisplayName -Unique | Select-Object DisplayName, DisplayVersion, Publisher | Export-Csv (Join-Path $t ''Logiciels.csv'') -NoTypeInformation -Encoding UTF8 -Delimiter '';''')
        [void]$lines.Add('Get-Printer -ErrorAction SilentlyContinue | Select-Object Name, DriverName, PortName, Shared | Export-Csv (Join-Path $t ''Imprimantes.csv'') -NoTypeInformation -Encoding UTF8 -Delimiter '';''')
        [void]$lines.Add('Get-SmbMapping -ErrorAction SilentlyContinue | Select-Object LocalPath, RemotePath | Export-Csv (Join-Path $t ''Lecteurs_reseau.csv'') -NoTypeInformation -Encoding UTF8 -Delimiter '';''')
    }
    if ($Parts -contains 'Wifi') {
        $i++
        [void]$lines.Add("Write-Host $(& $lit "$i/$n Réseaux Wi-Fi")")
        # Profils exportés sans key=clear, puis clé (chiffrée pour ce poste) retirée : aucun mot de passe sur la sauvegarde.
        [void]$lines.Add('$w = Join-Path $t ''Wi-Fi''; New-Item -ItemType Directory -Path $w -Force | Out-Null; & netsh.exe wlan export profile folder="$w" | Out-Null')
        [void]$lines.Add('$names = foreach ($x in @(Get-ChildItem -LiteralPath $w -Filter *.xml -File)) { $c = [IO.File]::ReadAllText($x.FullName); [IO.File]::WriteAllText($x.FullName, ($c -replace ''(?s)\s*<sharedKey>.*?</sharedKey>'', ''''), (New-Object Text.UTF8Encoding $false)); try { ([xml]$c).WLANProfile.name } catch { $x.BaseName } }')
        [void]$lines.Add('Set-Content -LiteralPath (Join-Path $w ''Reseaux_WiFi.txt'') -Encoding UTF8 -Value (@(''Réseaux Wi-Fi connus de ce poste (sans mot de passe : le retaper sur le nouveau PC ; ou netsh wlan add profile filename="fichier.xml" puis saisir le mot de passe)'', '''') + @($names))')
    }
    [void]$lines.Add('$done = (Get-ChildItem -LiteralPath $t -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum)')
    [void]$lines.Add('Set-Content -LiteralPath (Join-Path $t ''Sauvegarde.txt'') -Encoding UTF8 -Value @("Sauvegarde de $env:COMPUTERNAME du $(Get-Date -Format ''dd/MM/yyyy HH:mm'')", ("{0} fichier(s), {1:N1} Go" -f $done.Count, ($done.Sum / 1GB)), $(if ($fails.Count) { "Incomplet : $($fails -join '', '') (voir Sauvegarde_robocopy.log)" } else { ''Complète'' }))')
    [void]$lines.Add('if ($fails.Count) { throw "Copie incomplète : $($fails -join '', '') (fichiers ouverts ou refusés, voir Sauvegarde_robocopy.log)" }')
    [void]$lines.Add('Write-Host ("{0} fichier(s), {1:N1} Go copiés" -f $done.Count, ($done.Sum / 1GB))')
    $lines -join "`r`n"
}

# Lance la sauvegarde : compte de la session sans élévation ; profil d'un autre compte : en administrateur (/B).
function Invoke-DataBackup($Prep) {
    if (-not $Prep -or -not $Prep.Dest) { throw 'Aucun dossier de destination choisi' }
    $root = Get-ProfileRoot
    $why = Test-BackupDestination $Prep.Dest $root
    if ($why) { throw "Dossier refusé : $why" }
    $plan = @(Get-DataBackupPlan $root (Get-UserDataFolders $root) $Prep.Parts)
    $target = Join-Path $Prep.Dest ('Sauvegarde_{0}_{1}_{2:yyyyMMdd-HHmm}' -f $env:COMPUTERNAME, (Split-Path -Leaf $root), (Get-Date))
    Write-Log "  Sauvegarde de $root vers $target"
    $other = $root -ine [Environment]::GetFolderPath('UserProfile').TrimEnd('\')
    $text = New-DataBackupScript $plan $Prep.Parts $target
    $steps = @($plan | ForEach-Object Name) + @(if ($Prep.Parts -contains 'Lists') { 'Listes' }) + @(if ($Prep.Parts -contains 'Wifi') { 'Wi-Fi' })
    $code = if ($other) { Invoke-Elevated ($text -replace '/COPY:DAT', '/B /COPY:DAT') -Follow -Plan $steps } else { Invoke-Elevated $text -Follow -Plan $steps -NoElevate }
    if ($code -ne 0) { throw "Sauvegarde : $(if ($script:ElevatedError) { $script:ElevatedError } else { "code $code" })" }
    $summary = Join-Path $target 'Sauvegarde.txt'
    "Sauvegarde dans $target$(if (Test-Path -LiteralPath $summary) { ' · ' + (@(Get-Content -LiteralPath $summary -Encoding UTF8)[1]) })"
}

# Depuis le diagnostic (thème Windows et sauvegarde) : choix puis sauvegarde tout de suite.
function Start-DataBackup {
    if ((Test-AuditBlocked 'la sauvegarde') -or (Test-RunBusy)) { return }
    $prep = Get-DataBackupChoice
    if (-not $prep) { return }
    Write-Log 'Diagnostic · sauvegarde des données du client'
    Invoke-QueuedAction 'Sauvegarde des données' {
        param($prep)
        $msg = Invoke-DataBackup $prep
        Start-Process explorer.exe "`"$($prep.Dest)`""
        $msg
    } $prep
}

# --- Récupération de fichiers effacés (Windows File Recovery, Microsoft) ----------------------------------------
$RecoveryTypes = [ordered]@{
    Office = @{ Label = 'Documents (Word, Excel, PowerPoint, PDF)'; Default = $true; Filters = '*.docx', '*.doc', '*.xlsx', '*.xls', '*.pptx', '*.ppt', '*.pdf', '*.odt', '*.ods' }
    Photos = @{ Label = 'Photos'; Default = $true; Filters = '*.jpg', '*.jpeg', '*.png', '*.heic', '*.gif', '*.bmp', '*.tif' }
    Videos = @{ Label = 'Vidéos'; Default = $false; Filters = '*.mp4', '*.mov', '*.avi', '*.mkv' }
    Mail   = @{ Label = 'Fichiers Outlook (PST)'; Default = $false; Filters = @('*.pst') }
    Zip    = @{ Label = 'Archives (ZIP, 7z)'; Default = $false; Filters = '*.zip', '*.7z', '*.rar' }
}

# Arguments de winfr : lecteur source, dossier de destination (autre lecteur), mode, filtres.
function Get-WinfrArguments([string]$Source, [string]$Dest, [string[]]$Types, [switch]$Extensive) {
    if ($Source -notmatch '^[A-Za-z]:?$') { throw "Lecteur source invalide : $Source" }
    $src = $Source.Substring(0, 1).ToUpper() + ':'
    if ($Dest -match '^[A-Za-z]:' -and $Dest.Substring(0, 1) -ieq $src.Substring(0, 1)) { throw 'La destination doit être sur un autre lecteur que les fichiers effacés' }
    $filters = @(foreach ($t in $Types) { if (-not $RecoveryTypes.Contains($t)) { throw "Type inconnu : $t" }; $RecoveryTypes[$t].Filters })
    if (-not $filters.Count) { throw 'Aucun type de fichier choisi' }
    (@($src, (ConvertTo-PsLiteral $Dest.TrimEnd('\')), $(if ($Extensive) { '/extensive' } else { '/regular' })) + @($filters | ForEach-Object { "/n $_" })) -join ' '
}

function Start-FileRecovery {
    if ((Test-AuditBlocked 'la récupération de fichiers') -or (Test-RunBusy)) { return }
    $types = @(foreach ($k in $RecoveryTypes.Keys) { [pscustomobject]@{ Key = $k; Label = $RecoveryTypes[$k].Label; Detail = ($RecoveryTypes[$k].Filters -join ' '); Checked = $RecoveryTypes[$k].Default; Enabled = $true } })
    $mode = @([pscustomobject]@{ Key = 'Extensive'; Label = 'Recherche approfondie'; Detail = 'plus lente : fichiers effacés depuis longtemps, disque formaté, clé USB ou carte mémoire'; Checked = $false; Enabled = $true })
    $r = Show-ChoiceDialog 'Récupérer des fichiers effacés' "Windows File Recovery (Microsoft). Ne plus rien enregistrer sur le disque concerné : chaque écriture peut écraser un fichier effacé." @(
        @{ Header = 'Fichiers à rechercher'; Choices = $types }, @{ Header = 'Mode'; Choices = $mode })
    if (-not $r) { return }
    $vols = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and "$($_.DriveType)" -in 'Fixed', 'Removable' } | Sort-Object DriveLetter)
    $src = if ($vols.Count -eq 1) { "$($vols[0].DriveLetter):" } else { Show-XInput "Lecteur où étaient les fichiers effacés ($(($vols | ForEach-Object { "$($_.DriveLetter):" }) -join ', ')) :" 'XPhare · Récupération' 'C:' }
    if (-not $src) { return }
    $dest = Select-XFolder 'Dossier où copier les fichiers retrouvés (sur un AUTRE lecteur, par exemple une clé USB)'
    if (-not $dest) { return }
    try { $wfArgs = Get-WinfrArguments $src $dest @($RecoveryTypes.Keys | Where-Object { $r[$_] }) -Extensive:([bool]$r.Extensive) }
    catch { [void](Show-XMessage $_.Exception.Message 'XPhare · Récupération' 'OK' 'Warning'); return }
    Write-Log "Diagnostic · récupération de fichiers : winfr $wfArgs"
    $text = @"
`$wf = Get-Command winfr.exe -ErrorAction SilentlyContinue
if (-not `$wf) {
    Write-Host 'Installation de Windows File Recovery (Microsoft Store)…'
    `$wg = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not `$wg) { throw 'winget absent : installer « Windows File Recovery » depuis le Microsoft Store' }
    & `$wg.Source install --id 9N26S50LN705 --source msstore --accept-package-agreements --accept-source-agreements --disable-interactivity
    `$wf = Get-Command winfr.exe -ErrorAction SilentlyContinue
    if (-not `$wf) { `$x = Join-Path `$env:LOCALAPPDATA 'Microsoft\WindowsApps\winfr.exe'; if (Test-Path -LiteralPath `$x) { `$wf = Get-Item -LiteralPath `$x } }
    if (-not `$wf) { throw 'Windows File Recovery non installé : l''installer depuis le Microsoft Store puis relancer' }
}
Write-Host ''; Write-Host 'Répondre « y » pour lancer la recherche. Les fichiers retrouvés sont copiés dans un dossier « Recovery_… ».' -ForegroundColor Yellow; Write-Host ''
& `$(if (`$wf.Source) { `$wf.Source } else { `$wf.FullName }) $wfArgs
`$wfCode = `$LASTEXITCODE
Write-Host ''; Read-Host 'Terminé : appuyer sur Entrée pour fermer'
if (`$wfCode) { throw "Windows File Recovery a signalé une erreur (code `$wfCode)" }
"@
    # Seule fenêtre gardée : winfr demande une confirmation (« y ») avant de chercher. La carte suit l'attente.
    Invoke-QueuedAction 'Récupération de fichiers effacés' {
        param($d)
        if ((Invoke-Elevated $d.Text -Visible) -ne 0) { throw "$(if ($script:ElevatedError) { $script:ElevatedError } else { 'recherche interrompue' })" }
        Start-Process explorer.exe "`"$($d.Dest)`""
        'recherche terminée'
    } @{ Text = $text; Dest = $dest }
}

# --- Garantie et diagnostic matériel du constructeur ------------------------------------------------------------
# Fin de garantie enregistrée sur le poste par l'outil du constructeur (Dell Command | Monitor), sinon $null.
function Get-LocalWarranty {
    try {
        $w = @(Get-CimInstance -Namespace 'root\dcim\sysman' -ClassName DCIM_AssetWarrantyInformation -ErrorAction Stop | Where-Object WarrantyEndDate)
        if ($w.Count) { return [pscustomobject]@{ End = ($w | ForEach-Object { [datetime]$_.WarrantyEndDate } | Sort-Object -Descending | Select-Object -First 1); Source = 'Dell Command | Monitor' } }
    } catch { }
    $null
}

# Ligne du thème Matériel : terminée ou bientôt terminée (moins de 60 jours) = à vérifier.
function Format-WarrantyRow($Warranty, [datetime]$Now = (Get-Date)) {
    if (-not $Warranty -or -not $Warranty.End) { return $null }
    $end = [datetime]$Warranty.End
    $days = [int][Math]::Floor(($end.Date - $Now.Date).TotalDays)
    $state = if ($days -lt 60) { 'warn' } else { 'ok' }
    $text = if ($days -lt 0) { 'terminée le {0:dd/MM/yyyy}' -f $end } elseif ($days -lt 60) { 'se termine le {0:dd/MM/yyyy} (dans {1} jours)' -f $end, $days } else { 'jusqu''au {0:dd/MM/yyyy}' -f $end }
    [pscustomobject]@{ Label = 'Garantie du constructeur'; State = $state; Detail = "$text · $($Warranty.Source)" }
}

# Diagnostic matériel intégré au micrologiciel, par constructeur : touche au démarrage, ou $null (aucun connu).
function Get-BootDiagnosticHint([string]$Maker) {
    switch -Regex ($Maker) {
        'Dell'          { return 'Au démarrage, appuyer plusieurs fois sur F12, puis choisir « Diagnostics » : tests de la mémoire, des disques, de la carte mère, de l''écran et des ventilateurs (SupportAssist / ePSA).' }
        '^(HP|Hewlett)' { return 'Au démarrage, appuyer plusieurs fois sur Échap, puis F2 : « HP PC Hardware Diagnostics UEFI » › Tests système › Test rapide (ou complet).' }
        'Lenovo'        { return 'Au démarrage, appuyer plusieurs fois sur F10 (ThinkPad, ThinkCentre, ThinkBook récents) : « Lenovo Diagnostics », tests rapides des composants.' }
        'Microsoft'     { return 'Surface : lancer l''application « Surface Diagnostic Toolkit » depuis le Microsoft Store (pas de test au démarrage).' }
        default         { return $null }
    }
}

function Show-BootDiagnostic {
    $hint = Get-BootDiagnosticHint $PcMaker
    if (-not $hint) {
        [void](Show-XMessage "Pas de diagnostic matériel intégré connu pour ce constructeur ($PcMaker).`n`nÀ la place : « Test de la mémoire au redémarrage » (thème Stabilité), l'état des disques et de la batterie (thème Matériel)." 'XPhare · Diagnostic matériel' 'OK' 'Information')
        return
    }
    if ($PcMaker -match 'Microsoft') { [void](Show-XMessage $hint 'XPhare · Diagnostic matériel' 'OK' 'Information'); return }
    if ((Show-XMessage "$hint`n`nRedémarrer maintenant pour lancer le diagnostic ? (enregistrer les documents ouverts avant)" 'XPhare · Diagnostic matériel' 'YesNo' 'Question') -ne 'Yes') { return }
    Write-Log "Diagnostic · redémarrage pour le diagnostic matériel du constructeur ($PcMaker)"
    & shutdown.exe /r /t 15 /c 'XPhare : redémarrage pour le diagnostic matériel du constructeur'
}

# Garantie : date enregistrée sur le poste, sinon page du constructeur (n° de série copié pour le coller).
function Open-Warranty {
    $serial = "$((Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SerialNumber)".Trim() -replace '(?i)^\s*(to be filled.*|default string|system serial number|not (specified|available|applicable)|none|n/?a|0+)\s*$', ''
    $local = Get-LocalWarranty
    if ($local) { [void](Show-XMessage "Garantie $((Format-WarrantyRow $local).Detail)`nN° de série : $serial" 'XPhare · Garantie' 'OK' 'Information'); return }
    $url = Get-WarrantyUrl $PcMaker $serial
    if ($serial) { try { Set-Clipboard -Value $serial } catch { } }
    if (-not $url) { [void](Show-XMessage "Pas de page de garantie connue pour $PcMaker.`nN° de série : $(if ($serial) { "$serial (copié)" } else { 'illisible' })" 'XPhare · Garantie' 'OK' 'Information'); return }
    Start-Process $url
    Show-Toast "Page de garantie ouverte · n° de série $serial copié (Ctrl+V)" 'info'
}

# --- Éléments du panier (Configuration Windows) -------------------------------------------------------------------
$SystemGroups['Confidentialité'] = 'E72E'
$SystemActions['DataBackup'] = @{ Name = 'Sauvegarder les données du client'; Group = 'Poste'; Script = $null; Check = $null
                                  Desc = 'Dossiers personnels, favoris, Outlook, listes pour la réinstallation · destination et contenu demandés au clic sur LANCER' }
$SystemActions['Privacy'] = @{ Name = 'Réglages de confidentialité'; Group = 'Confidentialité'; Script = $null
                               Desc = 'Télémétrie, publicité, historique d''activités, Copilot… tous les comptes · choix au clic sur LANCER · annulable'
                               Check = { (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -ErrorAction SilentlyContinue).AllowTelemetry -eq 0 -and (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' -ErrorAction SilentlyContinue).DisabledByGroupPolicy -eq 1 } }
$SystemActions['WmiRepair'] = @{ Name = 'Réparer WMI'; Group = 'Nettoyage et réparation'; Script = $WmiRepairScript; Check = $null
                                 Desc = 'Dépôt WMI vérifié, récupéré ou réinitialisé · pour les inventaires, scripts et logiciels qui ne lisent plus le système' }
#endregion
