#region Corrections : type de bouton, effet annoncé, relances après désinstallation, texte matériel, points corrigés

# --- Type d'un bouton : correction automatique (« fix »), réparation automatique du thème (« auto »), ou outil à
# ouvrir où le technicien agit lui-même (« open »).
function Get-FixKind([string]$Id) {
    if ($Id -eq 'AutoRepair') { return 'auto' }
    $f = $DiagFixes[$Id]
    if (-not $f) { return 'fix' }
    if ($f.NoJournal -or $Id -match 'Open$' -or "$($f.Label)" -match '^(Ouvrir|Afficher|Voir)\b') { return 'open' }
    'fix'
}

# Ce que fait le bouton, en une ligne : modifie ou non le poste, annulable ou non, droits, redémarrage, question.
function Get-FixImpactText([string]$Id) {
    if ($Id -eq 'AutoRepair') { return 'Réparation automatique : corrections sûres du thème, dans l''ordre, arrêt dès que le point a disparu · point de restauration avant' }
    $f = $DiagFixes[$Id]
    if (-not $f) { return '' }
    if ((Get-FixKind $Id) -eq 'open') { return 'Outil à ouvrir : rien n''est modifié, le technicien agit lui-même' }
    $p = Get-FixProtection $Id
    $undo = if ($p -and (@($p.Registry).Count -or @($p.Files).Count)) { 'annulable (bouton « Annuler »)' } elseif ($p -and $p.Restore) { 'annulable par le point de restauration créé avant' } else { 'pas d''annulation automatique' }
    $parts = @("Modifie le poste · $undo", $(if ($f.Admin) { 'droits administrateur' } else { 'compte de l''utilisateur' }))
    if ($f.AskReboot -or "$($f.Help) $($f.Confirm)" -match '(?i)red[ée]marr') { $parts += 'redémarrage ensuite' }
    if ($f.Confirm) { $parts += 'question avant de lancer' }
    $parts -join ' · '
}

# --- Application du Microsoft Store à retirer (Gaming Services, Armoury Crate…), pour tous les comptes du poste.
$AppxRemoveScript = @'
$pk = @(Get-AppxPackage -AllUsers -Name $FixArg -ErrorAction SilentlyContinue)
if (-not $pk.Count) { throw "Application $FixArg introuvable (logiciel désinstallé ou jamais installé)" }
foreach ($p in $pk) {
    Write-Host "Retrait de $($p.Name) $($p.Version)…"
    Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
}
# Plus réinstallée pour les nouveaux comptes.
@(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $FixArg) | ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
Write-Host "$FixArg retiré"
'@
$DiagFixes.AppxRemove = @{ Label = 'Retirer l''application'; Help = 'Retire l''application du Microsoft Store pour tous les comptes du poste (elle ne se réinstalle plus pour les nouveaux comptes)'
    NeedsArg = $true; KeepConfirm = $true; Admin = $AppxRemoveScript
    Confirm = "L'application « {0} » va être retirée pour tous les comptes du poste.`nRéinstallable depuis le Microsoft Store si le client en a besoin." }

