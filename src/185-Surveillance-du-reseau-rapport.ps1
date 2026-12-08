# Surveillance du réseau (suite de 180) : affichage en cours, analyse des mesures et rapport HTML.
function Get-NetPercentile($Hist, [double]$P, [int]$Total) {
    if (-not $Total) { return $null }
    $want = [math]::Ceiling($Total * $P); $acc = 0
    for ($i = 0; $i -lt $Hist.Length; $i++) { $acc += $Hist[$i]; if ($acc -ge $want) { return $i } }
    $Hist.Length - 1
}

# Fenêtre mise à jour chaque seconde (lecture de l'état partagé seulement).
function Update-NetMonitor {
    $m = $script:Mon
    if (-not $m) { return }
    $sh = $m.Shared
    while ($m.EventIndex -lt $sh.Events.Count) {
        $e = $sh.Events[$m.EventIndex]; $m.EventIndex++
        $line = '{0:HH:mm:ss} · {1}' -f $e.T, $e.Text
        $box = $m.Dialog.FindName('Events'); $box.AppendText("$line`r`n")
        # Fenêtre : 2 000 derniers événements (24 h de connexion qui décroche sans cesse ralentiraient l'affichage).
        # Le rapport et le journal, eux, les gardent tous.
        $m.EventLines = [int]$m.EventLines + 1
        if ($m.EventLines -gt 2200) {
            $keep = @($box.Text -split "`r`n" | Where-Object { $_ } | Select-Object -Last 2000)
            $box.Text = "… événements plus anciens : voir le rapport`r`n" + ($keep -join "`r`n") + "`r`n"
            $m.EventLines = $keep.Count
        }
        $box.ScrollToEnd()
        Write-Log "  Surveillance : $($e.Text)"
    }
    foreach ($t in $sh.Targets) {
        $u = $m.Ui[$t.Key]
        $total = $t.Ok + $t.Lost
        if ($total) {
            # Coupure en cours affichée comme telle (elle n'est comptée qu'au retour de la cible).
            $now = if ($t.Run -ge 2 -and $t.Down) { " · coupée depuis $(Format-Duration ((Get-Date) - $t.Down).TotalSeconds)" } else { '' }
            $u.Stats.Text = if ($t.Dns) { '{0}/{1} réponses · {2} échec(s) · {3} coupure(s){4}' -f $t.Ok, $total, $t.Lost, $t.Outages.Count, $now }
                            elseif (-not $t.Ok) { "aucune réponse · pertes $('{0:P0}' -f ($t.Lost / $total))$now" }
                            else { '{0} · moy. {1:N0} ms · max {2} ms · pertes {3:P1} · {4} coupure(s){5}' -f $(if ($t.Run) { 'pas de réponse' } else { "$($t.Last) ms" }), ($t.Sum / $t.Ok), $t.Max, ($t.Lost / $total), $t.Outages.Count, $now }
            $u.Stats.Foreground = Get-Brush $(if ($t.Run -ge 2) { '#FF6A60' } elseif ($t.Outages.Count -or $t.Lost) { '#E3A008' } else { '#8A8A94' })
        }
        [Threading.Monitor]::Enter($sh.Lock)
        try { $recent = @($t.Recent | Select-Object -Last 150) } finally { [Threading.Monitor]::Exit($sh.Lock) }
        $c = $u.Canvas; $c.Children.Clear()
        $w = $c.ActualWidth
        if ($w -gt 0) {
            $bw = $w / 150
            for ($i = 0; $i -lt $recent.Count; $i++) {
                $ms = $recent[$i]
                $h = if ($ms -lt 0) { 40 } elseif ($t.Dns) { 9 } else { [math]::Min(40, 3 + $ms / 150 * 37) }
                $bar = New-Object Windows.Shapes.Rectangle
                $bar.Width = [math]::Max(1, $bw - 1); $bar.Height = $h
                $bar.Fill = if ($ms -lt 0) { $m.Brush.Lost } elseif ($ms -gt 100) { $m.Brush.Slow } else { $m.Brush.Ok }
                [Windows.Controls.Canvas]::SetLeft($bar, $i * $bw); [Windows.Controls.Canvas]::SetTop($bar, 40 - $h)
                [void]$c.Children.Add($bar)
            }
        }
    }
    $tr = if ($sh.Traffic.Count) { $sh.Traffic[$sh.Traffic.Count - 1] }
    $own = if ($tr -and $null -ne $tr.OwnDown) { 'ce poste {0:N1} Mb/s reçus, {1:N1} envoyés' -f $tr.OwnDown, $tr.OwnUp } else { 'débit de ce poste : mesure…' }
    $lineTxt = if ($tr -and $null -ne $tr.LineDown) { 'ligne entière {0:N1} Mb/s reçus, {1:N1} envoyés · ' -f $tr.LineDown, $tr.LineUp } else { '' }
    $m.Dialog.FindName('LineText').Text = "Débit : $lineTxt$own · box : $($sh.Box.State)$(if ($sh.Options.Speed) { " · test de débit : $($sh.SpeedState)" })"
    $wf = if ($sh.Wifi.Count) { $sh.Wifi[$sh.Wifi.Count - 1] }
    $m.Dialog.FindName('WifiText').Text = if (-not $sh.Wireless) { 'Connexion par câble (pas de Wi-Fi à suivre)' } elseif ($wf -and $wf.Bssid) { "Wi-Fi $($wf.Ssid) : signal $($wf.Signal) % · canal $($wf.Channel) · borne $($wf.Bssid)" } else { 'Wi-Fi : mesure…' }
    $m.Dialog.FindName('LanText').Text = "Réseau local : $($sh.LanState)"
    $el = (Get-Date) - $sh.Begin
    $stop = $m.Dialog.FindName('StopText')
    if (-not $sh.Done) {
        if ($sh.Stop) { $stop.Text = 'ARRÊT…' }
        elseif ($sh.UntilStop) { $stop.Text = 'ARRÊTER · {0:hh\:mm\:ss}' -f $el }
        else { $stop.Text = 'ARRÊTER · reste {0:hh\:mm\:ss}' -f [TimeSpan]::FromSeconds([math]::Max(0, ($sh.Until - (Get-Date)).TotalSeconds)) }
    }
    elseif (-not $m.Completed) { Complete-NetMonitor }
}

