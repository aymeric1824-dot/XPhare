#region Utilitaires
$BrushConv = New-Object Windows.Media.BrushConverter
# Thème clair : la palette sombre est convertie au passage (fenêtres créées par New-Xaml, fenêtre principale, pinceaux de
# Get-Brush). Couleur d'accent gardée ; fonds sombres → clairs, textes clairs → foncés, couleurs d'état assombries pour rester
# lisibles sur fond clair. Choix lu au lancement (bouton Apparence : effet au prochain lancement).
$ThemeKey = 'HKCU:\Software\XPhare\Affichage'
$script:LightTheme = "$((Get-ItemProperty $ThemeKey -ErrorAction SilentlyContinue).Theme)" -eq 'Clair'
$LightPalette = @{
    '0E0E10' = 'F3F3F6'; '0A0A0C' = 'FFFFFF'; '0B0B0D' = 'FFFFFF'; '131316' = 'FFFFFF'; '17171B' = 'F0F0F4'; '1A1A1F' = 'EAEAEF'; '1C1C21' = 'E6E6EB'
    '1E1E23' = 'E2E2E8'; '24242A' = 'D6D6DD'; '2E2E35' = 'CBCBD3'; '34343C' = 'C3C3CC'; '3A3A42' = 'BBBBC4'; 'F4F4F6' = '1B1B1F'; 'E6E6EA' = '26262B'
    'D8D8DE' = '2E2E35'; 'C8C8CE' = '3A3A42'; 'B4B4BC' = '45454D'; '9A9AA3' = '55555E'; '8A8A94' = '5E5E68'; '7A7A84' = '6A6A74'; '5C5C66' = '84848E'
    '3FB950' = '1A7F37'; '5FBF77' = '1A7F37'; 'E3A008' = '9A6700'; 'F0A020' = '9A6700'; 'FF6A60' = 'C4281C'; 'FF3B30' = 'D1242F'; 'FF4D40' = 'C4281C'
    '16301D' = 'DDF3E3'; '1F4D2A' = 'BFE3C8'; '3A2C0A' = 'FBEBC8'; '5A4310' = 'E5C67A'; '3A1212' = 'FBE0DE'; '3A0E0C' = 'FBE0DE'; '4A1210' = 'F0C4C0'; '8A0E0A' = 'E8A29C'
    'A8A8B0' = '3F3F47'; 'C8C8D0' = '3A3A42'; '4A4A52' = 'A9A9B2'; '1E1E24' = 'E1E1E7'; '18181D' = 'ECECF0'; '18181C' = 'ECECF0'; '16161A' = 'F0F0F4'; '22222A' = 'DCDCE2'
    '2A2A30' = 'D2D2D8'; '151316' = 'F1F1F4'; '14261A' = 'E0F2E5'; '1A1214' = 'F6E6E6'; '2A1213' = 'F6DCDA'; '2A1214' = 'F6DCDA'; '2A0B0A' = 'F6DCDA'; '3A1214' = 'F2CFCC'; '5A1A18' = 'EBB4AF'
}
function Convert-ThemeColors([string]$Text) {
    # Couleur de marque (catalogue, ligne Marque;Couleur) : remplace le rouge d'accent partout, transparence gardée.
    if ($Brand.Color -ne $DefaultBrandColor) { $Text = $Text -replace '(?i)(#(?:[0-9A-F]{2})?)0067C0\b', ('${1}' + $Brand.Color.Substring(1)) }
    if (-not $script:LightTheme) { return $Text }
    $accent = $Brand.Color.Substring(1).ToUpper()
    [regex]::Replace($Text, '#([0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})\b', {
        param($m)
        $rgb = $m.Groups[2].Value.ToUpper()
        $a = $m.Groups[1].Value
        # Voiles blancs translucides (fond des boutons) : voiles sombres ; halos rouges : trois fois plus discrets sur fond clair.
        if ($a -and $rgb -eq 'FFFFFF' -and $a.ToUpper() -ne 'FF') { return "#$($a)000000" }
        if ($a -and $rgb -eq $accent) { return '#{0:X2}{1}' -f [int]([Convert]::ToInt32($a, 16) / 3), $accent }
        if (-not $LightPalette.ContainsKey($rgb)) { return $m.Value }
        # Fonds translucides sombres (#B30B0B0D…) : gardent leur transparence, en clair.
        "#$a$($LightPalette[$rgb])"
    })
}
function Get-Brush([string]$Hex) { $BrushConv.ConvertFromString((Convert-ThemeColors $Hex)) }

