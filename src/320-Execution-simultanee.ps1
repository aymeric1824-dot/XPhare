#region Exécution simultanée
# Files exécutées en même temps. Les installations restent l'une après l'autre (Windows Installer n'en accepte
# qu'une à la fois) ; Windows Update (et la réparation, qui utilise les mêmes composants) et les réglages
# avancent en parallèle. Ce qui dépend des logiciels installés (favoris, épingles, menu Démarrer, applications
# par défaut) forme la file « Fin du panier », lancée dès que les logiciels sont posés, sans attendre les
# mises à jour (Invoke-Queue) ; le nettoyage passe en tout dernier.
function Get-RunLane($Item) {
    if ($Item.Type -eq 'Bookmarks') { return 'Fin' }
    # Logiciels Internet : leurs propres files, en parallèle des installateurs locaux (téléchargements simultanés).
    # Microsoft 365 à part : long téléchargement, sans Windows Installer (pas de conflit avec les autres).
    if ($Item.Type -eq 'Web') { return $(if ($Item.Path -eq 'Microsoft365') { 'Microsoft 365' } else { 'Internet' }) }
    if ($Item.Type -in 'Setup', 'Driver', 'Script') { return 'Installations' }
    if ($Item.Type -ne 'System') { return 'Réglages' }
    if ($Item.Path -in 'Uninstall', 'Bloat', 'AppsUpdate', 'OemUpdate') { return 'Installations' }
    if ($Item.Path -in 'Update', 'Repair') { return 'Windows Update' }
    if ($Item.Path -in 'Taskbar', 'StartMenu', 'DefaultApps', 'CleanTemp') { return 'Fin' }
    'Réglages'
}

# Fonctions remplacées dans les files : l'interface ne se modifie que depuis la fenêtre, par messages.
$LaneOverrides = @{
    'Write-Log'      = 'param([string]$Message, [string]$Level = "INFO") $n = $script:CurrentItemName; if ($n -and $Message -match "(?s)^(\s*)(.*)$") { $Message = $matches[1] + "[$n] " + $matches[2] }; $UiQueue.Enqueue(@("log", $Message, $Level))'
    'Show-Toast'     = 'param([string]$Text, [string]$Kind = "ok") $UiQueue.Enqueue(@("toast", $Text, $Kind))'
    'Send-Attention' = '$UiQueue.Enqueue(@(, "attention"))'
    'Update-UI'      = ''
    # Les attentes sont partagées ($SkipWaits, synchronisé) : seul l'affichage du bouton passe par la fenêtre.
    'Update-SkipButton' = '$UiQueue.Enqueue(@(, "waits"))'
    'Send-Progress'  = 'param($Data) if ($script:CurrentItem) { $UiQueue.Enqueue(@("progress", $script:CurrentItem, $Data)) }'
}
$NoCopyVariables = 'args', 'input', 'MyInvocation', 'PSBoundParameters', 'PSCommandPath', 'PSScriptRoot', 'this', '_', 'PSItem', 'Actions', 'SystemActions', 'StatusText', 'foreach', 'switch', 'Matches', 'LASTEXITCODE', 'Error', 'ExecutionContext', 'Host', 'PID', 'PWD', 'true', 'false', 'null'

# Espace d'exécution d'une file : fonctions du script (sauf celles remplacées) et variables du script.
# $Functions : remplacements en plus (texte de la fonction) ; $Variables : variables propres à la file.
function New-LaneSessionState($Queue, $Shared, [hashtable]$Functions, [hashtable]$Variables) {
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $over = @{}; foreach ($k in $LaneOverrides.Keys) { $over[$k] = $LaneOverrides[$k] }
    if ($Functions) { foreach ($k in $Functions.Keys) { $over[$k] = "$($Functions[$k])" } }
    foreach ($f in Get-ChildItem function: | Where-Object { $_.ScriptBlock.File -eq $PSCommandPath -and -not $over.ContainsKey($_.Name) }) {
        $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $f.Name, $f.Definition))
    }
    foreach ($k in $over.Keys) { $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $k, $over[$k])) }
    foreach ($v in Get-Variable -Scope Script) {
        if ($NoCopyVariables -contains $v.Name -or ($v.Options -band ([Management.Automation.ScopedItemOptions]'ReadOnly, Constant'))) { continue }
        $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry $v.Name, $v.Value, ''))
    }
    $vars = @{ UiQueue = $Queue; UiShared = $Shared }
    if ($Variables) { foreach ($k in $Variables.Keys) { $vars[$k] = $Variables[$k] } }
    foreach ($k in $vars.Keys) { $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry $k, $vars[$k], '')) }
    $iss
}

