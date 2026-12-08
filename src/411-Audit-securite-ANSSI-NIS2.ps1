#region Audit de sécurité pour les PME : mesures techniques du guide d'hygiène de l'ANSSI + questions NIS2
# Lecture seule : rien n'est modifié sur le poste. Chaque contrôle est rangé dans une section du guide d'hygiène
# informatique de l'ANSSI et reçoit une priorité (1 = à corriger d'abord). Les mesures organisationnelles, que
# l'outil ne peut pas vérifier seul, sont posées au client (oui / non). Rapport « conforme / à corriger » en HTML
# et PDF, à remettre (et à facturer) au client. Ce n'est ni une certification ni un audit NIS2 officiel.
$AuditSections = [ordered]@{
    Acces = 'Authentifier et contrôler les accès'; Postes = 'Sécuriser les postes'; Reseau = 'Sécuriser le réseau'; Admin = 'Sécuriser l''administration'
    Nomade = 'Gérer le nomadisme'; MaJ = 'Maintenir le système d''information à jour'; Gouvernance = 'Organisation et gouvernance (NIS2)'
}
$AuditUpdateMaxDays = 45
$AuditSignatureMaxDays = 3
$AuditQuestions = @(
    @{ Id = 'q-sauvegarde'; Section = 'Gouvernance'; Priority = 1; Text = 'Les données sont sauvegardées régulièrement, avec une copie hors ligne ou hors site'; Advice = 'Mettre en place la règle 3-2-1 : trois copies, deux supports, une hors ligne (protège des rançongiciels).' }
    @{ Id = 'q-restauration'; Section = 'Gouvernance'; Priority = 1; Text = 'Une restauration de sauvegarde a été testée ces 12 derniers mois'; Advice = 'Tester une restauration complète au moins une fois par an et noter le temps nécessaire.' }
    @{ Id = 'q-mfa'; Section = 'Acces'; Priority = 1; Text = 'L''authentification à plusieurs facteurs est activée sur la messagerie et les accès à distance'; Advice = 'Activer la double authentification (Microsoft 365, VPN, bureau à distance) : c''est la mesure la plus efficace contre le vol de comptes.' }
    @{ Id = 'q-departs'; Section = 'Acces'; Priority = 2; Text = 'Les comptes des personnes qui quittent l''entreprise sont désactivés le jour du départ'; Advice = 'Écrire une procédure de départ (comptes, licences, matériel) et l''appliquer le jour même.' }
    @{ Id = 'q-admin'; Section = 'Admin'; Priority = 2; Text = 'Les droits administrateur sont réservés à des comptes dédiés, distincts des comptes de tous les jours'; Advice = 'Créer des comptes d''administration séparés, utilisés seulement pour administrer.' }
    @{ Id = 'q-inventaire'; Section = 'Gouvernance'; Priority = 2; Text = 'Il existe un inventaire à jour des postes, serveurs, logiciels et comptes'; Advice = 'Tenir un inventaire (l''inventaire du poste de XPhare peut servir de base).' }
    @{ Id = 'q-sensibilisation'; Section = 'Gouvernance'; Priority = 2; Text = 'Les salariés ont été sensibilisés à l''hameçonnage et aux arnaques cette année'; Advice = 'Organiser une courte sensibilisation annuelle (ressources gratuites de cybermalveillance.gouv.fr).' }
    @{ Id = 'q-incident'; Section = 'Gouvernance'; Priority = 2; Text = 'Une procédure écrite indique quoi faire en cas d''incident (qui appeler, quoi couper)'; Advice = 'Rédiger une fiche réflexe d''une page, affichée et connue de tous.' }
    @{ Id = 'q-responsable'; Section = 'Gouvernance'; Priority = 3; Text = 'Une personne est désignée responsable de la sécurité informatique'; Advice = 'Désigner un référent (en interne ou chez le prestataire) et le faire connaître.' }
    @{ Id = 'q-prestataires'; Section = 'Gouvernance'; Priority = 3; Text = 'Les prestataires qui accèdent au système d''information sont connus et leurs accès encadrés'; Advice = 'Lister les prestataires, leurs accès et les clauses de sécurité de leurs contrats.' }
)