# Rapports HTML (fiche, aide, surveillance, analyse à distance) : couleur et nom de la marque du catalogue.
function ConvertTo-BrandHtml([string]$Html) {
    if ($Brand.Color -ne $DefaultBrandColor) { $Html = $Html -replace '(?i)#0067C0\b', $Brand.Color }
    # Seuls & < > " sont échappés : les lettres accentuées restent lisibles dans le source du rapport.
    $name = $Brand.Name.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
    $Html.Replace('<div class="brand">XPhare<i>', ('<div class="brand">{0}<i>' -f $name))
}

$XmlNs = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
function New-Xaml([string]$Xaml) { [Windows.Markup.XamlReader]::Parse((Convert-ThemeColors $Xaml.Replace('XMLNS', $XmlNs))) }

function ConvertTo-XmlText([string]$s) {
    $s = [Security.SecurityElement]::Escape($s)
    if ($s.StartsWith('{')) { $s = '{}' + $s }   # sinon interprété comme extension XAML
    $s
}

function Update-UI {
    $Window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Background)
}

# Attente qui laisse la fenêtre entièrement réactive : boucle de messages de WPF (rendu, défilement, survol,
# animations) jusqu'à ce que $Until renvoie vrai, testé toutes les $Ms millisecondes. Remplace « traiter les
# messages puis dormir », qui ne laissait la fenêtre vivre que par à-coups. $State : données utiles à $Until.
function Wait-Ui([hashtable]$State, [scriptblock]$Until, [int]$Ms = 40) {
    if (& $Until $State) { return }
    $frame = New-Object Windows.Threading.DispatcherFrame
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds($Ms)
    $tm.Tag = @{ Until = $Until; State = $State; Frame = $frame }
    $tm.Add_Tick({
        param($s)
        $x = $s.Tag
        $done = try { & $x.Until $x.State } catch { Write-Log "Attente interrompue sur une erreur : $($_.Exception.Message)" 'ERROR'; $true }
        if ($done) { $s.Stop(); $x.Frame.Continue = $false }
    })
    $tm.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $tm.Stop() }
}

# Lance un traitement long dans un espace d'exécution séparé et rend la main aussitôt : $OnDone (résultat, $State)
# est appelé par la fenêtre à la fin. Pour une vue qui ne doit pas bloquer l'action qui l'a ouverte (clic).
# $MaxMinutes : au-delà, traitement abandonné ($OnDone reçoit $null) : un service de Windows bloqué (WMI, partage qui ne
# répond plus) laissait sinon l'outil en attente jusqu'à sa fermeture. 0 = sans limite.
function Start-InBackground([string[]]$Functions, [hashtable]$Variables, [scriptblock]$Script, [scriptblock]$OnDone, [hashtable]$State, [double]$MaxMinutes = 0) {
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($f in $Functions) { $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $f, (Get-Item "function:$f").Definition)) }
    foreach ($k in $Variables.Keys) { $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry $k, $Variables[$k], '')) }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($Script.ToString())
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(50)
    $tm.Tag = @{ PS = $ps; RS = $rs; H = $ps.BeginInvoke(); OnDone = $OnDone; State = $State; Max = $MaxMinutes
                 Limit = $(if ($MaxMinutes) { (Get-Date).AddMinutes($MaxMinutes) } else { [datetime]::MaxValue }) }
    $tm.Add_Tick({
        param($s)
        $x = $s.Tag
        if (-not $x.H.IsCompleted) {
            if ((Get-Date) -lt $x.Limit) { return }
            # Pas de Dispose : il attendrait la fin de l'appel bloqué, dans la fenêtre. Arrêt demandé, sans l'attendre.
            $s.Stop()
            [void]$x.PS.BeginStop($null, $null)
            Write-Log "Traitement en arrière-plan abandonné : aucune réponse de Windows après $($x.Max) minutes." 'ERROR'
            & $x.OnDone $null $x.State
            return
        }
        $s.Stop()
        $r = $null
        try { $r = $x.PS.EndInvoke($x.H) } catch { Write-Log "Traitement en arrière-plan interrompu : $($_.Exception.Message)" 'ERROR' }
        finally { $x.PS.Dispose(); $x.RS.Dispose() }
        & $x.OnDone $r $x.State
    })
    $tm.Start()
}

