#region Recherche : « Décrire le problème »
# Mots que le client emploie pour chaque symptôme (en plus de son libellé) : servent à la recherche en texte libre.
$SymptomWords = @{
    'Un logiciel plante ou affiche une erreur' = 'logiciel application programme erreur message plante ferme bloque crash code'
    'Sauvegarde, recherche ou Bluetooth'       = 'sauvegarde backup restauration recherche indexation bluetooth casque souris store certificat'
    'Le PC est lent'                       = 'lenteur rame ralenti long freeze fige bloque demarrage ventilateur chauffe lag'
    'Le PC plante ou redémarre seul'       = 'plantage crash ecran bleu bsod redemarrage reboot eteint coupure gel'
    'Pas d''Internet ou réseau lent'       = 'internet connexion web site navigateur debit lent reseau dns'
    'Le Bureau à distance se déconnecte'   = 'rdp tse rds serveur bureau distance deconnexion coupure session'
    'Le Wi-Fi décroche'                    = 'wifi sans fil borne decroche deconnecte signal'
    'Teams ou visio de mauvaise qualité'   = 'teams visio reunion camera micro son saccade gel image audio'
    'N''imprime plus'                      = 'imprimante impression imprimer copieur scanner file bloque'
    'Session longue à s''ouvrir'           = 'session ouverture connexion profil logon gpo bienvenue long'
    'Mot de passe ou compte verrouillé'    = 'mot passe mdp compte verrouille bloque identifiant connexion refuse'
    'Outlook ou Office pose problème'      = 'outlook mail messagerie courriel word excel office licence boite synchronisation onedrive'
    'Disque plein'                         = 'disque plein espace stockage place sature'
    'Mises à jour bloquées'                = 'mise jour windows update bloque echec erreur kb installation'
    'Virus ou comportement étrange'        = 'virus malware pub publicite pirate piratage antivirus defender suspect etrange'
}
foreach ($s in $DiagSymptoms) { $s.Words = "$($SymptomWords[$s.Label])" }

# Mots équivalents : un mot de la requête cherche aussi les autres mots de son groupe.
$SearchSynonyms = @(
    @('imprimante', 'impression', 'imprimer', 'copieur', 'spooler'),
    @('lent', 'lenteur', 'rame', 'ralenti', 'performance'),
    @('internet', 'web', 'connexion', 'reseau'),
    @('wifi', 'sansfil', 'borne'),
    @('mail', 'messagerie', 'courriel', 'outlook', 'email'),
    @('mdp', 'mot', 'passe', 'identifiant'),
    @('plante', 'plantage', 'crash', 'bsod', 'bleu'),
    @('son', 'audio', 'parleur', 'casque'),
    @('camera', 'webcam'),
    @('micro', 'microphone'),
    @('maj', 'update', 'jour'),
    @('rdp', 'tse', 'rds', 'distance'),
    @('disque', 'stockage', 'espace', 'place')
)
$SearchStopWords = @('le', 'la', 'les', 'de', 'des', 'du', 'un', 'une', 'et', 'ou', 'au', 'aux', 'en', 'pour', 'pas', 'ne', 'plus', 'mon', 'ma', 'mes',
    'sa', 'ses', 'il', 'elle', 'on', 'ce', 'cet', 'cette', 'qui', 'que', 'est', 'sont', 'avec', 'sur', 'dans', 'par', 'je', 'tout', 'tous', 'tres', 'fait',
    'quand', 'depuis', 'client', 'poste', 'pc', 'ordinateur', 'probleme', 'marche', 'fonctionne', 'toujours', 'parfois', 'nous', 'vous', 'y', 'a', 'l', 'd', 'n', 's', 'qu')

# Mots d'un texte : minuscules sans accents, mots vides retirés, pluriels ramenés au singulier.
function ConvertTo-SearchTokens([string]$Text) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($w in (ConvertTo-DiagSlug $Text) -split '-') {
        if ($w.Length -lt 2 -or $SearchStopWords -contains $w) { continue }
        if ($w.Length -gt 4 -and $w -match '[sx]$') { $w = $w.Substring(0, $w.Length - 1) }
        if (-not $out.Contains($w)) { $out.Add($w) }
    }
    , $out.ToArray()
}

