#region Effets d'ambiance
# Windows 11 : coins arrondis et barre de titre sombre, par le gestionnaire de fenêtres (sans effet sur Windows 10).
function Set-WindowLook($W) {
    try {
        if (-not $script:DwmApi) { $script:DwmApi = New-NativeApi 'XPhare.Dwm' @(, @('dwmapi.dll', 'DwmSetWindowAttribute', [int], @([IntPtr], [int], [int].MakeByRefType(), [int]))) }
        $hwnd = (New-Object Windows.Interop.WindowInteropHelper $W).Handle
        $round = 2   # DWMWA_WINDOW_CORNER_PREFERENCE (33) = DWMWCP_ROUND
        [void]$script:DwmApi::DwmSetWindowAttribute($hwnd, 33, [ref]$round, 4)
        $dark = 1    # DWMWA_USE_IMMERSIVE_DARK_MODE (20)
        [void]$script:DwmApi::DwmSetWindowAttribute($hwnd, 20, [ref]$dark, 4)
    } catch {}
}
$Window.Add_SourceInitialized({ Set-WindowLook $Window })
# Ouverture : fondu + léger zoom.
$Window.Add_Loaded({
    if (-not $LightMode) {
        $Shell.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Animation 0 1 380))
        foreach ($p in [Windows.Media.ScaleTransform]::ScaleXProperty, [Windows.Media.ScaleTransform]::ScaleYProperty) {
            $ShellScale.BeginAnimation($p, (New-Animation 0.96 1 450 0 -Ease))
        }
    }
    if ($Window.ActualHeight -lt 800) { Switch-PostePanel }   # petit écran : infos poste repliées
    Update-CardColumns
    if ($script:StartupNotes.Count) { Show-Toast ($script:StartupNotes -join '  ·  ') 'warn' }
})

# Halos rouges qui dérivent lentement.
function Start-Drift($Brush, [Windows.Point]$From, [Windows.Point]$To, [int]$Seconds) {
    foreach ($p in [Windows.Media.RadialGradientBrush]::CenterProperty, [Windows.Media.RadialGradientBrush]::GradientOriginProperty) {
        $a = New-Object Windows.Media.Animation.PointAnimation $From, $To, ([Windows.Duration][TimeSpan]::FromSeconds($Seconds))
        $a.AutoReverse = $true
        $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $e = New-Object Windows.Media.Animation.SineEase
        $e.EasingMode = 'EaseInOut'
        $a.EasingFunction = $e
        $Brush.BeginAnimation($p, $a)
    }
}
# Halos fixes : animés, ils obligeaient à redessiner toute la fenêtre à chaque image (17 images/s au repos,
# 21 pendant la navigation, contre 40 et plus une fois fixes). Start-Drift reste disponible.
# En mode léger (Bureau à distance, carte graphique faible) : pas d'animation permanente.
if (-not $LightMode) {

    # Le ■ du logo "respire".
    $breath = New-Animation 1 0.35 1400
    $breath.AutoReverse = $true
    $breath.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $LogoMark.BeginAnimation([Windows.UIElement]::OpacityProperty, $breath)
}
#endregion