# --- Après une désinstallation : ce qui réinstalle ou relance le logiciel retiré (cible : chemin, nom ou programme).
# Apps : noms de logiciels installés (contient) ; Appx : applications du Store (nom du paquet, jokers permis).
$RelaunchSources = @(
    @{ Match = '(?i)xbox|gaming ?services'; Apps = @('Xbox'); Appx = @('Microsoft.GamingServices', 'Microsoft.GamingApp', 'Microsoft.XboxApp', 'Microsoft.XboxGamingOverlay') }
    @{ Match = '(?i)asus|armoury|\baura\b|\brog\b'; Apps = @('Armoury Crate', 'ASUS Framework', 'AURA lighting', 'ROG Live Service', 'ASUS Update'); Appx = @('B9ECED6F.ArmouryCrate', 'B9ECED6F.ASUSPCAssistant') }
    @{ Match = '(?i)\bmsi\b|ledkeeper|mystic ?light|dragon ?center'; Apps = @('MSI Center', 'Dragon Center', 'Mystic Light'); Appx = @('9426MICRO-STARINTERNATION.MSICenter', '9426MICRO-STARINTERNATION.DragonCenter') }
    @{ Match = '(?i)\bhp\b|hewlett'; Apps = @('HP Support Assistant', 'HP System Event Utility'); Appx = @('AD2F1837.HPSupportAssistant', 'AD2F1837.myHP') }
    @{ Match = '(?i)\bdell\b|supportassist'; Apps = @('Dell SupportAssist', 'Dell Update'); Appx = @('DellInc.DellSupportAssistforPCs') }
    @{ Match = '(?i)lenovo|vantage'; Apps = @('Lenovo Vantage', 'Lenovo System Interface'); Appx = @('E046963F.LenovoCompanion', 'E046963F.LenovoSettingsforEnterprise') }
    @{ Match = '(?i)razer|synapse'; Apps = @('Razer Synapse', 'Razer Central'); Appx = @() }
    @{ Match = '(?i)\blogi|lghub'; Apps = @('Logitech G HUB'); Appx = @() }
)
function Get-RelaunchCompanions([string]$Target, [string[]]$Installed, [string[]]$Appx) {
    $base = [IO.Path]::GetFileNameWithoutExtension((Get-ArgLeaf $Target))
    $hits = foreach ($s in $RelaunchSources) {
        if ($Target -notmatch $s.Match) { continue }
        foreach ($p in @($s.Apps)) { foreach ($n in @($Installed | Where-Object { $_ -and $_ -like "*$p*" })) { [pscustomobject]@{ Kind = 'App'; Name = "$n" } } }
        foreach ($p in @($s.Appx)) { foreach ($n in @($Appx | Where-Object { $_ -and $_ -like $p })) { [pscustomobject]@{ Kind = 'Appx'; Name = "$n" } } }
    }
    @($hits | Where-Object { $_.Name -ne $Target -and -not ($base.Length -ge 4 -and $_.Name -like "*$base*") } | Sort-Object Name -Unique)
}
function Request-RelaunchRemoval([string]$Target, [string]$Theme) {
    $installed = @(try { Get-InstalledApps | ForEach-Object { "$($_.Name)" } } catch { })
    $appx = @(try { Get-AppxPackage -ErrorAction Stop | ForEach-Object { "$($_.Name)" } } catch { })
    $found = @(Get-RelaunchCompanions $Target $installed $appx)
    if (-not $found.Count) { return }
    $leaf = Get-ArgLeaf $Target
    $list = ($found | ForEach-Object { "•  $($_.Name)$(if ($_.Kind -eq 'Appx') { ' (application du Store)' })" }) -join "`n"
    Write-Log "  Après la désinstallation de $leaf, peuvent le réinstaller ou le relancer : $(($found | ForEach-Object Name) -join ', ')"
    if ($SelfTest) { return }
    $q = "« $leaf » est désinstallé. Ces logiciels peuvent le réinstaller ou le relancer au prochain démarrage :`n`n$list`n`nLes retirer aussi (file d'attente, une seule question) ?"
    if ((Show-XMessage $q 'XPhare · Ce qui le relance' 'YesNo' 'Question') -ne 'Yes') { Write-Log '  Logiciels liés gardés (refusé)'; return }
    foreach ($c in $found) {
        $id = if ($c.Kind -eq 'Appx') { 'AppxRemove' } else { 'AppUninstall' }
        Add-DiagJob @{ Kind = 'Fix'; Id = $id; Theme = $Theme; Arg = $c.Name; RowLabel = "Relance de $leaf"; Name = "$($DiagFixes[$id].Label) · $($c.Name)"; Confirmed = $true; Quiet = $true }
    }
}

