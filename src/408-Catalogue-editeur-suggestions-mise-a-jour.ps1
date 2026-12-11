#region Catalogue : éditeur intégré, règles suggérées par l'expérience, mise à jour de l'outil depuis le dossier commun

# --- Vérification d'une ligne du catalogue, sans rien modifier : mêmes règles que la lecture (Import-CatalogFile).
# Renvoie '' si la ligne est valable, sinon la raison.
$CatalogTypes = 'desinstaller', 'application', 'internet', 'reseau', 'alerte', 'epingle', 'controle', 'marque', 'guide', 'reglage', 'fin'
function Test-CatalogRow($Row, $Fixes) {
    $type = ConvertTo-DiagSlug "$($Row.Type)"; $name = "$($Row.Nom)".Trim(); $label = "$($Row.Libellé)".Trim(); $flag = "$($Row.Coché)".Trim()
    if (-not $type -and -not $name) { return '' }   # ligne vide : ignorée à la lecture
    if ($CatalogTypes -notcontains $type) { return "type inconnu « $($Row.Type) » (Désinstaller, Application, Internet, Réseau, Alerte, Épingle, Contrôle, Marque, Guide, Réglage, Fin)" }
    if (-not $name) { return 'Nom obligatoire' }
    $yesNo = '^(|oui|o|non|n|1|0|vrai|faux|true|false|x|masquer|cacher|ignorer)$'
    $level = '^(|erreur|err|avert\w*|attention|warn\w*|info\w*|masquer|cacher|ignorer)$'
    switch ($type) {
        'internet' { if ($flag -notmatch '^(masquer|cacher|ignorer)$' -and $name -cnotmatch $WingetIdPattern) { return 'identifiant winget attendu (ex. Editeur.Logiciel)' } }
        'alerte' {
            if ($name -notmatch '^(pr[ée]sent|absent|service)\s*:\s*\S') { return 'alerte attendue : Présent:motif, Absent:motif ou Service:nom' }
            if ($flag -notmatch $level) { return 'Coché attendu : Erreur, Avertissement, Info ou Masquer' }
        }
        'controle' {
            try { [void](ConvertFrom-CheckSpec $name) } catch { return "contrôle : $($_.Exception.Message)" }
            if ($flag -notmatch $level) { return 'Coché attendu : Erreur, Avertissement, Info ou Masquer' }
            $fix = "$($Row.Correction)".Trim()
            if ($fix -and -not $Fixes.Contains($fix)) { return "correction inconnue « $fix » (identifiant de l'outil, ex. SpoolerStart)" }
        }
        'reseau' { if ($name -notmatch '^[\w.\-]+:\d{1,5}(\s*,\s*\d{1,5})*$') { return 'réseau attendu : hôte:port ou hôte:port,port (ex. srv-fichiers:445)' } }
        'marque' {
            switch -Regex (ConvertTo-DiagSlug $name) {
                '^nom$'     { if (-not $label -or $label.Length -gt $BrandNameMaxLength -or $label -match '[<>&"]') { return "nom de marque : 1 à $BrandNameMaxLength caractères, sans < > & ni guillemets" } }
                '^couleur$' { if ($label -notmatch '^#[0-9A-Fa-f]{6}$') { return 'couleur attendue : #RRVVBB (ex. #2E7D32)' } }
                default     { return 'Marque : Nom attendu « Nom » ou « Couleur »' }
            }
        }
        'guide' { if (@($label -split '\s*\|\s*' | Where-Object { $_.Trim() }).Count -lt 2) { return 'guide : au moins 2 étapes séparées par | dans Libellé' } }
        'reglage' {
            switch -Regex (ConvertTo-DiagSlug $name) {
                '^partage$' { if ($label -notmatch '^(\\\\[^\\/:*?"<>|]+\\[^:*?"<>|]+|[A-Za-z]:\\[^:*?"<>|]*)$') { return 'partage attendu : \\serveur\dossier ou X:\dossier' } }
                '^audit$'   { if ($label -notmatch $yesNo) { return 'audit attendu : Oui ou Non' } }
                '^antivirus$' { if ($label -match '[;<>|"]' -or $label.Length -gt 80) { return 'antivirus attendu : nom ou motif (ex. Sophos*), ou Non' } }
                default     { return 'Réglage : Nom attendu « Partage », « Audit » ou « Antivirus »' }
            }
        }
        default { if ($flag -notmatch $yesNo) { return 'Coché attendu : Oui, Non ou Masquer' } }
    }
    $cond = "$($Row.Si)".Trim()
    if ($cond) { try { [void](Test-CatalogCondition $cond (Get-CatalogContext)) } catch { return "Si : $($_.Exception.Message)" } }
    ''
}

