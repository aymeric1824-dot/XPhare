
function Show-Diag {
    $script:View = 'Diag'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = 'DIAGNOSTIC'
    $TitleMain.Text = 'Diagnostic, '
    $bad = @($script:DiagResults.Values | ForEach-Object { $_.Rows } | Where-Object State -ne 'ok').Count
    $TitleSub.Text = if ($script:DiagBusy) { "analyse $(if ($script:DiagBusy -eq 'Remote') { "d'un autre poste" } else { "$($DiagThemes[$script:DiagBusy].Label)".ToLower() })…" }
                     elseif (-not $script:DiagResults.Count) { 'choisir un thème.' }
                     elseif ($bad) { "$bad point(s) à voir." } else { 'rien à signaler.' }
    $Subtitle.Text = 'Analyse ciblée du problème signalé par le client. Une correction est proposée à côté de chaque problème qui en a une.'
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    # Un bloc par partie (barre, causes probables, chaque thème, mesures) : une analyse qui commence ou finit
    # ne redessine que son bloc, pas toute la page (lent avec beaucoup de résultats).
    $script:DiagBoxes = [ordered]@{}
    foreach ($k in @('::search', '::found', '::bar', '::empty', '::score', '::todo', '::session', '::memory', '::watch', '::causes') + @($DiagThemes.Keys) + @('Monitor', 'Recorder')) {
        $box = New-Object Windows.Controls.StackPanel
        $script:DiagBoxes[$k] = $box
        [void]$ContentPanel.Children.Add($box)
    }
    # Zone de recherche construite une seule fois : la barre est redessinée à chaque analyse, la saisie resterait perdue.
    New-DiagSearchBox
    Update-DiagSearchResults
    Update-DiagBar
    Start-Entrance $script:DiagBoxes['::bar'] 0
    $script:EntranceIndex = 1
    Update-DiagScore
    Update-DiagTodo
    Update-DiagSessionBox
    Update-PosteMemoryBox
    Update-DiagWatch
    Update-DiagCauses
    foreach ($k in @($DiagThemes.Keys) + @('Monitor', 'Recorder')) { Update-DiagSection $k -Keep }
    Update-DiagEmpty
    Update-SectionFolds
}

# Outil lancé pendant une analyse (photo, audit, rapport…) : il attend la fin ; le dire plutôt que griser la barre.
function Test-DiagBusyNotice {
    if (-not $script:DiagBusy) { return $false }
    $what = if ($DiagThemes.Contains("$script:DiagBusy")) { "analyse « $($DiagThemes[$script:DiagBusy].Label) »" } else { 'action' }
    Show-Toast "Une $what est en cours : relancer dans quelques secondes (les corrections, elles, partent tout de suite dans la file)" 'info'
    $true
}

# Bloc de la page Diagnostic : élément ajouté avec son animation d'apparition (les premiers seulement).
function Add-DiagContent($Box, $Element) {
    [void]$Box.Children.Add($Element)
    # Mise à jour d'une page déjà affichée (après une correction, une analyse) : pas d'animation, rien ne glisse.
    if ($script:DiagQuiet) { return }
    Start-Entrance $Element $script:EntranceIndex
    $script:EntranceIndex++
}

# Ce que le technicien lit reste à sa place quand des blocs au-dessus changent de hauteur : bloc en haut de la
# zone visible relevé avant, défilement corrigé de son déplacement après.
function Get-ScrollAnchor {
    $y = $ContentScroll.VerticalOffset
    foreach ($c in $ContentPanel.Children) {
        if ($c.Visibility -ne 'Visible' -or $c.ActualHeight -le 0) { continue }
        $top = $c.TranslatePoint((New-Object Windows.Point 0, 0), $ContentPanel).Y
        if ($top + $c.ActualHeight -gt $y) { return @{ El = $c; Top = $top } }
    }
}
function Restore-ScrollAnchor($Anchor) {
    if (-not $Anchor -or -not $ContentPanel.Children.Contains($Anchor.El)) { return }
    $ContentPanel.UpdateLayout()
    $top = $Anchor.El.TranslatePoint((New-Object Windows.Point 0, 0), $ContentPanel).Y
    if ([math]::Abs($top - $Anchor.Top) -ge 1) { $ContentScroll.ScrollToVerticalOffset([math]::Max(0, $ContentScroll.VerticalOffset + $top - $Anchor.Top)) }
}

# Après une analyse (début ou fin) : titre, barre, causes probables et bloc du thème seulement.
function Update-DiagView([string]$Key) {
    if ($script:View -ne 'Diag') { return }
    if (-not $script:DiagBoxes -or -not $ContentPanel.Children.Contains($script:DiagBoxes['::bar'])) { Show-Diag; return }
    $anchor = if ($ContentScroll.VerticalOffset -gt 0) { Get-ScrollAnchor }
    $script:DiagQuiet = $true
    try { Update-DiagViewNow $Key } finally { $script:DiagQuiet = $false }
    Update-SectionFolds
    Restore-ScrollAnchor $anchor
}
function Update-DiagViewNow([string]$Key) {
    Update-DiagTitle
    Update-DiagBar
    $script:EntranceIndex = 0
    Update-DiagScore
    Update-DiagTodo
    Update-DiagSessionBox
    Update-DiagWatch
    Update-DiagCauses
    if ($Key) { $script:EntranceIndex = 0; Update-DiagSection $Key }
    Update-DiagEmpty
}

function Update-DiagTitle {
    $bad = @($script:DiagResults.Values | ForEach-Object { $_.Rows } | Where-Object State -ne 'ok').Count
    $TitleSub.Text = if ($script:DiagBusy) { "analyse $(if ($script:DiagBusy -eq 'Remote') { "d'un autre poste" } else { "$($DiagThemes[$script:DiagBusy].Label)".ToLower() })…" }
                     elseif (-not $script:DiagResults.Count) { 'choisir un thème.' }
                     elseif ($bad) { "$bad point(s) à voir." } else { 'rien à signaler.' }
}

function Update-DiagEmpty {
    $box = $script:DiagBoxes['::empty']
    $box.Children.Clear()
    if (-not $script:DiagResults.Count -and -not $script:DiagBusy) {
        $el = New-Xaml @"
<StackPanel XMLNS Margin="0,48,0,0" HorizontalAlignment="Center">
  <TextBlock Text="&#xE9D9;" FontFamily="$IconFont" FontSize="46" Foreground="#2E2E35" HorizontalAlignment="Center"/>
  <TextBlock Text="Choisir ce que dit le client, ou un thème. Les résultats sont repris dans la fiche d'intervention ($CheckLabel)." FontFamily="Consolas" FontSize="12" Foreground="#5C5C66" Margin="0,14,0,0" HorizontalAlignment="Center"/>
</StackPanel>
"@
        Add-DiagContent $box $el
    }
}

# Thèmes du diagnostic dépliés ou repliés : choix gardé pour le compte (ouverts par défaut).
$script:DiagThemesOpen = "$((Get-ItemProperty -LiteralPath 'HKCU:\Software\XPhare\Affichage' -ErrorAction SilentlyContinue).ThemesOuverts)" -ne '0'
function Set-DiagThemesOpen([bool]$On) {
    $script:DiagThemesOpen = $On
    try {
        $key = 'HKCU:\Software\XPhare\Affichage'
        if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -LiteralPath $key -Name ThemesOuverts -Value ([int]$On) -Type DWord -ErrorAction Stop
    }
    catch { Write-Log "Affichage des thèmes non enregistré (gardé pour cette fenêtre) : $($_.Exception.Message)" 'WARN' }
    $script:DiagQuiet = $true
    try { Update-DiagBar } finally { $script:DiagQuiet = $false }
}

# Outils de la barre, rangés en trois menus : @(icône, libellé, explication, action) par outil.
# Ceux qui demandent des résultats d'analyse n'apparaissent qu'une fois une analyse faite.
function Get-DiagToolMenus {
    $has = [bool]$script:DiagResults.Count
    $last = Get-LatestSnapshotFile
    $sched = @(if (-not $AuditMode) { Get-SchedulableFixes })
    $end = @(
        , @('E8C7', $(if ($script:TicketNumber) { "Ticket n° $($script:TicketNumber)" } else { 'N° de ticket…' }), 'N° du ticket ou de la demande, repris dans le rapport, l''export et le mail, avec la durée de l''intervention', { Set-TicketNumber })
        , @('E73E', 'Fin d''intervention', 'Vérifications à cocher avec le client, rapport (ticket, durée, vérifications), puis mail au client', { [void](Invoke-EndOfIntervention) }))
    if ($has) {
        $end += , @('E8A5', 'Rapport pour le client', 'Page imprimable (Imprimer > PDF) : problème signalé, santé avant / après, ce qui a été fait, reste à surveiller, détail des analyses', { [void](Export-DiagReport) })
        $end += , @('E715', 'Envoyer le rapport par mail', 'Rapport pour le client joint à un brouillon Outlook (relu puis envoyé par vous) ; sans Outlook, messagerie par défaut', { $f = Export-DiagReport -NoOpen; if ($f) { Send-ReportMail $f } })
    }
    $end += , @('E77B', 'Page pour le client', 'Page simple, sans jargon, à montrer ou imprimer pour l''utilisateur : ce qui a été fait, ce qu''il reste à prévoir, conseils', { [void](Export-ClientHandover) })
    $end += , @('E9F9', 'Journal des actions (preuve)', 'Tout ce que l''outil a fait sur ce poste pendant l''intervention, horodaté, en page imprimable et CSV, avec son empreinte SHA-256 (preuve en cas de litige ou pour l''assurance)', { [void](Export-ActionJournal) })
    $end += , @('E7EE', 'Inventaire du poste', 'Matériel, n° de série et garantie, logiciels installés et mises à jour disponibles (winget), en page imprimable et CSV', { [void](Export-PosteInventory) })
    if ($has) { $end += , @('E74E', 'Exporter le diagnostic (JSON)', 'Résultats des analyses dans un fichier JSON (dossier des journaux, et dossier commun s''il est réglé), à joindre à un ticket ou à rassembler pour le parc', { [void](Export-DiagJson) }) }
    if ($script:GlpiUrl) { $end += , @('E898', 'Envoyer dans GLPI', "Ajoute la fiche de l'intervention en suivi du ticket GLPI et y joint le rapport (PDF) : $($script:GlpiUrl)", { Invoke-GlpiSend }) }

    $fix = @(
        , @('E9D9', 'Procédures d''intervention', 'Listes guidées : nouveau poste, PC lent, départ d''un salarié, après une attaque, revente ; étapes automatiques lancées par l''outil, le reste à cocher, tout noté dans la fiche', { Select-InterventionProcedure })
        , @('E90F', 'Scénarios de réparation', 'Plusieurs corrections enchaînées dans l''ordre (réseau complet, Windows Update en profondeur…), arrêt au premier échec', { Select-DiagScenario })
        , @('E8FD', 'Guides pas-à-pas', 'Étapes à cocher pour ce qui ne se corrige pas tout seul (imprimante réseau, profil Outlook…), notées dans la fiche', { Select-DiagGuide }))
    if ($sched.Count) { $fix += , @('E823', "Au prochain démarrage · $($sched.Count) correction(s)", 'Corrections administrateur lancées par Windows au prochain démarrage (compte système), pour ce qui demande un redémarrage ou ne peut pas se faire pendant que le client travaille', { Invoke-ScheduleFixes }) }
    $fix += , @('E722', 'Photo du système', 'Relève services, démarrage, pilotes, logiciels, tâches et réglages réseau, pour comparer après les corrections ou à la visite suivante', { [void](Save-SystemSnapshot) })
    if ($last) { $fix += , @('E8F1', ('Comparer à la photo du {0:dd/MM HH:mm}' -f $last.LastWriteTime), 'Ce qui a changé sur le poste depuis la dernière photo (journal et rapport pour le client)', { Compare-WithSnapshot }) }
    $fix += , @('E72E', 'Audit de sécurité (ANSSI / NIS2)', 'Mesures du guide d''hygiène de l''ANSSI vérifiées sur ce poste (lecture seule) et questions d''organisation au client : taux de conformité et plan d''action par priorité, en page imprimable et PDF', { [void](Export-SecurityAudit) })
    $fix += , @('E703', 'Prise en main à distance', $(if ($script:RemoteToolSetting) { "Lance $($script:RemoteToolSetting) (réglé dans le catalogue)" } else { 'Lance l''Assistance rapide de Windows (autre outil : Réglage;PriseEnMain;… du catalogue)' }), { Start-RemoteSupport })

    $cat = @(
        , @('E80F', 'Parc de postes', 'Tableau de tous les diagnostics exportés d''un dossier : postes les plus fragiles, problèmes les plus fréquents', { Show-ParcReport })
        , @('E9D5', 'Tester une règle', 'Essayer une ligne Contrôle du catalogue sur ce poste avant de l''écrire dans le fichier', { Test-CatalogRule })
        , @('E70F', 'Modifier le catalogue', 'Éditeur du catalogue : lignes vérifiées une à une, commentaires gardés, règles suggérées par l''expérience de l''équipe', { Show-CatalogEditor }))

    [ordered]@{
        'Fin d''intervention' = @{ Glyph = 'E73E'; Items = $end }
        'Dépannage'           = @{ Glyph = 'E90F'; Items = $fix }
        'Catalogue et parc'   = @{ Glyph = 'E80F'; Items = $cat }
    }
}

# Bouton qui ouvre la liste de ses outils sous lui (menu construit au clic : libellés à jour).
function New-DiagMenuButton([string]$Name, [string]$Glyph) {
    $b = New-IconButton $Glyph "$Name  ▾" 'XGhost' 's'
    $b.Tag = $Name
    $b.Add_Click({
        param($s)
        $menu = New-Object Windows.Controls.ContextMenu
        foreach ($t in (Get-DiagToolMenus)[$s.Tag].Items) {
            $mi = New-Object Windows.Controls.MenuItem
            $mi.Header = $t[1]; $mi.ToolTip = $t[2]; $mi.Tag = $t[3]
            $ic = New-Object Windows.Controls.TextBlock
            $ic.Text = ConvertTo-Glyph $t[0]; $ic.FontFamily = $IconFont; $ic.FontSize = 12
            $mi.Icon = $ic
            $mi.Add_Click({ param($x) if (-not (Test-DiagBusyNotice)) { & $x.Tag } })
            [void]$menu.Items.Add($mi)
        }
        $menu.PlacementTarget = $s
        $menu.Placement = 'Bottom'
        $menu.IsOpen = $true
    })
    $b
}

# Barre du diagnostic : ce que dit le client, puis une ligne d'actions (tout analyser, thèmes repliables, trois menus
# d'outils) ; « Tout corriger » est dans le bloc « À traiter », au-dessus des points qu'il corrige.
function Update-DiagBar {
    $box = $script:DiagBoxes['::bar']
    $box.Children.Clear()
    $Add = { param($e) [void]$box.Children.Add($e) }
    $caption = { param($text) $c = New-Object Windows.Controls.TextBlock; $c.Text = $text; $c.FontFamily = 'Consolas'; $c.FontSize = 10; $c.FontWeight = 'Bold'; $c.Foreground = Get-Brush '#0067C0'; $c.Margin = New-Object Windows.Thickness 0, 2, 0, 8; $c }
    & $Add (& $caption 'CE QUE DIT LE CLIENT')
    $sym = New-Object Windows.Controls.WrapPanel
    $sym.Margin = New-Object Windows.Thickness 0, 0, 0, 8
    for ($i = 0; $i -lt $DiagSymptoms.Count; $i++) {
        $s = $DiagSymptoms[$i]
        $b = New-IconButton $s.Glyph $s.Label 'XGhost' 'm'
        $b.ToolTip = "Analyse : $(($s.Keys | ForEach-Object { $DiagThemes[$_].Label }) -join ', '), puis regroupe les causes probables en tête."
        $b.Tag = $i
        if ($script:DiagSymptom -eq $s) { $b.BorderBrush = Get-Brush '#0067C0' }
        $b.Add_Click({ param($x) Invoke-DiagSymptom $x.Tag })
        [void]$sym.Children.Add($b)
    }
    & $Add $sym

    $bar = New-Object Windows.Controls.WrapPanel
    $bar.Margin = New-Object Windows.Thickness 0, 0, 0, 6
    $all = New-IconButton 'E9D9' 'TOUT ANALYSER' 'XPrimary' 'm'
    $all.ToolTip = 'Analyse les thèmes l''un après l''autre (environ une minute et demie), sauf « Réseau du client », lancé à part avec l''accord du client'
    $all.Add_Click({ foreach ($k in @($DiagThemes.Keys | Where-Object { -not $DiagThemes[$_].Manual })) { Invoke-DiagTheme $k } })
    [void]$bar.Children.Add($all)
    # Thèmes repliés : l'analyse en cours et la file restent lisibles sur le bouton.
    $busy = if ($DiagThemes.Contains("$script:DiagBusy")) { " · en cours : $($DiagThemes[$script:DiagBusy].Label)" } else { '' }
    $wait = @($script:DiagThemeQueue).Count
    $tg = New-IconButton $(if ($script:DiagThemesOpen) { 'E70E' } else { 'E70D' }) "Par thème · $($DiagThemes.Count)$busy$(if ($wait) { " · $wait en attente" })" 'XGhost' 'm'
    $tg.ToolTip = if ($script:DiagThemesOpen) { 'Replier les thèmes (choix gardé au prochain lancement)' } else { 'Afficher les thèmes pour en analyser un seul (choix gardé au prochain lancement)' }
    if ($busy -or $wait) { $tg.BorderBrush = Get-Brush '#4DA3FF' }
    $tg.Add_Click({ Set-DiagThemesOpen (-not $script:DiagThemesOpen) })
    [void]$bar.Children.Add($tg)
    $menus = Get-DiagToolMenus
    foreach ($n in @($menus.Keys)) {
        $label = if ($n -eq 'Fin d''intervention' -and $script:TicketNumber) { "$n · ticket $($script:TicketNumber)" } else { $n }
        $mb = New-DiagMenuButton $n $menus[$n].Glyph
        $mb.FindName('Label').Text = "$label  ▾"
        $mb.ToolTip = ($menus[$n].Items | ForEach-Object { $_[1] }) -join ' · '
        $mb.Margin = New-Object Windows.Thickness 0, 0, 8, 8
        $mb.VerticalAlignment = 'Center'
        [void]$bar.Children.Add($mb)
    }
    # Annulation et session administrateur : visibles seulement quand elles existent (à ne pas manquer).
    $undo = @(Get-UndoEntries | Select-Object -First 1)
    if ($undo.Count) {
        $u = New-IconButton 'E7A7' "Annuler : $($undo[0].Label)" 'XGhost' 's'
        $u.ToolTip = 'Remet les réglages relevés juste avant cette correction ({0:dd/MM à HH:mm}), ou ouvre la Restauration du système' -f $undo[0].Date
        $u.VerticalAlignment = 'Center'
        $u.Add_Click({ Invoke-DiagUndo })
        [void]$bar.Children.Add($u)
    }
    if ($AdminAgent.Pipe -and -not $IsAdmin) {
        $ag = New-IconButton 'E72E' 'Fermer la session administrateur' 'XGhost' 's'
        $ag.ToolTip = "Session administrateur ouverte à $('{0:HH:mm}' -f $AdminAgent.Started) : les corrections ne redemandent pas d'autorisation. La fermer : une autorisation sera demandée à chaque correction (elle se ferme aussi avec XPhare)."
        $ag.VerticalAlignment = 'Center'
        $ag.Add_Click({ Stop-AdminAgent; Update-DiagView '' })
        [void]$bar.Children.Add($ag)
    }
    & $Add $bar

    if (-not $script:DiagThemesOpen) { return }
    $th = New-Object Windows.Controls.WrapPanel
    $th.Margin = New-Object Windows.Thickness 0, 0, 0, 6
    foreach ($k in $DiagThemes.Keys) {
        $t = $DiagThemes[$k]
        # Thème en cours d'analyse ou en attente : marqué sur son bouton (le bouton reste actif).
        $state = if ($script:DiagBusy -eq $k) { ' · en cours…' } elseif ($script:DiagThemeQueue -contains $k) { ' · en attente' } else { '' }
        $b = New-IconButton $t.Glyph "$($t.Label)$state" 'XGhost' 'm'
        $b.ToolTip = $t.Hint
        $b.Tag = $k
        if ($state) { $b.BorderBrush = Get-Brush '#4DA3FF' }
        $b.Add_Click({ param($s) Invoke-DiagTheme $s.Tag })
        [void]$th.Children.Add($b)
    }
    & $Add $th
}

# Zone « Décrire le problème » : texte libre ou code d'erreur, Entrée pour chercher.
function New-DiagSearchBox {
    $box = $script:DiagBoxes['::search']
    $box.Children.Clear()
    $el = New-Xaml @"
<StackPanel XMLNS Margin="0,0,0,10">
  <TextBlock Text="DÉCRIRE LE PROBLÈME" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" Margin="0,2,0,8"/>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <Grid>
      <TextBox Name="Q" Background="#0A0A0C" Foreground="#F4F4F6" BorderBrush="#24242A" FontSize="13" Padding="10,7" CaretBrush="#F4F4F6" VerticalContentAlignment="Center"
               ToolTip="Ce que dit le client (« Outlook redemande le mot de passe ») ou un code d'erreur (0x80070643, erreur 1603) : symptômes, thèmes et corrections proches"/>
      <TextBlock Name="Hint" Text="Ce que dit le client, ou un code d'erreur (ex. 0x80070643)…" FontSize="13" Foreground="#5C5C66" Margin="13,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
    </Grid>
    <Button Name="Go" Grid.Column="1" Style="{DynamicResource XPrimary}" Padding="14,7" FontSize="11.5" Margin="8,0,0,0">
      <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE721;" FontFamily="$IconFont" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="CHERCHER" VerticalAlignment="Center"/></StackPanel>
    </Button>
  </Grid>
</StackPanel>
"@
    $q = $el.FindName('Q'); $hint = $el.FindName('Hint')
    $script:DiagSearchInput = $q
    $q.Text = $script:DiagQuery
    $hint.Visibility = if ($q.Text) { 'Collapsed' } else { 'Visible' }
    $q.Tag = $hint
    $q.Add_TextChanged({ param($s) $s.Tag.Visibility = if ($s.Text) { 'Collapsed' } else { 'Visible' } })
    $q.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-DiagSearch $s.Text } })
    $go = $el.FindName('Go'); $go.Tag = $q
    $go.Add_Click({ param($s) Invoke-DiagSearch $s.Tag.Text })
    [void]$box.Children.Add($el)
}

