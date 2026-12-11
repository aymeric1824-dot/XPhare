#region Solutions : chaque point à vérifier ou en erreur reçoit une correction en un clic
# Ordre : correction précise (Fix, avec sa cible FixArg), solution écrite par l'analyse, sinon « Réparer
# automatiquement » : les corrections sûres du thème, lancées dans l'ordre, arrêt dès que le problème a disparu.
# Rien n'est envoyé sur Internet : tout se fait sur le poste.

# Réparation automatique : corrections lancées dans l'ordre pour un thème ('' = contrôle du poste et tout autre
# thème). Celles qui ne prennent effet qu'au redémarrage (AskReboot) sont placées en dernier.
$ThemeAutoRepair = @{
    ''          = 'DriverUpdate', 'SystemRepair'
    Stability   = 'DriverUpdate', 'SystemRepair', 'DiskScan', 'MemTest'
    Events      = 'DriverUpdate', 'SystemRepair', 'DiskScan'
    Timeline    = @()
    Services    = @('SystemRepair')
    Performance = 'DriverUpdate', 'UsbSuspendOff', 'SystemRepair'
    Disk        = 'DiskScan'
    Updates     = 'WuReset', 'SystemRepair'
    Hardware    = 'PnpRescan', 'DriverUpdate', 'DiskScan'
    Network     = 'DnsRenew', 'NetPower', 'DriverUpdate', 'NetStack'
    NetDeep     = 'NetPower', 'DriverUpdate', 'DnsRenew'
    Rdp         = 'DnsRenew', 'RdpNoUdp'
    Lan         = 'DnsRenew', 'NetStack'
    Office      = 'OfficeRepair', 'TeamsCache'
    Print       = 'SpoolerStart', 'Spooler'
    Logon       = 'TimeSync', 'GpUpdate'
    Security    = 'DefenderUpdate', 'Firewall', 'DefenderScan', 'SafetyScanner', 'DefenderOffline'
    System      = 'SystemRepair', 'WmiRepair'
    Key         = @()
    Catalog     = @()
    ServerRoles    = @('RoleServicesStart')
    ServerBackup   = @('VssRestart')
    ServerSecurity = 'DefenderUpdate', 'Firewall'
    ServerRds      = @('RoleServicesStart')
    ServerAd       = @('AdReplSync')
    ServerApps     = @('RoleServicesStart')
}

# Étapes connues pour un thème (thème sans entrée : étapes générales).
function Get-AutoRepairSteps([string]$Theme) {
    $steps = if ($ThemeAutoRepair.ContainsKey($Theme)) { $ThemeAutoRepair[$Theme] } else { $ThemeAutoRepair[''] }
    @($steps | Where-Object { $_ -and $DiagFixes -and $DiagFixes.Contains($_) })
}

# Conseils reconnus par mots-clés (libellé et détail), quand l'analyse n'en donne pas.
$SolutionHints = @(
    @{ Match = 'Windows.Search|recherche windows'; Text = 'reconstruire l''index de la recherche (Paramètres › Confidentialité et sécurité › Recherche Windows › Options d''indexation avancées)' }
    @{ Match = 'imprim|copieur|spool'; Text = 'débloquer les impressions, puis supprimer et réinstaller l''imprimante avec le pilote du fabricant' }
    @{ Match = 'wi-?fi|sans fil'; Text = 'rapprocher le poste de la borne, mettre à jour le pilote Wi-Fi, oublier puis reconnecter le réseau' }
    @{ Match = 'outlook|messagerie'; Text = 'redémarrer Outlook en mode sans échec (outlook.exe /safe), puis créer un nouveau profil si besoin' }
    @{ Match = 'teams'; Text = 'vider le cache Teams puis le mettre à jour' }
    @{ Match = 'onedrive|synchro'; Text = 'relancer OneDrive, résoudre les fichiers en conflit, vérifier la place sur le disque' }
    @{ Match = 'pilote|driver|périphérique'; Text = 'mettre à jour le pilote (« Mises à jour du constructeur »), sinon le désinstaller et redémarrer' }
    @{ Match = 'disque|stockage|ssd'; Text = 'vérifier le disque et sauvegarder les données ; libérer de la place si le disque est plein' }
    @{ Match = '\b(son|audio|micros?|microphone|haut-parleurs?|casque)\b'; Text = 'vérifier le périphérique par défaut (Paramètres › Son), redémarrer le son, mettre à jour le pilote audio' }
    @{ Match = 'caméra|webcam'; Text = 'autoriser la caméra (Confidentialité), vérifier le cache ou la touche de la caméra, mettre à jour son pilote' }
    @{ Match = 'mot de passe|compte|verrouill'; Text = 'vérifier le compte avec l''administrateur, puis supprimer les identifiants enregistrés obsolètes' }
    @{ Match = 'licence|activation|abonnement'; Text = 'vérifier la licence dans le portail de l''éditeur, puis se déconnecter et se reconnecter au logiciel' }
    @{ Match = 'certificat|tls|ssl|https'; Text = 'vérifier l''heure du poste, activer TLS 1.2, faire renouveler le certificat concerné' }
)

