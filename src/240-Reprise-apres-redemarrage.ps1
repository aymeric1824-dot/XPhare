#region Reprise après redémarrage
# En fin de panier, si un redémarrage est nécessaire : les éléments à relancer sont enregistrés, l'outil est
# programmé à l'ouverture de session du compte de la session (RunOnce) et le PC redémarre. Tout lancement de
# l'outil propose ensuite la reprise (utile si un autre compte ouvre la session, après une jonction au domaine).
$ResumeFile = Join-Path $env:ProgramData 'XPhare\Reprise.json'
$ResumeRunKey = 'Software\Microsoft\Windows\CurrentVersion\RunOnce'
$ResumeMaxAttempts = 3   # panier interrompu par un redémarrage : reprises au plus (sinon boucle sans fin)
# Fenêtre administrateur : réglages du compte restés dans la fenêtre de la session, ajoutés à la reprise.
$script:ResumeExtra = @()
$ResumeTaskName = 'XPhare_Reprise'
# Réponses du lancement (questions, fichiers acceptés sans signature) réutilisées par la reprise. Dans le dossier
# administrateur : elles décident de ce qui s'exécute en administrateur (désinstallations…). Jamais de mot de passe.
$ResumeAnswersFile = Join-Path $AdminDir 'Reprise_Reponses.xml'
$script:AnswersId = $null         # réponses enregistrées pour le panier en cours
$script:ResumeAnswersId = $null   # réponses à réutiliser (reprise en cours)
$script:AcceptedFiles = @{}

function Save-ResumeAnswers {
    $script:AnswersId = $null
    if (-not $IsAdmin) { Write-Log '  Réponses non mémorisées (outil sans droits administrateur) : elles seront redemandées en cas de reprise.'; return }
    try {
        . ([scriptblock]::Create($AdminDirScript))
        $prep = @{}
        foreach ($k in $script:Prepared.Keys) {
            $v = $script:Prepared[$k]
            if ($k -eq 'Domain') { $v = @{ Domain = $v.Domain; Credential = $null } }   # mot de passe redemandé
            if ($k -in 'LocalUser', 'AdNewUser', 'AdResetPassword') { $v = $v.Clone(); $v.Credential = $null }
            $prep[$k] = $v
        }
        $id = [guid]::NewGuid().ToString('N')
        @{ Id = $id; Created = (Get-Date).ToString('o'); Prepared = $prep; CloseChromeOk = [bool]$script:CloseChromeOk; Files = $script:AcceptedFiles } |
            Export-Clixml -LiteralPath $ResumeAnswersFile -Force -ErrorAction Stop
        & icacls.exe $ResumeAnswersFile /setowner '*S-1-5-32-544' | Out-Null
        $script:AnswersId = $id
    }
    catch { Write-Log "  Réponses non mémorisées : $($_.Exception.Message)" 'WARN' }
}

# Réponses de la reprise : seulement celles du panier interrompu, dans le dossier administrateur intact.
function Read-ResumeAnswers {
    if (-not $script:ResumeAnswersId -or -not (Test-Path -LiteralPath $ResumeAnswersFile)) { return $null }
    try {
        $admins = 'S-1-5-32-544', 'S-1-5-18'
        foreach ($p in $AdminDir, $ResumeAnswersFile) {
            if ((Get-Acl -LiteralPath $p).GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $admins) { Write-Log "  Réponses de la reprise ignorées : $p n'appartient pas aux administrateurs." 'WARN'; return $null }
        }
        $a = Import-Clixml -LiteralPath $ResumeAnswersFile
        if ($a.Id -ne $script:ResumeAnswersId) { return $null }
        $a
    }
    catch { Write-Log "  Réponses de la reprise illisibles : $($_.Exception.Message)" 'WARN'; $null }
}

