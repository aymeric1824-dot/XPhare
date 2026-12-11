
# Corrections du diagnostic : jusqu'à trois en même temps, sans fenêtre noire. Chacune a sa carte dans le panneau
# « En cours » (temps écoulé, étape, dernier détail, bouton Arrêter) ; celles qui ne peuvent pas démarrer tout de suite
# (même famille qu'une correction en cours, trois déjà lancées) attendent dans la file, lancées dès que possible.
$script:DiagQueue = New-Object System.Collections.ArrayList
$script:DiagRun = $null

# État des corrections de la séance (clé : correction et cible), affiché sur leurs boutons : en attente, en cours,
# réparé à telle heure (point encore signalé), échec. Le bouton ne reste plus « Réparer » comme si rien n'avait été fait.
$script:FixState = @{}
$script:FixButtons = New-Object System.Collections.ArrayList
function Get-FixKey([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel) {
    if ($Id -eq 'AutoRepair') { "$Id|$Theme|$RowLabel" } else { "$Id|$Arg" }
}
function Set-FixState([string]$Key, [string]$State) {
    if ($State) { $script:FixState[$Key] = @{ State = $State; At = Get-Date } } else { $script:FixState.Remove($Key) }
    Update-FixButtons
}
function Register-FixButton($Button) {
    $Button.Tag.Added = Get-Date
    [void]$script:FixButtons.Add($Button)
    Set-FixButtonState $Button
}
function Update-FixButtons {
    # Boutons des lignes redessinées depuis (plus affichés) : oubliés.
    $old = (Get-Date).AddSeconds(-10)
    foreach ($b in @($script:FixButtons)) { if (-not $b.IsLoaded -and $b.Tag.Added -lt $old) { $script:FixButtons.Remove($b) } }
    foreach ($b in @($script:FixButtons)) { Set-FixButtonState $b }
}
function Set-FixButtonState($Button) {
    $t = $Button.Tag
    $s = $script:FixState[(Get-FixKey $t.Fix $t.Theme $t.Arg $t.Label)]
    $Button.IsEnabled = -not ($s -and $s.State -in 'queued', 'running')
    # Texte (jamais vide) : un switch sur une valeur vide ne passe dans aucune branche et effaçait le libellé du bouton.
    $t.Text.Text, $Button.ToolTip = switch ("$(if ($s) { $s.State })") {
        'queued'  { 'En attente…', 'Dans la file d''attente : lancée dès que l''action en cours est finie (panneau « En cours » en bas)' }
        'running' { 'En cours…', 'Réparation en cours : avancement dans le panneau « En cours » en bas' }
        'ok'      { ('✓ Réparé à {0:HH:mm}' -f $s.At), ("Réparation faite à {0:HH:mm}, sans erreur. Le point est encore signalé : soit l'analyse compte encore les erreurs passées (elles disparaissent si rien ne revient), soit la cause est ailleurs.`nCliquer pour relancer : $($t.Base)" -f $s.At) }
        'err'     { '✕ Échec · réessayer', ("Échec à {0:HH:mm} (détail dans le journal et le panneau « En cours »).`nCliquer pour réessayer : $($t.Base)" -f $s.At) }
        default   { $t.Base, $t.Help }
    }
    if ($t.Row) { Update-RowBadge $t.Row }
}

# Étiquette et icône d'une ligne : suivent la correction (en attente, en cours, réparé), au lieu de garder « ERREUR ».
function Add-RowButton($Row, $Button) {
    $Button.Tag.Row = $Row.Tag
    [void]$Row.Tag.Buttons.Add($Button)
    Set-FixButtonState $Button
}
function Update-RowBadge($Look) {
    $states = @(foreach ($b in $Look.Buttons) { $x = $b.Tag; $f = $script:FixState[(Get-FixKey $x.Fix $x.Theme $x.Arg $x.Label)]; if ($f) { $f } else { @{ State = ''; At = $null } } })
    # Analyse refaite depuis la correction et point toujours là : il reste en défaut.
    $seen = if ($Look.Theme -and $script:DiagResults.Contains($Look.Theme)) { $script:DiagResults[$Look.Theme].Time }
    $fixed = $states.Count -and -not @($states | Where-Object { $_.State -ne 'ok' }).Count
    $again = $fixed -and -not $Look.Past -and $seen -and @($states | Where-Object { $seen -gt $_.At }).Count
    $style = if (@($states | Where-Object { $_.State -eq 'running' }).Count) { 'E895', '#5AA9FF', '#10263F', 'EN COURS' }
             elseif (@($states | Where-Object { $_.State -eq 'queued' }).Count) { 'E823', '#5AA9FF', '#10263F', 'EN ATTENTE' }
             elseif ($fixed -and $Look.Past) { 'E73E', '#3FB950', '#16301D', 'RÉPARÉ' }
             elseif ($fixed -and -not $again) { 'E895', '#E3A008', '#3A2C0A', 'À REVÉRIFIER' }
             else { $Look.Base }
    $Look.IconText.Text = [string][char][Convert]::ToInt32($style[0], 16)
    $Look.IconText.Foreground = $Look.BadgeText.Foreground = Get-Brush $style[1]
    $Look.Icon.Background = $Look.Badge.Background = Get-Brush $style[2]
    $Look.BadgeText.Text = $style[3]
    if ($again) { foreach ($b in $Look.Buttons) { $b.Tag.Text.Text = 'Relancer · fait à {0:HH:mm}' -f $script:FixState[(Get-FixKey $b.Tag.Fix $b.Tag.Theme $b.Tag.Arg $b.Tag.Label)].At } }
}
# Correction lancée par un clic (ou sortie de la file) : état suivi sur son bouton.
function Invoke-DiagFixTracked([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel, [switch]$Confirmed) {
    $key = Get-FixKey $Id $Theme $Arg $RowLabel
    Set-FixState $key 'running'
    $script:LastFixOutcome = 'annulée'
    try { Invoke-DiagFixNow $Id $Theme $Arg $RowLabel -Confirmed:$Confirmed }
    finally { Set-FixState $key $(switch ($script:LastFixOutcome) { 'ok' { 'ok' } 'échec' { 'err' } default { '' } }) }
}

# Élément affiché dans le panneau (mêmes champs qu'un élément du panier).
function New-DiagFollowItem([string]$Name, [string]$Id) {
    [pscustomobject]@{ Type = 'System'; Path = "Diag:$Id"; Name = $Name; State = 'Pret'; StartedAt = $null
                       Follow = $null; FollowLast = $null; FollowCard = $null; StatusText = $null; StatusBox = $null; RetryButton = $null; Result = $null; Installed = $null }
}
# Le panneau garde la liste des corrections de la séance (terminées, en erreur, en cours, en attente) jusqu'à
# « Fermer » : on voit toujours ce qui est fait et ce qui reste.
function Start-DiagFollow {
    if ($script:DiagRun -and $script:FollowRun -eq $script:DiagRun) { $script:DiagRun.Finished = $false; Update-FollowPanel; return }
    $script:DiagRun = @{ Diag = $true; Finished = $false; Total = 0; Done = 0; Errors = 0; Skip = 0; Active = New-Object System.Collections.ArrayList
                         Queue = New-Object System.Collections.ArrayList; History = New-Object System.Collections.ArrayList }
    Start-FollowPanel $script:DiagRun
}
# Fin de la file : panneau laissé affiché avec le bilan (bouton « Fermer »).
function Complete-DiagFollow {
    if (-not $script:DiagRun) { return }
    $script:DiagRun.Finished = $true
    $script:CurrentItem = $null
    Update-FollowPanel
}
function Stop-DiagFollow {
    if (-not $script:DiagRun) { return }
    $own = $script:FollowRun -eq $script:DiagRun
    $script:DiagRun = $null
    $script:CurrentItem = $null
    if ($own) { Stop-FollowPanel }
}
# Correction terminée : ajoutée au bilan du panneau (30 dernières).
# -Skipped : non lancée (retirée de la file, devenue inutile), ni réussite ni échec.
function Add-DiagHistory([string]$Name, [bool]$Ok, [string]$Text, $Started, [switch]$Skipped) {
    $entry = [pscustomobject]@{ Name = $Name; Ok = $Ok; Skipped = [bool]$Skipped; Text = $Text; Secs = $(if ($Started) { [int]((Get-Date) - [datetime]$Started).TotalSeconds } else { 0 }); At = Get-Date }
    # Compte rendu de la séance (vue « Fait pendant la séance ») : gardé même après « Fermer ».
    if (-not $Skipped) { [void]$script:DiagSessionLog.Add($entry); Update-DiagSessionBox }
    if (-not $script:DiagRun) { return }
    $h = $script:DiagRun.History
    [void]$h.Add($entry)
    while ($h.Count -gt 30) { $h.RemoveAt(0) }
}

# --- Exécution des corrections et actions : jusqu'à $DiagMaxParallel en même temps.
# Les corrections administrateur tournent chacune dans sa propre file (autre fil, comme le panier) ; les autres
# (fenêtres à cocher, réparation automatique, actions des menus) dans la fenêtre, une à la fois.
# Jamais ensemble : deux actions d'une même famille (installations et réparations de logiciels : Windows Installer
# n'en accepte qu'une ; réparation système ; réseau ; point de restauration). La réparation automatique tourne seule.
# Les corrections qui demandent un redémarrage passent en dernier.
$DiagMaxParallel = 3
$script:DiagRunning = New-Object System.Collections.ArrayList
$script:DiagUiActive = $false
$script:DiagScheduling = $false
$script:DiagScheduleAgain = $false
$script:DiagPumping = $false
$script:DiagFinishing = $false
$script:DiagDoneList = New-Object System.Collections.ArrayList
$script:DiagJobSeq = 0
$script:DiagRemoved = @{}     # logiciels désinstallés pendant la séance (cible -> heure)
$script:DiagDone = @{}        # corrections réussies pendant la séance (correction|cible -> heure)

# Heure notée pour une cible (même logiciel au sens de Test-SameTarget) ; $Id : clés « correction|cible ».
function Get-SessionTargetTime([hashtable]$Table, [string]$Arg, [string]$Id) {
    $hits = foreach ($k in @($Table.Keys)) {
        $t = $k
        if ($Id) { if (-not $k.StartsWith("$Id|")) { continue }; $t = $k.Substring($Id.Length + 1) }
        if (Test-SameTarget $t $Arg) { $Table[$k] }
    }
    @($hits | Sort-Object -Descending)[0]
}
$script:DiagMsgs = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
# Fonctions remplacées dans les files des corrections (autotest : script administrateur simulé).
$script:DiagLaneFunctions = @{}

function Get-ArgLeaf([string]$Arg) { if ($Arg) { ($Arg -split '\\')[-1] } else { '' } }

# Familles d'une correction (deux corrections d'une même famille ne tournent jamais ensemble ; « * » : seule).
function Get-FixGroups([string]$Id, [string]$Theme) {
    # Réparation automatique : familles de ses étapes (deux réparations système jamais ensemble), seule si une étape
    # redémarre le poste. Les autres corrections continuent à côté.
    if ($Id -eq 'AutoRepair') {
        $steps = @(Get-AutoRepairSteps $Theme)
        if (@($steps | Where-Object { $DiagFixes[$_].Restarts }).Count) { return @('*') }
        return @(@('AutoRepair') + @($steps | ForEach-Object { Get-FixGroups $_ }) | Sort-Object -Unique)
    }
    if ($DiagFixes[$Id].Restarts) { return @('*') }   # redémarre le poste : seule, en dernier
    $f = $DiagFixes[$Id]
    if (-not $f) { return @() }
    $t = "$Id $($f.Admin) $($f.User)"
    $g = @()
    if ($t -match '(?i)msiexec|winget|AppRepair|AppUninstall|vc_?redist|OfficeRepair|OfficeC2R|\.msi\b|Install-Drivers|pnputil|DriverUpdate') { $g += 'Installer' }
    if ($t -match '(?i)Repair-System|dism|sfc(\.exe)?\s|/scannow|chkdsk|Repair-Volume|Optimize-Volume|RestoreHealth|SoftwareDistribution|catroot2') { $g += 'System' }
    if ($t -match '(?i)netsh|winsock|Reset-Net|ipconfig') { $g += 'Network' }
    $p = Get-FixProtection $Id
    if ($p -and $p.Restore) { $g += 'Restore' }
    @($g)
}

function Invoke-DiagFix([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel, [switch]$Batch) {
    # Étape d'une réparation en cours (réparation automatique) : lancée tout de suite, sur la même carte d'ensemble.
    if ($Batch) { Invoke-DiagFixNow $Id $Theme $Arg $RowLabel -Batch; return }
    $f = $DiagFixes[$Id]
    # Simple ouverture (rapport, page) : jamais mise en file.
    if ($f.NoJournal) { Invoke-DiagFixNow $Id $Theme $Arg $RowLabel; return }
    # Mode explique-moi : aperçu (ce qu'elle fait, commandes) et confirmation avant de lancer.
    if (-not (Confirm-ExplainedFix $Id)) { return }
    $leaf = Get-ArgLeaf $Arg
    $name = if ($leaf) { "$($f.Label) · $leaf" } elseif ($RowLabel -and $Id -eq 'AutoRepair') { "$($f.Label) · $RowLabel" } else { $f.Label }
    # Même correction sur le même logiciel (chemin complet ou nom seul) : une seule fois.
    if (Test-DiagJobListed { param($j) $j.Id -eq $Id -and (Test-SameTarget $j.Arg $Arg) -and ($Id -ne 'AutoRepair' -or $j.RowLabel -eq $RowLabel) }) {
        Show-Toast "« $name » est déjà en cours ou dans la file d'attente" 'info'; return
    }
    # Question posée au clic, pas quand la correction démarre (plus de question au milieu d'une autre action).
    if ($f.Choose) {
        if ((Test-AuditBlocked "« $($f.Label) »") -or (Test-RunBusy)) { return }
        $Id = & $f.Choose
        if (-not $Id) { return }
        $f = $DiagFixes[$Id]; $name = $f.Label
        if (Test-DiagJobListed { param($j) $j.Id -eq $Id }) { Show-Toast "« $name » est déjà en cours ou dans la file d'attente" 'info'; return }
    }
    elseif ($Id -ne 'AutoRepair' -and -not (Confirm-DiagFix $Id $Arg $name)) { return }
    Add-DiagJob @{ Kind = 'Fix'; Id = $Id; Theme = $Theme; Arg = $Arg; RowLabel = $RowLabel; Name = $name; Confirmed = $Id -ne 'AutoRepair' }
}

# Contrôles avant de lancer (cible connue, mode audit, panier en cours) puis question de la correction.
function Confirm-DiagFix([string]$Id, [string]$Arg, [string]$Name, [switch]$Batch) {
    $f = $DiagFixes[$Id]
    if ($f.NeedsArg -and -not $Arg) { Show-Toast "« $($f.Label) » : cible inconnue, relancer l'analyse" 'err'; return $false }
    if ((Test-AuditBlocked "« $($f.Label) »") -or (Test-RunBusy)) { return $false }
    $leaf = Get-ArgLeaf $Arg
    $confirm = if ($f.Confirm -and $leaf) { $f.Confirm -f $leaf } else { $f.Confirm }
    if ($Batch -and -not $f.KeepConfirm) { $confirm = $null }
    $protect = Get-FixProtection $Id
    if ($protect -and $protect.Restore) { $confirm = "$(if ($confirm) { "$confirm`n`n" })Un point de restauration du système est créé avant (si la protection du système est active ; une minute environ)." }
    if ($confirm -and (Show-XMessage "$confirm`n`nContinuer ?" "XPhare · $Name" 'YesNo' 'Question') -ne 'Yes') { return $false }
    $true
}

function Test-DiagJobListed([scriptblock]$Match) {
    [bool](@(@($script:DiagQueue) + @($script:DiagRunning) | Where-Object { $_ -and $_.Kind -eq 'Fix' -and (& $Match $_) }).Count)
}

# Ajout à la file, puis démarrage tout de suite si les règles le permettent.
function Add-DiagJob([hashtable]$Job, [switch]$First) {
    # Réparation système : une seule dans la file, et toujours la dernière.
    if ($Job.Kind -eq 'Fix' -and $Job.Id -eq 'SystemRepair') {
        if (Test-DiagJobListed { param($j) $j.Id -eq 'SystemRepair' }) { Write-Log '  Réparation système déjà prévue ou en cours : pas ajoutée une deuxième fois'; return }
        $Job.Last = $true; $First = $false
    }
    $script:DiagJobSeq++
    $Job.Seq = $script:DiagJobSeq
    $Job.QueuedAt = Get-Date
    $Job.Item = New-DiagFollowItem $Job.Name "$($Job.Seq)"
    if ($Job.Kind -eq 'Fix') {
        $f = $DiagFixes[$Job.Id]
        $Job.Groups = @(Get-FixGroups $Job.Id $Job.Theme)
        $Job.Reboot = [bool]($f.AskReboot -or $f.Restarts)
        $Job.Lane = [bool]($f.Admin -and -not $f.User -and $Job.Id -ne 'AutoRepair')
        Set-FixState (Get-FixKey $Job.Id $Job.Theme $Job.Arg $Job.RowLabel) 'queued'
    }
    else { $Job.Groups = @($Job.Groups | Where-Object { $_ }); $Job.Reboot = $false; $Job.Lane = $false }
    # Correction administrateur, outil sans droits : session administrateur ouverte avant (une seule autorisation).
    if ($Job.Kind -eq 'Fix' -and $DiagFixes[$Job.Id].Admin -and -not $IsAdmin) { [void](Start-AdminAgent) }
    if ($First) { $script:DiagQueue.Insert(0, $Job) } else { [void]$script:DiagQueue.Add($Job) }
    Start-DiagFollow
    if ($First) { $script:DiagRun.Queue.Insert(0, $Job.Item) } else { [void]$script:DiagRun.Queue.Add($Job.Item) }
    Update-FollowPanel
    if ($script:DiagRunning.Count) { Write-Log "En file d'attente : $($Job.Name) ($($script:DiagQueue.Count) en attente, $($script:DiagRunning.Count) en cours)" }
    Invoke-DiagSchedule
    if ($script:DiagQueue -contains $Job -and -not $Job.Quiet) { Show-Toast "En attente ($($script:DiagQueue.Count)) : « $($Job.Name) »" 'info' }
}

# La tâche peut-elle démarrer maintenant ? (nombre, familles, fenêtre libre, redémarrage en dernier)
function Test-DiagJobCanStart([hashtable]$Job) {
    $running = @($script:DiagRunning)
    if ($running.Count -ge $DiagMaxParallel) { return $false }
    if (@($running | Where-Object { $_.Groups -contains '*' }).Count) { return $false }
    if ($Job.Groups -contains '*' -and $running.Count) { return $false }
    if (-not $Job.Lane -and $script:DiagUiActive) { return $false }
    foreach ($g in $Job.Groups) { if (@($running | Where-Object { $_.Groups -contains $g }).Count) { return $false } }
    # Réparation système : après toutes les autres, seules celles qui redémarrent le poste passent ensuite.
    if ($Job.Last -and ($running.Count -or @($script:DiagQueue | Where-Object { -not $_.Last -and -not $_.Reboot }).Count)) { return $false }
    if ($Job.Reboot -and ($running.Count -or @($script:DiagQueue | Where-Object { -not $_.Reboot }).Count)) { return $false }
    $true
}

# Devenue inutile pendant l'attente : logiciel désinstallé entre-temps, même correction déjà faite.
# Pas de test sur l'existence du fichier : un logiciel mis à jour change souvent de dossier (Chrome, Teams, Discord…)
# et le script de réparation le retrouve quand même.
function Get-DiagJobObsolete([hashtable]$Job) {
    if ($Job.Kind -eq 'Fix' -and -not $Job.Arg -and -not $Job.Chain -and $Job.Id -ne 'AutoRepair') {
        $d = $script:DiagDone["$($Job.Id)|"]
        if ($d -and $d -gt $Job.QueuedAt) { return "déjà faite à $('{0:HH:mm}' -f $d)" }
    }
    if ($Job.Kind -ne 'Fix' -or $Job.Chain -or -not $Job.Arg) { return $null }
    $gone = Get-SessionTargetTime $script:DiagRemoved $Job.Arg
    if ($gone) { return "logiciel désinstallé à $('{0:HH:mm}' -f $gone)" }
    $done = Get-SessionTargetTime $script:DiagDone $Job.Arg $Job.Id
    if ($done -and $done -gt $Job.QueuedAt) { return "déjà faite à $('{0:HH:mm}' -f $done)" }
    $null
}

# Lance tout ce qui peut l'être, dans l'ordre de la file. Rappelée à chaque ajout et à chaque fin.
function Invoke-DiagSchedule {
    if ($script:DiagScheduling) { $script:DiagScheduleAgain = $true; return }
    $script:DiagScheduling = $true
    try {
        do {
            $script:DiagScheduleAgain = $false
            $ui = $null
            # Plus que la réparation système : étapes suivantes de « Tout corriger » proposées avant elle.
            if ($script:DiagNextPending.Count -and $script:DiagQueue.Count -and -not $script:DiagRunning.Count -and -not @($script:DiagQueue | Where-Object { -not $_.Last -and -not $_.Reboot }).Count) { [void](Request-DiagPendingNext) }
            foreach ($j in @($script:DiagQueue)) {
                if ($script:DiagRunning.Count -ge $DiagMaxParallel) { break }
                $why = Get-DiagJobObsolete $j
                if ($why) { Skip-DiagJob $j $why; continue }
                if (-not (Test-DiagJobCanStart $j)) { continue }
                $script:DiagQueue.Remove($j)
                if ($script:DiagRun) { $script:DiagRun.Queue.Remove($j.Item) }
                if ($j.Lane) { Start-DiagLaneJob $j } else { $ui = $j; break }
            }
            if ($ui) {
                # Action dans la fenêtre : la file reste ouverte pendant ce temps (corrections administrateur lancées à côté).
                $script:DiagScheduling = $false
                try { Invoke-DiagUiJob $ui }
                catch { Write-Log "$($ui.Name) : $($_.Exception.Message)" 'ERROR' }   # la suite de la file continue
                finally { $script:DiagScheduling = $true }
                $script:DiagScheduleAgain = $true
            }
        } while ($script:DiagScheduleAgain)
    }
    finally { $script:DiagScheduling = $false }
    # File vide : étapes suivantes de « Tout corriger » (une question), puis redémarrage (une question) s'il n'en reste plus.
    if (-not $script:DiagRunning.Count -and -not $script:DiagQueue.Count) { if (-not (Request-DiagPendingNext)) { Complete-DiagFollow; Request-DiagPendingReboot } }
    elseif ($script:DiagRun) { Update-FollowPanel }
    # Nouvelle analyse des thèmes dont plus aucune correction n'est en cours ni en attente (une seule par thème).
    Invoke-DiagRechecks
}

function Skip-DiagJob([hashtable]$Job, [string]$Why) {
    $script:DiagQueue.Remove($Job)
    if ($script:DiagRun) { $script:DiagRun.Queue.Remove($Job.Item) }
    Set-FixState (Get-FixKey $Job.Id $Job.Theme $Job.Arg $Job.RowLabel) ''
    Add-DiagHistory $Job.Name $true "non lancée, plus nécessaire : $Why" $null -Skipped
    Write-Log "  Non lancée (plus nécessaire) : $($Job.Name) · $Why"
}

function Invoke-DiagUiJob([hashtable]$Job) {
    [void]$script:DiagRunning.Add($Job)
    $script:DiagUiActive = $true
    try {
        if ($Job.Kind -eq 'Action') { Invoke-QueuedActionNow $Job.Name $Job.Do $Job.Data }
        else { Invoke-DiagFixTracked $Job.Id $Job.Theme $Job.Arg $Job.RowLabel -Confirmed:([bool]$Job.Confirmed) }
    }
    finally { $script:DiagUiActive = $false; $script:DiagRunning.Remove($Job) }
}

# Action d'un menu ou d'un outil : carte « En cours », file d'attente et bilan, comme les corrections.
# Les questions sont posées avant ; $Do reçoit $Data, renvoie le texte du résultat, lève une erreur en cas d'échec.
# $Groups : familles (voir Get-FixGroups) ; « * » pour une action qui doit tourner seule.
function Invoke-QueuedAction([string]$Name, [scriptblock]$Do, $Data, [string[]]$Groups) {
    if (@(@($script:DiagQueue) + @($script:DiagRunning) | Where-Object { $_ -and $_.Kind -eq 'Action' -and $_.Name -eq $Name }).Count) { Show-Toast "« $Name » est déjà en cours ou dans la file d'attente" 'info'; return }
    Add-DiagJob @{ Kind = 'Action'; Name = $Name; Do = $Do; Data = $Data; Groups = @($Groups) }
}
function Invoke-QueuedActionNow([string]$Name, [scriptblock]$Do, $Data) {
    Write-Log "Action : $Name"
    Start-DiagFollow
    $card = New-DiagFollowItem $Name $Name
    $card.StartedAt = Get-Date; $card.State = 'Cours'
    $StopRequests.Remove((Get-StopKey $card))
    [void]$script:DiagRun.Active.Add($card)
    $prevItem = $script:CurrentItem; $prevName = $script:CurrentItemName
    $script:CurrentItem = $card; $script:CurrentItemName = $Name
    Update-FollowPanel
    $failed = $false
    try {
        $text = & $Do $Data | Select-Object -Last 1
        if (-not $text) { $text = 'Fait' }
        Write-Log "  OK - $Name : $text"
        Show-Toast "$Name : $text"
    }
    catch { $failed = $true; $text = $_.Exception.Message; Write-Log "  ERREUR - $Name : $text" 'ERROR'; Show-Toast "$Name : échec (voir le journal)" 'err' }
    finally {
        $script:CurrentItem = $prevItem; $script:CurrentItemName = $prevName
        Add-DiagHistory $Name (-not $failed) "$text" $card.StartedAt
        if ($script:DiagRun) { $script:DiagRun.Active.Remove($card); Update-FollowPanel }
    }
    $script:LastActionFailed = $failed
}

# --- Une correction en trois temps : préparation (fenêtre), exécution (file séparée ou fenêtre), fin (fenêtre).
# Préparation : carte « En cours » et script administrateur (relevé d'annulation, point de restauration compris).
function New-DiagFixRun([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel, [switch]$Batch) {
    $f = $DiagFixes[$Id]
    $leaf = Get-ArgLeaf $Arg
    $label = if ($leaf) { "$($f.Label) · $leaf" } else { $f.Label }
    $run = @{ Id = $Id; Theme = $Theme; Arg = $Arg; RowLabel = $RowLabel; F = $f; Label = $label; Batch = [bool]$Batch; Body = $null; ProtResult = $null }
    if (-not $f.User) {
        $body = $f.Admin
        if ($Arg) { $body = "`$FixArg = $(ConvertTo-PsLiteral $Arg)`r`n$body" }
        $protect = Get-FixProtection $Id
        if ($protect) {
            $run.ProtResult = Get-ResultFile 'Protection'
            $body = (New-ProtectionScript $Id $f.Label $Theme $protect $run.ProtResult) + "`r`n" + $body
        }
        $run.Body = $body
    }
    Write-Log "Diagnostic · correction : $label"
    Start-DiagFollow
    $card = New-DiagFollowItem $label $Id
    $card.StartedAt = Get-Date; $card.State = 'Cours'
    $StopRequests.Remove((Get-StopKey $card))
    [void]$script:DiagRun.Active.Add($card)
    $run.Card = $card
    Update-FollowPanel
    $run
}

# $Arg : cible de la correction (FixArg de la ligne), $RowLabel : point concerné (réparation automatique).
# -Batch : étape d'une réparation automatique (pas de question sauf KeepConfirm, pas de nouvelle analyse).
# -Confirmed : question déjà posée (au clic, ou étape suivante acceptée après un échec).
# Exécution dans la fenêtre : corrections à cocher, étapes de la réparation automatique, scénarios.
function Invoke-DiagFixNow([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel, [switch]$Batch, [switch]$Confirmed) {
    if ($Id -eq 'AutoRepair') { Invoke-AutoRepair $Theme $RowLabel; return }
    $f = $DiagFixes[$Id]
    # Issue lue par les scénarios (Invoke-DiagScenario) : 'annulée' tant que la correction n'a pas été lancée.
    $script:LastFixOutcome = 'annulée'
    # Simple ouverture (rapport) : possible pendant un panier, et rien dans le journal d'intervention.
    if ($f.NoJournal) {
        try { $text = & $f.User | Select-Object -Last 1; Show-Toast "$($f.Label) : $text" 'info' } catch { Show-Toast "$($f.Label) : $($_.Exception.Message)" 'err' }
        return
    }
    $label = if ($Arg) { "$($f.Label) · $(Get-ArgLeaf $Arg)" } else { $f.Label }
    if ($Confirmed) { if ($f.NeedsArg -and -not $Arg) { return } }
    elseif (-not (Confirm-DiagFix $Id $Arg $label -Batch:$Batch)) { return }
    $run = New-DiagFixRun $Id $Theme $Arg $RowLabel -Batch:$Batch
    $prevItem = $script:CurrentItem; $prevName = $script:CurrentItemName
    $script:CurrentItem = $run.Card; $script:CurrentItemName = $run.Label
    $text = $null; $err = $null; $code = 0
    try {
        if ($f.User) { $script:FixArg = $Arg; $text = & $f.User | Select-Object -Last 1 }
        else { $code = Invoke-Elevated $run.Body -Follow }
    }
    catch { $err = $_.Exception.Message }
    finally { $script:CurrentItem = $prevItem; $script:CurrentItemName = $prevName }
    Complete-DiagFixRun $run $code $text $err
}

# Fin : résultat, bilan, journal, étape suivante proposée après un échec, nouvelle analyse du thème.
function Complete-DiagFixRun($Run, $Code, $Text, [string]$Err) {
    $f = $Run.F; $Id = $Run.Id; $Theme = $Run.Theme; $Arg = $Run.Arg; $label = $Run.Label
    $failed = $false; $cancelled = $false; $text = $Text; $noChange = $false; $serviceOnly = $false
    try {
        if ($Err) { throw $Err }
        if ($f.User) { $cancelled = "$text" -in $FixCancelTexts }
        else {
            if ($Run.ProtResult) { Write-ProtectionResult $f.Label @(Read-ResultFile $Run.ProtResult) }
            # Code 10 : le script n'a rien eu à changer (déjà en ordre) : ni échec, ni point noté réglé.
            # Raison donnée par le script : dernière ligne de son détail (« fichiers gardés : service actif », etc.).
            if ($Code -eq $FixNoChangeCode) {
                $noChange = $true
                $why = if ($script:ElevatedDetail -and (Test-Path -LiteralPath $script:ElevatedDetail)) { "$(@(Get-Content -LiteralPath $script:ElevatedDetail -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() } | Select-Object -Last 1))".Trim() }
                $text = if ($why) { "Rien à faire : $why" } else { 'Rien à faire : déjà en ordre (le point n''est pas noté réglé)' }
            }
            # Code 11 : « Désinstaller » n'a trouvé qu'un service, arrêté et désactivé (réversible) : pas une désinstallation.
            elseif ($Code -eq $FixServiceOnlyCode) { $serviceOnly = $true; $text = 'Service arrêté et désactivé (aucun logiciel à désinstaller, réversible)' }
            elseif ($Code -ne 0) { throw $(if ($script:ElevatedError) { $script:ElevatedError } else { "code $Code" }) }
        }
        if (-not $text) { $text = 'Fait' }
        Write-Log "  OK - $label : $text"
        Show-Toast "$label : $text"
    }
    catch {
        $text = $_.Exception.Message
        # Installation en échec d'un logiciel qui n'est pas là : rien n'a été réglé, ce n'est pas une réussite.
        if ("$($Run.RowLabel)" -match '^Installation (qui échoue|échouée)' -and $text -match 'Aucun logiciel installé ne correspond|introuvable \(logiciel désinstallé') { $text = "« $Arg » n'est pas installé : c'est son installation, relancée par un autre logiciel, qui échoue. Rien à désinstaller : chercher quel logiciel la relance" }
        # Cible disparue : service supprimé, ou plus rien à désinstaller. Pas pour « Réparer le logiciel » : « aucun logiciel
        # ne correspond » y désigne souvent un composant de Windows, et l'étape suivante doit être proposée.
        # Seulement pour les corrections de logiciel : « Service introuvable (logiciel désinstallé ?) » d'un correctif de
        # service n'est pas une réussite (aucun service n'a été démarré).
        if ($Id -in 'AppRepair', 'AppUninstall' -and ($text -match 'introuvable \(logiciel désinstallé' -or ($Id -eq 'AppUninstall' -and $text -match 'Aucun logiciel installé ne correspond'))) {
            $text = "déjà retiré, rien à faire ($text)"
            Write-Log "  $label : $text"
        }
        else {
            $failed = $true
            # Étape normale d'une chaîne ou arrêt volontaire : avertissement, pas erreur de l'outil.
            $lvl = if ($text -match 'Arrêté par le technicien|bouton proposé ensuite|étape suivante proposée') { 'WARN' } else { 'ERROR' }
            Write-Log "  ÉCHEC - $label : $text" $lvl; Show-Toast "$label : échec (voir le journal)" 'err'
        }
    }
    finally {
        Add-DiagHistory $label (-not $failed) "$text" $Run.Card.StartedAt
        if ($script:DiagRun) { $script:DiagRun.Active.Remove($Run.Card); Update-FollowPanel }
    }
    # Correction « à cocher » refermée sans rien faire : ni notée réparée, ni nouvelle analyse.
    if ($cancelled) { $script:LastFixOutcome = 'annulée'; return }
    $script:LastFixOutcome = if ($failed) { 'échec' } else { 'ok' }
    $script:LastFixText = "$text"
    $script:LastFixNoChange = $noChange
    Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = $label }) $text $failed
    if (-not $failed) {
        $script:DiagDone["$Id|$Arg"] = Get-Date
        if ($Id -eq 'AppUninstall' -and $Arg -and -not $serviceOnly) { $script:DiagRemoved[$Arg] = Get-Date }
    }
    if (-not $failed -and -not $serviceOnly -and -not $noChange -and $Id -in 'AppRepair', 'AppUninstall' -and $Arg) { Save-AppRepair $Arg }
    if (-not $failed -and $Id -eq 'DriverUpdate') { Save-DriverCheck }
    # Échec : l'étape suivante (désinstaller le logiciel, désactiver le service…) est proposée tout de suite, au lieu
    # d'attendre une nouvelle analyse ; acceptée, elle passe en tête de la file d'attente. Lancée par « Tout corriger » :
    # gardée pour une seule question, quand la file est vide.
    $bulk = $script:DiagBulkKeys.ContainsKey((Get-FixKey $Id $Theme $Arg $Run.RowLabel))
    if ($failed -and -not $Run.Batch) { Request-NextDiagFix $Id $Theme $Arg $Run.RowLabel $label $text -Bulk:([bool]$bulk) }
    $removed = -not $failed -and -not $serviceOnly -and $Id -eq 'AppUninstall' -and $Arg -and $text -notlike 'déjà retiré*'
    # Logiciel désinstallé : ce qui le réinstalle ou le relance (Gaming Services pour Xbox, Armoury Crate…) proposé aussitôt.
    if ($removed) { Request-RelaunchRemoval $Arg $Theme }
    # Logiciel désinstallé, ou déjà retiré : ses fichiers restants supprimés d'office (139, dossier libre seulement).
    if ($removed) { Request-LeftoverRemoval $Arg $Theme -AfterUninstall }
    elseif (-not $failed -and $Arg -and $Id -in 'AppRepair', 'AppUninstall' -and $text -like 'déjà retiré*') { Request-LeftoverRemoval $Arg $Theme }
    if (-not $failed -and $f.AskReboot -and $bulk) { [void]$script:DiagRebootPending.Add("$label : $($f.AskReboot)") }
    elseif (-not $failed -and $f.AskReboot -and (Show-XMessage "$($f.AskReboot)`n`nRedémarrer maintenant ?" "XPhare · $label" 'YesNo' 'Question') -eq 'Yes') {
        & shutdown.exe /r /t 30 /c 'Redémarrage demandé depuis XPhare'
        if ($LASTEXITCODE) { Write-Log "Redémarrage refusé par Windows (code $LASTEXITCODE) : redémarrer à la main" 'ERROR'; Show-Toast "Redémarrage impossible (code $LASTEXITCODE)" 'err' }
        else { Write-Log 'Redémarrage dans 30 secondes'; Show-Toast 'Redémarrage dans 30 secondes' 'info' }
    }
    if ($Run.Batch) { return }
    # Points que cette correction devait régler : relus après la nouvelle analyse du thème, faite quand plus aucune
    # correction de ce thème n'est en cours ni en attente (Invoke-DiagRechecks) ; effet noté (solutions qui ont marché).
    # Point toujours là : correction notée « essayée sans effet », la suivante de sa chaîne sera proposée.
    # Seulement les points visés : la ligne d'où vient la correction, et celles du même bouton sur la même cible
    # (une désinstallation de League of Legends ne règle pas « Xbox Service »).
    $rl = "$($Run.RowLabel)"
    $pending = @(if ($Theme -and $script:DiagResults.Contains($Theme)) {
        $script:DiagResults[$Theme].Rows | Where-Object { $_.State -ne 'ok' -and (($rl -and $_.Label -eq $rl) -or ($_.Fix -eq $Id -and (-not $Arg -or (Test-SameTarget "$($_.FixArg)" $Arg)))) } |
            ForEach-Object { @{ Label = $_.Label; Id = Get-DiagRowId $_ } } })
    if ($Theme) {
        if (-not $failed) {
            if (-not $noChange) { foreach ($p in $pending) { Save-RowFix $Theme $p.Label } }
            foreach ($p in $pending) { $k = "$Theme|$($p.Label)"; $script:DiagTried[$k] = @(@($script:DiagTried[$k]) + $Id | Where-Object { $_ } | Sort-Object -Unique) }
        }
        # Réparation système demandée par plusieurs thèmes : tous relus.
        if ($Id -eq 'SystemRepair') { foreach ($o in @($script:SystemRepairThemes | Where-Object { $_ -ne $Theme })) { Add-DiagRecheck $o $Id $failed @() $true }; $script:SystemRepairThemes = @() }
        # Fichiers restants : aucun point du thème à relire (la ligne a déjà disparu), pas de nouvelle analyse.
        if ($Id -notlike 'AppLeftovers*') { Add-DiagRecheck $Theme $Id $failed $pending ([bool]$f.NoLearn) }
    }
    # Correction lancée depuis le contrôle du poste : contrôle refait (sauf ouverture d'une page ou redémarrage).
    elseif ($script:View -eq 'Check' -and $Id -notin 'Reboot', 'BitLockerOpen', 'StorageOpen', 'WuOpen') { Show-Check }
}