# Le détail contient-il déjà un conseil (« Solution : … », ou « : » suivi d'un verbe d'action) ?
function Test-HasAdvice([string]$Text) {
    $verbs = 'mettre|lancer|vérifier|réparer|redémarrer|désactiver|activer|supprimer|installer|ouvrir|remplacer|contacter|sauvegarder|tester|libérer|renommer|vider|désinstaller|réinstaller|exclure|passer|demander|relancer|reconnecter|brancher|changer|prévoir|faire|utiliser|réactiver|nettoyer|déplacer|renouveler|corriger|garder|éviter'
    $Text -match "(?i)(solution|piste|à faire|conseil)\s*:" -or $Text -match "(?i)(:|·|,|;)\s*($verbs)\b"
}

# Solution d'un point : Kind = correction / texte / auto (réparation automatique du thème) / connaissance / manuel, et Text.
function Get-RowSolution($Row, [string]$Theme) {
    $fix = "$($Row.Fix)"
    $hasArg = $Row.PSObject.Properties['FixArg'] -and $Row.FixArg
    if ($fix -and $DiagFixes -and $DiagFixes.Contains($fix) -and ($hasArg -or -not $DiagFixes[$fix].NeedsArg)) { return @{ Kind = 'correction'; Text = "$($DiagFixes[$fix].Label) : $($DiagFixes[$fix].Help)" } }
    if ($Row.PSObject.Properties['Solution'] -and $Row.Solution) { return @{ Kind = 'texte'; Text = "$($Row.Solution)" } }
    if (Test-HasAdvice "$($Row.Detail)") { return @{ Kind = 'texte'; Text = '' } }
    $all = "$($Row.Label) $($Row.Detail)"
    $hint = @($SolutionHints | Where-Object { $all -match "(?i)$($_.Match)" } | Select-Object -First 1)
    $steps = @(if ("$($Row.Id)" -notlike 'cat-*') { Get-AutoRepairSteps $Theme })
    if ($steps.Count) { return @{ Kind = 'auto'; Text = ((@($steps | ForEach-Object { $DiagFixes[$_].Label })) -join ' → ') + ' (arrêt dès que le problème a disparu)' + $(if ($hint.Count) { " · si cela ne suffit pas : $($hint[0].Text)" }) } }
    if ($hint.Count) { return @{ Kind = 'connaissance'; Text = $hint[0].Text } }
    @{ Kind = 'manuel'; Text = 'appliquer la consigne du catalogue du client pour ce point' }
}

