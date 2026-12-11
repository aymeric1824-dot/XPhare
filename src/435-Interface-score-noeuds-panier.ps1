# Détail du score : points perdus, les plus lourds d'abord (« −12  Antivirus »), et les points d'information non comptés.
function Get-HealthScoreDetail($Checks, [int]$Max = 12) {
    $scored = @(Get-ScoredChecks $Checks | Sort-Object @{ Expression = { $ScorePenalty["$($_.State)"] }; Descending = $true }, Label)
    $lines = @($scored | Select-Object -First $Max | ForEach-Object { '−{0,-3} {1}' -f $ScorePenalty["$($_.State)"], $_.Label })
    if ($scored.Count -gt $Max) { $lines += "… et $($scored.Count - $Max) autre(s)" }
    $info = @($Checks | Where-Object { $_ -and $_.State -ne 'ok' -and (Test-ScoreExempt $_) })
    if ($info.Count) { $lines += "Non compté (niveau Info) : $(($info | ForEach-Object Label) -join ', ')" }
    if (-not $lines.Count) { return 'Score 100 : aucun point à vérifier.' }
    "Pénalités (−4 par point à vérifier, −12 par erreur ; total $(Get-HealthPenalty $Checks), le score ne tombe jamais à 0) :`n" + ($lines -join "`n")
}

# Jauge du contrôle du poste : anneau qui se remplit jusqu'au score pendant que le nombre défile, verdict et totaux.
function New-HealthGauge($Checks) {
    $score = Get-HealthScore $Checks
    $script:LastScore = $score
    $ok = @($Checks | Where-Object State -eq 'ok').Count
    $warn = @($Checks | Where-Object State -eq 'warn').Count
    $err = @($Checks | Where-Object State -eq 'err').Count
    $color, $verdict, $hint = if ($score -ge 85) { '#3FB950', 'Bon état', 'Le poste peut être remis au client.' }
                              elseif ($score -ge 60) { '#E3A008', 'À surveiller', 'Quelques points à vérifier avant de rendre le poste.' }
                              else { '#FF6A60', 'Intervention nécessaire', 'Des erreurs empêchent de considérer le poste comme prêt.' }
    # Anneau : trait en pointillé d'un seul tiret, dont le décalage révèle la part du cercle (unités = épaisseur du trait).
    $size = 116; $thick = 10
    $len = [math]::PI * ($size - $thick) / $thick
    $g = New-Xaml @"
<Border XMLNS Margin="0,4,12,14" Padding="22,18" CornerRadius="10" BorderThickness="1" Background="#131316" BorderBrush="#24242A">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Grid Width="$size" Height="$size">
      <Ellipse Stroke="#24242A" StrokeThickness="$thick"/>
      <Ellipse Name="Arc" Stroke="$color" StrokeThickness="$thick" StrokeDashCap="Round" RenderTransformOrigin="0.5,0.5">
        <Ellipse.RenderTransform><RotateTransform Angle="-90"/></Ellipse.RenderTransform>
        <Ellipse.Effect><DropShadowEffect Color="$color" BlurRadius="14" ShadowDepth="0" Opacity="0.55"/></Ellipse.Effect>
      </Ellipse>
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
        <TextBlock Name="Score" Text="0" FontSize="34" FontWeight="Bold" Foreground="#F4F4F6" HorizontalAlignment="Center"/>
        <TextBlock Text="/ 100" FontFamily="Consolas" FontSize="10" Foreground="#7A7A84" HorizontalAlignment="Center" Margin="0,-4,0,0"/>
      </StackPanel>
    </Grid>
    <StackPanel Grid.Column="1" Margin="26,0,0,0" VerticalAlignment="Center">
      <TextBlock Text="CONFORMITÉ DU POSTE · RÉGLAGES ATTENDUS" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0"/>
      <TextBlock Text="$verdict" FontSize="22" FontWeight="Bold" Foreground="$color" Margin="0,6,0,0"/>
      <TextBlock Text="$(ConvertTo-XmlText $hint)" FontSize="12.5" Foreground="#9A9AA3" Margin="0,4,0,12" TextWrapping="Wrap"/>
      <StackPanel Orientation="Horizontal">
        <Border CornerRadius="9" Padding="10,3" Background="#16301D" Margin="0,0,8,0"><TextBlock Text="$ok OK" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#3FB950"/></Border>
        <Border CornerRadius="9" Padding="10,3" Background="#3A2C0A" Margin="0,0,8,0"><TextBlock Text="$warn À VÉRIFIER" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#E3A008"/></Border>
        <Border CornerRadius="9" Padding="10,3" Background="#3A1212"><TextBlock Text="$err ERREUR(S)" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#FF6A60"/></Border>
      </StackPanel>
      <TextBlock Name="Why" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="0,10,0,0" TextWrapping="Wrap"/>
    </StackPanel>
  </Grid>
</Border>
"@
    # Pourquoi ce score : les plus grosses pertes en clair, le détail complet au survol.
    $g.ToolTip = Get-HealthScoreDetail $Checks
    $top = @(Get-ScoredChecks $Checks | Sort-Object @{ Expression = { $ScorePenalty["$($_.State)"] }; Descending = $true } | Select-Object -First 3 | ForEach-Object { '−{0} {1}' -f $ScorePenalty["$($_.State)"], $_.Label })
    $g.FindName('Why').Text = if ($top.Count) { "POURQUOI CE SCORE : $($top -join ' · ')$(if (@(Get-ScoredChecks $Checks).Count -gt 3) { ' · …' }) (survoler pour le détail)" } else { 'POURQUOI CE SCORE : aucun point à vérifier' }
    $arc = $g.FindName('Arc')
    $dash = New-Object Windows.Media.DoubleCollection
    $dash.Add($len); $dash.Add($len)
    $arc.StrokeDashArray = $dash
    $target = $len * (1 - $score / 100)
    $text = $g.FindName('Score')
    if ($LightMode) { $arc.StrokeDashOffset = $target; $text.Text = "$score"; return $g }
    $arc.StrokeDashOffset = $len
    $fill = New-Animation $len $target 1300 250 -Ease
    $arc.BeginAnimation([Windows.Shapes.Shape]::StrokeDashOffsetProperty, $fill)
    # Nombre qui défile au même rythme que l'anneau (même courbe de ralentissement).
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(30)
    $tm.Tag = @{ Text = $text; Score = $score; Start = (Get-Date).AddMilliseconds(250) }
    $tm.Add_Tick({
        param($s)
        $x = $s.Tag
        $t = [math]::Min(1, [math]::Max(0, ((Get-Date) - $x.Start).TotalMilliseconds / 1300))
        $x.Text.Text = [string][math]::Round($x.Score * (1 - [math]::Pow(1 - $t, 3)))
        if ($t -ge 1) { $s.Stop() }
    })
    $tm.Start()
    $g
}

