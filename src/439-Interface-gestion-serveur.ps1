#region Interface : vues GÉRER du serveur
# Gestion au quotidien (sessions, partages, clichés instantanés, impression, annuaire, DHCP et DNS, machines virtuelles).
# Définitions dans $ManageViews (modules 078 et 079) : Label, Title / Sub (titre de la vue), Intro, Glyph, Order,
# Available (bloc rapide : le rôle est-il là ?), Read (fonction lue en arrière-plan), Functions (fonctions dont elle a
# besoin dans le fil), Build (fonction : données -> sections), Tools (consoles proposées, noms de fichiers).
# Section : @{ Header; Note; Empty; Rows; Actions }. Ligne : @{ Title; Detail; State; Search; Actions }.
# Action : @{ Label; Name; Data; Do; Prepare; Confirm; Confirm2; Direct }.
#   Prepare (param $d) : questions avant l'action (renvoie les données complétées, ou $null pour abandonner).
#   Confirm / Confirm2 : texte, ou bloc (param $d) qui le renvoie ; une action qui touche les utilisateurs en a toujours un.
#   Do (param $d) : exécuté dans la file des actions (suivi, journal, compte rendu de la séance), puis la vue est relue.
#   Direct : exécuté tout de suite, hors file (ouvrir un dossier, une console).
$ManageRowLimit = 250   # lignes affichées par section (au-delà : filtrer)

# Vues disponibles sur ce serveur, dans l'ordre de l'arborescence (évalué une fois : services et modules présents).
function Get-ManageViewKeys {
    if ($null -eq $script:ManageKeys) {
        $script:ManageKeys = @($ManageViews.Keys | Sort-Object { $ManageViews[$_].Order } | Where-Object {
            try { [bool](& $ManageViews[$_].Available) } catch { $false } })
    }
    $script:ManageKeys
}

# Script lancé en administrateur pour une action ; échec : exception avec la raison donnée par Windows.
function Invoke-ManageScript([string]$Script, [string]$What) {
    $code = Invoke-Elevated $Script -Plan $What
    if ($code -ne 0) { throw "échec$(if ($script:ElevatedError) { " : $($script:ElevatedError)" } else { " (code $code)" })" }
}

function Get-ManageText($Value, $Data) { if ($Value -is [scriptblock]) { & $Value $Data } else { $Value } }

function Invoke-ManageAction($Action) {
    if ((Test-AuditBlocked $Action.Name) -or (Test-RunBusy)) { return }
    $d = $Action.Data
    if ($Action.Prepare) { $d = & $Action.Prepare $d; if ($null -eq $d) { return } }
    foreach ($c in $Action.Confirm, $Action.Confirm2) {
        $text = Get-ManageText $c $d
        if ($text -and (Show-XMessage $text "XPhare · $($Action.Name)" 'YesNo' 'Warning') -ne 'Yes') { Write-Log "Annulé : $($Action.Name)"; return }
    }
    if ($Action.Direct) {
        try { & $Action.Do $d } catch { Write-Log "$($Action.Name) : $($_.Exception.Message)" 'WARN'; Show-Toast "$($Action.Name) : impossible (voir le journal)" 'err' }
        return
    }
    Invoke-QueuedAction $Action.Name {
        param($j)
        try { & $j.Do $j.Data } finally { Request-ManageRefresh $j.Key }
    } @{ Do = $Action.Do; Data = $d; Key = $script:ManageKey }
}

# Vue relue après une action, si elle est toujours affichée (filtre gardé).
function Request-ManageRefresh([string]$Key) {
    # Pas de GetNewClosure : dans une fermeture, $script: ne désigne plus le script (la vue ne serait jamais relue).
    $script:ManageRefreshKey = $Key
    [void]$Window.Dispatcher.BeginInvoke([Action] { $k = $script:ManageRefreshKey; if ($script:View -eq 'Manage' -and $script:ManageKey -eq $k) { Show-ManageView $k -Refresh } }, [Windows.Threading.DispatcherPriority]::Background)
}