# Index de recherche : symptômes, thèmes, corrections et contrôles du catalogue. Title compte plus que Text.
function New-SearchIndex {
    $idx = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $DiagSymptoms.Count; $i++) {
        $s = $DiagSymptoms[$i]
        [void]$idx.Add(@{ Kind = 'Symptom'; Key = $i; Label = $s.Label; Detail = "Analyse : $(($s.Keys | ForEach-Object { $DiagThemes[$_].Label }) -join ', ')"
                          Title = ConvertTo-SearchTokens "$($s.Label) $($s.Words)"; Text = ConvertTo-SearchTokens $s.Hint; Boost = 1.2 })
    }
    foreach ($k in $DiagThemes.Keys) {
        $t = $DiagThemes[$k]
        [void]$idx.Add(@{ Kind = 'Theme'; Key = $k; Label = "Thème $($t.Label)"; Detail = $t.Hint; Title = ConvertTo-SearchTokens $t.Label; Text = ConvertTo-SearchTokens $t.Hint; Boost = 1.0 })
    }
    foreach ($k in $DiagFixes.Keys) {
        $f = $DiagFixes[$k]
        if ($f.NoJournal -or $f.NeedsArg -or $k -eq 'AutoRepair') { continue }
        [void]$idx.Add(@{ Kind = 'Fix'; Key = $k; Label = "Correction : $($f.Label)"; Detail = $f.Help; Title = ConvertTo-SearchTokens $f.Label; Text = ConvertTo-SearchTokens $f.Help; Boost = 0.8 })
    }
    foreach ($c in $CatalogChecks) {
        [void]$idx.Add(@{ Kind = 'Theme'; Key = $c.ThemeKey; Label = "Contrôle du catalogue : $($c.Label)"; Detail = "Thème $($DiagThemes[$c.ThemeKey].Label)"
                          Title = ConvertTo-SearchTokens "$($c.Label) $($c.Words)"; Text = @(); Boost = 1.1 })
    }
    foreach ($g in @($DiagGuides)) {
        [void]$idx.Add(@{ Kind = 'Guide'; Key = $g.Id; Label = "$(if ($g.Source -eq 'appris') { 'Guide proposé par un technicien' } else { 'Guide' }) : $($g.Title)"; Detail = "$($g.Steps.Count) étapes : $($g.Steps[0])…"
                          Title = ConvertTo-SearchTokens "$($g.Title) $($g.Words)"; Text = ConvertTo-SearchTokens ($g.Steps -join ' '); Boost = 1.0 })
    }
    , $idx
}

# Entrées de l'index les plus proches de la requête : mot exact dans le titre 3 points, dans le texte 1 point,
# début de mot (4 lettres au moins) moitié moins, synonyme à 70 %. Renvoie au plus $Top entrées avec leur Score.
function Find-DiagMatches([string]$Query, $Index, $Synonyms, [int]$Top = 6) {
    $terms = @{}
    $words = ConvertTo-SearchTokens $Query   # variable : la liste est parcourue mot à mot (sortie de commande : d'un bloc)
    foreach ($q in $words) {
        $terms[$q] = 1.0
        foreach ($g in $Synonyms) { if ($g -contains $q) { foreach ($syn in $g) { if (-not $terms.ContainsKey($syn)) { $terms[$syn] = 0.7 } } } }
    }
    if (-not $terms.Count) { return @() }
    $hit = { param($t, $words) if ($words -contains $t) { 1.0 } elseif ($t.Length -ge 4 -and @($words | Where-Object { $_.StartsWith($t) -or ($_.Length -ge 4 -and $t.StartsWith($_)) }).Count) { 0.5 } else { 0 } }
    $scored = foreach ($e in $Index) {
        $score = 0.0
        foreach ($t in $terms.Keys) { $score += $terms[$t] * (3 * (& $hit $t $e.Title) + (& $hit $t $e.Text)) }
        if ($score -gt 0) { [pscustomobject]@{ Entry = $e; Score = $score * $e.Boost } }
    }
    @($scored | Sort-Object Score -Descending | Select-Object -First $Top)
}