function Test-RebootPending {
    $cn = 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName'
    (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
    (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
    ((Get-ItemProperty "$cn\ComputerName" -ErrorAction SilentlyContinue).ComputerName -ne (Get-ItemProperty "$cn\ActiveComputerName" -ErrorAction SilentlyContinue).ComputerName)
}

# Identifiant stable d'un élément : chemin relatif au dossier de l'outil (sa lettre de lecteur peut changer).
function Get-ItemKey($Item) {
    if ($Item.Type -eq 'System') { return "System|$($Item.Path)" }
    "$($Item.Type)|$(Get-RelativeKey $Item.Path)"
}

# Mise à jour à refaire après un redémarrage (d'autres apparaissent souvent ensuite).
# « … à jour : aucune mise à jour » = rien de nouveau (Windows, Dell, HP).
function Test-UpdateToRedo($Item) {
    # Erreur (outil constructeur absent, pas d'accès…) : pas une mise à jour à refaire, gérée comme une erreur.
    # HP sans nouvelle installation (pilote qui « ne tient pas », déjà signalé) : rien de nouveau à attendre non plus.
    $Item.Type -eq 'System' -and $Item.Path -in 'Update', 'OemUpdate', 'AppsUpdate' -and $Item.State -ne 'Erreur' -and "$($Item.Result)" -notmatch 'à jour :|^HP : 0 installée'
}

# Passages automatiques des mises à jour (panier normal, question au lancement) : tant que Windows Update, le
# constructeur ou winget installent quelque chose, le poste redémarre si besoin et ils sont relancés, $UpdateLoopMax
# passages au plus. Le passage en cours est mémorisé dans la reprise après redémarrage.
$UpdateLoopMax = 3
$script:LoopRound = 0
function Invoke-UpdateLoopNext($Queue) {
    $round = $script:LoopRound
    $todo = @($Queue | Where-Object { Test-UpdateToRedo $_ })
    $reboot = (Test-RebootPending) -or @($Queue | Where-Object { "$($_.Result)" -match 'redémarr' }).Count
    if (-not $todo.Count) {
        $script:LoopRound = 0
        Write-Log "Mises à jour terminées en $round passage(s) : plus rien à installer."
        Show-Toast "Mises à jour terminées en $round passage(s)" 'ok'
        if ($reboot) { Request-Resume $Queue }   # dernier redémarrage demandé : proposé comme d'habitude
        return
    }
    if ($round -ge $UpdateLoopMax) {
        $script:LoopRound = 0
        Write-Log "Mises à jour : arrêt après $UpdateLoopMax passages, il en reste encore : $(($todo | ForEach-Object Name) -join ', ')." 'WARN'
        [void](Show-XMessage ("Arrêt après $UpdateLoopMax passages : des mises à jour s'installaient encore au dernier passage.`n`n" + (($todo | ForEach-Object { "•  $($_.Name) : $($_.Result)" }) -join "`n") + "`n`nRelancer à la main pour un passage de plus.") 'XPhare · Mises à jour' 'OK' 'Warning' -Countdown 60)
        Request-Resume $Queue
        return
    }
    $script:LoopRound++
    if (-not $reboot) {
        # Rien n'attend de redémarrage : passage suivant tout de suite, une fois ce panier refermé.
        Write-Log "Mises à jour · passage $($script:LoopRound) sur $UpdateLoopMax, sans redémarrage : $(($todo | ForEach-Object Name) -join ', ')."
        $script:LoopNext = $todo
        $Window.Dispatcher.BeginInvoke([Action]{
            $next = $script:LoopNext
            foreach ($i in $script:Items) { $i.Selected = $false }
            foreach ($i in $next) { $i.Selected = $true }
            $script:ManualOrder = New-Object System.Collections.ArrayList (, $next)
            Update-Basket
            $script:SkipElevationCheck = $true
            try { Start-Run (Get-Queue) } finally { $script:SkipElevationCheck = $false }
        }, [Windows.Threading.DispatcherPriority]::Background) | Out-Null
        return
    }
    Save-ResumeState @($todo | ForEach-Object { Get-ItemKey $_ }) $true
    if (-not $script:ResumeSaved) { Write-Log 'Mises à jour · redémarrage automatique annulé : la reprise n''a pas pu être enregistrée (redémarrer puis relancer l''outil à la main)' 'ERROR'; return }
    Write-Log "Mises à jour · redémarrage automatique dans 30 secondes, passage $($script:LoopRound) sur $UpdateLoopMax à l'ouverture de session."
    & shutdown.exe /r /t 30 /c "XPhare : mises a jour, passage $($script:LoopRound) sur $UpdateLoopMax apres le redemarrage"
    if ($LASTEXITCODE -ne 0) { Show-Toast 'Redémarrage refusé par Windows : redémarrer à la main' 'warn' }
    else { Show-Toast 'Redémarrage automatique dans 30 secondes…' 'info' }
}

function Request-Resume($Queue) {
    $reasons = @()
    if (Test-RebootPending) { $reasons += 'Windows attend un redémarrage' }
    $asking = @($Queue | Where-Object { "$($_.Result)" -match 'redémarr' })
    if ($asking.Count) { $reasons += "$($asking.Count) élément(s) le demandent" }
    if (-not $reasons.Count) { return }
    # Proposés : éléments en erreur, et mises à jour (d'autres apparaissent souvent après le redémarrage).
    $choices = @(foreach ($it in $Queue) {
        $update = Test-UpdateToRedo $it
        if ($it.State -ne 'Erreur' -and -not $update) { continue }
        [pscustomobject]@{ Key = Get-ItemKey $it; Label = $it.Name; Checked = $true; Enabled = $true
                           Detail = $(if ($it.State -eq 'Erreur') { "en erreur : $($it.Result)" } else { 'd''autres mises à jour peuvent apparaître après le redémarrage' }) }
    })
    $groups = @()
    if ($choices.Count) { $groups += @{ Header = 'À relancer après le redémarrage'; Choices = $choices } }
    $groups += @{ Header = 'Redémarrage'; Choices = @(
        [pscustomobject]@{ Key = '::check'; Label = 'Afficher le contrôle du poste après le redémarrage'; Detail = ''; Checked = $true; Enabled = $true }
        [pscustomobject]@{ Key = '::reboot'; Label = 'Redémarrer maintenant'; Detail = 'sinon la reprise attend le prochain redémarrage'; Checked = $true; Enabled = $true }) }
    $who = if ($script:OtherAccount) { $script:OtherAccount } else { $env:USERNAME }
    $r = Show-ChoiceDialog 'Redémarrage nécessaire' "$($reasons -join ' · '). L'outil se relancera à l'ouverture de session de $who pour continuer (ou au prochain lancement)." $groups
    if (-not $r) { Write-Log 'Reprise après redémarrage refusée.'; return }
    Save-ResumeState @($choices | Where-Object { $r[$_.Key] } | ForEach-Object Key) $r['::check']
    if ($r['::reboot'] -and -not $script:ResumeSaved) { Show-XMessage "La reprise n'a pas pu être enregistrée (voir le journal) : le poste n'est pas redémarré.`n`nRedémarrer à la main, puis relancer l'outil pour continuer." 'XPhare · Redémarrage' 'OK' 'Warning' | Out-Null }
    elseif ($r['::reboot']) {
        Write-Log 'Redémarrage du poste dans 15 secondes.'
        & shutdown.exe /r /t 15 /c 'XPhare : redemarrage, la preparation reprendra a l''ouverture de session'
        if ($LASTEXITCODE -ne 0) { Show-Toast 'Redémarrage refusé par Windows : redémarrer à la main' 'warn' }
        else { Show-Toast 'Redémarrage dans 15 secondes…' 'info' }
    }
}

# Relance de l'outil à l'ouverture de session (RunOnce) par un petit lanceur, pendant 60 s (la clé USB apparaît
# parfois après la session) :
#   1. chemin d'origine, s'il est toujours sur le même volume (numéro de série) ;
#   2. outil d'origine sur un disque local : seulement C:\Utilitaires ensuite ;
#      outil d'origine sur une clé : la MÊME clé, reconnue à son numéro de série, sous sa nouvelle lettre (même dossier,
#      sinon un dossier de premier niveau) — jamais une autre clé (ancienne version, clé d'un collègue, clé piégée) ;
#   3. C:\Utilitaires.
# Introuvable : message au technicien (la reprise reste enregistrée, proposée au prochain lancement). Le lanceur est
# écrit là où seul son compte, ou un administrateur, peut le modifier : dossier administrateur, sinon profil du compte
# (outil sans droits). Commande RunOnce courte (limite de 260 caractères). Lanceur impossible à écrire : relance
# directe, comme avant. Disques lus par Win32_LogicalDisk filtré sur les disques locaux : jamais un lecteur réseau.
$ResumeLauncherCode = @'
# XPhare : relance de l'outil après redémarrage (reprise). Écrit par XPhare.ps1, recréé à chaque reprise.
$orig = __ORIG__
$serial = __SERIAL__
$name = 'XPhare.ps1'
function Find-Tool {
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2 OR DriveType=3' -ErrorAction SilentlyContinue)
    $origDrive = if ($orig -match '^([A-Za-z]:)\\') { $Matches[1].ToUpper() }
    $sameVol = -not $serial -or @($disks | Where-Object { $_.DeviceID -eq $origDrive -and $_.VolumeSerialNumber -eq $serial }).Count
    if ($sameVol -and (Test-Path -LiteralPath $orig)) { return $orig }
    if ($serial) {
        foreach ($d in @($disks | Where-Object { $_.VolumeSerialNumber -eq $serial })) {
            try {
                $top = "$($d.DeviceID)\"
                $cands = @($d.DeviceID + $orig.Substring(2)) + @(Get-ChildItem -LiteralPath $top -Directory -ErrorAction Stop | Where-Object { $_.Name -notmatch '^[\$.]' } | Select-Object -First 40 | ForEach-Object { Join-Path $_.FullName $name }) + @(Join-Path $top $name)
                foreach ($p in $cands) { if (Test-Path -LiteralPath $p) { return $p } }
            }
            catch { }
        }
    }
    $p = Join-Path "$env:SystemDrive\Utilitaires" $name
    if (Test-Path -LiteralPath $p) { return $p }
}
$tool = $null
for ($i = 0; $i -lt 30 -and -not $tool; $i++) { $tool = Find-Tool; if (-not $tool) { Start-Sleep -Seconds 2 } }
if ($tool) { Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$tool`""; exit 0 }
[void](New-Object -ComObject WScript.Shell).Popup("Reprise XPhare : l'outil est introuvable (clé USB absente ?).`n`nBrancher la clé puis lancer XPhare.cmd : la reprise sera proposée.", 0, 'XPhare · Reprise', 48)
exit 1
'@
function New-ResumeLauncher {
    $direct = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Get-LaunchPath)`""
    try {
        if ($IsAdmin) { . ([scriptblock]::Create($AdminDirScript)); $dir = $AdminDir }
        else { $dir = Join-Path $env:LOCALAPPDATA 'XPhare'; New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
        $file = Join-Path $dir 'Reprise_Lanceur.ps1'
        $orig = Get-LaunchPath
        # Numéro de série du volume de l'outil s'il est sur une clé (ou un disque local autre que celui de Windows).
        $serial = ''
        if ((Test-ToolOnKey) -and $orig -match '^([A-Za-z]:)\\') {
            $serial = "$((Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($Matches[1])'" -ErrorAction SilentlyContinue).VolumeSerialNumber)"
        }
        $code = $ResumeLauncherCode.Replace('__ORIG__', (ConvertTo-PsLiteral $orig)).Replace('__SERIAL__', (ConvertTo-PsLiteral $serial))
        [IO.File]::WriteAllText($file, $code, (New-Object Text.UTF8Encoding $true))
        $cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$file`""
        if ($cmd.Length -gt 250) { return $direct }
        $cmd
    }
    catch { Write-Log "  Lanceur de reprise non écrit ($($_.Exception.Message)) : relance directe de l'outil." 'WARN'; $direct }
}

# -Running : panier en cours, mémorisé dès son lancement. Si le poste redémarre avant la fin (installateur,
# BIOS, mise à jour constructeur…), ce qui n'a pas eu le temps de se faire est relancé à l'ouverture de session.
function Save-ResumeState([string[]]$Keys, [bool]$Check, [switch]$Running) {
    $state = [ordered]@{ Created = (Get-Date).ToString('o'); Root = $Root; Items = @($Keys); Check = $Check; By = "$env:USERDOMAIN\$env:USERNAME"; Running = [bool]$Running; Pid = $PID
                         AnswersId = $script:AnswersId; Startup = [bool]$script:StartupMode; Round = $script:StartupRound; Loop = [int]$script:LoopRound; Attempts = [int]$script:ResumeAttempts }
    try {
        New-Item -ItemType Directory -Path (Split-Path $ResumeFile) -Force -ErrorAction SilentlyContinue | Out-Null
        [IO.File]::WriteAllText($ResumeFile, ($state | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    }
    catch { $script:ResumeSaved = $false; Write-Log "Reprise non enregistrée : $($_.Exception.Message)" 'WARN'; Show-Toast 'Reprise non enregistrée : relancer l''outil à la main après le redémarrage' 'warn'; return }
    $script:ResumeSaved = $true
    # Supprimable par le compte de la session même si l'outil tourne avec un autre compte (sinon reprise en boucle).
    Grant-SessionAccess $ResumeFile
    if (Register-ResumeTask) {
        # Ancienne relance par RunOnce retirée : sinon deux fenêtres de l'outil s'ouvriraient à l'ouverture de session.
        $hives = @('HKCU:'); if ($script:OtherAccount) { $sid = Get-InteractiveUserSid; if ($sid) { $hives += "Registry::HKEY_USERS\$sid" } }
        foreach ($h in $hives) { Remove-ItemProperty -Path "$h\$ResumeRunKey" -Name 'XPhare_Reprise' -ErrorAction SilentlyContinue }
        $script:RunResume = if ($Running) { $state }; Write-Log "Reprise après redémarrage enregistrée : relance automatique en administrateur à l'ouverture de session ($($Keys.Count) élément(s))."; return }
    $hive = 'HKCU:'
    if ($script:OtherAccount) { $sid = Get-InteractiveUserSid; if ($sid) { $hive = "Registry::HKEY_USERS\$sid" } }
    try {
        $k = "$hive\$ResumeRunKey"
        if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
        Set-ItemProperty -Path $k -Name 'XPhare_Reprise' -Value (New-ResumeLauncher)
    }
    catch { $script:ResumeSaved = $false; Write-Log "  Relance automatique non programmée : $($_.Exception.Message)" 'WARN' }
    if (Test-ToolOnKey) { Write-Log '  Outil lancé depuis la clé : la laisser branchée pendant le redémarrage. Si elle change de lettre, la relance la retrouve ; sans clé, un message le dit à l''ouverture de session.' }
    if ($Running) { $script:RunResume = $state; Write-Log 'Panier mémorisé : s''il est interrompu par un redémarrage, la suite reprendra à l''ouverture de session.' }
    else { Write-Log "Reprise après redémarrage enregistrée : $($Keys.Count) élément(s)." }
}

# Panier en cours : la reprise ne garde que ce qui reste à faire (non terminé, en erreur, mises à jour).
function Update-RunResume {
    $state = $script:RunResume
    if (-not $state) { return }
    $state.Items = @($script:CurrentQueue | Where-Object { $_.State -ne 'OK' -or (Test-UpdateToRedo $_) } | ForEach-Object { Get-ItemKey $_ }) + @($script:ResumeExtra)
    try { [IO.File]::WriteAllText($ResumeFile, ($state | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)) }
    catch { Write-Log "  Reprise non mise à jour : $($_.Exception.Message)" 'WARN' }
}

# Relance en administrateur sans confirmation de Windows (tâche « à l'ouverture de session », privilèges les plus
# élevés) : seulement si l'outil tourne déjà en administrateur avec le compte de la session, et depuis un dossier
# d'un disque local que seuls les administrateurs peuvent modifier. Sinon, n'importe quel utilisateur pourrait
# remplacer le script et le faire exécuter en administrateur à la prochaine ouverture de session.
function Register-ResumeTask {
    if (-not $IsAdmin -or $script:OtherAccount -or $script:RootWriters.Count -or $rootDisk.DriveType -ne 3) { return $false }
    try {
        $user = "$env:USERDOMAIN\$env:USERNAME"
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $ResumeTaskName -Action $action -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $user) -Settings $settings `
            -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest) -Force -ErrorAction Stop | Out-Null
        $true
    }
    catch { Write-Log "  Relance en administrateur non programmée ($($_.Exception.Message)) : relance simple." 'WARN'; $false }
}