# --- Lecture et écriture du fichier en gardant commentaires et ordre : chaque ligne de données retient sa place.
$CatalogColumns = 'Type', 'Nom', 'Libellé', 'Coché', 'Thème', 'Correction', 'Mots-clés', 'Si'
function Read-CatalogDocument([string]$Path) {
    $raw = @((Read-TextAnyEncoding $Path) -split "`r?`n")
    if ($raw.Count -and $raw[-1] -eq '') { $raw = @($raw[0..($raw.Count - 2)]) }
    $headerIdx = -1
    for ($i = 0; $i -lt $raw.Count; $i++) { if ($raw[$i].Trim() -and $raw[$i] -notmatch '^\s*"?#') { $headerIdx = $i; break } }
    $rows = New-Object System.Collections.ArrayList
    if ($headerIdx -ge 0) {
        $head = @($raw[$headerIdx] -split ';' | ForEach-Object { $_.Trim() })
        for ($i = $headerIdx + 1; $i -lt $raw.Count; $i++) {
            if (-not $raw[$i].Trim() -or $raw[$i] -match '^\s*"?#') { continue }
            $o = @(($raw[$headerIdx], $raw[$i]) | ConvertFrom-Csv -Delimiter ';')[0]
            $r = [ordered]@{ Line = $i }
            foreach ($c in $CatalogColumns) { $r[$c] = if ($head -contains $c) { "$($o.$c)" } else { '' } }
            [void]$rows.Add([pscustomobject]$r)
        }
    }
    @{ Lines = $raw; HeaderIndex = $headerIdx; Rows = $rows }
}

function ConvertTo-CatalogLine($Row) {
    $vals = @(foreach ($c in $CatalogColumns) { $v = "$($Row.$c)" -replace '[\r\n]+', ' '; if ($v -match '[;"]') { '"' + ($v -replace '"', '""') + '"' } else { $v } })
    ($vals -join ';').TrimEnd(';')
}

# Fichier réécrit : commentaires et lignes non modifiées à leur place, lignes supprimées retirées, nouvelles à la fin.
function ConvertTo-CatalogText($Doc, $Rows) {
    $byLine = @{}; foreach ($r in $Rows) { if ($r.Line -ge 0) { $byLine[[int]$r.Line] = $r } }
    $out = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Doc.Lines.Count; $i++) {
        $l = $Doc.Lines[$i]
        if ($i -eq $Doc.HeaderIndex) { [void]$out.Add(($CatalogColumns -join ';')); continue }
        if ($i -lt $Doc.HeaderIndex -or -not $l.Trim() -or $l -match '^\s*"?#') { [void]$out.Add($l); continue }
        if ($byLine.ContainsKey($i)) { [void]$out.Add((ConvertTo-CatalogLine $byLine[$i])) }
    }
    if ($Doc.HeaderIndex -lt 0) { [void]$out.Add(($CatalogColumns -join ';')) }
    foreach ($r in $Rows) { if ($r.Line -lt 0 -and ("$($r.Type)$($r.Nom)").Trim()) { [void]$out.Add((ConvertTo-CatalogLine $r)) } }
    ($out -join "`r`n") + "`r`n"
}

