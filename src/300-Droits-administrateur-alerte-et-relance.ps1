#region Droits administrateur : alerte et relance
# Demandes d'élévation (fenêtre UAC) prévisibles par élément quand l'outil n'est pas lancé en administrateur.
# Réglage Windows lancé par un script texte = 1 ; les autres réglages concernés sont listés ici.
$ElevationCost = @{ Domain = 1; Update = 1; OemUpdate = 1; AppsUpdate = 1; Bloat = 1; Uninstall = 1; Repair = 1; CleanTemp = 1
                    Rename = 1; LocalUser = 1; OldProfiles = 1; Taskbar = 1; StartMenu = 1; AdsNewUsers = 1; DefaultApps = 1; Browsers = 1; Privacy = 1
                    ServerFeatures = 1; ServerServices = 1; AdNewUser = 1; AdResetPassword = 1; AdUnlock = 1; AdEnable = 1 }

function Get-ElevationPrompts($Queue) {
    foreach ($it in $Queue) {
        $n = switch ($it.Type) {
            { $_ -in 'Setup', 'Web', 'Driver' } { 1 }
            'System' { if ($SystemActions[$it.Path].Script -is [string]) { 1 } elseif ($ElevationCost.ContainsKey($it.Path)) { $ElevationCost[$it.Path] } else { 0 } }
            default { 0 }
        }
        if ($n) { [pscustomobject]@{ Item = $it; Count = $n } }
    }
}

# Compte administrateur dont l'outil n'utilise pas les droits (simple confirmation UAC) ou compte standard (mot de passe).
function Test-AdminCapable { try { [bool](@(whoami.exe /groups) -match 'S-1-5-32-544') } catch { $false } }

# Éléments liés au compte de la session : appliqués par l'outil de la session, pas par un compte administrateur différent.
function Test-SessionItem($Item) { $Item.Type -eq 'Bookmarks' -or ($Item.Type -eq 'System' -and $SystemActions[$Item.Path].User) }

# Avant lancement, sans droits administrateur : nombre de demandes de mot de passe, et relance proposée.
# Renvoie 'continue' (lancer ici), 'cancel', ou 'elevated' (le panier part dans une fenêtre administrateur).
function Confirm-Elevation($Queue) {
    if ($IsAdmin) { return 'continue' }
    $prompts = @(Get-ElevationPrompts $Queue)
    if (-not $prompts.Count) { return 'continue' }
    $total = ($prompts | Measure-Object Count -Sum).Sum
    $capable = Test-AdminCapable
    $what = if ($capable) { 'une confirmation administrateur' } else { 'le mot de passe administrateur' }
    $list = ($prompts | Select-Object -First 14 | ForEach-Object { "•  $($_.Item.Name)$(if ($_.Item.Path -eq 'Uninstall') { ' (une fois par logiciel)' })" }) -join "`n"
    if ($prompts.Count -gt 14) { $list += "`n•  … et $($prompts.Count - 14) autre(s)" }
    $session = @($Queue | Where-Object { Test-SessionItem $_ })
    $note = if (-not $capable -and $session.Count) { "`n`nLes $($session.Count) réglage(s) du compte $env:USERNAME (favoris, barre des tâches…) resteront dans cette fenêtre : ils seront appliqués ici à la fin du panier administrateur." } else { '' }
    $answer = (Show-XMessage ("L'outil n'est pas lancé en administrateur : ce panier va demander $what environ $total fois :`n`n$list`n`nOui : relancer l'outil en administrateur (une seule demande ; le panier est conservé et démarre aussitôt)$note`nNon : continuer ici`nAnnuler : ne rien lancer") ('XPhare · Droits administrateur') ('YesNoCancel') ('Warning') -Countdown $(if ($script:ResumeAnswersId) { 30 } else { 0 }))
    if ($answer -eq 'Cancel') { return 'cancel' }
    if ($answer -eq 'No') { Write-Log "Lancement sans droits administrateur : environ $total demande(s) d'élévation." 'WARN'; return 'continue' }
    # Compte standard : l'administrateur est un autre compte, les réglages de la session restent ici.
    $keep = @(if (-not $capable) { $session })
    # Demande Windows refusée, ou fermée seule faute de réponse (personne devant le poste à la reprise après un
    # redémarrage) : redemandée au lieu d'abandonner sans rien dire (constaté : reprise restée sans suite).
    for ($try = 1; $try -le 5; $try++) {
        $script:ElevationRefused = $false
        if (Start-ElevatedBasket @($Queue | Where-Object { $keep -notcontains $_ }) $keep) { return 'elevated' }
        if (-not $script:ElevationRefused) { return 'cancel' }
        $resume = [bool]$script:ResumeAnswersId
        $text = "La demande de droits administrateur a été refusée, ou s'est fermée sans réponse (la confirmation de Windows se ferme seule au bout de 2 minutes)." +
                $(if ($resume) { "`n`nLa reprise du panier après redémarrage attend cette confirmation." } else { '' }) +
                "`n`nOui : redemander`nNon : continuer ici sans droits administrateur (environ $total demande(s))`nAnnuler : $(if ($resume) { 'plus tard (la reprise reste proposée au prochain lancement)' } else { 'ne rien lancer' })"
        $a = Show-XMessage $text 'XPhare · Droits administrateur' 'YesNoCancel' 'Warning' -Topmost
        if ($a -eq 'Yes') { Write-Log "Droits administrateur redemandés (essai $($try + 1))."; continue }
        if ($a -eq 'No') { Write-Log "Lancement sans droits administrateur après refus : environ $total demande(s) d'élévation." 'WARN'; return 'continue' }
        if ($resume) { Write-Log 'Reprise remise à plus tard : droits administrateur non accordés.' 'WARN' }
        return 'cancel'
    }
    'cancel'
}

