#region Diagnostic : bloc « À traiter » en tête et filtre « Masquer les points OK »
# Tous les points en défaut de tous les thèmes analysés, réunis en haut de la page : d'abord ceux que l'outil corrige
# en un clic (bouton pour tous les lancer), puis ceux à faire à la main ; erreurs avant points à vérifier.
# Le filtre (gardé d'un lancement à l'autre) ne laisse dans les thèmes que les points en défaut.
$DiagDisplayKey = 'HKCU:\Software\XPhare\Affichage'
$script:DiagHideOk = "$((Get-ItemProperty -LiteralPath $DiagDisplayKey -ErrorAction SilentlyContinue).MasquerOK)" -eq '1'

# Points en défaut des thèmes analysés : @{ Fix = [...]; Manual = [...] }, chacun trié par gravité puis par thème.
function Get-DiagTodo($Results, $Themes, $Fixes, [bool]$ReadOnly) {
    $all = @(foreach ($k in @($Themes.Keys)) {
        if (-not $Results.Contains($k)) { continue }
        foreach ($r in @($Results[$k].Rows | Where-Object { $_ -and $_.State -ne 'ok' })) {
            $c = $r.PSObject.Copy()
            $c | Add-Member -NotePropertyName Display -NotePropertyValue "$($Themes[$k].Label) · $($r.Label)" -Force
            $fix = if ($r.PSObject.Properties['Fix']) { "$($r.Fix)" } else { '' }
            [pscustomobject]@{ Row = $c; Theme = $k; State = "$($r.State)"; CanFix = [bool]($fix -and $Fixes.Contains($fix) -and -not $ReadOnly) }
        }
    })
    $order = @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } }
    @{
        Fix    = @($all | Where-Object CanFix | Sort-Object $order, Theme)
        Manual = @($all | Where-Object { -not $_.CanFix } | Sort-Object $order, Theme)
    }
}

function Set-DiagHideOk([bool]$On) {
    $script:DiagHideOk = $On
    try {
        if (-not (Test-Path -LiteralPath $DiagDisplayKey)) { New-Item -Path $DiagDisplayKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -LiteralPath $DiagDisplayKey -Name MasquerOK -Value ([int]$On) -Type DWord -ErrorAction Stop
    }
    catch { Write-Log "Filtre des points OK non enregistré (gardé pour cette fenêtre) : $($_.Exception.Message)" 'WARN' }
    $script:DiagQuiet = $true
    try { Update-DiagTodo; foreach ($k in @($DiagThemes.Keys)) { Update-DiagSection $k } } finally { $script:DiagQuiet = $false }
    # Les points OK sont dans les thèmes, plus bas dans la page : y aller, sinon le bouton semble ne rien faire.
    if (-not $On) {
        $first = @($DiagThemes.Keys | Where-Object { $script:DiagResults.Contains($_) -and @($script:DiagResults[$_].Rows | Where-Object State -eq 'ok').Count }) | Select-Object -First 1
        if ($first) {
            # Parties repliées : rouvertes, sinon rien n'apparaîtrait.
            foreach ($k in @($DiagThemes.Keys)) { $h = $script:DiagBoxes[$k].Children | Select-Object -First 1; if ($h -and $h.Tag -is [hashtable] -and $h.Tag.Section) { (Get-CollapsedGroups).Remove($h.Tag.Key) } }
            Save-CollapsedGroups
        }
    }
    Update-SectionFolds
    $n = Get-DiagOkCount
    Show-Toast $(if ($On) { "$n point(s) OK masqué(s)" } else { "$n point(s) OK affiché(s) dans les thèmes ci-dessous" }) 'info'
    $ContentPanel.UpdateLayout()
    if ($On) { $ContentScroll.ScrollToVerticalOffset($script:DiagBoxes['::todo'].TranslatePoint((New-Object Windows.Point 0, 0), $ContentPanel).Y) }
    elseif ($first) { $ContentScroll.ScrollToVerticalOffset($script:DiagBoxes[$first].TranslatePoint((New-Object Windows.Point 0, 0), $ContentPanel).Y) }
}
function Get-DiagOkCount { @($script:DiagResults.Values | ForEach-Object { $_.Rows } | Where-Object { $_ -and $_.State -eq 'ok' }).Count }

function New-DiagTodoCaption([string]$Text) {
    $c = New-Object Windows.Controls.TextBlock
    $c.Text = $Text; $c.FontFamily = 'Consolas'; $c.FontSize = 10; $c.FontWeight = 'Bold'
    $c.Foreground = Get-Brush '#0067C0'; $c.Margin = New-Object Windows.Thickness 2, 10, 0, 6
    $c
}

function Update-DiagTodo {
    $box = $script:DiagBoxes['::todo']
    if (-not $box) { return }
    $box.Children.Clear()
    if (-not $script:DiagResults.Count) { return }
    $todo = Get-DiagTodo $script:DiagResults $DiagThemes $DiagFixes ([bool]$AuditMode)
    $n = $todo.Fix.Count + $todo.Manual.Count
    Add-DiagContent $box (New-SectionHeader '!!' $(if ($n) { "À traiter · $n point(s)" } else { 'À traiter · rien en défaut' }) 'E7BA')
    $tools = New-Object Windows.Controls.WrapPanel
    $tools.Margin = New-Object Windows.Thickness 0, 0, 0, 4
    $hide = New-IconButton $(if ($script:DiagHideOk) { 'E890' } else { 'ED1A' }) $(if ($script:DiagHideOk) { "Afficher aussi les points OK · $(Get-DiagOkCount)" } else { "Masquer les points OK · $(Get-DiagOkCount)" }) 'XGhost' 's'
    $hide.ToolTip = 'Dans les thèmes ci-dessous, ne garder que les points en défaut (choix gardé au prochain lancement)'
    $hide.Add_Click({ Set-DiagHideOk (-not $script:DiagHideOk) })
    [void]$tools.Children.Add($hide)
    Add-DiagContent $box $tools
    if (-not $n) { return }
    if ($todo.Fix.Count) {
        $head = New-Object Windows.Controls.WrapPanel
        [void]$head.Children.Add((New-DiagTodoCaption "CORRIGEABLES EN UN CLIC · $($todo.Fix.Count) POINT(S)"))
        $bulk = @(Get-BulkFixList '')
        if ($bulk.Count) {
            $all = New-IconButton 'E945' "Tout corriger · $($bulk.Count) correction(s)" 'XPrimary' 's'
            $all.Margin = New-Object Windows.Thickness 12, 4, 0, 0
            $all.ToolTip = 'Toutes les corrections de cette liste, cochées en une fois (les sensibles proposées décochées) puis lancées dans la file'
            $all.Add_Click({ Invoke-DiagFixAll '' })
            [void]$head.Children.Add($all)
        }
        Add-DiagContent $box $head
        foreach ($t in $todo.Fix) { Add-DiagContent $box (New-CheckRow $t.Row $t.Theme) }
    }
    if ($todo.Manual.Count) {
        Add-DiagContent $box (New-DiagTodoCaption "À FAIRE À LA MAIN · $($todo.Manual.Count) POINT(S)$(if ($AuditMode) { ' · mode audit : aucune correction' })")
        foreach ($t in $todo.Manual) { Add-DiagContent $box (New-CheckRow $t.Row $t.Theme) }
    }
}
#endregion