# --- Règles suggérées : corrections qui ont réglé un même point plusieurs fois, sur plusieurs postes. Proposées comme
# guides du catalogue (retrouvés par la recherche avec les mots du point).
function Get-SolutionEntries {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    $dirs = @($RootPath) + @(if ($SolutionShare -and (Test-Path -LiteralPath $SolutionShare)) { $SolutionShare })
    foreach ($f in @($dirs | ForEach-Object { $d = $_; foreach ($p in $SolutionsPattern, "$($LegacyName)_Solutions*.csv") { Get-ChildItem -LiteralPath $d -Filter $p -File -ErrorAction SilentlyContinue } })) {
        foreach ($l in @(try { [IO.File]::ReadAllLines($f.FullName) } catch { @() })) { if ($seen.Add($l.Trim())) { $e = ConvertFrom-SolutionLine $l; if ($e) { $e } } }
    }
}

function Get-RuleSuggestions($Entries, $Fixes, $Guides, [int]$MinOk = 3, [int]$MinPcs = 2, [double]$MinRate = 0.6) {
    $groups = @{}
    foreach ($e in $Entries) {
        $k = "$($e.Theme)|$($e.Id)|$($e.Fix)"
        if (-not $groups.ContainsKey($k)) { $groups[$k] = @{ Theme = $e.Theme; Id = $e.Id; Fix = $e.Fix; Ok = 0; All = 0; Pcs = @{}; Label = '' } }
        $g = $groups[$k]; $g.All++
        if ($e.Ok) { $g.Ok++; $g.Pcs[$e.Pc] = 1 }
        if ($e.Label) { $g.Label = $e.Label }
    }
    $known = @($Guides | ForEach-Object { $_.Id })
    $out = foreach ($g in $groups.Values) {
        if ($g.Ok -lt $MinOk -or $g.Pcs.Count -lt $MinPcs -or ($g.Ok / $g.All) -lt $MinRate -or -not $Fixes.Contains($g.Fix)) { continue }
        $point = if ($g.Label) { $g.Label } else { $g.Id }
        $title = "$point : $($Fixes[$g.Fix].Label)"
        if ($known -contains ('guide-' + (ConvertTo-DiagSlug $title))) { continue }
        $steps = "Appliquer « $($Fixes[$g.Fix].Label) » (a réglé ce point $($g.Ok) fois sur $($g.All), sur $($g.Pcs.Count) postes) | Relancer l'analyse du thème et vérifier que le point est réglé"
        [pscustomobject]@{ Title = $title; Ok = $g.Ok; All = $g.All; Pcs = $g.Pcs.Count; Theme = $g.Theme; Fix = $g.Fix
                           Row = [pscustomobject]([ordered]@{ Line = -1; Type = 'Guide'; Nom = $title; Libellé = $steps; Coché = ''; Thème = $g.Theme; Correction = $g.Fix; 'Mots-clés' = ($point -replace '[;|]', ' '); Si = '' }) }
    }
    @($out | Sort-Object Ok -Descending)
}

