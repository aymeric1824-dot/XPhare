#region Diagnostic
# Analyse ciblée d'un problème signalé par le client, par thème. Chaque ligne : Label, State (ok / warn / err),
# Detail, et Fix (clé de $DiagFixes) quand une correction en un clic existe. Lancées en arrière-plan.

# Événements récents d'un journal Windows. Un fournisseur à la fois : un nom absent du poste ferait échouer la requête entière.
# Événements du pilote disque (« \Device\HarddiskN\… ») des disques encore branchés seulement ; liste des disques
# inconnue (droits) : tout est gardé.
function Select-PresentDiskEvents($Events, [int[]]$Present) {
    if (-not $Present) { return @($Events) }
    @($Events | Where-Object { -not ("$($_.Message)" -match 'Harddisk(\d+)') -or $Present -contains [int]$Matches[1] })
}

function Get-DiagEvents([string]$Log, [string[]]$Provider, [int[]]$Id, [int]$Days = 30, [int[]]$Level) {
    $out = @()
    # Sans fournisseur : une seule requête (« '' », pas $null : une boucle sur $null ne s'exécute pas).
    foreach ($p in $(if ($Provider) { $Provider } else { @('') })) {
        $f = @{ LogName = $Log; StartTime = (Get-Date).AddDays(-$Days) }
        if ($p) { $f.ProviderName = $p }
        if ($Id) { $f.Id = $Id }
        if ($Level) { $f.Level = $Level }
        $out += @(Get-WinEvent -FilterHashtable $f -MaxEvents 500 -ErrorAction SilentlyContinue)
    }
    @($out | Sort-Object TimeCreated -Descending)
}

# Port TCP joignable dans le délai (nom ou adresse).
# Serveur joignable sur ce port. Le nom est cherché à part : sans DNS (box, NAS), Windows met 2 à 3 s à le trouver, et
# l'essai de connexion échouait alors que le serveur répondait (« lecteurs réseau injoignables » à tort).
function Test-TcpPort([string]$HostName, [int]$Port, [int]$TimeoutMs = 1500, [int]$NameTimeoutMs = 5000) {
    if (-not $HostName) { return $false }
    $ip = $null
    $list = if ([Net.IPAddress]::TryParse($HostName, [ref]$ip)) { @($ip) }
            else {
                try { $d = [Net.Dns]::GetHostAddressesAsync($HostName); if ($d.Wait($NameTimeoutMs)) { @($d.Result | Sort-Object { "$($_.AddressFamily)" -ne 'InterNetwork' } | Select-Object -First 1) } } catch { }
            }
    if (-not $list) { return $false }
    $c = New-Object Net.Sockets.TcpClient (@($list)[0].AddressFamily)
    try {
        $ar = $c.BeginConnect(@($list)[0], $Port, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $c.Connected) { $c.EndConnect($ar); $true } else { $false }
    }
    catch { $false }
    finally { $c.Close() }
}

# Texte de netsh, lu octet par octet : Windows 11 26H2 l'écrit en UTF-8 (espaces insécables avant les deux-points), les
# versions plus anciennes dans la page de codes de la console. Lu comme l'un ou l'autre, le signal et le canal étaient vides.
function Get-NetshLines([string]$Arguments) {
    $i = New-Object Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\netsh.exe'), $Arguments
    $i.UseShellExecute = $false; $i.RedirectStandardOutput = $true; $i.CreateNoWindow = $true
    $p = $null; $m = New-Object IO.MemoryStream
    try {
        $p = [Diagnostics.Process]::Start($i)
        $p.StandardOutput.BaseStream.CopyTo($m)
        [void]$p.WaitForExit(5000)
        $b = $m.ToArray()
        $t = try { (New-Object Text.UTF8Encoding $false, $true).GetString($b) }
             catch { [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage).GetString($b) }
        $t.Replace([string][char]0xA0, ' ') -split '\r?\n'
    }
    catch { }
    finally { $m.Dispose(); if ($p) { $p.Dispose() } }
}

# Adresse IPv4 en entier non signé, et réseau d'une adresse pour un préfixe (/24…).
function ConvertTo-IPv4Int([string]$Ip) { $b = [Net.IPAddress]::Parse($Ip).GetAddressBytes(); [Array]::Reverse($b); [uint64][BitConverter]::ToUInt32($b, 0) }
function Get-IPv4Network([string]$Ip, [int]$Prefix) {
    $mask = if ($Prefix -le 0) { [uint64]0 } else { ([uint64]4294967295 -shl (32 - $Prefix)) -band [uint64]4294967295 }
    (ConvertTo-IPv4Int $Ip) -band $mask
}
function ConvertFrom-IPv4Int([uint64]$N) { '{0}.{1}.{2}.{3}' -f (($N -shr 24) -band 255), (($N -shr 16) -band 255), (($N -shr 8) -band 255), ($N -band 255) }

# Ligne de diagnostic. Id : identifiant stable du point (apprentissage) ; libellé fixe par défaut, Id explicite quand
# le libellé contient un nom (imprimante, carte, compte) pour que l'expérience se retrouve d'un poste à l'autre.
function New-DiagRow($Label, $State, $Detail, $Fix, $Id) {
    [pscustomobject]@{ Id = $(if ($Id) { "$Id" } else { ConvertTo-DiagSlug $Label }); Label = $Label; State = $State; Detail = "$Detail"; Fix = $Fix }
}

