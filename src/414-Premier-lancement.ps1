#region Premier lancement : accueil en trois choix, une seule fois par compte de technicien
# Montré au premier lancement (valeur Bienvenue de HKCU\Software\XPhare), jamais en test automatique : ce que fait
# l'outil en une phrase, puis de quoi le voir tout de suite (analyse du poste) et le mode explique-moi pour apprendre.
$WelcomeKey = 'HKCU:\Software\XPhare'

function Test-WelcomeSeen {
    "$((Get-ItemProperty -LiteralPath $WelcomeKey -ErrorAction SilentlyContinue).Bienvenue)" -eq '1'
}

function Set-WelcomeSeen {
    try {
        if (-not (Test-Path -LiteralPath $WelcomeKey)) { New-Item -Path $WelcomeKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -LiteralPath $WelcomeKey -Name Bienvenue -Value 1 -Type DWord -ErrorAction Stop
    }
    catch { Write-Log "Accueil : choix non enregistré (il reviendra au prochain lancement) : $($_.Exception.Message)" 'WARN' }
}

function Get-WelcomeChoices {
    @(
        @{ Key = 'analyse'; Label = 'Analyser ce poste maintenant'; Checked = $true; Enabled = $true
           Detail = 'Environ une minute et demie, en lecture seule : score de santé, points en défaut et corrections proposées' }
        @{ Key = 'explique'; Label = 'Activer le mode explique-moi'; Checked = $false; Enabled = $true
           Detail = 'Pour apprendre ou former : chaque point est expliqué, chaque correction montre ce qu''elle va faire avant de la lancer' }
        @{ Key = 'aide'; Label = 'Ouvrir l''aide'; Checked = $false; Enabled = $true
           Detail = 'Le tour des vues (Installer, Diagnostic, Poste, Serveur) et du catalogue à adapter à vos clients' }
    )
}

function Show-FirstRunWelcome {
    if ($SelfTest -or (Test-WelcomeSeen)) { return }
    Set-WelcomeSeen
    $text = "XPhare prépare, diagnostique et répare un poste Windows depuis une clé USB, sans rien installer, et laisse une trace propre : rapport PDF pour le client, bilan avant / après, temps gagné, journal des actions.`n`nPar quoi commencer ?"
    $r = Show-ChoiceDialog 'Bienvenue dans XPhare' $text @(@{ Header = 'Pour commencer'; Choices = (Get-WelcomeChoices) })
    if ($null -eq $r) { Write-Log 'Accueil du premier lancement fermé.'; return }
    Write-Log "Accueil du premier lancement : $((@($r.Keys | Where-Object { $r[$_] }) | Sort-Object) -join ', ')"
    if ($r['explique'] -and -not $script:ExplainMode) { Set-ExplainMode $true }
    if ($r['aide'] -and $script:HelpNode) { Select-Node $script:HelpNode; return }
    if ($r['analyse'] -and $script:DiagNode) {
        Select-Node $script:DiagNode
        foreach ($k in @($DiagThemes.Keys | Where-Object { -not $DiagThemes[$_].Manual })) { Invoke-DiagTheme $k }
    }
}
#endregion
