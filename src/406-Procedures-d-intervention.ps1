#region Procédures d'intervention : listes guidées pour les interventions courantes (nouveau poste, PC lent…)
# Une procédure mêle des étapes automatiques et des étapes faites à la main :
#   [Analyse:Thème] texte      : analyse de diagnostic lancée par l'outil (clé de $DiagThemes, ex. Security) ;
#   [Correction:Id] texte      : correction lancée par l'outil (clé de $DiagFixes, ex. DiskClean), avec ses questions ;
#   texte seul                 : étape à faire à la main, cochée une fois faite.
# Les étapes automatiques cochées sont lancées dans l'ordre (arrêt à la première correction en échec) ; tout est noté
# dans le journal de l'intervention, donc dans la fiche. Le catalogue ajoute les siennes (type Procédure, même
# écriture que les guides : étapes séparées par « | »), à partager entre techniciens.
$InterventionProcedures = New-Object System.Collections.ArrayList
foreach ($p in @(
    @{ Id = 'proc-nouveau-poste'; Title = 'Nouveau poste à préparer'; Words = 'nouveau poste installation preparation livraison'
       Steps = @('[Analyse:Updates] Vérifier Windows Update', 'Renommer le poste selon la règle du client', 'Joindre le domaine ou Microsoft Entra ID',
                 'Installer les logiciels du panier (vue Installer)', '[Correction:Privacy] Réglages de confidentialité', '[Correction:RestoreEnable] Activer les points de restauration',
                 'Installer les imprimantes du client', 'Ouvrir la session de l''utilisateur et vérifier sa messagerie', '[Analyse:Security] Vérifier la sécurité',
                 'Activer BitLocker et ranger la clé de récupération', 'Vérifier la sauvegarde des données de l''utilisateur') }
    @{ Id = 'proc-pc-lent'; Title = 'PC lent'; Words = 'lent lenteur rame ralenti demarrage'
       Steps = @('[Analyse:Performance] Mesurer les performances', '[Analyse:Disk] Vérifier l''espace disque', '[Correction:DiskClean] Libérer de l''espace',
                 '[Correction:StartupManage] Réduire les programmes au démarrage', '[Correction:LightTweaks] Réglages légers de Windows', '[Analyse:Hardware] Vérifier le matériel (disque, mémoire, batterie)',
                 'Disque mécanique ou moins de 8 Go de mémoire : proposer un SSD ou de la mémoire', 'Redémarrer puis comparer (bilan avant / après du rapport)') }
    @{ Id = 'proc-depart-salarie'; Title = 'Départ d''un salarié'; Words = 'depart salarie demission fin contrat compte'
       Steps = @('Sauvegarder les données du compte (Documents, Bureau, messagerie)', 'Convertir la boîte aux lettres en boîte partagée ou la transférer au responsable',
                 'Désactiver le compte (domaine, Microsoft 365) et changer son mot de passe', 'Retirer les licences et les accès (VPN, logiciels métier, partages)',
                 'Récupérer le matériel (ordinateur, téléphone, badges, clés)', 'Préparer le poste pour la personne suivante (procédure Revente ou réaffectation)') }
    @{ Id = 'proc-apres-attaque'; Title = 'Après une attaque ou un virus'; Words = 'virus attaque piratage rancongiciel ransomware phishing compromis'
       Steps = @('Débrancher le poste du réseau (câble et Wi-Fi) sans l''éteindre', '[Correction:DefenderUpdate] Mettre à jour l''antivirus', '[Correction:DefenderScan] Analyse antivirus',
                 '[Correction:SafetyScanner] Second avis Microsoft', '[Analyse:Security] Vérifier la sécurité', 'Changer les mots de passe depuis un autre appareil sain (messagerie en premier)',
                 'Vérifier les règles de transfert et de redirection de la messagerie', 'Vérifier que les sauvegardes sont intactes et déconnectées du réseau',
                 'Déclarer l''incident sur cybermalveillance.gouv.fr ; porter plainte si nécessaire', 'Prévenir les contacts si des messages frauduleux ont été envoyés') }
    @{ Id = 'proc-revente'; Title = 'Revente ou réaffectation du poste'; Words = 'revente reaffectation recyclage reinitialisation don'
       Steps = @('Sauvegarder les données de l''utilisateur', 'Se déconnecter des comptes (Microsoft, Office, navigateurs) et retirer la licence Office',
                 'Retirer le poste du domaine, d''Intune ou d''Entra ID', 'Noter la clé BitLocker ou désactiver BitLocker', '[Analyse:Hardware] Relever l''état du matériel (batterie, disque)',
                 'Réinitialiser ce PC en supprimant tout (option « nettoyer le lecteur »)', 'Vérifier l''écran d''accueil de Windows après la réinitialisation') }
)) { $p.Source = 'outil'; [void]$InterventionProcedures.Add($p) }
foreach ($p in @($CatalogGuides | Where-Object { $_.Kind -eq 'procedure' })) { $p.Source = 'catalogue'; [void]$InterventionProcedures.Add($p) }