# Codes d'erreur connus (sans 0x, en majuscules) : explication, correction de l'outil et thème à analyser.
# Utilisés par le thème Windows Update et par la recherche (« Décrire le problème »). Fonction, et non variable :
# copiée avec les analyses en arrière-plan et sur un autre poste.
function Get-KnownErrorCodes {
    @{
        '80070002' = @{ Text = 'fichiers de mise à jour manquants : réinitialiser Windows Update'; Fix = 'WuReset'; Theme = 'Updates' }
        '80070003' = @{ Text = 'fichiers de mise à jour manquants : réinitialiser Windows Update'; Fix = 'WuReset'; Theme = 'Updates' }
        '800F0922' = @{ Text = 'partition système pleine, VPN actif ou .NET : libérer de la place, couper le VPN'; Fix = 'DiskClean'; Theme = 'Updates' }
        '80070070' = @{ Text = 'pas assez de place sur le disque'; Fix = 'DiskClean'; Theme = 'Disk' }
        '80070643' = @{ Text = 'échec d''installation (souvent la partition de récupération trop petite, KB5034441) ou .NET'; Fix = 'WuReset'; Theme = 'Updates' }
        '8024402C' = @{ Text = 'serveurs de mise à jour injoignables : proxy ou pare-feu'; Fix = 'ProxySync'; Theme = 'Network' }
        '80072EE2' = @{ Text = 'délai dépassé : connexion lente ou filtrée'; Fix = 'DnsRenew'; Theme = 'Network' }
        '80072EFD' = @{ Text = 'connexion impossible aux serveurs Microsoft'; Fix = 'ProxySync'; Theme = 'Network' }
        '80072F8F' = @{ Text = 'erreur de certificat : heure du PC fausse ?'; Fix = 'TimeSync'; Theme = 'Network' }
        '800F081F' = @{ Text = 'fichiers système manquants : lancer la Réparation système'; Fix = 'SystemRepair'; Theme = 'Updates' }
        '800F0831' = @{ Text = 'fichiers système manquants : lancer la Réparation système'; Fix = 'SystemRepair'; Theme = 'Updates' }
        '80073712' = @{ Text = 'magasin de composants endommagé : lancer la Réparation système'; Fix = 'SystemRepair'; Theme = 'Updates' }
        '800F0988' = @{ Text = 'magasin de composants à nettoyer : lancer la Réparation système'; Fix = 'SystemRepair'; Theme = 'Updates' }
        '8007000D' = @{ Text = 'données de mise à jour corrompues : réinitialiser Windows Update'; Fix = 'WuReset'; Theme = 'Updates' }
        '80240034' = @{ Text = 'téléchargement échoué : réinitialiser Windows Update'; Fix = 'WuReset'; Theme = 'Updates' }
        '8024200D' = @{ Text = 'mise à jour incomplète : réinitialiser Windows Update'; Fix = 'WuReset'; Theme = 'Updates' }
        '80070005' = @{ Text = 'accès refusé : antivirus ou droits'; Theme = 'Security' }
        '80070020' = @{ Text = 'fichier utilisé par un autre programme (antivirus) : redémarrer et réessayer'; Fix = 'Reboot'; Theme = 'Updates' }
        'C1900101' = @{ Text = 'mise à niveau bloquée par un pilote : mettre à jour les pilotes, débrancher les périphériques'; Theme = 'Hardware' }
        'C1900208' = @{ Text = 'mise à niveau bloquée par un logiciel incompatible : le désinstaller ou le mettre à jour'; Theme = 'Updates' }
        '8007000E' = @{ Text = 'mémoire insuffisante : fermer les programmes, redémarrer'; Fix = 'Reboot'; Theme = 'Performance' }
        '80004005' = @{ Text = 'erreur non précisée : relancer après redémarrage, puis réinitialiser Windows Update si elle revient'; Fix = 'Reboot'; Theme = 'Updates' }
        # Windows Installer (codes de sortie des .msi, souvent cités en décimal).
        '00000643' = @{ Text = 'Windows Installer 1603 : erreur grave pendant l''installation (droits, antivirus, version déjà présente)'; Theme = 'Updates' }
        '00000652' = @{ Text = 'Windows Installer 1618 : une autre installation est déjà en cours : attendre ou redémarrer'; Fix = 'Reboot'; Theme = 'Updates' }
        '00000BC2' = @{ Text = 'Windows Installer 3010 : installé, redémarrage nécessaire'; Fix = 'Reboot'; Theme = 'Updates' }
        # Écrans bleus fréquents (codes d'arrêt).
        '0000007E' = @{ Text = 'écran bleu SYSTEM_THREAD_EXCEPTION_NOT_HANDLED : pilote en cause, mettre à jour pilotes et BIOS'; Theme = 'Stability' }
        '000000D1' = @{ Text = 'écran bleu DRIVER_IRQL_NOT_LESS_OR_EQUAL : pilote (souvent réseau ou Wi-Fi) à mettre à jour'; Theme = 'Stability' }
        '0000001A' = @{ Text = 'écran bleu MEMORY_MANAGEMENT : tester la mémoire (thème Stabilité)'; Theme = 'Stability' }
        '00000050' = @{ Text = 'écran bleu PAGE_FAULT_IN_NONPAGED_AREA : mémoire ou pilote, tester la mémoire'; Theme = 'Stability' }
        '00000116' = @{ Text = 'écran bleu VIDEO_TDR_FAILURE : pilote graphique à mettre à jour'; Theme = 'Stability' }
        '00000133' = @{ Text = 'écran bleu DPC_WATCHDOG_VIOLATION : pilote de stockage ou micrologiciel du SSD à mettre à jour'; Theme = 'Stability' }
        '00000124' = @{ Text = 'écran bleu WHEA_UNCORRECTABLE_ERROR : erreur matérielle (processeur, mémoire, surchauffe)'; Theme = 'Hardware' }
        '000000EF' = @{ Text = 'écran bleu CRITICAL_PROCESS_DIED : fichiers système, lancer la Réparation système'; Fix = 'SystemRepair'; Theme = 'Stability' }
        '0000009F' = @{ Text = 'écran bleu DRIVER_POWER_STATE_FAILURE : pilote qui gère mal la veille, mettre à jour pilotes et BIOS'; Theme = 'Hardware' }
        # Outlook et Microsoft 365.
        '800CCC0E' = @{ Text = 'Outlook ne joint pas le serveur de messagerie : paramètres du compte, antivirus ou pare-feu qui filtre'; Theme = 'Office' }
        '800CCC0F' = @{ Text = 'Outlook : connexion au serveur coupée en cours d''envoi ou de réception (réseau instable, antivirus)'; Theme = 'Network' }
        '8004010F' = @{ Text = 'Outlook : fichier de données inaccessible, profil à recréer (guide « Profil Outlook »)'; Theme = 'Office' }
        '80040115' = @{ Text = 'Outlook ne joint pas Exchange ou Microsoft 365 : connexion Internet, proxy, découverte automatique'; Theme = 'Office' }
        '80090016' = @{ Text = 'Microsoft 365 : jeu de clés introuvable (puce TPM ou dossier AAD abîmé), reconnecter le compte professionnel'; Theme = 'Office' }
        'CAA70004' = @{ Text = 'Teams ou Microsoft 365 : connexion impossible (proxy, TLS, heure du PC)'; Fix = 'TimeSync'; Theme = 'Office' }
        'CAA20003' = @{ Text = 'Teams ou Microsoft 365 : autorisation refusée, heure du PC décalée le plus souvent'; Fix = 'TimeSync'; Theme = 'Office' }
        'CAA82EE2' = @{ Text = 'Teams ou Microsoft 365 : délai dépassé, connexion lente ou filtrée'; Fix = 'DnsRenew'; Theme = 'Network' }
        # Activation de Windows.
        'C004F074' = @{ Text = 'activation : aucun serveur KMS joignable (hors du réseau de l''entreprise, DNS)'; Fix = 'ActivationTry'; Theme = 'Network' }
        'C004C003' = @{ Text = 'activation : clé de produit bloquée par Microsoft, en saisir une autre'; Theme = 'Security' }
        'C004F213' = @{ Text = 'activation : aucune clé trouvée pour ce matériel (carte mère changée ?), saisir la clé'; Fix = 'ActivationTry'; Theme = 'Security' }
        # Réseau, partages et session (codes système souvent affichés en décimal).
        '00000035' = @{ Text = 'chemin réseau introuvable (erreur 53) : nom du serveur, partage ou pare-feu'; Theme = 'Network' }
        '00000043' = @{ Text = 'nom de réseau introuvable (erreur 67) : partage inexistant ou serveur injoignable'; Theme = 'Network' }
        '000004C3' = @{ Text = 'plusieurs connexions au même serveur avec des comptes différents (erreur 1219) : déconnecter les lecteurs réseau'; Theme = 'Network' }
        '000006BA' = @{ Text = 'serveur RPC indisponible (erreur 1722) : poste ou serveur injoignable, pare-feu'; Theme = 'Network' }
        '0000052E' = @{ Text = 'identifiant ou mot de passe incorrect (erreur 1326) : identifiants enregistrés à revoir'; Theme = 'Logon' }
        '00000775' = @{ Text = 'compte verrouillé (erreur 1909) : trop de mauvais mots de passe, souvent un appareil avec l''ancien'; Theme = 'Logon' }
        '00000569' = @{ Text = 'type d''ouverture de session non accordé (erreur 1385) : droits de connexion du compte'; Theme = 'Logon' }
        # Impression.
        '0000011B' = @{ Text = 'impression partagée refusée (0x11B, protection RPC) : installer l''imprimante localement ou ajuster la stratégie'; Theme = 'Print' }
        '00000709' = @{ Text = 'imprimante par défaut impossible à régler (0x709) : droits sur le registre, laisser Windows gérer l''imprimante par défaut'; Theme = 'Print' }
        '00000BCB' = @{ Text = 'pilote d''imprimante introuvable (0xBCB) : installer le pilote du constructeur'; Theme = 'Print' }
    }
}

# Contrôle déclaratif du catalogue (ConvertFrom-CheckSpec) évalué sur ce poste : une ligne de diagnostic.
# Lectures seulement : registre, services, journaux, fichiers, logiciels installés, et un essai de connexion TCP.
function Invoke-CatalogCheck($Check) {
    $s = $Check.Spec; $ok = $true; $detail = ''
    try {
        switch ($s.Kind) {
            'Service' {
                $svc = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $s.Name -or $_.DisplayName -like $s.Name })
                if (-not $svc.Count) { $ok = $false; $detail = "Service « $($s.Name) » introuvable" }
                elseif (-not @($svc | Where-Object { "$($_.Status)" -eq 'Running' }).Count) { $ok = $false; $detail = "Service « $($svc[0].DisplayName) » arrêté" }
                else { $detail = "Service « $($svc[0].DisplayName) » démarré" }
            }
            'Registre' {
                $item = Get-ItemProperty -LiteralPath $s.Path -Name $s.Name -ErrorAction SilentlyContinue
                $has = $null -ne $item -and $item.PSObject.Properties[$s.Name]
                $v = if ($has) { $item.($s.Name) } else { $null }
                $shown = if ($has) { "« $v »" } else { 'absente' }
                $num = { param($x) $n = 0L; if ([long]::TryParse("$x", [ref]$n)) { $n } else { $null } }
                $ok = switch ($s.Op) {
                    'existe' { [bool]$has }
                    '!'      { -not $has }
                    '='      { $has -and "$v" -eq $s.Value }
                    '!='     { -not $has -or "$v" -ne $s.Value }
                    '<'      { $has -and $null -ne (& $num $v) -and (& $num $v) -lt [long]$s.Value }
                    '>'      { $has -and $null -ne (& $num $v) -and (& $num $v) -gt [long]$s.Value }
                }
                $expect = switch ($s.Op) { 'existe' { 'doit exister' } '!' { 'ne doit pas exister' } default { "attendu $($s.Op) $($s.Value)" } }
                $detail = "$($s.Path)\$($s.Name) : $shown ($expect)"
            }
            'Evenement' {
                $ev = @(Get-DiagEvents $s.Log $null $s.Ids $s.Days 1, 2, 3)   # niveaux 1-3 : critique, erreur, avertissement
                $ok = -not $ev.Count
                $detail = if ($ev.Count) { "$($ev.Count) événement(s) $($s.Ids -join ', ') en $($s.Days) jour(s), dernier le {0:dd/MM à HH:mm} : {1}" -f $ev[0].TimeCreated, ("$($ev[0].Message)" -split "`r?`n")[0] }
                          else { "Aucun événement $($s.Ids -join ', ') dans le journal $($s.Log) en $($s.Days) jour(s)" }
            }
            'Port' {
                $ok = Test-TcpPort $s.Host $s.Port 1500
                $detail = "$($s.Host):$($s.Port) $(if ($ok) { 'joignable' } else { 'injoignable : appareil éteint, nom ou adresse changés, pare-feu' })"
            }
            'Fichier' {
                $p = [Environment]::ExpandEnvironmentVariables($s.Path)
                $there = Test-Path -LiteralPath $p
                $ok = $there -ne $s.Absent
                $detail = "$p $(if ($there) { 'présent' } else { 'absent' })$(if (-not $ok) { $(if ($s.Absent) { ' (ne devrait pas exister)' } else { ' (attendu)' }) })"
            }
            'Logiciel' {
                $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
                $hit = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $s.Pattern } | ForEach-Object { "$($_.DisplayName) $($_.DisplayVersion)".Trim() } | Sort-Object -Unique)
                $ok = [bool]$hit.Count -ne $s.Absent
                $detail = if ($hit.Count) { "Installé : $(($hit | Select-Object -First 3) -join ', ')" } else { "Aucun logiciel « $($s.Pattern) » installé" }
            }
        }
    }
    catch { $ok = $false; $detail = "Contrôle impossible : $($_.Exception.Message)" }
    New-DiagRow $Check.Label $(if ($ok) { 'ok' } else { $Check.Level }) $detail $(if (-not $ok -and $Check.Fix) { $Check.Fix }) $Check.Id
}