# Panier transmis à une nouvelle fenêtre de l'outil lancée en administrateur.
$SharedBasketDir = Join-Path $env:ProgramData 'XPhare'
$SharedBasketFile = $null
# État (Status, sans accents dans le fichier) : attente → recu (la fenêtre administrateur a confirmé) → termine ou annule.
# Un nom unique par transmission (Panier_<identifiant>.json), passé à la fenêtre administrateur : un fichier
# déposé à l'avance par un autre compte ne peut ni bloquer ni remplacer le panier. Il appartient au compte
# de la session qui l'a créé ; les administrateurs peuvent le modifier.
# -RestoreOnly (badge « Relancer en admin ») : la fenêtre administrateur reprend le panier sans le lancer.
function Start-ElevatedBasket($AdminItems, $KeepItems, [switch]$RestoreOnly) {
    $AdminItems = @($AdminItems | Where-Object { $_ })
    $KeepItems = @($KeepItems | Where-Object { $_ })   # @($null) compterait un élément
    $before = Get-Queue   # affectation directe : @(Get-Queue) emballerait la liste une fois de plus
    $script:SharedBasketFile = Join-Path $SharedBasketDir ('Panier_{0}.json' -f [guid]::NewGuid().ToString('N'))
    # Keep : réglages du compte gardés ici, mémorisés aussi par la fenêtre administrateur pour la reprise
    # (un redémarrage pendant le panier administrateur ferme aussi cette fenêtre).
    $state = [ordered]@{ Created = (Get-Date).ToString('o'); By = "$env:USERDOMAIN\$env:USERNAME"; Items = @($AdminItems | ForEach-Object { Get-ItemKey $_ })
                         Keep = @($KeepItems | ForEach-Object { Get-ItemKey $_ }); Mode = $(if ($RestoreOnly) { 'restaurer' } else { 'lancer' }); Status = 'attente'
                         Answers = $script:ResumeAnswersId   # reprise : réponses du lancement d'origine
                         Startup = [bool]$script:StartupMode; Round = $script:StartupRound; Loop = [int]$script:LoopRound }
    try {
        New-Item -ItemType Directory -Path $SharedBasketDir -Force -ErrorAction SilentlyContinue | Out-Null
        Write-StateFile $SharedBasketFile ($state | ConvertTo-Json)
    }
    catch {
        Write-Log "Panier non transmis : $($_.Exception.Message)" 'ERROR'
        [void](Show-XMessage ("Le panier n'a pas pu être transmis à la fenêtre administrateur :`n$($_.Exception.Message)") ('XPhare · Droits administrateur') ('OK') ('Warning'))
        return $false
    }
    try {
        $p = Start-Process powershell.exe -Verb RunAs -PassThru -ErrorAction Stop `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Get-LaunchPath)`" -Panier `"$SharedBasketFile`""
    }
    catch { Remove-Item -LiteralPath $SharedBasketFile -Force -ErrorAction SilentlyContinue; $script:ElevationRefused = $true; Write-Log 'Relance en administrateur annulée (demande refusée ou restée sans réponse).' 'WARN'; return $false }
    Write-Log "Panier transmis à l'outil lancé en administrateur : $($AdminItems.Count) élément(s)."
    foreach ($i in $script:Items) { $i.Selected = $KeepItems -contains $i }
    $script:ManualOrder = $null
    Update-Basket
    Show-Basket
    Set-Running $true
    $StatusText.Text = 'Panier transmis à la fenêtre administrateur…'
    # Sans réglage du compte à appliquer ici, cette fenêtre se ferme dès que l'autre a pris le panier.
    $wanted = if ($KeepItems.Count) { 'termine', 'annule' } else { 'recu', 'termine', 'annule' }
    $status = 'attente'
    # « Ne plus attendre » : abandon de l'attente, la fenêtre administrateur continue de son côté.
    $wait = [hashtable]::Synchronized(@{ Name = 'fenêtre administrateur'; Skip = $false })
    $waitId = [guid]::NewGuid().ToString('N')
    $SkipWaits[$waitId] = $wait
    Update-SkipButton
    $BtnSkip.IsEnabled = $true   # Set-Running désactive le reste de la fenêtre
    while ($true) {
        $s = try { Get-Content -LiteralPath $SharedBasketFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
        if ($s) { $status = "$($s.Status)" }
        if ($wait.Skip) { $status = 'abandon'; break }
        if ($wanted -contains $status -or $p.HasExited) { break }
        if ($status -eq 'recu') { $StatusText.Text = 'Panier administrateur en cours dans l''autre fenêtre : les réglages du compte suivront ici.' }
        for ($i = 0; $i -lt 10; $i++) { Update-UI; Start-Sleep -Milliseconds 200 }
    }
    $SkipWaits.Remove($waitId)
    Update-SkipButton
    Set-Running $false
    if (-not $KeepItems.Count -and $status -in 'recu', 'termine') { $Window.Close(); return $true }
    Remove-Item -LiteralPath $SharedBasketFile -Force -ErrorAction SilentlyContinue
    if ($status -ne 'termine') {
        # Fenêtre administrateur fermée, en échec au démarrage (dossier inaccessible), panier annulé ou attente
        # abandonnée : rien n'est appliqué ici et le panier d'origine est rétabli.
        $why = switch ($status) {
            'annule'  { 'Le panier a été annulé dans la fenêtre administrateur.' }
            'abandon' { 'Attente abandonnée (la fenêtre administrateur continue de son côté).' }
            default   { 'La fenêtre administrateur s''est fermée sans terminer le panier (dossier de l''outil inaccessible pour ce compte ?).' }
        }
        Write-Log "$why Panier rétabli." 'WARN'
        foreach ($i in $script:Items) { $i.Selected = $before -contains $i }
        $script:ManualOrder = New-Object System.Collections.ArrayList (, $before)
        Update-Basket
        Show-Basket
        [void](Show-XMessage ("$why`n`nRien n'a été appliqué dans cette fenêtre : le panier est rétabli.") ('XPhare · Droits administrateur') ('OK') ('Warning'))
        return $true
    }
    Write-Log "Panier administrateur terminé : réglages du compte $env:USERNAME."
    $script:StartupRedo = @(@($s.Redo) | Where-Object { $_ } | ForEach-Object { "$_" })   # démarrage : à refaire après redémarrage
    $script:SkipElevationCheck = $true
    try { Start-Run @($KeepItems) } finally { $script:SkipElevationCheck = $false }
    $true
}

# Retour en utilisateur standard (badge, en administrateur) : le panier est transmis comme pour la relance en
# administrateur, à une fenêtre ouverte sans droits pour le compte de la session. Windows n'a pas d'inverse de
# « Exécuter en tant qu'administrateur » : tâche planifiée temporaire au niveau limité, supprimée aussitôt.
function Start-StandardBasket {
    $sid = Get-InteractiveUserSid
    $account = try { (New-Object Security.Principal.SecurityIdentifier $sid).Translate([Security.Principal.NTAccount]).Value } catch { $null }
    if (-not $account) { Show-Toast 'Compte de la session introuvable : retour en standard impossible' 'err'; return $false }
    $file = Join-Path $SharedBasketDir ('Panier_{0}.json' -f [guid]::NewGuid().ToString('N'))
    $queue = Get-Queue   # affectation d'abord : Get-Queue renvoie la liste d'un bloc, le pipeline ne la détaillerait pas
    $state = [ordered]@{ Created = (Get-Date).ToString('o'); By = "$env:USERDOMAIN\$env:USERNAME"; Items = @($queue | ForEach-Object { Get-ItemKey $_ })
                         Keep = @(); Mode = 'restaurer'; Status = 'attente' }
    $task = "XPhare_Standard_$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        New-Item -ItemType Directory -Path $SharedBasketDir -Force -ErrorAction SilentlyContinue | Out-Null
        Write-StateFile $file ($state | ConvertTo-Json)
        Grant-SessionAccess $file   # la fenêtre standard doit pouvoir y écrire « reçu »
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Get-LaunchPath)`" -Panier `"$file`""
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $task -Action $action -Settings $settings -Principal (New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Limited) -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName $task -ErrorAction Stop
    }
    catch {
        Write-Log "Retour en utilisateur standard impossible : $($_.Exception.Message)" 'ERROR'
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        return $false
    }
    Write-Log "Retour en utilisateur standard ($account) : panier transmis ($(@($state.Items).Count) élément(s))."
    $StatusText.Text = "Ouverture de l'outil en utilisateur standard ($account)…"
    $BtnAdmin.IsEnabled = $false
    # Cette fenêtre se ferme quand l'autre a repris le panier (60 s au plus, sinon elle reste ouverte).
    $status = 'attente'
    for ($i = 0; $i -lt 300 -and $status -ne 'recu'; $i++) {
        $s = try { Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
        if ($s) { $status = "$($s.Status)" }
        Update-UI; Start-Sleep -Milliseconds 200
    }
    Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
    $BtnAdmin.IsEnabled = $true
    $StatusText.Text = ''
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if ($status -eq 'recu') { $Window.Close(); return $true }
    Write-Log 'La fenêtre en utilisateur standard ne s''est pas ouverte : cette fenêtre reste en administrateur.' 'WARN'
    $false
}

# Fenêtre lancée en administrateur avec -Panier : affiche le panier transmis puis le lance.
function Start-SharedBasket {
    # Fichier indiqué après -Panier : accepté seulement s'il est bien un panier de ProgramData\XPhare,
    # créé par le compte de la session (ou un administrateur).
    $i = [array]::IndexOf($script:LaunchArgs, '-Panier')
    $f = if ($i -ge 0 -and $i + 1 -lt $script:LaunchArgs.Count) { "$($script:LaunchArgs[$i + 1])" }
    if (-not $f -or (Split-Path -Leaf $f) -notmatch '^Panier_[0-9a-f]{32}\.json$' -or (Split-Path $f) -ne $SharedBasketDir -or -not (Test-Path -LiteralPath $f)) { return }
    if (-not (Test-TrustedFile $f)) { Write-Log "Panier transmis ignoré : fichier créé par un autre compte ($f)." 'WARN'; return }
    $script:SharedBasketFile = $f
    $s = try { Get-Content -LiteralPath $SharedBasketFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    if (-not $s -or $s.Status -ne 'attente') { return }
    $order = New-Object System.Collections.ArrayList
    foreach ($k in @($s.Items)) { $m = $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1; if ($m) { [void]$order.Add($m) } }
    foreach ($i in $script:Items) { $i.Selected = $order.Contains($i) }
    $script:ManualOrder = if ($order.Count) { $order } else { $null }
    Update-Basket
    Show-Basket
    # Relance par le badge : panier repris tel quel, sans rien lancer.
    if ($s.Mode -eq 'restaurer') {
        Set-SharedBasketStatus 'recu'
        Write-Log "Relancé en administrateur depuis la session de $($s.By) : panier repris ($($order.Count) élément(s))."
        return
    }
    $script:FromSharedBasket = $true
    # Le fichier vient d'une session non administrateur : la liste est montrée avant d'agir.
    $list = ($order | Select-Object -First 20 | ForEach-Object { "•  $($_.Name)" }) -join "`n"
    if ($order.Count -gt 20) { $list += "`n•  … et $($order.Count - 20) autre(s)" }
    # Au premier plan : cachée derrière la fenêtre d'origine, la question passait inaperçue, le technicien relançait,
    # et deux fenêtres administrateur finissaient par lancer le même panier en même temps.
    $answer = (Show-XMessage ("Panier transmis par la session de $($s.By) :`n`n$list`n`nLancer ce panier en administrateur ?") ('XPhare · Panier reçu') ('YesNo') ('Question') -Countdown $(if ($s.Answers -or $s.Startup -or [int]$s.Round -gt 1) { 30 } else { 0 }) -Topmost)
    if ($answer -ne 'Yes') { Write-Log 'Panier reçu de la session : refusé.' 'WARN'; Complete-SharedBasket 'annule'; return }
    # Fenêtre d'origine qui a cessé d'attendre (« Ne plus attendre ») et repris son panier entre-temps : il a pu être
    # relancé ailleurs, il n'est pas lancé une seconde fois ici.
    $now = try { Get-Content -LiteralPath $SharedBasketFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { $null }
    if (-not $now -or "$($now.Status)" -ne 'attente') {
        Write-Log 'Panier reçu de la session : abandonné entre-temps par la fenêtre d''origine, non lancé.' 'WARN'
        [void](Show-XMessage "Ce panier a été repris par la fenêtre d'origine pendant l'attente (« Ne plus attendre ») : il n'est pas lancé ici, pour ne pas le lancer deux fois.`n`nRelancer depuis la fenêtre d'origine si besoin." 'XPhare · Panier reçu' 'OK' 'Warning' -Topmost)
        $script:FromSharedBasket = $false
        return
    }
    Set-SharedBasketStatus 'recu'
    Write-Log "Panier reçu de la session de $($s.By) : $($order.Count) élément(s)."
    $script:ResumeExtra = @(@($s.Keep) | Where-Object { $_ } | ForEach-Object { "$_" })
    if ($s.Answers) { $script:ResumeAnswersId = "$($s.Answers)" }
    if ($s.Startup) { $script:StartupMode = $true; $script:StartupRound = [Math]::Max(1, [int]$s.Round) }
    if ([int]$s.Loop -gt 0) { $script:LoopRound = [int]$s.Loop }
    try { Start-Run (Get-Queue) } finally { $script:ResumeExtra = @() }
}

# Démarrage : éléments à refaire après le redémarrage, transmis à la fenêtre de la session.
function Set-SharedBasketRedo([string[]]$Keys) {
    try {
        $s = Get-Content -LiteralPath $SharedBasketFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $s | Add-Member -NotePropertyName Redo -NotePropertyValue @($Keys) -Force
        Write-StateFile $SharedBasketFile ($s | ConvertTo-Json)
    } catch { Write-Log "Panier partagé non mis à jour (l'autre fenêtre peut rester en attente) : $($_.Exception.Message)" 'WARN' }
}

function Set-SharedBasketStatus([string]$Status) {
    try {
        $s = Get-Content -LiteralPath $SharedBasketFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $s.Status = $Status
        Write-StateFile $SharedBasketFile ($s | ConvertTo-Json)
    } catch { Write-Log "Panier partagé non mis à jour (l'autre fenêtre peut rester en attente) : $($_.Exception.Message)" 'WARN' }
}

# Fin (ou annulation) du panier administrateur : la fenêtre de la session reprend la main.
function Complete-SharedBasket([string]$Status = 'termine') {
    if (-not $script:FromSharedBasket) { return }
    $script:FromSharedBasket = $false
    Set-SharedBasketStatus $Status
}

# Lancement annulé (question refusée, vérification) : signalé aussi à la session qui a transmis le panier.
function Stop-RunCancelled {
    $script:ResumeAnswersId = $null
    if ($script:StartupMode) { $script:StartupMode = $false; Write-Log 'Démarrage interrompu : lancement annulé.' 'WARN' }
    Update-Basket
    Show-Toast 'Lancement annulé' 'info'
    Complete-SharedBasket 'annule'
}
#endregion

