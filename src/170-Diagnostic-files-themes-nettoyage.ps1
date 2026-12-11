# Diagnostic (suite de 170-Diagnostic-corrections) : file administrateur, analyse des thèmes, diagnostic à distance, corrections sûres, démarrage, nettoyage.
# --- Corrections administrateur dans une file séparée : la fenêtre et les autres corrections continuent.
function Start-DiagLaneJob([hashtable]$Job) {
    $run = New-DiagFixRun $Job.Id $Job.Theme $Job.Arg $Job.RowLabel
    $Job.Run = $run
    [void]$script:DiagRunning.Add($Job)
    Set-FixState (Get-FixKey $Job.Id $Job.Theme $Job.Arg $Job.RowLabel) 'running'
    try { $Job.LaneRef = Start-DiagLane $Job.Seq $run.Card $run.Label $run.Body }
    catch {
        # File impossible à créer : correction faite dans la fenêtre, comme avant.
        Write-Log "  File séparée non créée ($($_.Exception.Message)) : correction lancée dans la fenêtre" 'WARN'
        $prev = $script:CurrentItem; $prevName = $script:CurrentItemName
        $script:CurrentItem = $run.Card; $script:CurrentItemName = $run.Label
        $code = 1; $err = $null
        try { $code = Invoke-Elevated $run.Body -Follow } catch { $err = $_.Exception.Message } finally { $script:CurrentItem = $prev; $script:CurrentItemName = $prevName }
        [void]$script:DiagDoneList.Add(@($Job.Seq, $code, "$script:ElevatedError", "$script:ElevatedDetail", $err))
    }
    $DiagLaneTimer.Start()
}

function Start-DiagLane([int]$Seq, $Card, [string]$Label, [string]$Body) {
    # Espace d'exécution préparé une fois et réutilisé (copier toutes les fonctions prenait environ une seconde).
    $rs = Get-DiagLaneRunspace
    foreach ($kv in @{ DiagCard = $Card; DiagName = $Label; DiagBody = $Body; DiagSeq = $Seq }.GetEnumerator()) { $rs.SessionStateProxy.SetVariable($kv.Key, $kv.Value) }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        $StatusText = New-Object psobject   # controle-ok : file à part, sans fenêtre : remplaçant voulu
        Add-Member -InputObject $StatusText -MemberType ScriptProperty -Name Text -Value { '' } -SecondValue { param($v) $UiQueue.Enqueue(@('status', "$v")) }
        $script:CurrentItem = $DiagCard; $script:CurrentItemName = $DiagName
        $script:ElevatedError = $null; $script:ElevatedDetail = $null
        $err = $null
        $code = try { Invoke-Elevated $DiagBody -Follow } catch { $err = $_.Exception.Message; 1 }
        $UiQueue.Enqueue(@('diagdone', $DiagSeq, $code, "$script:ElevatedError", "$script:ElevatedDetail", $err))
    }.ToString())
    @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke() }
}

# Messages des files (avancement, journal) appliqués au fil de l'eau ; fins traitées une à la fois.
$DiagLaneTimer = New-Object Windows.Threading.DispatcherTimer
$DiagLaneTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$DiagLaneTimer.Add_Tick({ try { Invoke-DiagLanePump } catch { Write-Log "Suivi des corrections : $($_.Exception.Message)" 'ERROR' } })
function Invoke-DiagLanePump {
    if (-not $script:DiagPumping) {
        $script:DiagPumping = $true
        try {
            $m = $null
            while ($script:DiagMsgs.TryDequeue([ref]$m)) {
                if ($m[0] -eq 'diagdone') { [void]$script:DiagDoneList.Add(@($m | Select-Object -Skip 1)) }
                else { try { Invoke-LaneMessage $m $null } catch { Write-Log "Message d'une correction non traité : $($_.Exception.Message)" 'ERROR' } }
            }
        }
        finally { $script:DiagPumping = $false }
    }
    # File séparée finie sans message de fin (espace d'exécution tombé) : vue à deux passages de suite (le message
    # posté juste avant la fin a été relevé entre-temps), puis notée en échec pour libérer sa place et son bouton.
    foreach ($j in @($script:DiagRunning | Where-Object { $_.Lane -and $_.LaneRef -and $_.LaneRef.Handle.IsCompleted })) {
        if (@($script:DiagDoneList | Where-Object { $_[0] -eq $j.Seq }).Count) { continue }
        $j.EndedTicks = [int]$j.EndedTicks + 1
        if ($j.EndedTicks -lt 2) { continue }
        $why = @($j.LaneRef.PS.Streams.Error | Select-Object -First 1)
        [void]$script:DiagDoneList.Add(@($j.Seq, 1, '', '', "correction arrêtée sans résultat$(if ($why.Count) { " : $($why[0])" })"))
        $DiagLaneTimer.Start()
    }
    if ($script:DiagFinishing -or -not $script:DiagDoneList.Count) {
        if (-not @($script:DiagRunning | Where-Object { $_.Lane }).Count -and -not $script:DiagDoneList.Count) { $DiagLaneTimer.Stop() }
        return
    }
    $script:DiagFinishing = $true
    try { $d = $script:DiagDoneList[0]; $script:DiagDoneList.RemoveAt(0); Complete-DiagLaneJob $d }
    finally { $script:DiagFinishing = $false; Invoke-DiagSchedule }   # file relancée même si la fin a échoué
}