# Exécute un traitement long dans un espace d'exécution séparé, sans figer l'interface.
# Les fonctions et variables nécessaires y sont copiées ; renvoie la sortie du script.
# $MaxMinutes : au-delà, traitement abandonné et erreur renvoyée (0 = sans limite).
function Invoke-InBackground([string[]]$Functions, [hashtable]$Variables, [scriptblock]$Script, [double]$MaxMinutes = 0) {
    $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($f in $Functions) { $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry $f, (Get-Item "function:$f").Definition)) }
    foreach ($k in $Variables.Keys) { $iss.Variables.Add((New-Object Management.Automation.Runspaces.SessionStateVariableEntry $k, $Variables[$k], '')) }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'   # objets COM (Shell.Application)
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($Script.ToString())
    $late = $false
    try {
        $h = $ps.BeginInvoke()
        $limit = if ($MaxMinutes) { (Get-Date).AddMinutes($MaxMinutes) } else { [datetime]::MaxValue }
        Wait-Ui -State @{ H = $h; Limit = $limit } -Until { param($st) $st.H.IsCompleted -or (Get-Date) -ge $st.Limit }
        if (-not $h.IsCompleted) { $late = $true; throw "aucune réponse de Windows après $MaxMinutes minutes (service bloqué ?) : redémarrer le poste puis relancer" }
        $out = $ps.EndInvoke($h)
        $script:LastBackgroundErrors = $ps.Streams.Error.Count
        $script:LastBackgroundError = if ($ps.Streams.Error.Count) { "$($ps.Streams.Error[0])" } else { '' }
        $out
    }
    # Abandonné : pas de Dispose (il attendrait la fin de l'appel bloqué), seulement l'arrêt demandé.
    finally { if ($late) { [void]$ps.BeginStop($null, $null) } else { $ps.Dispose(); $rs.Dispose() } }
}

# Journal affiché : toutes les lignes sont gardées (5 000 dernières) ; le filtre (tout, alertes, erreurs, texte cherché)
# choisit celles qui s'affichent. Le fichier journal, lui, reçoit tout.
$script:LogEntries = New-Object System.Collections.Generic.List[object]
$script:LogFilter = 'all'
$script:LogQuery = ''
function Test-LogShown($Entry) {
    if ($script:LogFilter -eq 'warn' -and $Entry.Level -notin 'WARN', 'ERROR') { return $false }
    if ($script:LogFilter -eq 'err' -and $Entry.Level -ne 'ERROR') { return $false }
    -not $script:LogQuery -or $Entry.Line.IndexOf($script:LogQuery, [StringComparison]::OrdinalIgnoreCase) -ge 0
}
function Update-LogView {
    $shown = @($script:LogEntries | Where-Object { Test-LogShown $_ } | Select-Object -Last 2000)
    $LogBox.Text = if ($shown.Count) { (($shown | ForEach-Object Line) -join "`r`n") + "`r`n" } else { "(aucune ligne ne correspond au filtre)`r`n" }
    $LogBox.ScrollToEnd()
    foreach ($b in $LogFilterAll, $LogFilterWarn, $LogFilterErr) {
        $on = $b.Tag -eq $script:LogFilter
        $b.BorderBrush = Get-Brush $(if ($on) { '#0067C0' } else { '#24242A' })
        $b.Foreground = Get-Brush $(if ($on) { '#F4F4F6' } else { '#9A9AA3' })
    }
}
function Get-LogText { ($script:LogEntries | ForEach-Object Line) -join "`r`n" }

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $Message
    $entry = [pscustomobject]@{ Level = $Level; Line = $line }
    if ($Level -eq 'ERROR') { $script:SelfTestErrors++ }
    $script:LogEntries.Add($entry)
    if ($script:LogEntries.Count -gt 5000) { $script:LogEntries.RemoveRange(0, 1000) }
    if (Test-LogShown $entry) { $LogBox.AppendText("$line`r`n"); $LogBox.ScrollToEnd() }
    Add-Content -LiteralPath $LogFile -Value "$Level $line" -Encoding UTF8 -ErrorAction SilentlyContinue
    # Panneau « En cours » : dernier message de l'élément (préfixe « [nom] » des files, sinon l'élément de la fenêtre).
    if ($script:FollowRun -and $Message -match '^\s+(?:\[(.+?)\] )?(.+)$') {
        $who = $Matches[1]; $what = $Matches[2]
        $it = if ($who) { @($script:FollowRun.Active | Where-Object { $_.Name -eq $who })[0] } else { $script:CurrentItem }
        if ($it -and $what -notmatch '^(OK|ERREUR) \(') { $it.FollowLast = $what; Update-FollowCard $it }
    }
    Update-UI
}

