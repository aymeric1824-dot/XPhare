
if ($IsAdmin) {
    $AdminIcon.Text = [char]0xEA18
    $AdminText.Text = if ($script:OtherAccount) { "ADMINISTRATEUR  ·  COMPTE $($env:USERNAME.ToUpper())  ·  REPASSER EN STANDARD" } else { 'ADMINISTRATEUR  ·  REPASSER EN STANDARD' }
    $BtnAdmin.Foreground = Get-Brush $(if ($script:OtherAccount) { '#E3A008' } else { '#3FB950' })
    $BtnAdmin.BorderBrush = Get-Brush $(if ($script:OtherAccount) { '#5A4310' } else { '#1F4D2A' })
    $BtnAdmin.ToolTip = "$(if ($script:OtherAccount) { "Exécution en administrateur avec le compte $env:USERNAME.`nLa session ouverte est celle de $($script:OtherAccount) :`nfavoris Chrome, raccourcis et « Afficher les extensions » iront sur $env:USERNAME." } else { "Exécution en administrateur ($env:USERNAME)." })`n`nCliquer pour rouvrir l'outil sans droits administrateur, pour le compte de la session, avec le même panier."
}
else {
    $AdminIcon.Text = [char]0xE7EF
    $AdminText.Text = 'UTILISATEUR STANDARD  ·  RELANCER EN ADMIN'
    $BtnAdmin.Foreground = Get-Brush '#FF6A60'
    $BtnAdmin.BorderBrush = Get-Brush '#8A0E0A'
    $BtnAdmin.ToolTip = "Compte actuel : $env:USERNAME`nCliquer pour relancer l'outil en administrateur.`nLes installateurs demanderont l'élévation si nécessaire."
}
# Relance en administrateur : même transmission que le panier, sans lancement. Cette fenêtre ne se ferme
# qu'une fois l'autre ouverte ; en cas d'échec, elle reste ouverte avec son panier.
$BtnAlerts.Add_Click({ Select-Node $script:CheckNode })
Update-InterfaceButton
$BtnInterface.Add_Click({ Switch-Interface })
# Sous-titre : la place des outils du dossier (à droite, même ligne) n'est gardée que quand ils sont affichés.
$FolderTools.Add_IsVisibleChanged({ $Subtitle.Margin = if ($FolderTools.Visibility -eq 'Visible') { '0,0,500,0' } else { '0' } })
$BtnAdmin.Add_Click({
    if ($script:Running -or $script:RunStarting) { return }
    if ($IsAdmin) { if (-not (Start-StandardBasket)) { Show-Toast 'Retour en utilisateur standard impossible (voir le journal)' 'err' }; return }
    $queue = Get-Queue
    if (-not (Start-ElevatedBasket $queue @() -RestoreOnly)) { Show-Toast 'Relance en administrateur annulée' 'warn' }
})

$TitleBar.Add_MouseLeftButtonDown({
    param($s, $e)
    if ($e.ClickCount -eq 2) { Switch-Maximize } elseif ($Window.WindowState -eq 'Normal') { $Window.DragMove() }
})
$BtnMin.Add_Click({ $Window.WindowState = 'Minimized' })
$BtnClose.Add_Click({ $Window.Close() })
$Window.Add_Closing({
    param($s, $e)
    if ($script:Running) {
        Show-Toast 'Installation en cours : patientez avant de fermer' 'warn'
        $e.Cancel = $true
        return
    }
    # Corrections en cours ou en attente : elles seraient coupées au milieu.
    if (-not $SelfTest -and ($script:DiagRunning.Count -or $script:DiagQueue.Count)) {
        $a = Show-XMessage "$($script:DiagRunning.Count) correction(s) en cours et $($script:DiagQueue.Count) en attente : fermer l'outil les arrête.`n`nFermer quand même ?" 'XPhare · Corrections en cours' 'YesNo' 'Warning'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
    }
    # Surveillance du réseau en cours : elle s'arrêterait avec l'outil.
    if ($script:Mon -and -not $script:Mon.Completed) {
        $a = Show-XMessage "Une surveillance du réseau est en cours : fermer l'outil l'arrête.`n`nArrêter la surveillance et fermer ? Les mesures déjà faites et le rapport sont gardés dans les journaux." 'XPhare · Surveillance du réseau' 'YesNo' 'Question'
        if ($a -ne 'Yes') { $e.Cancel = $true; return }
        $script:Mon.Shared.Stop = $true
        $t0 = Get-Date
        while (-not $script:Mon.Shared.Done -and ((Get-Date) - $t0).TotalSeconds -lt 5) { Update-UI; Start-Sleep -Milliseconds 100 }
        try { Complete-NetMonitor } catch { }
    }
})