# Une file : espace d'exécution séparé, avec les fonctions et variables du script. Les blocs de script
# (actions) y sont recréés : un bloc créé dans la fenêtre ne doit pas s'exécuter depuis un autre fil.
function Start-Lane([string]$Name, $Items, $Queue, $Shared) {
    # Noms distincts de $Actions / $SystemActions : PowerShell ignore la casse des variables.
    $actionText = @{}; foreach ($k in $Actions.Keys) { $actionText[$k] = $Actions[$k].ToString() }
    $systemCopy = [ordered]@{}
    foreach ($k in $SystemActions.Keys) { $a = @{}; foreach ($p in $SystemActions[$k].Keys) { $x = $SystemActions[$k][$p]; $a[$p] = if ($x -is [scriptblock]) { @{ Code = $x.ToString() } } else { $x } }; $systemCopy[$k] = $a }
    $iss = New-LaneSessionState $Queue $Shared $null @{ LaneItems = @($Items); ActionSource = $actionText; SystemSource = $systemCopy }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        $StatusText = New-Object psobject   # controle-ok : file à part, sans fenêtre : remplaçant voulu
        Add-Member -InputObject $StatusText -MemberType ScriptProperty -Name Text -Value { '' } -SecondValue { param($v) $UiQueue.Enqueue(@('status', "$v")) }
        $Actions = @{}; foreach ($k in $ActionSource.Keys) { $Actions[$k] = [scriptblock]::Create($ActionSource[$k]) }
        $SystemActions = [ordered]@{}
        foreach ($k in $SystemSource.Keys) {
            $a = @{}
            foreach ($p in $SystemSource[$k].Keys) { $x = $SystemSource[$k][$p]; $a[$p] = if ($x -is [hashtable] -and $x.ContainsKey('Code')) { [scriptblock]::Create($x.Code) } else { $x } }
            $SystemActions[$k] = $a
        }
        foreach ($it in $LaneItems) {
            $script:CurrentItemName = $it.Name
            $script:CurrentItem = $it
            $UiQueue.Enqueue(@('start', $it))
            try { $msg = & $Actions[$it.Type] $it.Path | Select-Object -Last 1; $UiQueue.Enqueue(@('ok', $it, "$msg")) }
            catch { $UiQueue.Enqueue(@('err', $it, $_.Exception.Message)) }
            $script:CurrentItemName = $null
            $script:CurrentItem = $null
        }
    }.ToString())
    @{ Name = $Name; PS = $ps; RS = $rs; Handle = $ps.BeginInvoke(); Items = @($Items) }
}

# Messages des files, appliqués dans la fenêtre.
function Invoke-LaneMessage($Msg, $Run) {
    switch ($Msg[0]) {
        'log'       { Write-Log $Msg[1] $Msg[2] }
        'toast'     { Show-Toast $Msg[1] $Msg[2] }
        'attention' { Send-Attention }
        'status'    { $StatusText.Text = $Msg[1] }
        'waits'     { Update-SkipButton }
        'progress'  { Set-ItemFollow $Msg[1] $Msg[2] }
        'start'     { Start-RunItem $Msg[1] $Run }
        'ok'        { Complete-RunItem $Msg[1] $Run $Msg[2] $false }
        'err'       { Complete-RunItem $Msg[1] $Run $Msg[2] $true }
    }
}