# Pastille d'état d'une carte : texte, couleur, fond. EN COURS clignote doucement.
function Set-ItemState($Item, [string]$State) {
    $map = @{
        Cours  = 'EN COURS', '#FFFFFF', '#0067C0'
        OK     = '✓ TERMINÉ', '#3FB950', '#16301D'
        Erreur = '✕ ERREUR', '#FF6A60', '#3A1212'
    }
    $Item.State = $State
    if ($Item.RetryButton) {
        $Item.RetryButton.Visibility = if ($State -eq 'Erreur') { 'Visible' } else { 'Collapsed' }
        $Item.RetryButton.ToolTip = "Relancer cet élément seul`n$($Item.Result)"
    }
    if (-not $Item.StatusText) { return }
    $style = $map[$State]
    if (-not $style -and $Item.Installed -eq 'INTROUVABLE') { $style = '! INTROUVABLE', '#E3A008', '#3A2C0A' }
    elseif (-not $style -and $Item.Installed) { $style = "✓ $($Item.Installed)", '#5FBF77', '#14261A' }
    $box = $Item.StatusBox
    $box.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
    # Icône tournante d'un état « en cours » précédent : retirée, le texte reprend sa place.
    if ($box.Child -ne $Item.StatusText) {
        # Rotation arrêtée : une animation sans fin, même hors de l'écran, ferait redessiner la fenêtre en continu.
        $box.Child.Children[0].RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null)
        $box.Child.Children.Clear(); $box.Child = $Item.StatusText
    }
    if (-not $style) { $box.Visibility = 'Collapsed'; return }
    $box.Visibility = 'Visible'
    $Item.StatusText.Text = $style[0]
    $Item.StatusText.Foreground = Get-Brush $style[1]
    $box.Background = Get-Brush $style[2]
    if ($LightMode -or $State -notin 'Cours', 'OK', 'Erreur') { return }
    if (-not ($box.RenderTransform -is [Windows.Media.TransformGroup])) {
        $tg = New-Object Windows.Media.TransformGroup
        $tg.Children.Add((New-Object Windows.Media.ScaleTransform)); $tg.Children.Add((New-Object Windows.Media.TranslateTransform))
        $box.RenderTransform = $tg; $box.RenderTransformOrigin = New-Object Windows.Point 0.5, 0.5
    }
    $scale = $box.RenderTransform.Children[0]; $move = $box.RenderTransform.Children[1]
    switch ($State) {
        # En cours : icône qui tourne devant le texte.
        'Cours' {
            $spin = New-Object Windows.Controls.TextBlock
            $spin.Text = [string][char]0xE72C; $spin.FontFamily = New-Object Windows.Media.FontFamily $IconFont; $spin.FontSize = 9
            $spin.Foreground = Get-Brush '#FFFFFF'; $spin.VerticalAlignment = 'Center'; $spin.Margin = New-Object Windows.Thickness 0, 0, 5, 0
            $spin.RenderTransformOrigin = New-Object Windows.Point 0.5, 0.5; $spin.RenderTransform = New-Object Windows.Media.RotateTransform
            # Rotation seulement tant que l'icône est affichée (vue changée pendant le panier : arrêtée).
            $spin.Add_Loaded({ param($s) $turn = New-Animation 0 360 900; $turn.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever; $s.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $turn) })
            $spin.Add_Unloaded({ param($s) $s.RenderTransform.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $null) })
            $box.Child = $null
            $row = New-Object Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'
            [void]$row.Children.Add($spin); [void]$row.Children.Add($Item.StatusText)
            $box.Child = $row
        }
        # Terminé : l'étiquette grossit puis revient en place avec un rebond.
        'OK' {
            $back = New-Object Windows.Media.Animation.BackEase; $back.EasingMode = 'EaseOut'; $back.Amplitude = 0.7
            foreach ($p in [Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty) { $a = New-Animation 1.45 1 420; $a.EasingFunction = $back; $scale.BeginAnimation($p, $a) }
        }
        # Erreur : l'étiquette tremble.
        'Erreur' {
            $shake = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
            $t = 0; foreach ($x in 0, -6, 6, -5, 5, -3, 3, 0) { [void]$shake.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame $x, ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($t))))); $t += 55 }
            $move.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $shake)
        }
    }
}