function Complete-DiagLaneJob($Done) {
    $seq, $code, $elevErr, $detail, $err = $Done
    $job = @($script:DiagRunning | Where-Object { $_.Seq -eq $seq })[0]
    if (-not $job) { return }
    if ($job.LaneRef) {
        try { [void]$job.LaneRef.PS.EndInvoke($job.LaneRef.Handle) } catch { Write-Log "File de « $($job.Name) » : $($_.Exception.Message)" 'ERROR' }
        foreach ($e in $job.LaneRef.PS.Streams.Error) { Write-Log "File de « $($job.Name) » : $e" 'ERROR' }
        $job.LaneRef.PS.Dispose(); Restore-DiagLaneRunspace $job.LaneRef.RS
    }
    # Issue de la correction en cours dans la fenêtre (variables partagées) rendue telle quelle après celle de la file.
    $saved = @{ O = $script:LastFixOutcome; T = $script:LastFixText; N = $script:LastFixNoChange; E = $script:ElevatedError; D = $script:ElevatedDetail }
    $script:ElevatedError = $elevErr; $script:ElevatedDetail = $detail
    $key = Get-FixKey $job.Id $job.Theme $job.Arg $job.RowLabel
    $script:LastFixOutcome = 'annulée'
    # Retirée des tâches en cours avant la fin : la nouvelle analyse et l'étape suivante ne la voient plus tourner.
    $script:DiagRunning.Remove($job)
    try { Complete-DiagFixRun $job.Run ([int]$code) $null $err }
    finally {
        Set-FixState $key $(switch ($script:LastFixOutcome) { 'ok' { 'ok' } 'échec' { 'err' } default { '' } })
        $script:LastFixOutcome = $saved.O; $script:LastFixText = $saved.T; $script:LastFixNoChange = $saved.N; $script:ElevatedError = $saved.E; $script:ElevatedDetail = $saved.D
    }
}

function Request-NextDiagFix([string]$Id, [string]$Theme, [string]$Arg, [string]$RowLabel, [string]$Label, [string]$Why, [switch]$Bulk) {
    $next = $DiagFixes[$Id].Then
    if (-not $next -or -not $DiagFixes.Contains($next)) { return }
    $n = $DiagFixes[$next]
    if ($n.NeedsArg -and -not $Arg) { return }
    # Logiciel désinstallé pendant la séance : plus d'étape suivante sur lui (deux lignes du même logiciel).
    if ($Arg -and (Get-SessionTargetTime $script:DiagRemoved $Arg)) { Write-Log "  Étape suivante « $($n.Label) » sans objet : logiciel déjà désinstallé"; return }
    $leaf = Get-ArgLeaf $Arg
    # Lancée par « Tout corriger » : gardée pour une seule question quand la file sera vide.
    if ($Bulk) { [void]$script:DiagNextPending.Add(@{ Next = $next; Theme = $Theme; Arg = $Arg; RowLabel = $RowLabel; Label = $Label; Why = $Why; Name = $(if ($leaf) { "$($n.Label) · $leaf" } else { $n.Label }) }); return }
    $extra = if ($n.Confirm) { "`n`n" + $(if ($leaf) { $n.Confirm -f $leaf } else { $n.Confirm }) } else { '' }
    $q = "« $Label » n'a pas abouti :`n$Why`n`nÉtape suivante : « $($n.Label) »`n$($n.Help)$extra`n`nLancer maintenant ?"
    if ((Show-XMessage $q "XPhare · Étape suivante" 'YesNo' 'Question') -ne 'Yes') { Write-Log "  Étape suivante « $($n.Label) » non lancée (refusée)"; return }
    $name = if ($leaf) { "$($n.Label) · $leaf" } else { $n.Label }
    Write-Log "  Étape suivante ajoutée en tête de la file : $name"
    Add-DiagJob @{ Kind = 'Fix'; Id = $next; Theme = $Theme; Arg = $Arg; RowLabel = $RowLabel; Name = $name; Confirmed = $true; Chain = $true } -First
}

# Analyse demandée pendant une autre (ou pendant une photo, un audit…) : mise en file et lancée dès que possible,
# au lieu d'être refusée ; les boutons restent actifs, rien ne se grise ni ne se redessine pour autant.
$script:DiagThemeQueue = New-Object System.Collections.ArrayList
$DiagThemeTimer = New-Object Windows.Threading.DispatcherTimer
$DiagThemeTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$DiagThemeTimer.Add_Tick({
    if (-not $script:DiagThemeQueue.Count) { $DiagThemeTimer.Stop(); return }
    if ($script:DiagBusy -or $script:Running -or $script:RunStarting) { return }
    $k = $script:DiagThemeQueue[0]; $script:DiagThemeQueue.RemoveAt(0)
    try { Invoke-DiagTheme $k } catch { Write-Log "Analyse en attente « $k » : $($_.Exception.Message)" 'ERROR' }
})
function Add-DiagThemeRequest([string]$Key) {
    if ($script:DiagBusy -eq $Key -or $script:DiagThemeQueue -contains $Key) { return }
    [void]$script:DiagThemeQueue.Add($Key)
    $DiagThemeTimer.Start()
    Update-DiagView ''
}