function Show-Node($Node) { if ($Node -eq $script:CheckNode) { Show-Check } elseif ($Node -eq $script:DiagNode) { Show-Diag } elseif ($script:ServerNode -and $Node -eq $script:ServerNode) { Show-Server } elseif ($script:PosteNode -and $Node -eq $script:PosteNode) { Show-Poste } elseif ($Node.Path -like '::manage:*') { Show-ManageView $Node.Path.Substring(9) } elseif ($Node -eq $script:HelpNode) { Show-Help } elseif ($Node -eq $script:HistNode) { Show-History } else { Show-Folder $Node } }

function Select-Node($Node) {
    for ($p = $Node; $p; $p = $p.Parent) { $p.TreeItem.IsExpanded = $true; $p.TreeItem.Visibility = 'Visible' }
    # Sélection par l'outil lui-même : vue dessinée tout de suite (l'appelant peut compter dessus).
    if ($Node.TreeItem.IsSelected) { Show-Node $Node }
    else {
        # Windows ne signale la sélection qu'une fois la vue dessinée (contrôle du poste : plusieurs secondes) :
        # la barre de l'arborescence change tout de suite.
        if ($Tree.SelectedItem) { Set-TreeAccent $Tree.SelectedItem $false }
        Set-TreeAccent $Node.TreeItem $true
        $script:SelectNow = $true; try { $Node.TreeItem.IsSelected = $true } finally { $script:SelectNow = $false }
    }
    $Node.TreeItem.BringIntoView()
}