function New-Animation([double]$From, [double]$To, [int]$Ms, [int]$DelayMs = 0, [switch]$Ease) {
    $a = New-Object Windows.Media.Animation.DoubleAnimation
    $a.From = $From
    $a.To = $To
    $a.Duration = [Windows.Duration][TimeSpan]::FromMilliseconds($Ms)
    if ($DelayMs) { $a.BeginTime = [TimeSpan]::FromMilliseconds($DelayMs) }
    if ($Ease) { $e = New-Object Windows.Media.Animation.CubicEase; $e.EasingMode = 'EaseOut'; $a.EasingFunction = $e }
    $a
}

# Apparition en fondu + glissement vers le haut, décalée selon l'ordre d'affichage.
function Start-Entrance($Element, [int]$Index = 0, [double]$Offset = 14) {
    # Au-delà des premiers éléments (sous la partie visible), pas d'animation : coûteuse et invisible.
    if ($LightMode -or $Index -gt 20) { return }
    # Décalage court et plafonné : une page pleine est en place en moins d'un demi-seconde.
    $delay = [Math]::Min($Index, 16) * 12
    $shift = New-Object Windows.Media.TranslateTransform 0, $Offset
    $Element.RenderTransform = $shift
    $Element.Opacity = 0
    $Element.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Animation 0 1 200 $delay))
    $shift.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Animation $Offset 0 260 $delay -Ease))
}

function Show-Toast([string]$Text, [string]$Kind = 'ok') {
    $colors = @{ ok = '#3FB950'; warn = '#E3A008'; err = '#FF6A60'; info = '#9A9AA3' }
    $glyphs = @{ ok = [char]0xE73E; warn = [char]0xE7BA; err = [char]0xE783; info = [char]0xE946 }
    $ToastText.Text = $Text
    $ToastIcon.Text = $glyphs[$Kind]
    $ToastIcon.Foreground = Get-Brush $colors[$Kind]
    $ToastBar.Background = Get-Brush $colors[$Kind]
    $fade = New-Object Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    foreach ($kf in @(@(0, 0), @(200, 1), @(2800, 1), @(3200, 0))) {
        [void]$fade.KeyFrames.Add((New-Object Windows.Media.Animation.LinearDoubleKeyFrame $kf[1], ([Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($kf[0])))))
    }
    $Toast.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
    $Toast.RenderTransform.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, (New-Animation 16 0 300 0 -Ease))
}

# Processus du poste, lus une seule fois pour toutes les attentes en cours (files simultanées comprises : la table
# est partagée) et relus au plus toutes les 2 s. Avant, chaque tâche en attente relisait toute la liste toutes les
# 1,5 s : plusieurs lectures lourdes par seconde pendant tout le panier.
$ProcessSnapshot = [hashtable]::Synchronized(@{ At = [datetime]::MinValue; List = @(); Kids = @{}; Ids = @{} })
function Get-ProcessSnapshot {
    $s = $ProcessSnapshot
    if (((Get-Date) - $s.At).TotalSeconds -lt 2) { return $s }
    $list = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, UserModeTime, KernelModeTime, ReadTransferCount, WriteTransferCount -ErrorAction SilentlyContinue)
    $kids = @{}; $ids = @{}
    foreach ($p in $list) {
        $ids[[int]$p.ProcessId] = $p
        $k = [int]$p.ParentProcessId
        if (-not $kids.ContainsKey($k)) { $kids[$k] = New-Object System.Collections.Generic.List[int] }
        $kids[$k].Add([int]$p.ProcessId)
    }
    # Remplacés d'un coup : une autre file qui lit en même temps voit l'ancienne liste ou la nouvelle, jamais un mélange.
    $s.List = $list; $s.Kids = $kids; $s.Ids = $ids; $s.At = Get-Date
    $s
}