# Clic dans l'arborescence : la vue est dessinée juste après le traitement du clic, pas pendant. Une vue longue
# (contrôle du poste) lancée pendant le clic laissait l'arborescence redonner le focus, donc la sélection, à
# l'élément d'origine une fois finie : on revenait au contrôle du poste après avoir choisi une autre vue.
# Plusieurs clics rapprochés : seule la dernière vue demandée est dessinée.
$Tree.Add_SelectedItemChanged({
    param($s, $e)
    if (-not $e.NewValue -or -not $e.NewValue.Tag) { return }   # titre de section : pas une vue
    $e.NewValue.IsExpanded = $true
    Clear-Search
    if ($script:SelectNow) { Show-Node $e.NewValue.Tag; return }
    $script:PendingNode = $e.NewValue.Tag
    [void]$Window.Dispatcher.BeginInvoke([Action] { $n = $script:PendingNode; $script:PendingNode = $null; if ($n) { Show-Node $n } }, [Windows.Threading.DispatcherPriority]::Input)
})
$SearchBox.Add_TextChanged({
    $SearchHint.Visibility = if ($SearchBox.Text) { 'Collapsed' } else { 'Visible' }
    if (-not $script:SearchMuted -and $script:View -eq 'Folder' -and $script:CurrentNode) { $SearchTimer.Stop(); $SearchTimer.Start() }
})
$SearchTimer = New-Object Windows.Threading.DispatcherTimer
$SearchTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$SearchTimer.Add_Tick({
    $SearchTimer.Stop()
    if ($script:View -ne 'Folder' -or -not $script:CurrentNode) { return }
    $script:SearchTyping = $true
    try { Show-Folder $script:CurrentNode } finally { $script:SearchTyping = $false }
})
# Retour du panier vers le dossier déjà sélectionné (pas de changement de sélection).
$Tree.Add_PreviewMouseLeftButtonUp({ if ($script:View -eq 'Basket' -and $Tree.SelectedItem) { Show-Node $Tree.SelectedItem.Tag } })

# Agissent sur les éléments affichés (dossier courant, filtré par la recherche).
$BtnAll.Add_Click({ foreach ($i in $script:Displayed) { $i.Selected = $true }; Update-Basket; Show-Folder $script:CurrentNode })
$BtnNone.Add_Click({ foreach ($i in $script:Displayed) { $i.Selected = $false }; Update-Basket; Show-Folder $script:CurrentNode })
$BtnBasket.Add_Click({ Show-Basket })
# Défilement doux à la molette : la vue glisse vers la position visée (à chaque image, une part de l'écart
# restant) au lieu de sauter par crans. Le suivi image par image s'arrête dès la position atteinte.
$script:ScrollTarget = $null
$ContentScroll.Add_PreviewMouseWheel({
    param($s, $e)
    if ($LightMode) { return }
    $e.Handled = $true
    $from = if ($null -ne $script:ScrollTarget) { $script:ScrollTarget } else { $s.VerticalOffset }
    $script:ScrollTarget = [math]::Max(0, [math]::Min($s.ScrollableHeight, $from - $e.Delta * 1.1))
    if (-not $script:ScrollTick) {
        $script:ScrollTick = [EventHandler] {
            $sv = $ContentScroll
            $t = [math]::Min($script:ScrollTarget, $sv.ScrollableHeight)
            $d = $t - $sv.VerticalOffset
            if ([math]::Abs($d) -lt 0.6) {
                $sv.ScrollToVerticalOffset($t)
                [Windows.Media.CompositionTarget]::remove_Rendering($script:ScrollTick)
                $script:ScrollTick = $null; $script:ScrollTarget = $null
                return
            }
            $sv.ScrollToVerticalOffset($sv.VerticalOffset + $d * 0.22)
        }
        [Windows.Media.CompositionTarget]::add_Rendering($script:ScrollTick)
    }
})
# Défilement par la barre ou par l'outil (retour en haut) : la cible du défilement doux est oubliée.
$ContentScroll.Add_ScrollChanged({ param($s, $e) if (-not $script:ScrollTick) { $script:ScrollTarget = $null } })

