#region Corrections : tout corriger, tout arrêter, nouvelle analyse groupée, espaces réutilisés, compte rendu de séance

# --- Espaces d'exécution des corrections administrateur : préparés une fois, réutilisés (au plus $DiagMaxParallel libres).
# Refaits si les fonctions remplacées changent (autotest : script administrateur simulé).
$script:DiagLanePool = New-Object System.Collections.ArrayList
$script:DiagLaneIss = $null
$script:DiagLaneIssKey = $null
function Get-DiagLaneRunspace {
    $key = (@($script:DiagLaneFunctions.Keys | Sort-Object | ForEach-Object { "$_=$($script:DiagLaneFunctions[$_])" })) -join '|'
    if ($key -ne $script:DiagLaneIssKey -or -not $script:DiagLaneIss) {
        foreach ($r in @($script:DiagLanePool)) { try { $r.Dispose() } catch { } }
        $script:DiagLanePool.Clear()
        $script:DiagLaneIss = New-LaneSessionState $script:DiagMsgs $SkipWaits $script:DiagLaneFunctions @{}
        $script:DiagLaneIssKey = $key
    }
    while ($script:DiagLanePool.Count) {
        $rs = $script:DiagLanePool[0]; $script:DiagLanePool.RemoveAt(0)
        if ("$($rs.RunspaceStateInfo.State)" -eq 'Opened' -and "$($rs.RunspaceAvailability)" -eq 'Available') { return $rs }
        try { $rs.Dispose() } catch { }
    }
    $rs = [runspacefactory]::CreateRunspace($script:DiagLaneIss)
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $rs
}
function Restore-DiagLaneRunspace($Runspace) {
    if (-not $Runspace) { return }
    if ("$($Runspace.RunspaceStateInfo.State)" -eq 'Opened' -and $script:DiagLanePool.Count -lt $DiagMaxParallel) { [void]$script:DiagLanePool.Add($Runspace) }
    else { try { $Runspace.Dispose() } catch { } }
}

# --- Nouvelle analyse après les corrections : une seule par thème, quand plus aucune correction de ce thème n'est en
# cours ni en attente. La fenêtre et les autres corrections continuent pendant ce temps.
$script:DiagRechecks = [ordered]@{}
$script:DiagRechecking = $false
function Add-DiagRecheck([string]$Theme, [string]$Id, [bool]$Failed, $Pending, [bool]$NoLearn) {
    if (-not $Theme) { return }
    if (-not $script:DiagRechecks.Contains($Theme)) { $script:DiagRechecks[$Theme] = New-Object System.Collections.ArrayList }
    [void]$script:DiagRechecks[$Theme].Add(@{ Id = $Id; Failed = $Failed; Pending = @($Pending); NoLearn = $NoLearn })
}
function Test-DiagThemeBusy([string]$Theme) {
    [bool]@(@($script:DiagQueue) + @($script:DiagRunning) | Where-Object { $_ -and $_.Kind -eq 'Fix' -and $_.Theme -eq $Theme }).Count
}
function Invoke-DiagRechecks {
    if ($script:DiagRechecking) { return }
    $script:DiagRechecking = $true
    try {
        while (-not $script:DiagBusy -and -not ($script:Running -or $script:RunStarting)) {
            $key = @($script:DiagRechecks.Keys | Where-Object { -not (Test-DiagThemeBusy $_) } | Select-Object -First 1)[0]
            if (-not $key) { break }
            $items = @($script:DiagRechecks[$key]); $script:DiagRechecks.Remove($key)
            if (-not $DiagThemes.Contains($key)) { continue }
            # Analyse refusée (question du thème) ou interrompue : effet non mesuré (rien d'inscrit dans les solutions).
            $t0 = if ($script:DiagResults.Contains($key)) { $script:DiagResults[$key].Time }
            Invoke-DiagTheme $key
            if (-not $script:DiagResults.Contains($key) -or $script:DiagResults[$key].Time -eq $t0) { continue }
            foreach ($it in $items) {
                if ($it.Failed) { continue }
                foreach ($p in $it.Pending) {
                    $now = @($script:DiagResults[$key].Rows | Where-Object Label -eq $p.Label)
                    $solved = $now.Count -eq 0 -or $now[0].State -eq 'ok'
                    if ($solved) { $script:DiagTried.Remove("$key|$($p.Label)") }
                    if (-not $it.NoLearn) { Add-SolutionResult $key $p.Id $p.Label $it.Id $solved }
                }
            }
        }
    }
    finally { $script:DiagRechecking = $false }
}

