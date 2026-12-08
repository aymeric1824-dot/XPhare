#region Mode « explique-moi » : l'outil dit ce qu'il fait et pourquoi (apprentissage, techniciens débutants, formation)
# Réglage du compte (Apparence > Mode explique-moi), gardé d'un lancement à l'autre. Quand il est actif :
#   - chaque point en défaut du diagnostic et du contrôle du poste porte une explication (ce que ça veut dire, la
#     correction proposée) ;
#   - chaque correction lancée au clic montre d'abord son aperçu (ce qu'elle fait, ce qui est sauvegardé, comment
#     l'annuler, les commandes exactes) : on apprend en regardant, on peut refaire à la main.
$ExplainKey = 'HKCU:\Software\XPhare\Affichage'
$script:ExplainMode = "$((Get-ItemProperty -LiteralPath $ExplainKey -ErrorAction SilentlyContinue).ExpliqueMoi)" -eq '1'
$script:ExplainShownFor = ''

function Set-ExplainMode([bool]$On) {
    $script:ExplainMode = $On
    try {
        if (-not (Test-Path -LiteralPath $ExplainKey)) { New-Item -Path $ExplainKey -Force -ErrorAction Stop | Out-Null }
        Set-ItemProperty -LiteralPath $ExplainKey -Name ExpliqueMoi -Value ([int]$On) -Type DWord -ErrorAction Stop
    }
    catch { Write-Log "Mode explique-moi non enregistré (gardé pour cette fenêtre) : $($_.Exception.Message)" 'WARN' }
    Write-Log "Mode explique-moi $(if ($On) { 'activé' } else { 'désactivé' })."
    Show-Toast $(if ($On) { 'Mode explique-moi activé : explications sous les points, aperçu avant chaque correction' } else { 'Mode explique-moi désactivé' }) 'info'
}

# Explication d'un point : sens en mots simples, puis la correction proposée et où voir ses commandes.
function Get-PointExplanation($Check, [string]$Theme) {
    if (-not $Check -or $Check.State -eq 'ok') { return '' }
    $parts = New-Object System.Collections.ArrayList
    $plain = Get-PlainExplanation "$($Check.Label)" "$($Check.Detail)"
    if ($plain) { [void]$parts.Add($plain) }
    if ($Theme -and $DiagThemes.Contains($Theme) -and $DiagThemes[$Theme].Help) { [void]$parts.Add("Analyse « $($DiagThemes[$Theme].Label) » : $($DiagThemes[$Theme].Help)") }
    $fix = if ($Check.PSObject.Properties['Fix']) { "$($Check.Fix)" } else { '' }
    if ($fix -and $DiagFixes.Contains($fix)) {
        $f = $DiagFixes[$fix]
        [void]$parts.Add("Correction proposée : « $($f.Label) »$(if ($f.Help) { ", $("$($f.Help)".Substring(0,1).ToLower() + "$($f.Help)".Substring(1))" }). Clic droit sur le bouton : commandes exactes.")
    }
    $parts -join ' '
}

# Avant une correction lancée au clic : aperçu, puis confirmation. $true = lancer.
function Confirm-ExplainedFix([string]$Id) {
    if (-not $script:ExplainMode -or $SelfTest -or -not $DiagFixes.Contains($Id)) { return $true }
    if ($script:ExplainShownFor -eq $Id) { $script:ExplainShownFor = ''; return $true }   # aperçu déjà montré (clic droit)
    $ans = Show-XMessage "$(Get-FixPreviewText $Id)`n`n(Mode explique-moi : cet aperçu s'affiche avant chaque correction.)`n`nLancer cette correction ?" "XPhare · Ce que va faire : $($DiagFixes[$Id].Label)" 'YesNo' 'Question'
    $ans -eq 'Yes'
}
#endregion