function New-ManageRow($Row) {
    $b = New-Object Windows.Controls.Border
    $b.Background = Get-Brush '#131316'; $b.BorderBrush = Get-Brush '#24242A'; $b.BorderThickness = '1'; $b.CornerRadius = '6'
    $b.Padding = '12,8'; $b.Margin = '0,0,12,6'
    $g = New-Object Windows.Controls.Grid
    foreach ($w in 'Auto', '*', 'Auto') { $c = New-Object Windows.Controls.ColumnDefinition; $c.Width = $w; [void]$g.ColumnDefinitions.Add($c) }
    $dot = New-Object Windows.Shapes.Ellipse
    $dot.Width = 8; $dot.Height = 8; $dot.Margin = '0,5,10,0'; $dot.VerticalAlignment = 'Top'
    $dot.Fill = Get-Brush $ServerStateColors["$(if ($Row.State) { $Row.State } else { 'info' })"]
    $txt = New-Object Windows.Controls.StackPanel
    [Windows.Controls.Grid]::SetColumn($txt, 1)
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = "$($Row.Title)"; $t.FontSize = 13; $t.FontWeight = 'SemiBold'; $t.Foreground = Get-Brush '#F4F4F6'; $t.TextTrimming = 'CharacterEllipsis'
    [void]$txt.Children.Add($t)
    if ($Row.Detail) {
        $d = New-Object Windows.Controls.TextBlock
        $d.Text = "$($Row.Detail)"; $d.FontSize = 11.5; $d.Foreground = Get-Brush '#9A9AA3'; $d.TextWrapping = 'Wrap'; $d.Margin = '0,2,0,0'
        [void]$txt.Children.Add($d)
    }
    $btns = New-Object Windows.Controls.WrapPanel
    $btns.VerticalAlignment = 'Center'; $btns.Margin = '10,0,0,0'
    [Windows.Controls.Grid]::SetColumn($btns, 2)
    foreach ($a in @($Row.Actions | Where-Object { $_ })) { [void]$btns.Children.Add((New-ManageButton $a)) }
    [void]$g.Children.Add($dot); [void]$g.Children.Add($txt); [void]$g.Children.Add($btns)
    $b.Child = $g
    $b
}

function New-ManageButton($Action) {
    $act = $Action
    $btn = New-ServerButton $act.Label { Invoke-ManageAction $act }.GetNewClosure()
    $btn.Margin = '0,2,6,2'
    $btn
}

# Sections dessinées dans $Box ; lignes gardées avec leur texte de recherche pour le filtre.
function Show-ManageSections($Box, $Sections) {
    $Box.Children.Clear()
    $script:ManageRows = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($s in @($Sections | Where-Object { $_ })) {
        $n++
        $head = New-Object Windows.Controls.DockPanel
        $head.Margin = '0,14,12,8'
        $acts = New-Object Windows.Controls.WrapPanel
        [Windows.Controls.DockPanel]::SetDock($acts, 'Right')
        foreach ($a in @($s.Actions | Where-Object { $_ })) { [void]$acts.Children.Add((New-ManageButton $a)) }
        [void]$head.Children.Add($acts)
        $h = New-ServerText "$($s.Header)" '#6A6A74' 10
        $h.FontFamily = 'Consolas'; $h.FontWeight = 'Bold'; $h.Margin = '2,0,0,0'; $h.VerticalAlignment = 'Center'
        [void]$head.Children.Add($h)
        [void]$Box.Children.Add($head)
        if ($s.Note) { [void]$Box.Children.Add((New-ServerText "$($s.Note)" '#9A9AA3' 11.5)) }
        $rows = @($s.Rows | Where-Object { $_ })
        if (-not $rows.Count -and $s.Note) { [void]$Box.Children.Add((New-ServerText 'Liste non lue en entier (voir ci-dessus) : relancer en administrateur pour la voir.' '#E3A008' 12)); continue }
        if (-not $rows.Count) { [void]$Box.Children.Add((New-ServerText $(if ($s.Empty) { "$($s.Empty)" } else { 'Rien à afficher.' }) '#7A7A84' 12)); continue }
        $rowsBox = New-Object Windows.Controls.StackPanel
        [void]$Box.Children.Add($rowsBox)
        [void]$script:ManageRows.Add(@{ Box = $rowsBox; Rows = @($rows | ForEach-Object { @{ Row = $_; Text = "$($_.Title) $($_.Detail) $($_.Search)" } }) })
    }
    if (-not $n) { [void]$Box.Children.Add((New-ServerText 'Rien à afficher.' '#7A7A84')) }
    Update-ManageFilter
}

