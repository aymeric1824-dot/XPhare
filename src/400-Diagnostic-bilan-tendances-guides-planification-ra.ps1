#region Diagnostic : bilan, tendances, guides, planification, rapports, parc, audit, intégrité
$script:DiagSessionStart = Get-Date
$script:SelfTestErrors = 0

# Mode audit (-Audit ou Réglage;Audit;Oui) : lecture seule. Analyses, recherche et rapports restent possibles.
function Test-AuditBlocked([string]$What) {
    if (-not $AuditMode) { return $false }
    Write-Log "Mode audit (lecture seule) : $What non lancé."
    Show-Toast "Mode audit : $What désactivé (lecture seule)" 'warn'
    $true
}

# --- Bilan avant / après : chaque point à sa première analyse de la session comparé à maintenant.
function Measure-DiagProgress($First, $Results) {
    $firstStates = @(foreach ($k in @($First.Keys)) { foreach ($l in @($First[$k].States.Keys)) { [pscustomobject]@{ Label = $l; State = $First[$k].States[$l] } } })
    # Points corrigés pendant la séance que seules d'anciennes erreurs encore dans la période font signaler : hors score.
    $observed = New-Object System.Collections.ArrayList
    $nowRows = @(foreach ($k in @($Results.Keys)) { foreach ($r in $Results[$k].Rows) { if (Test-RowFixedThisSession $r $k) { [void]$observed.Add("$($Results[$k].Label) · $($r.Label)") } else { $r } } })
    $fixed = New-Object System.Collections.ArrayList
    $worse = New-Object System.Collections.ArrayList
    foreach ($k in @($Results.Keys)) {
        if (@($First.Keys) -notcontains $k) { continue }
        $before = $First[$k].States
        foreach ($r in $Results[$k].Rows) {
            if (-not $before.ContainsKey($r.Label)) { continue }
            $b = $before[$r.Label]
            $name = "$($Results[$k].Label) · $($r.Label)"
            if ($b -ne 'ok' -and $r.State -eq 'ok') { [void]$fixed.Add($name) }
            elseif ($r.State -ne 'ok' -and ($b -eq 'ok' -or ($b -eq 'warn' -and $r.State -eq 'err'))) { [void]$worse.Add($name) }
        }
    }
    @{ First = Get-HealthScore $firstStates; Now = Get-HealthScore $nowRows; Fixed = @($fixed); Worse = @($worse)
       LostFirst = Get-HealthPenalty $firstStates; LostNow = Get-HealthPenalty $nowRows
       Remaining = @($nowRows | Where-Object State -ne 'ok').Count; Observed = @($observed) }
}

function Update-DiagScore {
    $box = $script:DiagBoxes['::score']
    if (-not $box) { return }
    $box.Children.Clear()
    if (-not $script:DiagResults.Count) { return }
    $p = Measure-DiagProgress $script:DiagFirst $script:DiagResults
    $color = if ($p.Now -ge 85) { '#3FB950' } elseif ($p.Now -ge 60) { '#E3A008' } else { '#FF6A60' }
    $delta = $p.Now - $p.First
    $trend = if ($delta -gt 0) { "+$delta depuis le début de l'intervention ($($p.First) / 100)" } elseif ($delta -lt 0) { "$delta depuis le début de l'intervention ($($p.First) / 100)" } elseif ($p.LostNow -lt $p.LostFirst) { 'En hausse depuis le début de l''intervention' } else { 'Inchangé depuis le début de l''intervention' }
    if ($p.LostNow -ne $p.LostFirst) { $trend += " · pénalités $($p.LostFirst) → $($p.LostNow)" }
    $el = New-Xaml @"
<Border XMLNS Margin="0,4,12,12" Padding="18,12" CornerRadius="10" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <StackPanel VerticalAlignment="Center" Margin="0,0,22,0">
      <TextBlock Text="$($p.Now)" FontSize="34" FontWeight="Bold" Foreground="$color" HorizontalAlignment="Center"/>
      <TextBlock Text="/ 100" FontFamily="Consolas" FontSize="10" Foreground="#7A7A84" HorizontalAlignment="Center" Margin="0,-4,0,0"/>
    </StackPanel>
    <StackPanel Grid.Column="1" VerticalAlignment="Center">
      <TextBlock Text="PROBLÈMES TROUVÉS PAR LE DIAGNOSTIC · AVANT / APRÈS" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0"/>
      <TextBlock Name="O" FontFamily="Consolas" FontSize="10.5" Foreground="#7A7A84" Margin="0,3,0,0" TextWrapping="Wrap"/>
      <TextBlock Name="T" FontSize="13" Foreground="#F4F4F6" Margin="0,6,0,0" TextWrapping="Wrap"/>
      <TextBlock Name="D" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94" Margin="0,4,0,0" TextWrapping="Wrap"/>
    </StackPanel>
  </Grid>
</Border>
"@
    $el.FindName('T').Text = "$trend · $($p.Fixed.Count) point(s) réglé(s), $($p.Remaining) à voir$(if ($p.Worse.Count) { ", $($p.Worse.Count) dégradé(s)" })$(if ($p.Observed.Count) { ", $($p.Observed.Count) corrigé(s) en observation" })"
    $lines = @(@($p.Fixed | Select-Object -First 4 | ForEach-Object { "réglé : $_" }) + @($p.Observed | Select-Object -First 3 | ForEach-Object { "corrigé, hors score (anciennes erreurs encore dans la période) : $_" }) + @($p.Worse | Select-Object -First 3 | ForEach-Object { "dégradé : $_" }))
    $d = $el.FindName('D'); $d.Text = $lines -join "`n"; if (-not $lines.Count) { $d.Visibility = 'Collapsed' }
    # L'autre note (contrôle du poste) mesure les réglages attendus, pas les pannes : dite à part pour ne pas les confondre.
    $o = $el.FindName('O')
    $o.Text = if ($null -ne $script:LastScore) { "Note distincte de la conformité du poste ($CheckLabel : $($script:LastScore) / 100), qui mesure les réglages attendus, pas les pannes." } else { "Mesure les pannes trouvées par les analyses ; la conformité des réglages est notée à part dans $CheckLabel." }
    # Détail du score au survol : points perdus, thème par thème.
    $el.ToolTip = Get-HealthScoreDetail @(foreach ($k in @($script:DiagResults.Keys)) { foreach ($r in $script:DiagResults[$k].Rows) { [pscustomobject]@{ Label = "$($script:DiagResults[$k].Label) · $($r.Label)"; State = $r.State; Raw = $r.Label } } }) 16
    Add-DiagContent $box $el
}

