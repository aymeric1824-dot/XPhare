# Utilitaires (suite de 030) : lancement et suivi des installations, scripts, actions système, élévation administrateur.
# Scripts suivis : une tâche est « figée » sans nouvelle ligne de suivi depuis $FollowStallMinutes ET sans activité
# (processeur, disque) de ses processus ni des installateurs de Windows (Windows Update installe dans ses propres
# services, pas dans le script) depuis $StallMinutes.
$FollowStallMinutes = 15
function Get-SystemInstallerPids { @((Get-ProcessSnapshot).List | Where-Object { $_.Name -match '^(TiWorker|TrustedInstaller|msiexec|MoUsoCoreWorker|DismHost|wuauclt)\.exe$' } | ForEach-Object { [int]$_.ProcessId }) }

# Lance un processus et attend sa fin sans figer l'interface.
# -TrackChildren : attend aussi les processus lancés par lui (installateurs web, bootstrappers).
# -FollowFile : fichier de suivi d'un script administrateur, relu pendant l'attente (Read-FollowFile).
function Start-AndWait {
    param([string]$FilePath, [string]$Arguments, [switch]$Hidden, [switch]$Elevate, [string]$WorkingDirectory, [switch]$TrackChildren, [string]$FollowFile)
    $params = @{ FilePath = $FilePath; PassThru = $true }
    if ($Arguments) { $params.ArgumentList = $Arguments }
    if ($Hidden) { $params.WindowStyle = 'Hidden' }
    if ($Elevate -and -not $IsAdmin) { $params.Verb = 'RunAs' }
    # Dossier de travail échappé : Start-Process (PowerShell 5.1) le lit comme un motif, un dossier « Pilotes [HP] »
    # faisait échouer le lancement (« Impossible de trouver le fichier spécifié »).
    if ($WorkingDirectory) { $params.WorkingDirectory = [Management.Automation.WildcardPattern]::Escape($WorkingDirectory) }
    # Nom seul (« MsiExec.exe ») présent dans le dossier courant (System32 en administrateur) : Split-Path renvoyait
    # un dossier vide et Start-Process refusait de lancer (désinstallation de HP Wolf Security en échec).
    elseif (Test-Path -LiteralPath $FilePath -PathType Leaf) {
        $dir = Split-Path -Parent ((Resolve-Path -LiteralPath $FilePath).ProviderPath)
        if ($dir) { $params.WorkingDirectory = [Management.Automation.WildcardPattern]::Escape($dir) }
    }
    # Script administrateur de l'outil : lancé par la session administrateur (une seule autorisation pour la séance),
    # ouverte ici à la première demande faite depuis la fenêtre.
    $agentId = $null
    if ($Elevate -and -not $IsAdmin -and $FilePath -eq 'powershell.exe' -and $Arguments -match $AdminAgentArgs) {
        if (-not (Test-AdminAgent) -and $Window -and $Window.Dispatcher.CheckAccess()) { [void](Start-AdminAgent) }
        $agentId = Start-AgentProcess $Arguments ([bool]$Hidden)
    }
    if ($agentId) { $p = New-AgentProcessHandle $agentId }
    else {
        $p = Start-Process @params
        $null = $p.Handle   # nécessaire pour récupérer ExitCode
    }
    $tracked = New-Object 'System.Collections.Generic.HashSet[int]'
    $lastScan = [datetime]::MinValue
    $stall = @{ Checked = Get-Date; Since = Get-Date; Last = $null; Warned = $false }
    $stallName = if ($script:CurrentItemName) { $script:CurrentItemName } else { Split-Path -Leaf $FilePath }
    $follow = if ($FollowFile) { New-FollowState $FollowFile }
    if ($follow) { $follow.LastNew = Get-Date }
    $watch = $TrackChildren -or $follow
    $stall.Flagged = $false
    # Carte « En cours » orange (et message pour un script suivi) quand la tâche ne donne plus signe de vie.
    $flagStall = {
        $now = [bool]$stall.Warned -and (-not $follow -or ((Get-Date) - $follow.LastNew).TotalMinutes -ge $FollowStallMinutes)
        if ($now -eq $stall.Flagged) { return }
        $stall.Flagged = $now
        if ($now -and $follow) {
            Write-Log "  Aucun signe d'activité depuis $FollowStallMinutes min ($stallName) : vérifier, ou l'arrêter depuis « En cours »." 'WARN'
            Show-Toast "$stallName : plus d'activité depuis $FollowStallMinutes min" 'warn'
        }
        if ($follow) { $follow.Data.Stalled = $now; $follow.Data.StalledSince = $(if ($now) { $stall.Since }); Send-FollowData $follow }
        else { Send-Progress @{ Plan = @(); Step = 0; Total = 0; StepText = ''; Detail = ''; Lines = @(); Stalled = $now; StalledSince = $(if ($now) { $stall.Since }) } }
    }
    $stopped = $false
    while (-not $p.HasExited) {
        # Fenêtre entièrement réactive pendant l'attente (avant : rafraîchie par à-coups, 5 fois par seconde).
        # Files parallèles du panier (autre fil, sans fenêtre) : simple pause.
        if ($Window -and $Window.Dispatcher.CheckAccess()) { Wait-Ui @{ P = $p; T = (Get-Date).AddMilliseconds(200) } { param($s) $s.P.HasExited -or (Get-Date) -ge $s.T } }
        else { Update-UI; Start-Sleep -Milliseconds 200 }
        if ($follow -and ((Get-Date) - $follow.Read).TotalMilliseconds -ge 800) { Read-FollowFile $follow }
        if ($watch -and ((Get-Date) - $lastScan).TotalSeconds -ge 1.5) {
            foreach ($c in Get-ChildPids (@($p.Id) + @($tracked))) { [void]$tracked.Add($c) }
            $lastScan = Get-Date
        }
        if ($TrackChildren) { Test-Stall $stall (@($p.Id) + @($tracked)) $stallName }
        elseif ($follow -and ((Get-Date) - $stall.Checked).TotalSeconds -ge 15) { Test-Stall $stall (@($p.Id) + @($tracked) + @(Get-SystemInstallerPids)) $stallName -Quiet }
        if ($watch) { & $flagStall }
        if (Test-StopRequested) { $stopped = $true; Stop-ProcessTree (@($p.Id) + @($tracked)); break }
    }
    if (-not $stopped) { $code = $p.ExitCode }
    if ($follow) { Read-FollowFile $follow }
    if ($TrackChildren -and -not $stopped) {
        # Évalué dans Wait-WithSkip : $rootId et $tracked sont lus par portée dynamique.
        $rootId = $p.Id
        $busy = {
            foreach ($c in Get-ChildPids (@($rootId) + @($tracked))) { [void]$tracked.Add($c) }
            $alive = @(Get-AlivePids @($tracked))
            if ($alive.Count) { Test-Stall $stall $alive $stallName; & $flagStall }
            if ($alive.Count -and (Test-StopRequested)) { Stop-ProcessTree $alive; return $false }
            $alive.Count -gt 0
        }
        Wait-WithSkip $busy "L'installateur a lancé d'autres processus : attente de leur fin…"
        if (Test-StopRequested) { $stopped = $true }
    }
    if ($stopped) {
        Write-Log "  Arrêté par le technicien ($stallName) : processus fermés." 'WARN'
        throw "Arrêté par le technicien depuis « En cours » (tâche fermée de force avant la fin)"
    }
    return $code
}