# Contrôles techniques (lecture seule), lancés en arrière-plan. Chaque ligne : Id, Section, Label, State (ok, warn,
# err, na), Detail, Advice, Priority. Un contrôle impossible (droits, composant absent) est « na », jamais une erreur.
function Get-SecurityAuditChecks {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($id, $sec, $label, $state, $detail, $advice, $prio) [void]$rows.Add([pscustomobject]@{ Id = $id; Section = $sec; Label = $label; State = $state; Detail = $detail; Advice = $advice; Priority = $prio }) }
    $reg = { param($path, $name) try { (Get-ItemProperty -LiteralPath $path -Name $name -ErrorAction Stop).$name } catch { $null } }

    # Mises à jour : version de Windows encore suivie, dernière mise à jour installée.
    try {
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $build = [int]$cv.CurrentBuildNumber
        $isServer = "$($cv.InstallationType)" -eq 'Server'
        if (-not $isServer -and $build -lt 22000) { & $add 'os' 'MaJ' 'Version de Windows suivie par Microsoft' 'err' "Windows 10 (build $build) : plus de correctifs de sécurité gratuits depuis octobre 2025" 'Passer à Windows 11 ou souscrire aux mises à jour de sécurité étendues (ESU).' 1 }
        else {
            # Le registre garde « Windows 10 » dans le nom même sous Windows 11 : le numéro de build fait foi.
            $name = if (-not $isServer -and $build -ge 22000) { "$($cv.ProductName)" -replace 'Windows 10', 'Windows 11' } else { "$($cv.ProductName)" }
            & $add 'os' 'MaJ' 'Version de Windows suivie par Microsoft' 'ok' "$name $($cv.DisplayVersion) (build $build)" '' 1
        }
    } catch { & $add 'os' 'MaJ' 'Version de Windows suivie par Microsoft' 'na' $_.Exception.Message '' 1 }
    try {
        $last = @(Get-HotFix -ErrorAction Stop | Where-Object InstalledOn | Sort-Object InstalledOn -Descending)[0]
        $days = if ($last) { [int]((Get-Date) - $last.InstalledOn).TotalDays } else { 9999 }
        & $add 'updates' 'MaJ' 'Mises à jour de Windows récentes' $(if ($days -le $AuditUpdateMaxDays) { 'ok' } elseif ($days -le 90) { 'warn' } else { 'err' }) $(if ($last) { "Dernière installée il y a $days jour(s) ($($last.HotFixID))" } else { 'Aucune mise à jour trouvée' }) 'Laisser Windows Update installer les correctifs chaque mois et redémarrer.' 1
    } catch { & $add 'updates' 'MaJ' 'Mises à jour de Windows récentes' 'na' $_.Exception.Message '' 1 }

    # Antivirus : Defender (ou antivirus déclaré au Centre de sécurité) actif, temps réel, signatures récentes.
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        if (-not $mp.AntivirusEnabled -or -not $mp.RealTimeProtectionEnabled) {
            $other = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue | Where-Object displayName -notmatch 'Defender')
            if ($other.Count) { & $add 'av' 'Postes' 'Antivirus actif' 'ok' "Antivirus déclaré : $(($other | ForEach-Object displayName) -join ', ')" '' 1 }
            else { & $add 'av' 'Postes' 'Antivirus actif' 'err' 'Protection en temps réel désactivée' 'Réactiver la protection en temps réel de l''antivirus.' 1 }
        }
        else {
            $age = [int]$mp.AntivirusSignatureAge
            & $add 'av' 'Postes' 'Antivirus actif et à jour' $(if ($age -le $AuditSignatureMaxDays) { 'ok' } else { 'warn' }) "Microsoft Defender, signatures de $age jour(s)" 'Vérifier que les signatures se mettent à jour chaque jour.' 1
        }
    } catch {
        $other = @(Get-CimInstance -Namespace root\SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
        if ($other.Count) { & $add 'av' 'Postes' 'Antivirus actif' 'ok' "Antivirus déclaré : $(($other | ForEach-Object displayName) -join ', ')" '' 1 }
        else { & $add 'av' 'Postes' 'Antivirus actif' 'na' 'État de l''antivirus illisible' '' 1 }
    }

    # Pare-feu actif sur les trois profils.
    try {
        $off = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { -not $_.Enabled } | ForEach-Object Name)
        & $add 'fw' 'Reseau' 'Pare-feu actif sur tous les réseaux' $(if ($off.Count) { 'err' } else { 'ok' }) $(if ($off.Count) { "Désactivé pour : $($off -join ', ')" } else { 'Domaine, privé et public' }) 'Réactiver le pare-feu de Windows sur tous les profils.' 1
    } catch { & $add 'fw' 'Reseau' 'Pare-feu actif sur tous les réseaux' 'na' $_.Exception.Message '' 1 }

    # Comptes : utilisateur administrateur, Administrateur intégré, Invité.
    try {
        # Avec l'UAC, le groupe Administrateurs n'apparaît dans le jeton qu'« utilisé pour les refus » : ni IsInRole ni
        # Groups ne le voient. whoami /groups le liste, quelle que soit la langue de Windows (colonne du SID).
        $groups = @(& "$env:SystemRoot\System32\whoami.exe" /groups /fo csv 2>$null | ConvertFrom-Csv)
        if (-not $groups.Count) { throw 'groupes du compte illisibles' }
        $isAdmin = @($groups | Where-Object { $_.PSObject.Properties.Value -contains 'S-1-5-32-544' }).Count -gt 0
        & $add 'useradmin' 'Admin' 'Travail quotidien sans droits administrateur' $(if ($isAdmin) { 'warn' } else { 'ok' }) $(if ($isAdmin) { "Le compte $env:USERNAME est administrateur du poste" } else { "Le compte $env:USERNAME est un compte standard" }) 'Donner à l''utilisateur un compte standard ; garder un compte administrateur séparé.' 2
    } catch { & $add 'useradmin' 'Admin' 'Travail quotidien sans droits administrateur' 'na' $_.Exception.Message '' 2 }
    try {
        $users = @(Get-LocalUser -ErrorAction Stop)
        $builtin = @($users | Where-Object { $_.SID.Value -match '-500$' -and $_.Enabled })
        $guest = @($users | Where-Object { $_.SID.Value -match '-501$' -and $_.Enabled })
        & $add 'builtin' 'Acces' 'Compte Administrateur intégré désactivé' $(if ($builtin.Count) { 'warn' } else { 'ok' }) $(if ($builtin.Count) { "Compte « $($builtin[0].Name) » actif" } else { 'Désactivé' }) 'Désactiver le compte Administrateur intégré (ou le protéger par LAPS).' 2
        & $add 'guest' 'Acces' 'Compte Invité désactivé' $(if ($guest.Count) { 'err' } else { 'ok' }) $(if ($guest.Count) { 'Compte Invité actif' } else { 'Désactivé' }) 'Désactiver le compte Invité.' 1
    } catch { & $add 'builtin' 'Acces' 'Comptes locaux' 'na' $_.Exception.Message '' 2 }

    # Contrôle de compte d'utilisateur (UAC).
    $lua = & $reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'
    $prompt = & $reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin'
    & $add 'uac' 'Admin' 'Contrôle de compte d''utilisateur (UAC) actif' $(if ($lua -eq 0) { 'err' } elseif ($prompt -eq 0) { 'warn' } else { 'ok' }) $(if ($lua -eq 0) { 'UAC désactivé' } elseif ($prompt -eq 0) { 'Élévation sans demande de confirmation' } else { 'Actif' }) 'Réactiver l''UAC avec demande de confirmation.' 1

    # Bureau à distance : si ouvert, authentification au niveau du réseau exigée.
    $deny = & $reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    if ($deny -eq 0) {
        $nla = & $reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'UserAuthentication'
        & $add 'rdp' 'Admin' 'Bureau à distance protégé' $(if ($nla -eq 1) { 'warn' } else { 'err' }) $(if ($nla -eq 1) { 'Ouvert, avec authentification réseau (NLA) : ne jamais l''exposer directement sur Internet' } else { 'Ouvert sans authentification réseau (NLA)' }) 'Exiger la NLA, passer par un VPN, et fermer le bureau à distance s''il ne sert pas.' 1
    }
    else { & $add 'rdp' 'Admin' 'Bureau à distance fermé ou protégé' 'ok' 'Bureau à distance fermé' '' 1 }

    # SMBv1, LLMNR, exécution automatique.
    $smb1 = & $reg 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' 'Start'
    $smb1Srv = & $reg 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' 'SMB1'
    $smbOn = ($null -ne $smb1 -and $smb1 -ne 4) -or $smb1Srv -eq 1
    & $add 'smb1' 'Reseau' 'Ancien protocole SMBv1 désactivé' $(if ($smbOn) { 'err' } else { 'ok' }) $(if ($smbOn) { 'SMBv1 présent (utilisé par WannaCry et d''autres rançongiciels)' } else { 'Absent ou désactivé' }) 'Désactiver SMBv1 (correction « Désactiver SMBv1 » du diagnostic).' 1
    $llmnr = & $reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast'
    & $add 'llmnr' 'Reseau' 'Résolution de noms LLMNR désactivée' $(if ($llmnr -eq 0) { 'ok' } else { 'warn' }) $(if ($llmnr -eq 0) { 'Désactivée par stratégie' } else { 'Active (permet de voler des mots de passe sur le réseau local)' }) 'Désactiver LLMNR par stratégie de groupe (Client DNS > Désactiver la résolution de noms multidiffusion).' 3
    $autorun = @((& $reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun'), (& $reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoDriveTypeAutoRun')) | Where-Object { $null -ne $_ }
    $autoOff = @($autorun | Where-Object { $_ -eq 255 }).Count
    & $add 'autorun' 'Postes' 'Exécution automatique des clés USB désactivée' $(if ($autoOff) { 'ok' } else { 'warn' }) $(if ($autoOff) { 'Désactivée pour tous les lecteurs' } else { 'Non bloquée par stratégie' }) 'Bloquer l''exécution automatique pour tous les lecteurs (NoDriveTypeAutoRun = 255).' 3

    # Démarrage sécurisé, chiffrement du disque système, verrouillage de session.
    $sb = & $reg 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
    & $add 'secureboot' 'Postes' 'Démarrage sécurisé (Secure Boot) actif' $(if ($sb -eq 1) { 'ok' } elseif ($null -eq $sb) { 'na' } else { 'warn' }) $(if ($sb -eq 1) { 'Actif' } elseif ($null -eq $sb) { 'Démarrage BIOS ancien ou état illisible' } else { 'Désactivé dans le firmware' }) 'Activer le démarrage sécurisé dans l''UEFI.' 2
    try {
        $sh = New-Object -ComObject Shell.Application
        $bl = $sh.NameSpace(17).ParseName("$env:SystemDrive\").ExtendedProperty('System.Volume.BitLockerProtection')
        $state = if ($bl -in 1, 3, 5) { 'ok' } elseif ($bl -in 2, 4, 6) { 'warn' } else { 'na' }
        & $add 'bitlocker' 'Nomade' "Disque $env:SystemDrive chiffré (BitLocker)" $state $(switch ($state) { 'ok' { 'Chiffré' } 'warn' { 'Non chiffré : en cas de vol, les données sont lisibles' } default { 'État illisible ou chiffrement non disponible' } }) 'Activer BitLocker et ranger la clé de récupération hors du poste.' 2
    } catch { & $add 'bitlocker' 'Nomade' "Disque $env:SystemDrive chiffré (BitLocker)" 'na' $_.Exception.Message '' 2 }
    $lockPolicy = & $reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'InactivityTimeoutSecs'
    $ssSecure = & $reg 'HKCU:\Control Panel\Desktop' 'ScreenSaverIsSecure'
    $ssTimeout = & $reg 'HKCU:\Control Panel\Desktop' 'ScreenSaveTimeOut'
    $locks = ($lockPolicy -gt 0 -and $lockPolicy -le 900) -or ("$ssSecure" -eq '1' -and [int]"0$ssTimeout" -gt 0 -and [int]"0$ssTimeout" -le 900)
    & $add 'lock' 'Postes' 'Session verrouillée après 15 minutes d''inactivité' $(if ($locks) { 'ok' } else { 'warn' }) $(if ($locks) { 'Verrouillage automatique en place' } else { 'Aucun verrouillage automatique réglé' }) 'Régler le verrouillage automatique de la session (15 minutes au plus).' 3
    @($rows)
}