function Update-Basket {
    foreach ($n in $script:Folders.Values) { $n.Selected = 0 }
    $sel = @($script:Items | Where-Object Selected)
    foreach ($i in $sel) { for ($n = $i.Folder; $n; $n = $n.Parent) { $n.Selected++ } }
    foreach ($n in $script:Folders.Values) {
        $n.Mark.Visibility = if ($n.Selected) { 'Visible' } else { 'Collapsed' }
        $n.CountText.Text = if ($n.Selected) { "$($n.Selected)/$($n.Total)" } else { "$($n.Total)" }
        $n.CountBox.Background = Get-Brush $(if ($n.Selected) { '#3A0E0C' } else { '#1E1E23' })
        $n.CountText.Foreground = Get-Brush $(if ($n.Selected) { '#FF6A60' } else { '#7A7A84' })
    }
    foreach ($g in $script:GroupHeaders) { Update-GroupHeader $g }   # compteurs et « Tout cocher » des groupes affichés
    $folderCount = @($sel | ForEach-Object { $_.Folder.Path } | Sort-Object -Unique).Count
    $StatusText.Text = "Panier · $($sel.Count) élément(s) dans $folderCount dossier(s)"
    # Pastille du panier : rebond quand le nombre change.
    $BasketBadge.Visibility = if ($sel.Count) { 'Visible' } else { 'Collapsed' }
    if ("$($sel.Count)" -ne $BasketCount.Text) {
        $BasketCount.Text = "$($sel.Count)"
        $bounce = New-Animation 1.45 1 380
        $back = New-Object Windows.Media.Animation.BackEase
        $back.EasingMode = 'EaseOut'
        $bounce.EasingFunction = $back
        $BasketBadge.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleXProperty, $bounce)
        $BasketBadge.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $bounce)
    }
}

function Initialize-Inventory {
    $script:ManageKeys = $null   # rôles ajoutés pendant la séance : vues GÉRER réévaluées
    Get-Inventory
    $Tree.Items.Clear()
    # Vue (sans logiciels à cocher) : nœud sans compteur.
    $view = { param($Path, $Name) $n = New-FolderNode $Path $null; $n.Name = $Name; [void]$Tree.Items.Add((New-TreeItem $n)); $n.CountBox.Visibility = 'Collapsed'; $n }
    # Rangement par intention : vue d'ensemble en tête, puis analyser, installer et configurer, suivi.
    # Vue d'ensemble : serveur (consoles, surveillance de nuit) ou poste client (outils Windows).
    $script:ServerNode = $null; $script:PosteNode = $null
    if ($IsServer) { $script:ServerNode = & $view '::server' 'Vue d''ensemble'; $script:OverviewNode = $script:ServerNode }
    else { $script:PosteNode = & $view '::poste' 'Vue d''ensemble'; $script:OverviewNode = $script:PosteNode }
    [void]$Tree.Items.Add((New-TreeTitle 'ANALYSER'))
    $script:CheckNode = & $view '::check' $CheckLabel
    $script:DiagNode = & $view '::diag' 'Diagnostic'
    # Serveur : gestion au quotidien, une vue par rôle présent (439-Interface-gestion-serveur.ps1).
    $script:ManageNodes = @{}
    if ($IsServer -and @(Get-ManageViewKeys).Count) {
        [void]$Tree.Items.Add((New-TreeTitle 'GÉRER'))
        foreach ($k in Get-ManageViewKeys) { $script:ManageNodes[$k] = & $view "::manage:$k" $ManageViews[$k].Label }
    }
    [void]$Tree.Items.Add((New-TreeTitle 'INSTALLER ET CONFIGURER'))
    [void]$Tree.Items.Add((New-TreeItem $script:RootNode))
    foreach ($n in $script:ExtraRootNodes) { [void]$Tree.Items.Add((New-TreeItem $n)) }
    [void]$Tree.Items.Add((New-TreeItem $script:WebNode))
    [void]$Tree.Items.Add((New-TreeItem $script:SystemNode))
    [void]$Tree.Items.Add((New-TreeTitle 'SUIVI'))
    $script:HistNode = & $view '::histo' 'Historique'
    $script:HelpNode = & $view '::aide' 'Aide'
    $script:RootNode.TreeItem.IsExpanded = $true
    Update-TreeFolds
    # Premier lancement : alertes évaluées juste après l'affichage (Complete-DeferredStartup).
    if (-not $script:DeferInstalled) { Update-Alerts }
}

function Set-Running([bool]$On) {
    $script:Running = $On
    # Navigation libre pendant le panier (dossiers, panier, contrôle du poste, recherche) : seules les commandes qui
    # lanceraient autre chose ou referaient l'inventaire sont coupées. Le diagnostic refuse ses analyses et corrections
    # (Test-RunBusy) : une attente longue en plein panier suspendrait la suite du panier.
    foreach ($c in $BtnRun, $BtnClear, $BtnAll, $BtnNone, $BtnRefresh, $BtnAdmin, $BtnStartup, $BtnSession) { $c.IsEnabled = -not $On }
    foreach ($c in $Tree, $ContentPanel, $BtnBasket, $SearchBox) { $c.IsEnabled = $true }
    $RunText.Text = if ($On) { 'EN COURS…' } else { 'LANCER' }
    $ProgressPanel.Visibility = 'Visible'
}