# --- Redémarrage demandé par les corrections lancées avec « Tout corriger » : une seule question, à la fin.
$script:DiagBulkKeys = @{}
$script:DiagRebootPending = New-Object System.Collections.ArrayList
# Étapes suivantes des corrections de « Tout corriger » qui ont échoué : proposées ensemble, à cocher, quand la file
# est vide (au lieu d'une question par échec). Renvoie $true si des étapes ont été mises en file.
$script:DiagNextPending = New-Object System.Collections.ArrayList
function Request-DiagPendingNext {
    if (-not $script:DiagNextPending.Count) { return $false }
    $items = @($script:DiagNextPending); $script:DiagNextPending.Clear()
    $choices = @(for ($i = 0; $i -lt $items.Count; $i++) {
        $t = $items[$i]; $n = $DiagFixes[$t.Next]
        [pscustomobject]@{ Key = "$i"; Label = $t.Name; Detail = "« $($t.Label) » n'a pas abouti : $($t.Why)"; Checked = -not ($n.Confirm -or $n.KeepConfirm); Enabled = $true }
    })
    $r = Show-ChoiceDialog 'Étapes suivantes' 'Ces corrections lancées par « Tout corriger » n''ont pas abouti. Étape suivante de chacune, à cocher (une seule question) :' @(@{ Header = 'Étapes suivantes'; Choices = $choices })
    if (-not $r) { Write-Log "  Étapes suivantes non lancées : $(($items | ForEach-Object { $_.Name }) -join ', ')"; return $false }
    $n = 0
    for ($i = 0; $i -lt $items.Count; $i++) {
        if (-not $r["$i"]) { continue }
        $t = $items[$i]; $n++
        # Toujours dans « Tout corriger » : son propre échec rejoindra la question groupée suivante.
        $script:DiagBulkKeys[(Get-FixKey $t.Next $t.Theme $t.Arg $t.RowLabel)] = $true
        Add-DiagJob @{ Kind = 'Fix'; Id = $t.Next; Theme = $t.Theme; Arg = $t.Arg; RowLabel = $t.RowLabel; Name = $t.Name; Confirmed = $true; Chain = $true }
    }
    $n -gt 0
}
function Request-DiagPendingReboot {
    if (-not $script:DiagRebootPending.Count) { return }
    $list = ($script:DiagRebootPending | ForEach-Object { "•  $_" }) -join "`n"
    $script:DiagRebootPending.Clear()
    if ($SelfTest) { Write-Log "Test automatique : redémarrage non demandé ($list)"; return }
    if ((Show-XMessage "Corrections terminées. Ces corrections prennent effet au redémarrage :`n`n$list`n`nRedémarrer maintenant ?" 'XPhare · Redémarrage' 'YesNo' 'Question') -eq 'Yes') {
        & shutdown.exe /r /t 30 /c 'Redémarrage demandé depuis XPhare'
        # 1190 : arrêt déjà programmé ; autre code : droit d'arrêt refusé.
        if ($LASTEXITCODE) { Write-Log "Redémarrage refusé par Windows (code $LASTEXITCODE) : redémarrer à la main" 'ERROR'; Show-Toast "Redémarrage impossible (code $LASTEXITCODE) : redémarrer à la main" 'err' }
        else { Write-Log 'Redémarrage dans 30 secondes'; Show-Toast 'Redémarrage dans 30 secondes' 'info' }
    }
    else { Write-Log '  Redémarrage reporté : à faire avant de rendre le poste' }
}