# --- Éditeur du catalogue : tableau modifiable, vérification ligne par ligne, enregistrement avec copie de sauvegarde.
function New-CatalogTable($Rows) {
    $t = New-Object System.Data.DataTable 'Catalogue'
    [void]$t.Columns.Add('Line', [int])
    foreach ($c in $CatalogColumns) { [void]$t.Columns.Add($c, [string]) }
    [void]$t.Columns.Add('Vérification', [string])
    foreach ($r in $Rows) { $dr = $t.NewRow(); $dr['Line'] = [int]$r.Line; foreach ($c in $CatalogColumns) { $dr[$c] = "$($r.$c)" }; $dr['Vérification'] = ''; $t.Rows.Add($dr) }
    , $t
}
function Get-CatalogTableRows($Table) {
    foreach ($dr in $Table.Rows) {
        if ($dr.RowState -eq 'Deleted') { continue }
        $r = [ordered]@{ Line = $(if ($dr['Line'] -is [DBNull]) { -1 } else { [int]$dr['Line'] }) }
        foreach ($c in $CatalogColumns) { $r[$c] = if ($dr[$c] -is [DBNull]) { '' } else { "$($dr[$c])" } }
        [pscustomobject]$r
    }
}
function Update-CatalogTableCheck($Table) {
    $bad = 0
    foreach ($dr in $Table.Rows) {
        if ($dr.RowState -eq 'Deleted') { continue }
        $r = [pscustomobject]@{ Type = "$($dr['Type'])"; Nom = "$($dr['Nom'])"; Libellé = "$($dr['Libellé'])"; Coché = "$($dr['Coché'])"; Correction = "$($dr['Correction'])"; Si = "$($dr['Si'])" }
        $why = Test-CatalogRow $r $DiagFixes
        $was = $dr.RowState
        $dr['Vérification'] = if ($why) { "✗ $why" } else { '✓' }
        if ($was -eq 'Unchanged') { $dr.AcceptChanges() }   # la vérification seule n'est pas une modification à enregistrer
        if ($why) { $bad++ }
    }
    $bad
}