# --- Points matériels (ne se corrigent pas par un réglage) : texte prêt à transmettre au client, avec la pièce à prévoir.
$HardwareAdvice = @(
    @{ Match = '(?i)batterie'; Part = 'batterie de remplacement (référence selon le modèle)'
       Text = 'la batterie est usée : elle ne garde plus qu''une partie de sa charge d''origine, l''autonomie a baissé. La remplacer redonne l''autonomie d''origine.' }
    @{ Match = '(?i)mémoire (installée |vive )?insuffisante|ram insuffisante|mémoire.*satur'; Part = 'barrette de mémoire supplémentaire (RAM, même type que celle installée)'
       Text = 'la mémoire du poste est trop juste pour les logiciels utilisés : il ralentit dès que plusieurs programmes sont ouverts. Ajouter de la mémoire est la solution la plus efficace.' }
    @{ Match = '(?i)temp[ée]rature|surchauffe|thermique|ventilat'; Part = 'nettoyage interne et pâte thermique (ventilateur si bruyant ou bloqué)'
       Text = 'le poste chauffe trop : il ralentit pour se protéger et peut s''éteindre. Un nettoyage interne (poussière) et une nouvelle pâte thermique règlent le problème dans la plupart des cas.' }
    @{ Match = '(?i)\bsmart\b|(disque|ssd|stockage).*(usure|usé|santé|secteur|défaill)'; Part = 'disque SSD de remplacement, avec copie des données'
       Text = 'le disque montre des signes d''usure : il risque de lâcher et de faire perdre des données. Sauvegarder dès maintenant, puis remplacer le disque.' }
    @{ Match = '(?i)non compatible windows 11|processeur non pris en charge|tpm 1\.2|aucun tpm|pas de tpm'; Part = 'poste compatible Windows 11 (renouvellement à prévoir)'
       Text = 'le matériel ne permet pas Windows 11, ou ses protections ne peuvent pas être activées. Windows 10 ne reçoit plus de mises à jour de sécurité : prévoir le renouvellement du poste.' }
)
function Get-HardwareAdvice($Row) {
    if (-not $Row -or $Row.State -eq 'ok') { return $null }
    $all = "$($Row.Label) $($Row.Detail)"
    @($HardwareAdvice | Where-Object { $all -match $_.Match } | Select-Object -First 1)[0]
}
function Get-PosteSerial {
    if ($null -eq $script:PosteSerial) { $script:PosteSerial = try { "$((Get-CimInstance Win32_BIOS -ErrorAction Stop).SerialNumber)".Trim() -replace '(?i)^\s*(to be filled.*|default string|system serial number|not (specified|available|applicable)|none|n/?a|0+)\s*$', '' } catch { '' } }
    $script:PosteSerial
}
function Get-HardwareAdviceText($Row, $Advice, [string]$Model, [string]$Serial) {
    $detail = ("$($Row.Detail)" -replace '\s+', ' ').Trim()
    @(
        "Poste : $env:COMPUTERNAME$(if ($Model) { " · $Model" })$(if ($Serial) { " · n° de série $Serial" })"
        "Constat : $($Row.Label)$(if ($detail) { " ($detail)" })"
        "Ce que cela veut dire : $($Advice.Text)"
        "À prévoir : $($Advice.Part)"
        'Cela ne se corrige pas par un réglage du poste : un devis peut être établi sur demande.'
    ) -join "`r`n"
}
function Copy-HardwareAdvice($Row) {
    $a = Get-HardwareAdvice $Row
    if (-not $a) { return }
    $text = Get-HardwareAdviceText $Row $a (Get-PosteContext).Model (Get-PosteSerial)
    try { Set-Clipboard -Value $text; Show-Toast 'Texte pour le client copié (pièce à prévoir comprise)' 'ok' } catch { Show-Toast "Copie impossible : $($_.Exception.Message)" 'err' }
    Write-Log "Texte pour le client (matériel) : $($Row.Label) · $($a.Part)"
}

# --- Point corrigé pendant la séance, encore signalé seulement par d'anciennes erreurs restées dans la période
# analysée (« 3 fois en 7 jours ») : ne compte plus dans le score.
function Test-RowFixedThisSession($Row, [string]$Theme) {
    if (-not $Row -or $Row.State -eq 'ok' -or -not $script:FixState) { return $false }
    $fix = if ($Row.PSObject.Properties['Fix'] -and $Row.Fix) { "$($Row.Fix)" } else { 'AutoRepair' }
    $arg = if ($Row.PSObject.Properties['FixArg']) { "$($Row.FixArg)" } else { '' }
    $s = $script:FixState[(Get-FixKey $fix $Theme $arg "$($Row.Label)")]
    if (-not $s -or $s.State -ne 'ok') { return $false }
    Test-PastOnlyRow $Row
}
# Point tiré d'erreurs passées (« 3 fois en 7 jours ») : il reste affiché même réparé.
function Test-PastOnlyRow($Row) { "$($Row.Label) $($Row.Detail)" -match '(?i)fois en \d+ jours|\b\d+ jours\b|dernier le \d|depuis le \d' }
#endregion
