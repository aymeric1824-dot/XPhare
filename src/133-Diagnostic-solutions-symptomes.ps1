# Diagnostic (suite de 133) : résultats de la séance, solutions apprises (XPhare_Solutions.csv) et symptômes.
$DiagResults = [ordered]@{}   # thème analysé : Label, Time, Rows (repris dans la fiche d'intervention)
$DiagBefore = @{}             # analyse précédente du thème dans cette session (avant / après une correction)
$DiagVisits = @{}             # dernière visite précédente, lue dans l'historique du poste
$DiagFirst = @{}              # première analyse du thème dans cette session : état « avant l'intervention » (fiche client)

# Solutions qui ont marché : chaque correction lancée depuis le diagnostic est notée avec son effet (point réglé ou
# non à l'analyse suivante), dans le dossier de l'outil : l'expérience suit la clé de poste en poste. La correction
# qui a le plus souvent réglé un point est proposée en premier, même là où le point n'a pas de bouton d'office.
# Format d'une ligne : date;poste;thème;identifiant du point;correction;1 si réglé;version de Windows;modèle;libellé.
# L'ancien format (date;poste;thème;libellé;correction;0|1) reste lu. Les fichiers d'autres techniciens déposés à côté
# (XPhare_Solutions_*.csv) sont fusionnés, lignes en double ignorées. Score : essais récents et postes semblables
# (même version de Windows, même modèle) comptent davantage ; lissage pour ne pas croire un seul essai.
$SolutionsFile = Join-Path $RootPath 'XPhare_Solutions.csv'
$SolutionsPattern = 'XPhare_Solutions*.csv'
$SolutionHalfLifeDays = 180      # un essai vieux de 6 mois compte moitié moins
$SolutionSameOsBonus = 1.5       # même version de Windows (numéro de build)
$SolutionSameModelBonus = 1.25   # même modèle de poste
$script:SolutionStats = $null
$script:PosteContext = $null
$script:DiagTried = @{}          # « thème|libellé » : corrections essayées sans effet dans cette session

function Get-PosteContext {
    if ($null -eq $script:PosteContext) {
        $model = try { "$((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).Model)".Trim() } catch { '' }
        $script:PosteContext = @{ Os = "$([Environment]::OSVersion.Version.Build)"; Model = ($model -replace '[;\r\n]', ',') }
    }
    $script:PosteContext
}

# Identifiant stable d'une ligne : son Id, sinon son libellé (lignes construites hors des analyses).
function Get-DiagRowId($Row) {
    if ($Row.PSObject.Properties['Id'] -and $Row.Id) { return "$($Row.Id)" }
    ConvertTo-DiagSlug $Row.Label
}

function ConvertFrom-SolutionLine([string]$Line) {
    $p = $Line.Split(';')
    if ($p.Count -ge 9 -and $p[5] -match '^[01]$') { $id = $p[3]; $fix = $p[4]; $ok = $p[5]; $os = $p[6]; $model = $p[7] }
    elseif ($p.Count -ge 6 -and $p[5] -match '^[01]$') { $id = ConvertTo-DiagSlug $p[3]; $fix = $p[4]; $ok = $p[5]; $os = ''; $model = '' }
    else { return $null }
    $date = [datetime]::MinValue
    if (-not [datetime]::TryParse($p[0], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date)) { return $null }
    if (-not $id -or -not $fix) { return $null }
    @{ Date = $date; Pc = $p[1]; Theme = $p[2]; Id = $id; Fix = $fix; Ok = $ok -eq '1'; Os = $os; Model = $model; Label = $(if ($p.Count -ge 9) { ($p[8..($p.Count - 1)] -join ';').Trim() } else { "$($p[3])" }) }
}

# Poids d'un essai : demi-vie de $SolutionHalfLifeDays, bonus si le poste ressemble à celui-ci.
function Get-SolutionWeight($Entry, $Context, [datetime]$Now) {
    $age = [Math]::Max(0, ($Now - $Entry.Date).TotalDays)
    $w = [Math]::Pow(0.5, $age / $SolutionHalfLifeDays)
    if ($Context.Os -and $Entry.Os -eq $Context.Os) { $w *= $SolutionSameOsBonus }
    if ($Context.Model -and $Entry.Model -eq $Context.Model) { $w *= $SolutionSameModelBonus }
    $w
}