# Glisser-déposer dans le panier : défilement automatique près des bords.
$ContentScroll.Add_PreviewDragOver({
    param($s, $e)
    $y = $e.GetPosition($s).Y
    if ($y -lt 40) { $s.ScrollToVerticalOffset($s.VerticalOffset - 14) }
    elseif ($y -gt $s.ActualHeight - 40) { $s.ScrollToVerticalOffset($s.VerticalOffset + 14) }
})
$BtnClear.Add_Click({
    foreach ($i in $script:Items) { $i.Selected = $false }
    $script:ManualOrder = $null
    Update-Basket
    if ($script:View -eq 'Basket') { Show-Basket } elseif ($script:View -eq 'Folder') { Show-Folder $script:CurrentNode }
    Show-Toast 'Panier vidé' 'info'
})
$BtnRefresh.Add_Click({
    $spin = New-Animation 0 360 700 0 -Ease
    $RefreshIcon.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $spin)
    Update-UI
    $keep = @($script:Items | Where-Object Selected | ForEach-Object Path)
    $keepOrder = @($script:ManualOrder | Where-Object { $_ } | ForEach-Object Path)
    $current = $script:CurrentNode.Path
    $view = $script:View; $manage = $script:ManageKey
    Initialize-Inventory
    Show-PosteInfo
    foreach ($i in $script:Items) { if ($keep -contains $i.Path) { $i.Selected = $true } }
    # Ordre personnalisé du panier conservé (les éléments sont recréés par l'analyse).
    if ($keepOrder.Count) {
        $script:ManualOrder = New-Object System.Collections.ArrayList
        foreach ($p in $keepOrder) { $m = $script:Items | Where-Object Path -eq $p | Select-Object -First 1; if ($m) { [void]$script:ManualOrder.Add($m) } }
    }
    Update-Basket
    Update-ProfileButtons
    if ($view -eq 'Manage' -and $script:ManageNodes -and $manage -and $script:ManageNodes.ContainsKey($manage)) { Select-Node $script:ManageNodes[$manage] }
    elseif ($view -eq 'Folder' -and $current -and $script:Folders.ContainsKey($current)) { Select-Node $script:Folders[$current] }
    elseif ($script:OverviewNode) { Select-Node $script:OverviewNode }
    else { Select-Node $script:RootNode }
    Write-Log "Analyse actualisée : $($script:Items.Count) élément(s)."
    Show-Toast "Analyse actualisée · $($script:Items.Count) élément(s)" 'ok'
})

# Lancement protégé : avant que le panier ne verrouille la fenêtre, ses étapes de préparation (vérification des
# fichiers, recherche des profils…) la laissent réagir. Un double-clic ou un second clic y démarrait un second panier
# par-dessus le premier. Pas de lancement non plus pendant une analyse du diagnostic.
function Invoke-RunGuarded([scriptblock]$Do) {
    if ((Test-AuditBlocked 'le lancement du panier') -or (Test-RunBusy)) { return }
    if ($script:DiagBusy) { Show-Toast 'Diagnostic en cours : attendre la fin de l''analyse' 'warn'; return }
    $script:RunStarting = $true
    try { & $Do } finally { $script:RunStarting = $false }
}
$BtnRun.Add_Click({ Invoke-RunGuarded { $queue = Get-Queue; Start-Run $queue } })