function Start-RunItem($Item, $Run) {
    $Item.StartedAt = Get-Date
    $StopRequests.Remove((Get-StopKey $Item))
    # Installateur : programmes installés notés avant, pour vérifier ensuite qu'il a réellement installé quelque chose.
    $Item.Before = if ($Item.Type -eq 'Setup') { @(Get-InstalledApps | ForEach-Object { "$($_.Key)|$($_.Name)|$($_.Version)" }) }
    Set-ItemState $Item 'Cours'
    [void]$Run.Active.Add($Item)   # l'élément lui-même : deux éléments peuvent porter le même nom
    $StatusText.Text = "En cours · $(($Run.Active | ForEach-Object Name) -join ' · ')"
    Write-Log "▸ [$($Types[$Item.Type].Label)] $($Item.Name)  -  $($Item.Where)"
    if ($script:FollowRun) { try { Update-FollowPanel } catch {} }
}

# Installateur terminé « sans erreur » : vérifié dans les programmes installés (nouveau ou mis à jour pendant son
# exécution, ou reconnu comme installé). Rien de tout cela : échec, l'installateur a rendu la main sans installer.
# Renvoie le texte complété, ou $null si l'installation n'est pas constatée.
function Test-SetupResult($Item, [string]$Text) {
    if ($null -eq $Item.Before) { return $Text }   # pas d'état « avant » : rien à comparer
    $after = @(Get-InstalledApps)
    $script:Installed = $after
    $prev = @{}; foreach ($x in $Item.Before) { $prev[$x] = $true }
    $new = @($after | Where-Object { -not $prev.ContainsKey("$($_.Key)|$($_.Name)|$($_.Version)") } |
        ForEach-Object { "$($_.Name)$(if ($_.Version -and "$($_.Name)" -notlike "*$($_.Version)*") { " $($_.Version)" })" } | Sort-Object -Unique)
    if ($new.Count) { return "$Text · vérifié : $(($new | Select-Object -First 4) -join ', ')$(if ($new.Count -gt 4) { " (+$($new.Count - 4))" }) dans les programmes installés" }
    $file = Get-Item -LiteralPath $Item.Path -ErrorAction SilentlyContinue
    $hit = if ($file) { Find-Installed $file }
    if ($hit) { return "$Text · vérifié : $hit présent dans les programmes installés (déjà à jour ou réinstallé à l'identique)" }
    $null
}