# Étape lue : Kind (Analyse, Correction ou Manuel), Key, Text, Known (l'outil sait la lancer).
function ConvertFrom-ProcedureStep([string]$Step) {
    $m = [regex]::Match($Step, '^\s*\[(?<k>analyse|correction)\s*:\s*(?<id>[\w-]+)\]\s*(?<t>.*)$', 'IgnoreCase')
    if (-not $m.Success) { return [pscustomobject]@{ Kind = 'Manuel'; Key = ''; Text = $Step.Trim(); Known = $true } }
    $kind = if ($m.Groups['k'].Value -match '^a') { 'Analyse' } else { 'Correction' }
    $key = $m.Groups['id'].Value
    $known = if ($kind -eq 'Analyse') { $DiagThemes.Contains($key) } else { $DiagFixes.Contains($key) }
    $text = $m.Groups['t'].Value.Trim()
    if (-not $text) { $text = if (-not $known) { $key } elseif ($kind -eq 'Analyse') { "Analyse : $($DiagThemes[$key].Label)" } else { $DiagFixes[$key].Label } }
    [pscustomobject]@{ Kind = $kind; Key = $key; Text = $text; Known = $known }
}

# Bilan noté dans le journal : étapes à la main faites et restantes, étapes automatiques lancées.
function Format-ProcedureResult($Steps, $Done, $Launched) {
    $manual = @($Steps | Where-Object Kind -eq 'Manuel')
    $left = @($manual | Where-Object { $Done -notcontains $_.Text } | ForEach-Object Text)
    $parts = @("$(@($manual | Where-Object { $Done -contains $_.Text }).Count)/$($manual.Count) étape(s) à la main faite(s)")
    if (@($Launched).Count) { $parts += "$(@($Launched).Count) étape(s) automatique(s) lancée(s)" }
    if ($left.Count) { $parts += 'restent : ' + ($left -join ' ; ') }
    $parts -join ' · '
}

function Show-InterventionProcedure([string]$Id) {
    $p = @($InterventionProcedures | Where-Object { $_.Id -eq $Id })[0]
    if (-not $p) { return }
    $steps = @($p.Steps | ForEach-Object { ConvertFrom-ProcedureStep $_ })
    $canFix = -not $AuditMode
    $choices = @(for ($i = 0; $i -lt $steps.Count; $i++) {
        $s = $steps[$i]
        $auto = $s.Kind -ne 'Manuel' -and $s.Known -and ($s.Kind -eq 'Analyse' -or $canFix)
        $detail = if (-not $s.Known) { "Étape automatique inconnue de cette version ($($s.Kind) $($s.Key)) : à faire à la main" }
                  elseif ($s.Kind -eq 'Manuel') { 'À faire à la main : cocher une fois faite' }
                  elseif (-not $auto) { 'Mode audit (lecture seule) : correction non lancée' }
                  else { "Lancée par l'outil à la fermeture de cette fenêtre ($(if ($s.Kind -eq 'Analyse') { 'analyse' } else { 'correction, avec ses questions et sa sauvegarde' }))" }
        @{ Key = "$i"; Label = "$($i + 1). $($s.Text)"; Detail = $detail; Checked = $auto; Enabled = ($s.Kind -eq 'Manuel' -or -not $s.Known -or $auto) }
    })
    $r = Show-ChoiceDialog $p.Title "Étapes automatiques cochées : lancées dans l'ordre à la fermeture. Étapes à la main : cocher celles qui sont faites. Tout est noté dans la fiche." @(@{ Header = 'Étapes'; Choices = $choices })
    if ($null -eq $r) { return }
    $done = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($r["$i"] -and ($steps[$i].Kind -eq 'Manuel' -or -not $steps[$i].Known)) { $steps[$i].Text } })
    $todo = @(for ($i = 0; $i -lt $steps.Count; $i++) { if ($r["$i"] -and $steps[$i].Kind -ne 'Manuel' -and $steps[$i].Known) { $steps[$i] } })
    $manualSteps = @($steps | ForEach-Object { if ($_.Kind -ne 'Manuel' -and -not $_.Known) { [pscustomobject]@{ Kind = 'Manuel'; Key = ''; Text = $_.Text; Known = $true } } else { $_ } })
    $text = Format-ProcedureResult $manualSteps $done $todo
    Write-Log "Procédure « $($p.Title) » : $text"
    Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = "Procédure : $($p.Title)" }) $text $false
    if (-not $todo.Count) { Show-Toast 'Procédure notée dans la fiche' 'info'; return }
    Invoke-QueuedAction "Procédure : $($p.Title)" {
        param($d)
        $n = 0
        foreach ($s in $d.Todo) {
            if ($s.Kind -eq 'Analyse') { Invoke-DiagTheme $s.Key; $n++; continue }
            Invoke-DiagFixTracked $s.Key ''
            if ($script:LastFixOutcome -ne 'ok') { throw "arrêtée à « $($s.Text) » ($($script:LastFixOutcome)) après $n étape(s)" }
            $n++
        }
        "$n étape(s) automatique(s) faite(s)"
    } @{ Todo = $todo } '*'
}

function Select-InterventionProcedure {
    $choices = @($InterventionProcedures | ForEach-Object {
        $auto = @($_.Steps | Where-Object { $_ -match '^\s*\[' }).Count
        @{ Key = $_.Id; Label = $_.Title; Detail = "$(@($_.Steps).Count) étapes, dont $auto automatique(s)$(if ($_.Source -eq 'catalogue') { ' · catalogue' })"; Checked = $false; Enabled = $true } })
    $r = Show-ChoiceDialog 'Procédures d''intervention' 'Listes guidées pour les interventions courantes. Le catalogue peut en ajouter (type Procédure).' @(@{ Header = 'Procédures'; Single = $true; Choices = $choices })
    if ($null -eq $r) { return }
    $id = @($r.Keys | Where-Object { $r[$_] })[0]
    if ($id) { Show-InterventionProcedure $id }
}
#endregion