# Démarrage rapide : la fenêtre s'affiche d'abord, les infos du poste et les logiciels déjà installés sont lus juste
# après (plus d'une seconde avant l'affichage, davantage avec beaucoup d'installateurs sur la clé). Fait d'un trait,
# avant la reprise ou le panier transmis : aucun clic n'est traité entre-temps.
function Complete-DeferredStartup {
    if (-not $script:DeferInstalled) { return }
    $script:DeferInstalled = $false
    try { Show-PosteInfo } catch { $PosteSummary.Text = ''; Write-Log "Infos du poste non lues : $($_.Exception.Message)" 'WARN' }
    try { Update-InstalledState } catch { Write-Log "Détection des logiciels déjà installés interrompue : $($_.Exception.Message)" 'WARN' }
    try { Update-Alerts } catch { Write-Log "Alertes du poste non évaluées : $($_.Exception.Message)" 'WARN' }
    if ($script:View -eq 'Folder' -and $script:CurrentNode) { Show-Folder $script:CurrentNode }
    elseif ($script:View -eq 'Basket') { Show-Basket }
}
$BtnTrouble.Add_Click({ Export-TroubleReport })

# Journal : filtre (tout, alertes, erreurs), recherche, taille.
foreach ($b in $LogFilterAll, $LogFilterWarn, $LogFilterErr) { $b.Add_Click({ param($s) $script:LogFilter = $s.Tag; Update-LogView }) }
$LogSearch.Add_TextChanged({
    $LogSearchHint.Visibility = if ($LogSearch.Text) { 'Collapsed' } else { 'Visible' }
    $script:LogQuery = $LogSearch.Text.Trim()
    $LogSearchTimer.Stop(); $LogSearchTimer.Start()
})
$LogSearchTimer = New-Object Windows.Threading.DispatcherTimer
$LogSearchTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$LogSearchTimer.Add_Tick({ $LogSearchTimer.Stop(); Update-LogView })
$BtnLogSize.Add_Click({
    $big = $LogBorder.Height -lt 200
    $LogBorder.Height = if ($big) { 300 } else { 86 }
    $LogSizeIcon.Text = [string][char]$(if ($big) { 0xE73F } else { 0xE740 })
    $LogBox.ScrollToEnd()
})
Update-LogView