# Lignes d'après le filtre, cherché dans toutes les lignes lues ; seules les $ManageRowLimit premières sont dessinées.
function Select-ManageRows($Rows, [string]$Query) {
    @($Rows | Where-Object { -not $Query -or $_.Text.IndexOf($Query, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
}

function Update-ManageFilter {
    $q = if ($script:ManageFind) { $script:ManageFind.Text.Trim() } else { '' }
    foreach ($sec in @($script:ManageRows)) {
        $sec.Box.Children.Clear()
        $match = @(Select-ManageRows $sec.Rows $q)
        foreach ($r in @($match | Select-Object -First $ManageRowLimit)) { [void]$sec.Box.Children.Add((New-ManageRow $r.Row)) }
        if (-not $match.Count) { [void]$sec.Box.Children.Add((New-ServerText 'Aucune ligne ne correspond au filtre.' '#7A7A84' 12)) }
        elseif ($match.Count -gt $ManageRowLimit) { [void]$sec.Box.Children.Add((New-ServerText "… et $($match.Count - $ManageRowLimit) autre(s) : préciser le filtre pour les trouver." '#E3A008' 11.5)) }
    }
}

# Filtre appliqué 300 ms après la dernière frappe (redessiner des centaines de lignes à chaque touche figerait la fenêtre).
function Request-ManageFilter {
    if (-not $script:ManageFilterTimer) {
        $script:ManageFilterTimer = New-Object Windows.Threading.DispatcherTimer
        $script:ManageFilterTimer.Interval = [timespan]::FromMilliseconds(300)
        $script:ManageFilterTimer.Add_Tick({ $script:ManageFilterTimer.Stop(); Update-ManageFilter })
    }
    $script:ManageFilterTimer.Stop(); $script:ManageFilterTimer.Start()
}

function New-ManageFilterBox([string]$Text) {
    $box = New-Xaml @"
<Border XMLNS Background="#17171B" BorderBrush="#3A3A42" BorderThickness="1" CornerRadius="6" Padding="8,6" Margin="0,0,12,4" MaxWidth="420" HorizontalAlignment="Left">
  <Grid>
    <TextBlock Name="Hint" Text="Filtrer (nom, poste, chemin, adresse…)" FontFamily="Consolas" FontSize="12" Foreground="#5C5C66" IsHitTestVisible="False"/>
    <TextBox Name="Find" Background="Transparent" BorderThickness="0" Foreground="#F4F4F6" CaretBrush="#0067C0" FontFamily="Consolas" FontSize="12"/>
  </Grid>
</Border>
"@
    $find = $box.FindName('Find')
    $find.Text = $Text
    $box.FindName('Hint').Visibility = if ($Text) { 'Collapsed' } else { 'Visible' }
    $find.Tag = $box.FindName('Hint')
    $find.Add_TextChanged({ param($s) $s.Tag.Visibility = if ($s.Text) { 'Collapsed' } else { 'Visible' }; Request-ManageFilter })
    $script:ManageFind = $find
    $box
}

function Show-ManageView([string]$Key, [switch]$Refresh) {
    $v = $ManageViews[$Key]
    if (-not $v) { return }
    $keep = if ($Refresh -and $script:ManageFind) { $script:ManageFind.Text } else { '' }
    $scroll = if ($Refresh) { $ContentScroll.VerticalOffset } else { 0 }
    $script:View = 'Manage'
    $script:ManageKey = $Key
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = "GÉRER · $($v.Label.ToUpper())"
    $TitleMain.Text = "$($v.Title), "
    $TitleSub.Text = "$($v.Sub)."
    $Subtitle.Text = "$env:COMPUTERNAME · $($v.Intro)"
    $ContentPanel.Children.Clear()
    if (-not $Refresh) { Start-TitleTransition }
    $top = New-Object Windows.Controls.WrapPanel
    [void]$top.Children.Add((New-ManageFilterBox $keep))
    [void]$top.Children.Add((New-ServerButton 'Actualiser' { Show-ManageView $script:ManageKey -Refresh }))
    foreach ($c in @(Get-ServerConsoles | Where-Object { (Split-Path $_.Path -Leaf) -in @($v.Tools) })) {
        $path = $c.Path; $label = $c.Label
        [void]$top.Children.Add((New-ServerButton $label { try { Start-Process -FilePath $path -ErrorAction Stop } catch { Show-Toast "$label : ouverture impossible" 'err' } }.GetNewClosure() $path))
    }
    Add-AnimatedContent $top
    $box = New-Object Windows.Controls.StackPanel
    [void]$box.Children.Add((New-ServerText 'Lecture…' '#8A8A94'))
    Add-AnimatedContent $box
    $script:ManageRows = New-Object System.Collections.ArrayList
    $token = [guid]::NewGuid()
    $script:ManageToken = $token
    $script:ManageDone = $false
    $read = "try { [pscustomobject]@{ Data = ($($v.Read)) } } catch { [pscustomobject]@{ ManageError = `$_.Exception.Message } }"
    Start-InBackground -Functions @($v.Functions) -Variables @{} -Script ([scriptblock]::Create($read)) -State @{ Token = $token; Box = $box; Key = $Key; Scroll = $scroll } -OnDone {
        param($Result, $State)
        if ($script:ManageToken -ne $State.Token -or $script:View -ne 'Manage') { return }
        $r = @($Result)[0]
        try {
            if (-not $r) { throw 'aucune réponse' }
            if ($r.PSObject.Properties['ManageError']) { throw $r.ManageError }
            Show-ManageSections $State.Box (& $ManageViews[$State.Key].Build $r.Data)
        }
        catch {
            $State.Box.Children.Clear()
            $msg = "$($_.Exception.Message)"
            Write-Log "$($ManageViews[$State.Key].Label) : lecture impossible : $msg" 'WARN'
            [void]$State.Box.Children.Add((New-ServerText "Lecture impossible : $msg" '#E3A008' 13))
            if (-not $IsAdmin) { [void]$State.Box.Children.Add((New-ServerText 'La plupart de ces informations ne sont lisibles qu''en administrateur : bouton « Relancer en admin » en haut de la fenêtre.' '#9A9AA3')) }
        }
        if ($State.Scroll) { $ContentScroll.ScrollToVerticalOffset($State.Scroll) } else { $ContentScroll.ScrollToTop() }
        $script:ManageDone = $true
    }
}
#endregion