# Rapport de dépannage : un seul .zip avec ce qu'il faut pour comprendre un problème sans être sur le poste.
# Journaux, transcriptions, détails des scripts administrateur et rapports HP des 2 derniers jours (une session
# d'avant un redémarrage compte souvent), journal d'intervention, et Poste.txt (poste, version, dernier panier,
# contrôle). Copie lue en partage (la transcription en cours reste ouverte). Rien de secret : l'outil ne garde
# aucun mot de passe.
function Export-TroubleReport {
    $since = (Get-Date).AddDays(-2)
    $name = 'Depannage_{0}_{1:yyyyMMdd_HHmm}' -f $env:COMPUTERNAME, (Get-Date)
    $stage = Join-Path $WorkDir $name
    try {
        New-Item -ItemType Directory -Path $stage -Force -ErrorAction Stop | Out-Null
        $copy = {
            param($Src, $Dst)
            New-Item -ItemType Directory -Path (Split-Path $Dst) -Force -ErrorAction SilentlyContinue | Out-Null
            $in = [IO.File]::Open($Src, 'Open', 'Read', 'ReadWrite')
            try { $out = [IO.File]::Create($Dst); try { $in.CopyTo($out) } finally { $out.Dispose() } } finally { $in.Dispose() }
        }
        $n = 0
        foreach ($f in Get-ChildItem -LiteralPath $LogDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since -and $_.Length -lt 50MB }) {
            try { & $copy $f.FullName (Join-Path $stage ('Journaux\' + $f.FullName.Substring($LogDir.Length).TrimStart('\'))); $n++ } catch {}
        }
        foreach ($f in @($JournalFile, $DiagHistoryFile) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }) { try { & $copy $f (Join-Path $stage (Split-Path -Leaf $f)); $n++ } catch {} }
        # Rapports de l'analyse des coupures Bureau à distance (XPhare_AnalyseRDS.ps1) des 2 derniers jours.
        foreach ($f in Get-ChildItem -LiteralPath $RdsReportDir -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since -and $_.Length -lt 50MB }) {
            try { & $copy $f.FullName (Join-Path $stage "RDS\$($f.Name)"); $n++ } catch {}
        }
        # Minidumps des écrans bleus des 30 derniers jours (5 au plus, lisibles en administrateur) : pilote fautif lu avec WinDbg.
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot 'Minidump') -Filter *.dmp -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddDays(-30) } | Sort-Object LastWriteTime -Descending | Select-Object -First 5) {
            try { & $copy $f.FullName (Join-Path $stage "Minidump\$($f.Name)"); $n++ } catch {}
        }
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $info = New-Object System.Collections.Generic.List[string]
        $info.Add("Rapport de dépannage XPhare · $('{0:dd/MM/yyyy HH:mm}' -f (Get-Date))")
        $info.Add("Outil : version $ToolVersion · $PSCommandPath · administrateur : $IsAdmin · compte $env:USERDOMAIN\$env:USERNAME")
        $info.Add("Source : $Root")
        $info.Add("Poste : $env:COMPUTERNAME · $PcMaker $((Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).Model) · $($os.Caption) $($os.Version) (build $([Environment]::OSVersion.Version.Build))")
        $info.Add("Démarré le : $(if ($os.LastBootUpTime) { '{0:dd/MM/yyyy HH:mm}' -f $os.LastBootUpTime })")
        $info.Add('')
        $info.Add('Dernier panier :')
        foreach ($it in @($script:LastQueue | Where-Object { $_ })) { $info.Add("  [$($it.State)] $($it.Name)$(if ($it.Result) { ' : ' + $it.Result })") }
        if (@($script:LastChecks).Count) {
            $info.Add(''); $info.Add("$CheckLabel :")
            foreach ($c in $script:LastChecks) { $info.Add("  [$($c.State)] $($c.Label) : $($c.Detail)") }
        }
        $info.Add(''); $info.Add('Journal affiché :'); $info.Add((Get-LogText))
        [IO.File]::WriteAllLines((Join-Path $stage 'Poste.txt'), $info, (New-Object Text.UTF8Encoding $true))
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = Join-Path $LogDir "$name.zip"
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
        $where = $zip
        # Aussi à côté de l'outil (clé USB) : récupéré avec les fiches, sans chercher sur le poste. Outil lancé
        # depuis le PC : copie aussi sur la clé de l'outil si elle est branchée (comme les fiches).
        $copies = @(Copy-ToToolFolders $zip 'Depannage')
        if ($copies.Count) { $where = $copies[-1] }
        Write-Log "Rapport de dépannage : $n fichier(s) · $where"
        Show-Toast "Rapport de dépannage enregistré · $n fichier(s)" 'ok'
        $script:LastTroubleReport = $where
        if (-not $script:TroubleQuiet) { try { Start-Process explorer.exe "/select,`"$where`"" } catch {} }
    }
    catch { Write-Log "Rapport de dépannage non créé : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Rapport de dépannage non créé (voir le journal)' 'err' }
    finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
}

# Panneau « En cours » (au-dessus du journal, visible pendant un panier) : une carte par élément en cours, avec son
# temps, son étape, les étapes faites / en cours / à venir et le dernier détail ; en tête, ce qui reste à faire.
# Remplace les fenêtres noires des scripts administrateur (Invoke-Elevated -Follow).
function Format-Elapsed($Start) {
    if (-not $Start) { return '' }
    $s = [int]((Get-Date) - $Start).TotalSeconds
    if ($s -lt 60) { return "$s s" }
    if ($s -lt 3600) { return '{0} min {1:00} s' -f [Math]::Floor($s / 60), ($s % 60) }
    '{0} h {1:00} min' -f [Math]::Floor($s / 3600), [Math]::Floor(($s % 3600) / 60)
}

function New-FollowCard($Item) {
    $card = New-Xaml @"
<Border XMLNS Background="#131316" BorderBrush="#24242A" BorderThickness="1" CornerRadius="8" Padding="12,9,12,10" Margin="0,0,8,8" Width="392">
  <StackPanel>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <Border Name="Dot" Width="7" Height="7" CornerRadius="3.5" Background="#0067C0" VerticalAlignment="Center" Margin="0,0,9,0"/>
      <TextBlock Name="Title" Grid.Column="1" FontWeight="Bold" FontSize="12.5" Foreground="#F4F4F6" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
      <TextBlock Name="Time" Grid.Column="2" FontFamily="Consolas" FontSize="11" Foreground="#9A9AA3" Margin="10,0,0,0" VerticalAlignment="Center"/>
      <Button Name="Stop" Grid.Column="3" Style="{DynamicResource XGhost}" Padding="7,2" FontSize="9.5" Margin="10,0,0,0" VerticalAlignment="Center"
              ToolTip="Ferme de force cette tâche (et ce qu'elle a lancé) : elle passe en erreur, le panier continue. À réserver à une tâche bloquée.">
        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE71A;" FontFamily="$IconFont" FontSize="9" VerticalAlignment="Center" Margin="0,0,5,0"/><TextBlock Text="Arrêter" VerticalAlignment="Center"/></StackPanel>
      </Button>
    </Grid>
    <TextBlock Name="Step" FontSize="11.5" Foreground="#D8D8DE" Margin="16,6,0,0" TextTrimming="CharacterEllipsis"/>
    <TextBlock Name="Eta" FontFamily="Consolas" FontSize="10.5" Foreground="#7A7A84" Margin="16,3,0,0" TextTrimming="CharacterEllipsis" Visibility="Collapsed"/>
    <WrapPanel Name="Plan" Margin="16,6,0,0"/>
    <TextBlock Name="Detail" FontFamily="Consolas" FontSize="10.5" Foreground="#8A8A94" Margin="16,6,0,0" TextTrimming="CharacterEllipsis"/>
  </StackPanel>
</Border>
"@
    if (-not $LightMode) {
        $pulse = New-Animation 1 0.25 800; $pulse.AutoReverse = $true; $pulse.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $card.FindName('Dot').BeginAnimation([Windows.UIElement]::OpacityProperty, $pulse)
    }
    $card.FindName('Title').Text = $Item.Name
    $stop = $card.FindName('Stop')
    $stop.Tag = $Item
    $stop.Add_Click({
        param($s)
        $it = $s.Tag
        $a = Show-XMessage "Arrêter « $($it.Name) » ?`n`nLe programme en cours et ce qu'il a lancé sont fermés de force : l'élément passe en erreur (relançable ensuite), le panier continue avec la suite.`n`nÀ réserver à une tâche bloquée : une installation coupée en plein milieu peut devoir être refaite." 'XPhare · Arrêter une tâche' 'YesNo' 'Warning'
        if ($a -ne 'Yes') { return }
        $StopRequests[(Get-StopKey $it)] = $true
        Write-Log "Arrêt demandé : $($it.Name)" 'WARN'
        $s.IsEnabled = $false
        if ($it.FollowCard) { $it.FollowCard.FindName('Step').Text = 'Arrêt demandé…' }
    })
    $card
}

# Durée habituelle et reste estimé d'une carte (« habituellement 12 min · reste environ 5 min »).
function Update-FollowEta($Item) {
    $c = $Item.FollowCard
    if (-not $c) { return }
    $c.FindName('Time').Text = Format-Elapsed $Item.StartedAt
    $eta = $c.FindName('Eta')
    $est = Get-ItemEstimate $Item
    if ($null -eq $est -or -not $Item.StartedAt) { $eta.Visibility = 'Collapsed'; return }
    $done = ((Get-Date) - [datetime]$Item.StartedAt).TotalSeconds
    $left = $est - $done
    $round = { param($s) $m = [Math]::Max(1, [Math]::Round($s / 60)); if ($m -lt 60) { "$m min" } else { '{0} h {1:00}' -f [Math]::Floor($m / 60), ($m % 60) } }
    $eta.Text = "habituellement $(& $round $est) · " + $(if ($left -gt 45) { "reste environ $(& $round $left)" } elseif ($left -gt -60) { 'presque fini' } else { "plus long que d'habitude (+$(& $round (-$left)))" })
    $eta.Foreground = Get-Brush $(if ($left -lt -60) { '#E3A008' } else { '#7A7A84' })
    $eta.Visibility = 'Visible'
}

# Corrections du diagnostic : compte de ce qui est fait, en cours et en attente.
function Get-DiagFollowHead($Run) {
    $h = @($Run.History); $bad = @($h | Where-Object { -not $_.Ok }).Count
    $wait = @($Run.Queue).Count; $act = @($Run.Active).Count
    $parts = @("ACTIONS · $($h.Count) TERMINÉE(S)$(if ($bad) { " DONT $bad EN ERREUR" })")
    $parts += if ($act) { "$act EN COURS" } else { 'AUCUNE EN COURS' }
    $parts += if ($wait) { "$wait EN ATTENTE" } else { 'RIEN EN ATTENTE' }
    $parts -join '   ·   '
}

# Liste des corrections de la séance, dans l'ordre : ✓ terminée (durée), ✕ en erreur (raison), ● en cours, ○ en attente.
function New-DiagListCard($Run) {
    $card = New-Xaml @"
<Border XMLNS Background="#131316" BorderBrush="#24242A" BorderThickness="1" CornerRadius="8" Padding="12,9,12,10" Margin="0,0,8,8" Width="560">
  <StackPanel>
    <Grid Margin="0,0,0,4">
      <TextBlock Text="Actions de la séance" FontWeight="Bold" FontSize="12.5" Foreground="#F4F4F6" VerticalAlignment="Center"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Button Name="StopAll" Style="{DynamicResource XGhost}" Padding="8,2" FontSize="9.5" Margin="0,0,6,0" ToolTip="Retire tout ce qui attend dans la file et arrête de force ce qui est en cours (relançable ensuite)">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE71A;" FontFamily="$IconFont" FontSize="9" VerticalAlignment="Center" Margin="0,0,5,0"/><TextBlock Text="Tout arrêter" VerticalAlignment="Center"/></StackPanel>
        </Button>
        <Button Name="Close" Style="{DynamicResource XGhost}" Padding="8,2" FontSize="9.5" ToolTip="Masque ce bilan (le détail reste dans le journal et dans « Fait pendant la séance »)">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE711;" FontFamily="$IconFont" FontSize="9" VerticalAlignment="Center" Margin="0,0,5,0"/><TextBlock Text="Fermer" VerticalAlignment="Center"/></StackPanel>
        </Button>
      </StackPanel>
    </Grid>
    <StackPanel Name="Lines"/>
  </StackPanel>
</Border>
"@
    $close = $card.FindName('Close')
    $close.Visibility = if (@($Run.Active).Count -or @($Run.Queue).Count) { 'Collapsed' } else { 'Visible' }
    $close.Add_Click({ Stop-DiagFollow })
    $stopAll = $card.FindName('StopAll')
    $stopAll.Visibility = if (@($Run.Active).Count -or @($Run.Queue).Count) { 'Visible' } else { 'Collapsed' }
    $stopAll.Add_Click({ Stop-DiagAll })
    $lines = $card.FindName('Lines')
    $add = {
        param([string]$Mark, [string]$Color, [string]$Name, [string]$Note, [bool]$Bold)
        $t = New-Object Windows.Controls.TextBlock
        $t.FontSize = 11; $t.Margin = New-Object Windows.Thickness 0, 2, 0, 0; $t.TextTrimming = 'CharacterEllipsis'
        $r = New-Object Windows.Documents.Run "$Mark  $Name"; $r.Foreground = Get-Brush $Color; if ($Bold) { $r.FontWeight = 'Bold' }
        $t.Inlines.Add($r)
        if ($Note) { $n = New-Object Windows.Documents.Run "   $Note"; $n.Foreground = Get-Brush '#7A7A84'; $t.Inlines.Add($n) }
        $t.ToolTip = "$Name`n$Note"
        [void]$lines.Children.Add($t)
    }
    foreach ($h in @($Run.History)) {
        $d = if ($h.Secs -lt 60) { "$($h.Secs) s" } else { '{0} min {1:00} s' -f [Math]::Floor($h.Secs / 60), ($h.Secs % 60) }
        if ($h.PSObject.Properties['Skipped'] -and $h.Skipped) { & $add '–' '#7A7A84' $h.Name $h.Text $false }
        elseif ($h.Ok) { & $add '✓' '#3FB950' $h.Name "terminée · $d" $false }
        else { & $add '✕' '#FF6A60' $h.Name "erreur · $(("$($h.Text)" -replace '\s+', ' ').Trim())" $false }
    }
    # Durées « en cours » gardées : la minuterie les met à jour sans redessiner toute la liste.
    $Run.ListTimes = New-Object System.Collections.ArrayList
    foreach ($a in @($Run.Active)) {
        & $add '●' '#4DA3FF' $a.Name "en cours · $(Format-Elapsed $a.StartedAt)" $true
        [void]$Run.ListTimes.Add(@{ Run = @($lines.Children[$lines.Children.Count - 1].Inlines)[-1]; Item = $a })
    }
    # En attente : bouton « Retirer » (la tâche n'est pas lancée).
    $i = 0
    foreach ($q in @($Run.Queue)) {
        $i++
        & $add '○' '#9A9AA3' $q.Name "en attente ($i)" $false
        $t = $lines.Children[$lines.Children.Count - 1]
        $lines.Children.RemoveAt($lines.Children.Count - 1)
        $g = New-Object Windows.Controls.Grid
        $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
        $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = [Windows.GridLength]::Auto; $g.ColumnDefinitions.Add($c2)
        $g.ToolTip = $t.ToolTip
        [void]$g.Children.Add($t)
        $rm = New-Object Windows.Controls.Button
        $rm.Style = $Window.FindResource('XGhost'); $rm.Padding = New-Object Windows.Thickness 6, 0, 6, 0; $rm.FontSize = 9.5; $rm.Margin = New-Object Windows.Thickness 8, 1, 0, 1
        $rm.Content = 'Retirer'; $rm.ToolTip = 'Retire cette tâche de la file d''attente : elle ne sera pas lancée'
        $rm.Tag = $q
        $rm.Add_Click({ param($s) Remove-DiagQueuedItem $s.Tag })
        [Windows.Controls.Grid]::SetColumn($rm, 1)
        [void]$g.Children.Add($rm)
        [void]$lines.Children.Add($g)
    }
    if (-not $lines.Children.Count) { & $add '·' '#7A7A84' 'Aucune action' '' $false }
    $card
}