function Invoke-Setup {
    param([string]$Path, [string]$Arguments)
    Wait-WithSkip { Test-MsiBusy } 'Windows Installer est occupé par une autre installation : attente…'
    Write-Log "  Lancement de $(Split-Path -Leaf $Path)"
    # MSI : pas de redémarrage imposé au milieu du panier (code 3010, le redémarrage est proposé à la fin).
    $launch = { if ($Path -like '*.msi') { Start-AndWait 'msiexec.exe' "/i `"$Path`" /norestart" -TrackChildren } else { Start-AndWait $Path $Arguments -TrackChildren } }
    $code = & $launch
    # 1618 : une autre installation a démarré entre-temps (Windows Update, autre file) : attente puis un nouvel essai.
    if ($code -eq 1618) {
        Write-Log '  Une autre installation était en cours (code 1618) : attente puis nouvel essai.' 'WARN'
        for ($i = 0; $i -lt 25; $i++) { Update-UI; Start-Sleep -Milliseconds 200 }   # 5 s sans figer la fenêtre
        Wait-WithSkip { Test-MsiBusy } 'Windows Installer est occupé par une autre installation : attente…'
        $code = & $launch
    }
    switch ($code) {
        0       { 'Terminé' }
        3010    { 'Terminé (redémarrage requis)' }
        1641    { 'Terminé (redémarrage lancé par l''installateur)' }
        1602    { throw 'Installation annulée par l''utilisateur' }
        1223    { throw 'Installation annulée par l''utilisateur' }
        1618    { throw 'Une autre installation est déjà en cours (code 1618)' }
        default { throw "Code de sortie $code" }
    }
}

# Analyse des coupures Bureau à distance, intégrée à l'outil (module 032, boutons des vues Poste et Serveur). Sur un
# poste : mode poste (aucune question, lecture seule, fenêtre masquée), rapport copié sur la clé avec les fiches.
# Nom du fichier temporaire du script ; un ancien XPhare_AnalyseRDS.ps1 resté à côté de l'outil est signalé, inutile.
$RdsScriptName = 'XPhare_AnalyseRDS.ps1'
$RdsTileName = 'Analyse des coupures Bureau à distance'
$RdsReportDir = Join-Path $WorkDir 'RDS'

# Fichier déposé aussi dans <dossier de l'outil>\<Sous-dossier>, et sur la clé de l'outil si elle est branchée
# (outil lancé depuis C:\Utilitaires). Renvoie les copies faites.
function Copy-ToToolFolders([string]$File, [string]$SubDir) {
    $done = @()
    foreach ($base in @(@($RootPath) + @(Get-KeyFicheDirs | ForEach-Object { Split-Path -Parent $_ })) | Select-Object -Unique) {
        $dst = Join-Path $base $SubDir
        try { New-Item -ItemType Directory -Path $dst -Force -ErrorAction Stop | Out-Null; Copy-Item -LiteralPath $File -Destination $dst -Force -ErrorAction Stop; $done += Join-Path $dst (Split-Path -Leaf $File) }
        catch { Write-Log "  $(Split-Path -Leaf $File) non copié dans $dst : $($_.Exception.Message)" 'WARN' }
    }
    $done
}

function Invoke-RdsPosteAnalysis([string]$Path) {
    if ((Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).ProductType -ne 1) {
        throw "Serveur : bouton « Coupures Bureau à distance » de la vue Serveur, pour choisir le compte à analyser"
    }
    $since = (Get-Date).AddSeconds(-5)
    $code = Start-AndWait 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -File `"$Path`" -Poste -SansOuvrir" -WorkingDirectory (Split-Path -LiteralPath $Path) -Hidden
    if ($code -ne 0) { throw "Code de sortie $code" }
    $rep = Get-ChildItem -LiteralPath $RdsReportDir -Filter '*.html' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $rep) { throw "Analyse terminée sans rapport (dossier $RdsReportDir)" }
    $copies = @(Copy-ToToolFolders $rep.FullName 'RDS')
    Write-Log "  Rapport Bureau à distance : $($rep.FullName)$(if ($copies.Count) { " · copié dans $($copies -join ' · ')" })"
    "Rapport : $($rep.Name)$(if ($copies.Count) { ' · copié dans le dossier RDS de l''outil' })"
}

# .ps1 sans blocage par la stratégie d'exécution ; .cmd/.bat via cmd. Exécutés depuis leur dossier.
function Invoke-Script([string]$Path) {
    Write-Log "  Exécution de $(Split-Path -Leaf $Path)"
    $dir = Split-Path -LiteralPath $Path
    if ($Path -like '*.ps1') { $code = Start-AndWait 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -File `"$Path`"" -WorkingDirectory $dir }
    else { $code = Start-AndWait 'cmd.exe' "/c `"`"$Path`"`"" -WorkingDirectory $dir }
    if ($code -ne 0) { throw "Code de sortie $code" }
    'Terminé'
}

function Invoke-SystemAction([string]$Id) {
    $action = $SystemActions[$Id]
    $cmdText = $action.Script
    if ($Id -eq 'Rdp' -and $IsHomeEdition) { throw "Windows Famille ne permet pas de recevoir des connexions Bureau à distance" }
    if ($action.User -and $script:OtherAccount) { Write-Log "  Attention : réglage appliqué au compte $env:USERNAME, pas à $($script:OtherAccount)" 'WARN' }
    # Réponses recueillies au lancement (Initialize-SystemChoices).
    $prep = if ($script:Prepared) { $script:Prepared[$Id] }
    switch ($Id) {
        'Taskbar'   { return Set-TaskbarConfig $prep }
        'Domain'    { return Join-PosteDomain $prep }
        'Bloat'     { return Remove-BloatApps $prep }
        'Repair'    { return Repair-System }
        'CleanTemp' { return Clear-TempFiles }
        'Update'    { return Install-WindowsUpdates $(if ($prep) { $prep } else { 'Std' }) }
        'OemUpdate' { return Install-OemUpdates }
        'StartMenu' { return Set-StartMenu $prep }
        'DefaultApps' { return Set-DefaultApps $prep }
        'AdsNewUsers' { return Set-AdFreeNewUsers }
        'AppsUpdate' { return Install-AppUpdates }
        'Uninstall' { return Remove-Programs $prep }
        'Browsers'  { return Set-BrowserPolicies $prep }
        'Privacy'   { return Set-PrivacyTweaks $prep }
        'DataBackup' { return Invoke-DataBackup $prep }
        'LocalUser' { return New-ClientAccount $prep }
        'OldProfiles' { return Remove-OldProfiles $prep }
        'ServerFeatures' { return Set-ServerFeatures $prep }
        'ServerServices' { return Set-ServerServices $prep }
        'AdNewUser' { return New-DomainUser $prep }
        'AdResetPassword' { return Set-DomainPassword $prep }
        'AdUnlock' { return Unlock-DomainAccounts $prep }
        'AdEnable' { return Set-DomainAccountsState $prep }
        'Rename'    {
            if ($script:Prepared.ContainsKey('Domain')) { return "Renommage en $prep : effectué à l'étape « Joindre un domaine »" }
            return Invoke-Rename $prep
        }
    }
    if ($cmdText -is [scriptblock]) { & $cmdText; return 'Terminé' }
    $code = Invoke-Elevated $cmdText
    if ($code -ne 0) { throw "Échec (code $code)" }
    'Terminé'
}

# Script PowerShell dans un processus élevé. Code de sortie : celui du script (exit n), 1 sur erreur.
# -Visible : fenêtre affichée (progression longue, saisie d'identifiants).
# L'erreur éventuelle est écrite dans un fichier relu ici : $script:ElevatedError + journal (la fenêtre se ferme aussitôt).
# -Follow : pas de fenêtre ; le script écrit son avancement dans un fichier, affiché dans le panneau « En cours »
# de l'outil (étapes de -Plan, « n/total  texte » écrit par Write-Host, détail). Ce fichier reste ensuite dans le
# dossier des journaux ($script:ElevatedDetail) : c'est le détail que montrait la fenêtre.
# Début du script suivi : Write-Host remplacé (la console est cachée), XLine pour la sortie d'un programme (winget).
$FollowPreamble = @'
$XEnc = New-Object Text.UTF8Encoding $false
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
function XOut([string]$K, [string]$T) { try { [IO.File]::AppendAllText($XFollow, "$K|$T`r`n", $XEnc) } catch {} }
function XLine($o) {
    $t = "$o"; $i = $t.LastIndexOf([char]13); if ($i -ge 0) { $t = $t.Substring($i + 1) }
    $t = (($t -replace '[\x00-\x1F]', '') -replace '[▀-▟■□]+', ' ' -replace '\s{2,}', ' ').Trim()
    if ($t -match '[\p{L}\d]{2}') { XOut 'L' $t }
}
function Write-Host {
    param([Parameter(Position = 0, ValueFromRemainingArguments = $true)]$Object, [switch]$NoNewline, $ForegroundColor, $BackgroundColor, $Separator)
    $t = ("$Object" -replace '\s+', ' ').Trim()
    if (-not $t) { return }
    if ($t -match '^(\d+)/(\d+) (.+)$') { XOut 'S' "$($Matches[1])|$($Matches[2])|$($Matches[3])" } else { XOut 'L' $t }
}
'@

# Script pour -EncodedCommand. Windows refuse une ligne de commande de plus de 32 767 caractères : un long script
# (suppression des restes d'un logiciel…) est compressé, puis décompressé et exécuté par un court lanceur.
$EncodedCommandMax = 30000
# Script trop long pour la ligne de commande de Windows (32 767 caractères) : écrit dans un fichier, relu par une courte
# commande qui vérifie son empreinte SHA256 (fichier modifié entre-temps = refus), le supprime puis l'exécute.
# Pas de compression ni d'Invoke-Expression : Defender bloque ce motif (Trojan:Win32/Commando.B!ml).
# Modèles partagés avec la session administrateur (035), qui n'accepte que des scripts de cette forme exacte.
$ScriptBoot = '$p = #FILE#; $b = [IO.File]::ReadAllBytes($p); Remove-Item -LiteralPath $p -Force; if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($b)).Replace(''-'', '''') -ne ''#HASH#'') { exit 1 }; & ([scriptblock]::Create([Text.Encoding]::UTF8.GetString($b)))'
# Barre de progression de Invoke-WebRequest coupée : sous PowerShell 5.1 elle ralentit fortement les téléchargements.
$ElevatedWrap = '$ErrorActionPreference = ''Stop''; $ProgressPreference = ''SilentlyContinue''; try { #SCRIPT#; exit 0 } catch { Set-Content -LiteralPath #ERR# -Value $_.Exception.Message -Encoding UTF8; exit 1 }'
function New-ElevatedCommand([string]$CmdText, [string]$ErrFile) { $ElevatedWrap.Replace('#ERR#', (ConvertTo-PsLiteral $ErrFile)).Replace('#SCRIPT#', $CmdText) }
function ConvertTo-EncodedCommand([string]$Script) {
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Script))
    if ($enc.Length -le $EncodedCommandMax) { return $enc }
    $file = Join-Path $WorkDir ('Script_{0}.ps1' -f [guid]::NewGuid().ToString('N'))
    $bytes = [Text.Encoding]::UTF8.GetBytes($Script)
    [IO.File]::WriteAllBytes($file, $bytes)
    $hash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes)).Replace('-', '')
    $boot = $ScriptBoot.Replace('#HASH#', $hash).Replace('#FILE#', (ConvertTo-PsLiteral $file))
    [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($boot))
}

# -NoElevate : même suivi, dans le compte actuel (sauvegarde des données de la session ouverte).
function Invoke-Elevated([string]$CmdText, [switch]$Visible, [switch]$Follow, [string[]]$Plan, [switch]$NoElevate) {
    $errFile = Get-ResultFile 'Erreur'
    # Sans fenêtre : toujours suivi (carte « En cours » de l'action en cours, quand il y en a une).
    $follow = -not $Visible
    $followFile = $null
    # Fenêtre console affichée : fond noir et en-tête XPhare, au plus près de la charte de l'outil.
    if ($Visible) {
        $CmdText = "`$Host.UI.RawUI.BackgroundColor = 'Black'; `$Host.UI.RawUI.ForegroundColor = 'Gray'; `$Host.UI.RawUI.WindowTitle = 'XPhare'; Clear-Host; " +
                   "Write-Host ''; Write-Host '  XPhare ' -NoNewline; Write-Host ([char]0x25A0) -ForegroundColor Blue; Write-Host ''`r`n" + $CmdText
    }
    elseif ($follow) {
        $followFile = Get-ResultFile 'Suivi'
        $CmdText = "`$XFollow = $(ConvertTo-PsLiteral $followFile)`r`n$FollowPreamble`r`nXOut 'P' $(ConvertTo-PsLiteral ($Plan -join '|'))`r`n$CmdText"
    }
    $cmd = New-ElevatedCommand $CmdText $errFile
    $enc = ConvertTo-EncodedCommand $cmd
    $script:ElevatedDetail = $null
    try { $code = Start-AndWait 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" -Hidden:(-not $Visible) -Elevate:(-not $NoElevate) -FollowFile $followFile }
    finally { Save-FollowDetail $followFile }
    # Message seul, sans la position dans le script (« Au caractère Ligne:9… »), inutile au technicien.
    $script:ElevatedError = ((Read-ResultFile $errFile) -join ' ') -replace '(?s)\s*(Au caractère|At line:|At char:).*$', ''
    # 0xC000013A : fenêtre fermée, Ctrl+C, ou programme lancé dedans qui a interrompu la console.
    if (-not $script:ElevatedError -and $code -eq -1073741510) { $script:ElevatedError = 'fenêtre administrateur fermée ou interrompue avant la fin (code 0xC000013A) : la laisser ouverte jusqu''au bout, puis relancer' }
    if ($script:ElevatedError) { Write-Log "  Détail : $($script:ElevatedError)" 'ERROR' }
    $code
}

# Fichier de suivi gardé avec les journaux ($script:ElevatedDetail) : lignes « L| » et étapes, ce que montrait la fenêtre.
function Save-FollowDetail([string]$followFile) {
    if ($followFile -and (Test-Path -LiteralPath $followFile)) {
        # Détail gardé avec les journaux (lignes « L| » seulement : ce que montrait la fenêtre).
        $name = (("$script:CurrentItemName" -replace '[^\p{L}\d]+', '_').Trim('_'))
        if (-not $name) { $name = 'Administrateur' }
        $keep = Join-Path $LogDir ('Detail_{0}_{1:HHmmss}.txt' -f $name.Substring(0, [Math]::Min(40, $name.Length)), (Get-Date))
        try {
            $lines = @(Get-Content -LiteralPath $followFile -Encoding UTF8 -ErrorAction Stop | ForEach-Object { if ($_ -match '^[LS]\|(.*)$') { $Matches[1] -replace '^(\d+)\|(\d+)\|', '$1/$2  ' } })
            if ($lines.Count) { Set-Content -LiteralPath $keep -Value $lines -Encoding UTF8 -ErrorAction Stop; $script:ElevatedDetail = $keep }
        } catch {}
        Remove-Item -LiteralPath $followFile -Force -ErrorAction SilentlyContinue
    }
}

# Texte inséré dans un script : chaîne PowerShell littérale (aucune expansion). Les apostrophes sont doublées,
# y compris les typographiques, que PowerShell accepte aussi comme délimiteurs.
function ConvertTo-PsLiteral([string]$s) { "'" + ($s -replace "['‘’‚‛]", '$0$0') + "'" }

# Dossier des fichiers lus ou exécutés en administrateur (HP Image Assistant, modèle de barre des tâches,
# applications par défaut). Pas dans ProgramData\XPhare, où tout utilisateur peut créer un dossier et en rester
# propriétaire (donc en reprendre le contrôle). Son parent, ProgramData, appartient au système : un dossier
# créé à l'avance par un autre compte y est mis de côté puis recréé, avec les administrateurs pour propriétaire.
$AdminDir = Join-Path $env:ProgramData 'XPhare-Admin'
# Ancien dossier administrateur (ancien nom de l'outil, module 019) : renommé s'il appartient aux administrateurs, puis
# tâches planifiées, stratégie des applications par défaut et scripts qui citaient son chemin mis à jour. Ajouté aux
# scripts administrateur seulement tant qu'il existe.
$LegacyAdminDir = Join-Path $env:ProgramData "$($LegacyName)-Admin"
$AdminDirLegacyScript = @"
`$old = $(ConvertTo-PsLiteral $LegacyAdminDir)
`$oi = Get-Item -LiteralPath `$old -Force -ErrorAction SilentlyContinue
if (`$oi -and -not (Test-Path -LiteralPath `$adm) -and -not (`$oi.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
    (Get-Acl -LiteralPath `$old).GetOwner([Security.Principal.SecurityIdentifier]).Value -in 'S-1-5-32-544', 'S-1-5-18') {
    Rename-Item -LiteralPath `$old -NewName (Split-Path -Leaf `$adm)
    foreach (`$f in @(Get-ChildItem -LiteralPath `$adm -Recurse -Filter '*.ps1' -File -Attributes !ReparsePoint)) {
        `$t = [IO.File]::ReadAllText(`$f.FullName)
        if (`$t.Contains(`$old)) { [IO.File]::WriteAllText(`$f.FullName, `$t.Replace(`$old, `$adm), (New-Object Text.UTF8Encoding `$true)) }
    }
    foreach (`$t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { @(`$_.Actions | Where-Object { "`$(`$_.Arguments)".Contains(`$old) }).Count })) {
        `$acts = @(`$t.Actions | ForEach-Object { if ("`$(`$_.Arguments)".Contains(`$old)) { New-ScheduledTaskAction -Execute `$_.Execute -Argument `$_.Arguments.Replace(`$old, `$adm) } else { `$_ } })
        Set-ScheduledTask -TaskName `$t.TaskName -TaskPath `$t.TaskPath -Action `$acts | Out-Null
    }
    `$pk = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
    `$pv = "`$((Get-ItemProperty `$pk -ErrorAction SilentlyContinue).DefaultAssociationsConfiguration)"
    if (`$pv.StartsWith(`$old + '\')) { Set-ItemProperty `$pk DefaultAssociationsConfiguration `$pv.Replace(`$old, `$adm) }
}
"@
$AdminDirScript = @"
`$adm = $(ConvertTo-PsLiteral $AdminDir)
$(if (Test-Path -LiteralPath $LegacyAdminDir) { $AdminDirLegacyScript })
if (Test-Path -LiteralPath `$adm) {
    `$o = (Get-Acl -LiteralPath `$adm).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if (`$o -notin 'S-1-5-32-544', 'S-1-5-18') { Rename-Item -LiteralPath `$adm -NewName ('XPhare-Admin.suspect.' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
}
if (-not (Test-Path -LiteralPath `$adm)) {
    New-Item -ItemType Directory -Path `$adm | Out-Null
    & icacls.exe `$adm /setowner '*S-1-5-32-544' | Out-Null
    & icacls.exe `$adm /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
}
if ((Get-Acl -LiteralPath `$adm).GetOwner([Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-32-544', 'S-1-5-18') { throw "Dossier `$adm non sécurisé : opération annulée" }
"@

# Éditeur d'un fichier signé, pour les scripts administrateur qui téléchargent : signature valide et organisation (O=)
# exactement égale à l'un des noms attendus. « Contient » laissait passer un nom plus long (« HP Incorporated… »).
$SignerCheckScript = @'
function Test-SignedBy([string]$File, [string[]]$Org) {
    $s = Get-AuthenticodeSignature -LiteralPath $File
    if ($s.Status -ne 'Valid' -or -not $s.SignerCertificate) { return $false }
    $o = @($s.SignerCertificate.SubjectName.Format($true) -split '\r?\n' | Where-Object { $_ -match '^O=' } | ForEach-Object { $_.Substring(2).Trim().Trim('"') })
    $o.Count -eq 1 -and $Org -contains $o[0]
}
'@

# Fichier d'échange avec un processus élevé (compte administrateur éventuellement différent).
# Nom unique : plusieurs actions peuvent tourner en même temps.
function Get-ResultFile([string]$Name) {
    $f = Join-Path $WorkDir ('Resultat_{0}_{1}.txt' -f $Name, [guid]::NewGuid().ToString('N').Substring(0, 8))
    Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    $f
}
# Lignes du fichier, renvoyées une à une (pas de liste « emballée ») : l'appelant écrit @(Read-ResultFile …)
# pour une liste, "$(Read-ResultFile …)" pour un texte. Une liste emballée vidait la liste des mises à jour.
function Read-ResultFile([string]$Path) {
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction SilentlyContinue)
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $lines
}
#endregion