$DiagMaxMinutes = 30   # durée au-delà de laquelle l'analyse d'un thème est abandonnée (Windows ne répond plus)
function Invoke-DiagTheme([string]$Key) {
    if (Test-RunBusy) { return }
    if ($script:DiagBusy) { Add-DiagThemeRequest $Key; return }
    $script:DiagThemeQueue.Remove($Key)
    $t = $DiagThemes[$Key]
    # Occupée dès la question : une analyse en attente ne démarre pas pendant qu'elle est posée.
    $script:DiagBusy = $Key
    if ($t.Confirm -and (Show-XMessage "$($t.Confirm)`n`nContinuer ?" "XPhare · $($t.Label)" 'YesNo' 'Question') -ne 'Yes') { $script:DiagBusy = $null; return }
    Update-DiagView $Key
    try {
        # Contrôles du catalogue rattachés à ce thème : évalués à la suite des analyses du thème.
        $checks = @(Get-ThemeCatalogChecks $Key)
        $code = if ($Key -ne 'Catalog' -and $checks.Count) { "$($t.Fn); Get-DiagCatalog" } else { $t.Fn }
        $rows = @(Invoke-InBackground -Functions (@($t.Fn, 'Get-MainIPv4') + $DiagHelpers + @($t.Needs | Where-Object { $_ }) | Sort-Object -Unique) -Variables @{ IsAdmin = $IsAdmin; IsServer = $IsServerDetected; NetServices = $NetServices; RootPath = $RootPath; KeyScanEnabled = $KeyScanEnabled; LegacyToolFiles = $LegacyToolFiles; CatalogChecks = $checks } -Script ([scriptblock]::Create($code)) -MaxMinutes $(if ($t.Manual) { 0 } else { $DiagMaxMinutes }) | ForEach-Object { $_ })
        # Rien renvoyé alors que l'analyse a eu des erreurs : analyse incomplète, résultats précédents gardés.
        if (-not $rows.Count -and $script:LastBackgroundErrors -and $script:DiagResults.Contains($Key)) {
            throw "analyse incomplète ($($script:LastBackgroundErrors) erreur(s) : $($script:LastBackgroundError)) ; résultats précédents gardés"
        }
        Save-DiagHistory $Key $rows
        # Avant / après : état différent de l'analyse précédente de cette session, sinon de la visite précédente.
        $names = @{ ok = 'OK'; warn = 'à vérifier'; err = 'erreur' }
        $before = @{}; if ($script:DiagResults.Contains($Key)) { foreach ($r in $script:DiagResults[$Key].Rows) { $before[$r.Label] = $r.State } }
        if (-not $script:DiagVisits.ContainsKey($Key)) { $script:DiagVisits[$Key] = Get-DiagVisit $Key }
        $visit = $script:DiagVisits[$Key]
        foreach ($r in $rows) {
            if ($before.ContainsKey($r.Label)) { if ($before[$r.Label] -ne $r.State) { $r.Detail += " · avant : $($names[$before[$r.Label]])" } }
            elseif ($visit -and $visit.States.ContainsKey($r.Label) -and $visit.States[$r.Label] -ne $r.State) { $r.Detail += ' · visite du {0:dd/MM/yyyy} : {1}' -f $visit.Date, $names[$visit.States[$r.Label]] }
        }
        Add-SolutionHints $Key $rows
        # Plantages d'un logiciel retiré du poste depuis (désinstallé, seuls des fichiers restent) : plus affichés.
        $gone = @($rows | Where-Object { $_.PSObject.Properties['Retired'] -and $_.Retired })
        # Restes supprimés seulement si les droits sont déjà là (outil administrateur ou session ouverte) : une analyse
        # n'ouvre jamais de fenêtre d'autorisation à elle seule.
        $canClean = $IsAdmin -or (Test-AdminAgent)
        foreach ($r in $gone) {
            Write-Log "  $($r.Label) : logiciel retiré du poste, plus signalé$(if (-not $canClean) { ' (fichiers restants : à la prochaine correction en administrateur)' })"
            if ($canClean) { Request-LeftoverRemoval "$($r.FixArg)" $Key }
        }
        if ($gone.Count) { $rows = @($rows | Where-Object { -not ($_.PSObject.Properties['Retired'] -and $_.Retired) }) }
        Add-TrendHints $Key $rows
        # Espace disque : tendance de la place libre d'une visite à l'autre.
        if ($Key -eq 'Disk') { Save-DiskMeasure; $trendRow = Get-DiskTrendRow; if ($trendRow) { $rows = @($rows) + @($trendRow) } }
        $script:DiagLastTheme = $Key
        if (-not $script:DiagFirst.ContainsKey($Key)) { $m = @{}; foreach ($r in $rows) { $m[$r.Label] = $r.State }; $script:DiagFirst[$Key] = @{ Time = Get-Date; States = $m } }
        $script:DiagResults[$Key] = @{ Label = $t.Label; Time = Get-Date; Rows = $rows }
        $bad = @($rows | Where-Object State -ne 'ok')
        Write-Log "Diagnostic $($t.Label) : $($rows.Count - $bad.Count) OK, $($bad.Count) à voir."
        foreach ($r in $bad) { Write-Log "  $($r.Label) : $($r.Detail)" 'WARN' }
    }
    catch { Write-Log "Diagnostic $($t.Label) interrompu : $($_.Exception.Message)" 'ERROR'; Show-Toast "Diagnostic $($t.Label) interrompu" 'err' }
    finally { $script:DiagBusy = $null }
    Update-DiagView $Key
    # Nouvelle analyse attendue d'un autre thème (repoussée pendant celle-ci) : lancée maintenant.
    if ($script:DiagRechecks.Count -and -not $script:DiagRechecking) { Invoke-DiagRechecks }
}