# Tous les descendants (enfants, petits-enfants…) des processus donnés.
function Get-ChildPids([int[]]$Parents) {
    $snap = Get-ProcessSnapshot
    $kids = $snap.Kids
    $found = New-Object 'System.Collections.Generic.HashSet[int]'
    $frontier = New-Object System.Collections.Generic.Queue[int]
    foreach ($p in $Parents) { $frontier.Enqueue($p) }
    while ($frontier.Count) {
        $p = $frontier.Dequeue()
        if (-not $kids.ContainsKey($p)) { continue }
        foreach ($c in $kids[$p]) { if ($c -ne $p -and $found.Add($c)) { $frontier.Enqueue($c) } }
    }
    $found   # énuméré : un identifiant par élément, à parcourir avec foreach
}

# Processus encore présents parmi ceux donnés (d'après la liste partagée).
function Get-AlivePids([int[]]$Ids) { $known = (Get-ProcessSnapshot).Ids; @($Ids | Where-Object { $known.ContainsKey([int]$_) }) }

# Installation bloquée : activité (processeur + disque) des processus suivis, relevée toutes les 15 s.
# Sans activité depuis $StallMinutes, une seule alerte : l'installateur attend souvent une réponse
# dans une fenêtre passée derrière les autres.
$StallMinutes = 5
function Get-ProcessActivity([int[]]$Ids) {
    if (-not $Ids.Count) { return $null }
    $known = (Get-ProcessSnapshot).Ids
    $cpu = 0.0; $io = 0.0
    foreach ($i in $Ids) {
        $p = $known[[int]$i]
        if (-not $p) { continue }
        $cpu += [double]$p.UserModeTime + [double]$p.KernelModeTime
        $io += [double]$p.ReadTransferCount + [double]$p.WriteTransferCount
    }
    @{ Cpu = $cpu / 1e4; Io = $io }   # millisecondes, octets
}

# -Quiet : état seulement (Warned), sans message : l'appelant décide (scripts suivis, cf. Start-AndWait).
function Test-Stall($State, [int[]]$Ids, [string]$Name, [switch]$Quiet) {
    if (((Get-Date) - $State.Checked).TotalSeconds -lt 15) { return }
    $State.Checked = Get-Date
    $a = Get-ProcessActivity $Ids
    if (-not $a) { return }
    # Mêmes processus seulement : un processus apparu ou disparu (nouvel installateur) compte comme une activité.
    $key = (@($Ids) | Sort-Object) -join ','
    $idle = $State.Last -and $State.LastKey -eq $key -and ($a.Cpu - $State.Last.Cpu) -lt 1500 -and ($a.Io - $State.Last.Io) -lt 1MB
    $State.Last = $a; $State.LastKey = $key
    if (-not $idle) { $State.Since = Get-Date; $State.Warned = $false; return }
    if ($State.Warned -or ((Get-Date) - $State.Since).TotalMinutes -lt $StallMinutes) { return }
    $State.Warned = $true
    if ($Quiet) { return }
    Write-Log "  Aucune activité depuis $StallMinutes min ($Name) : l'installateur attend peut-être une réponse dans une fenêtre, parfois cachée derrière les autres." 'WARN'
    Show-Toast "$Name : plus d'activité depuis $StallMinutes min, vérifier ses fenêtres" 'warn'
    $StatusText.Text = "À vérifier · $Name ne progresse plus"
    Send-Attention
}

