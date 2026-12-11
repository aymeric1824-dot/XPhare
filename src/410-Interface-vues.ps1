#region Interface - vues
function Start-TitleTransition {
    $script:EntranceIndex = 0
    foreach ($el in $Breadcrumb, $TitleBlock, $Subtitle) { Start-Entrance $el $script:EntranceIndex 8; $script:EntranceIndex++ }
}

function Show-Folder($Node) {
    $script:CurrentNode = $Node
    $script:View = 'Folder'
    $FolderTools.Visibility = if ($Node.Total) { 'Visible' } else { 'Collapsed' }
    $Breadcrumb.Text = (Get-NodeChain $Node | ForEach-Object { $_.Name.ToUpper() }) -join '  ›  '
    $TitleMain.Text = "$($Node.Name), "
    $TitleSub.Text = '{0} élément(s).' -f $Node.Total
    $Subtitle.Text = if ($Node -eq $script:SystemNode) { "Réglages Windows du $(if ($IsServer) { 'serveur' } else { 'poste' }). DÉJÀ ACTIF = réglage déjà en place." }
                     elseif ($Node -eq $script:WebNode) { 'Téléchargés au lancement depuis la source officielle, en dernière version. DÉJÀ INSTALLÉ = mis à jour. Liste : catalogue, lignes « Internet ».' }
                     elseif ($Node.Parent) { 'Tout le contenu du dossier et de ses sous-dossiers, regroupé par type.' }
                     else { '{0} dossier(s) · {1} élément(s) à la racine · la recherche porte sur tous les dossiers' -f $Node.Children.Count, $Node.Items.Count }
    $ContentPanel.Children.Clear()

    # Recherche : dans le dossier affiché, ou dans tout l'inventaire depuis la racine.
    $query = $SearchBox.Text.Trim()
    $global = $query -and $Node -eq $script:RootNode
    if ($query) {
        $pattern = '*' + [Management.Automation.WildcardPattern]::Escape($query) + '*'
        $pool = if ($global) { $script:Items } else { $Node.Items }
        $shown = @($pool | Where-Object { $_.Name -like $pattern -or $_.Desc -like $pattern -or $_.Folder.Name -like $pattern })
        $Subtitle.Text = '{0} résultat(s) pour « {1} »' -f $shown.Count, $query
    }
    else { $shown = @($Node.Items) }
    $script:Displayed = $shown
    $BtnAll.IsEnabled = $BtnNone.IsEnabled = ($shown.Count -gt 0 -and -not $script:Running)
    if (-not $script:SearchTyping) { Start-TitleTransition } else { $script:EntranceIndex = 0 }

    if ($Node.Children.Count -and -not $query) {
        Add-AnimatedContent (New-SectionHeader '00' 'Dossiers' 'E8B7')
        $wrap = New-Object Windows.Controls.WrapPanel
        $wrap.Margin = New-Object Windows.Thickness 0, 0, -12, 8
        foreach ($k in $Node.Children) {
            $tile = New-FolderTile $k
            [void]$wrap.Children.Add($tile)
            Start-Entrance $tile $script:EntranceIndex
            $script:EntranceIndex++
        }
        [void]$ContentPanel.Children.Add($wrap)
    }
    $num = 0
    $script:GroupHeaders.Clear()
    foreach ($sec in Get-Sections $shown) {
        $its = $sec.Items
        $num++
        $grid = New-Object Windows.Controls.Primitives.UniformGrid
        $grid.Columns = $script:CardColumns
        $grid.Margin = New-Object Windows.Thickness 0, 0, -12, 8
        Add-AnimatedContent (New-GroupHeader "0$num" $sec.Label $sec.Glyph $its $grid "$(if ($global) { '::recherche' } else { $Node.Path })>$($sec.Label)")
        $i = 0
        foreach ($it in $its) {
            $i++
            $card = New-ItemCard $it "$num.$i" -ShowWhere:$global
            [void]$grid.Children.Add($card)
            Start-Entrance $card $script:EntranceIndex
            $script:EntranceIndex++
        }
        [void]$ContentPanel.Children.Add($grid)
    }
    if ($query -and -not $shown.Count) { Add-EmptyMessage "Aucun élément ne correspond à « $query »." 'E721' }
    elseif (-not $Node.Total) { Add-EmptyMessage 'Aucun logiciel, pilote, script, raccourci ou favori détecté dans ce dossier.' 'E8B7' }
    elseif (-not $Node.Items.Count -and -not $query) { Add-EmptyMessage 'Choisissez un dossier ou utilisez la recherche.' 'E8B7' }
    $ContentScroll.ScrollToTop()
}