function Show-CatalogEditor {
    if (-not (Test-Path -LiteralPath $CatalogFile)) { Show-Toast 'Catalogue introuvable' 'err'; return }
    $doc = Read-CatalogDocument $CatalogFile
    $table = New-CatalogTable $doc.Rows
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Catalogue" Width="1180" Height="680" Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial" WindowStartupLocation="CenterOwner" ShowInTaskbar="False">
  <Grid Margin="16">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel>
      <TextBlock Text="CATALOGUE" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0"/>
      <TextBlock Name="PathText" FontSize="12" Foreground="#8A8A94" Margin="0,4,0,10" TextWrapping="Wrap"/>
    </StackPanel>
    <DataGrid Name="Grid" Grid.Row="1" AutoGenerateColumns="False" CanUserAddRows="True" CanUserDeleteRows="True" HeadersVisibility="Column"
              Background="#131316" RowBackground="#131316" AlternatingRowBackground="#17171B" Foreground="#F4F4F6" BorderBrush="#24242A"
              GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="#24242A" FontSize="12" SelectionMode="Single">
      <DataGrid.ColumnHeaderStyle><Style TargetType="DataGridColumnHeader"><Setter Property="Background" Value="#1C1C21"/><Setter Property="Foreground" Value="#C8C8D0"/><Setter Property="Padding" Value="6,5"/><Setter Property="FontWeight" Value="Bold"/></Style></DataGrid.ColumnHeaderStyle>
    </DataGrid>
    <DockPanel Grid.Row="2" Margin="0,12,0,0" LastChildFill="False">
      <Button Name="Check" Style="{DynamicResource XGhost}" Padding="12,6" Margin="0,0,8,0" Content="Vérifier"/>
      <Button Name="Del" Style="{DynamicResource XGhost}" Padding="12,6" Margin="0,0,8,0" Content="Supprimer la ligne"/>
      <Button Name="Suggest" Style="{DynamicResource XGhost}" Padding="12,6" Margin="0,0,8,0" Content="Règles suggérées par l'expérience"/>
      <TextBlock Name="Status" VerticalAlignment="Center" Foreground="#8A8A94" Margin="8,0,0,0" TextWrapping="Wrap" MaxWidth="460"/>
      <Button Name="Close" DockPanel.Dock="Right" Style="{DynamicResource XGhost}" Padding="12,6" Content="Fermer"/>
      <Button Name="Save" DockPanel.Dock="Right" Style="{DynamicResource XPrimary}" Padding="14,6" Margin="0,0,8,0" Content="ENREGISTRER"/>
    </DockPanel>
  </Grid>
</Window>
"@
    $dlg.Owner = $Window
    foreach ($k in $Window.Resources.Keys) { if (-not $dlg.Resources.Contains($k)) { $dlg.Resources[$k] = $Window.Resources[$k] } }
    $grid = $dlg.FindName('Grid'); $status = $dlg.FindName('Status')
    $dlg.FindName('PathText').Text = "$CatalogFile · les commentaires (#) sont gardés ; une copie .bak est faite avant d'enregistrer ; effet au prochain lancement de l'outil."
    foreach ($c in @($CatalogColumns + 'Vérification')) {
        $col = New-Object Windows.Controls.DataGridTextColumn
        $col.Header = $c; $col.Binding = New-Object Windows.Data.Binding "[$c]"
        $col.Width = switch ($c) { 'Libellé' { New-Object Windows.Controls.DataGridLength 260 } 'Nom' { New-Object Windows.Controls.DataGridLength 200 }
                                   'Vérification' { New-Object Windows.Controls.DataGridLength 220 } 'Mots-clés' { New-Object Windows.Controls.DataGridLength 120 }
                                   default { [Windows.Controls.DataGridLength]::Auto } }
        if ($c -eq 'Vérification') { $col.IsReadOnly = $true }
        $grid.Columns.Add($col)
    }
    $table.AcceptChanges()   # modifications suivies à partir d'ici (GetChanges)
    $grid.ItemsSource = $table.DefaultView
    # État porté par la fenêtre (Tag) : les gestionnaires le retrouvent par la fenêtre du bouton cliqué.
    $dlg.Tag = @{ Table = $table; Doc = $doc; Status = $status; Grid = $grid }
    $dlg.FindName('Check').Add_Click({ param($s) $st = [Windows.Window]::GetWindow($s).Tag; $n = Update-CatalogTableCheck $st.Table
                                       $st.Status.Text = if ($n) { "$n ligne(s) à corriger (colonne Vérification)." } else { 'Toutes les lignes sont valables.' } })
    $dlg.FindName('Del').Add_Click({ param($s) $st = [Windows.Window]::GetWindow($s).Tag; $v = $st.Grid.SelectedItem; if ($v -is [Data.DataRowView]) { $v.Row.Delete() } })
    $dlg.FindName('Suggest').Add_Click({ param($s) $st = [Windows.Window]::GetWindow($s).Tag; $st.Status.Text = Add-SuggestedRules $st.Table })
    $dlg.FindName('Close').Add_Click({ param($s) [Windows.Window]::GetWindow($s).Close() })
    $dlg.FindName('Save').Add_Click({ param($s) $st = [Windows.Window]::GetWindow($s).Tag; $st.Status.Text = Save-CatalogTable $st })
    $dlg.Add_Closing({ param($s, $e) $st = $s.Tag; [void]$st.Grid.CommitEdit('Row', $true)
                       if ($st.Table.GetChanges() -and (Show-XMessage 'Modifications non enregistrées : fermer quand même ?' 'XPhare · Catalogue' 'YesNo' 'Question') -ne 'Yes') { $e.Cancel = $true } })
    if ($SelfTest) { $dlg.Add_ContentRendered({ param($s) $s.Close() }) }
    [void]$dlg.ShowDialog()
}

function Save-CatalogTable($State) {
    [void]$State.Grid.CommitEdit('Row', $true)
    $bad = Update-CatalogTableCheck $State.Table
    if ($bad -and (Show-XMessage "$bad ligne(s) ne sont pas valables (colonne Vérification) : elles seront ignorées à la lecture.`n`nEnregistrer quand même ?" 'XPhare · Catalogue' 'YesNo' 'Warning') -ne 'Yes') { return 'Enregistrement annulé.' }
    try {
        $text = ConvertTo-CatalogText $State.Doc @(Get-CatalogTableRows $State.Table)
        Copy-Item -LiteralPath $CatalogFile -Destination "$CatalogFile.bak" -Force -ErrorAction Stop
        Write-StateFile $CatalogFile $text -Bom
        $State.Doc = Read-CatalogDocument $CatalogFile
        # Lignes relues : chacune retient sa nouvelle place dans le fichier (les ajouts ne sont plus « nouveaux »).
        $State.Table.Rows.Clear()
        foreach ($r in $State.Doc.Rows) { $dr = $State.Table.NewRow(); $dr['Line'] = [int]$r.Line; foreach ($c in $CatalogColumns) { $dr[$c] = "$($r.$c)" }; $dr['Vérification'] = ''; $State.Table.Rows.Add($dr) }
        $State.Table.AcceptChanges()
        Write-Log "Catalogue enregistré depuis l'éditeur : $CatalogFile (copie : $CatalogFile.bak)"
        "Enregistré ($(@($State.Doc.Rows).Count) lignes). Relancer l'outil pour l'appliquer."
    }
    catch { Write-Log "Catalogue non enregistré : $($_.Exception.Message)" 'ERROR'; "Non enregistré : $($_.Exception.Message)" }
}