# Analyse : statistiques par cible, coupures, épisodes de lenteur et leur cause probable (10 s par point).
function Get-NetMonAnalysis($Sh) {
    $stats = @(foreach ($t in $Sh.Targets) {
        $total = $t.Ok + $t.Lost
        [pscustomobject]@{ T = $t; Total = $total; Avg = $(if ($t.Ok) { [math]::Round($t.Sum / $t.Ok) } else { $null })
            Med = Get-NetPercentile $t.Hist 0.5 $t.Ok; P95 = Get-NetPercentile $t.Hist 0.95 $t.Ok; Max = $t.Max
            Loss = $(if ($total) { $t.Lost / $total } else { 0 }); Jitter = $(if ($t.JitN) { [math]::Round($t.JitSum / $t.JitN, 1) } else { $null }); Outages = @($t.Outages) }
    })
    $box = $Sh.Targets | Where-Object Key -eq 'Box' | Select-Object -First 1
    # Repère Internet : une cible publique proposée (pas un serveur du client ni une cible saisie à la main).
    $inet = @($Sh.Targets | Where-Object { -not $_.Dns -and $_.Key -ne 'Box' -and $_.Key -notlike 'Svc:*' -and $_.Key -notlike 'Extra*' })[0]
    $base = { param($t) $m = @($t.Buckets | Where-Object { $_.Med -ge 0 } | ForEach-Object Med | Sort-Object); if ($m.Count) { $m[[math]::Floor(($m.Count - 1) * 0.1)] } else { $null } }
    $bBase = if ($box) { & $base $box }; $iBase = if ($inet) { & $base $inet }
    $cap = @($Sh.Speed, $(if ($Sh.Box.MaxDown -gt 0 -and $Sh.Box.MaxDown -lt 2000) { $Sh.Box.MaxDown }), (@($Sh.Traffic | Where-Object { $null -ne $_.LineDown } | ForEach-Object LineDown | Measure-Object -Maximum).Maximum) | Where-Object { $_ -gt 0 })[0]
    $capUp = if ($Sh.Box.MaxUp -gt 0 -and $Sh.Box.MaxUp -lt 2000) { $Sh.Box.MaxUp }
    # Ligne pleine : réception ou émission proche de sa propre capacité (une ligne est asymétrique).
    $full = { param($tr) $null -ne $tr.LineDown -and (($cap -and $tr.LineDown -ge 0.6 * $cap) -or ($capUp -and $tr.LineUp -ge 0.6 * $capUp)) }
    $slow = { param($b, $ref) $b.Loss -ge 0.3 -or ($null -ne $ref -and $b.Med -ge 0 -and $b.Med -gt $ref + [math]::Max(60, $ref)) }
    $points = New-Object System.Collections.ArrayList
    if ($inet) {
        $boxAt = @{}; if ($box) { foreach ($b in $box.Buckets) { $boxAt[$b.T.ToString('s')] = $b } }
        # Débits et Wi-Fi parcourus une seule fois (listes et points dans l'ordre du temps) : rapport de 24 h rapide.
        $trList = @($Sh.Traffic); $wfList = @($Sh.Wifi); $ti = 0; $wi = 0
        foreach ($b in $inet.Buckets) {
            $bb = $boxAt[$b.T.ToString('s')]
            $localBad = $bb -and (& $slow $bb $bBase)
            if (-not $localBad -and -not (& $slow $b $iBase)) { continue }
            while ($ti -lt $trList.Count -and ($trList[$ti].T - $b.T).TotalSeconds -lt -15) { $ti++ }
            while ($wi -lt $wfList.Count -and ($wfList[$wi].T - $b.T).TotalSeconds -lt -45) { $wi++ }
            $tr = if ($ti -lt $trList.Count -and ($trList[$ti].T - $b.T).TotalSeconds -le 15) { $trList[$ti] }
            $wf = if ($wi -lt $wfList.Count -and ($wfList[$wi].T - $b.T).TotalSeconds -le 45) { $wfList[$wi] }
            $own = if ($tr) { $tr.OwnDown + $tr.OwnUp } else { $null }
            $lineUse = if ($tr -and $null -ne $tr.LineDown) { $tr.LineDown + $tr.LineUp } else { $null }
            $cause = if ($localBad) { if ($Sh.Wireless -and $wf -and $wf.Signal -lt 50) { 'Wi-Fi faible ou perturbé' } else { 'Réseau local (Wi-Fi, câble ou box)' } }
                     elseif ($null -ne $lineUse -and (& $full $tr) -and ($null -eq $own -or $own -lt 0.3 * $lineUse)) { 'Ligne saturée par un autre appareil' }
                     elseif ($null -ne $lineUse -and (& $full $tr)) { 'Ligne saturée par ce poste' }
                     elseif ($null -ne $lineUse) { 'Opérateur ou Internet (ligne peu chargée)' }
                     elseif ($null -ne $own -and $own -ge 5) { 'Ce poste utilise beaucoup la ligne' }
                     else { 'Cause indéterminée (débit de la ligne inconnu, ce poste consomme peu)' }
            [void]$points.Add(@{ T = $b.T; Cause = $cause; Med = $b.Med; Loss = $b.Loss; Own = $own; Line = $lineUse })
        }
    }
    # Points voisins (moins de 30 s d'écart) et de même cause : un épisode.
    $episodes = New-Object System.Collections.ArrayList
    foreach ($p in $points) {
        $last = if ($episodes.Count) { $episodes[$episodes.Count - 1] }
        if ($last -and $last.Cause -eq $p.Cause -and ($p.T - $last.End).TotalSeconds -le 30) { $last.End = $p.T.AddSeconds(10); $last.N++; if ($p.Med -gt $last.Max) { $last.Max = $p.Med }; if ($null -ne $p.Own) { $last.Own += $p.Own; $last.OwnN++ }; if ($null -ne $p.Line) { $last.Line += $p.Line; $last.LineN++ } }
        else { [void]$episodes.Add(@{ Start = $p.T; End = $p.T.AddSeconds(10); Cause = $p.Cause; N = 1; Max = $p.Med; Own = [double]$(if ($null -ne $p.Own) { $p.Own } else { 0 }); OwnN = [int]($null -ne $p.Own); Line = [double]$(if ($null -ne $p.Line) { $p.Line } else { 0 }); LineN = [int]($null -ne $p.Line) }) }
    }
    $bad = @{}
    foreach ($s in $stats) { $bad[$s.T.Key] = $s.Outages.Count -or ($s.Total -and $s.Loss -gt 0.02) }
    $others = @($stats | Where-Object { $_.T.Key -notin 'Box', 'Dns' -and $bad[$_.T.Key] })
    $min = [math]::Max(1, [math]::Round((($(if ($Sh.End) { $Sh.End } else { Get-Date })) - $Sh.Begin).TotalMinutes))
    # Saturation affirmée seulement si le débit de la ligne a été mesuré (box avec compteurs).
    $sat = @($episodes | Where-Object { $_.Cause -like 'Ligne saturée par un autre*' })
    # « Coupé » seulement avec de vraies coupures (2 mesures perdues de suite) ; des pertes éparses : avertissement.
    $cut = @{}; foreach ($s in $stats) { $cut[$s.T.Key] = [bool]$s.Outages.Count }
    $verdict, $state = if ($cut.Box) { 'Coupures dès la box : problème local (Wi-Fi, câble, carte réseau ou box elle-même)', 'err' }
        elseif ($inet -and $cut[$inet.Key]) { "Box stable mais Internet coupé : box côté opérateur ou ligne. Signaler à l'opérateur avec les horaires des coupures", 'err' }
        elseif ($bad.Box -or ($inet -and $bad[$inet.Key])) { "Pas de coupure, mais des pertes éparses (plus de 2 %) vers $(if ($bad.Box) { 'la box' } else { $inet.Label }) : ping limité par l'appareil, Wi-Fi ou câble à surveiller", 'warn' }
        elseif ($bad.Dns) { 'Internet stable mais le DNS échoue : serveurs DNS en cause (DNS de la box ou du serveur du client)', 'err' }
        elseif ($others.Count) {
            $never = @($others | Where-Object { -not $_.T.Ok }); $some = @($others | Where-Object { $_.T.Ok })
            "Réseau stable, mais $((@($(if ($never.Count) { "$(($never | ForEach-Object { $_.T.Label }) -join ', ') ne répond jamais (adresse, pare-feu ou ping bloqué : essayer nom:port)" }), $(if ($some.Count) { "$(($some | ForEach-Object { $_.T.Label }) -join ', ') ne répond pas par moments (serveur, service, VPN ou liaison entre sites)" }) | Where-Object { $_ })) -join ' ; ')", 'err' }
        elseif ($sat.Count) { "Pas de coupure, mais $($sat.Count) ralentissement(s) quand ce poste consommait peu : un autre appareil du réseau sature la ligne (voir le rapport : heures et appareils présents)", 'warn' }
        elseif ($episodes.Count) { "Pas de coupure, mais $($episodes.Count) ralentissement(s) : $((@($episodes | ForEach-Object Cause | Sort-Object -Unique)) -join ', ')", 'warn' }
        else { "Aucune coupure ni ralentissement pendant $(Format-Duration ($min * 60))", 'ok' }
    @{ Stats = $stats; Episodes = @($episodes); Verdict = $verdict; State = $state; Minutes = $min; Capacity = $cap; Inet = $inet; Box = $box }
}

