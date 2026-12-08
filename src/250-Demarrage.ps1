#region Démarrage
# Panier « Démarrage » : les éléments essentiels, enregistrés depuis le panier, lancés d'un clic sur un poste neuf.
# Toutes les questions sont posées au départ ; le poste redémarre ensuite seul autant que nécessaire (mises à jour,
# BIOS, domaine), la préparation reprenant à chaque ouverture de session, jusqu'à $StartupMaxRounds tours.
$StartupFile = Join-Path $RootPath 'XPhare_Demarrage.json'
$StartupMaxRounds = 5
$script:StartupMode = $false
$script:StartupRound = 1
$script:StartupRedo = @()
# Panier « Session » : réglages du compte d'un utilisateur (raccourcis, favoris, réglages du compte…), lancé d'un clic
# quand un nouvel utilisateur se connecte sur un poste déjà préparé. Exécution normale, sans redémarrage automatique.
$SessionFile = Join-Path $RootPath 'XPhare_Session.json'

# Profils enregistrés depuis le panier : Démarrage ou Session.
function Save-ProfileBasket([string]$File, [string]$Label) {
    $queue = Get-Queue
    if (-not $queue.Count) { Show-Toast 'Le panier est vide' 'warn'; return }
    $state = [ordered]@{ Created = (Get-Date).ToString('o'); By = "$env:USERDOMAIN\$env:USERNAME"; Items = @($queue | ForEach-Object { Get-ItemKey $_ }) }
    $done = if ($Label -eq 'Session') { 'enregistrée' } else { 'enregistré' }
    try { [IO.File]::WriteAllText($File, ($state | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)) }
    catch { Write-Log "$Label non $done : $($_.Exception.Message)" 'ERROR'; Show-Toast "Dossier en lecture seule : $($Label.ToLower()) non $done" 'err'; return }
    Write-Log "$Label $done : $($queue.Count) élément(s) dans $File"
    Show-Toast "$Label $done · $($queue.Count) élément(s)" 'ok'
    Update-ProfileButtons
}