# Diagnostic d'un autre poste du réseau du client, à distance (WinRM, comme l'analyse RDS) : mêmes analyses que sur ce
# poste, lancées là-bas avec le compte du technicien (administrateur du domaine en général), en lecture seule. Les thèmes
# propres à l'utilisateur (session, bureautique) ne sont pas proposés : ils liraient le compte du technicien. Résultat :
# rapport HTML, ouvert à la demande.
$RemoteDiagThemes = 'Stability', 'Timeline', 'Performance', 'Disk', 'Updates', 'Hardware', 'Network', 'Print', 'Security'
function Invoke-RemoteDiag {
    if ($script:DiagBusy -or (Test-RunBusy)) { return }
    $pc = "$(Show-XInput 'Nom ou adresse IP du poste à analyser (même réseau ou VPN, gestion à distance WinRM active : habituel sur un domaine) :' 'XPhare · Analyser un autre poste')".Trim()
    if (-not $pc) { return }
    $choices = foreach ($k in $RemoteDiagThemes) { [pscustomobject]@{ Key = $k; Label = $DiagThemes[$k].Label; Detail = $DiagThemes[$k].Hint; Checked = $k -in 'Stability', 'Timeline', 'Performance', 'Disk', 'Updates', 'Hardware'; Enabled = $true } }
    $r = Show-ChoiceDialog "Analyser $pc" 'Analyses lancées sur l''autre poste, en lecture seule, avec votre compte (droits administrateur sur ce poste nécessaires). Session et bureautique ne sont pas proposées : elles concernent l''utilisateur assis devant le poste.' $choices
    if (-not $r) { return }
    $keys = @($RemoteDiagThemes | Where-Object { $r[$_] })
    if (-not $keys.Count) { return }
    # Fonctions des thèmes et celles dont elles ont besoin (Needs), comme pour un diagnostic local.
    $fns = @($keys | ForEach-Object { $DiagThemes[$_].Fn; $DiagThemes[$_].Needs } | Where-Object { $_ }) + @('Get-MainIPv4') + $DiagHelpers | Sort-Object -Unique
    $code = (($fns | ForEach-Object { "function $_ {`r`n$((Get-Item "function:$_").Definition)`r`n}" }) -join "`r`n") + "`r`n`$IsAdmin = `$true; `$NetServices = @{}; `$IsServer = (Get-CimInstance Win32_OperatingSystem).ProductType -ne 1`r`n" +
            (($keys | ForEach-Object { "[pscustomobject]@{ Key = '$_'; Rows = @($($DiagThemes[$_].Fn) | ForEach-Object { `$_ }) }" }) -join "`r`n")
    $script:DiagBusy = 'Remote'
    $StatusText.Text = "Analyse de $pc à distance…"
    Write-Log "Diagnostic à distance de $pc : $(($keys | ForEach-Object { $DiagThemes[$_].Label }) -join ', ')…"
    $out = $null; $err = $null
    try {
        $out = @(Invoke-InBackground -Functions @() -Variables @{ Pc = $pc; Code = $code } -Script {
            try {
                Test-WSMan -ComputerName $Pc -ErrorAction Stop | Out-Null
                @(Invoke-Command -ComputerName $Pc -ScriptBlock ([scriptblock]::Create($Code)) -ErrorAction Stop)
            }
            catch { [pscustomobject]@{ Error = $_.Exception.Message } }
        })
        $err = @($out | Where-Object { $_.PSObject.Properties['Error'] } | ForEach-Object Error) -join ' '
    }
    finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    if ($err -or -not $out.Count) {
        $why = if ($err -match 'WinRM|WS-Management|5985|client ne peut pas se connecter|cannot connect') { 'gestion à distance (WinRM) non joignable : poste éteint, hors réseau, pare-feu, ou WinRM inactif (« winrm quickconfig » sur le poste, ou stratégie du domaine)' }
               elseif ($err -match 'Accès refusé|Access is denied') { 'accès refusé : il faut un compte administrateur de ce poste (lancer XPhare avec un compte administrateur du domaine)' }
               else { $err }
        Write-Log "  Diagnostic à distance de $pc impossible : $why" 'ERROR'
        [void](Show-XMessage "Analyse de $pc impossible :`n`n$why" 'XPhare · Analyser un autre poste' 'OK' 'Warning')
        return
    }
    # Rapport non écrit (dossier plein ou protégé) : l'analyse n'est pas perdue, ses résultats restent dans le journal.
    $file = try { Export-RemoteDiagReport $pc $out } catch { Write-Log "  Rapport de $pc non écrit : $($_.Exception.Message)" 'ERROR'; '(non écrit, voir le journal)' }
    $bad = @($out | ForEach-Object { $_.Rows } | Where-Object { $_.State -ne 'ok' })
    Write-Log "  Diagnostic à distance de $pc : $(@($out | ForEach-Object { $_.Rows }).Count) point(s), $($bad.Count) à voir · rapport : $file"
    foreach ($b in $bad) { Write-Log "    $($b.Label) : $($b.Detail)" 'WARN' }
    if (-not (Test-Path -LiteralPath $file)) { [void](Show-XMessage "Analyse de $pc terminée : $($bad.Count) point(s) à voir.`n`nLe rapport n'a pas pu être écrit : les résultats sont dans le journal." 'XPhare · Analyser un autre poste' 'OK' 'Warning') }
    elseif ((Show-XMessage ("Analyse de $pc terminée : $($bad.Count) point(s) à voir.`n`nRapport : $file`n`nL'ouvrir maintenant ?") 'XPhare · Analyser un autre poste' 'YesNo' 'Question') -eq 'Yes' -and -not $script:TroubleQuiet) { Start-Process $file }
    # Corrections possibles sur l'autre poste : celles qui se lancent sans l'utilisateur (compte système ou administrateur).
    $fixable = @(foreach ($r in $out) { foreach ($row in $r.Rows) { if ($row.State -ne 'ok' -and $row.Fix -and (Test-SchedulableFix $row.Fix)) { [pscustomobject]@{ Fix = $row.Fix; Theme = $r.Key; Label = $row.Label } } } })
    if ($fixable.Count -and -not $AuditMode) { Invoke-RemoteFixes $pc $fixable }
}