# Codes d'erreur cités dans un texte : 0x80070643, 80070643, -2147024891, ou « erreur 1603 ». Pour chacun :
# explication connue (Get-KnownErrorCodes), sinon message de Windows, avec la famille du code (Windows Update…).
# Codes du Gestionnaire de périphériques (« code 43 ») : sens propre, différent du code système de même numéro.
function Get-DeviceProblemCodes {
    @{
        1  = @{ Text = 'périphérique mal configuré : réinstaller son pilote'; Fix = 'PnpRescan' }
        3  = @{ Text = 'pilote endommagé ou mémoire insuffisante : réinstaller le pilote' }
        10 = @{ Text = 'le périphérique ne peut pas démarrer : pilote du constructeur à installer ou mettre à jour'; Fix = 'PnpRescan' }
        12 = @{ Text = 'ressources insuffisantes (conflit) : désactiver un autre périphérique, mettre à jour le BIOS' }
        14 = @{ Text = 'redémarrage nécessaire pour que le périphérique fonctionne'; Fix = 'Reboot' }
        18 = @{ Text = 'pilote à réinstaller' }
        19 = @{ Text = 'informations de configuration du registre abîmées : désinstaller le périphérique puis relancer la détection'; Fix = 'PnpRescan' }
        21 = @{ Text = 'Windows est en train de retirer le périphérique : redémarrer'; Fix = 'Reboot' }
        22 = @{ Text = 'périphérique désactivé : l''activer dans le Gestionnaire de périphériques' }
        24 = @{ Text = 'périphérique absent, mal branché ou mal installé : le rebrancher, relancer la détection'; Fix = 'PnpRescan' }
        28 = @{ Text = 'aucun pilote installé : installer le pilote du constructeur' }
        29 = @{ Text = 'périphérique désactivé dans le BIOS (micrologiciel) : l''activer dans le BIOS' }
        31 = @{ Text = 'le pilote ne se charge pas : mettre à jour ou réinstaller le pilote' }
        32 = @{ Text = 'pilote ou service du périphérique désactivé' }
        37 = @{ Text = 'le pilote n''a pas pu s''initialiser : réinstaller le pilote' }
        38 = @{ Text = 'une version précédente du pilote est encore en mémoire : redémarrer'; Fix = 'Reboot' }
        39 = @{ Text = 'pilote endommagé ou manquant : réinstaller le pilote' }
        41 = @{ Text = 'pilote chargé mais périphérique introuvable : relancer la détection'; Fix = 'PnpRescan' }
        43 = @{ Text = 'Windows a arrêté le périphérique car il signale un problème : pilote du constructeur, câble ou port USB, sinon panne matérielle' }
        45 = @{ Text = 'périphérique débranché : le rebrancher'; Fix = 'PnpRescan' }
        47 = @{ Text = 'périphérique retiré en toute sécurité : le débrancher puis le rebrancher' }
        48 = @{ Text = 'pilote bloqué (incompatible avec Windows) : installer une version récente du pilote' }
        49 = @{ Text = 'registre système trop volumineux : désinstaller les périphériques fantômes' }
        52 = @{ Text = 'pilote non signé ou signature refusée (Secure Boot) : installer un pilote signé du constructeur' }
        54 = @{ Text = 'échec interne du périphérique : redémarrer, sinon réinstaller le pilote'; Fix = 'Reboot' }
    }
}

# « code 43 » dans une phrase qui parle d'un périphérique : code du Gestionnaire de périphériques.
$DeviceWords = '(?i)p[ée]riph|pilote|driver|gestionnaire|device|usb|carte (graphique|r[ée]seau|son)|webcam|cam[ée]ra|bluetooth|audio|clavier|souris|[ée]cran|wi-?fi'
function Get-DeviceCodeInfo([string]$Text) {
    if ($Text -notmatch $DeviceWords) { return }
    $table = Get-DeviceProblemCodes
    foreach ($m in [regex]::Matches($Text, '(?i)\bcode\s*:?\s*(\d{1,2})\b')) {
        $n = [int]$m.Groups[1].Value
        if ($table.ContainsKey($n)) {
            [pscustomobject]@{ Code = "$n"; Family = 'Gestionnaire de périphériques'; Text = $table[$n].Text; Fix = $table[$n].Fix; Theme = 'Hardware'; Known = $true; WebQuery = "code $n gestionnaire de périphériques" }
        }
    }
}

function Get-ErrorCodeInfo([string]$Text) {
    # Codes du Gestionnaire de périphériques d'abord : leur numéro n'est pas relu comme code système.
    $device = @(Get-DeviceCodeInfo $Text)
    $device
    if ($device.Count) { $Text = [regex]::Replace($Text, '(?i)\bcode\s*:?\s*\d{1,2}\b', ' ') }
    $found = New-Object System.Collections.Generic.List[uint32]
    $addCode = { param([int64]$v) if ($v -lt 0) { $v += 4294967296 }; if ($v -ge 0 -and $v -le 4294967295 -and -not $found.Contains([uint32]$v)) { $found.Add([uint32]$v) } }
    foreach ($m in [regex]::Matches($Text, '(?i)\b0x([0-9a-f]{1,8})\b')) { & $addCode ([Convert]::ToInt64($m.Groups[1].Value, 16)) }
    foreach ($m in [regex]::Matches($Text, '(?i)(?<![\w-])([8c][0-9a-f]{7})\b')) { if ($m.Groups[1].Value -match '[a-f]' -or $m.Groups[1].Value -match '^[8c]00') { & $addCode ([Convert]::ToInt64($m.Groups[1].Value, 16)) } }
    foreach ($m in [regex]::Matches($Text, '(?<![\w-])-(2147\d{6}|1073\d{6})\b')) { & $addCode (-[int64]$m.Groups[1].Value) }
    foreach ($m in [regex]::Matches($Text, '(?i)\b(?:code|erreur|error|err)\s*:?\s*(\d{1,5})\b')) { & $addCode ([int64]$m.Groups[1].Value) }
    $known = Get-KnownErrorCodes
    foreach ($c in $found) {
        $hex = '{0:X8}' -f $c
        $family = switch -Regex ($hex) {
            '^8024' { 'Windows Update'; break } '^800F' { 'composants de Windows (DISM)'; break } '^C190' { 'mise à niveau de Windows'; break }
            '^80072[EF]' { 'connexion Internet (WinHTTP)'; break } '^8007' { 'Windows (code système)'; break } '^C0' { 'noyau ou pilote (NTSTATUS)'; break }
            '^0000' { 'code système, Windows Installer ou écran bleu'; break } default { 'Windows' }
        }
        $k = $known[$hex]
        $text = if ($k) { $k.Text }
                else {
                    # Message de Windows (en français sur un Windows français). 0x8007xxxx : code système dans les 16 bits bas.
                    $sys = if ($hex -match '^8007') { [int]($c -band 0xFFFF) } else { [int]([int64]$c - $(if ($c -gt 2147483647) { 4294967296 } else { 0 })) }
                    $msg = try { (New-Object ComponentModel.Win32Exception $sys).Message } catch { '' }
                    if ($msg -and $msg -notmatch '(?i)erreur inconnue|unknown error') { $msg.TrimEnd('.', ' ') } else { 'code non répertorié : chercher sur le site de Microsoft' }
                }
        [pscustomobject]@{ Code = "0x$hex"; Family = $family; Text = $text; Fix = $(if ($k) { $k.Fix }); Theme = $(if ($k) { $k.Theme }); Known = [bool]$k }
    }
}