function Update-FollowHead {
    $run = $script:FollowRun
    if (-not $run) { return }
    if ($run.Diag) { $FollowHead.Text = Get-DiagFollowHead $run; return }
    $left = @($run.Queue | Where-Object { $_.State -eq 'Pret' })
    $end = Get-RunEta $run
    $FollowHead.Text = "EN COURS · $(@($run.Active).Count)" + $(if ($left.Count) {
        "   ·   RESTE $($left.Count) : $((@($left | Select-Object -First 4 | ForEach-Object Name)) -join ', ')$(if ($left.Count -gt 4) { '…' })" } else { '   ·   rien d''autre ensuite' }) +
        $(if ($end) { "   ·   FIN ESTIMÉE VERS $('{0:HH:mm}' -f $end)" } else { '' })
}

function Update-FollowCard($Item) {
    if (-not $Item -or -not $Item.FollowCard) { return }
    $c = $Item.FollowCard
    $f = $Item.Follow
    Update-FollowEta $Item
    $step = $c.FindName('Step')
    if ($StopRequests.ContainsKey((Get-StopKey $Item))) { $step.Text = 'Arrêt demandé…' }
    else { $step.Text = if ($f -and $f.Total) { "Étape $($f.Step)/$($f.Total) · $($f.StepText)" } else { 'En cours' } }
    # Figée : carte orange, depuis quand.
    $stalled = $f -and $f.Stalled
    $c.BorderBrush = Get-Brush $(if ($stalled) { '#E3A008' } else { '#24242A' })
    $c.FindName('Dot').Background = Get-Brush $(if ($stalled) { '#E3A008' } else { '#0067C0' })
    if ($stalled) { $step.Text = "Plus d'activité depuis $(Format-Elapsed $f.StalledSince) · $($step.Text)"; $step.Foreground = Get-Brush '#E3A008' }
    else { $step.Foreground = Get-Brush '#D8D8DE' }
    $plan = $c.FindName('Plan')
    $plan.Children.Clear()
    $names = @(if ($f) { $f.Plan })
    $plan.Visibility = if ($names.Count -gt 1) { 'Visible' } else { 'Collapsed' }
    for ($i = 0; $i -lt $names.Count -and $names.Count -gt 1; $i++) {
        $n = $i + 1
        $t = New-Object Windows.Controls.TextBlock
        $t.FontSize = 10.5; $t.Margin = New-Object Windows.Thickness 0, 0, 14, 2
        if ($n -lt $f.Step) { $t.Text = "✓ $($names[$i])"; $t.Foreground = Get-Brush '#3FB950' }
        elseif ($n -eq $f.Step) { $t.Text = "● $($names[$i])"; $t.Foreground = Get-Brush '#FF3B30'; $t.FontWeight = 'Bold' }
        else { $t.Text = "○ $($names[$i])"; $t.Foreground = Get-Brush '#5C5C66' }
        [void]$plan.Children.Add($t)
    }
    $detail = $c.FindName('Detail')
    $detail.Text = if ($f -and $f.Detail) { $f.Detail } elseif ($Item.FollowLast) { $Item.FollowLast } else { '' }
    $detail.Visibility = if ($detail.Text) { 'Visible' } else { 'Collapsed' }
    $detail.ToolTip = if ($f -and @($f.Lines).Count) { (@($f.Lines) -join "`n") } else { $null }
}