function Export-RemoteDiagReport([string]$Pc, $Results) {
    $h = { param($s) [Net.WebUtility]::HtmlEncode("$s") }
    $names = @{ ok = 'OK'; warn = 'À VÉRIFIER'; err = 'ERREUR' }
    $body = foreach ($res in $Results) {
        $t = $DiagThemes[$res.Key]
        $trs = foreach ($row in @($res.Rows)) { "<tr><td class='st'><span class='b $($row.State)'>$($names["$($row.State)"])</span></td><td class='lbl'>$(& $h $row.Label)</td><td>$(& $h $row.Detail)</td></tr>" }
        "<h2>$(& $h $t.Label)</h2><table>$($trs -join '')</table>"
    }
    $file = Join-Path $LogDir ('Poste_{0}_{1:yyyyMMdd_HHmm}.html' -f ($Pc -replace '[^\w\.-]', '_'), (Get-Date))
    $html = @"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Diagnostic de $(& $h $Pc)</title>
<style>body{font-family:Arial,sans-serif;margin:24px;color:#1b1b1f}h1{margin:0}.sub{color:#666;margin:4px 0 18px}h2{border-bottom:2px solid #0067c0;padding-bottom:4px;margin-top:26px}
table{border-collapse:collapse;width:100%}td{border-bottom:1px solid #e3e3e8;padding:6px 8px;vertical-align:top;font-size:13px}td.lbl{font-weight:bold;width:24%}td.st{width:90px}
.b{display:inline-block;padding:2px 7px;border-radius:3px;font-size:11px;font-weight:bold;color:#fff}.b.ok{background:#1a7f37}.b.warn{background:#bf8700}.b.err{background:#d1242f}</style></head><body>
<h1>Diagnostic à distance · $(& $h $Pc)</h1><div class="sub">XPhare $(& $h $ToolVersion) · lancé depuis $(& $h $env:COMPUTERNAME) par $(& $h $env:USERNAME) le $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date)) · lecture seule</div>
$($body -join "`r`n")
</body></html>
"@
    [IO.File]::WriteAllText($file, (ConvertTo-BrandHtml $html), (New-Object Text.UTF8Encoding $true))
    $file
}

function Invoke-DiagSymptom([int]$Index) {
    if (Test-RunBusy) { return }
    $s = $DiagSymptoms[$Index]
    $script:DiagSymptom = $s
    Write-Log "Diagnostic par symptôme : $($s.Label)"
    foreach ($k in $s.Keys) { Invoke-DiagTheme $k }
    $ContentScroll.ScrollToTop()
}

# Corrections sûres des points trouvés : une seule fenêtre administrateur pour toutes, puis nouvelle analyse des thèmes concernés.
function Invoke-DiagSafeFixes {
    if ((Test-AuditBlocked 'la correction des points sûrs') -or (Test-RunBusy)) { return }
    $todo = @(@(foreach ($k in @($script:DiagResults.Keys)) { foreach ($r in $script:DiagResults[$k].Rows) {
        if ($r.Fix -and $r.State -ne 'ok' -and $DiagFixes.Contains($r.Fix) -and $DiagFixes[$r.Fix].Safe) { [pscustomobject]@{ Fix = $r.Fix; Theme = $k } } } }) | Sort-Object Fix -Unique)
    if (-not $todo.Count) { Show-Toast 'Aucune correction sûre à appliquer' 'info'; return }
    $list = ($todo | ForEach-Object { "•  $($DiagFixes[$_.Fix].Label)" }) -join "`n"
    if ((Show-XMessage "Corrections à appliquer :`n`n$list`n`nContinuer ?" 'XPhare · Corriger les points sûrs' 'YesNo' 'Question') -ne 'Yes') { return }
    Write-Log "Diagnostic · corrections sûres : $(($todo | ForEach-Object { $DiagFixes[$_.Fix].Label }) -join ', ')"
    Invoke-QueuedAction "Corriger les points sûrs · $($todo.Count)" { param($todo) Invoke-DiagSafeFixesNow $todo } $todo
}
function Invoke-DiagSafeFixesNow($todo) {
    $todo = @($todo)
    $admin = @($todo | Where-Object { $DiagFixes[$_.Fix].Admin })
    $adminFailed = @()
    if ($admin.Count) {
        # Corrections qui touchent des réglages relevés avant (annulables) : relevé fait dans la même fenêtre administrateur.
        $protResult = Get-ResultFile 'Protection'
        $prot = @($admin | ForEach-Object { $p = Get-FixProtection $_.Fix; if ($p) { New-ProtectionScript $_.Fix $DiagFixes[$_.Fix].Label $_.Theme $p $protResult } })
        $body = (($prot + @("`$failed = @()")) -join "`r`n") + "`r`n" + (($admin | ForEach-Object { "try { $(ConvertTo-InlineFix $DiagFixes[$_.Fix].Admin) } catch { `$failed += $(ConvertTo-PsLiteral $DiagFixes[$_.Fix].Label) }" }) -join "`r`n") +
                "`r`nif (`$failed.Count) { throw (`$failed -join ' ¦ ') }"
        if ((Invoke-Elevated $body -Plan 'Corrections administrateur') -ne 0) {
            $labels = @($admin | ForEach-Object { $DiagFixes[$_.Fix].Label })
            # Séparateur « ¦ » : un libellé de correction peut contenir une virgule.
            $adminFailed = @("$script:ElevatedError" -split ' ¦ ' | ForEach-Object { $_.Trim() } | Where-Object { $labels -contains $_ })
            # Échec avant les corrections (relevé, lancement) : aucune n'est comptée comme faite.
            if (-not $adminFailed.Count) { $adminFailed = $labels }
        }
        if ($prot.Count) { Write-ProtectionResult 'Corriger les points sûrs' @(Read-ResultFile $protResult) }
    }
    foreach ($x in $todo) {
        $f = $DiagFixes[$x.Fix]
        $ok = $true
        if ($f.User) { try { & $f.User | Out-Null } catch { $ok = $false; Write-Log "  ERREUR - $($f.Label) : $($_.Exception.Message)" 'ERROR' } }
        elseif ($adminFailed -contains $f.Label) { $ok = $false }
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = $f.Label }) $(if ($ok) { 'Fait' } else { 'Échec' }) (-not $ok)
    }
    # Tous les thèmes qui signalaient une de ces corrections sont relus (une correction peut venir de plusieurs thèmes).
    $fixes = @($todo | ForEach-Object Fix)
    $themes = @($script:DiagResults.Keys | Where-Object { $th = $_; @($script:DiagResults[$th].Rows | Where-Object { $fixes -contains $_.Fix }).Count })
    foreach ($k in @(@($themes) + @($todo | ForEach-Object Theme) | Sort-Object -Unique)) { if ($DiagThemes.Contains($k)) { Invoke-DiagTheme $k } }
    if ($adminFailed.Count) { throw "corrections appliquées, sauf : $($adminFailed -join ', ')" }
    "$($todo.Count) correction(s) appliquée(s)"
}