function Update-DiagSearchResults {
    $box = $script:DiagBoxes['::found']
    if (-not $box) { return }
    $box.Children.Clear()
    if (-not $script:DiagQuery) { return }
    $script:EntranceIndex = 0
    Add-DiagContent $box (New-SectionHeader '··' "Recherche · « $($script:DiagQuery) »" 'E721')
    if (-not $script:DiagFound.Count) {
        Add-DiagContent $box (New-CheckRow ([pscustomobject]@{ Label = 'Aucun résultat'; State = 'warn'; Detail = 'Essayer d''autres mots (ce que voit le client), un code d''erreur, ou choisir un symptôme ci-dessous.' }))
        return
    }
    foreach ($r in $script:DiagFound) {
        $row = New-Xaml @"
<Border XMLNS Margin="0,0,12,8" Padding="14,10" CornerRadius="8" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <!-- Boutons sous le texte : dans une colonne à part, plusieurs boutons prenaient toute la largeur et écrasaient le texte. -->
  <StackPanel>
    <TextBlock Name="L" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6" TextWrapping="Wrap"/>
    <TextBlock Name="D" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94" Margin="0,3,0,0" TextWrapping="Wrap"/>
    <WrapPanel Name="A" Margin="0,8,0,0"/>
  </StackPanel>
</Border>
"@
        $row.FindName('L').Text = $r.Label
        $row.FindName('D').Text = "$($r.Detail)"
        foreach ($a in $r.Actions) {
            $b = New-IconButton $(switch ($a.Kind) { 'Fix' { 'E90F' } 'Web' { 'E774' } default { 'E9D9' } }) $a.Text 'XGhost' 's'
            if ($a.Kind -eq 'Fix') { $b.ToolTip = $DiagFixes[$a.Key].Help }
            $b.Tag = $a
            if ($a.Kind -eq 'Fix') { Add-FixPreviewMenu $b }
            $b.Add_Click({ param($s) Invoke-SearchAction $s.Tag })
            [void]$row.FindName('A').Children.Add($b)
        }
        Add-DiagContent $box $row
    }
}

