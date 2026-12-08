
function Get-Queue {
    $auto = @($script:Items | Where-Object Selected | Sort-Object Phase, Order)
    if (-not $script:ManualOrder) { return , $auto }
    $list = New-Object System.Collections.ArrayList
    foreach ($it in $script:ManualOrder) { if ($it.Selected) { [void]$list.Add($it) } }
    foreach ($it in $auto) {
        if ($list.Contains($it)) { continue }
        # Juste après le dernier élément qui le précède dans l'ordre automatique (en tête s'il n'y en a pas).
        $pos = 0
        for ($i = 0; $i -lt $list.Count; $i++) {
            $o = $list[$i]
            if ($o.Phase -lt $it.Phase -or ($o.Phase -eq $it.Phase -and $o.Order -lt $it.Order)) { $pos = $i + 1 }
        }
        $list.Insert($pos, $it)
    }
    , @($list)
}

# Sections d'affichage : une par type ; les réglages Windows sont répartis par groupe (Poste, Bureau…).
function Get-Sections($List) {
    foreach ($type in $Types.Keys) {
        $its = @($List | Where-Object Type -eq $type)
        if (-not $its.Count) { continue }
        if ($type -ne 'System') { [pscustomobject]@{ Label = $Types[$type].Label; Glyph = $TypeIcons[$type]; Items = $its }; continue }
        foreach ($g in $SystemGroups.Keys) {
            $gi = @($its | Where-Object SubPath -eq $g)
            if ($gi.Count) { [pscustomobject]@{ Label = $g; Glyph = $SystemGroups[$g]; Items = $gi } }
        }
    }
}
#endregion