function Set-ItemFollow($Item, $Data) {
    if (-not $Item) { return }
    $Item.Follow = $Data
    Update-FollowCard $Item
}

function Update-FollowPanel {
    $run = $script:FollowRun
    if (-not $run) { $FollowPanel.Visibility = 'Collapsed'; return }
    $FollowCards.Children.Clear()
    foreach ($it in @($run.Active)) {
        if (-not $it.FollowCard) { $it.FollowCard = New-FollowCard $it }
        if ($it.FollowCard.Parent) { $it.FollowCard.Parent.Children.Remove($it.FollowCard) }
        [void]$FollowCards.Children.Add($it.FollowCard)
        Update-FollowCard $it
    }
    # Corrections du diagnostic : bilan à côté des cartes, gardé à la fin jusqu'à « Fermer ».
    if ($run.Diag) { $run.ListCard = New-DiagListCard $run; [void]$FollowCards.Children.Add($run.ListCard) }
    Update-FollowHead
    $FollowPanel.Visibility = if (@($run.Active).Count -or $run.Diag) { 'Visible' } else { 'Collapsed' }
}

# Temps écoulé des cartes, chaque seconde pendant le panier.
$FollowTimer = New-Object Windows.Threading.DispatcherTimer
$FollowTimer.Interval = [TimeSpan]::FromSeconds(1)
$FollowTimer.Add_Tick({
    if (-not $script:FollowRun) { return }
    foreach ($it in @($script:FollowRun.Active)) { if ($it.FollowCard) { Update-FollowEta $it } }
    # Liste des corrections : seulement les durées en cours (la liste est redessinée à chaque fin de tâche).
    if ($script:FollowRun.Diag) { foreach ($x in @($script:FollowRun.ListTimes)) { if ($x.Run) { $x.Run.Text = "   en cours · $(Format-Elapsed $x.Item.StartedAt)" } } }
    if ((++$script:FollowTicks % 5) -eq 0) { Update-FollowHead }
})