function Add-SuggestedRules($Table) {
    $sugg = @(@(Get-RuleSuggestions @(Get-SolutionEntries) $DiagFixes $DiagGuides) + @(Get-LearnedGuideSuggestions @(Read-LearnedGuides (Get-LearnedGuideFiles)) $DiagGuides))
    if (-not $sugg.Count) { return 'Aucune règle à suggérer : il faut une correction qui a réglé le même point au moins 3 fois, sur 2 postes ou plus, ou un guide proposé en fin d''intervention.' }
    $choices = @(for ($i = 0; $i -lt $sugg.Count; $i++) {
        $d = if ($sugg[$i].PSObject.Properties['Detail']) { $sugg[$i].Detail } else { "Réglé $($sugg[$i].Ok) fois sur $($sugg[$i].All), sur $($sugg[$i].Pcs) postes" }
        @{ Key = "s$i"; Label = $sugg[$i].Title; Detail = $d; Checked = $true; Enabled = $true } })
    $r = Show-ChoiceDialog 'Règles suggérées' 'Solutions éprouvées par l''équipe, ajoutées comme guides du catalogue (retrouvés par la recherche).' @(@{ Header = 'Suggestions'; Choices = $choices })
    if ($null -eq $r) { return 'Aucune règle ajoutée.' }
    $n = 0
    for ($i = 0; $i -lt $sugg.Count; $i++) {
        if (-not $r["s$i"]) { continue }
        $dr = $Table.NewRow(); $dr['Line'] = -1
        foreach ($c in $CatalogColumns) { $dr[$c] = "$($sugg[$i].Row.$c)" }
        $Table.Rows.Add($dr); $n++
    }
    "$n règle(s) ajoutée(s) en bas du tableau : enregistrer pour les garder."
}

# --- Mise à jour de l'outil depuis le dossier commun (Réglage;Partage) : <partage>\Outil\XPhare.ps1.
function Get-ShareToolPath { if ($SolutionShare) { Join-Path $SolutionShare 'Outil\XPhare.ps1' } }

# Copie du dossier commun plus récente que cet outil (2 minutes de marge) et différente : sinon rien.
function Find-ShareToolUpdate {
    $src = Get-ShareToolPath
    if (-not $src -or -not $ToolFile) { return $null }
    $found = @(Invoke-InBackground -Functions @() -Variables @{ Src = $src; Since = $ToolDate.AddMinutes(2); Self = $ToolFile.FullName } -Script {
        $f = Get-Item -LiteralPath $Src -ErrorAction SilentlyContinue
        if ($f -and $f.LastWriteTime -gt $Since -and (Get-FileHash -LiteralPath $Src).Hash -ne (Get-FileHash -LiteralPath $Self).Hash) { $f }
    })
    if ($found.Count) { $found[0] } else { $null }
}

# Fichier de remplacement acceptable : UTF-8 avec BOM (sinon PowerShell 5.1 lit mal les accents) et sans erreur de syntaxe.
function Test-ToolBytesValid([byte[]]$b) {
    if ($b.Length -lt 3 -or $b[0] -ne 0xEF -or $b[1] -ne 0xBB -or $b[2] -ne 0xBF) { return 'fichier sans BOM UTF-8' }
    $err = $null; $tok = $null
    $text = [Text.Encoding]::UTF8.GetString($b, 3, $b.Length - 3)
    [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$tok, [ref]$err)
    if ($err) { return "$($err.Count) erreur(s) de syntaxe" }
    if ($text -notmatch '#region Configuration') { return 'ce n''est pas XPhare.ps1' }
    ''
}