# Statistiques par « thème|identifiant » puis par correction : Ok, All, Pcs (postes réglés), Score (0 à 1).
function Measure-SolutionStats($Entries, $Context, [datetime]$Now) {
    $m = @{}
    foreach ($e in $Entries) {
        $k = "$($e.Theme)|$($e.Id)"
        if (-not $m.ContainsKey($k)) { $m[$k] = @{} }
        if (-not $m[$k].ContainsKey($e.Fix)) { $m[$k][$e.Fix] = @{ Ok = 0; All = 0; Pcs = @{}; W = 0.0; WOk = 0.0; Score = 0.0 } }
        $s = $m[$k][$e.Fix]
        $w = Get-SolutionWeight $e $Context $Now
        $s.All++; $s.W += $w
        if ($e.Ok) { $s.Ok++; $s.WOk += $w; $s.Pcs[$e.Pc] = 1 }
    }
    foreach ($byFix in $m.Values) { foreach ($s in $byFix.Values) { $s.Score = ($s.WOk + 1) / ($s.W + 2) } }
    $m
}

function Get-SolutionStats {
    if ($null -ne $script:SolutionStats) { return $script:SolutionStats }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $entries = New-Object System.Collections.ArrayList
    $dirs = @($RootPath) + @(if ($SolutionShare -and (Test-Path -LiteralPath $SolutionShare)) { $SolutionShare })
    # Fichiers d'autres techniciens encore sous l'ancien nom de l'outil (module 019) : lus aussi.
    foreach ($f in @($dirs | ForEach-Object { $d = $_; foreach ($p in $SolutionsPattern, "$($LegacyName)_Solutions*.csv") { Get-ChildItem -LiteralPath $d -Filter $p -File -ErrorAction SilentlyContinue } })) {
        foreach ($l in @(try { [IO.File]::ReadAllLines($f.FullName) } catch { Write-Log "Expérience des corrections illisible ($($f.Name)) : $($_.Exception.Message)" 'WARN'; @() })) {
            if (-not $seen.Add($l.Trim())) { continue }
            $e = ConvertFrom-SolutionLine $l
            if ($e) { [void]$entries.Add($e) }
        }
    }
    $script:SolutionStats = Measure-SolutionStats $entries (Get-PosteContext) (Get-Date)
    $script:SolutionStats
}

function Add-SolutionResult([string]$Theme, [string]$Id, [string]$Label, [string]$Fix, [bool]$Solved) {
    if ($SelfTest) { return }
    $clean = { param($s) ("$s" -replace '[;\r\n]', ',') }
    $ctx = Get-PosteContext
    $line = '{0:s};{1};{2};{3};{4};{5};{6};{7};{8}' -f (Get-Date), $env:COMPUTERNAME, (& $clean $Theme), (& $clean $Id), (& $clean $Fix), $(if ($Solved) { 1 } else { 0 }),
            (& $clean $ctx.Os), (& $clean $ctx.Model), (& $clean $Label)
    try { [IO.File]::AppendAllText($SolutionsFile, "$line`r`n", (New-Object Text.UTF8Encoding $false)); $script:SolutionStats = $null }
    catch { Write-Log "  Expérience des corrections non notée ($SolutionsFile) : $($_.Exception.Message)" 'WARN' }
    # Dossier commun (Réglage;Partage) : un fichier par poste, jamais deux techniciens dans le même fichier en même temps.
    $shared = Get-SharedFile ("XPhare_Solutions_{0}.csv" -f ($env:COMPUTERNAME -replace '[^\w\-]', ''))
    if ($shared) {
        try { [IO.File]::AppendAllText($shared, "$line`r`n", (New-Object Text.UTF8Encoding $false)) }
        catch { Write-Log "  Expérience non copiée dans le dossier commun ($SolutionShare) : $($_.Exception.Message)" 'WARN' }
    }
}