# Dernière réparation système lancée (finie ou arrêtée par le technicien) il y a moins de 24 h, ou $null. Date écrite par
# Repair-System dans le dossier des journaux : connue aussi d'une autre fenêtre de l'outil, ou après l'avoir relancé.
$script:SystemRepairTry = $null
$script:SystemRepairThemes = @()
function Get-SystemRepairTry {
    if ($SelfTest) { return $script:SystemRepairTry }
    $f = Join-Path $LogDir 'XPhare_Reparation_systeme.txt'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $d = try { [datetime]::Parse((Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim(), [Globalization.CultureInfo]::InvariantCulture) } catch { return $null }
    if ($d -gt (Get-Date).AddHours(-24)) { $d }
}
# Réparation système demandée par une autre correction : une seule dans la file, lancée quand il ne reste plus rien
# d'autre. Pas relancée si elle a déjà tourné, ou a été arrêtée, depuis moins de 24 h (le bouton reste utilisable).
function Request-SystemRepairLast([string]$Theme) {
    $try = Get-SystemRepairTry
    if ($try) {
        Write-Log ("  Réparation système déjà lancée le {0:dd/MM à HH:mm} : pas relancée (bouton « Réparation système » pour la refaire)" -f $try)
        return 'déjà faite'
    }
    $script:SystemRepairThemes = @(@($script:SystemRepairThemes) + $Theme | Where-Object { $_ } | Sort-Object -Unique)
    if (Test-DiagJobListed { param($j) $j.Id -eq 'SystemRepair' }) { Write-Log '  Réparation système déjà prévue à la fin de la file : une seule fois'; return 'en dernier' }
    Write-Log '  Réparation système : une seule fois, à la fin de la file'
    $null = Add-DiagJob @{ Kind = 'Fix'; Id = 'SystemRepair'; Theme = $Theme; Arg = ''; RowLabel = ''; Name = $DiagFixes.SystemRepair.Label; Confirmed = $true; Quiet = $true }
    'en dernier'
}

# Réparation automatique : une seule confirmation, puis les étapes dans l'ordre ; après chacune, le thème est
# analysé de nouveau et la réparation s'arrête dès que le point a disparu ou est revenu à « OK ».
function Invoke-AutoRepair([string]$Theme, [string]$Label) {
    $steps = @(Get-AutoRepairSteps $Theme)
    if (-not $steps.Count) { Show-Toast 'Aucune réparation automatique pour ce point' 'info'; return }
    if ((Test-AuditBlocked '« Réparer automatiquement »') -or (Test-RunBusy)) { return }
    $script:LastFixOutcome = 'annulée'
    $list = ($steps | ForEach-Object { "  • $($DiagFixes[$_].Label)$(if ($_ -eq 'SystemRepair') { ' (une seule fois, à la fin de la file)' })" }) -join "`n"
    $q = "Réparation automatique$(if ($Label) { " de « $Label »" }), dans l'ordre :`n$list`n`nUn point de restauration est créé avant si la protection du système est active. L'outil s'arrête dès que le problème a disparu ; aucune autre question, sauf avant de supprimer des données ou de redémarrer.`n`nContinuer ?"
    # Lancée par « Tout corriger » : question déjà posée pour toutes les corrections.
    if (-not (Test-BulkAutoRepair $Theme $Label) -and (Show-XMessage $q 'XPhare · Réparer automatiquement' 'YesNo' 'Question') -ne 'Yes') { return }
    Write-Log "Diagnostic · réparation automatique$(if ($Label) { " : $Label" }) ($($steps.Count) étape(s))"
    $canCheck = $Theme -and $Label -and $DiagThemes.Contains($Theme)
    $outcomes = New-Object System.Collections.ArrayList
    foreach ($s in $steps) {
        $script:LastFixNoChange = $false
        # Réparation système (10 à 30 min) : jamais ici, mais une seule fois pour tous les points, à la fin de la file.
        if ($s -eq 'SystemRepair') { [void]$outcomes.Add("$($DiagFixes[$s].Label) : $(Request-SystemRepairLast $Theme)"); continue }
        # Déjà faite sans erreur dans cette séance (pour un autre point) : la refaire ne changerait rien.
        $done = $script:DiagDone["$s|"]
        if ($done) {
            Write-Log ("  Étape « {0} » déjà faite à {1:HH:mm} dans cette séance : sautée" -f $DiagFixes[$s].Label, $done)
            [void]$outcomes.Add("$($DiagFixes[$s].Label) : déjà faite")
            continue
        }
        Invoke-DiagFix $s $Theme -Batch
        # « Rien à faire » (code 10) : ni échec ni réparation, le point n'est pas noté réglé pour autant.
        [void]$outcomes.Add("$($DiagFixes[$s].Label) : $(if ($script:LastFixOutcome -eq 'ok' -and $script:LastFixNoChange) { 'rien à faire' } else { $script:LastFixOutcome })")
        if ($script:LastFixOutcome -eq 'annulée') { break }
        # Étape arrêtée par le technicien : la réparation automatique s'arrête là (il ne veut pas continuer).
        if ($script:LastFixOutcome -eq 'échec' -and "$script:LastFixText" -match 'Arrêté par le technicien') { break }
        if ($canCheck -and -not $DiagFixes[$s].AskReboot) {
            $t0 = if ($script:DiagResults.Contains($Theme)) { $script:DiagResults[$Theme].Time }
            Invoke-DiagTheme $Theme
            if (-not $script:DiagResults.Contains($Theme) -or $script:DiagResults[$Theme].Time -eq $t0) {
                Write-Log "  Réparation automatique arrêtée après « $($DiagFixes[$s].Label) » : nouvelle analyse en attente (une autre tournait), à relancer si le point reste"
                break
            }
            $now = @(if ($script:DiagResults.Contains($Theme)) { $script:DiagResults[$Theme].Rows | Where-Object Label -eq $Label })
            if (-not $now.Count -or $now[0].State -eq 'ok') {
                Save-RowFix $Theme $Label
                Write-Log "  Réparé après « $($DiagFixes[$s].Label) » : $Label"
                Show-Toast "Réparé : « $Label »" 'ok'
                $script:LastFixOutcome = 'ok'
                return
            }
        }
    }
    # Point toujours là après toutes les étapes : il n'est pas noté réglé (il reste affiché, avec les essais).
    Write-Log "  Réparation automatique terminée : $($outcomes -join ' · ')"
    if (-not $canCheck -and @($outcomes | Where-Object { $_ -like '* : ok' }).Count) { Save-RowFix $Theme $Label }
    if ($canCheck) { Invoke-DiagTheme $Theme }
    elseif ($script:View -eq 'Check') { Show-Check }
    if (-not @($outcomes | Where-Object { $_ -notlike '* : déjà faite' }).Count) { Show-Toast "« $Label » : étapes de la réparation automatique déjà faites dans cette séance, sans effet sur ce point : à traiter à la main" 'warn' }
    else { Show-Toast "Réparation automatique terminée ($($outcomes.Count) étape(s)) : voir le journal" 'info' }
    $script:LastFixOutcome = if (@($outcomes | Where-Object { $_ -like '* : ok' }).Count) { 'ok' } elseif (@($outcomes | Where-Object { $_ -like '* : échec' }).Count) { 'échec' } elseif (@($outcomes | Where-Object { $_ -like '* : rien à faire' }).Count) { 'ok' } else { 'annulée' }
}

# Logiciels réparés ou désinstallés (cible ; date) : un plantage antérieur à la réparation n'est plus compté, un
# plantage postérieur fait proposer la désinstallation. Fichier gardé dans le dossier des journaux.
$AppRepairsName = 'XPhare_Reparations_logiciels.txt'
function Save-AppRepair([string]$Target) {
    if ($SelfTest) { return }
    try { [IO.File]::AppendAllText((Join-Path $LogDir $AppRepairsName), "$((Get-Date).ToString('s'));$Target`r`n", (New-Object Text.UTF8Encoding $true)) }
    catch { Write-Log "Réparation non notée : $($_.Exception.Message)" 'WARN' }
}
# Deux cibles désignent-elles le même logiciel ? Chemins complets : identiques. Nom seul d'un côté (« LEDKeeper2.exe »
# d'un plantage .NET) : même nom de fichier. Deux « Update.exe » de dossiers différents restent distincts.
function Test-SameTarget([string]$A, [string]$B) {
    $A = $A.Trim(); $B = $B.Trim()
    if (-not $A -or -not $B) { return -not $A -and -not $B }
    if ($A.Contains('\') -and $B.Contains('\')) { return $A -eq $B }
    ($A -split '\\')[-1] -eq ($B -split '\\')[-1]
}
function Get-AppRepairDate([string]$Target, [string[]]$Lines) {
    $dates = @(foreach ($l in $Lines) { $d, $t = "$l" -split ';', 2; if ($t -and (Test-SameTarget $t $Target)) { try { [datetime]::Parse($d, [Globalization.CultureInfo]::InvariantCulture) } catch { } } })
    if ($dates.Count) { ($dates | Sort-Object -Descending)[0] }
}
function Read-AppRepairs {
    $f = Join-Path $LogDir $AppRepairsName
    @(if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue })
}
# Ligne de plantage (LastCrash, ou LastSeen d'une erreur répétée comme un plantage .NET) d'un logiciel déjà réparé
# ou désinstallé : « OK, à surveiller » si plus aucun plantage depuis, sinon désinstallation proposée.
function Update-CrashRowAfterRepair($Row, [string[]]$Lines) {
    $last = if ($Row.PSObject.Properties['LastCrash']) { $Row.LastCrash } elseif ($Row.PSObject.Properties['LastSeen']) { $Row.LastSeen }
    if (-not ($last -and $Row.PSObject.Properties['FixArg'] -and $Row.FixArg -and $Row.Fix -eq 'AppRepair')) { return }
    $rep = Get-AppRepairDate $Row.FixArg $Lines
    if (-not $rep) { return }
    if ($rep -gt [datetime]$last) {
        # Plus de bouton sur une ligne réglée ; logiciel retiré depuis (plus aucun programme de désinstallation ne lui
        # correspond, seuls des fichiers restent) : ligne retirée de la liste (Retired), elle ne concerne plus le poste.
        $Row.State = 'ok'; $Row.Fix = $null
        # (Pas une installation en échec : son logiciel n'a jamais été installé, rien ne dit qu'elle ne recommencera pas.)
        if ("$($Row.Id)" -notmatch '^(evt-msiinstaller|rel-inst-)' -and -not (Test-AppInstalled "$($Row.FixArg)")) { $Row | Add-Member NoteProperty Retired $true -Force; return }
        $Row.Detail += ' · réparé le {0:dd/MM à HH:mm}, aucun plantage depuis : à surveiller' -f $rep
    }
    else { $Row.Fix = 'AppUninstall'; $Row.Detail += ' · déjà réparé le {0:dd/MM} sans effet : désinstaller' -f $rep }
}
# Logiciel encore installé (une entrée de désinstallation lui correspond) : même recherche que les corrections (129).
function Test-AppInstalled([string]$Target) {
    # Plusieurs logiciels possibles, ou dossier encore déclaré par Windows Installer : compté installé (prudence).
    try { . ([scriptblock]::Create($AppFinderScript)); [bool](Find-XApp $Target) -or $script:XAppAmbiguous -or ($Target -match '\\' -and (Test-XMsiFolder (Split-Path $Target -Parent))) }
    catch { Write-Log "Recherche du logiciel « $Target » : $($_.Exception.Message)" 'WARN'; $true }
}

# Corrections réussies par point (thème|libellé ; date) : un point tiré des journaux (erreurs des 7 ou 30 derniers
# jours) reste sinon affiché tant que les anciennes erreurs sont dans la période, même corrigé.
$RowFixesName = 'XPhare_Corrections_points.txt'
function Save-RowFix([string]$Theme, [string]$Label) {
    if (-not $Label -or $SelfTest) { return }
    try { [IO.File]::AppendAllText((Join-Path $LogDir $RowFixesName), "$((Get-Date).ToString('s'));$Theme|$Label`r`n", (New-Object Text.UTF8Encoding $true)) }
    catch { Write-Log "Correction non notée : $($_.Exception.Message)" 'WARN' }
}
function Read-RowFixes {
    $f = Join-Path $LogDir $RowFixesName
    @(if (Test-Path -LiteralPath $f) { Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue })
}
# Point avec une dernière occurrence (LastSeen ou LastCrash) corrigé après elle : « OK, à surveiller » ; erreur revenue
# après la correction : le point reste, avec la date de la correction qui n'a pas suffi.
function Update-RowAfterFix($Row, [string]$Theme, [string[]]$Lines) {
    $p = $Row.PSObject.Properties
    $seen = if ($p['LastSeen'] -and $p['LastSeen'].Value) { [datetime]$Row.LastSeen } elseif ($p['LastCrash'] -and $p['LastCrash'].Value) { [datetime]$Row.LastCrash }
    if (-not $seen) { return }
    $fixed = Get-AppRepairDate "$Theme|$($Row.Label)" $Lines
    if (-not $fixed) { return }
    if ($fixed -gt $seen) { $Row.State = 'ok'; $Row.Detail += ' · corrigé le {0:dd/MM à HH:mm}, plus rien depuis : à surveiller (revient en rouge si l''erreur réapparaît)' -f $fixed }
    else { $Row.Detail += ' · revenu après la correction du {0:dd/MM à HH:mm} : elle n''a pas suffi' -f $fixed }
}

# Dernière recherche de pilotes réussie (« Installer les pilotes ») : date gardée dans le dossier des journaux.
$DriverCheckName = 'XPhare_Pilotes_verifies.txt'
function Save-DriverCheck {
    if ($SelfTest) { return }
    try { [IO.File]::WriteAllText((Join-Path $LogDir $DriverCheckName), (Get-Date).ToString('s'), (New-Object Text.UTF8Encoding $true)) }
    catch { Write-Log "Recherche de pilotes non notée : $($_.Exception.Message)" 'WARN' }
}
function Get-DriverCheckDate {
    $f = Join-Path $LogDir $DriverCheckName
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { [datetime]::Parse((Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim(), [Globalization.CultureInfo]::InvariantCulture) } catch { $null }
}
#endregion