# Contrôles du catalogue d'un thème ($CatalogChecks : copiés dans l'espace d'exécution de l'analyse).
function Get-DiagCatalog {
    $rows = New-Object System.Collections.ArrayList
    foreach ($c in @($CatalogChecks)) { [void]$rows.Add((Invoke-CatalogCheck $c)) }
    , $rows
}
$DiagHelpers = 'Get-DiagEvents', 'Test-TcpPort', 'Get-NetshLines', 'ConvertTo-IPv4Int', 'Get-IPv4Network', 'ConvertFrom-IPv4Int', 'Get-FolderSize', 'Get-DiskItems',
               'ConvertTo-DiagSlug', 'New-DiagRow', 'Get-KnownErrorCodes', 'Invoke-CatalogCheck', 'Get-DiagCatalog'

function Get-DiagStability {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }

    # Écran bleu : rapport écrit au redémarrage suivant, code d'arrêt dans le message.
    $bsod = @(Get-DiagEvents 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001)
    if ($bsod.Count) {
        $codes = @($bsod | ForEach-Object { if ($_.Message -match '0x[0-9A-Fa-f]{8}') { '0x' + $Matches[0].Substring(2).ToUpper() } })
        $byCode = ($codes | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name) × $($_.Count)" }) -join ', '
        $hint = if ($bsod.Count -gt 1 -and @($codes | Sort-Object -Unique).Count -eq 1) { ' · toujours le même code : pilote ou périphérique probable' }
                elseif ($bsod.Count -gt 1) { ' · codes variés : mémoire, disque ou alimentation à tester' }
        & $add 'Écrans bleus · 30 jours' 'err' ('{0} · dernier le {1:dd/MM à HH:mm} · {2}{3}' -f $bsod.Count, $bsod[0].TimeCreated, $byCode, $hint)
        # Codes d'arrêt expliqués : nom, cause la plus probable, piste. Le pilote exact se lit dans le fichier minidump
        # (WinDbg) : ces fichiers partent dans le rapport de dépannage.
        $bc = @{
            '0000000A' = 'IRQL_NOT_LESS_OR_EQUAL', 'un pilote accède à une mémoire interdite : pilote à mettre à jour (réseau, son, graphique)'
            '0000001A' = 'MEMORY_MANAGEMENT', 'mémoire défaillante ou mal reconnue : tester la mémoire'
            '0000001E' = 'KMODE_EXCEPTION_NOT_HANDLED', 'erreur d''un pilote : pilotes à mettre à jour'
            '00000019' = 'BAD_POOL_HEADER', 'pilote ou mémoire : pilotes à jour, puis test de la mémoire'
            '0000003B' = 'SYSTEM_SERVICE_EXCEPTION', 'pilote ou fichier système : pilotes à jour, puis réparation système'
            '00000050' = 'PAGE_FAULT_IN_NONPAGED_AREA', 'mémoire ou pilote (souvent antivirus) : tester la mémoire'
            '0000007A' = 'KERNEL_DATA_INPAGE_ERROR', 'lecture du disque impossible : disque ou câble à vérifier (thème Matériel)'
            '0000007E' = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'pilote défaillant : pilotes à mettre à jour'
            '0000007F' = 'UNEXPECTED_KERNEL_MODE_TRAP', 'matériel : mémoire, surchauffe ou processeur'
            '0000009F' = 'DRIVER_POWER_STATE_FAILURE', 'un pilote bloque la mise en veille ou la sortie de veille : pilotes, station d''accueil'
            '000000C2' = 'BAD_POOL_CALLER', 'pilote défaillant : pilotes à mettre à jour'
            '000000D1' = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL', 'pilote défaillant, souvent la carte réseau ou Wi-Fi : la mettre à jour'
            '000000EF' = 'CRITICAL_PROCESS_DIED', 'processus essentiel arrêté : disque ou fichiers système (réparation système)'
            '000000F4' = 'CRITICAL_OBJECT_TERMINATION', 'disque ou contrôleur de stockage : disque à vérifier'
            '00000116' = 'VIDEO_TDR_FAILURE', 'carte graphique qui ne répond plus : pilote graphique, surchauffe'
            '00000117' = 'VIDEO_TDR_TIMEOUT_DETECTED', 'carte graphique qui ne répond plus : pilote graphique'
            '00000119' = 'VIDEO_SCHEDULER_INTERNAL_ERROR', 'pilote graphique'
            '00000124' = 'WHEA_UNCORRECTABLE_ERROR', 'erreur matérielle : processeur, mémoire, surchauffe ou alimentation'
            '00000133' = 'DPC_WATCHDOG_VIOLATION', 'pilote trop lent, souvent le stockage : micrologiciel du SSD et pilotes à jour'
            '00000139' = 'KERNEL_SECURITY_CHECK_FAILURE', 'pilote incompatible ou mémoire : pilotes à jour, test de la mémoire'
            '00000154' = 'UNEXPECTED_STORE_EXCEPTION', 'disque ou SSD : état du disque et micrologiciel'
        }
        $known = @($codes | Sort-Object -Unique | ForEach-Object { $k = $_.Substring(2).PadLeft(8, '0'); if ($bc.ContainsKey($k)) { "$_ $($bc[$k][0]) : $($bc[$k][1])" } else { "$_ : code peu courant, à chercher avec WinDbg dans le minidump" } })
        $dumps = @(Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot 'Minidump') -Filter *.dmp -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        & $add 'Écrans bleus · explication' 'err' (($known -join ' · ') + $(if ($dumps.Count) { ' · {0} minidump(s), dernier le {1:dd/MM}, joints au rapport de dépannage (pilote exact : WinDbg)' -f $dumps.Count, $dumps[0].LastWriteTime } elseif (-not $IsAdmin) { ' · minidumps lisibles en administrateur' } else { ' · aucun minidump gardé (vidage mémoire désactivé ?)' }))
    }
    else { & $add 'Écrans bleus · 30 jours' 'ok' 'Aucun' }

    # Pilote graphique réinitialisé par Windows (écran noir quelques secondes) : 4101, et blocages graphiques signalés (LiveKernelEvent 141/117).
    $tdr = @(Get-DiagEvents 'System' 'Display' 4101)
    $live = @(Get-DiagEvents 'Application' 'Windows Error Reporting' 1001 | Where-Object { $_.Message -match 'LiveKernelEvent' -and $_.Message -match '\b(141|117|1a8)\b' })
    $gpu = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) (pilote $($_.DriverVersion))" })
    & $add 'Pilote graphique qui décroche · 30 jours' $(if ($tdr.Count + $live.Count -ge 3) { 'err' } elseif ($tdr.Count + $live.Count) { 'warn' } else { 'ok' }) $(
        if ($tdr.Count + $live.Count) { '{0} réinitialisation(s) du pilote graphique, {1} blocage(s) signalé(s), dernier le {2:dd/MM à HH:mm} · écran noir quelques secondes ou figé · {3} · pilote graphique à mettre à jour (outil du constructeur), surchauffe, câble ou station d''accueil' -f $tdr.Count, $live.Count, (@($tdr) + @($live) | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated, ($gpu -join ', ') } else { 'Aucune réinitialisation' })

    # Résultat du test de la mémoire de Windows (outil « Test de la mémoire au redémarrage »), relu au lancement suivant.
    $mt = @(Get-DiagEvents 'System' 'Microsoft-Windows-MemoryDiagnostics-Results' -Days 365 | Select-Object -First 1)
    if ($mt.Count) {
        $clean = $mt[0].Message -match 'aucune erreur|no errors|n''a détecté aucune|detected no'
        & $add 'Test de la mémoire' $(if ($clean) { 'ok' } else { 'err' }) $(if ($clean) { 'Dernier test le {0:dd/MM/yyyy} : aucune erreur' -f $mt[0].TimeCreated } else { 'Dernier test le {0:dd/MM/yyyy} : ERREURS détectées · barrette défaillante : la remplacer (tester les barrettes une par une)' -f $mt[0].TimeCreated })
        if (-not $clean) { $rows[$rows.Count - 1] | Add-Member NoteProperty Manual $true }
    }
    else {
        # Jamais lancé : utile seulement si le poste plante (écran bleu ou arrêt brutal) ; bouton sur la ligne.
        $unstable = $bsod.Count + @(Get-DiagEvents 'System' 'Microsoft-Windows-Kernel-Power' 41).Count
        if ($unstable) { & $add 'Test de la mémoire' 'warn' "Jamais lancé, alors que le PC a planté ou s'est arrêté brutalement $unstable fois en 30 jours : bouton « Planifier le test de la mémoire », puis redémarrer ; le résultat s'affiche ici au lancement suivant" 'MemTest' }
        else { & $add 'Test de la mémoire' 'ok' 'Jamais lancé · pas nécessaire : le PC n''a ni écran bleu ni arrêt brutal sur 30 jours' }
    }

    $kp = @(Get-DiagEvents 'System' 'Microsoft-Windows-Kernel-Power' 41)
    & $add 'Arrêts brutaux · 30 jours' $(if ($kp.Count -ge 3) { 'err' } elseif ($kp.Count) { 'warn' } else { 'ok' }) $(
        if ($kp.Count) { "{0} · dernier le {1:dd/MM à HH:mm} · coupure de courant, bouton marche maintenu ou PC qui s'éteint seul (surchauffe, alimentation)" -f $kp.Count, $kp[0].TimeCreated } else { 'Aucun' })

    # Redémarrages des 30 derniers jours et leur cause : demandés (1074 : par qui, quel programme) ou brutaux
    # (41 : écran bleu, bouton maintenu, coupure). Diagnostic : cause dominante, raison, solution.
    $boots = New-Object System.Collections.ArrayList
    foreach ($e in Get-DiagEvents 'System' 'User32' 1074) {
        $proc = "$($e.Properties[0].Value)" -replace '\s*\(.*\)$', ''
        $exe = Split-Path $proc -Leaf
        $user = "$($e.Properties[6].Value)"
        $kind = if ($exe -match '^(MoUsoCoreWorker|UsoClient|TrustedInstaller|wuauclt|MusNotification|SIHClient|TiWorker)\.exe$') { 'Windows Update' }
                elseif ($exe -match '^(RuntimeBroker|explorer|winlogon|shutdown|StartMenuExperienceHost|ShellExperienceHost)\.exe$' -and $user -notmatch 'Syst[eè]m|SYSTEM|AUTORIT') { 'Utilisateur' }
                else { 'Logiciel' }
        [void]$boots.Add([pscustomobject]@{ Time = $e.TimeCreated; Kind = $kind; Who = $(switch ($kind) { 'Windows Update' { 'Windows Update' } 'Utilisateur' { "utilisateur $user" } default { "$exe ($user)" } }); Reason = "$($e.Properties[2].Value)" })
    }
    foreach ($e in Get-DiagEvents 'System' 'Microsoft-Windows-Kernel-Power' 41) {
        $d = @{}; foreach ($x in ([xml]$e.ToXml()).Event.EventData.Data) { $d[$x.Name] = "$($x.'#text')" }
        $kind, $who = if ([int64]$d.BugcheckCode) { 'Écran bleu', ('écran bleu 0x{0:X8}' -f [int64]$d.BugcheckCode) }
                      elseif ([int64]$d.PowerButtonTimestamp) { 'Bouton', 'bouton marche maintenu' }
                      else { 'Coupure', 'arrêt brutal sans écran bleu (courant, alimentation, surchauffe)' }
        [void]$boots.Add([pscustomobject]@{ Time = $e.TimeCreated; Kind = $kind; Who = $who; Reason = '' })
    }
    $list = @($boots | Sort-Object Time -Descending)
    if (-not $list.Count) { & $add 'Redémarrages · 30 jours' 'ok' 'Aucun redémarrage demandé ni arrêt brutal enregistré' }
    else {
        $byKind = ($list | Group-Object Kind | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) × $($_.Name.ToLower())" }) -join ', '
        & $add 'Redémarrages · 30 jours' 'ok' ("$($list.Count) : $byKind · " + (($list | Select-Object -First 6 | ForEach-Object { '{0:dd/MM HH:mm} {1}' -f $_.Time, $_.Who }) -join ' · '))
        # Heures de travail : du lundi au vendredi, 8 h à 19 h.
        $work = { param($t) $t.DayOfWeek -notin 'Saturday', 'Sunday' -and $t.Hour -ge 8 -and $t.Hour -lt 19 }
        $wuDay = @($list | Where-Object { $_.Kind -eq 'Windows Update' -and (& $work $_.Time) })
        $ux = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction SilentlyContinue
        $hours = if ($null -ne $ux.ActiveHoursStart) { " · heures d'activité actuelles : $($ux.ActiveHoursStart) h – $($ux.ActiveHoursEnd) h" } else { '' }
        if ($wuDay.Count) {
            & $add 'Cause : Windows Update en journée' 'err' ("Raison : redémarrage automatique après installation des mises à jour, {0} fois pendant les heures de travail (dernière le {1:dd/MM à HH:mm}){2}. Solution : heures d'activité 7 h – 20 h et pas de redémarrage automatique tant qu'une session est ouverte" -f $wuDay.Count, $wuDay[0].Time, $hours) 'WuNoAutoReboot'
        }
        elseif (@($list | Where-Object Kind -eq 'Windows Update').Count) { & $add 'Windows Update' 'ok' "Redémarrages de mises à jour hors des heures de travail (la nuit, le week-end) : normal$hours" }
        $bsod = @($list | Where-Object Kind -eq 'Écran bleu')
        if ($bsod.Count) { & $add 'Cause : écrans bleus' 'err' ("Raison : Windows s'arrête sur une erreur grave ({0} fois, codes : {1}). Solution : mettre à jour pilotes et BIOS (tuile « Mises à jour du constructeur »), puis tester la mémoire (bouton ci-dessus) si le même code revient" -f $bsod.Count, (($bsod | ForEach-Object { $_.Who -replace '^écran bleu ', '' } | Sort-Object -Unique) -join ', ')) }
        $cut = @($list | Where-Object Kind -eq 'Coupure')
        if ($cut.Count) {
            $laptop = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
            & $add 'Cause : arrêts brutaux' 'err' ("Raison : le PC s'est éteint d'un coup sans écran bleu ni demande ({0} fois, dernier le {1:dd/MM à HH:mm}) : alimentation coupée ou surchauffe. Solution : {2} ; nettoyer les aérations et vérifier le ventilateur (thème Performance : bridage du processeur)" -f $cut.Count, $cut[0].Time, $(if ($laptop) { 'vérifier la batterie (thème Matériel) et le chargeur' } else { 'vérifier la prise, la multiprise ou l''onduleur, et le bloc d''alimentation du PC' })) }
        $btn = @($list | Where-Object Kind -eq 'Bouton')
        if ($btn.Count) { & $add 'Cause : bouton marche maintenu' 'warn' ("Raison : quelqu'un a forcé l'arrêt ({0} fois) : le PC ne répondait sans doute plus. Solution : chercher ce qui le figeait (écrans bleus, mémoire saturée, disque : thèmes Stabilité et Performance)" -f $btn.Count) }
        $soft = @($list | Where-Object Kind -eq 'Logiciel')
        if ($soft.Count) { & $add 'Cause : redémarré par un logiciel' 'warn' ("Raison : {0} a demandé le redémarrage ({1} fois, dernier le {2:dd/MM à HH:mm}). Solution : vérifier les réglages de ce logiciel (gestion de parc, antivirus, outil constructeur)" -f (($soft | ForEach-Object Who | Sort-Object -Unique) -join ', '), $soft.Count, $soft[0].Time) }
    }

    $whea = @(Get-DiagEvents 'System' 'Microsoft-Windows-WHEA-Logger' -Level 1, 2, 3)
    $fatal = @($whea | Where-Object { $_.Level -le 2 })
    & $add 'Erreurs matérielles (WHEA) · 30 jours' $(if ($fatal.Count) { 'err' } elseif ($whea.Count -ge 10) { 'warn' } else { 'ok' }) $(
        if ($whea.Count) { '{0} grave(s), {1} corrigée(s) par le matériel · processeur, mémoire ou bus PCIe' -f $fatal.Count, ($whea.Count - $fatal.Count) } else { 'Aucune' })

    # Disque : secteurs illisibles (7), délais ou nouvelles tentatives (51, 153), corruption NTFS (55).
    $present = @(Get-Disk -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.Number })
    $bad = @(Select-PresentDiskEvents @(Get-DiagEvents 'System' 'disk' 7) $present) + @(Get-DiagEvents 'System' 'Ntfs', 'Microsoft-Windows-Ntfs' 55)
    $slow = @(Select-PresentDiskEvents @(Get-DiagEvents 'System' 'disk' 51, 153) $present)
    & $add 'Erreurs disque dans les journaux · 30 jours' $(if ($bad.Count) { 'err' } elseif ($slow.Count) { 'warn' } else { 'ok' }) $(
        if ($bad.Count + $slow.Count) { "{0} secteur(s) illisible(s) ou corruption, {1} délai(s) d'accès" -f $bad.Count, $slow.Count } else { 'Aucune' }) $(if ($bad.Count + $slow.Count) { 'DiskScan' })
    if ($bad.Count + $slow.Count) { $rows[$rows.Count - 1] | Add-Member NoteProperty Solution 'vérifier le disque (bouton) : la réparation est programmée au redémarrage si des erreurs sont trouvées ; si les erreurs reviennent, sauvegarder les données et remplacer le disque (thème Matériel : état SMART). Une clé USB défectueuse peut aussi en produire : la débrancher' }

    # Applications qui plantent : une ligne par logiciel (3 plantages au moins), module fautif et correction en un clic
    # (réparer le logiciel en cause, ou le logiciel du module fautif, puis le désinstaller s'il plante encore).
    $crashEv = @(Get-DiagEvents 'Application' 'Application Error' 1000) + @(Get-DiagEvents 'Application' 'Application Hang' 1002)
    $crashRows = @(ConvertTo-CrashRows $crashEv 30)
    foreach ($r in $crashRows) { [void]$rows.Add($r) }
    if (-not $crashRows.Count) { & $add 'Applications qui plantent ou se figent · 30 jours' 'ok' $(if ($crashEv.Count) { "$($crashEv.Count) plantage(s) isolé(s), aucun logiciel 3 fois ou plus" } else { 'Aucune' }) }

    # Indice de fiabilité sur 30 jours : valeur par jour (la plus basse), et le jour de la plus forte chute.
    $relAll = @(Get-CimInstance Win32_ReliabilityStabilityMetrics -ErrorAction SilentlyContinue | Where-Object { $_.TimeGenerated -gt (Get-Date).AddDays(-30) })
    $rel = $relAll | Sort-Object TimeGenerated -Descending | Select-Object -First 1
    if ($rel) {
        $i = [math]::Round($rel.SystemStabilityIndex, 1)
        # Jours regroupés au format ISO : le nom d'un groupe de dates suit la langue de Windows, illisible par [datetime].
        $days = @($relAll | Group-Object { $_.TimeGenerated.ToString('yyyy-MM-dd') } | Sort-Object Name | ForEach-Object { [pscustomobject]@{ D = [datetime]::ParseExact($_.Name, 'yyyy-MM-dd', $null); V = ($_.Group | Measure-Object SystemStabilityIndex -Minimum).Minimum } })
        $drop = $null
        for ($k = 1; $k -lt $days.Count; $k++) { $d = $days[$k - 1].V - $days[$k].V; if ($d -gt 0.5 -and (-not $drop -or $d -gt $drop.Fall)) { $drop = [pscustomobject]@{ Day = $days[$k].D; From = $days[$k - 1].V; To = $days[$k].V; Fall = $d } } }
        $curve = ($days | Select-Object -Last 10 | ForEach-Object { '{0:dd/MM} {1:N1}' -f $_.D, $_.V }) -join ' · '
        & $add 'Indice de fiabilité Windows' $(if ($i -lt 5) { 'err' } elseif ($i -lt 8) { 'warn' } else { 'ok' }) (
            '{0} / 10 au {1:dd/MM}{2} · derniers jours : {3}' -f $i, $rel.TimeGenerated, $(if ($drop) { ' · plus forte chute le {0:dd/MM} ({1:N1} → {2:N1}) : voir ce jour-là dans la Chronologie' -f $drop.Day, $drop.From, $drop.To }), $curve)
    }
    else { & $add 'Indice de fiabilité Windows' 'warn' 'Indisponible : collecte désactivée ou poste trop récent' }
    , $rows
}