function Update-ToolFromShare($Source) {
    if ($script:Running -or $script:RunStarting) { Show-Toast 'Panier en cours : mettre à jour après sa fin' 'warn'; return }
    try {
        # Lue une seule fois, vérifiée en mémoire puis écrite telle quelle : signature de l'éditeur obligatoire.
        $bytes = [IO.File]::ReadAllBytes($Source.FullName)
        $why = Test-ToolUpdateBytes $bytes
        if ($why) { throw "version du dossier commun refusée : $why" }
        Install-ToolBytes $bytes "version signée du dossier commun $($Source.FullName), du $('{0:dd/MM/yyyy à HH:mm}' -f $Source.LastWriteTime)"
    }
    catch {
        # Jamais lancée quand même : une copie refusée peut avoir été modifiée par n'importe qui ayant accès au partage.
        Write-Log "Mise à jour de l'outil impossible : $($_.Exception.Message)" 'ERROR'
        [void](Show-XMessage "Mise à jour refusée :`n$($_.Exception.Message)`n`nLa version actuelle est gardée. Prévenir l'éditeur de XPhare : la copie du dossier commun n'est pas une version signée." 'XPhare · Mise à jour' 'OK' 'Warning')
    }
}

# Au lancement (une fois la fenêtre affichée) : proposée seulement si le dossier commun a une version plus récente.
function Invoke-ShareUpdateCheck {
    if ($SelfTest -or -not $SolutionShare) { return }
    $u = Find-ShareToolUpdate
    if (-not $u) { return }
    Write-Log "Version plus récente dans le dossier commun : $($u.FullName) (du $('{0:dd/MM/yyyy à HH:mm}' -f $u.LastWriteTime))." 'WARN'
    $ans = Show-XMessage ("Une version plus récente de l'outil est dans le dossier commun (du {0:dd/MM/yyyy à HH:mm}).`n`nMettre à jour maintenant ? L'outil se relance avec le panier coché ; l'ancienne version est gardée en .bak." -f $u.LastWriteTime) 'XPhare · Mise à jour' 'YesNo' 'Question'
    if ($ans -eq 'Yes') { Update-ToolFromShare $u }
}

# Publier cette version pour les autres techniciens : copie dans <partage>\Outil (vérifiée avant).
function Publish-ToolToShare {
    $dst = Get-ShareToolPath
    if (-not $dst) { Show-Toast 'Aucun dossier commun : ligne Réglage;Partage du catalogue' 'info'; return }
    $own = [IO.File]::ReadAllBytes($ToolFile.FullName)
    $why = Test-ToolBytesValid $own
    if (-not $why -and $UpdatePublicKey) { $s = Test-ToolSignature $own; if (-not $s.Ok) { $why = "$($s.Why) (seule une version signée par l'éditeur peut être publiée)" } }
    if ($why) { Show-Toast "Version non publiée : $why" 'err'; return }
    if ((Show-XMessage "Copier cette version ($ToolVersion) dans $dst ?`n`nLes autres techniciens se verront proposer la mise à jour au prochain lancement." 'XPhare · Publier' 'YesNo' 'Question') -ne 'Yes') { return }
    try {
        New-Item -ItemType Directory -Path (Split-Path $dst) -Force -ErrorAction Stop | Out-Null
        Copy-Item -LiteralPath $ToolFile.FullName -Destination $dst -Force -ErrorAction Stop
        Write-Log "Version $ToolVersion publiée dans le dossier commun : $dst"
        Show-Toast 'Version publiée dans le dossier commun'
    }
    catch { Write-Log "Publication impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Publication impossible (voir le journal)' 'err' }
}
#endregion