# Fin (durée atteinte, arrêt ou fenêtre fermée) : résultat dans le diagnostic et la fiche, rapport écrit (pas ouvert).
function Complete-NetMonitor {
    $m = $script:Mon
    if (-not $m -or $m.Completed) { return }
    $m.Completed = $true
    $sh = $m.Shared
    $m.Timer.Stop()
    foreach ($e in $m.Engines) { try { $e.PS.Stop() } catch { }; try { $e.PS.Dispose(); $e.RS.Dispose() } catch { } }
    Set-KeepAwake $false
    if ($sh.Error) { Write-Log "Surveillance du réseau : moteur interrompu ($($sh.Error))" 'ERROR' }
    $a = Get-NetMonAnalysis $sh
    $file = Export-NetMonReport $sh $a
    $m.Dialog.Tag = $file   # rapport de cette fenêtre, même après une nouvelle surveillance
    $rows = @(foreach ($s in $a.Stats) {
        $t = $s.T
        $cuts = ($s.Outages | Select-Object -First 6 | ForEach-Object { '{0:HH:mm:ss} ({1} s)' -f $_.From, $_.Sec }) -join ', '
        $detail = if (-not $s.Total) { 'aucune mesure' } elseif ($t.Dns) { '{0}/{1} réponses · {2} échec(s)' -f $t.Ok, $s.Total, $t.Lost } elseif (-not $t.Ok) { "aucune réponse sur $($s.Total) mesure(s)" } else { 'moy. {0} ms · médiane {1} ms · 95 % sous {2} ms · max {3} ms · pertes {4:P1}' -f $s.Avg, $s.Med, $s.P95, $s.Max, $s.Loss }
        [pscustomobject]@{ Label = $t.Label; State = $(if ($s.Outages.Count) { 'err' } elseif ($t.Lost) { 'warn' } else { 'ok' })
            Detail = "$detail$(if ($cuts) { " · coupures : $cuts$(if ($s.Outages.Count -gt 6) { ' …' })" })"; Fix = $null }
    })
    $conclusion = [pscustomobject]@{ Label = 'Conclusion'; State = $a.State; Detail = "$($a.Verdict)$(if ($file) { " · rapport : $(Split-Path -Leaf $file)" })"; Fix = $(if ($file) { 'NetReportOpen' }) }
    $rows += $conclusion
    $script:DiagResults['Monitor'] = @{ Label = "Surveillance du réseau · $(Format-Duration ($a.Minutes * 60))"; Time = $sh.Begin; Rows = $rows }
    Write-Log "Surveillance du réseau terminée ($(Format-Duration ($a.Minutes * 60))) : $($a.Verdict)$(if ($file) { " · rapport : $file" })" $(if ($a.State -eq 'ok') { 'INFO' } else { 'WARN' })
    Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Surveillance du réseau ($(Format-Duration ($a.Minutes * 60)))" }) $a.Verdict ($a.State -eq 'err')
    $v = $m.Dialog.FindName('Verdict')
    $v.Text = $a.Verdict
    $v.Foreground = Get-Brush $(switch ($a.State) { 'ok' { '#3FB950' } 'warn' { '#E3A008' } default { '#FF6A60' } })
    $m.Dialog.FindName('StopText').Text = 'FERMER'
    Update-DiagView 'Monitor'
}