# --- Tout corriger : les corrections des points à voir (thème, ou tout le diagnostic), choisies en une seule fois.
# Pas les outils à ouvrir (le technicien agit lui-même) ni ce qui est déjà en cours, en attente ou réparé pendant la
# séance. Les corrections sensibles (désinstallation, redémarrage, avertissement) sont proposées décochées.
function Get-BulkFixList([string]$Theme) {
    $keys = if ($Theme) { @($Theme) } else { @($script:DiagResults.Keys) }
    $seen = @{}
    foreach ($k in $keys) {
        if (-not $script:DiagResults.Contains($k)) { continue }
        $auto = $false
        foreach ($r in @($script:DiagResults[$k].Rows)) {
            if ($r.State -eq 'ok') { continue }
            $fix = "$($r.Fix)"
            $arg = if ($r.PSObject.Properties['FixArg']) { "$($r.FixArg)" } else { '' }
            if ($fix -and $DiagFixes.Contains($fix) -and $DiagFixes[$fix].NeedsArg -and -not $arg) { $fix = '' }
            # Point sans correction précise : réparation automatique du thème, une fois par thème.
            if (-not $fix) {
                $manual = $r.PSObject.Properties['Manual'] -and $r.Manual
                if ($auto -or $manual -or "$($r.Detail)" -match 'le service tourne de nouveau' -or "$($r.Id)" -like 'cat-*' -or -not @(Get-AutoRepairSteps $k).Count) { continue }
                $fix = 'AutoRepair'; $auto = $true
            }
            if (-not $DiagFixes.Contains($fix) -or (Get-FixKind $fix) -eq 'open') { continue }
            $key = Get-FixKey $fix $k $arg $r.Label
            if ($seen.ContainsKey($key)) { continue }
            $st = $script:FixState[$key]
            if ($st -and $st.State -in 'queued', 'running', 'ok') { continue }
            $seen[$key] = $true
            $f = $DiagFixes[$fix]
            [pscustomobject]@{ Key = $key; Fix = $fix; Theme = $k; Arg = $arg; RowLabel = "$($r.Label)"; Risky = [bool]($f.Confirm -or $f.KeepConfirm -or $f.AskReboot -or $fix -eq 'AutoRepair') }   # réparation automatique : pilotes, DISM, chkdsk : décochée d'office
        }
    }
}

function Get-BulkFixName($Item) {
    $f = $DiagFixes[$Item.Fix]
    $leaf = Get-ArgLeaf $Item.Arg
    if ($leaf) { "$($f.Label) · $leaf" } elseif ($Item.Fix -eq 'AutoRepair') { "$($f.Label) · $($Item.RowLabel)" } else { $f.Label }
}

function Invoke-DiagFixAll([string]$Theme) {
    if ((Test-AuditBlocked '« Tout corriger »') -or (Test-RunBusy)) { return }
    $todo = @(Get-BulkFixList $Theme)
    $where = if ($Theme) { "« $($DiagThemes[$Theme].Label) »" } else { 'tout le diagnostic' }
    if (-not $todo.Count) { Show-Toast "Rien à lancer pour $where : tout est réparé, en cours, ou à faire à la main (outil à ouvrir)" 'info'; return }
    $choice = {
        param($t)
        $f = $DiagFixes[$t.Fix]
        $warn = if ($f.Confirm) { ' · ' + (("$($f.Confirm)" -f (Get-ArgLeaf $t.Arg)) -split "`n")[0] } else { '' }
        [pscustomobject]@{ Key = $t.Key; Label = Get-BulkFixName $t; Detail = "$($DiagThemes[$t.Theme].Label) · $($t.RowLabel) · $(Get-FixImpactText $t.Fix)$warn"; Checked = -not $t.Risky; Enabled = $true }
    }
    $groups = @()
    $safe = @($todo | Where-Object { -not $_.Risky }); $risky = @($todo | Where-Object Risky)
    if ($safe.Count) { $groups += @{ Header = 'Corrections sans risque'; Choices = @($safe | ForEach-Object { & $choice $_ }) } }
    if ($risky.Count) { $groups += @{ Header = 'À cocher si voulu : désinstallation, redémarrage ou avertissement'; Choices = @($risky | ForEach-Object { & $choice $_ }) } }
    $text = "Une seule question pour toutes : elles partent dans la file (trois en même temps au plus, jamais deux d'une même famille), un point de restauration est créé avant celles qui le prévoient, et le redémarrage éventuel n'est demandé qu'une fois, à la fin."
    $r = Show-ChoiceDialog "Tout corriger · $where" $text $groups
    if (-not $r) { return }
    $sel = @($todo | Where-Object { $r[$_.Key] })
    if (-not $sel.Count) { return }
    Write-Log "Diagnostic · tout corriger ($where) : $($sel.Count) correction(s) · $(($sel | ForEach-Object { Get-BulkFixName $_ }) -join ', ')"
    Add-BulkFixJobs $sel
}