# Chronologie des 14 derniers jours : changements (logiciels, mises à jour, pilotes) et problèmes (écrans bleus, arrêts
# brutaux, plantages, pilote graphique, Wi-Fi, disque) jour par jour, pour répondre à « ça marchait avant ».
function Get-DiagTimeline {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $days = 14
    $ev = New-Object System.Collections.ArrayList
    $push = { param($t, [string]$Cat, [string]$Text) [void]$ev.Add([pscustomobject]@{ Day = $t.Date; Cat = $Cat; Text = $Text }) }
    $short = { param([string]$s, [int]$n = 60) $s = ($s -replace '\s+', ' ').Trim(); if ($s.Length -gt $n) { $s.Substring(0, $n - 1) + '…' } else { $s } }
    # Changements
    foreach ($e in Get-DiagEvents 'Application' 'MsiInstaller' 1033, 1034 -Days $days) {
        # 4e valeur : code de fin (0, ou 1641 / 3010 : réussi, redémarrage). Autre : rien n'a été installé ni retiré.
        $done = "$($e.Properties[3].Value)" -in '', '0', '1641', '3010'
        & $push $e.TimeCreated $(if (-not $done) { '?Installation en échec' } elseif ($e.Id -eq 1033) { 'Installé' } else { 'Désinstallé' }) (& $short "$($e.Properties[0].Value)")
    }
    foreach ($e in Get-DiagEvents 'System' 'Microsoft-Windows-WindowsUpdateClient' 19 -Days $days) {
        $t = "$($e.Properties[0].Value)"
        # Signatures de Defender (plusieurs fois par jour) : sans intérêt ici.
        if ($t -match 'Defender|Antivirus|Security Intelligence|Veille de sécurité|sélection disjointe|KB2267602|KB4052623') { continue }
        if ($t -match '^[0-9A-Z]{12}-(.+)$') { & $push $e.TimeCreated 'Application du Store' (@($Matches[1] -split '\.' | Where-Object { $_ -notmatch '^\d+$' })[-1]) }
        else { & $push $e.TimeCreated 'Mise à jour' $(if ($t -match 'KB\d+') { $Matches[0] } else { & $short $t 45 }) }
    }
    foreach ($e in Get-DiagEvents 'System' 'Microsoft-Windows-UserPnp' 20001 -Days $days) { & $push $e.TimeCreated 'Pilote' (& $short (($e.Message -split "`n")[0]) 70) }
    # Problèmes
    foreach ($e in Get-DiagEvents 'System' 'Microsoft-Windows-WER-SystemErrorReporting' 1001 -Days $days) { & $push $e.TimeCreated '!Écran bleu' $(if ($e.Message -match '0x[0-9A-Fa-f]{8}') { $Matches[0] } else { '' }) }
    foreach ($e in Get-DiagEvents 'System' 'Microsoft-Windows-Kernel-Power' 41 -Days $days) { & $push $e.TimeCreated '!Arrêt brutal' '' }
    foreach ($e in Get-DiagEvents 'System' 'Display' 4101 -Days $days) { & $push $e.TimeCreated '?Pilote graphique' '' }
    foreach ($e in Get-DiagEvents 'Application' 'Application Error' 1000 -Days $days) { & $push $e.TimeCreated '?Plantage' "$($e.Properties[0].Value)" }
    foreach ($e in @(Get-DiagEvents 'System' 'disk' 7, 51, 153 -Days $days) + @(Get-DiagEvents 'System' 'Ntfs', 'Microsoft-Windows-Ntfs' 55 -Days $days)) { & $push $e.TimeCreated '!Erreur disque' '' }
    foreach ($e in Get-DiagEvents 'Microsoft-Windows-WLAN-AutoConfig/Operational' -Id 8003 -Days $days) { & $push $e.TimeCreated '?Wi-Fi coupé' '' }

    if (-not $ev.Count) { & $add 'Chronologie · 14 jours' 'ok' 'Aucun changement ni problème enregistré (journaux vides ou lisibles en administrateur seulement)'; return , $rows }
    $summary = @{}
    # Regroupés par jour au format ISO (le nom d'un groupe de dates suit la langue de Windows, illisible par [datetime]).
    foreach ($g in $ev | Group-Object { $_.Day.ToString('yyyy-MM-dd') } | Sort-Object Name -Descending) {
        $day = [datetime]$g.Name
        $parts = @(); $state = 'ok'; $problems = 0
        foreach ($c in $g.Group | Group-Object Cat) {
            $name = $c.Name.TrimStart('!', '?')
            $texts = @($c.Group | ForEach-Object Text | Where-Object { $_ })
            # Premier caractère : « ! » grave, « ? » à surveiller (comparé tel quel : avec -like, « ? » serait un joker).
            if ($c.Name[0] -eq '!') { $state = 'err'; $problems++ } elseif ($c.Name[0] -eq '?') { $problems++; if ($state -eq 'ok' -and (($c.Count -ge 3 -and $name -ne 'Installation en échec') -or $name -eq 'Pilote graphique')) { $state = 'warn' } }
            $parts += if ($c.Name -match '^[!?]') {
                "$name × $($c.Count)$(if ($texts.Count) { ' (' + ((($texts | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { if ($_.Count -gt 1) { "$($_.Name) ×$($_.Count)" } else { $_.Name } })) -join ', ') + ')' })"
            } else { "$name : $((@($texts | Sort-Object -Unique) | Select-Object -First 4) -join ', ')$(if (@($texts | Sort-Object -Unique).Count -gt 4) { " (+$(@($texts | Sort-Object -Unique).Count - 4))" })" }
        }
        # Gravité du jour : écran bleu, arrêt brutal, erreur disque 5 ; pilote graphique 2 ; plantage 1 ; coupure Wi-Fi 0,2.
        $weight = 0; foreach ($x in $g.Group) { $weight += switch -Regex ($x.Cat) { '^!' { 5 } 'Pilote graphique' { 2 } 'Plantage' { 1 } 'Wi-Fi' { 0.2 } default { 0 } } }
        $summary[$day] = [pscustomobject]@{ Day = $day; State = $state; Problems = $problems; Weight = $weight; Changes = @($g.Group | Where-Object { $_.Cat -notmatch '^[!?]' }) }
        & $add ('{0:dddd dd/MM}' -f $day) $state ($parts -join ' · ') $null 'jour'
        # Jour passé : historique, rien à réparer ici ; chaque cause a sa ligne et son bouton dans son thème.
        if ($state -ne 'ok') { $rows[$rows.Count - 1] | Add-Member NoteProperty Manual $true; $rows[$rows.Count - 1] | Add-Member NoteProperty Solution 'historique de ce jour (il reste affiché 14 jours) : rien à réparer ici ; chaque cause a sa ligne et son bouton dans Stabilité, Journaux et fiabilité ou Espace disque' }
    }
    # Jour le plus touché (gravité, le plus récent à égalité) : changements de ce jour et des 2 jours d'avant, en tête.
    $first = @($summary.Values | Where-Object { $_.State -ne 'ok' } | Sort-Object Weight, Day -Descending | Select-Object -First 1)
    if ($first.Count) {
        $f = $first[0]
        $before = @($summary.Values | Where-Object { $_.Day -ge $f.Day.AddDays(-2) -and $_.Day -le $f.Day } | ForEach-Object { $_.Changes } | ForEach-Object { "$($_.Cat.ToLower()) $($_.Text)" } | Sort-Object -Unique)
        $text = if ($f.Day -le (Get-Date).Date.AddDays(-$days)) { "Jour le plus touché : {0:dd/MM}, au tout début de la période : la cause est sans doute plus ancienne" -f $f.Day }
                elseif ($before.Count) { "Jour le plus touché : {0:dd/MM} · changements juste avant (même jour et 2 jours avant) : {1} · suspect n° 1 : le désinstaller, revenir au pilote précédent ou désinstaller la mise à jour" -f $f.Day, (($before | Select-Object -First 8) -join ' · ') }
                else { "Jour le plus touché : {0:dd/MM}, sans changement enregistré juste avant : piste matérielle (disque, mémoire, surchauffe) ou réseau plutôt que logicielle" -f $f.Day }
        $rows.Insert(0, [pscustomobject]@{ Label = 'Ce qui a changé avant les problèmes'; State = 'warn'; Detail = $text; Fix = $null; Manual = $true
                                           Solution = 'piste à vérifier à la main : désinstaller le suspect (Paramètres › Applications) ou revenir au pilote précédent (Gestionnaire de périphériques), s''il est lié au problème du client' })
    }
    else { $rows.Insert(0, [pscustomobject]@{ Label = 'Ce qui a changé avant les problèmes'; State = 'ok'; Detail = 'Aucun problème net sur 14 jours : seulement des changements (ci-dessous)'; Fix = $null }) }
    , $rows
}