function Complete-RunItem($Item, $Run, [string]$Text, [bool]$Failed) {
    if (-not $Failed -and $Item.Type -eq 'Setup') {
        $checked = try { Test-SetupResult $Item $Text } catch { $Text }
        if ($null -eq $checked) {
            $Failed = $true
            $Text = "Installateur terminé ($Text), mais aucun logiciel n'est apparu ni n'a changé dans les programmes installés. " +
                    "Raisons possibles : installation annulée ou refusée, installateur qui finit après un redémarrage ou en arrière-plan, ou outil sans installation (portable). " +
                    "Solution : vérifier dans Paramètres › Applications ; s'il est absent, relancer l'élément (bouton Réessayer) ou l'installer à la main pour voir son message"
        }
        else { $Text = $checked }
    }
    $Item.Before = $null
    # Fichier de la clé USB qui ne répond plus (débranchée, faux contact, port USB réinitialisé par une mise à jour
    # du BIOS ou des pilotes) : Windows dit « Un périphérique attaché au système ne fonctionne pas correctement ».
    # Seulement l'erreur de périphérique de Windows, ou une clé devenue illisible : un script de la clé qui échoue
    # avec « introuvable » dans son propre message n'est pas une panne de clé.
    if ($Failed -and ("$($Item.Path)".StartsWith("$Root\", 'OrdinalIgnoreCase') -or @($script:ExtraRoots | Where-Object { "$($Item.Path)".StartsWith("$_\", 'OrdinalIgnoreCase') }).Count)) {
        $drv = [IO.Path]::GetPathRoot($Root)
        $removable = try { (New-Object IO.DriveInfo $drv).DriveType -eq 'Removable' } catch { $false }
        $gone = -not (Test-Path -LiteralPath $Root)
        if ($gone -or ($removable -and $Text -match 'ne fonctionne pas correctement|not functioning|n.est pas prêt|not ready')) {
            $Text = "La clé USB ($($drv.TrimEnd('\'))) ne répond plus : débranchée ou décrochée (faux contact, ou port USB réinitialisé par une mise à jour du BIOS ou des pilotes). " +
                    "Solution : la rebrancher ou, mieux, copier l'outil sur le disque du poste (C:\Utilitaires) et le relancer de là · détail Windows : $Text"
        }
    }
    $Item.Result = $Text
    [void]$Run.Active.Remove($Item)
    if ($Failed) { $Run.Errors++; Set-ItemState $Item 'Erreur'; Write-Log "  ERREUR ($($Item.Name)) - $Text" 'ERROR' }
    else { Set-ItemState $Item 'OK'; Write-Log "  OK ($($Item.Name)) - $Text" }
    Add-JournalEntry $Item $Text $Failed
    # Durée habituelle : seulement les réussites qui ont vraiment fait le travail (« déjà à jour » serait trop court).
    if (-not $Failed -and $Text -notmatch 'déjà à jour|à jour :|Déjà installé') { Add-DurationEntry $Item }
    $Run.Done++
    $Item.FollowCard = $null
    $StopRequests.Remove((Get-StopKey $Item))
    if ($script:FollowRun) { try { Update-FollowPanel } catch {} }
    Update-RunResume
    Set-Progress $Run.Done $Run.Total
    $StatusText.Text = if ($Run.Active.Count) { "En cours · $(($Run.Active | ForEach-Object Name) -join ' · ')" } else { '' }
}

# Un élément dans la fenêtre même (file unique, fin du panier).
function Invoke-RunItem($Item, $Run) {
    Start-RunItem $Item $Run
    $script:CurrentItemName = $Item.Name
    $script:CurrentItem = $Item
    try { $msg = & $Actions[$Item.Type] $Item.Path | Select-Object -Last 1; Complete-RunItem $Item $Run "$msg" $false }
    catch { Complete-RunItem $Item $Run $_.Exception.Message $true }
    finally { $script:CurrentItemName = $null; $script:CurrentItem = $null }
    Update-UI
}

# Mises à jour longues (Windows Update, réparation, HP Image Assistant, winget) : la fin du panier (épingles,
# menu Démarrer, applications par défaut, favoris) ne les attend pas, elle ne dépend que des logiciels posés.
function Test-LongUpdateItem($Item) { $Item.Type -eq 'System' -and $Item.Path -in 'Update', 'Repair', 'OemUpdate', 'AppsUpdate' }

function Invoke-Queue($Queue, $Run) {
    $lanes = [ordered]@{}
    $final = @()
    foreach ($it in $Queue) {
        $l = Get-RunLane $it
        if ($l -eq 'Fin') { $final += $it; continue }
        if (-not $lanes.Contains($l)) { $lanes[$l] = New-Object System.Collections.ArrayList }
        [void]$lanes[$l].Add($it)
    }
    # Installations : logiciels d'abord, puis mise à jour des logiciels (winget, qui met aussi à jour ceux qu'on
    # vient de poser), puis HP Image Assistant (le plus long) : la fin du panier peut commencer plus tôt.
    if ($lanes.Contains('Installations')) {
        $rank = { param($i) if ($i.Type -eq 'System' -and $i.Path -eq 'OemUpdate') { 2 } elseif ($i.Type -eq 'System' -and $i.Path -eq 'AppsUpdate') { 1 } else { 0 } }
        $sorted = New-Object System.Collections.ArrayList
        foreach ($k in 0, 1, 2) { foreach ($i in $lanes['Installations']) { if ((& $rank $i) -eq $k) { [void]$sorted.Add($i) } } }
        $lanes['Installations'] = $sorted
    }
    # Le nettoyage (cache de Windows Update compris) attend tout le reste ; les autres réglages de fin forment
    # leur propre file, lancée dès que les logiciels sont posés.
    $clean = @($final | Where-Object Path -eq 'CleanTemp')
    $final = @($final | Where-Object Path -ne 'CleanTemp')
    $pre = @(foreach ($l in $lanes.Keys) { foreach ($i in $lanes[$l]) { if (-not (Test-LongUpdateItem $i)) { $i } } })
    if ($lanes.Count -ge 2 -or ($lanes.Count -ge 1 -and $final.Count)) {
        Write-Log ("Exécution simultanée : {0}{1}{2}" -f (($lanes.Keys | ForEach-Object { "$_ ($($lanes[$_].Count))" }) -join ' · '),
            $(if ($final.Count) { " · fin du panier ($($final.Count)) dès les logiciels posés, sans attendre les mises à jour" }),
            $(if ($clean.Count) { ' · nettoyage en dernier' }))
        $queueMsgs = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
        $running = New-Object System.Collections.ArrayList
        foreach ($l in $lanes.Keys) { [void]$running.Add((Start-Lane $l $lanes[$l] $queueMsgs $SkipWaits)) }
        $msg = $null
        # Messages des files traités au fil de l'eau ; la fenêtre reste fluide pendant tout le panier.
        $wait = @{ Q = $queueMsgs; Lanes = $running; Run = $Run; Pre = $pre; Final = $final; FinalStarted = $false; FinalInWindow = $false }
        Wait-Ui -Ms 60 -State $wait -Until {
            param($st)
            $m = $null
            # Une erreur sur un message ne doit pas arrêter l'attente des files encore en cours.
            while ($st.Q.TryDequeue([ref]$m)) { try { Invoke-LaneMessage $m $st.Run } catch { Write-Log "Message d'une file non traité : $($_.Exception.Message)" 'ERROR' } }
            # Fin du panier : dès que les logiciels et réglages sont faits (ou que leurs files se sont arrêtées).
            if ($st.Final.Count -and -not $st.FinalStarted) {
                $waiting = @($st.Pre | Where-Object { $_.State -in 'Pret', 'Cours' }).Count
                $preLanes = @($st.Lanes | Where-Object { $_.Name -ne 'Windows Update' -and -not $_.Handle.IsCompleted }).Count
                if (-not $waiting -or -not $preLanes) {
                    $st.FinalStarted = $true
                    $busy = @($st.Lanes | Where-Object { -not $_.Handle.IsCompleted } | ForEach-Object Name)
                    Write-Log "Fin du panier lancée (épingles, menu Démarrer, applications par défaut, favoris)$(if ($busy.Count) { " pendant : $($busy -join ', ')" })"
                    try { [void]$st.Lanes.Add((Start-Lane 'Fin du panier' $st.Final $st.Q $SkipWaits)) }
                    catch { $st.FinalInWindow = $true; Write-Log "Fin du panier : file non créée ($($_.Exception.Message)), faite après les mises à jour." 'WARN' }
                }
            }
            ($st.FinalStarted -or -not $st.Final.Count) -and -not @($st.Lanes | Where-Object { -not $_.Handle.IsCompleted }).Count
        }
        while ($queueMsgs.TryDequeue([ref]$msg)) { Invoke-LaneMessage $msg $Run }
        foreach ($r in $running) {
            try { [void]$r.PS.EndInvoke($r.Handle) } catch { Write-Log "File « $($r.Name) » interrompue : $($_.Exception.Message)" 'ERROR' }
            foreach ($e in $r.PS.Streams.Error) { Write-Log "File « $($r.Name) » : $e" 'ERROR' }
            # Élément jamais terminé (file interrompue) : en erreur.
            foreach ($it in $r.Items | Where-Object { $_.State -in 'Pret', 'Cours' }) { Complete-RunItem $it $Run "File « $($r.Name) » interrompue" $true }
            $r.PS.Dispose(); $r.RS.Dispose()
        }
        Update-SkipButton
        if ($wait.FinalInWindow) { foreach ($it in $final) { Invoke-RunItem $it $Run } }
    }
    else {
        foreach ($l in $lanes.Keys) { foreach ($it in $lanes[$l]) { Invoke-RunItem $it $Run } }
        foreach ($it in $final) { Invoke-RunItem $it $Run }
    }
    foreach ($it in $clean) { Invoke-RunItem $it $Run }
}
#endregion
