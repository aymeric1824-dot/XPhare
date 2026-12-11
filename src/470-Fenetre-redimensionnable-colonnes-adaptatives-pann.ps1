#region Fenêtre redimensionnable, colonnes adaptatives, panneau poste repliable
function Switch-Maximize {
    $Window.WindowState = if ($Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }
}
$Window.Add_StateChanged({
    $max = $Window.WindowState -eq 'Maximized'
    # Agrandie, une fenêtre sans bordure déborde de l'écran de l'épaisseur du cadre de redimensionnement.
    $Shell.Margin = if ($max) { [Windows.SystemParameters]::WindowResizeBorderThickness } else { New-Object Windows.Thickness 0 }
    $ShellBorder.CornerRadius = New-Object Windows.CornerRadius $(if ($max) { 0 } else { 8 })
    $MaxIcon.Text = if ($max) { [char]0xE923 } else { [char]0xE922 }
    $BtnMax.ToolTip = if ($max) { 'Restaurer' } else { 'Agrandir' }
})

# Nombre de colonnes de cartes selon la largeur disponible (1 à 5).
function Update-CardColumns {
    $w = $ContentScroll.ActualWidth
    if ($w -le 0) { return }
    $cols = [Math]::Max(1, [Math]::Min(5, [int][Math]::Floor($w / $(if ($script:Compact) { 420 } else { 285 }))))
    if ($cols -eq $script:CardColumns) { return }
    $script:CardColumns = $cols
    foreach ($c in $ContentPanel.Children) { if ($c -is [Windows.Controls.Primitives.UniformGrid]) { $c.Columns = $cols } }
}
$ContentScroll.Add_SizeChanged({ Update-CardColumns })

# Vue compacte ou en cartes : choix mémorisé pour le compte.
$ViewPrefKey = 'HKCU:\Software\XPhare\Affichage'
$script:Compact = (Get-ItemProperty $ViewPrefKey -ErrorAction SilentlyContinue).VueCompacte -eq 1
function Update-ViewButton {
    $ViewIcon.Text = if ($script:Compact) { [char]0xECA5 } else { [char]0xE8FD }
    $BtnView.ToolTip = if ($script:Compact) { 'Afficher en cartes' } else { 'Afficher en liste compacte' }
}
Update-ViewButton
$BtnView.Add_Click({
    $script:Compact = -not $script:Compact
    try {
        if (-not (Test-Path $ViewPrefKey)) { New-Item -Path $ViewPrefKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty $ViewPrefKey VueCompacte ([int]$script:Compact) -Type DWord -ErrorAction Stop
    } catch {}
    Update-ViewButton
    $script:CardColumns = 0
    Update-CardColumns
    if ($script:View -eq 'Folder') { Show-Folder $script:CurrentNode }
})

function Switch-PostePanel {
    $open = $InfoPanel.Visibility -eq 'Visible'
    $InfoPanel.Visibility = if ($open) { 'Collapsed' } else { 'Visible' }
    $PosteChevron.Text = if ($open) { [char]0xE70D } else { [char]0xE70E }
    $PosteSummary.Visibility = if ($open) { 'Visible' } else { 'Collapsed' }
}
$PosteHeader.Add_MouseLeftButtonUp({ Switch-PostePanel })
$BtnMax.Add_Click({ Switch-Maximize })
$BtnSkip.Add_Click({ Show-SkipChoice })
#endregion