# Réponses aux questions : $Answers = table Id -> $true (oui) / $false (non) ; $null = questions non posées.
function ConvertTo-AuditQuestionRows($Answers) {
    foreach ($q in $AuditQuestions) {
        $state = if ($null -eq $Answers) { 'na' } elseif ($Answers[$q.Id]) { 'ok' } else { 'warn' }
        [pscustomobject]@{ Id = $q.Id; Section = $q.Section; Label = $q.Text; State = $state; Priority = $q.Priority; Advice = $q.Advice
                           Detail = switch ($state) { 'ok' { 'Oui, selon le client' } 'warn' { 'Non ou ne sait pas, selon le client' } default { 'Question non posée' } } }
    }
}

# Taux de conformité (points vérifiés seulement) et liste des corrections, par priorité.
function Measure-AuditScore($Rows) {
    $checked = @($Rows | Where-Object State -ne 'na')
    $ok = @($checked | Where-Object State -eq 'ok').Count
    [pscustomobject]@{
        Percent = if ($checked.Count) { [int][math]::Round(100 * $ok / $checked.Count) } else { 0 }
        Ok = $ok; Checked = $checked.Count; Unknown = @($Rows | Where-Object State -eq 'na').Count
        ToFix = @($checked | Where-Object State -ne 'ok' | Sort-Object Priority, @{ Expression = { if ($_.State -eq 'err') { 0 } else { 1 } } }, Label)
    }
}