# Chemin d'un fichier du dossier commun aux techniciens (Réglage;Partage du catalogue), ou rien s'il n'est pas joignable.
function Get-SharedFile([string]$Name, [string]$SubDir) {
    if (-not $SolutionShare) { return $null }
    $dir = if ($SubDir) { Join-Path $SolutionShare $SubDir } else { $SolutionShare }
    try {
        if (-not (Test-Path -LiteralPath $SolutionShare)) { return $null }
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
        Join-Path $dir $Name
    }
    catch { Write-Log "Dossier commun inaccessible ($dir) : $($_.Exception.Message)" 'WARN'; $null }
}

# Correction à proposer pour un point : celle du contrôle si elle n'a pas déjà échoué, sinon la suivante de sa chaîne
# (Then), sinon la mieux notée par l'expérience. Renvoie @{ Fix ; Reason = original / chain / learned / none }.
function Select-NextFix([string]$Original, [string[]]$Tried, $Fixes, $Learned) {
    $tried = @($Tried | Where-Object { $_ })
    if ($Original -and $Fixes.Contains($Original) -and $tried -notcontains $Original) { return @{ Fix = $Original; Reason = 'original' } }
    $x = if ($Original -and $Fixes.Contains($Original)) { $Fixes[$Original].Then }
    for ($guard = 0; $x -and $guard -lt 10; $guard++) {
        if ($Fixes.Contains($x) -and $tried -notcontains $x) { return @{ Fix = $x; Reason = 'chain' } }
        $x = if ($Fixes.Contains($x)) { $Fixes[$x].Then }
    }
    if ($Learned) {
        $best = @($Learned.GetEnumerator() | Where-Object { $_.Value.Ok -gt 0 -and $Fixes.Contains($_.Key) -and $tried -notcontains $_.Key } |
                  Sort-Object { $_.Value.Score }, { $_.Value.Ok } -Descending | Select-Object -First 1)
        if ($best.Count) { return @{ Fix = $best[0].Key; Reason = 'learned' } }
    }
    @{ Fix = $null; Reason = 'none' }
}

# Lignes à problème : expérience des autres postes, corrections déjà essayées sans effet, et correction à proposer.
function Add-SolutionHints([string]$Theme, $Rows) {
    $stats = Get-SolutionStats
    $repairs = @(Read-AppRepairs)
    $rowFixes = @(Read-RowFixes)
    foreach ($r in $Rows | Where-Object { $_.State -ne 'ok' }) {
        Update-CrashRowAfterRepair $r $repairs
        if ($r.State -ne 'ok') { Update-RowAfterFix $r $Theme $rowFixes }
        if ($r.State -eq 'ok') { continue }
        # Point sans correction : la plus adaptée lui est donnée (136), pour qu'aucun point signalé ne reste sans bouton.
        Set-FallbackFix $r
        $byFix = $stats["$Theme|$(Get-DiagRowId $r)"]
        $tried = @($script:DiagTried["$Theme|$($r.Label)"] | Where-Object { $_ })
        if ($byFix) {
            $best = @($byFix.GetEnumerator() | Where-Object { $_.Value.Ok -gt 0 -and $DiagFixes.Contains($_.Key) } | Sort-Object { $_.Value.Score }, { $_.Value.Ok } -Descending | Select-Object -First 1)
            if ($best.Count) { $b = $best[0]; $r.Detail += ' · déjà réglé par « {0} » {1} fois sur {2} essai(s), sur {3} poste(s)' -f $DiagFixes[$b.Key].Label, $b.Value.Ok, $b.Value.All, $b.Value.Pcs.Count }
        }
        $next = Select-NextFix $r.Fix $tried $DiagFixes $byFix
        if ($tried.Count) { $r.Detail += ' · déjà essayé sans effet : ' + (($tried | ForEach-Object { if ($DiagFixes.Contains($_)) { "« $($DiagFixes[$_].Label) »" } }) -join ', ') }
        if ($next.Reason -eq 'chain') { $r.Detail += " · étape suivante : « $($DiagFixes[$next.Fix].Label) »" }
        elseif ($next.Reason -eq 'none' -and $tried.Count) { $r.Detail += ' · plus de correction automatique : voir la piste suivante' }
        # Plus d'étape dans la chaîne : la correction déjà essayée reste (relançable) plutôt qu'un point sans bouton.
        if ($next.Fix) { $r.Fix = $next.Fix }
    }
}