# --- Tendances : historique du poste (Diagnostics.csv) relu une fois par session.
$DiskMeasureFile = Join-Path $env:ProgramData 'XPhare\Mesures.csv'
$script:DiagHistoryCache = $null
function Get-DiagHistoryRows {
    if ($null -eq $script:DiagHistoryCache) {
        $script:DiagHistoryCache = @(if ((Test-Path -LiteralPath $DiagHistoryFile) -and (Test-TrustedFile $DiagHistoryFile)) {
            Import-Csv -LiteralPath $DiagHistoryFile -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_.Date -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$' } })
    }
    $script:DiagHistoryCache
}

# Un point au fil des visites précédentes (plus de 12 h avant $Now, une visite par jour, la dernière analyse du jour) :
# Visits (visites où il a été analysé), Bad (en défaut), Streak (visites en défaut d'affilée jusqu'à la dernière), Since.
function Measure-LabelTrend($Rows, [string]$Theme, [string]$Label, [datetime]$Now, [int]$Last = 5) {
    $limit = $Now.AddHours(-12)
    $days = @($Rows | Where-Object { $_.Theme -eq $Theme -and [datetime]$_.Date -lt $limit } | Group-Object { $_.Date.Substring(0, 10) } | Sort-Object Name | Select-Object -Last $Last)   # controle-ok : lignes déjà filtrées (Get-DiagHistoryRows, journal)
    $states = New-Object System.Collections.ArrayList
    foreach ($d in $days) {
        $lastDate = ($d.Group | Sort-Object Date | Select-Object -Last 1).Date
        $hit = @($d.Group | Where-Object { $_.Date -eq $lastDate -and $_.Label -eq $Label })
        if ($hit.Count) { [void]$states.Add([pscustomobject]@{ Day = [datetime]$d.Name; State = $hit[0].State }) }
    }
    $streak = 0; $since = $null
    for ($i = $states.Count - 1; $i -ge 0 -and $states[$i].State -ne 'ok'; $i--) { $streak++; $since = $states[$i].Day }
    @{ Visits = $states.Count; Bad = @($states | Where-Object State -ne 'ok').Count; Streak = $streak; Since = $since }
}

function Add-TrendHints([string]$Theme, $Rows) {
    $hist = @(Get-DiagHistoryRows)
    if (-not $hist.Count) { return }
    $now = Get-Date
    # Point illisible sans droits administrateur : pas un défaut, donc pas de « en défaut depuis ».
    foreach ($r in $Rows | Where-Object { $_.State -ne 'ok' -and $_.Detail -notmatch 'en administrateur seulement' }) {
        $t = Measure-LabelTrend $hist $Theme $r.Label $now
        if ($t.Streak -ge 2) { $r.Detail += ' · en défaut depuis la visite du {0:dd/MM/yyyy} ({1} visites de suite)' -f $t.Since, $t.Streak }
        elseif ($t.Bad -ge 2) { $r.Detail += " · revient : en défaut à $($t.Bad) des $($t.Visits) dernières visites" }
    }
}

# Place libre du disque système notée au plus deux fois par jour (ProgramData\XPhare\Mesures.csv), pour sa tendance.
function Save-DiskMeasure {
    if ($SelfTest) { return }
    try {
        $d = New-Object IO.DriveInfo $env:SystemDrive
        $inv = [Globalization.CultureInfo]::InvariantCulture
        $new = -not (Test-Path -LiteralPath $DiskMeasureFile)
        if (-not $new) {
            if (-not (Test-TrustedFile $DiskMeasureFile)) { return }
            $last = Get-Content -LiteralPath $DiskMeasureFile -Tail 1 -Encoding UTF8
            if ($last -match '^(\d{4}-\d\d-\d\dT[\d:]+);' -and ((Get-Date) - [datetime]$Matches[1]).TotalHours -lt 12) { return }
        }
        New-Item -ItemType Directory -Path (Split-Path $DiskMeasureFile) -Force -ErrorAction SilentlyContinue | Out-Null
        $line = '{0:s};{1};{2}' -f (Get-Date), ([math]::Round($d.AvailableFreeSpace / 1GB, 1)).ToString($inv), ([math]::Round($d.TotalSize / 1GB, 1)).ToString($inv)
        Add-Content -LiteralPath $DiskMeasureFile -Value $(if ($new) { "Date;LibreGo;TailleGo`r`n$line" } else { $line }) -Encoding UTF8 -ErrorAction Stop
        if ($new) { Grant-SessionAccess $DiskMeasureFile }
    }
    catch { Write-Log "Place libre non notée pour la tendance : $($_.Exception.Message)" 'WARN' }
}

# Tendance de la place libre : pente (moindres carrés) sur 90 jours, au moins 2 mesures à 3 jours d'écart.
# Renvoie $null, ou PerWeek (Go par semaine, négatif = le disque se remplit), Free (dernière mesure), DaysToFull.
function Measure-DiskTrend($Points, [datetime]$Now) {
    $pts = @($Points | Where-Object { $_.Date -ge $Now.AddDays(-90) } | Sort-Object Date)
    if ($pts.Count -lt 2 -or ($pts[-1].Date - $pts[0].Date).TotalDays -lt 3) { return $null }
    $x0 = $pts[0].Date
    $xs = @($pts | ForEach-Object { ($_.Date - $x0).TotalDays }); $ys = @($pts | ForEach-Object { [double]$_.Free })
    $mx = ($xs | Measure-Object -Average).Average; $my = ($ys | Measure-Object -Average).Average
    $num = 0.0; $den = 0.0
    for ($i = 0; $i -lt $xs.Count; $i++) { $num += ($xs[$i] - $mx) * ($ys[$i] - $my); $den += [math]::Pow($xs[$i] - $mx, 2) }
    if ($den -eq 0) { return $null }
    $slope = $num / $den
    @{ PerWeek = [math]::Round($slope * 7, 1); Free = $ys[-1]; DaysToFull = $(if ($slope -lt -0.001) { [int][math]::Min(36500, $ys[-1] / -$slope) } else { $null }) }
}

function Get-DiskTrendRow {
    if (-not (Test-Path -LiteralPath $DiskMeasureFile) -or -not (Test-TrustedFile $DiskMeasureFile)) { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $pts = @(Import-Csv -LiteralPath $DiskMeasureFile -Delimiter ';' -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object {
        $v = 0.0
        if ($_.Date -match '^\d{4}-' -and [double]::TryParse("$($_.LibreGo)", [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { [pscustomobject]@{ Date = [datetime]$_.Date; Free = $v } } })
    # Place libre actuelle ajoutée (pas écrite) : la prévision ne part plus d'une mesure vieille de plusieurs jours.
    $cur = try { (New-Object IO.DriveInfo $env:SystemDrive).AvailableFreeSpace / 1GB } catch { $null }
    if ($pts.Count -and $null -ne $cur) { $pts += [pscustomobject]@{ Date = (Get-Date); Free = [math]::Round($cur, 1) } }
    $t = Measure-DiskTrend $pts (Get-Date)
    $label = "Évolution de la place libre ($env:SystemDrive)"
    if (-not $t) { return New-DiagRow $label 'ok' 'Pas encore assez de mesures (une par visite, 3 jours d''écart au moins)' $null 'tendance-disque' }
    $state = if ($null -ne $t.DaysToFull -and $t.DaysToFull -lt 30) { 'err' } elseif ($t.PerWeek -le -2 -or ($null -ne $t.DaysToFull -and $t.DaysToFull -lt 90)) { 'warn' } else { 'ok' }
    $detail = if ($t.PerWeek -lt 0) { "Perd {0} Go par semaine{1}" -f (-$t.PerWeek), $(if ($null -ne $t.DaysToFull) { " : plein dans {0} jour(s) environ à ce rythme" -f $t.DaysToFull }) } elseif ($t.PerWeek -gt 0) { "Gagne $($t.PerWeek) Go par semaine" } else { 'Stable' }
    New-DiagRow $label $state "$detail ($($pts.Count) mesure(s) sur 90 jours)" $null 'tendance-disque'
}

# --- Points laissés en suspens à la visite précédente (plus de 12 h) : thème non encore relancé dans cette session.
function Select-LastVisitIssues($Rows, [datetime]$Now) {
    $limit = $Now.AddHours(-12)
    foreach ($g in @($Rows | Where-Object { [datetime]$_.Date -lt $limit } | Group-Object Theme)) {   # controle-ok : lignes déjà filtrées (Get-DiagHistoryRows, journal)
        $last = ($g.Group | Sort-Object Date | Select-Object -Last 1).Date
        foreach ($r in $g.Group | Where-Object { $_.Date -eq $last -and $_.State -ne 'ok' }) {
            [pscustomobject]@{ Theme = $g.Name; Label = $r.Label; State = $r.State; Detail = $r.Detail; Date = [datetime]$last }
        }
    }
}

function Get-DiagWatchList {
    @(Select-LastVisitIssues @(Get-DiagHistoryRows) (Get-Date) | Where-Object { $DiagThemes.Contains($_.Theme) -and -not $script:DiagResults.Contains($_.Theme) })
}

function Update-DiagWatch {
    $box = $script:DiagBoxes['::watch']
    if (-not $box) { return }
    $box.Children.Clear()
    $list = @(Get-DiagWatchList)
    if (-not $list.Count) { return }
    $when = ($list | Sort-Object Date | Select-Object -Last 1).Date
    Add-DiagContent $box (New-SectionHeader '··' ('À surveiller · laissé en suspens à la visite du {0:dd/MM/yyyy}' -f $when) 'E7BA')
    foreach ($w in $list | Sort-Object @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } } | Select-Object -First 12) {
        Add-DiagContent $box (New-CheckRow ([pscustomobject]@{ Label = "$($DiagThemes[$w.Theme].Label) · $($w.Label)"; State = $w.State; Detail = "$($w.Detail) · relancer « $($DiagThemes[$w.Theme].Label) » pour voir où il en est"; Fix = $null }))
    }
}

# --- Essai d'une règle du catalogue, sans toucher au fichier.
function Format-CheckSpec($Spec) {
    switch ($Spec.Kind) {
        'Service'   { "le service « $($Spec.Name) » doit tourner" }
        'Registre'  {
            $what = "$($Spec.Path)\$($Spec.Name)"
            switch ($Spec.Op) { 'existe' { "la valeur $what doit exister" } '!' { "la valeur $what ne doit pas exister" } default { "la valeur $what doit être $($Spec.Op) $($Spec.Value)" } }
        }
        'Evenement' { "aucun événement $($Spec.Ids -join ', ') dans le journal $($Spec.Log) depuis $($Spec.Days) jour(s)" }
        'Port'      { "le port $($Spec.Port) de $($Spec.Host) doit répondre" }
        'Fichier'   { if ($Spec.Absent) { "« $($Spec.Path) » ne doit pas exister" } else { "« $($Spec.Path) » doit exister" } }
        'Logiciel'  { if ($Spec.Absent) { "aucun logiciel « $($Spec.Pattern) » ne doit être installé" } else { "un logiciel « $($Spec.Pattern) » doit être installé" } }
    }
}

function Test-CatalogRule {
    if ($script:DiagBusy) { return }
    $prompt = "Règle à essayer, écrite comme dans la colonne Nom du catalogue :`n   Service:Spooler`n   Registre:HKLM\SOFTWARE\Editeur\Valeur=1`n   Événement:System/7031,7034/7`n   Port:srv-fichiers:445`n   Fichier:%ProgramData%\Sage`n   Logiciel:Sophos*"
    $spec = "$(Show-XInput $prompt 'XPhare · Tester une règle du catalogue' "$($script:LastRuleTest)")".Trim()
    if (-not $spec) { return }
    $script:LastRuleTest = $spec
    try { $parsed = ConvertFrom-CheckSpec $spec }
    catch { [void](Show-XMessage "Règle non comprise : $($_.Exception.Message)" 'XPhare · Tester une règle' 'OK' 'Warning'); return }
    $check = @{ Id = 'essai'; Spec = $parsed; Label = 'Essai'; Level = 'err'; Fix = '' }
    $row = @(Invoke-InBackground -Functions $DiagHelpers -Variables @{ Check = $check } -Script { Invoke-CatalogCheck $Check })[0]  # controle-ok : Get-DiagCatalog copiée mais pas appelée
    $line = "Contrôle;$spec;Libellé à choisir;Erreur"
    try { [Windows.Clipboard]::SetText($line) } catch { }
    if (-not $row) { [void](Show-XMessage "Règle comprise : $(Format-CheckSpec $parsed).`n`nEssai impossible sur ce poste (le contrôle n'a rien renvoyé, voir le journal)." 'XPhare · Tester une règle' 'OK' 'Warning'); return }
    Write-Log "Diagnostic · essai de règle « $spec » : $($row.State) · $($row.Detail)"
    [void](Show-XMessage ("Règle comprise : $(Format-CheckSpec $parsed).`n`nSur ce poste : $(if ($row.State -eq 'ok') { 'respectée' } else { 'EN DÉFAUT' })`n$($row.Detail)`n`nLigne copiée dans le presse-papiers, à coller dans le catalogue :`n$line") 'XPhare · Tester une règle' 'OK' $(if ($row.State -eq 'ok') { 'Information' } else { 'Warning' }))
}

# --- Guides pas-à-pas : ce qui ne se corrige pas tout seul. Ceux de l'outil, puis ceux du catalogue (type Guide).
$DiagGuides = New-Object System.Collections.ArrayList
foreach ($g in @(
    @{ Id = 'guide-imprimante-reseau'; Title = 'Imprimante réseau qui n''imprime plus'; Theme = 'Print'; Words = 'imprimante copieur reseau adresse ip port'
       Steps = @('Imprimer une page de configuration depuis l''imprimante elle-même (adresse IP actuelle)', 'Comparer avec le port de l''imprimante sur le PC (Imprimantes > Propriétés > Ports)',
                 'Pinguer l''adresse de l''imprimante depuis le PC', 'Corriger le port : port TCP/IP standard sur l''adresse actuelle plutôt que WSD', 'Imprimer une page de test depuis le PC',
                 'Faire réserver l''adresse de l''imprimante dans la box ou le serveur DHCP') }
    @{ Id = 'guide-profil-outlook'; Title = 'Nouveau profil Outlook'; Theme = 'Office'; Words = 'outlook profil boite mail courrier messagerie'
       Steps = @('Noter les comptes et les fichiers PST ouverts dans le profil actuel', 'Fermer Outlook et Teams', 'Panneau de configuration > Courrier > Afficher les profils > Ajouter',
                 'Ajouter le compte, puis choisir « Toujours utiliser ce profil »', 'Ouvrir Outlook et attendre la fin de la synchronisation',
                 'Rouvrir les PST notés, vérifier signatures et règles', 'Supprimer l''ancien profil une fois validé avec le client') }
    @{ Id = 'guide-compte-verrouille'; Title = 'Compte verrouillé après un changement de mot de passe'; Theme = 'Logon'; Words = 'verrouille mot passe compte bloque'
       Steps = @('Faire déverrouiller le compte (serveur ou administration Microsoft 365)', 'Gestionnaire d''identification : supprimer les identifiants enregistrés du domaine ou de Microsoft 365',
                 'Lecteurs réseau : déconnecter puis reconnecter avec le nouveau mot de passe', 'Téléphone : mettre à jour le mot de passe de la messagerie et du Wi-Fi de l''entreprise',
                 'Rouvrir la session et vérifier quelques minutes que le compte ne se reverrouille pas') }
    @{ Id = 'guide-wifi'; Title = 'Wi-Fi qui décroche'; Theme = 'NetDeep'; Words = 'wifi decroche coupe sans fil borne'
       Steps = @('Lancer la Surveillance du réseau pendant que le client travaille', 'Rapport Wi-Fi de Windows : repérer les déconnexions et leur cause',
                 'Vérifier la distance et les obstacles avec la borne, essayer le 5 GHz', 'Mettre à jour le pilote Wi-Fi (site du constructeur)',
                 'Désactiver l''économie d''énergie de la carte Wi-Fi', 'Plusieurs postes touchés : canal ou borne à revoir chez le client') }
)) { $g.Source = 'outil'; [void]$DiagGuides.Add($g) }
foreach ($g in @($CatalogGuides | Where-Object { $_.Kind -ne 'procedure' })) { $g.Source = 'catalogue'; [void]$DiagGuides.Add($g) }
foreach ($g in $DiagGuides) {
    $g.ThemeKey = if ($g.Theme) { Resolve-CatalogTheme $g.Theme } else { '' }
    if ($g.ThemeKey -eq 'Catalog' -and -not $DiagThemes.Contains('Catalog')) { if ($g.Theme) { [void]$CatalogNotes.Add("Catalogue : thème « $($g.Theme) » inconnu pour le guide « $($g.Title) »") }; $g.ThemeKey = '' }
}

function Show-DiagGuide([string]$Id) {
    $g = @($DiagGuides | Where-Object { $_.Id -eq $Id })[0]
    if (-not $g) { return }
    $choices = @(for ($i = 0; $i -lt $g.Steps.Count; $i++) { @{ Key = "$i"; Label = "$($i + 1). $($g.Steps[$i])"; Detail = ''; Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog $g.Title 'Cocher chaque étape faite. Le résultat est noté dans le journal et la fiche d''intervention.' @(@{ Header = 'Étapes'; Choices = $choices })
    if ($null -eq $r) { return }
    $done = @(for ($i = 0; $i -lt $g.Steps.Count; $i++) { if ($r["$i"]) { $i } })
    $left = @(for ($i = 0; $i -lt $g.Steps.Count; $i++) { if (-not $r["$i"]) { $g.Steps[$i] } })
    $text = "$($done.Count)/$($g.Steps.Count) étape(s) faite(s)$(if ($left.Count) { ' · restent : ' + ($left -join ' ; ') })"
    Write-Log "Diagnostic · guide « $($g.Title) » : $text"
    Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Guide : $($g.Title)" }) $text ($done.Count -eq 0)
    Show-Toast "Guide noté : $($done.Count)/$($g.Steps.Count) étape(s)" 'info'
}

function Select-DiagGuide {
    $choices = @($DiagGuides | ForEach-Object { @{ Key = $_.Id; Label = $_.Title; Detail = "$($_.Steps.Count) étapes$(if ($_.ThemeKey) { " · $($DiagThemes[$_.ThemeKey].Label)" })$(if ($_.Source -eq 'catalogue') { ' · catalogue' })"; Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog 'Guides pas-à-pas' 'Pour ce qui ne se corrige pas tout seul. Les guides du catalogue (type Guide) s''ajoutent à ceux-ci.' @(@{ Header = 'Guides'; Single = $true; Choices = $choices })
    if ($null -eq $r) { return }
    $id = @($r.Keys | Where-Object { $r[$_] })[0]
    if ($id) { Show-DiagGuide $id }
}

# --- Corrections au prochain démarrage : tâche planifiée à usage unique, compte système, avant l'ouverture de session.
# Seules les corrections administrateur sans fenêtre et sans rapport avec le compte de l'utilisateur sont proposées.
$ScheduledDir = Join-Path $AdminDir 'Planifie'
$ScheduledTask = 'XPhare - corrections planifiées'
$ScheduledReadKey = 'HKCU:\Software\XPhare'

function Test-SchedulableFix([string]$Id) {
    $f = $DiagFixes[$Id]
    if (-not $f -or -not $f.Admin -or $f.Visible -or $f.NoJournal -or $f.User -or $f.NeedsArg -or $f.AskReboot -or $f.KeepConfirm) { return $false }   # KeepConfirm : désinstallation, redémarrage immédiat
    $f.Admin -notmatch 'HKCU:|HKEY_CURRENT_USER|\$env:(USERPROFILE|APPDATA|LOCALAPPDATA|USERNAME)|Start-Process|explorer\.exe'
}

function Get-SchedulableFixes {
    @(@(foreach ($k in @($script:DiagResults.Keys)) { foreach ($r in $script:DiagResults[$k].Rows) {
        if ($r.Fix -and $r.State -ne 'ok' -and (Test-SchedulableFix $r.Fix)) { [pscustomobject]@{ Fix = $r.Fix; Theme = $k } } } }) | Sort-Object Fix -Unique)
}

function New-ScheduleScript($Items) {
    $result = Join-Path $ScheduledDir 'Resultats.txt'
    $runner = New-Object System.Collections.ArrayList
    [void]$runner.Add("`$ErrorActionPreference = 'Stop'; `$ProgressPreference = 'SilentlyContinue'; `$out = @()")
    foreach ($x in $Items) {
        $f = $DiagFixes[$x.Fix]
        $prot = Get-FixProtection $x.Fix
        if ($prot) { [void]$runner.Add("try {`r`n$(New-ProtectionScript $x.Fix $f.Label $x.Theme $prot (Join-Path $ScheduledDir 'Protection.txt'))`r`n} catch { }") }
        [void]$runner.Add("try {`r`n$(ConvertTo-InlineFix $f.Admin)`r`n`$out += ('{0:s}|' -f (Get-Date)) + $(ConvertTo-PsLiteral $f.Label) + '|OK|Fait' }`r`ncatch { `$out += ('{0:s}|' -f (Get-Date)) + $(ConvertTo-PsLiteral $f.Label) + '|ERREUR|' + (`$_.Exception.Message -replace '[\r\n|]', ' ') }")
    }
    [void]$runner.Add("Add-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value `$out -Encoding UTF8")
    [void]$runner.Add("Unregister-ScheduledTask -TaskName $(ConvertTo-PsLiteral $ScheduledTask) -Confirm:`$false -ErrorAction SilentlyContinue")
    [void]$runner.Add("Remove-Item -LiteralPath `$PSCommandPath -Force -ErrorAction SilentlyContinue")
    @"
$AdminDirScript
`$dir = $(ConvertTo-PsLiteral $ScheduledDir)
if (-not (Test-Path -LiteralPath `$dir)) { New-Item -ItemType Directory -Path `$dir | Out-Null }
`$runner = Join-Path `$dir 'Corrections.ps1'
[IO.File]::WriteAllText(`$runner, $(ConvertTo-PsLiteral ($runner -join "`r`n")), (New-Object Text.UTF8Encoding `$true))
`$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "' + `$runner + '"')
`$t = New-ScheduledTaskTrigger -AtStartup
`$p = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
`$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 2)
Register-ScheduledTask -TaskName $(ConvertTo-PsLiteral $ScheduledTask) -Action `$a -Trigger `$t -Principal `$p -Settings `$s -Force | Out-Null
"@
}

function Invoke-ScheduleFixes {
    if ((Test-AuditBlocked 'la planification de corrections') -or (Test-RunBusy)) { return }
    $list = @(Get-SchedulableFixes)
    if (-not $list.Count) { Show-Toast 'Aucune correction à lancer au démarrage parmi les points trouvés' 'info'; return }
    $choices = @($list | ForEach-Object { @{ Key = $_.Fix; Label = $DiagFixes[$_.Fix].Label; Detail = "$($DiagFixes[$_.Fix].Help)"; Checked = $true; Enabled = $true } })
    $r = Show-ChoiceDialog 'Corrections au prochain démarrage' 'Lancées par Windows au prochain démarrage, avant l''ouverture de session (compte système), puis la tâche se supprime. Résultat repris dans le journal au lancement suivant de l''outil. Remplace une planification précédente.' @(@{ Header = 'Corrections'; Choices = $choices })
    if ($null -eq $r) { return }
    $todo = @($list | Where-Object { $r[$_.Fix] })
    if (-not $todo.Count) { return }
    $names = ($todo | ForEach-Object { $DiagFixes[$_.Fix].Label }) -join ', '
    Write-Log "Diagnostic · corrections planifiées au prochain démarrage : $names"
    Invoke-QueuedAction 'Corrections au prochain démarrage' {
        param($todo)
        if ((Invoke-Elevated (New-ScheduleScript $todo) -Plan 'Planification') -ne 0) { throw "planification impossible$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
        foreach ($x in $todo) { Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Planifiée : $($DiagFixes[$x.Fix].Label)" }) 'au prochain démarrage' $false }
        "$(@($todo).Count) correction(s) lancée(s) au prochain démarrage"
    } $todo
}

# Au lancement : résultats des corrections lancées au démarrage depuis la dernière lecture (repère dans le registre du compte).
function Read-ScheduledResults {
    $file = Join-Path $ScheduledDir 'Resultats.txt'
    if (-not (Test-Path -LiteralPath $file) -or -not (Test-TrustedFile $file)) { return }
    $seen = "$((Get-ItemProperty $ScheduledReadKey -ErrorAction SilentlyContinue).PlanifieLu)"
    $newest = $seen
    foreach ($l in @(Get-Content -LiteralPath $file -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $p = $l -split '\|', 4
        if ($p.Count -lt 3 -or $p[0] -notmatch '^\d{4}-\d\d-\d\dT' -or $p[0] -le $seen) { continue }
        $failed = $p[2] -ne 'OK'
        Write-Log ("Correction lancée au démarrage du {0:dd/MM à HH:mm} : {1} · {2}" -f [datetime]$p[0], $p[1], $(if ($failed) { "échec : $($p[3])" } else { 'OK' })) $(if ($failed) { 'ERROR' } else { 'INFO' })
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Au démarrage : $($p[1])" }) "$(if ($failed) { $p[3] } else { 'Fait' })" $failed
        if ($p[0] -gt $newest) { $newest = $p[0] }
    }
    if ($newest -ne $seen) {
        try { if (-not (Test-Path $ScheduledReadKey)) { New-Item -Path $ScheduledReadKey -Force -ErrorAction Stop | Out-Null }; Set-ItemProperty $ScheduledReadKey PlanifieLu $newest -ErrorAction Stop } catch { }
    }
}

# --- Rapport d'intervention du diagnostic : page HTML aux couleurs de la marque, à imprimer en PDF ou envoyer au client.
function Get-DiagSessionWorks {
    @(Get-JournalEntries | Where-Object { $_.Type -eq 'Diagnostic' -and $_.Date -match '^\d{4}-' -and [datetime]$_.Date -ge $script:DiagSessionStart })
}

function Get-DiagProblemText {
    @(@(if ($script:DiagSymptom) { $script:DiagSymptom.Label }) + @(if ($script:DiagQuery) { "« $($script:DiagQuery) »" })) -join ' · '
}

function Export-DiagReport([switch]$NoOpen) {
    if (-not $script:DiagResults.Count) { Show-Toast 'Lancer au moins une analyse avant le rapport' 'info'; return }
    $h = { param($s) ConvertTo-HtmlText "$s" }
    $p = Measure-DiagProgress $script:DiagFirst $script:DiagResults
    $ctx = Get-PosteContext
    $works = @(Get-DiagSessionWorks)
    $color = if ($p.Now -ge 85) { '#2E9E46' } elseif ($p.Now -ge 60) { '#C98A00' } else { '#D93025' }
    $chip = { param($st) switch ($st) { 'ok' { '<span class="c ok">OK</span>' } 'warn' { '<span class="c wa">À vérifier</span>' } default { '<span class="c er">Erreur</span>' } } }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Rapport de diagnostic · $(& $h $env:COMPUTERNAME)</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:32px auto;max-width:980px;padding:0 20px}
h1{font-size:26px;margin:4px 0 2px} h2{font-size:15px;text-transform:uppercase;letter-spacing:.06em;color:#0067C0;margin:28px 0 8px;border-bottom:2px solid #0067C0;padding-bottom:4px}
.brand{font-weight:700;font-size:13px;letter-spacing:.1em;color:#0067C0} .meta{color:#666;font-size:13px}
.score{display:flex;gap:24px;align-items:center;border:1px solid #ddd;border-radius:10px;padding:14px 20px;margin-top:16px}
.score b{font-size:40px;color:$color} table{border-collapse:collapse;width:100%;font-size:13px} td,th{border-bottom:1px solid #eee;padding:6px 8px;text-align:left;vertical-align:top}
th{background:#f6f6f8} .c{display:inline-block;border-radius:9px;padding:1px 8px;font-size:11px;font-weight:700} .ok{background:#e3f4e7;color:#1f7a35}
.wa{background:#fdf1d6;color:#8a5d00} .er{background:#fbe1df;color:#b3261e} .sign{display:flex;gap:40px;margin-top:40px} .sign div{flex:1;border-top:1px solid #999;padding-top:6px;font-size:12px;color:#666}
@media print{body{margin:0}}
</style></head><body>
<div class="brand">$(& $h $Brand.Name.ToUpper())</div>
<h1>Rapport de diagnostic</h1>
<div class="meta">Poste $(& $h $env:COMPUTERNAME) · $(& $h $ctx.Model) · Windows build $(& $h $ctx.Os) · $('{0:dd/MM/yyyy à HH:mm}' -f (Get-Date))</div>
<div class="meta">$(& $h (Get-InterventionLine $script:TicketNumber $script:DiagSessionStart (Get-Date)))</div>
"@)
    $problem = Get-DiagProblemText
    [void]$sb.Append("<h2>Problème signalé</h2><p>$(if ($problem) { & $h $problem } else { 'Contrôle général du poste.' })</p>")
    $balance = try { Get-InterventionBalance } catch { Write-Log "Bilan avant / après non calculé : $($_.Exception.Message)" 'WARN'; $null }
    [void]$sb.Append("<div class=`"score`"><b>$($p.Now)</b><div><div>Santé du poste selon le diagnostic, sur 100</div><div class=`"meta`">Au début de l'intervention : $($p.First) / 100 · $($p.Fixed.Count) point(s) réglé(s) · $($p.Remaining) restant(s) à voir</div></div></div>")
    if ($balance) {
        $ba = ConvertTo-BeforeAfterHtml $balance.Rows
        if ($ba) { [void]$sb.Append('<h2>Avant / après</h2>' + $ba) }
        [void]$sb.Append((ConvertTo-TimeSavedHtml $balance))
    }
    [void]$sb.Append('<h2>Ce qui a été fait</h2>')
    if ($works.Count) {
        [void]$sb.Append('<table><tr><th>Heure</th><th>Action</th><th>Résultat</th><th>État</th></tr>')
        foreach ($w in $works) { [void]$sb.Append("<tr><td>$('{0:HH:mm}' -f [datetime]$w.Date)</td><td>$(& $h $w.Element)</td><td>$(& $h $w.Resultat)</td><td>$(& $chip $(if ($w.Etat -eq 'OK') { 'ok' } else { 'err' }))</td></tr>") }   # controle-ok : lignes déjà filtrées (Get-DiagHistoryRows, journal)
        [void]$sb.Append('</table>')
    }
    else { [void]$sb.Append('<p>Analyse seulement : aucune correction appliquée.</p>') }
    if ($p.Fixed.Count) { [void]$sb.Append('<h2>Points réglés</h2><ul>' + (($p.Fixed | ForEach-Object { "<li>$(& $h $_)</li>" }) -join '') + '</ul>') }
    $left = @(foreach ($k in $script:DiagResults.Keys) { foreach ($r in $script:DiagResults[$k].Rows | Where-Object State -ne 'ok') { [pscustomobject]@{ Theme = $script:DiagResults[$k].Label; Row = $r } } })
    [void]$sb.Append('<h2>Reste à surveiller</h2>')
    if ($left.Count) {
        [void]$sb.Append('<table><tr><th>Thème</th><th>Point</th><th>Détail</th><th>État</th></tr>')
        foreach ($x in $left | Sort-Object @{ Expression = { if ($_.Row.State -eq 'err') { 0 } else { 1 } } }) { [void]$sb.Append("<tr><td>$(& $h $x.Theme)</td><td>$(& $h $x.Row.Label)</td><td>$(& $h $x.Row.Detail)</td><td>$(& $chip $x.Row.State)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    else { [void]$sb.Append('<p>Rien : tous les points analysés sont en ordre.</p>') }
    if (@($script:EndChecks).Count) {
        [void]$sb.Append('<h2>Vérifications de fin d''intervention</h2><table>')
        foreach ($c in $script:EndChecks) { [void]$sb.Append("<tr><td>$(& $h $c.Text)</td><td style=`"width:110px`">$(if ($c.Done) { '<span class="c ok">Vérifié</span>' } else { '<span class="c wa">Non vérifié</span>' })</td></tr>") }
        [void]$sb.Append('</table>')
    }
    if ($script:SnapshotDiff) {
        $d = $script:SnapshotDiff
        [void]$sb.Append("<h2>Changements constatés sur le poste</h2><p class=`"meta`">Depuis la photo du système du $('{0:dd/MM/yyyy à HH:mm}' -f $d.Since) : $(@($d.Changes).Count) changement(s).</p>")
        if (@($d.Changes).Count) {
            [void]$sb.Append('<table><tr><th>Catégorie</th><th>Élément</th><th>Changement</th><th>Avant</th><th>Après</th></tr>')
            foreach ($c in @($d.Changes | Select-Object -First 200)) { [void]$sb.Append("<tr><td>$(& $h $c.Category)</td><td>$(& $h $c.Name)</td><td>$(& $h $c.Change)</td><td>$(& $h $c.Before)</td><td>$(& $h $c.After)</td></tr>") }
            [void]$sb.Append('</table>')
        }
    }
    [void]$sb.Append('<h2>Détail des analyses</h2>')
    foreach ($k in $script:DiagResults.Keys) {
        $res = $script:DiagResults[$k]
        [void]$sb.Append("<h3>$(& $h $res.Label) · $('{0:HH:mm}' -f $res.Time)</h3><table>")
        foreach ($r in $res.Rows) { [void]$sb.Append("<tr><td style=`"width:30%`">$(& $h $r.Label)</td><td>$(& $h $r.Detail)</td><td style=`"width:90px`">$(& $chip $r.State)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<div class=`"sign`"><div>Technicien</div><div>Client</div></div><p class=`"meta`">Rapport établi avec XPhare $ToolVersion.</p></body></html>")
    $file = Join-Path $LogDir ('Rapport_Diagnostic_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, (Get-Date))
    try {
        [IO.File]::WriteAllText($file, (ConvertTo-BrandHtml $sb.ToString()), (New-Object Text.UTF8Encoding $true))
        $shared = Get-SharedFile (Split-Path -Leaf $file) 'Rapports'
        if ($shared) { try { Copy-Item -LiteralPath $file -Destination $shared -Force -ErrorAction Stop } catch { Write-Log "Rapport non copié dans le dossier commun : $($_.Exception.Message)" 'WARN' } }
        Write-Log "Rapport de diagnostic : $file"
        $script:LastBalance = $balance
        $pdf = try { ConvertTo-PdfFile $file } catch { Write-Log "PDF du rapport non créé : $($_.Exception.Message)" 'WARN'; $null }
        if (-not $NoOpen -and -not $script:TroubleQuiet -and -not $SelfTest) { Start-Process $(if ($pdf) { $pdf } else { $file }) }
        Show-Toast $(if ($pdf) { 'Rapport de diagnostic prêt (HTML et PDF)' } else { 'Rapport de diagnostic prêt (Imprimer > PDF pour le client)' })
        $file
    }
    catch { Write-Log "Rapport de diagnostic impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Rapport impossible (voir le journal)' 'err' }
}