$script:DiagQuery = ''
$script:DiagFound = @()   # résultats de la dernière recherche : @{ Kind; Key; Label; Detail; Actions }

# Recherche lancée depuis la zone « Décrire le problème » : codes d'erreur d'abord, puis symptômes, thèmes, corrections.
function Invoke-DiagSearch([string]$Query) {
    $script:DiagQuery = "$Query".Trim()
    $out = New-Object System.Collections.ArrayList
    if ($script:DiagQuery) {
        foreach ($c in Get-ErrorCodeInfo $script:DiagQuery) {
            $acts = @()
            if ($c.Theme -and $DiagThemes.Contains($c.Theme)) { $acts += @{ Kind = 'Theme'; Key = $c.Theme; Text = "Analyser : $($DiagThemes[$c.Theme].Label)" } }
            if ($c.Fix -and $DiagFixes.Contains($c.Fix)) { $acts += @{ Kind = 'Fix'; Key = $c.Fix; Theme = $c.Theme; Text = $DiagFixes[$c.Fix].Label } }
            $acts += @{ Kind = 'Web'; Key = $(if ($c.PSObject.Properties['WebQuery']) { $c.WebQuery } else { $c.Code }); Text = 'Chercher chez Microsoft' }
            [void]$out.Add(@{ Label = "Code $($c.Code) · $($c.Family)"; Detail = $c.Text; Actions = $acts })
        }
        foreach ($m in Find-DiagMatches $script:DiagQuery (New-SearchIndex) $SearchSynonyms) {
            $e = $m.Entry
            $act = switch ($e.Kind) {
                'Symptom' { @{ Kind = 'Symptom'; Key = $e.Key; Text = 'Analyser' } }
                'Theme'   { @{ Kind = 'Theme'; Key = $e.Key; Text = 'Analyser' } }
                'Fix'     { @{ Kind = 'Fix'; Key = $e.Key; Theme = ''; Text = 'Appliquer' } }
                'Guide'   { @{ Kind = 'Guide'; Key = $e.Key; Text = 'Suivre le guide' } }
            }
            [void]$out.Add(@{ Label = $e.Label; Detail = $e.Detail; Actions = @($act) })
        }
        Write-Log "Diagnostic · recherche « $($script:DiagQuery) » : $($out.Count) résultat(s)."
    }
    $script:DiagFound = @($out)
    Update-DiagSearchResults
}

function Invoke-SearchAction($Action) {
    switch ($Action.Kind) {
        'Symptom' { Invoke-DiagSymptom ([int]$Action.Key) }
        'Theme'   { Invoke-DiagTheme $Action.Key; $ContentScroll.ScrollToTop() }
        'Fix'     { Invoke-DiagFix $Action.Key $Action.Theme }
        'Guide'   { Show-DiagGuide $Action.Key }
        # Seul le code d'erreur part dans l'adresse (aucune donnée du poste ni du client).
        'Web'     { if ($Action.Key -match '^(0x[0-9A-F]{8}|code \d{1,2} gestionnaire de périphériques)$') { Start-Process ('https://learn.microsoft.com/fr-fr/search/?terms=' + [uri]::EscapeDataString($Action.Key)) } }
    }
}
#endregion