# Bouton « OUVRIR LE RAPPORT » : rapport (à jour des mesures faites) écrit puis ouvert. Fin de surveillance : déjà écrit.
function Open-NetMonReport {
    $m = $script:Mon
    # En cours : lu sous le verrou du moteur (listes complétées pendant la lecture sinon).
    $file = if ($m -and -not $m.Completed) { [Threading.Monitor]::Enter($m.Shared.Lock); try { Export-NetMonReport $m.Shared (Get-NetMonAnalysis $m.Shared) } finally { [Threading.Monitor]::Exit($m.Shared.Lock) } } else { $script:NetReport }
    if ($file -and (Test-Path -LiteralPath $file)) { if (-not $script:TroubleQuiet) { Start-Process $file } }
    else { Show-Toast 'Rapport de la surveillance introuvable' 'err' }
}

# Courbe SVG : une valeur par point (null = trou), coupures en rouge.
function New-NetSvg($Values, $Lost, [double]$Top, [string]$Color, [string]$Unit) {
    $w = 860; $h = 90
    $n = @($Values).Count
    if (-not $n) { return "<p class='empty'>Pas encore de mesure.</p>" }
    # Nombres du SVG au format international (point décimal, sans séparateur de milliers) quelle que soit la langue du poste.
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $f = { param([double]$x) $x.ToString('0.0', $inv) }
    $max = [math]::Max(1, $Top)
    $sx = $w / [math]::Max(1, $n - 1)
    $pts = for ($i = 0; $i -lt $n; $i++) { $v = $Values[$i]; if ($null -ne $v -and $v -ge 0) { "$(& $f ($i * $sx)),$(& $f ($h - [math]::Min($h, $v / $max * $h)))" } }
    $red = for ($i = 0; $i -lt $n; $i++) { if ($Lost -and $Lost[$i] -gt 0) { "<rect x='$(& $f ($i * $sx))' y='0' width='$(& $f ([math]::Max(1.5, $sx)))' height='$h' fill='#e5302a' opacity='$(& $f ([math]::Min(0.9, 0.25 + $Lost[$i])))'/>" } }
    "<svg viewBox='0 0 $w $($h + 14)' class='chart'><rect width='$w' height='$h' fill='#f6f6f8'/>" +
    "<line x1='0' y1='$($h / 2)' x2='$w' y2='$($h / 2)' stroke='#e2e2e6'/><text x='4' y='12' class='ax'>$([math]::Round($max)) $Unit</text><text x='4' y='$($h / 2 + 12)' class='ax'>$([math]::Round($max / 2)) $Unit</text>" +
    ($red -join '') + "<polyline fill='none' stroke='$Color' stroke-width='1.6' points='$($pts -join ' ')'/></svg>"
}

