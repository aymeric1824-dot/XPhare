#region Corrections en un clic : logiciels, services, pilotes (scripts lancés en administrateur)
# Corrections « avec cible » (NeedsArg) : la ligne du diagnostic donne la cible (FixArg : chemin d'un programme, nom
# d'exécutable, de service ou de logiciel) ; Invoke-DiagFix la place dans $FixArg au début du script.
# Codes de sortie particuliers (lus par Complete-DiagFixRun) : 10 = rien à faire, déjà en ordre (le point n'est pas noté
# réglé) ; 11 = service seulement désactivé, aucun logiciel désinstallé.
$FixNoChangeCode = 10
$FixServiceOnlyCode = 11
# Correction enchaînée avec d'autres dans un même script (corrections sûres, au prochain démarrage, à distance) : son
# « exit 10 / 11 » arrêterait tout le script ; il ne termine plus que cette correction-là (comptée faite).
function ConvertTo-InlineFix([string]$Admin) { "& {`r`n$($Admin -replace "(?m)\bexit\s+($FixNoChangeCode|$FixServiceOnlyCode)\b", 'return')`r`n}" }

# Renouveler l'adresse : seulement les cartes connectées en DHCP (pas les cartes en adresse fixe, virtuelles ou VPN,
# qui ne répondent jamais), 30 s au plus par carte.
$DnsRenewScript = @'
Clear-DnsClientCache
$cards = @(Get-NetIPInterface -AddressFamily IPv4 -Dhcp Enabled -ConnectionState Connected -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceAlias -notmatch '(?i)loopback|vethernet|virtualbox|vmware|npcap|\btap\b|wireguard|vpn' })
if (-not $cards.Count) { Write-Host 'Aucune carte connectée en DHCP : cache DNS vidé seulement' }
foreach ($c in $cards) {
    $p = Start-Process ipconfig.exe -ArgumentList "/renew `"$($c.InterfaceAlias)`"" -WindowStyle Hidden -PassThru; $null = $p.Handle
    if ($p.WaitForExit(30000)) { if ($p.ExitCode -eq 0) { Write-Host "$($c.InterfaceAlias) : adresse renouvelée" } else { Write-Host "$($c.InterfaceAlias) : renouvellement refusé (code $($p.ExitCode))" } }
    else { try { $p.Kill() } catch { }; Write-Host "$($c.InterfaceAlias) : pas de réponse du serveur DHCP (box) en 30 s" }
}
'@
$FirewallScript = @'
$off = @(Get-NetFirewallProfile | Where-Object { "$($_.Enabled)" -eq 'False' })
if (-not $off.Count) { Write-Host 'Pare-feu déjà actif sur tous les réseaux : rien à faire'; exit 10 }
Set-NetFirewallProfile -All -Enabled True
Write-Host "Pare-feu réactivé : $(($off | ForEach-Object Name) -join ', ')"
'@
$BluetoothStartScript = @'
$s = Get-Service bthserv -ErrorAction Stop
if ($s.Status -eq 'Running' -and $s.StartType -ne 'Disabled') { Write-Host 'Service Bluetooth déjà démarré : rien à faire'; exit 10 }
Set-Service bthserv -StartupType Manual; Start-Service bthserv
'@

# Logiciel installé correspondant à une cible : chemin (dossier d'installation, icône, dossiers du chemin), service
# (programme du service), processus en cours, sinon nom affiché. Défini dans le script administrateur lui-même.
$AppFinderScript = @'
function Find-XApp([string]$Target) {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $script:XAppAmbiguous = $false
    $apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and $_.UninstallString })
    $norm = { param($t) ("$t" -replace '[\s_\-\.]', '').ToLower() }
    # Nom affiché exact : ce logiciel, sans passer par le service ou le programme du même nom.
    if ($Target -notmatch '\\') { $exact = @($apps | Where-Object { $_.DisplayName -eq $Target }); if ($exact.Count) { return $exact[0] } }
    $root = '^[A-Za-z]:\\(Program Files( \(x86\))?|ProgramData|Users\\[^\\]+\\AppData\\(Local|Roaming)(\\Programs)?)\\?'
    $path = $Target
    if ($Target -notmatch '\\') {
        $svc = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $Target -or $_.DisplayName -eq $Target -or ($_.PathName -and $_.PathName.IndexOf("\$Target", [StringComparison]::OrdinalIgnoreCase) -ge 0) })
        $named = @($svc | Where-Object { $_.Name -eq $Target -or $_.DisplayName -eq $Target })
        if ($named.Count) { $svc = $named }
        # Plusieurs services lancent ce programme : un seul doit correspondre, sinon recherche par nom seul.
        if ($svc.Count -eq 1 -and $svc[0].PathName) { $path = $svc[0].PathName -replace '^"([^"]+)".*$', '$1' -replace '^(.+?\.exe).*$', '$1' }
        elseif ($Target -match '\.exe$') { $p = @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($Target)) -ErrorAction SilentlyContinue | Where-Object Path); if ($p.Count) { $path = $p[0].Path } }
        # Programme arrêté (plantage) : cherché dans les dossiers d'installation des logiciels (3 niveaux au plus) ; un
        # seul logiciel doit l'avoir (« Update.exe », « unins000.exe » en ont plusieurs : ambigu).
        if ($path -notmatch '\\' -and $Target -match '\.exe$') {
            $owners = @(foreach ($a in $apps) {
                $loc = "$($a.InstallLocation)".Trim('"').TrimEnd('\')
                if ($loc.Length -le 3 -or -not $(try { Test-Path -LiteralPath $loc } catch { $false })) { continue }
                $f = @(Get-ChildItem -LiteralPath $loc -Filter $Target -File -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1)
                if ($f.Count) { $a }
            })
            if ($owners.Count -eq 1) { return $owners[0] }
            if ($owners.Count -gt 1) { $script:XAppAmbiguous = $true; return $null }
        }
    }
    if ($path -match '\\') {
        # Composant de Windows : aucun logiciel à réparer ou désinstaller.
        if ($path -like "$env:windir\*") { return $null }
        $dir = Split-Path $path -Parent
        # Dossier d'installation qui contient le programme : 2 niveaux au moins, ou 1 seul niveau si aucun autre
        # logiciel n'y est installé (sinon c'est un simple dossier d'éditeur, partagé).
        $locs = @($apps | ForEach-Object { "$($_.InstallLocation)".Trim('"').TrimEnd('\') } | Where-Object { $_.Length -gt 3 })
        $hit = @($apps | Where-Object {
            $loc = "$($_.InstallLocation)".Trim('"').TrimEnd('\')
            $loc.Length -gt 3 -and "$dir\".StartsWith("$loc\", [StringComparison]::OrdinalIgnoreCase) -and ($loc -eq $dir -or @(($loc -replace $root, '') -split '\\' | Where-Object { $_ }).Count -ge 2 -or @($locs | Where-Object { "$_\" -like "$loc\*" }).Count -eq 1) } |
            Sort-Object { "$($_.InstallLocation)".Length } -Descending)
        if (-not $hit.Count) { $hit = @($apps | Where-Object { $_.DisplayIcon -and $_.DisplayIcon -notmatch 'Package Cache|Installer\\' -and $(try { Split-Path (($_.DisplayIcon.Trim('"') -replace ',-?\d+$', '').Trim('"')) -Parent } catch { '' }) -eq $dir }) }
        if ($hit.Count) { return $hit[0] }
        # Dossiers du chemin, du plus profond au plus proche : un seul logiciel doit correspondre. Le premier dossier
        # (éditeur ou produit) ne désigne un logiciel que si son nom est celui du dossier, à la version près
        # (« Foo » → « Foo 2.3 », mais « ASUS » ne désigne pas « ASUS System Control Interface »).
        $all = @(($dir -replace $root, '') -split '\\' | Where-Object { $_ })
        $generic = '^(\d[\d.]*|bin|dll|x64|x86|lib|app|apps|application|common|core|data|tools|client|resources|release|support|service|services|update|runtime|program|programs|plugins|modules)$'
        for ($k = $all.Count - 1; $k -ge 0; $k--) {
            $s = $all[$k]
            if ($s.Length -lt 4 -or $s -match $generic) { continue }
            $n = & $norm $s
            # @(if …) : sans lui, un seul résultat sort du « if » sans être une liste, et .Count n'existe plus.
            $h = @(if ($k -eq 0 -and $all.Count -gt 1) { $apps | Where-Object { (& $norm $_.DisplayName) -match ('^' + [regex]::Escape($n) + '[\dv]*$') } } else { $apps | Where-Object { (& $norm $_.DisplayName).Contains($n) } })
            if ($h.Count -eq 1) { return $h[0] }
            if ($h.Count -gt 1) { $script:XAppAmbiguous = $true; return $null }
        }
        return $null
    }
    # Nom seul : nom affiché exact, sinon un seul logiciel dont le nom le contient (pas le premier de plusieurs).
    $exact = @($apps | Where-Object { $_.DisplayName -eq $Target })
    if ($exact.Count) { return $exact[0] }
    $name = [IO.Path]::GetFileNameWithoutExtension($Target)
    $n = & $norm $(if ($name.Length -ge 4) { $name } else { $Target })
    $h = @($apps | Where-Object { (& $norm $_.DisplayName).Contains($n) })
    if ($h.Count -eq 1) { return $h[0] }
    if ($h.Count -gt 1) { $script:XAppAmbiguous = $true }
}
# Dossier déclaré par un produit Windows Installer encore installé (Installer\Folders) : le logiciel est là, même sans
# entrée « dossier d'installation » (cas de beaucoup de MSI).
function Test-XMsiFolder([string]$Dir) {
    $d = "$Dir".TrimEnd('\') + '\'
    $f = Get-Item -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Folders' -ErrorAction SilentlyContinue
    [bool]($f -and @($f.GetValueNames() | Where-Object { $_.Equals($d, [StringComparison]::OrdinalIgnoreCase) }).Count)
}
# Service correspondant à une cible (nom, nom affiché ou programme) : un seul, sinon $null (ambigu).
function Find-XService([string]$Target) {
    $s = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $Target -or $_.DisplayName -eq $Target -or ($_.PathName -and $Target -match '\\' -and $_.PathName.IndexOf($Target, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or ($_.PathName -and $Target -notmatch '\\' -and $_.PathName.IndexOf("\$Target", [StringComparison]::OrdinalIgnoreCase) -ge 0) })
    $exact = @($s | Where-Object { $_.Name -eq $Target -or $_.DisplayName -eq $Target })
    if ($exact.Count) { return $exact[0] }
    if ($s.Count -eq 1) { $s[0] }
}
function Get-XWinget {
    $w = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($w) { return $w.Source }
    @(Resolve-Path "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe\winget.exe" -ErrorAction SilentlyContinue | Sort-Object Path -Descending | ForEach-Object Path)[0]
}
'@

# Produit Windows Installer bloqué (son .msi gardé par Windows a disparu : ni réparation, ni désinstallation, ni mise à
# jour possible, erreurs 1612, 1714) : son inscription est retirée, comme le fait l'outil de dépannage de Microsoft. Une
# copie des clés (.reg) est gardée avant dans ProgramData\XPhare\Sauvegardes.
$MsiCleanScript = @'

function Get-XMsiPacked([string]$Guid) {
    $g = $Guid.Trim('{}') -split '-'
    $rev = { param($s) $c = $s.ToCharArray(); [array]::Reverse($c); -join $c }
    $swap = { param($s) -join @(for ($i = 0; $i -lt $s.Length; $i += 2) { $s[$i + 1]; $s[$i] }) }
    ((& $rev $g[0]) + (& $rev $g[1]) + (& $rev $g[2]) + (& $swap $g[3]) + (& $swap $g[4])).ToUpper()
}
# Le .msi gardé par Windows pour ce produit est-il toujours là ?
function Test-XMsiCache([string]$Guid) {
    $lp = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$(Get-XMsiPacked $Guid)\InstallProperties" -ErrorAction SilentlyContinue).LocalPackage
    [bool]($lp -and (Test-Path -LiteralPath $lp))
}
function Clear-XMsi([string]$Guid, [string]$Name) {
    if ($Guid -notmatch '^\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}$') { throw "Identifiant Windows Installer invalide : $Guid" }
    $p = Get-XMsiPacked $Guid
    $keys = @("HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$Guid", "HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$Guid",
              "HKLM\SOFTWARE\Classes\Installer\Products\$p", "HKLM\SOFTWARE\Classes\Installer\Features\$p", "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData\S-1-5-18\Products\$p") |
        Where-Object { Test-Path -LiteralPath "Registry::$_" }
    $save = Join-Path $env:ProgramData 'XPhare\Sauvegardes'
    New-Item -ItemType Directory -Path $save -Force | Out-Null
    $n = 0
    foreach ($k in $keys) {
        $n++
        & reg.exe export $k (Join-Path $save ('{0}_{1:yyyyMMdd_HHmmss}_{2}.reg' -f $p, (Get-Date), $n)) /y | Out-Null
        if ($LASTEXITCODE) { throw "Sauvegarde de $k impossible (reg.exe : code $LASTEXITCODE) : rien retiré" }
    }
    foreach ($k in $keys) { Remove-Item -LiteralPath "Registry::$k" -Recurse -Force -ErrorAction Stop }
    foreach ($u in 'HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UpgradeCodes') {
        foreach ($c in @(Get-ChildItem -LiteralPath $u -ErrorAction SilentlyContinue | Where-Object { $_.GetValueNames() -contains $p })) { Remove-ItemProperty -LiteralPath $c.PSPath -Name $p -ErrorAction Stop }
    }
    Write-Host "$Name : inscription bloquée retirée ($n clé(s), copie dans $save)"
}
'@

# Mettre à jour (winget) ou réparer (Windows Installer) le logiciel en cause ; service relancé ensuite.
$AppRepairScript = $AppFinderScript + @'

$app = Find-XApp $FixArg

# Logiciel inscrit par le compte seulement (HKCU) : entrée modifiable sans droits, sa commande n'est jamais lancée ici
# en administrateur ; Windows Installer (identifiant) et winget restent utilisables.
$userEntry = $app -and "$($app.PSPath)" -match 'HKEY_CURRENT_USER'
if (-not $app) {
    # Un service actif le lance encore : la désinstallation (étape suivante) l'arrêtera. Sinon rien à faire : logiciel
    # déjà désinstallé dont il ne reste que des fichiers (« déjà retiré » pour XPhare, la ligne disparaît).
    $svc = Find-XService $FixArg
    if ($svc -and $svc.StartMode -ne 'Disabled' -and $svc.PathName -notlike "*$env:windir\*") { throw "Aucun logiciel installé ne correspond à « $FixArg », mais le service $($svc.DisplayName) le lance encore : étape suivante proposée" }
    if ($script:XAppAmbiguous) { throw "Plusieurs logiciels installés peuvent correspondre à « $FixArg » : aucun choisi au hasard. Le réparer depuis Paramètres › Applications" }
    # Dossier encore déclaré par un produit Windows Installer : le logiciel est installé, mais pas reconnu.
    if ($FixArg -match '\\' -and (Test-XMsiFolder (Split-Path $FixArg -Parent))) { throw "« $FixArg » appartient à un produit Windows Installer encore installé, mais non identifié : le réparer depuis Paramètres › Applications" }
    throw "« $FixArg » introuvable (logiciel désinstallé : plus aucun programme de désinstallation, seuls des fichiers restent) : rien à réparer"
}
Write-Host "Logiciel : $($app.DisplayName) $($app.DisplayVersion)"
$done = $false
$wg = Get-XWinget
if ($wg) {
    Write-Host 'Recherche d''une mise à jour (winget)…'
    & $wg upgrade --name "$($app.DisplayName)" --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -eq 0) { $done = $true; Write-Host 'Mis à jour.' }
    # Déjà à jour (0x8A15002B, aucune mise à jour applicable) : réinstallation par-dessus, qui remet les fichiers abîmés.
    elseif ($LASTEXITCODE -eq -1978335189) {
        Write-Host 'Déjà à jour : réinstallation par-dessus (winget)…'
        & $wg install --name "$($app.DisplayName)" --exact --force --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -eq 0) { $done = $true; Write-Host 'Réinstallé.' }
    }
}
if (-not $done -and $app.WindowsInstaller -eq 1 -and $app.PSChildName -match '^\{[0-9A-Fa-f-]+\}$') {
    Write-Host 'Réparation par Windows Installer…'
    $p = Start-Process msiexec.exe "/fa $($app.PSChildName) /qn /norestart" -PassThru; $null = $p.Handle
    if (-not $p.WaitForExit(3600000)) { throw "Windows Installer n'a pas répondu après 1 h pour $($app.DisplayName) : redémarrer le poste puis relancer" }
    if ($p.ExitCode -in 0, 3010) { $done = $true; Write-Host 'Réparé.' } else { Write-Host "Windows Installer : code $($p.ExitCode)" }
}
# Réparation de l'éditeur (fenêtre affichée : le technicien choisit « Réparer »), au plus 20 min.
if (-not $done -and $userEntry -and $app.ModifyPath) { Write-Host 'Réparation de l''éditeur non lancée : logiciel du compte seulement (à réparer depuis Paramètres › Applications de ce compte)' }
elseif (-not $done -and $app.ModifyPath -and $app.ModifyPath -notmatch '(?i)msiexec') {
    Write-Host 'Réparation proposée par l''éditeur : choisir « Réparer » dans sa fenêtre…'
    $p = Start-Process cmd.exe "/d /c `"$($app.ModifyPath)`"" -PassThru; $null = $p.Handle
    if ($p.WaitForExit(1200000) -and $p.ExitCode -in 0, 3010) { $done = $true; Write-Host 'Réparé par l''outil de l''éditeur.' }
}
if (-not $done) { throw "Ni mise à jour ni réparation possible pour $($app.DisplayName) : le désinstaller (bouton proposé ensuite)" }
$svc = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $FixArg -or $_.DisplayName -eq $FixArg })
foreach ($s in $svc) { if ($s.StartMode -ne 'Disabled') { Start-Service -Name $s.Name -ErrorAction SilentlyContinue } }
'@

