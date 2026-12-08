#region Mémoire des visites : ce qui a été fait sur ce poste et chez ce client, et ce qui revient souvent
# Une ligne par intervention, écrite à la fois sur la clé (XPhare_Visites.csv : elle suit le technicien de poste en
# poste) et sur le poste (ProgramData\XPhare\Visites.csv : elle reste pour le technicien suivant). À l'ouverture du
# diagnostic : dernier passage sur ce poste, ce qui restait à faire, l'évolution de l'espace libre depuis, et les
# problèmes qui reviennent sur ce poste ou chez ce client (même domaine).
$VisitFiles = @((Join-Path $RootPath 'XPhare_Visites.csv'), (Join-Path $env:ProgramData 'XPhare\Visites.csv'))
$VisitListMax = 8
$VisitItemMax = 80
$VisitRecentHours = 12       # une visite plus récente est celle en cours (pas « le dernier passage »)
$RecurringDays = 90          # fenêtre pour les problèmes qui reviennent
$RecurringPosteMin = 2       # fois sur le même poste
$RecurringClientMin = 3      # fois chez le même client (postes différents compris)

# Client du poste : domaine (nom court, le premier connu), vide pour un poste isolé.
function Get-ClientName {
    $d = @((Get-CatalogContext).Domains | Where-Object { $_ -and $_ -notmatch '^(WORKGROUP|GROUPE DE TRAVAIL)$' })
    if ($d.Count) { "$($d[0])".ToUpperInvariant() } else { '' }
}

# Liste courte et lisible dans un CSV : éléments uniques, tronqués, sans séparateur parasite.
function Join-VisitList($Items) {
    @($Items | ForEach-Object { ("$_" -replace '[|;\r\n]', ' ').Trim() } | Where-Object { $_ } | ForEach-Object { if ($_.Length -gt $VisitItemMax) { $_.Substring(0, $VisitItemMax) + '…' } else { $_ } } |
        Select-Object -Unique -First $VisitListMax) -join ' | '
}
function Split-VisitList([string]$Text) { @("$Text" -split '\s*\|\s*' | Where-Object { $_ }) }

