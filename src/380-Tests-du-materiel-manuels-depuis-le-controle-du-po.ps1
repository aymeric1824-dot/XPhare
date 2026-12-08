#region Tests du matériel (manuels, depuis le contrôle du poste)
# Clavier AZERTY : « libellé|touche WPF|largeur ». Les touches de ponctuation sont nommées par code de touche Windows.
$KeyboardRows = @(
    @('Échap|Escape|1.2', 'F1|F1', 'F2|F2', 'F3|F3', 'F4|F4', 'F5|F5', 'F6|F6', 'F7|F7', 'F8|F8', 'F9|F9', 'F10|F10', 'F11|F11', 'F12|F12', 'Début|Home', 'Fin|End', 'Suppr|Delete'),   # virgules : sinon PowerShell fusionne les rangées en une seule liste
    @('²|Oem7', '1|D1', '2|D2', '3|D3', '4|D4', '5|D5', '6|D6', '7|D7', '8|D8', '9|D9', '0|D0', ')|Oem4', '=|OemPlus', '⌫|Back|2'),
    @('↹|Tab|1.5', 'A|A', 'Z|Z', 'E|E', 'R|R', 'T|T', 'Y|Y', 'U|U', 'I|I', 'O|O', 'P|P', '^|Oem6', '$|Oem1', 'Entrée|Return|1.5'),
    @('Verr. maj|Capital|1.8', 'Q|Q', 'S|S', 'D|D', 'F|F', 'G|G', 'H|H', 'J|J', 'K|K', 'L|L', 'M|M', 'ù|Oem3', '*|Oem5', 'Pg préc|PageUp|1.2'),
    @('⇧|LeftShift|1.3', '<|Oem102', 'W|W', 'X|X', 'C|C', 'V|V', 'B|B', 'N|N', ',|OemComma', ';|OemPeriod', ':|Oem2', '!|Oem8', '⇧|RightShift|1.6', 'Pg suiv|PageDown|1.2'),
    @('Ctrl|LeftCtrl|1.4', '⊞|LWin', 'Alt|LeftAlt', 'Espace|Space|5.6', 'Alt Gr|RightAlt', 'Ctrl|RightCtrl|1.4', '←|Left', '↑|Up', '↓|Down', '→|Right')
)

function Show-KeyboardTest {
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Test du clavier" SizeToContent="WidthAndHeight" WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial" ShowInTaskbar="False">
  <StackPanel Margin="26,20">
    <TextBlock Text="Test du clavier" FontSize="22" FontWeight="Bold"/>
    <TextBlock Name="Info" Text="Appuyez sur chaque touche : elle passe au vert." FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,16"/>
    <StackPanel Name="Rows"/>
    <Grid Margin="0,18,0,0">
      <TextBlock Name="Count" FontFamily="Consolas" FontSize="12" Foreground="#9A9AA3" VerticalAlignment="Center"/>
      <Button Name="Done" Style="{DynamicResource XPrimary}" HorizontalAlignment="Right" Focusable="False"><TextBlock Text="TERMINER"/></Button>
    </Grid>
  </StackPanel>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $keys = @{}
    foreach ($row in $KeyboardRows) {
        $line = New-Object Windows.Controls.StackPanel
        $line.Orientation = 'Horizontal'
        foreach ($def in $row) {
            $label, $name, $width = $def.Split('|')
            $b = New-Object Windows.Controls.Border
            $b.Width = 44 * $(if ($width) { [double]$width } else { 1 }) - 4
            $b.Height = 40; $b.Margin = New-Object Windows.Thickness 2; $b.CornerRadius = New-Object Windows.CornerRadius 6
            $b.Background = Get-Brush '#1C1C21'; $b.BorderBrush = Get-Brush '#2E2E35'; $b.BorderThickness = New-Object Windows.Thickness 1
            $t = New-Object Windows.Controls.TextBlock
            $t.Text = $label; $t.FontSize = 12; $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'; $t.Foreground = Get-Brush '#9A9AA3'
            $b.Child = $t
            $keys[[int][Windows.Input.Key]$name] = $b
            [void]$line.Children.Add($b)
        }
        [void]$dlg.FindName('Rows').Children.Add($line)
    }
    $state = @{ Keys = $keys; Hit = New-Object 'System.Collections.Generic.HashSet[int]'; Count = $dlg.FindName('Count') }
    $state.Count.Text = "0 / $($keys.Count) touches testées"
    $dlg.Tag = $state
    # Alt, F10 : touches « système » ; Impr. écran n'émet que le relâchement.
    $mark = {
        param($s, $e)
        $k = if ($e.Key -eq 'System') { $e.SystemKey } elseif ($e.Key -eq 'ImeProcessed') { $e.ImeProcessedKey } else { $e.Key }
        $st = $s.Tag
        $b = $st.Keys[[int]$k]
        if ($b -and $st.Hit.Add([int]$k)) {
            $b.Background = Get-Brush '#16301D'; $b.BorderBrush = Get-Brush '#3FB950'; $b.Child.Foreground = Get-Brush '#3FB950'
            $st.Count.Text = "$($st.Hit.Count) / $($st.Keys.Count) touches testées"
        }
        $e.Handled = $true
    }
    $dlg.Add_PreviewKeyDown($mark)
    $dlg.Add_PreviewKeyUp($mark)
    $dlg.FindName('Done').Add_Click({ param($s) [Windows.Window]::GetWindow($s).Close() })
    $dlg.Owner = $Window
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })   # barre de titre sombre
    [void]$dlg.ShowDialog()
    $missing = @($KeyboardRows | ForEach-Object { $_ } | ForEach-Object { $l, $n, $w = $_.Split('|'); if (-not $state.Hit.Contains([int][Windows.Input.Key]$n)) { $l } })
    $level = if ($missing.Count) { 'WARN' } else { 'INFO' }
    Write-Log "Test du clavier : $($state.Hit.Count) / $($keys.Count) touches$(if ($missing.Count) { " · non testées : $($missing -join ' ')" })" $level
}