# Rapport HTML : conclusion, ralentissements et leur cause, cibles (statistiques, courbe), coupures, débits, Wi-Fi,
# appareils du réseau local, suite à donner. Écrit dans les journaux (Reseau_*.html), à côté des mesures brutes.
function Export-NetMonReport($Sh, $A) {
    try {
        $h = { param($s) ConvertTo-HtmlText "$s" }
        $end = if ($Sh.End) { $Sh.End } else { Get-Date }
        $final = [bool]$Sh.Done
        # Points regroupés pour tenir dans la largeur de la courbe (430 au plus).
        $group = { param($Buckets) $b = @($Buckets); $k = [math]::Max(1, [math]::Ceiling($b.Count / 430)); $vals = @(); $lost = @(); $times = @()
            for ($i = 0; $i -lt $b.Count; $i += $k) {
                $chunk = @($b[$i..([math]::Min($i + $k - 1, $b.Count - 1))]); $ok = @($chunk | Where-Object { $_.Med -ge 0 } | ForEach-Object { $_.Med } | Sort-Object)
                # Tables de valeurs : lues par ForEach-Object (Measure-Object ne lit pas leurs clés).
                $vals += $(if ($ok.Count) { $ok[[math]::Floor(($ok.Count - 1) / 2)] } else { $null }); $lost += (($chunk | ForEach-Object { $_.Loss } | Measure-Object -Average).Average); $times += $chunk[0].T }
            @{ V = $vals; L = $lost; T = $times } }
        $p = New-Object System.Collections.Generic.List[string]
        $tone = @{ ok = 'ok'; warn = 'warn'; err = 'err' }[$A.State]
        $p.Add("<div class='verdict $tone'>$(& $h $A.Verdict)</div>")
        $p.Add("<div class='info'><div><span>Début</span>$('{0:dd/MM/yyyy HH:mm:ss}' -f $Sh.Begin)</div><div><span>$(if ($final) { 'Fin' } else { 'Rapport intermédiaire' })</span>$('{0:dd/MM/yyyy HH:mm:ss}' -f $end)</div>" +
               "<div><span>Durée</span>$(Format-Duration ($end - $Sh.Begin).TotalSeconds)</div><div><span>Poste</span>$(& $h "$env:COMPUTERNAME · $($Sh.Main.Ip)/$($Sh.Main.Prefix)")</div>" +
               "<div><span>Passerelle · DNS</span>$(& $h "$($Sh.Main.Gateway) · $($Sh.Main.Dns -join ', ')")</div><div><span>Connexion</span>$(& $h $(if ($Sh.Wireless) { "Wi-Fi · $($Sh.Nic)" } else { "Câble · $($Sh.Nic)" }))</div>" +
               "<div><span>Box</span>$(& $h $Sh.Box.State)</div><div><span>Capacité de la ligne</span>$(if ($A.Capacity) { '{0:N0} Mb/s' -f $A.Capacity } else { 'inconnue' })$(if ($Sh.Speed) { ' (test de débit)' })</div></div>")

        $p.Add('<h2>Ralentissements et cause probable</h2>')
        if ($A.Episodes.Count) {
            $rows = foreach ($e in $A.Episodes) {
                $present = @($Sh.Devices.Values | Where-Object { $_.Kind -ne 'Ce poste' -and $_.First -le $e.End -and $_.Last -ge $e.Start.AddMinutes(-5) } | ForEach-Object { if ($_.Name) { "$($_.Name) ($($_.Ip))" } else { $_.Ip } })
                "<tr><td class='d'>$('{0:dd/MM HH:mm:ss}' -f $e.Start)<small>$(Format-Duration ($e.End - $e.Start).TotalSeconds)</small></td><td class='lbl'>$(& $h $e.Cause)</td>" +
                "<td>latence max $($e.Max) ms$(if ($e.LineN) { ' · ligne {0:N1} Mb/s' -f ($e.Line / $e.LineN) })$(if ($e.OwnN) { ' · ce poste {0:N1} Mb/s' -f ($e.Own / $e.OwnN) })$(if ($present.Count) { "<small>appareils présents : $(& $h (($present | Select-Object -First 12) -join ', '))$(if ($present.Count -gt 12) { ' …' })</small>" })</td></tr>"
            }
            $p.Add("<table>$($rows -join '')</table>")
        }
        else { $p.Add("<p class='empty'>Aucun ralentissement net vers Internet pendant la surveillance.</p>") }

        $p.Add('<h2>Cibles</h2>')
        $rows = foreach ($s in $A.Stats) {
            $t = $s.T
            $vals = if (-not $s.Total) { 'aucune mesure' } elseif ($t.Dns) { "$($t.Ok)/$($s.Total) réponses · $($t.Lost) échec(s)" } elseif (-not $t.Ok) { 'aucune réponse' } else { "moy. $($s.Avg) ms · médiane $($s.Med) ms · 95 % sous $($s.P95) ms · max $($s.Max) ms · variation $($s.Jitter) ms" }
            "<tr><td class='lbl'>$(& $h $t.Label)<small>$(& $h $(if ($t.Dns) { 'résolution DNS' } elseif ($t.Port) { "$($t.Host) · connexion port $($t.Port)" } else { "$($t.Host) · ping" }))</small></td><td>$vals<small>pertes $('{0:P2}' -f $s.Loss) · $($s.Outages.Count) coupure(s) · $($s.Total) mesure(s)</small></td></tr>"
        }
        $p.Add("<table>$($rows -join '')</table>")
        foreach ($s in $A.Stats) {
            $g = & $group $s.T.Buckets
            $top = [math]::Max(100, (@($g.V | Where-Object { $null -ne $_ }) + 0 | Measure-Object -Maximum).Maximum)
            $p.Add("<div class='chartbox'><b>$(& $h $s.T.Label)</b> <small>médiane par point · rouge : pertes</small>$(New-NetSvg $g.V $g.L $top '#1f6feb' 'ms')$(if ($g.T.Count) { "<div class='axis'><span>$('{0:dd/MM HH:mm}' -f $g.T[0])</span><span>$('{0:dd/MM HH:mm}' -f $g.T[-1])</span></div>" })</div>")
        }

        $p.Add('<h2>Coupures</h2>')
        $cuts = @(@(foreach ($s in $A.Stats) { foreach ($o in $s.Outages) { [pscustomobject]@{ From = $o.From; Sec = $o.Sec; Label = $s.T.Label } } }) | Sort-Object From)
        if ($cuts.Count) { $p.Add("<table>$((($cuts | Select-Object -First 300) | ForEach-Object { "<tr><td class='d'>$('{0:dd/MM HH:mm:ss}' -f $_.From)</td><td class='lbl'>$(& $h $_.Label)</td><td>$(Format-Duration $_.Sec)</td></tr>" }) -join '')</table>") }
        else { $p.Add("<p class='empty'>Aucune coupure (2 mesures perdues de suite au moins).</p>") }

        $p.Add('<h2>Débits</h2>')
        $tr = @($Sh.Traffic)
        if ($tr.Count) {
            $k = [math]::Max(1, [math]::Ceiling($tr.Count / 430))
            $own = @(); $line = @()
            for ($i = 0; $i -lt $tr.Count; $i += $k) { $c = @($tr[$i..([math]::Min($i + $k - 1, $tr.Count - 1))]); $own += (($c | Where-Object { $null -ne $_.OwnDown } | ForEach-Object { $_.OwnDown + $_.OwnUp } | Measure-Object -Average).Average); $line += $(if (@($c | Where-Object { $null -ne $_.LineDown }).Count) { (($c | Where-Object { $null -ne $_.LineDown } | ForEach-Object { $_.LineDown + $_.LineUp } | Measure-Object -Average).Average) } else { $null }) }
            $top = [math]::Max(1, (@($own + $line | Where-Object { $null -ne $_ }) + 1 | Measure-Object -Maximum).Maximum)
            if (@($line | Where-Object { $null -ne $_ }).Count) { $p.Add("<div class='chartbox'><b>Ligne entière (box)</b> <small>Mb/s, reçus + envoyés</small>$(New-NetSvg $line $null $top '#d1242f' 'Mb/s')</div>") }
            $p.Add("<div class='chartbox'><b>Ce poste</b> <small>Mb/s, reçus + envoyés</small>$(New-NetSvg $own $null $top '#1a7f37' 'Mb/s')</div>")
            if (-not @($line | Where-Object { $null -ne $_ }).Count) { $p.Add("<p class='note'>La box n'a pas donné le débit total de la ligne : seul le débit de ce poste est connu. Un ralentissement alors que ce poste consomme peu désigne un autre appareil ou l'opérateur.</p>") }
        }
        else { $p.Add("<p class='empty'>Pas encore de mesure de débit (toutes les 10 s).</p>") }

        if ($Sh.Wireless) {
            $p.Add('<h2>Wi-Fi</h2>')
            $wf = @($Sh.Wifi | Where-Object { $null -ne $_.Signal })
            if ($wf.Count) {
                $k = [math]::Max(1, [math]::Ceiling($wf.Count / 430)); $sig = @(for ($i = 0; $i -lt $wf.Count; $i += $k) { $wf[$i].Signal })
                $bss = @($wf | ForEach-Object Bssid | Where-Object { $_ } | Select-Object -Unique)
                $p.Add("<div class='chartbox'><b>Signal</b> <small>% · minimum $(($wf | ForEach-Object { $_.Signal } | Measure-Object -Minimum).Minimum) % · $($bss.Count) borne(s) : $(& $h ($bss -join ', '))</small>$(New-NetSvg $sig $null 100 '#8250df' '%')</div>")
            }
            else { $p.Add("<p class='empty'>Pas de mesure Wi-Fi.</p>") }
        }

        $p.Add('<h2>Appareils du réseau local</h2>')
        $devs = @($Sh.Devices.Values | Sort-Object { [version]($_.Ip) })
        if ($devs.Count) {
            $p.Add("<table>$((@($devs | ForEach-Object { "<tr><td class='d'>$(& $h $_.Ip)</td><td class='lbl'>$(& $h $(if ($_.Name) { $_.Name } else { '—' }))<small>$(& $h $_.Mac)</small></td><td>$(& $h $_.Kind)<small>vu de $('{0:HH:mm}' -f $_.First) à $('{0:HH:mm}' -f $_.Last)$(if (@($_.Ports).Count) { ' · ports ' + (@($_.Ports) -join ', ') })</small></td></tr>" })) -join '')</table>")
        }
        else { $p.Add("<p class='empty'>$(& $h "Inventaire : $($Sh.LanState)")</p>") }
        $p.Add("<h2>Pour aller plus loin</h2><p class='note'>Depuis un poste branché sur un switch, le trafic des autres appareils ne passe pas par lui : l'outil voit qu'un autre appareil sature la ligne, pas lequel. Pour le nommer : interface de la box (rubrique appareils connectés ou statistiques, débit par appareil), ou switch administrable (trafic par port). Comparer avec les heures des ralentissements ci-dessus et la liste des appareils présents.</p>")
        $p.Add("<p class='note'>Mesures brutes (une ligne par seconde, ouvrable dans Excel) : $(& $h $Sh.Csv)</p>")

        $pc = & $h $env:COMPUTERNAME
        $html = @"
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Surveillance du réseau · $pc</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;color:#1d1d22;background:#ececef;margin:0}
.page{max-width:920px;margin:24px auto;background:#fff;padding:36px 44px;box-shadow:0 2px 14px rgba(0,0,0,.1)}
header{border-bottom:3px solid #0067C0;padding-bottom:12px}.brand{font-family:Consolas,monospace;font-weight:bold;font-size:15px}.brand i{color:#0067C0;font-style:normal;font-size:11px;margin-left:6px}
h1{font-size:26px;margin:8px 0 0}h2{font-size:12px;letter-spacing:.1em;text-transform:uppercase;color:#0067C0;margin:26px 0 8px;font-family:Consolas,monospace}
.verdict{margin:18px 0 10px;padding:12px 16px;border-radius:6px;font-weight:600;font-size:14px}.verdict.ok{background:#e3f5e8;color:#1f7a37}.verdict.warn{background:#fdf1d6;color:#7a5600}.verdict.err{background:#fde3e1;color:#a3140b}
.info{display:grid;grid-template-columns:1fr 1fr;gap:8px 28px;font-size:12.5px}.info span{display:block;font-size:10px;letter-spacing:.08em;color:#888;text-transform:uppercase}
table{width:100%;border-collapse:collapse;font-size:12.5px}td{padding:6px 8px;border-bottom:1px solid #eee;vertical-align:top}
td.lbl{font-weight:600;width:260px}td small{display:block;font-weight:normal;color:#888;font-size:10.5px;margin-top:2px}td.d{width:120px;color:#555;white-space:nowrap}
.chartbox{margin:12px 0 4px;font-size:12.5px}.chartbox small{color:#888}.chart{width:100%;height:auto;display:block;margin-top:4px}.ax{font:10px Consolas,monospace;fill:#999}
.axis{display:flex;justify-content:space-between;font:10.5px Consolas,monospace;color:#999}
.empty,.note{color:#666;font-size:12.5px}.empty{font-style:italic}
footer{margin-top:24px;font-size:10.5px;color:#999;text-align:center}
.tools{max-width:920px;margin:18px auto 0;text-align:right}button{background:#0067C0;color:#fff;border:0;padding:9px 18px;font-weight:bold;border-radius:4px;cursor:pointer}
@media print{body{background:#fff}.page{box-shadow:none;margin:0;padding:0;max-width:none}.tools{display:none}tr,.chartbox{page-break-inside:avoid}h2{page-break-after:avoid}}
</style></head>
<body><div class="tools"><button onclick="window.print()">IMPRIMER / PDF</button></div>
<div class="page"><header><div class="brand">XPhare<i>&#9632;</i></div><h1>Surveillance du réseau</h1></header>
$($p -join "`n")
<footer>Rapport $(if ($final) { 'final' } else { 'intermédiaire' }) du $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date)) · XPhare (version $ToolVersion)</footer></div></body></html>
"@
        [IO.File]::WriteAllText($Sh.Html, (ConvertTo-BrandHtml $html), (New-Object Text.UTF8Encoding $true))
        $script:NetReport = $Sh.Html
        $Sh.Html
    }
    catch { Write-Log "Rapport de la surveillance non écrit : $($_.Exception.Message) · ligne $($_.InvocationInfo.ScriptLineNumber)" 'ERROR'; $null }
}
#endregion