# Désinstaller le logiciel en cause : désinstallation silencieuse si elle existe, sinon celle de l'éditeur.
$AppUninstallScript = $AppFinderScript + $MsiCleanScript + @'

$app = Find-XApp $FixArg
$svc = Find-XService $FixArg
# Aucun logiciel, mais un service (hors Windows) le lance : service arrêté et désactivé, réversible. Code 11 : ce
# n'est pas une désinstallation (pas de suppression des fichiers restants, pas noté « désinstallé »).
if (-not $app -and $svc -and $svc.PathName -notlike "*$env:windir\*") {
    Write-Host "Aucun logiciel à désinstaller : service $($svc.DisplayName) arrêté et désactivé (réversible : Services › Type de démarrage)"
    Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue; Set-Service -Name $svc.Name -StartupType Disabled
    exit 11
}
if (-not $app -and $script:XAppAmbiguous) { throw "Plusieurs logiciels installés peuvent correspondre à « $FixArg » : aucun désinstallé au hasard. Choisir le bon dans Paramètres › Applications" }
if (-not $app) { throw "Aucun logiciel installé ne correspond à « $FixArg » (composant de Windows ou logiciel déjà retiré)" }
Write-Host "Désinstallation de $($app.DisplayName)…"
$userEntry = "$($app.PSPath)" -match 'HKEY_CURRENT_USER'
# Programmes du logiciel encore ouverts : fermés (sinon le désinstalleur échoue ou attend).
$loc = "$($app.InstallLocation)".Trim('"').TrimEnd('\')
# Jamais une racine, un dossier partagé (Common Files, Windows) ni un profil entier : d'autres logiciels y tournent.
if (-not $userEntry -and $loc.Length -gt 3 -and $loc -notmatch '^[A-Za-z]:\\(Program Files( \(x86\))?|ProgramData|Windows)?$' -and $loc -notmatch '(?i)\\(Common Files|Windows)(\\|$)|^[A-Za-z]:\\Users\\[^\\]+(\\AppData(\\(Local|Roaming|LocalLow)(\\Programs)?)?)?$') {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith("$loc\", [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
$code = $null
$guid = if ($app.WindowsInstaller -eq 1 -and $app.PSChildName -match '^\{[0-9A-Fa-f-]+\}$') { $app.PSChildName } elseif ("$($app.UninstallString)" -match '(?i)msiexec(\.exe)?"?\s.*?/[IX]\s*(\{[0-9A-F-]+\})') { $Matches[2] }
if ($guid) {
    $p = Start-Process msiexec.exe "/x $guid /qn /norestart" -PassThru; $null = $p.Handle
    if (-not $p.WaitForExit(3600000)) { throw "Windows Installer n'a pas répondu après 1 h pour $($app.DisplayName) : redémarrer le poste puis relancer" }
    $code = $p.ExitCode
}
else {
    $wg = Get-XWinget
    if ($wg) {
        & $wg uninstall --name "$($app.DisplayName)" --exact --silent --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -eq 0) { $code = 0; Write-Host 'Désinstallé par winget.' }
    }
    if ($null -eq $code -and $userEntry) { throw "$($app.DisplayName) est installé pour le compte seulement : sa désinstallation n'est pas lancée en administrateur (la faire depuis Paramètres › Applications de ce compte)" }
    if ($null -eq $code) {
        # Désinstalleur de l'éditeur : silencieux s'il le permet, sinon sa fenêtre est affichée (le technicien répond).
        $quiet = [bool]$app.QuietUninstallString
        $cmd = if ($quiet) { $app.QuietUninstallString } else { $app.UninstallString }
        if (-not $quiet) { Write-Host 'Fenêtre du désinstalleur ouverte : y répondre pour terminer' }
        $p = Start-Process cmd.exe "/d /c `"$cmd`"" -WindowStyle $(if ($quiet) { 'Hidden' } else { 'Normal' }) -PassThru; $null = $p.Handle
        if (-not $p.WaitForExit(1200000)) { & taskkill.exe /T /F /PID $p.Id | Out-Null; throw "Désinstalleur de $($app.DisplayName) sans réponse après 20 min : arrêté" }
        $code = $p.ExitCode
    }
}
# Windows Installer ne connaît plus ce produit (1605, 1614), ou n'a plus son .msi (1612, 1603) : il ne pourra jamais le
# désinstaller lui-même, son inscription est retirée.
if ($guid -and "$($app.PSPath)" -notmatch 'HKEY_CURRENT_USER' -and ($code -in 1605, 1614 -or ($code -in 1603, 1612 -and -not (Test-XMsiCache $guid)))) {
    Write-Host "Windows Installer ne peut plus désinstaller $($app.DisplayName) (code $code)"
    Clear-XMsi $guid $app.DisplayName
    $code = 0
}
if ($code -in 1605, 1614) { throw "Entrée orpheline : Windows Installer ne connaît plus $($app.DisplayName) (code $code), mais il reste listé. Le retirer avec l'outil Microsoft « Install and Uninstall troubleshooter »" }
if ($code -notin 0, 3010, 1641) {
    $why = switch ($code) {
        1612 { 'source d''installation introuvable : Windows Installer réclame le fichier .msi d''origine, supprimé de son cache. Retélécharger le même installateur et le lancer en « Réparer », puis désinstaller ; sinon retirer l''entrée avec l''outil Microsoft « Install and Uninstall troubleshooter »' }
        1603 { 'erreur fatale de l''installateur : fermer le logiciel, redémarrer puis relancer ; sinon le désinstaller avec l''outil de son éditeur' }
        1618 { 'une autre installation est en cours : attendre la fin (ou redémarrer) puis relancer' }
        1602 { 'désinstallation annulée (fenêtre fermée ou refusée)' }
        1 { 'son désinstalleur a renvoyé une erreur sans détail (souvent : logiciel encore ouvert, ou désinstalleur qui attend une réponse) : fermer le logiciel, ou le désinstaller depuis Paramètres › Applications pour voir son message' }
        default { 'erreur de son désinstalleur' }
    }
    throw "Désinstallation de $($app.DisplayName) : $why (code $code)"
}
# Vérifié : certains désinstalleurs rendent la main tout de suite (Riot, Squirrel) ; jusqu'à 3 min d'attente.
for ($i = 0; $i -lt 36; $i++) {
    $still = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -eq $app.PSChildName -and $_.DisplayName })
    if (-not $still.Count) { break }
    Start-Sleep -Seconds 5
}
if ($still.Count) { throw "Désinstalleur de $($app.DisplayName) lancé, mais le logiciel est toujours installé : terminer la désinstallation dans sa fenêtre (ou Paramètres › Applications), puis relancer" }
Write-Host 'Désinstallé.'
'@

# Service qui ne démarre pas : retrouvé par son nom ou son nom affiché, démarré, et vérifié.
$ServiceFindScript = @'
$s = @(@(Get-Service -Name $FixArg -ErrorAction SilentlyContinue) + @(Get-Service -DisplayName $FixArg -ErrorAction SilentlyContinue))[0]
if (-not $s) { throw "Service « $FixArg » introuvable (logiciel désinstallé ?)" }
'@
$ServiceRestartScript = $ServiceFindScript + @'
if ($s.StartType -eq 'Disabled') { Set-Service -Name $s.Name -StartupType Manual }
if ($s.Status -eq 'Running') { Restart-Service -Name $s.Name -Force } else { Start-Service -Name $s.Name }
Start-Sleep -Seconds 3
if ((Get-Service -Name $s.Name).Status -ne 'Running') { throw "Le service $($s.DisplayName) ne reste pas démarré" }
'@
# Service dont le programme n'existe plus (logiciel désinstallé incomplètement) : arrêté et désactivé.
$ServiceDisableScript = $ServiceFindScript + @'
Stop-Service -Name $s.Name -Force -ErrorAction SilentlyContinue
Set-Service -Name $s.Name -StartupType Disabled
'@
# Service lancé à la demande qui s'arrête seul faute de travail (« demande non prise en charge ») ou ancien service
# remplacé : démarrage manuel, Windows ou le logiciel le lancent quand il sert. Plus d'erreur à chaque démarrage.
$ServiceManualScript = $ServiceFindScript + @'
Set-Service -Name $s.Name -StartupType Manual
Write-Host "Service $($s.DisplayName) : démarrage manuel (réversible : Services › Type de démarrage)"
'@
# Service trop lent au démarrage de Windows : démarrage différé (il attend que Windows soit prêt).
$ServiceDelayedScript = $ServiceFindScript + @'
& sc.exe config $s.Name start= delayed-auto | Out-Null
# Refusé (code 87 : service d'un groupe de chargement, comme asComSvc) : écrit directement dans le registre ; si
# Windows ne le garde pas, démarrage manuel (lancé quand il sert, plus d'erreur au démarrage).
if ($LASTEXITCODE) {
    $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$($s.Name)"
    Set-ItemProperty -LiteralPath $key -Name Start -Value 2 -Type DWord
    Set-ItemProperty -LiteralPath $key -Name DelayedAutostart -Value 1 -Type DWord
    if ((Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).DelayedAutostart -ne 1) {
        Set-Service -Name $s.Name -StartupType Manual
        Write-Host "Démarrage différé refusé par Windows : service $($s.DisplayName) passé en démarrage manuel (réversible)"
    }
    else { Write-Host "Démarrage différé écrit dans le registre pour $($s.DisplayName)" }
}
Start-Service -Name $s.Name -ErrorAction SilentlyContinue
'@

# Pilotes (et micrologiciels) proposés par Windows Update : recherchés, téléchargés et installés.
$DriverUpdateScript = @'
Write-Host 'Recherche des pilotes sur Windows Update…'
$session = New-Object -ComObject Microsoft.Update.Session
$found = $session.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver' and IsHidden=0").Updates
if ($found.Count) {
    $coll = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in $found) { Write-Host " - $($u.Title)"; [void]$coll.Add($u) }
    $dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll; [void]$dl.Download()
    $inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll; $res = $inst.Install()
    if ($res.ResultCode -notin 2, 3) { throw "Installation des pilotes : code $($res.ResultCode)" }
    Write-Host "$($found.Count) pilote(s) installé(s)$(if ($res.RebootRequired) { ' : redémarrage nécessaire' })"
}
else { Write-Host 'Aucun pilote en attente sur Windows Update : rien à faire'; exit 10 }
'@

# Redistribuables Visual C++ (x64 et x86) : installés ou mis à jour par winget.
$VcRedistScript = $AppFinderScript + @'

$wg = Get-XWinget
if (-not $wg) { throw 'winget absent : installer « App Installer » depuis le Microsoft Store' }
foreach ($id in 'Microsoft.VCRedist.2015+.x64', 'Microsoft.VCRedist.2015+.x86') {
    Write-Host "Visual C++ : $id"
    & $wg install --id $id --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($LASTEXITCODE -ne 0) {
        & $wg upgrade --id $id --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
        # 0 : mis à jour ; 0x8A15002B : rien à mettre à jour ; 0x8A150061 : déjà installé ; 0x8A150109 : redémarrage requis.
        if ($LASTEXITCODE -notin 0, -1978335189, -1978335135, -1978334967) { throw ('Visual C++ {0} non installé (winget 0x{1:X8})' -f $id, $LASTEXITCODE) }
    }
}
'@
# Fichier hosts par défaut : nouveau contenu écrit à côté puis copié (plusieurs essais si un logiciel le verrouille) ;
# en cas d'échec, l'ancien est remis : le fichier ne reste jamais absent.
$HostsResetScript = @'
$h = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$bak = $h + '.xphare-' + (Get-Date -Format yyyyMMdd-HHmmss) + '.bak'
if (Test-Path -LiteralPath $h) { Copy-Item -LiteralPath $h $bak -Force }
$tmp = $h + '.xphare-nouveau'
Set-Content -LiteralPath $tmp -Value '# Fichier hosts remis par defaut par XPhare (ancien fichier : hosts.xphare-*.bak)' -Encoding ASCII
$ok = $false
for ($i = 0; $i -lt 10 -and -not $ok; $i++) { try { Copy-Item -LiteralPath $tmp $h -Force -ErrorAction Stop; $ok = $true } catch { Start-Sleep -Milliseconds 500 } }
Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
if (-not $ok) {
    if (-not (Test-Path -LiteralPath $h) -and (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $bak $h -Force -ErrorAction SilentlyContinue }
    throw 'Fichier hosts verrouillé par un autre logiciel (antivirus, bloqueur de publicité…) : le fermer puis relancer la correction'
}
& ipconfig.exe /flushdns | Out-Null
'@
#endregion