# Écran : plein écran de couleurs unies (pixels morts ou bloqués). Clic ou espace : couleur suivante, Échap : quitter.
function Show-ScreenTest {
    $colors = '#000000', '#FFFFFF', '#FF0000', '#00FF00', '#0000FF', '#808080'
    $w = New-Object Windows.Window
    $w.WindowStyle = 'None'; $w.ResizeMode = 'NoResize'; $w.Topmost = $true; $w.ShowInTaskbar = $false
    $w.Owner = $Window; $w.WindowStartupLocation = 'CenterOwner'
    $hint = New-Object Windows.Controls.TextBlock
    $hint.Text = "Test de l'écran · clic ou Espace : couleur suivante · Échap : quitter"
    $hint.FontSize = 18; $hint.Foreground = Get-Brush '#808080'; $hint.HorizontalAlignment = 'Center'; $hint.VerticalAlignment = 'Center'
    $w.Content = $hint
    $w.Tag = @{ Colors = $colors; Index = 0 }
    $w.Background = Get-Brush $colors[0]
    $next = {
        param($s)
        $st = $s.Tag
        $st.Index++
        $s.Content = $null
        if ($st.Index -ge $st.Colors.Count) { $s.Close() } else { $s.Background = Get-Brush $st.Colors[$st.Index] }
    }
    $w.Add_MouseLeftButtonUp({ param($s) & $next $s }.GetNewClosure())
    $w.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { $s.Close() } elseif ($e.Key -in 'Space', 'Right', 'Return') { & $next $s } }.GetNewClosure())
    $w.Add_Loaded({ param($s) $s.WindowState = 'Maximized' })
    [void]$w.ShowDialog()
    Write-Log "Test de l'écran : $([Math]::Min($w.Tag.Index + 1, $colors.Count)) / $($colors.Count) couleur(s) affichée(s)."
}

# Haut-parleurs : son à gauche puis à droite (fichier WAV stéréo généré en mémoire).
function Start-SpeakerTest {
    if (-not $script:SpeakerWav) {
        $rate = 22050
        $seg = { param($freq, $left, $right, $sec) @{ F = $freq; L = $left; R = $right; N = [int]($rate * $sec) } }
        $parts = @((& $seg 440 1 0 0.7), (& $seg 0 0 0 0.3), (& $seg 660 0 1 0.7))
        $frames = ($parts | ForEach-Object N | Measure-Object -Sum).Sum
        $ms = New-Object IO.MemoryStream
        $bw = New-Object IO.BinaryWriter $ms
        $bw.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $bw.Write([int](36 + $frames * 4)); $bw.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
        $bw.Write([int]16); $bw.Write([int16]1); $bw.Write([int16]2); $bw.Write([int]$rate); $bw.Write([int]($rate * 4)); $bw.Write([int16]4); $bw.Write([int16]16)
        $bw.Write([Text.Encoding]::ASCII.GetBytes('data')); $bw.Write([int]($frames * 4))
        foreach ($p in $parts) {
            for ($i = 0; $i -lt $p.N; $i++) {
                $v = if ($p.F) { [int16](9000 * [Math]::Sin(2 * [Math]::PI * $p.F * $i / $rate) * [Math]::Min(1, [Math]::Min($i, $p.N - $i) / 600)) } else { [int16]0 }
                $bw.Write([int16]($v * $p.L)); $bw.Write([int16]($v * $p.R))
            }
        }
        $bw.Flush()
        $script:SpeakerWav = $ms.ToArray()
    }
    # Gardé dans une variable du script : la lecture continue en arrière-plan.
    $script:SpeakerPlayer = New-Object Media.SoundPlayer (New-Object IO.MemoryStream (, $script:SpeakerWav))
    $script:SpeakerPlayer.Play()
    Show-Toast 'Son grave à gauche, puis son aigu à droite' 'info'
    Write-Log 'Test des haut-parleurs : son gauche puis droite joué.'
}

function Open-TestApp([string]$Uri, [string]$Label, [string]$Fallback) {
    try { Start-Process $Uri -ErrorAction Stop; Write-Log "Test $Label : ouverture de $Uri" }
    catch {
        if ($Fallback) { try { Start-Process $Fallback -ErrorAction Stop; return } catch {} }
        Show-Toast "$Label : application introuvable" 'warn'
    }
}

function New-HardwareTestPanel {
    $wrap = New-Object Windows.Controls.WrapPanel
    $wrap.Margin = New-Object Windows.Thickness 0, 0, 0, 8
    $tests = @(
        @('E765', 'Clavier', { Show-KeyboardTest }),
        @('E7F4', 'Écran (pixels)', { Show-ScreenTest }),
        @('E767', 'Haut-parleurs', { Start-SpeakerTest }),
        @('E720', 'Micro', { Open-TestApp 'ms-settings:sound-defaultinputproperties' 'du micro' 'ms-settings:sound' }),
        @('E722', 'Webcam', { Open-TestApp 'microsoft.windows.camera:' 'de la webcam' })
    )
    foreach ($t in $tests) {
        $b = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="14,9" FontSize="11.5" Margin="0,0,10,10">
  <StackPanel Orientation="Horizontal"><TextBlock Text="&#x$($t[0]);" FontFamily="$IconFont" FontSize="13" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="$($t[1])" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
        $b.Tag = $t[2]
        $b.Add_Click({ param($s) & $s.Tag })
        [void]$wrap.Children.Add($b)
    }
    $wrap
}
#endregion