# Nettoyage choisi parmi les éléments sans risque de Get-DiskItems. Renvoie la place libérée.
# Programmes lancés à l'ouverture de session, avec leur état dans le Gestionnaire des tâches (clés StartupApproved :
# premier octet 02 = activé, 03 = désactivé). Désactiver ainsi est réversible et ne supprime rien. Outil lancé avec un
# autre compte administrateur : ce sont les programmes du compte de la session (sa ruche et son dossier Démarrage).
function Get-StartupEntries {
    $user = 'HKCU:'
    $userStartup = [Environment]::GetFolderPath('Startup')
    if ($script:OtherAccount) {
        $sid = Get-InteractiveUserSid; $prof = Get-ProfileRoot
        if ($sid) { $user = "Registry::HKEY_USERS\$sid" }
        if ($prof) { $userStartup = Join-Path $prof 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup' }
    }
    $sources = @(
        @{ Hive = $user; Run = 'Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'Run'; Where = 'compte' }
        @{ Hive = 'HKLM:'; Run = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Approved = 'Run'; Where = 'tous les comptes' }
        @{ Hive = 'HKLM:'; Run = 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'Run32'; Where = 'tous les comptes' }
    )
    $ap = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $state = { param($hive, $kind, $name) $v = (Get-ItemProperty "$hive\$ap\$kind" -Name $name -ErrorAction SilentlyContinue).$name; -not ($v -is [byte[]] -and ($v[0] -band 1)) }
    foreach ($s in $sources) {
        $vals = Get-ItemProperty "$($s.Hive)\$($s.Run)" -ErrorAction SilentlyContinue
        if (-not $vals) { continue }
        foreach ($pr in $vals.PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' }) {
            [pscustomobject]@{ Name = $pr.Name; Command = "$($pr.Value)"; Hive = $s.Hive; Kind = $s.Approved; Where = $s.Where; Enabled = & $state $s.Hive $s.Approved $pr.Name }
        }
    }
    foreach ($f in @(@($user, $userStartup, 'compte'), @('HKLM:', [Environment]::GetFolderPath('CommonStartup'), 'tous les comptes'))) {
        foreach ($lnk in Get-ChildItem -LiteralPath $f[1] -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }) {
            [pscustomobject]@{ Name = $lnk.Name; Command = $lnk.FullName; Hive = $f[0]; Kind = 'StartupFolder'; Where = "$($f[2]), dossier Démarrage"; Enabled = & $state $f[0] 'StartupFolder' $lnk.Name }
        }
    }
}

function Show-StartupManager {
    $items = @(Get-StartupEntries)
    if (-not $items.Count) { return 'Aucun programme lancé à l''ouverture de session' }
    $i = 0
    $memNow = @{}; foreach ($g in Get-Process | Group-Object ProcessName) { $memNow[$g.Name] = ($g.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB }
    $choices = foreach ($e in $items) {
        $i++; $e | Add-Member -NotePropertyName Key -NotePropertyValue "S$i" -Force
        # Programme seul, sans ses arguments (wscript.exe "C:\x\y.vbs") ni guillemets.
        $cmd = $e.Command -replace '^"([^"]+)".*$', '$1' -replace '^(.+?\.exe)\s.*$', '$1' -replace '\s+/.*$|\s+-.*$', '' -replace '"', ''
        if (-not $cmd) { $cmd = '(commande vide)' }
        # Mémoire prise en ce moment par ce programme : repère les gourmands à couper sur un poste de 8 Go.
        $mb = try { $memNow[[IO.Path]::GetFileNameWithoutExtension((Split-Path $cmd -Leaf))] } catch { $null }
        [pscustomobject]@{ Key = $e.Key; Label = $e.Name; Detail = "$($e.Where) · $(Split-Path $cmd -Leaf)$(if ($mb -ge 20) { ' · {0:N0} Mo en ce moment' -f $mb })"; Checked = $e.Enabled; Enabled = $true }
    }
    $r = Show-ChoiceDialog 'Programmes au démarrage' 'Coché = lancé à l''ouverture de session. Décocher désactive comme le Gestionnaire des tâches : rien n''est supprimé, on peut le recocher plus tard. Garder l''antivirus, le VPN, les pilotes (son, pavé tactile) et les outils de l''entreprise.' @(@{ Header = 'Lancés à l''ouverture de session'; Choices = @($choices) })
    if (-not $r) { return 'Annulé' }
    $changes = @($items | Where-Object { [bool]$r[$_.Key] -ne [bool]$_.Enabled })
    if (-not $changes.Count) { return 'Aucun changement' }
    $ap = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    $bytes = { param([bool]$on) if ($on) { '[byte[]](2,0,0,0,0,0,0,0,0,0,0,0)' } else { '[byte[]](@(3,0,0,0) + [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()))' } }
    $lines = foreach ($c in $changes) {
        $key = ConvertTo-PsLiteral "$($c.Hive)\$ap\$($c.Kind)"
        "if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }; Set-ItemProperty -Path $key -Name $(ConvertTo-PsLiteral $c.Name) -Value $(& $bytes ([bool]$r[$c.Key])) -Type Binary"
    }
    $needAdmin = [bool]@($changes | Where-Object { $_.Hive -ne 'HKCU:' }).Count -and -not $IsAdmin
    if ($needAdmin) {
        $code = Invoke-Elevated ($lines -join "`r`n")
        if ($code -ne 0) { throw "non appliqué$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
    }
    else { & ([scriptblock]::Create($lines -join "`r`n")) }
    $off = @($changes | Where-Object { -not $r[$_.Key] }); $on = @($changes | Where-Object { $r[$_.Key] })
    foreach ($c in $changes) { Write-Log "  Démarrage : $($c.Name) $(if ($r[$c.Key]) { 'réactivé' } else { 'désactivé' }) ($($c.Where))" }
    '{0} désactivé(s), {1} réactivé(s) · effet à la prochaine ouverture de session' -f $off.Count, $on.Count
}

# Résultat annoncé d'un nettoyage (en Go). Échec seulement si presque rien n'est parti d'un nettoyage assez gros pour
# être mesuré : sous 0,2 Go, les écritures normales de Windows pendant l'opération faussent la comparaison.
$DiskCleanMeasurableGB = 0.2
function Get-CleanupVerdict([double]$Gain, [double]$Expected) {
    $size = { param($g) if ($g -lt 1) { '{0:N0} Mo' -f ([math]::Max(0, $g) * 1024) } else { '{0:N1} Go' -f $g } }
    if ($Expected -lt $DiskCleanMeasurableGB) { return @{ Ok = $true; Text = "nettoyage fait ($(& $size $Expected) prévus)" } }
    if ($Gain -lt $Expected / 20) { return @{ Ok = $false; Text = "presque rien n'a été libéré ($(& $size $Gain) sur $(& $size $Expected) prévus) : fichiers en cours d'utilisation (fermer les programmes, ou redémarrer puis relancer)" } }
    if ($Gain -lt $Expected / 2) { return @{ Ok = $true; Text = "$(& $size $Gain) libérés sur $(& $size $Expected) prévus (le reste est en cours d'utilisation : redémarrer puis relancer)" } }
    @{ Ok = $true; Text = "$(& $size $Gain) libérés" }
}

$DiskCleanBinScript = @'
foreach ($bin in Get-ChildItem -LiteralPath "$env:SystemDrive\`$Recycle.Bin" -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^S-1-(5-21|12-1)-[\d-]+$' }) { & cmd.exe /d /c "rd /s /q `"$($bin.FullName)`" >nul 2>&1" }
'@

function Invoke-DiskCleanup {
    $items = @(Invoke-InBackground -Functions 'Get-DiskItems', 'Get-FolderSize' -Variables @{} -Script { Get-DiskItems } | Where-Object { $_.Cleanable -and $_.Size -gt 10MB } | Sort-Object Size -Descending)
    if (-not $items.Count) { return 'Rien à nettoyer' }
    $extra = @{ Hiberfil = ' · désactive la veille prolongée et le démarrage rapide'; RecycleBin = ' · vidée pour tous les comptes'; Teams = ' · Teams sera fermé'; WuCache = ' · déjà installées, rien n''est perdu' }
    $choices = foreach ($i in $items) { [pscustomobject]@{ Key = $i.Key; Label = $i.Label; Detail = ('{0:N1} Go{1}' -f ($i.Size / 1GB), $extra[$i.Key]); Checked = $i.Key -notin 'Hiberfil', 'RecycleBin'; Enabled = $true } }
    $r = Show-ChoiceDialog 'Libérer de l''espace' 'Cochée = supprimée. Téléchargements, fichiers Outlook et ancienne installation de Windows ne sont jamais supprimés ici (pour Windows.old : Nettoyage de disque Windows).' @(@{ Header = 'Éléments supprimables sans risque'; Choices = @($choices) })
    if (-not $r) { return 'Annulé' }
    $sel = @($items | Where-Object { $r[$_.Key] })
    if (-not $sel.Count) { return 'Rien de coché' }
    # Dossiers du compte (vidés en administrateur) : emplacement venu de ses variables, donc vérifié.
    $profileRoot = Get-ProfileRoot
    foreach ($i in $sel | Where-Object { $_.Key -in 'UserTemp', 'Teams' }) {
        $ok = @($i.Paths | Where-Object { if ($i.Key -eq 'UserTemp') { Test-SafeTempPath $_ } else { Test-PlainPathUnder $_ $profileRoot } })
        if ($ok.Count -lt @($i.Paths).Count) { Write-Log "  Nettoyage : emplacement inattendu ignoré pour « $($i.Label) » : $((@($i.Paths) | Where-Object { $ok -notcontains $_ }) -join ', ')" 'WARN' }
        $i.Paths = $ok
    }
    $empty = { param($p) "Get-ChildItem -LiteralPath $(ConvertTo-PsLiteral $p) -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue" }
    $lines = foreach ($i in $sel) {
        switch ($i.Key) {
            'WuCache'     { "Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue"; & $empty $i.Paths[0]; "Start-Service wuauserv -ErrorAction SilentlyContinue" }
            'Dumps'       { foreach ($p in $i.Paths) { "Remove-Item -LiteralPath $(ConvertTo-PsLiteral $p) -Recurse -Force -ErrorAction SilentlyContinue" } }
            'DeliveryOpt' { 'Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue' }
            # Clear-RecycleBin ne vide que celle du compte qui l'exécute (souvent l'administrateur, pas l'utilisateur) :
            # dossier de chaque compte retiré, Windows le recrée. « rd » ne suit pas les liens vers d'autres dossiers.
            'RecycleBin'  { $DiskCleanBinScript }
            'Hiberfil'    { 'powercfg.exe /hibernate off' }
            default       { foreach ($p in $i.Paths) { & $empty $p } }
        }
    }
    if ($sel.Key -contains 'Teams') { Get-SessionProcess ms-teams, Teams | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }
    $before = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace
    Write-Log "Nettoyage : $(($sel | ForEach-Object Label) -join ', ')"
    $code = if ($IsAdmin) { try { $null = & ([scriptblock]::Create($lines -join "`r`n")); $script:ElevatedError = $null; 0 } catch { $script:ElevatedError = $_.Exception.Message; 1 } } else { Invoke-Elevated ($lines -join "`r`n") }
    $gain = ((Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace - $before) / 1GB
    if ($code -ne 0) { throw "nettoyage incomplet$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
    # Succès annoncé seulement si la place a vraiment été libérée (fichiers en cours d'utilisation : rien ne part).
    $expected = ($sel | Measure-Object Size -Sum).Sum / 1GB
    Write-Log ('  Nettoyage : {0:N2} Go libérés sur {1:N2} Go prévus' -f $gain, $expected)
    $verdict = Get-CleanupVerdict $gain $expected
    if (-not $verdict.Ok) { throw $verdict.Text }
    $verdict.Text
}

