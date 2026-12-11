#region Interface : boutons de correction (type visible, effet au survol), lignes regroupées par logiciel

# Glyphe et couleur selon le type : correction automatique (clé, rouge), réparation automatique du thème (éclair,
# orange), outil à ouvrir (fenêtre, gris : rien n'est modifié, le technicien agit lui-même).
$FixKindLook = @{
    fix  = @{ Glyph = 'E90F'; Color = '#FF6A60'; Head = 'Correction automatique' }
    auto = @{ Glyph = 'E945'; Color = '#E3A008'; Head = 'Réparation automatique' }
    open = @{ Glyph = 'E8A7'; Color = '#9A9AA3'; Head = 'Outil à ouvrir' }
}

# Bouton de correction d'une ligne : texte, glyphe, info-bulle (ce qu'il fait, ce qui change, annulable ou non),
# état suivi pendant la séance (Register-FixButton), aperçu au clic droit.
function Set-FixButton($Button, $Icon, $Text, [string]$Fix, [string]$Theme, [string]$Arg, [string]$RowLabel) {
    $kind = Get-FixKind $Fix
    $look = $FixKindLook[$kind]
    $Icon.Text = [string][char][Convert]::ToInt32($look.Glyph, 16)
    $Icon.Foreground = Get-Brush $look.Color
    $Text.Text = $DiagFixes[$Fix].Label
    $help = if ($Fix -eq 'AutoRepair') { 'Dans l''ordre : ' + ((Get-AutoRepairSteps $Theme | ForEach-Object { $DiagFixes[$_].Label }) -join ' → ') + ' ; arrêt dès que le problème a disparu' } else { $DiagFixes[$Fix].Help }
    $tip = "$($look.Head) · $help`n$(Get-FixImpactText $Fix)`n(Clic droit : aperçu détaillé avant d'appliquer)"
    $Button.Tag = @{ Fix = $Fix; Theme = $Theme; Arg = $Arg; Label = $RowLabel; Text = $Text; Base = $DiagFixes[$Fix].Label; Help = $tip }
    $Button.Add_Click($Handlers.DiagFix)
    $Button.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Show-FixPreview $s.Tag.Fix $s.Tag.Theme })
    Register-FixButton $Button
}

function New-FixButton([string]$Fix, [string]$Theme, [string]$Arg, [string]$RowLabel) {
    $b = New-Xaml @"
<Button XMLNS Style="{DynamicResource XGhost}" Padding="10,5" FontSize="11" Margin="0,6,8,0">
  <StackPanel Orientation="Horizontal"><TextBlock Name="I" FontFamily="$IconFont" FontSize="11" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Name="T" VerticalAlignment="Center"/></StackPanel>
</Button>
"@
    Set-FixButton $b $b.FindName('I') $b.FindName('T') $Fix $Theme $Arg $RowLabel
    $b
}

# Cible d'une ligne pour le regroupement : nom du programme sans extension (« ledkeeper2 »), et chemin s'il est complet.
function Get-RowTargetKey($Row) {
    if ($Row.State -eq 'ok' -or -not ($Row.PSObject.Properties['FixArg'] -and $Row.FixArg)) { return $null }
    $leaf = Get-ArgLeaf "$($Row.FixArg)"
    $base = ([IO.Path]::GetFileNameWithoutExtension($leaf)).ToLower()
    if ($base.Length -lt 3) { return $null }
    $base
}

# Lignes d'un thème dans l'ordre ; celles d'un même logiciel (même programme, pas deux chemins complets différents)
# rassemblées : @{ Rows = lignes ; Key = programme }.
function Get-DiagRowGroups($Rows) {
    $out = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        $key = Get-RowTargetKey $r
        $g = $null
        if ($key) {
            foreach ($x in $out) {
                if ($x.Key -ne $key) { continue }
                $a = "$($x.Rows[0].FixArg)"; $b = "$($r.FixArg)"
                if ($a.Contains('\') -and $b.Contains('\') -and $a -ne $b) { continue }
                $g = $x; break
            }
        }
        if ($g) { [void]$g.Rows.Add($r) }
        else { $l = New-Object System.Collections.ArrayList; [void]$l.Add($r); [void]$out.Add(@{ Key = $key; Rows = $l }) }
    }
    $out
}

# Ligne d'un logiciel signalé plusieurs fois (plantages, service, installation) : une seule carte, état le plus grave,
# chaque point en détail, et une seule fois chaque correction différente.
function New-CheckGroupRow($Group, [string]$Theme) {
    $rows = @($Group.Rows)
    $first = $rows[0]
    $full = @($rows | Where-Object { "$($_.FixArg)".Contains('\') } | Select-Object -First 1)
    $name = Get-ArgLeaf $(if ($full.Count) { "$($full[0].FixArg)" } else { "$($first.FixArg)" })
    $merged = [pscustomobject]@{
        Label = "$name · $($rows.Count) points"
        State = $(if (@($rows | Where-Object State -eq 'err').Count) { 'err' } else { 'warn' })
        Detail = (($rows | ForEach-Object { "• $($_.Label) : $(("$($_.Detail)" -replace '\s+', ' ').Trim())" }) -join "`n")
        Fix = $null; FixArg = $first.FixArg; Id = $first.Id
    }
    $el = New-CheckRow $merged $Theme -NoFix
    $more = $el.FindName('More')
    $done = @{}
    # Lignes au chemin complet d'abord : la correction vise alors le bon programme (deux « Update.exe » différents).
    $ordered = @(@($rows | Where-Object { "$($_.FixArg)".Contains('\') }) + @($rows | Where-Object { -not "$($_.FixArg)".Contains('\') }))
    foreach ($r in $ordered) {
        $fix = "$($r.Fix)"; $arg = "$($r.FixArg)"
        if ($fix -and $DiagFixes.Contains($fix) -and $DiagFixes[$fix].NeedsArg -and -not $arg) { $fix = '' }
        if (-not $fix) { if (@(Get-AutoRepairSteps $Theme).Count -and -not ($r.PSObject.Properties['Manual'] -and $r.Manual)) { $fix = 'AutoRepair' } else { continue } }
        if (-not $DiagFixes.Contains($fix)) { continue }
        # Même correction sur le même programme (chemin complet ou nom seul) : un seul bouton.
        $k = if ($fix -eq 'AutoRepair') { $fix } else { "$fix|$(Get-RowTargetKey $r)" }
        if ($done.ContainsKey($k)) { continue }
        $done[$k] = $true
        $fb = New-FixButton $fix $Theme $arg "$($r.Label)"
        [void]$more.Children.Add($fb)
        Add-RowButton $el $fb
    }
    if ($more.Children.Count) { $more.Visibility = 'Visible' }
    $el
}
#endregion