# Tâche de reprise supprimée si elle existe. Via cmd : une tâche absente n'écrit pas d'erreur PowerShell
# (NativeCommandError) dans la transcription.
function Remove-ResumeTask {
    & cmd.exe /d /c "schtasks.exe /Delete /TN `"$ResumeTaskName`" /F >nul 2>&1"
    # Tâche laissée par l'ancien nom de l'outil (module 019).
    & cmd.exe /d /c "schtasks.exe /Delete /TN `"$($LegacyName)_Reprise`" /F >nul 2>&1"
}

# -Answers : réponses du lancement effacées aussi (reprise abandonnée). Sinon gardées : la fin du panier peut
# enregistrer une nouvelle reprise qui les réutilise.
function Clear-ResumeState([switch]$Answers) {
    $script:RunResume = $null
    $script:ResumeAttempts = 0
    if ($IsAdmin) {
        Remove-ResumeTask
        if ($Answers) { Remove-Item -LiteralPath $ResumeAnswersFile -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item -LiteralPath $ResumeFile -Force -ErrorAction SilentlyContinue
    foreach ($n in 'XPhare_Reprise', "$($LegacyName)_Reprise") { Remove-ItemProperty -Path "HKCU:\$ResumeRunKey" -Name $n -ErrorAction SilentlyContinue }
    # Relance programmée pour le compte de la session quand l'outil tourne avec un autre compte.
    if ($script:OtherAccount) {
        $sid = Get-InteractiveUserSid
        if ($sid) { Remove-ItemProperty -Path "Registry::HKEY_USERS\$sid\$ResumeRunKey" -Name 'XPhare_Reprise' -ErrorAction SilentlyContinue }
    }
}

# Au démarrage de l'outil : reprise proposée, puis panier relancé automatiquement.
function Start-Resume {
    if (-not (Test-Path -LiteralPath $ResumeFile)) {
        # Relance programmée restée sans reprise (abandonnée depuis un compte sans droits) : supprimée.
        if ($IsAdmin) { Remove-ResumeTask }
        return
    }
    if (-not (Test-TrustedFile $ResumeFile)) { Write-Log "Reprise ignorée : fichier $ResumeFile créé par un autre compte." 'WARN'; return }
    $s = try { Get-Content -LiteralPath $ResumeFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    $created = [datetime]::MinValue
    if (-not $s -or -not [datetime]::TryParse("$($s.Created)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$created)) {
        # Fichier abîmé (coupure pendant l'écriture…) : dit au technicien, et gardé à côté pour comprendre.
        $kept = "$ResumeFile.abime"
        try { Copy-Item -LiteralPath $ResumeFile -Destination $kept -Force -ErrorAction Stop } catch { $kept = '' }
        Clear-ResumeState -Answers
        Write-Log "Reprise après redémarrage impossible : fichier de reprise illisible$(if ($kept) { " (copie : $kept)" }). Relancer à la main ce qui restait du panier." 'ERROR'
        [void](Show-XMessage "La reprise après redémarrage n'a pas pu être lue (fichier abîmé).`n`nRelancer à la main ce qui restait du panier : ce qui a déjà été fait est dans l'historique." 'XPhare · Reprise' 'OK' 'Warning')
        return
    }
    if (((Get-Date) - $created).TotalDays -gt 7) { Clear-ResumeState -Answers; Write-Log "Reprise du $('{0:dd/MM à HH:mm}' -f $created) abandonnée : plus de 7 jours." 'WARN'; return }
    # Panier toujours en cours dans une autre fenêtre de l'outil (lancée avant ce panier) : rien à reprendre.
    if ($s.Running -and $s.Pid -and $s.Pid -ne $PID) {
        $p = Get-Process -Id $s.Pid -ErrorAction SilentlyContinue
        $before = try { $p.StartTime -lt [datetime]$s.Created } catch { $true }   # fenêtre administrateur : heure illisible
        if ($p -and $p.ProcessName -eq 'powershell' -and $before) { Write-Log 'Un panier est en cours dans une autre fenêtre de l''outil : reprise non proposée.' 'WARN'; return }
    }
    $items = @(foreach ($k in @($s.Items)) { $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1 })
    $missing = @($s.Items).Count - $items.Count
    $round = [Math]::Max(1, [int]$s.Round)
    # Démarrage allé au bout (dernier redémarrage fait) : contrôle du poste, sans question.
    # Panier interrompu plusieurs fois de suite : un élément redémarre sans doute le poste à chaque essai.
    if ($s.Running -and -not $s.Startup -and [int]$s.Loop -le 0 -and [int]$s.Attempts -ge $ResumeMaxAttempts) {
        Clear-ResumeState -Answers
        Write-Log "Reprise abandonnée : panier interrompu $ResumeMaxAttempts fois de suite par un redémarrage. À relancer à la main, élément par élément : $(($items | ForEach-Object Name) -join ', ')." 'ERROR'
        Show-Toast 'Reprise abandonnée : le panier redémarre le poste à chaque essai (voir le journal)' 'err'
        return
    }
    if ($s.Startup -and -not $items.Count) {
        Clear-ResumeState -Answers
        if ($missing) {
            Write-Log "Démarrage arrêté : $missing élément(s) à refaire introuvable(s) dans $Root (outil lancé depuis un autre dossier ?)." 'WARN'
            Show-Toast "Démarrage incomplet : $missing élément(s) introuvable(s) (voir le journal)" 'warn'
            Select-Node $script:CheckNode
            return
        }
        Write-Log 'Démarrage terminé : dernier redémarrage effectué.'
        Show-Toast 'Démarrage terminé' 'ok'
        Select-Node $script:CheckNode
        return
    }
    $text = if ($s.Startup) { "Démarrage XPhare · tour $round sur $StartupMaxRounds : la préparation continue après le redémarrage." }
            elseif ([int]$s.Loop -gt 0) { "Mises à jour · passage $([int]$s.Loop) sur $UpdateLoopMax : elles continuent après le redémarrage." }
            elseif ($s.Running) { "Le panier lancé le $(([datetime]$s.Created).ToString('dd/MM à HH:mm')) par $($s.By) a été interrompu avant la fin (redémarrage du poste ?)." }
            else { "Reprise de la préparation après redémarrage (enregistrée le $(([datetime]$s.Created).ToString('dd/MM à HH:mm')) par $($s.By))." }
    if ($items.Count) { $text += "`n`nÀ relancer :`n" + (($items | ForEach-Object { "•  $($_.Name)" }) -join "`n") }
    if ($missing) { $text += "`n`n$missing élément(s) introuvable(s) dans $Root." }
    $text += "`n`nOui : reprendre maintenant`nNon : plus tard (redemandé au prochain lancement)`nAnnuler : abandonner la reprise"
    # Reprise sans surveillance : « Oui » automatique au bout de 30 s, sauf si le technicien touche la fenêtre.
    $answer = Show-XMessage $text 'XPhare · Reprise' 'YesNoCancel' 'Question' -Countdown $(if ($items.Count) { 30 } else { 0 })
    if ($answer -eq 'No') { Write-Log 'Reprise après redémarrage remise à plus tard (redemandée au prochain lancement).'; return }
    # Annuler, Échap ou fenêtre fermée : abandon seulement après confirmation (sinon gardée pour plus tard).
    if ($answer -ne 'Yes') {
        if ((Show-XMessage "Abandonner définitivement la reprise ?`n`nCe qui restait du panier ne sera plus proposé : il faudra le relancer à la main." 'XPhare · Reprise' 'YesNo' 'Warning') -ne 'Yes') {
            Write-Log 'Reprise après redémarrage gardée pour le prochain lancement.'; return
        }
        Clear-ResumeState -Answers; Write-Log 'Reprise après redémarrage abandonnée par le technicien.' 'WARN'; return
    }
    Write-Log "Reprise après redémarrage : $($items.Count) élément(s)."
    if (-not $items.Count) { Clear-ResumeState -Answers; if ($s.Check) { Select-Node $script:CheckNode }; return }
    # Réponses du lancement d'origine réutilisées (ici ou dans la fenêtre administrateur qui recevra le panier).
    $script:ResumeAnswersId = "$($s.AnswersId)"
    # Reprise gardée jusqu'au démarrage effectif du panier (qui la remplace) : un lancement annulé
    # (question, vérification des fichiers) la laisse proposée au prochain lancement.
    foreach ($i in $script:Items) { $i.Selected = $false }
    foreach ($i in $items) { $i.Selected = $true }
    # Démarrage : ordre enregistré conservé.
    $script:ManualOrder = if ($s.Startup) { New-Object System.Collections.ArrayList (, $items) } else { $null }
    if ($s.Startup) { $script:StartupMode = $true; $script:StartupRound = $round }
    if ([int]$s.Loop -gt 0) { $script:LoopRound = [int]$s.Loop }
    $script:ResumeAttempts = if ($s.Running) { [int]$s.Attempts + 1 } else { 0 }   # passages des mises à jour : on continue où on en était
    Update-Basket
    Show-Basket
    $BtnRun.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
}