# Attentes en cours (une par élément, files simultanées comprises) : identifiant → nom, interruption demandée.
# Le bouton « Ne plus attendre » interrompt l'attente choisie, pas toutes.
$SkipWaits = [hashtable]::Synchronized(@{})
function Wait-WithSkip([scriptblock]$Busy, [string]$Message, [int]$TimeoutMin = 60) {
    if (-not (& $Busy)) { return }
    Write-Log "  $Message"
    $id = [guid]::NewGuid().ToString('N')
    $w = [hashtable]::Synchronized(@{ Name = $(if ($script:CurrentItemName) { $script:CurrentItemName } else { $Message.TrimEnd('…', ' ', ':') }); Skip = $false })
    $SkipWaits[$id] = $w
    Update-SkipButton
    $limit = (Get-Date).AddMinutes($TimeoutMin)
    try {
        while ((& $Busy) -and -not $w.Skip -and (Get-Date) -lt $limit -and -not (Test-StopRequested)) {
            for ($i = 0; $i -lt 8 -and -not $w.Skip; $i++) { Update-UI; Start-Sleep -Milliseconds 200 }
        }
    }
    finally { $SkipWaits.Remove($id); Update-SkipButton }
    if ($w.Skip) { Write-Log '  Attente interrompue par le technicien.' 'WARN' }
}

function Update-SkipButton { $BtnSkip.Visibility = if ($SkipWaits.Count) { 'Visible' } else { 'Collapsed' } }

# Une seule attente : interrompue directement ; plusieurs : menu pour choisir laquelle.
function Show-SkipChoice {
    $ids = @(try { $SkipWaits.Keys | ForEach-Object { $_ } } catch { })
    if (-not $ids.Count) { return }
    if ($ids.Count -eq 1) { $SkipWaits[$ids[0]].Skip = $true; return }
    $menu = New-Object Windows.Controls.ContextMenu
    foreach ($id in $ids) {
        $w = $SkipWaits[$id]
        if (-not $w) { continue }
        $mi = New-Object Windows.Controls.MenuItem
        $mi.Header = "Ne plus attendre : $($w.Name)"
        $mi.Tag = $w
        $mi.Add_Click({ param($s) $s.Tag.Skip = $true })
        [void]$menu.Items.Add($mi)
    }
    $all = New-Object Windows.Controls.MenuItem
    $all.Header = 'Ne plus attendre aucune'
    $all.Tag = $ids
    $all.Add_Click({ param($s) foreach ($i in $s.Tag) { $x = $SkipWaits[$i]; if ($x) { $x.Skip = $true } } })
    [void]$menu.Items.Add($all)
    $menu.PlacementTarget = $BtnSkip
    $menu.IsOpen = $true
}

# Windows Installer occupé (une autre installation MSI en cours) ?
function Test-MsiBusy {
    try {
        $m = [Threading.Mutex]::OpenExisting('Global\_MSIExecute', [Security.AccessControl.MutexRights]::Synchronize)
        $m.Dispose()
        $true
    }
    catch [Threading.WaitHandleCannotBeOpenedException] { $false }
    catch { $true }   # existe mais inaccessible
}

# Suivi d'un script administrateur (Invoke-Elevated -Follow) : lignes « P|étape|étape », « S|n|total|texte » et
# « L|détail », lues au fur et à mesure (seulement les lignes complètes), puis transmises au panneau « En cours ».
function New-FollowState([string]$Path) {
    @{ Path = $Path; Pos = [int64]0; Read = [datetime]::MinValue
       Data = @{ Plan = @(); Step = 0; Total = 0; StepText = ''; Detail = ''; Lines = @() } }
}

function Read-FollowFile($State) {
    $State.Read = Get-Date
    if (-not (Test-Path -LiteralPath $State.Path)) { return }
    $text = $null
    try {
        $fs = [IO.File]::Open($State.Path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -le $State.Pos) { return }
            $fs.Position = $State.Pos
            $buf = New-Object byte[] ($fs.Length - $State.Pos)
            $n = $fs.Read($buf, 0, $buf.Length)
        } finally { $fs.Dispose() }
        $cut = [Array]::LastIndexOf($buf, [byte]10, $n - 1)
        if ($cut -lt 0) { return }
        $State.Pos += $cut + 1
        $text = [Text.Encoding]::UTF8.GetString($buf, 0, $cut + 1)
    } catch { return }
    $d = $State.Data
    $lines = New-Object System.Collections.ArrayList; foreach ($l in $d.Lines) { [void]$lines.Add($l) }
    $any = $false
    foreach ($line in $text -split "`r?`n") {
        if ($line -notmatch '^([PSL])\|(.*)$') { continue }
        $v = $Matches[2]; $any = $true
        switch ($Matches[1]) {
            'P' { $d.Plan = @($v.Split('|') | Where-Object { $_ }) }
            'S' { $s = $v.Split('|', 3); $d.Step = [int]$s[0]; $d.Total = [int]$s[1]; $d.StepText = $s[2].TrimEnd('…', '.', ' '); $d.Detail = '' }
            'L' { $d.Detail = $v; [void]$lines.Add($v) }
        }
    }
    if ($any) { $State.LastNew = Get-Date }
    while ($lines.Count -gt 8) { $lines.RemoveAt(0) }
    $d.Lines = @($lines)
    Send-FollowData $State
}