function Get-ProfileBasket([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return $null }
    $s = try { Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
    if (-not $s) { return $null }
    $items = @(foreach ($k in @($s.Items)) { $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1 })
    @{ Items = $items; Missing = @($s.Items).Count - $items.Count; Created = $s.Created; By = $s.By }
}

function Update-ProfileButtons {
    $sb = Get-ProfileBasket $StartupFile
    $StartupText.Text = if ($sb -and $sb.Items.Count) { "DÉMARRAGE · $($sb.Items.Count)" } else { 'DÉMARRAGE' }
    $ss = Get-ProfileBasket $SessionFile
    $SessionText.Text = if ($ss -and $ss.Items.Count) { "SESSION · $($ss.Items.Count)" } else { 'SESSION' }
}

# Coche le profil dans son ordre enregistré et affiche le panier.
function Select-ProfileItems($Items) {
    foreach ($i in $script:Items) { $i.Selected = $false }
    foreach ($i in $Items) { $i.Selected = $true }
    $script:ManualOrder = New-Object System.Collections.ArrayList (, $Items)
    Update-Basket
    Show-Basket
}

function Get-ProfileList($Saved) {
    $list = ($Saved.Items | Select-Object -First 18 | ForEach-Object { "•  $($_.Name)" }) -join "`n"
    if ($Saved.Items.Count -gt 18) { $list += "`n•  … et $($Saved.Items.Count - 18) autre(s)" }
    if ($Saved.Missing) { $list += "`n`n$($Saved.Missing) élément(s) introuvable(s) dans $Root : ignoré(s)." }
    $list
}

function Start-SessionRun {
    $ss = Get-ProfileBasket $SessionFile
    if (-not $ss -or -not $ss.Items.Count) {
        Show-XMessage "Aucune session enregistrée.`n`nPour la créer : cochez les réglages du compte utilisateur (raccourcis, favoris, réglages du navigateur…), ouvrez « Voir le panier », puis « Enregistrer comme session ».`nElle est enregistrée dans $SessionFile et sert ensuite pour chaque nouvel utilisateur." 'XPhare · Session' 'OK' 'Information' | Out-Null
        return
    }
    $answer = Show-XMessage "$($ss.Items.Count) élément(s) :`n`n$(Get-ProfileList $ss)`n`nAppliqués au compte $env:USERDOMAIN\$env:USERNAME. Pas de redémarrage automatique.`n`nLancer la session ?" 'XPhare · Session' 'YesNo' 'Question'
    if ($answer -ne 'Yes') { return }
    Select-ProfileItems $ss.Items
    Write-Log "Session lancée pour $env:USERDOMAIN\$env:USERNAME : $($ss.Items.Count) élément(s)."
    Start-Run (Get-Queue)
}

function Start-StartupRun {
    $sb = Get-ProfileBasket $StartupFile
    if (-not $sb -or -not $sb.Items.Count) {
        Show-XMessage "Aucun démarrage enregistré.`n`nPour le créer : cochez les éléments essentiels (logiciels, réglages Windows, mises à jour…), ouvrez « Voir le panier », puis « Enregistrer comme démarrage ».`nIl est enregistré dans $StartupFile et sert ensuite sur chaque poste." 'XPhare · Démarrage' 'OK' 'Information' | Out-Null
        return
    }
    $answer = Show-XMessage "$($sb.Items.Count) élément(s) :`n`n$(Get-ProfileList $sb)`n`nToutes les questions sont posées maintenant. Ensuite, la préparation se déroule seule : le poste redémarre automatiquement autant que nécessaire ($StartupMaxRounds fois au plus) et reprend à chaque ouverture de session, jusqu'au contrôle du poste.`n`nLancer le démarrage ?" 'XPhare · Démarrage' 'YesNo' 'Question'
    if ($answer -ne 'Yes') { return }
    Select-ProfileItems $sb.Items
    $script:StartupMode = $true
    $script:StartupRound = 1
    $script:StartupRedo = @()
    Write-Log "Démarrage lancé : $($sb.Items.Count) élément(s)."
    Start-Run (Get-Queue)
}

# Éléments à refaire au tour suivant : mises à jour qui ont trouvé quelque chose, et erreurs (un seul nouvel essai).
function Get-StartupRedo($Queue) {
    @($Queue | Where-Object { (Test-UpdateToRedo $_) -or ($_.State -eq 'Erreur' -and $script:StartupRound -le 1) } | ForEach-Object { Get-ItemKey $_ }) + @($script:StartupRedo)
}

# Fin d'un tour : redémarrage automatique si nécessaire, sinon tour suivant aussitôt, ou fin du démarrage.
function Invoke-StartupNext($Queue) {
    $redo = @(Get-StartupRedo $Queue | Select-Object -Unique)
    $script:StartupRedo = @()
    $reboot = (Test-RebootPending) -or @($Queue | Where-Object { "$($_.Result)" -match 'redémarr' }).Count
    if (-not $reboot -and -not $redo.Count) {
        $script:StartupMode = $false
        Write-Log "Démarrage terminé en $($script:StartupRound) tour(s)."
        Show-Toast 'Démarrage terminé' 'ok'
        return
    }
    if ($script:StartupRound -ge $StartupMaxRounds) {
        $script:StartupMode = $false
        Write-Log "Démarrage arrêté après $StartupMaxRounds tours : $(if ($reboot) { 'redémarrage encore demandé' } else { "$($redo.Count) élément(s) encore à refaire" })." 'WARN'
        Show-XMessage "Le démarrage s'arrête après $StartupMaxRounds tours.$(if ($reboot) { "`nWindows demande encore un redémarrage : à faire à la main." })$(if ($redo.Count) { "`n$($redo.Count) élément(s) à vérifier (mises à jour, erreurs) : voir le journal." })" 'XPhare · Démarrage' 'OK' 'Warning' -Countdown 60 | Out-Null
        return
    }
    $script:StartupRound++
    if (-not $reboot) {
        # Mises à jour encore disponibles sans redémarrage en attente : tour suivant tout de suite.
        Write-Log "Démarrage · tour $($script:StartupRound) sur $StartupMaxRounds, sans redémarrage : $($redo.Count) élément(s)."
        $script:StartupNext = @(foreach ($k in $redo) { $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1 })
        if (-not $script:StartupNext.Count) { $script:StartupMode = $false; return }
        # Lancé une fois ce panier terminé (message de fin et contrôle du poste affichés).
        $Window.Dispatcher.BeginInvoke([Action]{
            $next = $script:StartupNext
            foreach ($i in $script:Items) { $i.Selected = $false }
            foreach ($i in $next) { $i.Selected = $true }
            $script:ManualOrder = New-Object System.Collections.ArrayList (, $next)
            Update-Basket
            $script:SkipElevationCheck = $true
            try { Start-Run (Get-Queue) } finally { $script:SkipElevationCheck = $false }
        }, [Windows.Threading.DispatcherPriority]::Background) | Out-Null
        return
    }
    Save-ResumeState $redo $true
    Write-Log "Démarrage · redémarrage automatique dans 30 secondes (tour $($script:StartupRound) sur $StartupMaxRounds à l'ouverture de session)."
    & shutdown.exe /r /t 30 /c "XPhare : demarrage, tour $($script:StartupRound) sur $StartupMaxRounds apres le redemarrage"
    if ($LASTEXITCODE -ne 0) { Show-Toast 'Redémarrage refusé par Windows : redémarrer à la main' 'warn' }
    else { Show-Toast 'Redémarrage automatique dans 30 secondes…' 'info' }
}
#endregion
#endregion