# Apparence : taille de l'interface (écrans 4K, petits portables) et thème. Taille gardée d'un lancement à l'autre.
$ZoomSteps = 0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6
function Set-UiZoom([double]$Z, [switch]$NoSave) {
    $Z = [math]::Max($ZoomSteps[0], [math]::Min($ZoomSteps[-1], $Z))
    $script:UiZoom = $Z
    $Shell.LayoutTransform = New-Object Windows.Media.ScaleTransform $Z, $Z
    if (-not $NoSave) {
        try { if (-not (Test-Path $ThemeKey)) { New-Item -Path $ThemeKey -Force -ErrorAction Stop | Out-Null }; Set-ItemProperty $ThemeKey Zoom ([int]($Z * 100)) -Type DWord -ErrorAction Stop } catch { }
    }
}
function Step-UiZoom([int]$Dir) {
    $i = [array]::IndexOf($ZoomSteps, ($ZoomSteps | Sort-Object { [math]::Abs($_ - $script:UiZoom) } | Select-Object -First 1))
    Set-UiZoom $ZoomSteps[[math]::Max(0, [math]::Min($ZoomSteps.Count - 1, $i + $Dir))]
    Show-Toast ('Taille de l''interface : {0:P0}' -f $script:UiZoom) 'info'
}
# Première fois : taille choisie d'après l'écran (petit portable : plus petit ; grand écran sans mise à l'échelle : plus grand).
$saved = (Get-ItemProperty $ThemeKey -ErrorAction SilentlyContinue).Zoom
$auto = if ([Windows.SystemParameters]::WorkArea.Width -lt 1400) { 0.9 } elseif ([Windows.SystemParameters]::WorkArea.Width -ge 2500) { 1.25 } else { 1.0 }
Set-UiZoom $(if ($saved) { [double]$saved / 100 } else { $auto }) -NoSave
$Window.Add_PreviewMouseWheel({
    param($s, $e)
    if (-not ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control)) { return }
    $e.Handled = $true
    Step-UiZoom $(if ($e.Delta -gt 0) { 1 } else { -1 })
})
$Window.Add_PreviewKeyDown({
    param($s, $e)
    if (-not ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control)) { return }
    switch ("$($e.Key)") {
        { $_ -in 'OemPlus', 'Add' } { $e.Handled = $true; Step-UiZoom 1 }
        { $_ -in 'OemMinus', 'Subtract' } { $e.Handled = $true; Step-UiZoom -1 }
        { $_ -in 'D0', 'NumPad0' } { $e.Handled = $true; Set-UiZoom 1.0; Show-Toast 'Taille de l''interface : 100 %' 'info' }
    }
})
$BtnLook.Add_Click({
    param($s)
    $menu = New-Object Windows.Controls.ContextMenu
    foreach ($z in $ZoomSteps) {
        $mi = New-Object Windows.Controls.MenuItem
        $mi.Header = 'Taille {0:P0}' -f $z; $mi.IsCheckable = $true; $mi.IsChecked = [math]::Abs($z - $script:UiZoom) -lt 0.01; $mi.Tag = $z
        $mi.Add_Click({ param($x) Set-UiZoom ([double]$x.Tag) })
        [void]$menu.Items.Add($mi)
    }
    [void]$menu.Items.Add((New-Object Windows.Controls.Separator))
    $th = New-Object Windows.Controls.MenuItem
    $th.Header = if ($script:LightTheme) { 'Thème sombre (au prochain lancement)' } else { 'Thème clair (au prochain lancement)' }
    $th.Add_Click({
        $next = if ($script:LightTheme) { 'Sombre' } else { 'Clair' }
        try { if (-not (Test-Path $ThemeKey)) { New-Item -Path $ThemeKey -Force -ErrorAction Stop | Out-Null }; Set-ItemProperty $ThemeKey Theme $next -ErrorAction Stop }
        catch { Show-Toast 'Thème non enregistré' 'err'; return }
        Write-Log "Apparence : thème $($next.ToLower()) au prochain lancement de l'outil."
        Show-Toast "Thème $($next.ToLower()) : relancer l'outil pour l'appliquer" 'info'
    })
    [void]$menu.Items.Add($th)
    $iv = New-Object Windows.Controls.MenuItem
    $iv.Header = 'Valider cette version de l''outil (administrateur)'
    $iv.ToolTip = 'Enregistre les empreintes de XPhare.ps1 et du catalogue : toute modification ultérieure est signalée au lancement'
    $iv.Add_Click({ Approve-ToolIntegrity })
    [void]$menu.Items.Add($iv)
    [void]$menu.Items.Add((New-Object Windows.Controls.Separator))
    $ce = New-Object Windows.Controls.MenuItem
    $ce.Header = 'Modifier le catalogue…'
    $ce.ToolTip = 'Éditeur du catalogue : lignes vérifiées une à une, commentaires gardés, copie .bak avant d''enregistrer'
    $ce.Add_Click({ Show-CatalogEditor })
    [void]$menu.Items.Add($ce)
    $ex = New-Object Windows.Controls.MenuItem
    $ex.Header = 'Mode explique-moi (formation)'
    $ex.IsCheckable = $true; $ex.IsChecked = $script:ExplainMode
    $ex.ToolTip = 'Explication sous chaque point en défaut et aperçu (ce que fait la correction, commandes exactes) avant chaque correction : pour apprendre ou former'
    $ex.Add_Click({ param($s) Set-ExplainMode $s.IsChecked })
    [void]$menu.Items.Add($ex)
    $ls = New-Object Windows.Controls.MenuItem
    $ls.Header = 'Enregistrer le panier comme liste…'
    $ls.ToolTip = "Liste nommée de logiciels et réglages (dossier Listes de l'outil), à recharger chez un autre client ou sur un autre poste"
    $ls.Add_Click({ Export-BasketList })
    [void]$menu.Items.Add($ls)
    $ll = New-Object Windows.Controls.MenuItem
    $ll.Header = 'Charger une liste de logiciels…'
    $ll.ToolTip = 'Ajoute au panier les éléments d''une liste enregistrée'
    $ll.Add_Click({ Import-BasketList })
    [void]$menu.Items.Add($ll)
    $up = New-Object Windows.Controls.MenuItem
    $up.Header = 'Rechercher une mise à jour'
    $up.ToolTip = "Version $ReleaseVersion : compare avec la dernière version publiée en ligne et propose de l'installer (vérifiée avant)"
    $up.IsEnabled = [bool]$OnlineUpdateUrl
    $up.Add_Click({ Invoke-OnlineUpdateCheck -Manual })
    [void]$menu.Items.Add($up)
    if ($SolutionShare) {
        $pub = New-Object Windows.Controls.MenuItem
        $pub.Header = 'Publier cette version dans le dossier commun'
        $pub.ToolTip = "Copie XPhare.ps1 dans $(Get-ShareToolPath) : les autres techniciens se voient proposer la mise à jour au lancement"
        $pub.Add_Click({ Publish-ToolToShare })
        [void]$menu.Items.Add($pub)
    }
    $menu.PlacementTarget = $s; $menu.IsOpen = $true
})
# Impr. écran : une fenêtre en administrateur peut empêcher les outils de capture de voir la touche. Si l'outil est toujours
# au premier plan une demi-seconde après, aucune capture ne s'est ouverte : il l'ouvre lui-même (fenêtres de dialogue comprises).
function Test-ToolWindowActive {
    if ($Window.IsActive) { return $true }
    foreach ($w in $Window.OwnedWindows) { if ($w.IsActive) { return $true } }
    $false
}
$script:SnipTimer = New-Object Windows.Threading.DispatcherTimer
$script:SnipTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:SnipTimer.Add_Tick({
    $script:SnipTimer.Stop()
    if (-not (Test-ToolWindowActive)) { return }
    try { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList 'ms-screenclip:' -ErrorAction Stop }
    catch { Write-Log "Capture d'écran : ouverture impossible : $($_.Exception.Message)" 'WARN'; Show-Toast 'Capture impossible : essayer Windows + Maj + S' 'warn' }
})
# Réglage Windows « Impr. écran n'ouvre pas la capture » (0) : la touche copie déjà l'écran, rien à ajouter.
$script:SnipOnKey = (Test-Path 'Registry::HKEY_CLASSES_ROOT\ms-screenclip') -and "$((Get-ItemProperty 'HKCU:\Control Panel\Keyboard' -ErrorAction SilentlyContinue).PrintScreenKeyForSnippingEnabled)" -ne '0'
[Windows.EventManager]::RegisterClassHandler([Windows.Window], [Windows.Input.Keyboard]::PreviewKeyUpEvent, [Windows.Input.KeyEventHandler] {
    param($s, $e)
    # Test du clavier : la touche y est seulement essayée.
    if ($e.Key -eq 'Snapshot' -and $script:SnipOnKey -and -not $SelfTest -and -not ($s.Tag -is [hashtable] -and $s.Tag.Hit)) { $script:SnipTimer.Stop(); $script:SnipTimer.Start() }
})
# F1 : aide, depuis n'importe quelle vue.
$Window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1' -and $script:HelpNode) { $e.Handled = $true; Select-Node $script:HelpNode } })
# Ctrl+F : recherche (diagnostic, ou dossier de l'outil) ; F5 : relancer l'analyse ou la vue ; Ctrl+Z (hors champ de
# saisie, vue Diagnostic) : annuler la dernière correction.
$Window.Add_PreviewKeyDown({
    param($s, $e)
    $ctrl = [bool]([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control)
    $inText = [Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.Primitives.TextBoxBase]
    if ($e.Key -eq 'F5' -and -not $ctrl -and -not $script:Running) { $e.Handled = $true; Invoke-RefreshShortcut }
    elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; Enter-SearchShortcut }
    elseif ($ctrl -and $e.Key -eq 'Z' -and -not $inText -and $script:View -eq 'Diag') { $e.Handled = $true; Invoke-DiagUndo }
})
if ($AuditMode) {
    $VersionText.Text += ' · MODE AUDIT'
    $VersionText.Foreground = Get-Brush '#E3A008'
    [void]$script:StartupNotes.Add('Mode audit (lecture seule) : corrections, annulations et paniers désactivés')
}
$BtnStartup.Add_Click({ Invoke-RunGuarded { Start-StartupRun } })
$BtnSession.Add_Click({ Invoke-RunGuarded { Start-SessionRun } })
# Reprise après redémarrage : proposée une fois la fenêtre affichée.
# Fenêtre lancée en administrateur depuis une session (-Panier) : le panier transmis démarre aussitôt.
$Window.Add_ContentRendered({
    if ($script:ResumeAsked) { return }
    $script:ResumeAsked = $true
    Complete-DeferredStartup
    if ($SelfTest) { [void]$Window.Dispatcher.BeginInvoke([Action]{ Invoke-SelfTest }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    elseif ($script:LaunchArgs -contains '-Panier') { Start-SharedBasket }
    elseif ($script:LaunchArgs -contains '-Selection') { Restore-Selection }
    else { Start-Resume }
})

$script:DeferInstalled = $true
Initialize-Inventory
$PosteSummary.Text = 'lecture du poste…'
Update-Basket
Update-ProfileButtons
# Ouverture sur la vue d'ensemble (état du poste ou du serveur en un coup d'œil).
Select-Node $script:OverviewNode
Write-Log "Analyse de $Root : $($script:Items.Count) élément(s) dans $(@($script:Folders.Values | Where-Object { $_.Items.Count }).Count) dossier(s)."
if (@($script:ExtraRoots).Count) { Write-Log "Dossiers de préparation ajoutés : $(@($script:ExtraRoots) -join ', ')" }
foreach ($note in $CatalogNotes) { Write-Log $note $(if ($note -match 'inconnu|illisible|introuvable|ignor') { 'WARN' } else { 'INFO' }) }
foreach ($note in $script:StartupNotes) { Write-Log "Attention : $note" 'WARN' }
Write-Log "Version $ToolVersion · $PSCommandPath"
# Une fois la fenêtre affichée (démarrage pas ralenti) : ménage, puis fiches pour Mes cours restées sur ce poste
# copiées sur la clé.
$Window.Add_ContentRendered({
    try { Clear-OldLogs } catch { Write-Log "  Ménage des anciens journaux interrompu : $($_.Exception.Message)" 'WARN' }
    try { Sync-FichesToKeys } catch { Write-Log "  Fiches pour Mes cours non copiées sur la clé : $($_.Exception.Message)" 'WARN' }
    # Intégrité de l'outil, corrections lancées au démarrage, place libre (tendance), points laissés en suspens.
    try { [void](Test-ToolIntegrity) } catch { Write-Log "Intégrité non vérifiée : $($_.Exception.Message)" 'WARN' }
    if (-not $SelfTest) { try { Read-ScheduledResults } catch { Write-Log "Résultats des corrections au démarrage non lus : $($_.Exception.Message)" 'WARN' } }
    if (-not $SelfTest) { try { Read-ServerWatchResult } catch { Write-Log "Résultat de la surveillance de nuit non lu : $($_.Exception.Message)" 'WARN' } }
    # Version plus récente dans le dossier commun (Réglage;Partage) : mise à jour proposée.
    try { Invoke-ShareUpdateCheck } catch { Write-Log "Mise à jour depuis le dossier commun non vérifiée : $($_.Exception.Message)" 'WARN' }
    # Version plus récente publiée en ligne (GitHub) : au plus une vérification par jour, installation en un clic.
    try { Invoke-OnlineUpdateCheck } catch { Write-Log "Mise à jour en ligne non vérifiée : $($_.Exception.Message)" 'WARN' }
    try { Save-DiskMeasure } catch { Write-Log "Mesure de la place libre non enregistrée : $($_.Exception.Message)" 'WARN' }
    # Mesures de départ de l'intervention (avant / après du rapport) : prises une fois, gardées 24 h.
    try { Save-SessionBaseline } catch { Write-Log "Mesures de départ non prises : $($_.Exception.Message)" 'WARN' }
    # Ce que l'outil sait de ce poste et de ce client (dernier passage, ce qui revient souvent).
    try { Write-PosteMemoryLog } catch { Write-Log "Mémoire des visites illisible : $($_.Exception.Message)" 'WARN' }
    try {
        $watch = @(Get-DiagWatchList)
        if ($watch.Count) { Write-Log ('À surveiller depuis la visite du {0:dd/MM/yyyy} : {1} point(s), voir Diagnostic.' -f ($watch | Sort-Object Date | Select-Object -Last 1).Date, $watch.Count) 'WARN' }
    }
    catch { }
    # Santé de la clé, sans rien écrire : seulement ce qui ne va pas.
    try {
        foreach ($r in @(Get-DiagKey -Quick | ForEach-Object { $_ } | Where-Object { $_.State -ne 'ok' })) {
            Write-Log "$($r.Label) : $($r.Detail)" $(if ($r.State -eq 'err') { 'ERROR' } else { 'WARN' })
            Show-Toast "$($r.Label) : à vérifier (journal, thème Clé USB du diagnostic)" $(if ($r.State -eq 'err') { 'err' } else { 'warn' })
        }
    }
    catch { }
    # Premier lancement sur ce compte : accueil (analyser le poste, mode explique-moi, aide).
    try { Show-FirstRunWelcome } catch { Write-Log "Accueil du premier lancement non affiché : $($_.Exception.Message)" 'WARN' }
})
if ($LightMode) { Write-Log 'Mode léger : animations d''ambiance désactivées (Bureau à distance ou carte graphique faible).' }

# Test automatique : fenêtre hors de l'écran, pas dans la barre des tâches, sans prendre la main sur le poste.
if ($SelfTest) {
    $Window.WindowStartupLocation = 'Manual'; $Window.Left = -32000; $Window.Top = -32000
    $Window.ShowInTaskbar = $false; $Window.ShowActivated = $false
    Write-Log 'Test automatique de l''interface (-Test) : fenêtre hors de l''écran, aucune correction.'
}
try { [void]$Window.ShowDialog() }
catch {
    Show-ConsoleWindow
    Add-Content -LiteralPath $LogFile -Value "FATAL $($_.Exception.Message)" -Encoding UTF8 -ErrorAction SilentlyContinue
    if ($SelfTest) { $script:SelfTestFailed = $true } else { (Show-XMessage ("Erreur inattendue :`n$($_.Exception.Message)`n`nJournal : $LogFile") ('XPhare') ('OK') ('Error')) | Out-Null }
}
finally { if ($script:Transcript) { Stop-Transcript | Out-Null } }
if ($SelfTest) { exit $(if ($script:SelfTestFailed -or $null -eq $script:SelfTestFailed) { 1 } else { 0 }) }
#endregion