function ConvertTo-SecurityAuditHtml($Rows, [string]$Client) {
    $h = { param($s) ConvertTo-HtmlText "$s" }
    $score = Measure-AuditScore $Rows
    $color = if ($score.Percent -ge 80) { '#2E9E46' } elseif ($score.Percent -ge 50) { '#C98A00' } else { '#D93025' }
    $chip = { param($st) switch ($st) { 'ok' { '<span class="c ok">Conforme</span>' } 'warn' { '<span class="c wa">À corriger</span>' } 'err' { '<span class="c er">Urgent</span>' } default { '<span class="c na">Non vérifié</span>' } } }
    $prio = @{ 1 = 'Priorité 1 · à corriger d''abord'; 2 = 'Priorité 2 · dans le mois'; 3 = 'Priorité 3 · à planifier' }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Audit de sécurité · $(& $h $env:COMPUTERNAME)</title><style>
body{font-family:Segoe UI,Arial,sans-serif;color:#1d1d22;margin:32px auto;max-width:980px;padding:0 20px;font-size:14px}
h1{font-size:26px;margin:4px 0} h2{font-size:15px;text-transform:uppercase;letter-spacing:.06em;color:#0067C0;margin:26px 0 8px;border-bottom:2px solid #0067C0;padding-bottom:4px}
h3{font-size:14px;margin:16px 0 4px} .brand{font-weight:700;font-size:13px;letter-spacing:.1em;color:#0067C0} .meta{color:#666;font-size:12px}
.score{display:flex;gap:24px;align-items:center;border:1px solid #ddd;border-radius:10px;padding:14px 20px;margin-top:16px} .score b{font-size:40px;color:$color}
table{border-collapse:collapse;width:100%;font-size:13px} td,th{border-bottom:1px solid #eee;padding:6px 8px;text-align:left;vertical-align:top} th{background:#f6f6f8}
.c{display:inline-block;border-radius:9px;padding:1px 8px;font-size:11px;font-weight:700;white-space:nowrap} .ok{background:#e3f4e7;color:#1f7a35} .wa{background:#fdf1d6;color:#8a5d00}
.er{background:#fbe1df;color:#b3261e} .na{background:#eee;color:#666} li{margin:4px 0} .note{margin-top:28px;color:#777;font-size:11px}
@media print{body{margin:0}}
</style></head><body><div class="brand">$(& $h $Brand.Name.ToUpper())</div><h1>Audit de sécurité informatique</h1>
<div class="meta">$(if ($Client) { "Client $(& $h $Client) · " })Poste $(& $h $env:COMPUTERNAME) · $('{0:dd/MM/yyyy}' -f (Get-Date)) · d'après le guide d'hygiène informatique de l'ANSSI et les exigences de la directive NIS2</div>
<div class="score"><b>$($score.Percent) %</b><div><div>Points conformes : $($score.Ok) sur $($score.Checked) vérifiés</div><div class="meta">$($score.ToFix.Count) point(s) à corriger$(if ($score.Unknown) { " · $($score.Unknown) non vérifiable(s) ou non posé(s)" })</div></div></div>
"@)
    if ($score.ToFix.Count) {
        [void]$sb.Append('<h2>Plan d''action</h2>')
        foreach ($p in 1, 2, 3) {
            $items = @($score.ToFix | Where-Object Priority -eq $p)
            if (-not $items.Count) { continue }
            [void]$sb.Append("<h3>$($prio[$p])</h3><ul>" + (($items | ForEach-Object { "<li><b>$(& $h $_.Label)</b> · $(& $h $_.Advice)</li>" }) -join '') + '</ul>')
        }
    }
    foreach ($k in $AuditSections.Keys) {
        $items = @($Rows | Where-Object Section -eq $k)
        if (-not $items.Count) { continue }
        [void]$sb.Append("<h2>$(& $h $AuditSections[$k])</h2><table><tr><th>Point</th><th>Constat</th><th style=`"width:110px`">État</th></tr>")
        foreach ($r in $items) { [void]$sb.Append("<tr><td>$(& $h $r.Label)</td><td>$(& $h $r.Detail)</td><td>$(& $chip $r.State)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<p class=`"note`">Contrôles techniques en lecture seule sur ce poste, complétés par les réponses du client. Ce document aide à prioriser les mesures ; il ne constitue ni une certification ni un audit de conformité NIS2 officiel. Réalisé avec XPhare $ToolVersion.</p></body></html>")
    ConvertTo-BrandHtml $sb.ToString()
}

function Export-SecurityAudit([switch]$NoQuestions) {
    if ($script:DiagBusy) { return }
    $answers = $null
    if (-not $NoQuestions) {
        $choices = @($AuditQuestions | ForEach-Object { @{ Key = $_.Id; Label = $_.Text; Detail = $AuditSections[$_.Section]; Checked = $false; Enabled = $true } })
        $answers = Show-ChoiceDialog 'Audit de sécurité · questions au client' 'Cocher ce qui est vrai chez le client. Non coché = non ou ne sait pas. Annuler : rapport sans ces questions.' @(@{ Header = 'Organisation'; Choices = $choices })
    }
    $script:DiagBusy = 'Audit'; $StatusText.Text = 'Audit de sécurité…'
    try { $checks = @(Invoke-InBackground -Functions 'Get-SecurityAuditChecks' -Variables @{ AuditUpdateMaxDays = $AuditUpdateMaxDays; AuditSignatureMaxDays = $AuditSignatureMaxDays } -Script { Get-SecurityAuditChecks }) }
    finally { $script:DiagBusy = $null; $StatusText.Text = '' }
    $rows = @($checks) + @(ConvertTo-AuditQuestionRows $answers)
    $file = Join-Path $LogDir ('Audit_Securite_{0}_{1:yyyyMMdd_HHmm}.html' -f $env:COMPUTERNAME, (Get-Date))
    try {
        [IO.File]::WriteAllText($file, (ConvertTo-SecurityAuditHtml $rows (Get-ClientName)), (New-Object Text.UTF8Encoding $true))
        $s = Measure-AuditScore $rows
        Write-Log "Audit de sécurité : $($s.Percent) % conforme ($($s.Ok)/$($s.Checked)), $($s.ToFix.Count) point(s) à corriger · $file"
        Add-JournalEntry ([pscustomobject]@{ Type = 'Diagnostic'; Name = 'Audit de sécurité (ANSSI / NIS2)' }) "$($s.Percent) % conforme, $($s.ToFix.Count) point(s) à corriger" $false
        $pdf = try { ConvertTo-PdfFile $file } catch { Write-Log "PDF de l'audit non créé : $($_.Exception.Message)" 'WARN'; $null }
        if (-not $script:TroubleQuiet -and -not $SelfTest) { Start-Process $(if ($pdf) { $pdf } else { $file }) }
        $file
    }
    catch { Write-Log "Audit de sécurité impossible : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Audit impossible (voir le journal)' 'err' }
}
#endregion