# Mise en file des corrections choisies (questions déjà posées).
function Add-BulkFixJobs($Items) {
    $n = 0
    foreach ($t in @($Items)) {
        if (Test-DiagJobListed { param($j) $j.Id -eq $t.Fix -and (Test-SameTarget $j.Arg $t.Arg) -and ($t.Fix -ne 'AutoRepair' -or $j.RowLabel -eq $t.RowLabel) }) { continue }
        $script:DiagBulkKeys[$t.Key] = $true
        Add-DiagJob @{ Kind = 'Fix'; Id = $t.Fix; Theme = $t.Theme; Arg = $t.Arg; RowLabel = $t.RowLabel; Name = Get-BulkFixName $t; Confirmed = $true; Quiet = $true; Bulk = $true }
        $n++
    }
    if ($n) { Show-Toast "$n correction(s) lancée(s) ou en attente : avancement dans « En cours »" 'info' }
}

# Réparation automatique lancée par « Tout corriger » : sa question est déjà posée.
function Test-BulkAutoRepair([string]$Theme, [string]$Label) { $script:DiagBulkKeys.ContainsKey((Get-FixKey 'AutoRepair' $Theme '' $Label)) }

# --- Tout arrêter, retirer une tâche de la file.
function Remove-DiagQueuedJob($Job, [string]$Why = 'retirée de la file par le technicien') {
    if (-not $Job -or $script:DiagQueue -notcontains $Job) { return }
    $script:DiagQueue.Remove($Job)
    if ($script:DiagRun) { $script:DiagRun.Queue.Remove($Job.Item) }
    if ($Job.Kind -eq 'Fix') { Set-FixState (Get-FixKey $Job.Id $Job.Theme $Job.Arg $Job.RowLabel) '' }
    Add-DiagHistory $Job.Name $true "non lancée : $Why" $null -Skipped
    Write-Log "  Non lancée ($Why) : $($Job.Name)"
}
function Remove-DiagQueuedItem($Item) {
    $job = @($script:DiagQueue | Where-Object { $_.Item -eq $Item })[0]
    if (-not $job) { return }
    Remove-DiagQueuedJob $job
    Invoke-DiagSchedule
}
function Stop-DiagAll {
    $run = $script:DiagRun
    if (-not $run) { return }
    $act = @($run.Active); $wait = @($script:DiagQueue).Count
    if (-not $act.Count -and -not $wait) { return }
    if (-not $SelfTest) {
        $a = Show-XMessage "Tout arrêter ?`n`n$wait tâche(s) en attente retirée(s) de la file (non lancées).`n$($act.Count) tâche(s) en cours fermée(s) de force : elles passent en erreur, relançables ensuite.`n`nUne installation ou une réparation coupée en plein milieu peut devoir être refaite." 'XPhare · Tout arrêter' 'YesNo' 'Warning'
        if ($a -ne 'Yes') { return }
    }
    Write-Log "Tout arrêter : $wait en attente retirée(s), $($act.Count) en cours arrêtée(s)" 'WARN'
    foreach ($j in @($script:DiagQueue)) { Remove-DiagQueuedJob $j 'tout arrêter' }
    foreach ($it in $act) { $StopRequests[(Get-StopKey $it)] = $true; if ($it.FollowCard) { $it.FollowCard.FindName('Step').Text = 'Arrêt demandé…' } }
    $script:DiagRebootPending.Clear()
    Invoke-DiagSchedule
}

