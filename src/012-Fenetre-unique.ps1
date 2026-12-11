#region Une seule fenêtre XPhare : deux fenêtres lanceraient les mêmes corrections en double
# Repère gardé tant que la fenêtre est ouverte. Déjà là au lancement : XPhare est ouvert ailleurs dans cette session
# (refus d'accès : il l'est en administrateur). Quelques secondes d'attente : une relance ferme l'ancienne fenêtre.
$script:OneWindow = $null
function Test-OtherWindow {
    $new = $false
    try { $m = New-Object Threading.Mutex($false, 'Local\XPhare_Fenetre', [ref]$new) } catch { return $true }
    if ($new) { $script:OneWindow = $m; return $false }
    $m.Dispose()
    $true
}
if (-not $LaunchArgs.Count) {
    $other = Test-OtherWindow
    for ($i = 0; $other -and $i -lt 8; $i++) { Start-Sleep -Milliseconds 500; $other = Test-OtherWindow }
    if ($other) {
        $a = [Windows.MessageBox]::Show("XPhare est déjà ouvert sur ce poste.`n`nUne deuxième fenêtre relancerait les mêmes corrections en même temps que la première.`n`nL'ouvrir quand même ?", 'XPhare · Déjà ouvert', 'YesNo', 'Warning', 'No')
        if ("$a" -ne 'Yes') { exit 0 }
        try { $script:OneWindow = New-Object Threading.Mutex($false, 'Local\XPhare_Fenetre') } catch { $script:OneWindow = $null }
    }
}
elseif ($LaunchArgs -contains '-Panier') { try { $script:OneWindow = New-Object Threading.Mutex($false, 'Local\XPhare_Fenetre') } catch { $script:OneWindow = $null } }
#endregion