function Start-FollowPanel($Run) {
    $script:FollowRun = $Run
    $script:FollowTicks = 0
    $script:DurationStats = try { Get-DurationStats } catch { @{} }
    foreach ($it in @($Run.Queue)) { $it.Follow = $null; $it.FollowLast = $null; $it.FollowCard = $null }
    $FollowTimer.Start()
    Update-FollowPanel
}

function Stop-FollowPanel {
    $FollowTimer.Stop()
    if ($script:FollowRun) { foreach ($it in @($script:FollowRun.Queue)) { $it.FollowCard = $null } }
    $script:FollowRun = $null
    $FollowCards.Children.Clear()
    $FollowPanel.Visibility = 'Collapsed'
}

function Set-Progress([int]$Done, [int]$Total) {
    $pct = if ($Total) { [int](100 * $Done / $Total) } else { 0 }
    $Progress.Maximum = 100
    $Progress.BeginAnimation([Windows.Controls.Primitives.RangeBase]::ValueProperty, (New-Animation $Progress.Value $pct 450 0 -Ease))
    $ProgressText.Text = "$Done / $Total  ·  $pct %"
}

function Clear-Search {
    $script:SearchMuted = $true
    $SearchBox.Text = ''
    $script:SearchMuted = $false
}
#endregion