function Read-Visits {
    $seen = @{}
    foreach ($f in $VisitFiles | Where-Object { Test-Path -LiteralPath $_ }) {
        foreach ($r in @(Import-Csv -LiteralPath $f -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            $d = [datetime]::MinValue
            if (-not $r.Session -or $seen.ContainsKey($r.Session) -or -not [datetime]::TryParse("$($r.Date)", [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind', [ref]$d)) { continue }
            $seen[$r.Session] = [pscustomobject]@{ Session = $r.Session; Date = $d; Poste = $r.Poste; Client = $r.Client; Ticket = $r.Ticket
                                                   Score = $r.Score; FreeGB = $r.EspaceGo; Actions = @(Split-VisitList $r.Actions); Remaining = @(Split-VisitList $r.Restant) }
        }
    }
    @($seen.Values | Sort-Object Date)
}

# Visite enregistrée (ou remplacée si la même intervention est déjà notée) dans chaque fichier accessible.
function Save-Visit($Visit) {
    $row = [pscustomobject]@{ Session = $Visit.Session; Date = $Visit.Date.ToString('s'); Poste = $Visit.Poste; Client = $Visit.Client; Ticket = $Visit.Ticket
                              Score = $Visit.Score; EspaceGo = $Visit.FreeGB; Actions = Join-VisitList $Visit.Actions; Restant = Join-VisitList $Visit.Remaining }
    $done = 0
    foreach ($f in $VisitFiles) {
        $dir = Split-Path $f
        if (-not (Test-Path -LiteralPath $dir)) { try { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null } catch { continue } }
        if (-not (Test-DirWritable $dir)) { continue }
        try {
            $rows = @(if (Test-Path -LiteralPath $f) { Import-Csv -LiteralPath $f -Delimiter ';' -Encoding UTF8 -ErrorAction Stop | Where-Object Session -ne $Visit.Session })
            @($rows) + $row | Export-Csv -LiteralPath $f -Delimiter ';' -Encoding UTF8 -NoTypeInformation -ErrorAction Stop
            $done++
        }
        catch { Write-Log "Visite non notée dans $f : $($_.Exception.Message)" 'WARN' }
    }
    $done
}

# Problèmes et actions qui reviennent : Text, Count, Scope (poste ou client), EveryDays (écart moyen entre deux fois).
function Get-RecurringIssues($Visits, [string]$Pc, [string]$Client, [datetime]$Now) {
    $since = $Now.AddDays(-$RecurringDays)
    $recent = @($Visits | Where-Object { $_.Date -ge $since })
    $scopes = @(@{ Name = 'poste'; Min = $RecurringPosteMin; Rows = @($recent | Where-Object Poste -eq $Pc) })
    if ($Client) { $scopes += @{ Name = 'client'; Min = $RecurringClientMin; Rows = @($recent | Where-Object Client -eq $Client) } }
    $found = @{}
    foreach ($s in $scopes) {
        $byItem = @{}
        foreach ($v in $s.Rows) { foreach ($i in @($v.Actions) + @($v.Remaining) | Select-Object -Unique) { if (-not $byItem.ContainsKey($i)) { $byItem[$i] = New-Object System.Collections.ArrayList }; [void]$byItem[$i].Add($v.Date) } }
        foreach ($k in $byItem.Keys) {
            $dates = @($byItem[$k] | Sort-Object)
            if ($dates.Count -lt $s.Min -or $found.ContainsKey($k)) { continue }
            $every = [int][math]::Round(($dates[-1] - $dates[0]).TotalDays / ($dates.Count - 1))
            $found[$k] = [pscustomobject]@{ Text = $k; Count = $dates.Count; Scope = $s.Name; EveryDays = $every }
        }
    }
    @($found.Values | Sort-Object @{ Expression = 'Count'; Descending = $true }, Text)
}

# Ce que l'outil sait de ce poste et de ce client : dernière visite (hors séance en cours), nombre de visites, récurrences.
function Get-PosteMemory($Visits, [string]$Pc, [string]$Client, [datetime]$Now, $FreeGB) {
    $past = @($Visits | Where-Object { $_.Date -lt $Now.AddHours(-$VisitRecentHours) })
    $mine = @($past | Where-Object Poste -eq $Pc | Sort-Object Date)
    $last = if ($mine.Count) { $mine[-1] } else { $null }
    $clientVisits = if ($Client) { @($past | Where-Object Client -eq $Client) } else { @() }
    $freeDelta = $null
    if ($last -and "$($last.FreeGB)" -match '^\d+([.,]\d+)?$' -and $null -ne $FreeGB) { $freeDelta = [math]::Round([double]$FreeGB - [double]("$($last.FreeGB)" -replace ',', '.'), 1) }
    [pscustomobject]@{
        Last = $last; DaysAgo = if ($last) { [int][math]::Floor(($Now - $last.Date).TotalDays) } else { $null }; FreeDelta = $freeDelta
        PosteVisits = $mine.Count
        Client = $Client; ClientVisits = $clientVisits.Count; ClientPostes = @($clientVisits | ForEach-Object Poste | Select-Object -Unique).Count
        Recurring = @(Get-RecurringIssues $Visits $Pc $Client $Now)
    }
}

# « il y a 4 mois », « il y a 12 jours », « hier ».
function Format-Ago([int]$Days) {
    if ($Days -le 0) { return "aujourd'hui" }
    if ($Days -eq 1) { return 'hier' }
    if ($Days -lt 45) { return "il y a $Days jours" }
    if ($Days -lt 365) { return "il y a $([math]::Round($Days / 30)) mois" }
    ("il y a {0:0.#} an(s)" -f ($Days / 365)) -replace '\.', ','
}

# Lignes à afficher : Label, Detail, State (info / warn).
function Get-PosteMemoryLines($Mem) {
    $lines = New-Object System.Collections.ArrayList
    $add = { param($l, $d, $s) [void]$lines.Add([pscustomobject]@{ Label = $l; Detail = $d; State = $s }) }
    if ($Mem.Last) {
        $v = $Mem.Last
        $what = if (@($v.Actions).Count) { (@($v.Actions) | Select-Object -First 4) -join ', ' } else { 'contrôle seulement' }
        & $add ('Dernier passage {0} ({1:dd/MM/yyyy})' -f (Format-Ago $Mem.DaysAgo), $v.Date) ("$what$(if ($v.Score) { " · santé $($v.Score) / 100" })$(if ($v.Ticket) { " · ticket $($v.Ticket)" })") 'info'
        if (@($v.Remaining).Count) { & $add 'Restait à faire' ((@($v.Remaining) | Select-Object -First 4) -join ', ') 'warn' }
        if ($null -ne $Mem.FreeDelta -and [math]::Abs($Mem.FreeDelta) -ge 1) {
            $txt = if ($Mem.FreeDelta -lt 0) { '{0:0.0} Go de moins : le disque se remplit' -f (-$Mem.FreeDelta) } else { '{0:0.0} Go de plus' -f $Mem.FreeDelta }
            & $add 'Espace libre depuis' $txt $(if ($Mem.FreeDelta -le -5) { 'warn' } else { 'info' })
        }
    }
    elseif ($Mem.PosteVisits -eq 0) { & $add 'Premier passage de l''outil sur ce poste' 'Les prochaines visites retrouveront ce qui est fait aujourd''hui.' 'info' }
    if ($Mem.Client -and $Mem.ClientVisits) { & $add "Chez $($Mem.Client)" "$($Mem.ClientVisits) intervention(s) sur $($Mem.ClientPostes) poste(s)" 'info' }
    foreach ($r in $Mem.Recurring | Select-Object -First 5) {
        $where = if ($r.Scope -eq 'poste') { 'sur ce poste' } else { 'chez ce client' }
        $every = if ($r.EveryDays -gt 0) { ", environ tous les $($r.EveryDays) jours" } else { '' }
        & $add "Revient souvent : $($r.Text)" "$($r.Count) fois $where en $RecurringDays jours$every : chercher la cause" 'warn'
    }
    @($lines)
}

# Visite de la séance en cours, notée au moment du rapport (même séance = même ligne, mise à jour).
function Save-CurrentVisit([datetime]$Since, $FreeGB) {
    $actions = @(Get-JournalEntries | Where-Object { $_.Etat -eq 'OK' -and $_.Date -match '^\d{4}-' -and [datetime]$_.Date -ge $Since } | ForEach-Object Element)
    $left = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in $script:DiagResults[$k].Rows | Where-Object State -ne 'ok') { $r.Label } })
    $score = if ($script:DiagResults.Count) { (Measure-DiagProgress $script:DiagFirst $script:DiagResults).Now } else { '' }
    $n = Save-Visit ([pscustomobject]@{ Session = '{0}_{1:yyyyMMddHHmmss}' -f $env:COMPUTERNAME, $Since; Date = Get-Date; Poste = $env:COMPUTERNAME; Client = Get-ClientName
                                        Ticket = $script:TicketNumber; Score = $score; FreeGB = $FreeGB; Actions = $actions; Remaining = $left })
    if (-not $n) { Write-Log 'Visite non notée : ni la clé ni le poste ne sont accessibles en écriture.' 'WARN' }
}

$script:PosteMemoryCache = $null
function Get-CurrentPosteMemory {
    if ($null -eq $script:PosteMemoryCache) {
        $free = if ($script:SessionBaseline) { $script:SessionBaseline.FreeGB } else { $null }
        $script:PosteMemoryCache = Get-PosteMemory @(Read-Visits) $env:COMPUTERNAME (Get-ClientName) (Get-Date) $free
    }
    $script:PosteMemoryCache
}

function Update-PosteMemoryBox {
    $box = $script:DiagBoxes['::memory']
    if (-not $box) { return }
    $box.Children.Clear()
    $lines = @(try { Get-PosteMemoryLines (Get-CurrentPosteMemory) } catch { Write-Log "Mémoire des visites illisible : $($_.Exception.Message)" 'WARN' })
    if (-not $lines.Count) { return }
    Add-DiagContent $box (New-SectionHeader '··' 'Mémoire du poste et du client' 'E81C')
    foreach ($l in $lines) { Add-DiagContent $box (New-CheckRow ([pscustomobject]@{ Label = $l.Label; State = $(if ($l.State -eq 'warn') { 'warn' } else { 'ok' }); Detail = $l.Detail; Fix = $null })) }
}

# Au lancement : résumé dans le journal (le technicien le voit sans ouvrir le diagnostic).
function Write-PosteMemoryLog {
    foreach ($l in @(Get-PosteMemoryLines (Get-CurrentPosteMemory))) { Write-Log "Mémoire · $($l.Label) : $($l.Detail)" $(if ($l.State -eq 'warn') { 'WARN' } else { 'INFO' }) }
}
#endregion