# Export des résultats (inspiré des collecteurs TSSv2 / TechSup) : un JSON lisible par un outil de ticket ou un script.
function Export-DiagJson {
    $sante = Measure-DiagProgress $script:DiagFirst $script:DiagResults
    $data = [ordered]@{
        Outil = "XPhare $ToolVersion"; Poste = $env:COMPUTERNAME; Client = "$(@((Get-CatalogContext).Domains) | Select-Object -First 1)"; Date = (Get-Date).ToString('s'); Windows = (Get-PosteContext).Os; Modele = (Get-PosteContext).Model
        Score = $sante.Now; ScoreDebut = $sante.First; Probleme = Get-DiagProblemText
        Ticket = $script:TicketNumber; Debut = $script:DiagSessionStart.ToString('s'); Duree = Format-InterventionDuration $script:DiagSessionStart (Get-Date)
        Verifications = @($script:EndChecks | ForEach-Object { [ordered]@{ Texte = $_.Text; Fait = [bool]$_.Done } })
        Themes = @(foreach ($k in $script:DiagResults.Keys) {
            $res = $script:DiagResults[$k]
            [ordered]@{ Cle = $k; Libelle = $res.Label; Heure = $res.Time.ToString('s')
                        Points = @($res.Rows | ForEach-Object { [ordered]@{ Id = Get-DiagRowId $_; Libelle = $_.Label; Etat = $_.State; Detail = $_.Detail; Correction = $_.Fix
                                                                  Solution = $(if ($_.State -ne 'ok') { (Get-RowSolution $_ $k).Kind } else { '' }) } }) }
        })
    }
    $file = Join-Path $LogDir ('Diagnostic_{0}_{1:yyyyMMdd_HHmm}.json' -f $env:COMPUTERNAME, (Get-Date))
    try {
        [IO.File]::WriteAllText($file, ($data | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding $false))
        Write-Log "Diagnostic exporté : $file"
        # Dossier commun (Réglage;Partage) : rassemble les diagnostics de tous les postes pour le tableau du parc.
        $shared = Get-SharedFile (Split-Path -Leaf $file) 'Diagnostics'
        if ($shared) { try { Copy-Item -LiteralPath $file -Destination $shared -Force -ErrorAction Stop; Write-Log "  Copié dans le dossier commun : $shared" } catch { Write-Log "  Non copié dans le dossier commun : $($_.Exception.Message)" 'WARN' } }
        Show-Toast "Diagnostic exporté : $(Split-Path -Leaf $file)"
        if (-not $script:TroubleQuiet) { Start-Process explorer.exe "/select,`"$file`"" }
        $file
    }
    catch { Write-Log "Export du diagnostic impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Export impossible (voir le journal)' 'err' }
}

# Causes probables du symptôme choisi : points à voir de ses thèmes, erreurs d'abord, puis la piste suivante.
function Update-DiagCauses {
    $box = $script:DiagBoxes['::causes']
    $box.Children.Clear()
    $s = $script:DiagSymptom
    if (-not $s) { return }
    $pending = @($s.Keys | Where-Object { $script:DiagBusy -eq $_ -or -not $script:DiagResults.Contains($_) })
    $found = @(@(foreach ($k in $s.Keys) { if ($script:DiagResults.Contains($k)) { foreach ($r in $script:DiagResults[$k].Rows | Where-Object State -ne 'ok') {
        $c = $r.PSObject.Copy(); $c | Add-Member -NotePropertyName Display -NotePropertyValue "$($DiagThemes[$k].Label) · $($r.Label)" -Force
        $c | Add-Member -NotePropertyName Theme -NotePropertyValue $k -Force; $c } } }) |
        Sort-Object @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } })
    Add-DiagContent $box (New-SectionHeader '00' "Causes probables · $($s.Label)$(if ($pending.Count) { ' · analyse en cours…' })" $s.Glyph)
    foreach ($r in $found) { Add-DiagContent $box (New-CheckRow $r $r.Theme) }
    if (-not $pending.Count) {
        if (-not $found.Count) { Add-DiagContent $box (New-CheckRow ([pscustomobject]@{ Label = 'Aucune anomalie trouvée'; State = 'ok'; Detail = "Thèmes analysés : $(($s.Keys | ForEach-Object { $DiagThemes[$_].Label }) -join ', ')" })) }
        Add-DiagContent $box (New-CheckRow ([pscustomobject]@{ Label = 'Piste suivante'; State = 'ok'; Detail = $s.Hint }))
    }
}

# Bloc d'un thème (ou d'une mesure : Monitor, Recorder). Numéro fixe : ordre des thèmes.
function Update-DiagSection([string]$Key, [switch]$Keep) {
    $box = $script:DiagBoxes[$Key]
    if (-not $box) { return }
    $box.Children.Clear()
    $res = $script:DiagResults[$Key]
    $num = '{0:00}' -f ([array]::IndexOf(@(@($DiagThemes.Keys) + @('Monitor', 'Recorder')), $Key) + 1)
    if (-not $DiagThemes.Contains($Key)) {
        if (-not $res) { return }
        Add-DiagContent $box (New-SectionHeader $num ('{0} · {1:HH:mm}' -f $res.Label, $res.Time) 'E9D9')
        foreach ($r in $res.Rows) { Add-DiagContent $box (New-CheckRow $r) }
        return
    }
    $t = $DiagThemes[$Key]
    if (-not $res -and $script:DiagBusy -ne $Key) { return }
    $label = if ($script:DiagBusy -eq $Key -and -not $res) { "$($t.Label) · analyse en cours…" }
             else { $w = @($res.Rows | Where-Object State -ne 'ok').Count; '{0} · {1} · {2:HH:mm}{3}' -f $t.Label, $(if ($w) { "$w à voir" } else { 'rien à signaler' }), $res.Time, $(if ($script:DiagBusy -eq $Key) { ' · nouvelle analyse…' } elseif ($script:DiagThemeQueue -contains $Key) { ' · nouvelle analyse en attente' }) }
    Add-DiagContent $box (New-SectionHeader $num $label $t.Glyph)
    $tools = New-Object Windows.Controls.WrapPanel
    $tools.Margin = New-Object Windows.Thickness 0, 0, 0, 4
    foreach ($tool in $t.Tools) {
        $b = New-IconButton $tool[0] $tool[1] 'XGhost' 's'
        $b.Tag = $tool[2]
        $b.Add_Click({ param($s) try { & $s.Tag } catch { Show-Toast "Ouverture impossible : $($_.Exception.Message)" 'warn' } })
        [void]$tools.Children.Add($b)
    }
    # Guides pas-à-pas rattachés à ce thème.
    foreach ($g in @($DiagGuides | Where-Object { $_.ThemeKey -eq $Key })) {
        $b = New-IconButton 'E8FD' "Guide : $($g.Title)" 'XGhost' 's'
        $b.ToolTip = ($g.Steps | ForEach-Object { "•  $_" }) -join "`n"
        $b.Tag = $g.Id
        $b.Add_Click({ param($s) Show-DiagGuide $s.Tag })
        [void]$tools.Children.Add($b)
    }
    # Tout corriger dans ce thème (une seule question).
    $bulk = @(if ($res -and $script:DiagBusy -ne $Key) { Get-BulkFixList $Key })
    if ($bulk.Count) {
        $b = New-IconButton 'E945' "Corriger ce thème · $($bulk.Count) correction(s)" 'XGhost' 's'
        $b.ToolTip = "Corrections des points à voir de « $($t.Label) », cochées en une fois puis lancées dans la file"
        $b.Tag = $Key
        $b.Add_Click({ param($s) Invoke-DiagFixAll $s.Tag })
        [void]$tools.Children.Insert(0, $b)
    }
    Add-DiagContent $box $tools
    if ($script:DiagBusy -eq $Key -and -not $res) {
        $wait = New-Object Windows.Controls.TextBlock
        $wait.Text = "Analyse en cours : $($t.Hint.ToLower())…"
        $wait.FontFamily = 'Consolas'; $wait.FontSize = 11; $wait.Foreground = Get-Brush '#7A7A84'; $wait.TextWrapping = 'Wrap'; $wait.Margin = New-Object Windows.Thickness 2, 4, 0, 10
        Add-DiagContent $box $wait
        Add-DiagContent $box (New-Skeleton 3)
        return
    }
    # Un même logiciel signalé plusieurs fois : une seule carte, chaque correction une fois.
    # Filtre « Masquer les points OK » (bloc À traiter) : seuls les points en défaut restent.
    $rows = @(if ($script:DiagHideOk) { $res.Rows | Where-Object { $_.State -ne 'ok' } } else { $res.Rows })
    if (-not $rows.Count) { return }
    foreach ($g in (Get-DiagRowGroups $rows)) {
        if ($g.Rows.Count -gt 1) { Add-DiagContent $box (New-CheckGroupRow $g $Key) } else { Add-DiagContent $box (New-CheckRow $g.Rows[0] $Key) }
    }
}

# Règles d'alerte évaluées sur le poste : une ligne par règle déclenchée (Label, State, Detail).
function Get-PosteAlerts {
    # Lecture rapide partagée (Get-InstalledApps) ; composants cachés de Windows exclus, comme avant.
    $names = @(Get-InstalledApps | Where-Object { -not $_.System } | ForEach-Object { "$($_.Name)".Trim() } | Sort-Object -Unique)
    $services = $null
    foreach ($k in $AlertRules.Keys) {
        $msg, $level = $AlertRules[$k]
        $kind, $pattern = $k -split '\s*:\s*', 2
        $detail = switch -Regex ($kind) {
            '^pr' { $hit = @($names | Where-Object { $_ -like $pattern }); if ($hit.Count) { "Installé : $(($hit | Select-Object -First 3) -join ', ')" } }
            '^ab' { if (-not @($names | Where-Object { $_ -like $pattern }).Count) { "Aucun logiciel « $pattern » installé sur le poste" } }
            '^se' {
                if ($null -eq $services) { $services = @(Get-Service -ErrorAction SilentlyContinue) }
                $svc = @($services | Where-Object { $_.Name -like $pattern -or $_.DisplayName -like $pattern })
                if (-not $svc.Count) { "Service « $pattern » introuvable" }
                elseif (-not @($svc | Where-Object { "$($_.Status)" -eq 'Running' }).Count) { "Service « $($svc[0].DisplayName) » arrêté" }
            }
        }
        if ($detail) { [pscustomobject]@{ Label = $msg; State = $level; Detail = $detail; Fix = $null } }
    }
}

# Indicateur d'alertes de la barre du haut (caché sans alerte). Les alertes nouvelles ou changées vont au journal.
function Update-Alerts {
    $script:Alerts = @(Get-PosteAlerts)
    $n = $script:Alerts.Count
    $key = ($script:Alerts | ForEach-Object Label) -join '|'
    if ($key -ne $script:AlertsKey) {
        $script:AlertsKey = $key
        foreach ($a in $script:Alerts) { Write-Log "Alerte : $($a.Label) · $($a.Detail)" 'WARN' }
    }
    $AlertIcon.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
    if (-not $n) { $BtnAlerts.Visibility = 'Collapsed'; return }
    $err = @($script:Alerts | Where-Object State -eq 'err').Count
    $AlertsText.Text = "$n ALERTE$(if ($n -gt 1) { 'S' })"
    $BtnAlerts.Foreground = Get-Brush $(if ($err) { '#FF6A60' } else { '#E3A008' })
    $BtnAlerts.BorderBrush = Get-Brush $(if ($err) { '#8A0E0A' } else { '#5A4310' })
    $BtnAlerts.ToolTip = (($script:Alerts | ForEach-Object { "•  $($_.Label)" }) -join "`n") + "`n`nCliquer pour ouvrir le contrôle du poste."
    $BtnAlerts.Visibility = 'Visible'
    # L'icône « respire » tant qu'une alerte est là (petite zone : coût négligeable).
    if (-not $LightMode) {
        $pulse = New-Animation 1 0.3 900
        $pulse.AutoReverse = $true
        $pulse.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $AlertIcon.BeginAnimation([Windows.UIElement]::OpacityProperty, $pulse)
    }
}

# Score de santé du poste : 100, moins 4 par point à vérifier et 12 par erreur (0 au plus bas).
# Les points du catalogue au niveau « Info » ($ScoreExempt) sont affichés mais ne comptent pas.
$ScorePenalty = @{ warn = 4; err = 12 }
# Raw : libellé d'origine quand Label a été préfixé (ex. « Thème · point »).
function Test-ScoreExempt($Check) {
    $name = if ($Check.Raw) { "$($Check.Raw)" } else { "$($Check.Label)" }
    [bool]($name -and $ScoreExempt -and $ScoreExempt.Contains($name))
}
function Get-ScoredChecks($Checks) {
    # Un même point vu par deux thèmes (même libellé, ex. plantages d'un logiciel) ne compte qu'une fois, au plus grave.
    @($Checks | Where-Object { $_ -and $ScorePenalty.ContainsKey("$($_.State)") -and -not (Test-ScoreExempt $_) } | Group-Object { "$($_.Label)" } |
        ForEach-Object { $_.Group | Sort-Object { $ScorePenalty["$($_.State)"] } -Descending | Select-Object -First 1 })
}
# Total des pénalités (−4 par point à vérifier, −12 par erreur).
function Get-HealthPenalty($Checks) {
    $lost = 0
    foreach ($c in (Get-ScoredChecks $Checks)) { $lost += $ScorePenalty["$($c.State)"] }
    $lost
}
# Score = 100 × e^(−pénalités / 100) : proche de « 100 − pénalités » pour un poste presque sain (−12 → 89), mais
# jamais bloqué à 0 sur un poste très chargé (49 points → 13) : chaque point réglé fait remonter le score.
function Get-HealthScore($Checks) {
    [int][math]::Round(100 * [math]::Exp(-(Get-HealthPenalty $Checks) / 100))
}