# Panier : liste dans l'ordre d'exécution, réordonnable par glisser-déposer.
# -Quiet : réaffichage après un déplacement, sans animation ni retour en haut.
function Show-Basket([switch]$Quiet) {
    $script:View = 'Basket'
    $FolderTools.Visibility = 'Collapsed'
    $queue = Get-Queue
    $y = $ContentScroll.VerticalOffset
    $Breadcrumb.Text = 'PANIER'
    $TitleMain.Text = 'Panier, '
    $TitleSub.Text = '{0} élément(s).' -f $queue.Count
    $Subtitle.Text = if ($script:ManualOrder) { 'Ordre personnalisé : glissez une ligne pour la déplacer.' }
                     else { 'Ordre automatique (logiciels › pilotes › scripts › raccourcis › favoris › Windows) : glissez une ligne pour le changer.' }
    # Favoris importés avant l'installation d'un logiciel (Chrome) : signalé.
    $kinds = @($queue | ForEach-Object Type)   # pas $types : PowerShell ignore la casse et masquerait $Types
    $firstFav = [array]::IndexOf($kinds, 'Bookmarks')
    if ($firstFav -ge 0 -and [Math]::Max([array]::LastIndexOf($kinds, 'Setup'), [array]::LastIndexOf($kinds, 'Web')) -gt $firstFav) { $Subtitle.Text += '  Attention : des favoris passent avant un logiciel (Chrome doit être installé avant).' }
    $ContentPanel.Children.Clear()
    if (-not $Quiet) { Start-TitleTransition }
    if (-not $queue.Count) { Add-EmptyMessage 'Le panier est vide : cochez des éléments dans les dossiers.' 'E7BF'; return }
    $add = if ($Quiet) { { param($e) [void]$ContentPanel.Children.Add($e) } } else { { param($e) Add-AnimatedContent $e } }
    # Boutons du panier : ordre automatique, validation des empreintes des installateurs.
    $tools = New-Object Windows.Controls.StackPanel
    $tools.Orientation = 'Horizontal'
    $tools.Margin = New-Object Windows.Thickness 0, 0, 0, 4
    $retryAll = New-RetryFailedButton
    if ($retryAll) { [void]$tools.Children.Add($retryAll) }
    if ($script:ManualOrder) {
        $reset = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="0,0,8,0">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7A7;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Rétablir l'ordre automatique" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
        $reset.Add_Click({ $script:ManualOrder = $null; Show-Basket -Quiet; Show-Toast 'Ordre automatique rétabli' 'info' })
        [void]$tools.Children.Add($reset)
    }
    $files = @(Get-CheckableFiles $queue)
    if ($files.Count) {
        $known = Get-ValidatedHashes
        $validated = @($files | Where-Object { $known.ContainsKey((Get-RelativeKey $_.Path)) }).Count
        $hash = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" ToolTip="Enregistre l'empreinte SHA-256 des installateurs et scripts du panier dans $(ConvertTo-XmlText $HashFile).&#x0a;Un fichier validé qui change ensuite est signalé avant lancement.">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8D7;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Valider les empreintes ($validated/$($files.Count) déjà validés)" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
        $hash.Add_Click({ Save-ValidatedHashes (Get-Queue); Show-Basket -Quiet })
        [void]$tools.Children.Add($hash)
    }
    $save = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="8,0,0,0" ToolTip="Ce panier, dans cet ordre, devient le démarrage lancé par le bouton DÉMARRAGE (enregistré dans $(ConvertTo-XmlText $StartupFile)).">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7E8;" FontFamily="$IconFont" FontSize="11" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Enregistrer comme démarrage" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
    $save.Add_Click({
        $sb = Get-ProfileBasket $StartupFile
        if ($sb -and $sb.Items.Count) {
            $a = Show-XMessage "Un démarrage de $($sb.Items.Count) élément(s) est déjà enregistré (par $($sb.By)).`n`nLe remplacer par ce panier ($((Get-Queue).Count) élément(s)) ?" 'XPhare · Démarrage' 'YesNo' 'Question'
            if ($a -ne 'Yes') { return }
        }
        Save-ProfileBasket $StartupFile 'Démarrage'
    })
    [void]$tools.Children.Add($save)
    $saveSession = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="8,0,0,0" ToolTip="Ce panier, dans cet ordre, devient la session lancée par le bouton SESSION pour chaque nouvel utilisateur (enregistrée dans $(ConvertTo-XmlText $SessionFile)).">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE77B;" FontFamily="$IconFont" FontSize="11" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Enregistrer comme session" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
    $saveSession.Add_Click({
        $ss = Get-ProfileBasket $SessionFile
        if ($ss -and $ss.Items.Count) {
            $a = Show-XMessage "Une session de $($ss.Items.Count) élément(s) est déjà enregistrée (par $($ss.By)).`n`nLa remplacer par ce panier ($((Get-Queue).Count) élément(s)) ?" 'XPhare · Session' 'YesNo' 'Question'
            if ($a -ne 'Yes') { return }
        }
        Save-ProfileBasket $SessionFile 'Session'
    })
    [void]$tools.Children.Add($saveSession)
    $remote = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="8,0,0,0" ToolTip="Lance ce panier sur d'autres postes du réseau du client, sans y aller : installateurs MSI, scripts, pilotes, logiciels Internet et mises à jour Windows (le reste se fait avec l'outil sur le poste). Suivi dans une fenêtre.">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7F4;" FontFamily="$IconFont" FontSize="11" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Lancer sur d'autres postes" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
    $remote.Add_Click({ Start-RemoteDeploy })
    [void]$tools.Children.Add($remote)
    if ($tools.Children.Count) { & $add $tools }
    & $add (New-SectionHeader '01' "Ordre d'exécution" 'E8CB')
    $i = 0
    foreach ($it in $queue) {
        $i++
        $row = New-BasketRow $it "$i"
        Enable-RowDrag $row
        & $add $row
    }
    if ($Quiet) { $ContentScroll.ScrollToVerticalOffset($y) } else { $ContentScroll.ScrollToTop() }
}

