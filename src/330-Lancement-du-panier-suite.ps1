
# Éléments du dernier panier restés en erreur, dans l'ordre du panier.
function Get-FailedItems { @($script:LastQueue | Where-Object { $_ -and $_.State -eq 'Erreur' }) }

# Relance de toutes les erreurs du dernier panier (contrôle du poste, panier).
function Invoke-RetryFailed {
    Invoke-RunGuarded {
        $failed = @(Get-FailedItems)
        if (-not $failed.Count) { Show-Toast 'Aucun élément en erreur' 'info'; return }
        Start-Run $failed -Retry
        $left = @(Get-FailedItems).Count
        Show-Toast $(if ($left) { "$left élément(s) toujours en erreur" } else { 'Nouvel essai réussi : plus aucune erreur' }) $(if ($left) { 'err' } else { 'ok' })
        # Bilan à jour (le bouton est sur le contrôle du poste et dans le panier).
        if ($script:View -eq 'Check') { Show-Check }
    }
}

# Bouton « Relancer les N erreurs » (rien quand le dernier panier n'a pas d'erreur).
function New-RetryFailedButton {
    $n = @(Get-FailedItems).Count
    if (-not $n) { return }
    $names = ConvertTo-XmlText ((Get-FailedItems | ForEach-Object Name) -join "`n")
    $b = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="0,0,10,0" ToolTip="Relance, dans l'ordre du panier, les éléments du dernier lancement restés en erreur :&#x0a;$($names -replace "`n", '&#x0a;')">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="$IconFont" FontSize="11" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Relancer les erreurs ($n)" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
    $b.Add_Click({ Invoke-RetryFailed })
    $b
}

# Exécution d'une liste d'éléments : panier complet, ou des éléments relancés (-Retry) après une erreur.
# Un seul panier à la fois sur le poste, toutes fenêtres XPhare confondues (deux fenêtres administrateur avaient lancé
# le même panier : Windows Update et HP Image Assistant en double, analyse HP en échec). Verrou système nommé, tenu
# pendant le panier seulement : s'il existe et qu'on ne peut pas le prendre, un panier tourne ailleurs.
function Enter-RunLock {
    try {
        $m = New-Object Threading.Mutex($false, 'Global\XPhare_Panier')
        $got = try { $m.WaitOne(0) } catch [Threading.AbandonedMutexException] { $true }
        if ($got) { return $m }
        $m.Dispose()
    }
    catch [UnauthorizedAccessException] { }   # verrou créé par une fenêtre administrateur en plein panier
    catch { return $true }                     # verrou indisponible pour une autre raison : on ne bloque pas
    Write-Log 'Lancement refusé : un panier est déjà en cours dans une autre fenêtre XPhare.' 'WARN'
    [void](Show-XMessage "Un panier est déjà en cours dans une autre fenêtre XPhare de ce poste (souvent la fenêtre administrateur).`n`nAttendre sa fin, puis relancer : deux paniers en même temps installeraient les mêmes mises à jour en double." 'XPhare · Panier déjà en cours' 'OK' 'Warning' -Topmost)
    $null
}
function Exit-RunLock($Lock) { if ($Lock -is [Threading.Mutex]) { try { $Lock.ReleaseMutex() } catch {}; $Lock.Dispose() } }

function Start-Run($Queue, [switch]$Retry) {
    $Queue = @($Queue)
    if (-not $Queue.Count) { Show-Toast 'Le panier est vide' 'warn'; return }
    # Contrôle dès le clic (avant les questions), le verrou est pris juste avant de lancer.
    $probe = Enter-RunLock
    if (-not $probe) { Stop-RunCancelled; return }
    Exit-RunLock $probe
    if (-not $script:SkipElevationCheck) {
        switch (Confirm-Elevation $Queue) {
            'cancel'   { Stop-RunCancelled; return }
            'elevated' { return }
        }
    }
    if (-not (Test-BeforeRun $Queue)) { Stop-RunCancelled; return }
    if (-not (Confirm-Files $Queue)) { Stop-RunCancelled; return }
    Unblock-QueueFiles $Queue
    # Questions des réglages Windows posées maintenant : le panier tourne ensuite sans surveillance.
    $script:CurrentQueue = $Queue
    # Relance des erreurs, ou passage suivant des mises à jour : réponses déjà données reprises.
    if (-not (Initialize-SystemChoices $Queue -Keep:($Retry -or $script:LoopRound -gt 1))) { Stop-RunCancelled; return }
    if (-not $Retry) { Save-ResumeAnswers }
    $lock = Enter-RunLock
    if (-not $lock) { Stop-RunCancelled; return }
    Save-PosteSnapshot
    Set-Running $true
    Set-KeepAwake $true
    foreach ($it in $Queue) { Set-ItemState $it 'Pret' }
    $Progress.BeginAnimation([Windows.Controls.Primitives.RangeBase]::ValueProperty, $null)
    $Progress.Value = 0
    Set-Progress 0 $Queue.Count
    $run = @{ Total = $Queue.Count; Done = 0; Errors = 0; Skip = 0; Active = New-Object System.Collections.ArrayList; Queue = @($Queue) }
    Write-Log "$(if ($Retry) { 'Nouvel essai' } else { 'Début' }) - $env:COMPUTERNAME - $($Queue.Count) élément(s)"
    if (-not $Retry) { Save-ResumeState (@($Queue | ForEach-Object { Get-ItemKey $_ }) + @($script:ResumeExtra)) $true -Running }
    try { Start-FollowPanel $run; Invoke-Queue $Queue $run }
    finally {
        try { Stop-FollowPanel } catch {}
        Exit-RunLock $lock
        $script:CurrentItemName = $null
        Set-KeepAwake $false
        Set-Running $false
        # Panier allé au bout : plus rien à reprendre (la fin peut proposer une nouvelle reprise).
        if ($script:RunResume) { Clear-ResumeState }
        $script:ResumeAnswersId = $null
    }
    Update-InstalledState
    Show-PosteInfo
    Update-Basket
    Update-Alerts
    if (-not $Retry) { $script:LastQueue = $Queue }
    $all = @($script:LastQueue | Where-Object { $_ })
    if (-not $all.Count) { $all = $Queue }
    $script:LastRun = @{ Count = $all.Count; Failed = @($all | Where-Object State -eq 'Erreur' | ForEach-Object Name)
                         Items = @($all | ForEach-Object { [pscustomobject]@{ Name = $_.Name; State = $_.State; Result = "$($_.Result)"; Started = $_.StartedAt; Redo = [bool](Test-UpdateToRedo $_) } })
                         Ended = Get-Date; Reboot = [bool](Test-RebootPending)
                         # Durée de ce passage seulement (une relance des erreurs ne compte pas le temps écoulé depuis le premier).
                         Duration = $(@($Queue | Where-Object StartedAt | Sort-Object StartedAt | Select-Object -First 1 | ForEach-Object { ((Get-Date) - $_.StartedAt).TotalSeconds })[0]); Retry = [bool]$Retry }
    # Fiche pour Mes cours écrite automatiquement dès que le contrôle du poste est calculé (Complete-Check).
    $script:AutoFiche = $true
    $errors = $run.Errors
    $summary = if ($errors) { "Terminé avec $errors erreur(s)." } else { 'Terminé sans erreur.' }
    Write-Log "$summary Journal : $LogFile"
    $StatusText.Text = $summary
    Show-Toast $summary $(if ($errors) { 'err' } else { 'ok' })
    Send-EndNotification $summary ([bool]$errors)
    # Démarrage, fenêtre administrateur : les réglages du compte restent à faire dans la fenêtre de la session,
    # qui décidera du redémarrage. Ce qui est à refaire ici lui est transmis.
    $handOver = $script:StartupMode -and $script:FromSharedBasket -and @($script:ResumeExtra).Count
    if ($handOver) { Set-SharedBasketRedo @(Get-StartupRedo $Queue) }
    Complete-SharedBasket
    if ($Retry) {
        Show-Basket -Quiet
        # Élément relancé qui demande un redémarrage : reprise proposée comme après un panier normal.
        if (@($Queue | Where-Object { "$($_.Result)" -match 'redémarr' }).Count) { Request-Resume $Queue }
        return
    }
    # Fin du panier : pas de fenêtre à valider, le bilan s'affiche en tête du contrôle du poste (fait, erreurs avec
    # raison et solution, bouton « Relancer les erreurs », redémarrage). Seuls les enchaînements sans surveillance
    # (passages des mises à jour, démarrage) gardent un court message qui se ferme seul avant la suite.
    # Alertes déjà recalculées juste au-dessus (après la détection des logiciels) : pas de second calcul.
    if ($script:LoopRound -gt 0 -or $script:StartupMode) {
        $next = if ($script:StartupMode) { 'le démarrage continue' } else { "mises à jour · passage $($script:LoopRound) sur $UpdateLoopMax terminé : l'outil vérifie s'il en reste" }
        Show-XMessage "$summary`n`nLe bilan est dans le contrôle du poste ; $next." 'XPhare' 'OK' $(if ($errors) { 'Warning' } else { 'Information' }) -Countdown 20 | Out-Null
    }
    if ($handOver) { $script:StartupMode = $false }
    elseif ($script:StartupMode) { Invoke-StartupNext $Queue }
    elseif ($script:LoopRound -gt 0) { Invoke-UpdateLoopNext $Queue }
    else { Request-Resume $Queue }
    Select-Node $script:CheckNode
}
#endregion