# --- Compte rendu de la séance : ce qui a été fait, réussi ou non, dans l'ordre (vue « Fait pendant la séance »).
$script:DiagSessionLog = New-Object System.Collections.ArrayList
function Get-DiagSessionText {
    $lines = @("Intervention du $('{0:dd/MM/yyyy}' -f $script:DiagSessionStart) sur $env:COMPUTERNAME$(if ($script:TicketNumber) { " · ticket $($script:TicketNumber)" })", '')
    foreach ($e in @($script:DiagSessionLog)) {
        $lines += '{0:HH:mm}  {1}  {2}{3}' -f $e.At, $(if ($e.Ok) { 'Fait   ' } else { 'Échec  ' }), $e.Name, $(if (-not $e.Ok -and $e.Text) { " : $(("$($e.Text)" -replace '\s+', ' ').Trim())" })
    }
    $lines -join "`r`n"
}
function Update-DiagSessionBox {
    if ($script:View -ne 'Diag' -or -not $script:DiagBoxes -or -not $script:DiagBoxes.Contains('::session')) { return }
    $box = $script:DiagBoxes['::session']
    $box.Children.Clear()
    $log = @($script:DiagSessionLog)
    if (-not $log.Count) { return }
    $ok = @($log | Where-Object Ok).Count
    $el = New-Xaml @"
<Border XMLNS Margin="0,0,12,12" Padding="16,10" CornerRadius="10" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <StackPanel>
    <Grid>
      <TextBlock Name="H" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" VerticalAlignment="Center"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button Name="More" Style="{DynamicResource XGhost}" Padding="8,2" FontSize="10" Margin="0,0,8,0"><TextBlock Name="MoreText"/></Button>
        <Button Name="Copy" Style="{DynamicResource XGhost}" Padding="8,2" FontSize="10" ToolTip="Copie le compte rendu (heure, action, résultat) pour le ticket ou le mail au client">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8C8;" FontFamily="$IconFont" FontSize="10" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Copier le compte rendu" VerticalAlignment="Center"/></StackPanel>
        </Button>
      </StackPanel>
    </Grid>
    <StackPanel Name="L" Margin="0,6,0,0"/>
  </StackPanel>
</Border>
"@
    $el.FindName('H').Text = "FAIT PENDANT LA SÉANCE · $ok RÉUSSIE(S)$(if ($log.Count - $ok) { " · $($log.Count - $ok) EN ÉCHEC" })"
    $show = if ($script:DiagSessionAll) { $log } else { @($log | Select-Object -Last 6) }
    $list = $el.FindName('L')
    foreach ($e in $show) {
        $t = New-Object Windows.Controls.TextBlock
        $t.FontSize = 11.5; $t.Margin = New-Object Windows.Thickness 0, 2, 0, 0; $t.TextTrimming = 'CharacterEllipsis'
        $r1 = New-Object Windows.Documents.Run ('{0:HH:mm}  ' -f $e.At); $r1.Foreground = Get-Brush '#7A7A84'; $r1.FontFamily = 'Consolas'
        $r2 = New-Object Windows.Documents.Run $(if ($e.Ok) { '✓  ' } else { '✕  ' }); $r2.Foreground = Get-Brush $(if ($e.Ok) { '#3FB950' } else { '#FF6A60' })
        $r3 = New-Object Windows.Documents.Run "$($e.Name)"; $r3.Foreground = Get-Brush '#F4F4F6'
        $t.Inlines.Add($r1); $t.Inlines.Add($r2); $t.Inlines.Add($r3)
        if ($e.Text) { $r4 = New-Object Windows.Documents.Run "   $(("$($e.Text)" -replace '\s+', ' ').Trim())"; $r4.Foreground = Get-Brush '#7A7A84'; $t.Inlines.Add($r4) }
        $t.ToolTip = "$($e.Name)`n$($e.Text)"
        [void]$list.Children.Add($t)
    }
    $more = $el.FindName('More')
    if ($log.Count -gt 6) {
        $el.FindName('MoreText').Text = if ($script:DiagSessionAll) { 'Réduire' } else { "Tout voir ($($log.Count))" }
        $more.Add_Click({ $script:DiagSessionAll = -not $script:DiagSessionAll; Update-DiagSessionBox })
    }
    else { $more.Visibility = 'Collapsed' }
    $el.FindName('Copy').Add_Click({
        try { Set-Clipboard -Value (Get-DiagSessionText); Show-Toast 'Compte rendu copié : à coller dans le ticket ou le mail' 'ok' }
        catch { Show-Toast "Copie impossible : $($_.Exception.Message)" 'err' }
    })
    [void]$box.Children.Add($el)
}
#endregion