# Glisser-déposer d'une ligne du panier : repère d'insertion au-dessus ou au-dessous de la ligne survolée.
function Enable-RowDrag($Row) {
    $Row.AllowDrop = $true
    $Row.Add_PreviewMouseLeftButtonDown($Handlers.DragDown)
    $Row.Add_PreviewMouseMove($Handlers.DragMove)
    $Row.Add_PreviewMouseLeftButtonUp($Handlers.DragUp)
    $Row.Add_DragOver($Handlers.DragOver)
    $Row.Add_DragLeave($Handlers.DragLeave)
    $Row.Add_Drop($Handlers.Drop)
}

function Set-DropLine($Row, $Below) {
    $Row.FindName('LineTop').Visibility = if ($Below -eq $false) { 'Visible' } else { 'Hidden' }
    $Row.FindName('LineBottom').Visibility = if ($Below -eq $true) { 'Visible' } else { 'Hidden' }
}

function Move-BasketItem($Item, $Target, [bool]$After) {
    $list = New-Object System.Collections.ArrayList
    $queue = Get-Queue   # l'affectation déroule le tableau renvoyé (un foreach direct le verrait comme un seul élément)
    foreach ($q in $queue) { if ($q -ne $Item) { [void]$list.Add($q) } }
    $i = $list.IndexOf($Target)
    if ($i -lt 0) { return }
    $i += [int]$After
    $list.Insert($i, $Item)
    $script:ManualOrder = $list
    Show-Basket -Quiet
}

function Show-Check {
    $script:View = 'Check'
    $FolderTools.Visibility = 'Collapsed'
    $Breadcrumb.Text = $CheckLabel.ToUpper()
    $TitleMain.Text = "$CheckLabel, "
    $TitleSub.Text = 'analyse…'
    $Subtitle.Text = 'Vérifications de fin de préparation, à jour au moment de l''affichage.'
    $ContentPanel.Children.Clear()
    Start-TitleTransition
    Add-AnimatedContent (New-Skeleton 7)
    # Analyse lancée à côté, sans attendre : la vue rend la main tout de suite (l'arborescence finit de traiter le clic)
    # et les résultats s'affichent à leur arrivée. Attendre ici, pendant le clic, faisait revenir l'arborescence sur le
    # contrôle du poste quand on choisissait une autre vue entre-temps. Un contrôle relancé ou une autre vue rend celui-ci obsolète.
    $token = [guid]::NewGuid()
    $script:CheckToken = $token
    $BtnRun.IsEnabled = $false
    Start-InBackground -Functions 'Get-PosteChecks', 'Get-BitLockerState', 'Get-WindowsSupportEnd', 'Get-ServerSupportEnd', 'Get-ExpectedAntivirusState', 'Get-LocalAccountState', 'Get-LocalAdminNames', 'Get-OldDrivers', 'Get-OldDriverRow' -MaxMinutes 15 `
        -Variables @{ IsAdmin = $IsAdmin; WindowsSupportEnd = $WindowsSupportEnd; LastRun = $script:LastRun; ExpectedAntivirus = $ExpectedAntivirus; DriverChecked = (Get-DriverCheckDate) } `
        -Script { Get-PosteChecks $LastRun } -State @{ Token = $token } -OnDone {
            param($Result, $State)
            $BtnRun.IsEnabled = -not $script:Running
            if ($script:CheckToken -ne $State.Token -or $script:View -ne 'Check') { return }
            $checks = @($Result | Where-Object { $_ })
            if (-not $checks.Count) { $ContentPanel.Children.Clear(); Add-AnimatedContent (New-ServerText 'Contrôle impossible : aucun résultat (voir le journal). Relancer le contrôle.' '#E3A008' 13); return }
            Complete-Check $checks $State.Token
        }
}