# Symptômes signalés par le client : thèmes à analyser, dans l'ordre, puis causes probables regroupées en tête.
$DiagSymptoms = @(
    @{ Label = 'Le PC est lent'; Glyph = 'EC4A'; Keys = 'Performance', 'Timeline', 'Disk', 'Updates', 'Hardware'; Hint = 'Si la lenteur va et vient, lancer l''Enregistreur de lenteur (thème Performance) pendant que le client travaille.' }
    @{ Label = 'Le PC plante ou redémarre seul'; Glyph = 'E7BA'; Keys = 'Stability', 'Events', 'Timeline', 'Hardware', 'Updates'; Hint = 'Si rien ne ressort, lancer le test de la mémoire au redémarrage (thème Stabilité).' }
    @{ Label = 'Pas d''Internet ou réseau lent'; Glyph = 'E968'; Keys = 'Network', 'NetDeep'; Hint = 'Si le problème va et vient, lancer la Surveillance du réseau pendant qu''il se produit.' }
    @{ Label = 'Le Bureau à distance se déconnecte'; Glyph = 'E7F4'; Keys = 'Rdp', 'Network', 'NetDeep'; Hint = 'Si la cause reste floue, lancer la Surveillance du réseau en indiquant le serveur pendant que le client travaille.' }
    @{ Label = 'Le Wi-Fi décroche'; Glyph = 'E701'; Keys = 'Network', 'NetDeep'; Hint = 'Lancer la Surveillance du réseau et ouvrir le Rapport Wi-Fi de Windows (thème Réseau approfondi).' }
    @{ Label = 'Teams ou visio de mauvaise qualité'; Glyph = 'E714'; Keys = 'Office', 'NetDeep', 'Performance'; Hint = 'Lancer aussi « Réseau du client » pour tester les ports de Teams.' }
    @{ Label = 'N''imprime plus'; Glyph = 'E749'; Keys = 'Print'; Hint = 'Si tout est vert, imprimer une page de test depuis l''imprimante elle-même pour isoler le PC.' }
    @{ Label = 'Session longue à s''ouvrir'; Glyph = 'E77B'; Keys = 'Logon', 'Performance', 'Network'; Hint = 'Vérifier aussi les lecteurs réseau et imprimantes posés par stratégie.' }
    @{ Label = 'Mot de passe ou compte verrouillé'; Glyph = 'E72E'; Keys = 'Logon'; Hint = 'Supprimer les identifiants enregistrés qui gardent l''ancien mot de passe, aussi sur le téléphone (messagerie, Wi-Fi).' }
    @{ Label = 'Outlook ou Office pose problème'; Glyph = 'E715'; Keys = 'Office', 'Events', 'Disk'; Hint = 'Essayer la réparation rapide d''Office, puis un nouveau profil Outlook (Courrier).' }
    @{ Label = 'Disque plein'; Glyph = 'E8B7'; Keys = 'Disk'; Hint = 'Pour Windows.old et les fichiers système : Nettoyage de disque Windows.' }
    @{ Label = 'Mises à jour bloquées'; Glyph = 'E72C'; Keys = 'Updates', 'Disk', 'Network', 'System'; Hint = 'Après une réinitialisation, relancer la tuile « Installer les mises à jour Windows ».' }
    @{ Label = 'Un logiciel plante ou affiche une erreur'; Glyph = 'E783'; Keys = 'Events', 'Stability', 'System', 'Office'; Hint = 'Noter le message ou le code exact et le saisir dans la recherche ; sinon réparer ou réinstaller le logiciel.' }
    @{ Label = 'Sauvegarde, recherche ou Bluetooth'; Glyph = 'E770'; Keys = 'System'; Hint = 'Sans sauvegarde des documents : en parler au client avant toute réparation lourde.' }
    @{ Label = 'Virus ou comportement étrange'; Glyph = 'EA18'; Keys = 'Security', 'Events', 'System'; Hint = 'En cas de doute, analyse complète hors ligne de Microsoft Defender (Sécurité Windows).' }
)