# Copie : la fenêtre la lit pendant que la file continue.
function Send-FollowData($State) {
    $d = $State.Data
    Send-Progress @{ Plan = @($d.Plan); Step = $d.Step; Total = $d.Total; StepText = $d.StepText; Detail = $d.Detail; Lines = @($d.Lines); Stalled = [bool]$d.Stalled; StalledSince = $d.StalledSince }
}

# Avancement d'un élément vers le panneau « En cours » (dans une file : par message, cf. $LaneOverrides).
function Send-Progress($Data) { if ($script:CurrentItem) { Set-ItemFollow $script:CurrentItem $Data } }

# Programmes de la session ouverte seulement. En administrateur, Get-Process voit toutes les sessions (serveur Bureau à
# distance, changement d'utilisateur) : fermer « chrome » ou « winword » par son nom les fermait chez tout le monde.
function Get-SessionProcess([string[]]$Name) {
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }
}

# Fichier d'état écrit à côté, forcé sur le disque, puis mis en place d'un coup : une coupure ou un redémarrage pendant
# l'écriture laisse l'ancien fichier entier, jamais un fichier à moitié écrit (reprise, profils, favoris).
# -Bom : marque d'encodage en tête (fichiers CSV ouverts dans Excel).
function Write-StateFile([string]$File, [string]$Text, [switch]$Bom) {
    if ($Bom) { $Text = [char]0xFEFF + $Text }
    Write-StateBytes $File (New-Object Text.UTF8Encoding $false).GetBytes($Text)
}
# Tableau CSV (séparateur « ; ») réécrit en entier : une clé retirée pendant l'écriture ne fait plus perdre l'historique.
function Write-StateCsv([string]$File, $Rows) {
    Write-StateFile $File ((@($Rows | ConvertTo-Csv -Delimiter ';' -NoTypeInformation) -join "`r`n") + "`r`n") -Bom
}
function Write-StateBytes([string]$File, [byte[]]$Bytes) {
    $tmp = '{0}.{1}.tmp' -f $File, [guid]::NewGuid().ToString('N')
    try {
        $s = New-Object IO.FileStream($tmp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        try { $s.Write($Bytes, 0, $Bytes.Length); $s.Flush($true) } finally { $s.Dispose() }
        if (Test-Path -LiteralPath $File) { [IO.File]::Replace($tmp, $File, [NullString]::Value) } else { [IO.File]::Move($tmp, $File) }
    }
    # Remplacement refusé (droits du dossier, fichier lu au même moment) : écriture directe, dont l'erreur remonte.
    catch { [IO.File]::WriteAllBytes($File, $Bytes) }
    finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } }
}

# Arrêt d'une tâche demandé depuis sa carte « En cours » (partagé avec les files) : le processus en cours et ce
# qu'il a lancé sont fermés de force, l'élément passe en erreur et le panier continue.
$StopRequests = [hashtable]::Synchronized(@{})
function Get-StopKey($Item) { "$($Item.Type)|$($Item.Path)|$($Item.Name)" }
function Test-StopRequested { [bool]($script:CurrentItem -and $StopRequests.ContainsKey((Get-StopKey $script:CurrentItem))) }
function Stop-ProcessTree([int[]]$Ids) {
    foreach ($i in @($Ids | Where-Object { $_ })) {
        # Lancé par la session administrateur : fermé par elle (un compte sans droits ne peut pas le fermer).
        if ($AdminAgent.Pipe -and $(try { Invoke-AdminAgentCall @{ Op = 'kill'; Id = $i } } catch { '' }) -eq 'ok') { continue }
        & cmd.exe /d /c "taskkill.exe /PID $i /T /F >nul 2>&1"
    }
}