# Résultats du contrôle du poste, affichés à la fin de l'analyse.
function Complete-Check($checks, $token) {
    $ContentPanel.Children.Clear()
    $script:LastChecks = $checks
    Update-Alerts
    $script:LastAlerts = @($script:Alerts)
    # Fin de panier : fiche pour Mes cours (et fiche client) écrite sans attendre le bouton, pour ne jamais l'oublier.
    # Écrite une fois le contrôle affiché et la fenêtre libre (instantané des logiciels et du Store : 2 à 3 s) : le
    # technicien lit le bilan tout de suite, la fiche suit (message à la fin).
    if ($script:AutoFiche) {
        $script:AutoFiche = $false
        [void]$Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{
            try {
                $null = Export-InterventionSheet
                $ficheMsg = Get-FicheToast $script:MesCoursFiles (@(Get-KeyFicheDirs) + @(if (Test-ToolOnKey) { $FicheKeyDir }))
                Show-Toast $ficheMsg.Text $ficheMsg.Kind
            }
            catch { Write-Log "Fiche pour Mes cours non créée : $($_.Exception.Message)" 'WARN'; Show-Toast 'Fiche pour Mes cours non créée (voir le journal)' 'err' }
        })
    }
    $warn = @($checks | Where-Object State -eq 'warn').Count
    $err = @($checks | Where-Object State -eq 'err').Count
    $TitleSub.Text = if ($warn + $err) { '{0} point(s) à vérifier.' -f ($warn + $err) } else { 'tout est en ordre.' }
    $bar = New-Xaml @"
<StackPanel XMLNS Orientation="Horizontal" Margin="0,0,0,4">
  <Button Name="Again" Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="0,0,10,0">
    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Relancer le contrôle" VerticalAlignment="Center"/></StackPanel>
  </Button>
  <Button Name="Sheet" Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11"
          ToolTip="Page imprimable pour le client : poste, travaux réalisés, logiciels, contrôle et diagnostic. Enregistrée dans $(ConvertTo-XmlText $SheetDir).">
    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE749;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Fiche d'intervention" VerticalAlignment="Center"/></StackPanel>
  </Button>
  <Button Name="Client" Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" Margin="10,0,0,0"
          ToolTip="Page simple, sans jargon, pour l'utilisateur du poste : ce qui a été fait, ce qu'il reste à prévoir, conseils.">
    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE77B;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Page pour le client" VerticalAlignment="Center"/></StackPanel>
  </Button>