# Santé de la clé de l'outil (et des autres clés de l'outil branchées) : place, système de fichiers, lecture seule, état
# du disque, erreurs de lecture dans les journaux ; sans -Quick, test d'écriture et de relecture (16 Mo, contrôle
# d'intégrité) pour la vitesse. -Quick : au lancement, sans rien écrire.
function Get-DiagKey([switch]$Quick) {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $dirs = @(@(if (Test-ToolOnKey) { "$RootPath".TrimEnd('\') }) + @(Get-KeyToolDirs) | Select-Object -Unique)
    if (-not $dirs.Count) { & $add 'Clé de l''outil' 'ok' 'Aucune clé de l''outil branchée (outil lancé depuis le disque du poste)'; return , $rows }
    foreach ($d in $dirs) {
        if ($d -notmatch '^([A-Za-z]):') { continue }
        $letter = $Matches[1].ToUpper()
        $vol = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
        $part = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue
        $disk = if ($part) { Get-Disk -Number $part.DiskNumber -ErrorAction SilentlyContinue }
        $parts = @(); $state = 'ok'
        $name = "$(if ($vol.FileSystemLabel) { $vol.FileSystemLabel } else { 'clé' }) ($letter`:)$(if ($disk.FriendlyName) { " · $($disk.FriendlyName)" })"
        if ($vol) {
            $free = [double]$vol.SizeRemaining; $size = [double]$vol.Size
            $parts += '{0:N1} Go libres sur {1:N1} Go' -f ($free / 1GB), ($size / 1GB)
            if ($free -lt 1GB) { $state = 'err'; $parts += 'presque pleine : fiches, rapports et durées ne pourront plus être écrits (ménage : anciens installateurs, dossier Depannage)' }
            elseif ($size -and $free / $size -lt 0.05) { $state = 'warn'; $parts += 'moins de 5 % libres' }
            $parts += "système de fichiers $($vol.FileSystem)"
            if ("$($vol.FileSystem)" -eq 'FAT32') { if ($state -eq 'ok') { $state = 'warn' }; $parts += 'FAT32 : aucun fichier de plus de 4 Go (image ISO, gros installateur) ; exFAT ou NTFS conseillé (à reformater après sauvegarde)' }
            if ("$($vol.HealthStatus)" -and "$($vol.HealthStatus)" -ne 'Healthy') { $state = 'err'; $parts += "volume signalé $($vol.HealthStatus) par Windows : sauvegarder la clé et la remplacer" }
        }
        if ($disk) {
            if ($disk.IsReadOnly) { $state = 'err'; $parts += 'en lecture seule (verrou de la clé, ou clé en fin de vie qui se protège) : plus rien ne peut y être écrit' }
            if ("$($disk.HealthStatus)" -and "$($disk.HealthStatus)" -ne 'Healthy') { $state = 'err'; $parts += "disque signalé $($disk.HealthStatus) : la remplacer" }
            # Erreurs de lecture ou délais signalés pour ce disque (\Device\Harddisk<n>\…) sur 30 jours.
            $errs = @(Get-DiagEvents 'System' 'disk' 7, 51, 153 -Days 30 | Where-Object { $_.Message -match "Harddisk$($disk.Number)\\" })
            if ($errs.Count) { $state = 'err'; $parts += "$($errs.Count) erreur(s) de lecture ou délai(s) dans les journaux sur 30 jours (dernière le {0:dd/MM}) : clé fatiguée ou faux contact, en préparer une autre" -f $errs[0].TimeCreated }
        }
        if (-not $Quick) {
            # Écriture puis relecture de 16 Mo sans cache : vitesse réelle et contrôle d'intégrité (contenu relu = écrit).
            $f = Join-Path "$letter`:\" ('.xphare_test_{0}.tmp' -f [guid]::NewGuid().ToString('N'))
            $buf = New-Object byte[] (4MB); (New-Object Random).NextBytes($buf)
            $sha = [Security.Cryptography.SHA256]::Create()
            try {
                $sw = [Diagnostics.Stopwatch]::StartNew()
                $fs = [IO.FileStream]::new([string]$f, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, [int]4096, [IO.FileOptions]::WriteThrough)
                try { for ($i = 0; $i -lt 4; $i++) { $fs.Write($buf, 0, $buf.Length) }; $fs.Flush($true) } finally { $fs.Dispose() }
                $w = 16 / $sw.Elapsed.TotalSeconds
                # Relecture (peut venir du cache de Windows : sa vitesse n'est pas affichée) : contrôle que le fichier relu est identique.
                $back = [IO.File]::ReadAllBytes($f)
                # Empreinte attendue calculée bloc par bloc (le même bloc de 4 Mo écrit 4 fois).
                for ($i = 0; $i -lt 4; $i++) { [void]$sha.TransformBlock($buf, 0, $buf.Length, $null, 0) }
                [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
                $expect = [BitConverter]::ToString($sha.Hash)
                $sha = [Security.Cryptography.SHA256]::Create()
                $same = [BitConverter]::ToString($sha.ComputeHash($back)) -eq $expect
                $parts += 'écriture {0:N0} Mo/s' -f $w
                if (-not $same) { $state = 'err'; $parts += 'ERREUR D''INTÉGRITÉ : la clé ne relit pas ce qu''elle a écrit, fichiers corrompus possibles · la remplacer' }
                elseif ($w -lt 5) { if ($state -eq 'ok') { $state = 'warn' }; $parts += 'écriture lente : clé USB 2.0 ou fatiguée, les copies et installations depuis la clé seront longues' }
            }
            catch { if ($state -eq 'ok') { $state = 'warn' }; $parts += "test d'écriture impossible : $($_.Exception.Message)" }
            finally { try { [IO.File]::Delete($f) } catch { } }
        }
        & $add "Clé $name" $state ($parts -join ' · ') $null 'cle-outil'
    }
    , $rows
}

function Get-DiagPerformance {
    $rows = New-Object System.Collections.ArrayList
    $add = { param($Label, $State, $Detail, $Fix, $Id) [void]$rows.Add((New-DiagRow $Label $State $Detail $Fix $Id)) }
    $data = { param($e, [string[]]$Names) $d = ([xml]$e.ToXml()).Event.EventData.Data; foreach ($n in $Names) { $v = ($d | Where-Object Name -eq $n).'#text'; if ($v) { return $v } } }

    # Démarrage complet (pas les sorties de veille ni le démarrage rapide) : journal lisible en administrateur.
    $perfLog = 'Microsoft-Windows-Diagnostics-Performance/Operational'
    $boots = @(Get-DiagEvents $perfLog -Id 100 -Days 60 | Select-Object -First 5)
    if ($boots.Count) {
        $sec = @($boots | ForEach-Object { [double](& $data $_ 'BootTime') / 1000 })
        $avg = ($sec | Measure-Object -Average).Average
        # Coupables : temps perdu par chacun (DegradationTime, en ms), additionné sur les démarrages lents des 60 jours.
        $culprits = (@(Get-DiagEvents $perfLog -Id 101, 102, 103, 106, 109 -Days 60) | ForEach-Object {
                $n = & $data $_ 'FriendlyName', 'Name'; $ms = [double](& $data $_ 'DegradationTime', 'TotalTime')
                if ($n) { [pscustomobject]@{ N = $n; Ms = $ms } } } |
            Group-Object N | ForEach-Object { [pscustomobject]@{ N = $_.Name; C = $_.Count; Ms = ($_.Group | Measure-Object Ms -Sum).Sum } } |
            Sort-Object Ms -Descending | Select-Object -First 5 | ForEach-Object { if ($_.Ms -gt 0) { '{0} (+{1:N0} s sur {2} démarrage(s))' -f $_.N, ($_.Ms / 1000), $_.C } else { $_.N } }) -join ', '
        # Démarrage rapide : un « arrêt » n'est qu'une mise en veille prolongée, l'arrêt complet ne se mesure qu'au redémarrage.
        $fast = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled -eq 1
        & $add 'Durée du démarrage' $(if ($avg -gt 120) { 'err' } elseif ($avg -gt 60) { 'warn' } else { 'ok' }) (
            '{0:N0} s en moyenne sur {1} démarrage(s), dernier {2:N0} s{3}{4}' -f $avg, $sec.Count, $sec[0], $(if ($culprits) { " · temps perdu à cause de : $culprits · les désactiver au démarrage (bouton « Programmes au démarrage ») ou les mettre à jour" }), $(if ($fast) { ' · démarrage rapide actif : « Arrêter » ne vide pas la mémoire, préférer « Redémarrer » en cas de souci' }))
    }
    elseif (-not $IsAdmin) { & $add 'Durée du démarrage' 'warn' 'Journal de démarrage lisible en administrateur seulement' }
    else { & $add 'Durée du démarrage' 'ok' 'Aucun démarrage complet mesuré récemment (démarrage rapide actif ?)' }

    $startup = 0
    foreach ($r in @(@('HKCU:', 'Run', 'Run'), @('HKLM:', 'Run', 'Run'), @('HKLM:', 'WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Run32'))) {
        $key = if ($r[1] -eq 'Run') { "$($r[0])\Software\Microsoft\Windows\CurrentVersion\Run" } else { "$($r[0])\SOFTWARE\$($r[1])" }
        $approved = Get-ItemProperty "$($r[0])\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$($r[2])" -ErrorAction SilentlyContinue
        $vals = Get-ItemProperty $key -ErrorAction SilentlyContinue
        if (-not $vals) { continue }
        # StartupApproved : premier octet impair = désactivé dans le Gestionnaire des tâches.
        $startup += @($vals.PSObject.Properties | Where-Object { $_.Name -notin 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider' } | Where-Object { $a = $approved.($_.Name); -not ($a -is [byte[]] -and ($a[0] -band 1)) }).Count
    }
    foreach ($dir in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) { $startup += @(Get-ChildItem -LiteralPath $dir -File -Filter *.lnk -ErrorAction SilentlyContinue).Count }
    & $add 'Programmes au démarrage' $(if ($startup -gt 15) { 'warn' } else { 'ok' }) ("$startup lancé(s) à l'ouverture de session$(if ($startup -gt 15) { ' : en désactiver (bouton à droite, réversible)' })") 'StartupManage'

    # Processeur et mémoire maintenant : temps processeur de chaque processus mesuré deux fois à une seconde d'intervalle.
    # Pas les compteurs WMI (Win32_PerfFormattedData) : leur première lecture peut prendre plus d'une minute.
    $cpuCount = [Environment]::ProcessorCount
    $before = @{}
    foreach ($p in Get-Process) { $t = $p.TotalProcessorTime; if ($t) { $before[$p.Id] = $t.TotalMilliseconds } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds 1
    $after = @(Get-Process)
    $ms = $sw.Elapsed.TotalMilliseconds
    $procs = @($after | Where-Object { $_.Id -ne 0 } | Group-Object ProcessName | ForEach-Object {
        $used = 0
        foreach ($p in $_.Group) { $t = $p.TotalProcessorTime; if ($t -and $before.ContainsKey($p.Id)) { $used += $t.TotalMilliseconds - $before[$p.Id] } }
        [pscustomobject]@{ N = $_.Name; Cpu = 100 * $used / $ms / $cpuCount; Mem = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum }
    })
    $cpu = ($procs | Measure-Object Cpu -Sum).Sum
    $topCpu = ($procs | Sort-Object Cpu -Descending | Select-Object -First 4 | Where-Object { $_.Cpu -ge 1 } | ForEach-Object { '{0} {1:N0} %' -f $_.N, $_.Cpu }) -join ', '
    & $add 'Processeur, maintenant' $(if ($cpu -gt 85) { 'warn' } else { 'ok' }) ('{0:N0} % utilisé{1}' -f [math]::Min(100, $cpu), $(if ($topCpu) { " · $topCpu" }))

    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if ($os) {
        $used = 1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize
        # Services : regroupés par Windows dans des svchost, nommés ici par les services qu'ils hébergent.
        $svc = @{}
        foreach ($s in Get-CimInstance Win32_Service -Filter 'ProcessId > 0' -Property ProcessId, DisplayName -ErrorAction SilentlyContinue) { $svc[[int]$s.ProcessId] = @($svc[[int]$s.ProcessId]) + $s.DisplayName | Where-Object { $_ } }
        $memList = @($procs | Where-Object { $_.N -ne 'svchost' }) + @($after | Where-Object { $_.ProcessName -eq 'svchost' } | ForEach-Object {
            $names = @($svc[$_.Id])
            [pscustomobject]@{ N = $(if ($names.Count) { "service $($names[0])$(if ($names.Count -gt 1) { " (+$($names.Count - 1))" })" } else { 'svchost' }); Mem = $_.WorkingSet64 } })
        $topMem = ($memList | Sort-Object Mem -Descending | Select-Object -First 5 | ForEach-Object { '{0} {1:N1} Go' -f $_.N, ($_.Mem / 1GB) }) -join ', '
        & $add 'Mémoire, maintenant' $(if ($used -gt 0.9) { 'err' } elseif ($used -gt 0.8) { 'warn' } else { 'ok' }) (
            '{0:P0} utilisée sur {1:N0} Go · {2}{3}' -f $used, ($os.TotalVisibleMemorySize / 1MB), $topMem, $(if ($used -gt 0.8) { ' · mémoire saturée : le PC écrit sur le disque, d''où la lenteur' })) $(if ($used -gt 0.8) { 'MemFree' })
        if ($used -gt 0.8) {
            $rows[$rows.Count - 1] | Add-Member -NotePropertyName Solution -NotePropertyValue 'maintenant : « Libérer la mémoire » (logiciels à cocher) ; durable : « Programmes au démarrage » (couper les gourmands inutiles : utilitaires du constructeur, lanceurs de jeux, Teams personnel…) et « Réglages légers » ; si ça ne suffit pas, ajouter de la mémoire.' -Force
        }

        # Ce que le Gestionnaire des tâches ne montre pas : noyau et pilotes, mémoire compressée, réservée au matériel, autres sessions.
        if (-not ('XPharePerfInfo' -as [type])) {
            Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class XPharePerfInfo {
    [StructLayout(LayoutKind.Sequential)] public struct PI { public int cb; public UIntPtr CommitTotal, CommitLimit, CommitPeak, PhysicalTotal, PhysicalAvailable, SystemCache, KernelTotal, KernelPaged, KernelNonpaged, PageSize; public uint HandleCount, ProcessCount, ThreadCount; }
    [DllImport("psapi.dll", SetLastError = true)] static extern bool GetPerformanceInfo(out PI pi, int cb);
    public static PI Get() { PI pi; GetPerformanceInfo(out pi, Marshal.SizeOf(typeof(PI))); return pi; }
}
'@
        }
        $pi = [XPharePerfInfo]::Get()
        $page = [double]$pi.PageSize.ToUInt64()
        $gb = { param($pages) [double]$pages.ToUInt64() * $page / 1GB }
        $total = & $gb $pi.PhysicalTotal; $avail = & $gb $pi.PhysicalAvailable
        $paged = & $gb $pi.KernelPaged; $nonpaged = & $gb $pi.KernelNonpaged
        $compressed = (@($after | Where-Object ProcessName -eq 'Memory Compression') | Measure-Object WorkingSet64 -Sum).Sum / 1GB
        $installed = (@(Get-CimInstance Win32_PhysicalMemory -Property Capacity -ErrorAction SilentlyContinue) | Measure-Object Capacity -Sum).Sum / 1GB
        $reserved = if ($installed -gt $total) { $installed - $total } else { 0 }
        $commit = (& $gb $pi.CommitTotal) / [math]::Max(0.001, (& $gb $pi.CommitLimit))
        $sessions = @($after | Where-Object ProcessName -eq 'explorer' | ForEach-Object SessionId | Sort-Object -Unique).Count
        $apps = [math]::Max(0, $total - $avail - $nonpaged - $paged - $compressed)
        $notes = @()
        if ($nonpaged -gt 1) { $notes += 'mémoire non paginée du noyau anormalement haute : fuite d''un pilote probable (réseau, antivirus, VPN, impression), mettre les pilotes à jour' }
        if ($reserved -gt 1.5) { $notes += 'beaucoup de mémoire réservée au matériel : carte graphique intégrée (réglage du BIOS) ou barrette mal reconnue' }
        if ($commit -gt 0.9) { $notes += 'mémoire virtuelle presque pleine : fichier d''échange trop petit ou désactivé' }
        if ($sessions -gt 1) { $notes += "$sessions sessions ouvertes sur le poste : les programmes des autres comptes occupent aussi la mémoire (les fermer ou déconnecter)" }
        # 8 Go ou moins et mémoire demandée au-delà : conseil d'extension, avec ce qu'il faut acheter (emplacements, type, format).
        $demand = & $gb $pi.CommitTotal
        if ($installed -gt 0 -and $installed -le 8.5 -and ($used -gt 0.8 -or $demand -gt $installed * 0.95)) {
            $mods = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)
            $arr = @(Get-CimInstance Win32_PhysicalMemoryArray -ErrorAction SilentlyContinue | Where-Object { $_.Use -eq 3 -or -not $_.Use })
            $slots = ($arr | Measure-Object MemoryDevices -Sum).Sum
            $maxGb = ($arr | Measure-Object MaxCapacityEx -Sum).Sum / 1MB
            $type = switch (@($mods | ForEach-Object SMBIOSMemoryType)[0]) { 24 { 'DDR3' } 26 { 'DDR4' } 34 { 'DDR5' } 35 { 'LPDDR5' } 30 { 'LPDDR4' } default { 'même type que l''existante' } }
            $form = switch (@($mods | ForEach-Object FormFactor)[0]) { 12 { 'SO-DIMM (portable)' } 8 { 'DIMM (fixe)' } default { '' } }
            $speed = @($mods | ForEach-Object { if ($_.ConfiguredClockSpeed) { $_.ConfiguredClockSpeed } else { $_.Speed } } | Where-Object { $_ })[0]
            $free = if ($slots) { [math]::Max(0, $slots - $mods.Count) } else { $null }
            $soldered = $type -like 'LP*'
            $how = if ($soldered) { 'mémoire soudée (LPDDR) : pas d''extension possible, alléger le démarrage ou changer de PC' }
                   elseif ($free) { "ajouter une barrette : $free emplacement(s) libre(s) sur $slots · $type$(if ($speed) { " $speed MHz" })$(if ($form) { " $form" }) · 16 Go au total conseillés" }
                   elseif ($slots) { "emplacements pleins ($slots) : remplacer par des barrettes plus grandes · $type$(if ($speed) { " $speed MHz" })$(if ($form) { " $form" })$(if ($maxGb -ge 16) { " · jusqu'à $([int]$maxGb) Go" })" }
                   else { "ajouter de la mémoire · $type$(if ($speed) { " $speed MHz" })$(if ($form) { " $form" })" }
            & $add 'Mémoire installée insuffisante' 'warn' ('{0:N0} Go installés pour {1:N1} Go demandés par Windows et les logiciels · {2}' -f $installed, $demand, $how)
            $rows[$rows.Count - 1] | Add-Member -NotePropertyName Manual -NotePropertyValue $true -Force
            $rows[$rows.Count - 1] | Add-Member -NotePropertyName Solution -NotePropertyValue "proposer au client une extension de mémoire : $how. En attendant : « Programmes au démarrage » et « Réglages légers »." -Force
        }
        & $add 'Répartition de la mémoire' $(if ($nonpaged -gt 1.5 -or $commit -gt 0.95) { 'err' } elseif ($notes.Count) { 'warn' } else { 'ok' }) (
            ('≈ {0:N1} Go programmes et services · {1:N1} Go compressée · {2:N1} Go noyau et pilotes (dont {3:N2} Go non paginée) · {4:N1} Go libre ou en cache{5} · mémoire virtuelle {6:P0}' -f
                $apps, $compressed, ($paged + $nonpaged), $nonpaged, $avail, $(if ($reserved -gt 0.05) { ' · {0:N1} Go réservée au matériel' -f $reserved }), $commit) +
            $(if ($notes.Count) { ' · ' + ($notes -join ' · ') }))
    }

    # Écriture de 256 Mo sur C: sans cache Windows : repère un disque dur mécanique ou un SSD très dégradé.
    $free = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue).FreeSpace
    if ($free -gt 2GB) {
        $f = [IO.Path]::Combine([IO.Path]::GetTempPath(), "xphare_vitesse_$([guid]::NewGuid().ToString('N')).tmp")
        $buf = New-Object byte[] (4MB)
        (New-Object Random).NextBytes($buf)
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $fs = [IO.FileStream]::new([string]$f, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, [int]4096, [IO.FileOptions]::WriteThrough)
            try { for ($i = 0; $i -lt 64; $i++) { $fs.Write($buf, 0, $buf.Length) }; $fs.Flush($true) } finally { $fs.Dispose() }
            $mbs = 256 / $sw.Elapsed.TotalSeconds
            $kind = try { "$((Get-PhysicalDisk -ErrorAction Stop | Where-Object DeviceId -eq "$((Get-Partition -DriveLetter $env:SystemDrive[0] -ErrorAction Stop).DiskNumber)").MediaType)" } catch { '' }
            & $add 'Vitesse du disque C:' $(if ($mbs -lt 80) { 'err' } elseif ($mbs -lt 200) { 'warn' } else { 'ok' }) (
                '{0:N0} Mo/s en écriture{1}{2}' -f $mbs, $(if ($kind -and $kind -ne 'Unspecified') { " ($kind)" }), $(if ($mbs -lt 200) { ' · lent : disque dur mécanique ou SSD dégradé, un SSD change tout' }))
        }
        catch { & $add 'Vitesse du disque C:' 'warn' "Non mesurée : $($_.Exception.Message)" }
        finally { try { [IO.File]::Delete($f) } catch { } }
    }
    else { & $add 'Vitesse du disque C:' 'warn' 'Non mesurée : moins de 2 Go libres sur C:' }

    # Fréquence permise maintenant (limite imposée par la température ou l'alimentation) et mode d'alimentation.
    try {
        if (-not ('XPhareCpuPower' -as [type])) {
            Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class XPhareCpuPower {
    [StructLayout(LayoutKind.Sequential)] public struct PPI { public uint Number, MaxMhz, CurrentMhz, MhzLimit, MaxIdleState, CurrentIdleState; }
    [DllImport("powrprof.dll")] static extern uint CallNtPowerInformation(int level, IntPtr inBuf, uint inLen, [Out] PPI[] outBuf, uint outLen);
    public static PPI[] Get() { int n = Environment.ProcessorCount; PPI[] a = new PPI[n]; CallNtPowerInformation(11, IntPtr.Zero, 0, a, (uint)(n * Marshal.SizeOf(typeof(PPI)))); return a; }
}
'@
        }
        $ppi = @([XPhareCpuPower]::Get() | Where-Object { $_.MaxMhz -gt 0 })
        if ($ppi.Count) {
            $max = ($ppi | Measure-Object MaxMhz -Maximum).Maximum; $lim = ($ppi | Measure-Object MhzLimit -Minimum).Minimum
            $ratio = [double]$lim / [double]$max
            $ac = (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1)
            $onBattery = $ac -and $ac.BatteryStatus -eq 1
            $plan = "$((& powercfg.exe /getactivescheme 2>$null) -join ' ')" -replace '^.*\(([^)]+)\).*$', '$1'
            & $add 'Fréquence permise du processeur' $(if ($ratio -lt 0.6 -and -not $onBattery) { 'warn' } else { 'ok' }) (
                '{0:P0} de la fréquence maximale ({1:N0} sur {2:N0} MHz) · {3} · mode d''alimentation « {4} »{5}' -f $ratio, $lim, $max, $(if ($onBattery) { 'sur batterie' } else { 'sur secteur' }), $plan,
                $(if ($ratio -lt 0.6 -and -not $onBattery) { ' · processeur bridé alors que le PC est branché : surchauffe (aérations, ventilateur), chargeur trop faible ou mode « économie d''énergie »' } elseif ($ratio -lt 0.6) { ' · normal sur batterie en mode économie' }))
        }
    }
    catch { }

    $thr = @(Get-DiagEvents 'System' 'Microsoft-Windows-Kernel-Processor-Power' 37 -Days 7)
    & $add 'Bridage du processeur · 7 jours' $(if ($thr.Count -ge 5) { 'warn' } else { 'ok' }) $(
        if ($thr.Count) { "{0} bridage(s) signalé(s) par le microprogramme · surchauffe (ventilation, poussière, pâte thermique), chargeur trop faible ou mode économie d'énergie" -f $thr.Count } else { 'Aucun bridage signalé' })
    , $rows
}