</StackPanel>
"@
    $bar.FindName('Again').Add_Click({ Show-Check })
    $bar.FindName('Sheet').Add_Click({ Open-InterventionSheet })
    $bar.FindName('Client').Add_Click({ [void](Export-ClientHandover) })
    $retryAll = New-RetryFailedButton
    if ($retryAll) { $retryAll.Margin = New-Object Windows.Thickness 10, 0, 0, 0; [void]$bar.Children.Add($retryAll) }
    Add-AnimatedContent $bar
    # Bilan du dernier panier : ce qui est fait, ce qui a échoué (raison et solution), ce qui reste, le redémarrage.
    $lr = $script:LastRun
    if ($lr -and @($lr.Items).Count) {
        $okN = @($lr.Items | Where-Object State -eq 'OK').Count
        $errItems = @($lr.Items | Where-Object State -eq 'Erreur')
        $dur = if ($lr.Duration) { " · $(if ($lr.Retry) { 'relance : ' })durée $(Format-Duration $lr.Duration)" } else { '' }
        Add-AnimatedContent (New-SectionHeader 'B' ("Bilan du panier · terminé à {0:HH:mm}{1}" -f $lr.Ended, $dur) 'E9F9')
        $okNames = @($lr.Items | Where-Object State -eq 'OK' | ForEach-Object Name)
        if ($okN) { Add-AnimatedContent (New-CheckRow ([pscustomobject]@{ Label = "$okN élément(s) terminé(s)"; State = 'ok'; Detail = (($okNames | Select-Object -First 12) -join ' · ') + $(if ($okNames.Count -gt 12) { " · +$($okNames.Count - 12)" }) })) }
        foreach ($e in $errItems) {
            # Résultat « … · Solution : … » : la solution passe sur sa propre ligne.
            $why, $sol = "$($e.Result)" -split '\s*·?\s*Solution\s*:\s*', 2
            $row = [pscustomobject]@{ Label = "En erreur : $($e.Name)"; State = 'err'; Detail = $why }
            $row | Add-Member NoteProperty Solution $(if ($sol) { $sol } else { 'bouton « Relancer les erreurs » ci-dessus ; si l''erreur revient, « Rapport de dépannage » (en-tête du journal)' })
            Add-AnimatedContent (New-CheckRow $row)
        }
        $redo = @($lr.Items | Where-Object { $_.Redo -and $_.State -ne 'Erreur' } | ForEach-Object Name)
        if ($redo.Count) { Add-AnimatedContent (New-CheckRow ([pscustomobject]@{ Label = 'Mises à jour à refaire'; State = 'warn'; Detail = "D'autres mises à jour apparaissent souvent après un redémarrage : $($redo -join ', ')"; Solution = 'redémarrer puis relancer ces éléments (ou les passages automatiques des mises à jour)' })) }
        if ($lr.Reboot -or (Test-RebootPending)) {
            $rb = [pscustomobject]@{ Label = 'Redémarrage nécessaire'; State = 'warn'; Detail = 'Des installations attendent un redémarrage pour se terminer'; Solution = 'redémarrer le poste avant de le rendre, puis relancer le contrôle' }
            $rb | Add-Member NoteProperty Fix 'Reboot'
            Add-AnimatedContent (New-CheckRow $rb)
        }
    }
    # Alertes en tête, comptées dans la santé du poste.
    if ($script:LastAlerts.Count) {
        Add-AnimatedContent (New-SectionHeader '00' "Alertes · $($script:LastAlerts.Count)" 'E7BA')
        foreach ($a in $script:LastAlerts) { Add-AnimatedContent (New-CheckRow $a) }
    }
    Add-AnimatedContent (New-HealthGauge (@($checks) + @($script:LastAlerts)))
    Add-AnimatedContent (New-SectionHeader '01' ('{0} OK · {1} à vérifier · {2} erreur(s)' -f ($checks.Count - $warn - $err), $warn, $err) 'E9D5')
    foreach ($c in $checks) { Add-AnimatedContent (New-CheckRow $c) }
    Write-Log ("$CheckLabel : {0} OK, {1} à vérifier, {2} erreur(s)." -f ($checks.Count - $warn - $err), $warn, $err)
    foreach ($c in $checks | Where-Object State -ne 'ok') { Write-Log "  $($c.Label) : $($c.Detail)" 'WARN' }

    Add-AnimatedContent (New-SectionHeader '02' 'Tests manuels du matériel' 'E950')
    Add-AnimatedContent (New-HardwareTestPanel)

    # Changements depuis l'instantané pris au premier lancement du panier.
    $changes = Get-SnapshotChanges
    if ($script:CheckToken -ne $token -or $script:View -ne 'Check') { return }
    if ($changes) {
        Add-AnimatedContent (New-SectionHeader '03' ('Changements depuis le {0:dd/MM à HH:mm}' -f $changes.Date) 'E81C')
        foreach ($r in $changes.Rows) { Add-AnimatedContent (New-CheckRow $r) }
        $reset = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="12,7" FontSize="11" HorizontalAlignment="Left" Margin="0,4,0,8" ToolTip="Prend l'état actuel du poste comme nouveau point de départ">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE722;" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Nouvel instantané" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
        $reset.Add_Click({ Save-PosteSnapshot -Force; Show-Check })
        Add-AnimatedContent $reset
    }
    else {
        Add-AnimatedContent (New-SectionHeader '03' 'Changements' 'E81C')
        Add-AnimatedContent (New-CheckRow ([pscustomobject]@{ Label = 'Aucun instantané'; State = 'ok'; Detail = 'Il sera pris au premier lancement du panier : ce qui sera installé, retiré ou mis à jour s''affichera ici.' }))
    }
    $ContentScroll.ScrollToTop()
}

