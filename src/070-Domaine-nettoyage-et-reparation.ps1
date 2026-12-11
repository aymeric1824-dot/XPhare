#region Domaine, nettoyage et réparation
function Invoke-Rename([string]$Name) {
    $code = Invoke-Elevated "Rename-Computer -NewName $(ConvertTo-PsLiteral $Name) -Force"
    if ($code -ne 0) { throw "Échec du renommage (code $code)" }
    "PC renommé en $Name (redémarrage requis)"
}

# Compte local membre du seul groupe Utilisateurs (S-1-5-32-545).
function New-ClientAccount($Prep) {
    $name = $Prep.Name
    $full = if ($Prep.FullName) { $Prep.FullName } else { $name }
    # Options choisies dans le formulaire (« doit changer » exclut « ne peut pas changer » et « n'expire jamais »).
    $opts = @()
    if ($Prep.Description) { $opts += "-Description $(ConvertTo-PsLiteral $Prep.Description)" }
    if (-not $Prep.MustChange -and $Prep.NeverExpires) { $opts += '-PasswordNeverExpires' }
    if (-not $Prep.MustChange -and $Prep.CannotChange) { $opts += '-UserMayNotChangePassword' }
    if ($Prep.Disabled) { $opts += '-Disabled' }
    $body = @"
`$n = $(ConvertTo-PsLiteral $name)
if (Get-LocalUser -Name `$n -ErrorAction SilentlyContinue) { throw "Le compte `$n existe déjà" }
New-LocalUser -Name `$n -Password `$p -FullName $(ConvertTo-PsLiteral $full) $($opts -join ' ') -ErrorAction Stop | Out-Null
$(if ($Prep.MustChange) { "& net.exe user `$n /logonpasswordchg:yes | Out-Null; if (`$LASTEXITCODE) { throw ""Compte `$n créé, mais changement de mot de passe non imposé (net user, code `$LASTEXITCODE)"" }" })
# Groupe par son SID (nom traduit selon la langue) ; ADSI plutôt que Get-LocalGroupMember, qui échoue sur un membre orphelin.
# Membres comparés par SID : leur chemin WinNT contient le groupe de travail ou le domaine (WinNT://GROUPE/PC/compte).
`$g = [ADSI]("WinNT://`$env:COMPUTERNAME/" + (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545').Translate([Security.Principal.NTAccount]).Value.Split('\')[1] + ',group')
`$sid = (Get-LocalUser -Name `$n).SID.Value
`$isIn = { @(`$g.Invoke('Members') | ForEach-Object { try { (New-Object Security.Principal.SecurityIdentifier ([byte[]]`$_.GetType().InvokeMember('objectSid', 'GetProperty', `$null, `$_, `$null)), 0).Value } catch { } }) -contains `$sid }
if (-not (& `$isIn)) { `$g.Add("WinNT://`$sid") }
if (-not (& `$isIn)) { throw "Compte `$n créé mais pas ajouté au groupe Utilisateurs" }
"@
    if ($Prep.Credential) {
        $p = $Prep.Credential.Password
        try { & ([scriptblock]::Create($body)) } catch { throw "Échec de la création du compte $name : $($_.Exception.Message)" }
    }
    else {
        Write-Log "  Saisir le mot de passe du compte $name dans la fenêtre qui s'ouvre."
        $code = Invoke-Elevated @"
Write-Host ('Compte client ' + $(ConvertTo-PsLiteral $name)) -ForegroundColor Red; Write-Host ''
`$plain = { param(`$s) [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR(`$s)) }
for (`$i = 0; `$i -lt 3; `$i++) {
    `$p = Read-Host 'Mot de passe' -AsSecureString
    `$p2 = Read-Host 'Confirmer   ' -AsSecureString
    if (`$p.Length -and (& `$plain `$p) -ceq (& `$plain `$p2)) { break }
    Write-Host 'Vide ou différent : recommencer.' -ForegroundColor Yellow; `$p = `$null
}
if (-not `$p) { exit 2 }
$body
"@ -Visible
        if ($code -eq 2) { throw "Compte $name non créé : mot de passe non saisi" }
        if ($code -ne 0) { throw "Échec de la création du compte $name$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
    }
    $notes = @('utilisateur standard')
    if ($Prep.MustChange) { $notes += 'mot de passe à changer à la première connexion' }
    else {
        if ($Prep.CannotChange) { $notes += 'mot de passe non modifiable' }
        if ($Prep.NeverExpires) { $notes += "mot de passe sans expiration" }
    }
    if ($Prep.Disabled) { $notes += 'compte désactivé' }
    "Compte client $name ($full) créé ($($notes -join ', '))"
}

# Renommage demandé dans le même panier : fait par la jonction elle-même (Add-Computer -NewName),
# un renommage en attente de redémarrage pouvant faire échouer la jonction.
function Join-PosteDomain($Prep) {
    $dom = $Prep.Domain
    $newName = $script:Prepared['Rename']
    # Nom inchangé (prérempli et gardé tel quel) : -NewName identique est refusé par Add-Computer.
    if ($newName -and $newName -eq $env:COMPUTERNAME) { $newName = $null }
    if ($Prep.Credential) {
        $params = @{ DomainName = $dom; Credential = $Prep.Credential; Force = $true; ErrorAction = 'Stop' }
        if ($newName) { $params.NewName = $newName }
        Write-Log "  Jonction au domaine $dom…"
        try { Add-Computer @params; $ok = $true } catch { $ok = $false; $why = $_.Exception.Message }
    }
    else {
        $rename = if ($newName) { " -NewName $(ConvertTo-PsLiteral $newName)" } else { '' }
        Write-Log "  Saisir le compte autorisé dans la fenêtre qui s'ouvre."
        $code = Invoke-Elevated @"
Write-Host $(ConvertTo-PsLiteral "XPhare · Jonction au domaine $dom") -ForegroundColor Red
`$c = Get-Credential -Message $(ConvertTo-PsLiteral "Compte autorisé à joindre le domaine $dom (ex. $dom\administrateur)")
if (-not `$c) { exit 2 }
Add-Computer -DomainName $(ConvertTo-PsLiteral $dom) -Credential `$c$rename -Force
"@ -Visible
        if ($code -eq 2) { $ok = $false; $why = 'aucun compte saisi' } else { $ok = $code -eq 0; $why = $script:ElevatedError }
    }
    if ($ok) {
        if ($newName) { return "Joint au domaine $dom et renommé en $newName (redémarrage requis)" }
        return "Joint au domaine $dom (redémarrage requis)"
    }
    # Échec : le renommage prévu est quand même fait, seul.
    if ($newName) {
        try { Write-Log "  $(Invoke-Rename $newName)" } catch { Write-Log "  Renommage en $newName également en échec." 'ERROR' }
    }
    throw "Échec de la jonction au domaine $dom : $(if ($why) { $why } else { 'cause inconnue' })"
}

# Désinstallation pour tous les comptes et retrait du modèle des futurs comptes.
function Remove-BloatApps($Prep) {
    $selected = @($Prep.Selected)
    if (-not $selected.Count) { return 'Aucune application à désinstaller' }
    $result = Get-ResultFile 'Applications'
    $list = ($selected | ForEach-Object { ConvertTo-PsLiteral $_.Key }) -join ','
    $code = Invoke-Elevated @"
`$ErrorActionPreference = 'Continue'
`$out = foreach (`$p in @($list)) {
    `$ok = `$true
    foreach (`$pkg in @(Get-AppxPackage -AllUsers -Name `$p)) {
        try { Remove-AppxPackage -Package `$pkg.PackageFullName -AllUsers -ErrorAction Stop }
        catch { try { Remove-AppxPackage -Package `$pkg.PackageFullName -ErrorAction Stop } catch { `$ok = `$false; "KO `$(`$pkg.Name) : `$(`$_.Exception.Message.Split([char]10)[0])" } }
    }
    Get-AppxProvisionedPackage -Online | Where-Object DisplayName -like `$p | ForEach-Object { try { Remove-AppxProvisionedPackage -Online -PackageName `$_.PackageName -AllUsers -ErrorAction Stop | Out-Null } catch { } }
    if (`$ok) { "OK `$p" }
}
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value `$out -Encoding UTF8
"@
    $lines = @(Read-ResultFile $result)
    if ($code -ne 0 -and -not $lines.Count) { throw "Échec de la désinstallation (code $code)" }
    foreach ($l in $lines | Where-Object { $_ -like 'KO *' }) { Write-Log "  $($l.Substring(3))" 'WARN' }
    $ko = @($lines | Where-Object { $_ -like 'KO *' }).Count
    $okLabels = @($selected | Where-Object { $lines -contains "OK $($_.Key)" } | ForEach-Object Label)
    if ($ko -and -not $okLabels.Count) { throw "$ko application(s) non désinstallée(s) : voir le journal" }
    $msg = "Désinstallé : $($okLabels -join ', ')"
    if ($ko) { $msg += " · $ko échec(s), voir le journal" }
    $msg
}

# DISM répare l'image Windows (Windows Update comme source), puis SFC répare les fichiers système.
# Durée limitée : DISM peut rester bloqué des heures (redémarrage en attente), ce qui figerait tout le panier.
$RepairMaxMinutes = 60
function Repair-System {
    $result = Get-ResultFile 'Reparation'
    # Date du lancement : une autre correction ne la relance pas d'elle-même pendant 24 h (Get-SystemRepairTry).
    if (-not $SelfTest) { try { [IO.File]::WriteAllText((Join-Path $LogDir 'XPhare_Reparation_systeme.txt'), (Get-Date).ToString('s')) } catch { Write-Log "Réparation système non notée : $($_.Exception.Message)" 'WARN' } }
    Write-Log "  Réparation en cours (10 à 30 minutes, $RepairMaxMinutes au plus par étape, suivi dans « En cours »)…"
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = 'XPhare · Réparation système'
function Invoke-Limited([string]`$Exe, [string]`$Arguments) {
    `$p = Start-Process `$Exe -ArgumentList `$Arguments -NoNewWindow -PassThru
    `$null = `$p.Handle
    if (-not `$p.WaitForExit($($RepairMaxMinutes * 60000))) {
        & taskkill.exe /PID `$p.Id /T /F *> `$null
        Write-Host 'Délai dépassé : arrêté.' -ForegroundColor Red
        return 'delai'
    }
    `$p.ExitCode
}
# Une autre réparation en cours (autre fenêtre XPhare, Windows Update) : deux DISM en même temps se bloquent l'un l'autre.
`$w = 0
while ((Get-Process DISM, sfc -ErrorAction SilentlyContinue) -and `$w -lt $($RepairMaxMinutes * 12)) {
    if (-not `$w) { Write-Host 'Une autre réparation système est en cours sur le poste : attente de sa fin…' }
    Start-Sleep -Seconds 5; `$w++
}
Write-Host ''; Write-Host '1/2  DISM /RestoreHealth' -ForegroundColor Yellow
`$d = Invoke-Limited 'DISM.exe' '/Online /Cleanup-Image /RestoreHealth'
Write-Host ''; Write-Host '2/2  SFC /scannow' -ForegroundColor Yellow
`$s = Invoke-Limited 'sfc.exe' '/scannow'
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value "`$d;`$s"
"@ -Follow -Plan 'DISM (image Windows)', 'SFC (fichiers système)'
    $parts = "$(Read-ResultFile $result)".Split(';')
    if ($code -ne 0 -or $parts.Count -lt 2) { throw "Réparation interrompue (code $code)$(if ($code -eq -1073741510) { ' : fenêtre fermée avant la fin' })" }
    if ($parts[0] -eq 'delai') { throw "DISM bloqué plus de $RepairMaxMinutes minutes, arrêté (souvent un redémarrage en attente) : relancer après redémarrage" }
    if ($parts[1] -eq 'delai') { throw "SFC bloqué plus de $RepairMaxMinutes minutes, arrêté : relancer après redémarrage" }
    # 3010 : réparé, redémarrage nécessaire (réussite).
    if ($parts[0] -notin '0', '3010') { throw "DISM a échoué (code $($parts[0])) : vérifier l'accès à Internet, journal C:\Windows\Logs\DISM\dism.log" }
    $sfc = if ($parts[1] -in '0', '3010') { 'SFC : aucune anomalie' } else { "SFC : anomalies trouvées (code $($parts[1])), voir C:\Windows\Logs\CBS\CBS.log" }
    "DISM : image saine · $sfc (redémarrage conseillé)"
}

# Agent Windows Update (COM). $Mode 'All' : aussi les mises à jour facultatives (BrowseOnly : préversions du mois,
# celles que Paramètres affiche avec « Installer tout ») ; sinon elles sont seulement signalées.
# Fichier résultat : « trouvées;installées;échouées;redémarrage », puis une ligne « état|titre » par mise à jour.
# À la fin, Paramètres › Windows Update est rafraîchi (UsoClient) : sinon il garde la liste de sa dernière recherche.
function Install-WindowsUpdates([string]$Mode = 'Std') {
    $result = Get-ResultFile 'WindowsUpdate'
    Write-Log "  Windows Update en cours (peut être long, suivi dans « En cours »)$(if ($Mode -eq 'All') { ', facultatives comprises' })…"
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = 'XPhare · Windows Update'
Write-Host ''; Write-Host '1/3  Recherche des mises à jour…' -ForegroundColor Yellow
`$all = $(if ($Mode -eq 'All') { '$true' } else { '$false' })
`$session = New-Object -ComObject Microsoft.Update.Session
`$session.ClientApplicationID = 'XPhare'
# Deux recherches : sans DeploymentAction, seules les mises à jour « Installation » sortent ; les préversions
# du mois (Windows 11 24H2 et plus) sont en « OptionalInstallation » et n'apparaîtraient jamais.
`$searcher = `$session.CreateUpdateSearcher()
`$found = New-Object System.Collections.ArrayList; `$ids = @{}; `$optIds = @{}
foreach (`$crit in "IsInstalled=0 and IsHidden=0 and Type='Software'", "IsInstalled=0 and IsHidden=0 and Type='Software' and DeploymentAction='OptionalInstallation'") {
    `$isOpt = `$crit -like '*Optional*'
    try {
        foreach (`$u in `$searcher.Search(`$crit).Updates) {
            `$id = `$u.Identity.UpdateID
            if (`$isOpt) { `$optIds[`$id] = 1 }
            if (-not `$ids.ContainsKey(`$id)) { `$ids[`$id] = 1; [void]`$found.Add(`$u) }
        }
    }
    catch { if (-not `$isOpt) { throw } }
}
`$todo = New-Object -ComObject Microsoft.Update.UpdateColl
`$lines = @()
foreach (`$u in `$found) {
    if ((`$u.BrowseOnly -or `$optIds.ContainsKey(`$u.Identity.UpdateID)) -and -not `$all) { `$lines += "FACULTATIVE|`$(`$u.Title)"; Write-Host "     (facultative, non installée) `$(`$u.Title)" -ForegroundColor DarkGray; continue }
    if (-not `$u.EulaAccepted) { `$u.AcceptEula() }
    [void]`$todo.Add(`$u)
    Write-Host "     `$(`$u.Title)"
}
`$ok = 0; `$failed = 0; `$reboot = 0
if (`$todo.Count) {
    # Une mise à jour à la fois : le suivi affiche laquelle (« 2/4 »), et un échec n'arrête pas les autres.
    `$n = `$todo.Count
    Write-Host ''; Write-Host "2/3  Téléchargement de `$n mise(s) à jour…" -ForegroundColor Yellow
    for (`$i = 0; `$i -lt `$n; `$i++) {
        `$u = `$todo.Item(`$i)
        Write-Host "     (`$(`$i + 1)/`$n) `$(`$u.Title)"
        `$one = New-Object -ComObject Microsoft.Update.UpdateColl; [void]`$one.Add(`$u)
        try { `$dl = `$session.CreateUpdateDownloader(); `$dl.Updates = `$one; [void]`$dl.Download() } catch { Write-Host "     Téléchargement en échec : `$(`$_.Exception.Message)" }
    }
    Write-Host ''; Write-Host "3/3  Installation de `$n mise(s) à jour…" -ForegroundColor Yellow
    for (`$i = 0; `$i -lt `$n; `$i++) {
        `$u = `$todo.Item(`$i)
        Write-Host "     (`$(`$i + 1)/`$n) `$(`$u.Title)"
        `$one = New-Object -ComObject Microsoft.Update.UpdateColl; [void]`$one.Add(`$u)
        try {
            `$inst = `$session.CreateUpdateInstaller(); `$inst.Updates = `$one; `$r = `$inst.Install()
            if (`$r.RebootRequired) { `$reboot = 1 }
            # ResultCode : 2 = réussi, 3 = réussi avec erreurs, 4 = échec, 5 = annulé.
            `$res = `$r.GetUpdateResult(0)
            if (`$res.ResultCode -in 2, 3) { `$ok++; `$lines += "OK|`$(`$u.Title)" }
            else { `$failed++; `$lines += "ECHEC|`$(`$u.Title) (code " + ('0x{0:X8}' -f `$res.HResult) + ')' }
        }
        catch { `$failed++; `$lines += "ECHEC|`$(`$u.Title) (code " + ('0x{0:X8}' -f `$_.Exception.HResult) + ')' }
    }
}
# Paramètres › Windows Update : nouvelle recherche, pour que sa liste corresponde à ce qui vient d'être fait.
# « StartScan » et la tâche « Schedule Scan » ne suffisent plus sous Windows 11 : la page gardait sa liste et
# sa « Dernière vérification » d'avant (constaté : 12:03 après trois passages). « StartInteractiveScan » est la
# recherche du bouton « Rechercher des mises à jour », celle que la page affiche ; DetectNow prévient l'agent.
`$uso = Join-Path `$env:SystemRoot 'System32\UsoClient.exe'
try { Start-Process -FilePath `$uso -ArgumentList 'StartInteractiveScan' -WindowStyle Hidden } catch {}
try { (New-Object -ComObject Microsoft.Update.AutoUpdate).DetectNow() } catch {}
try { Start-Process -FilePath `$uso -ArgumentList 'StartScan' -WindowStyle Hidden } catch {}
try { Start-ScheduledTask -TaskPath '\Microsoft\Windows\UpdateOrchestrator\' -TaskName 'Schedule Scan' -ErrorAction Stop } catch {}
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value (@("`$(`$todo.Count);`$ok;`$failed;`$reboot") + `$lines) -Encoding UTF8
"@ -Follow -Plan 'Recherche', 'Téléchargement', 'Installation'
    $lines = @(Read-ResultFile $result)
    if ($code -ne 0 -or -not $lines.Count) {
        $why = if ($script:ElevatedError) { " : $($script:ElevatedError)" } else { " (code $code)" }
        throw "Windows Update interrompu$why"
    }
    $n = $lines[0].Split(';')
    $done = @(); $bad = @(); $optional = @()
    foreach ($l in $lines | Select-Object -Skip 1) {
        $state, $title = "$l".Split('|', 2)
        switch ($state) {
            'OK'          { $done += $title; Write-Log "  Installée : $title" }
            'ECHEC'       { $bad += $title; Write-Log "  Échec : $title" 'ERROR' }
            'FACULTATIVE' { $optional += $title; Write-Log "  Facultative, non installée : $title" 'WARN' }
        }
    }
    # KB seul quand le titre en contient un : message court.
    $short = { param($t) if ($t -match '\((KB\d+)\)|\b(KB\d+)\b') { $k = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }; ($t -replace '\s*\(KB\d+\).*$', '' -replace '^\d{4}-\d{2}\s+', '').Trim() + " ($k)" } else { $t } }
    $opt = if ($optional.Count) {
        " · $($optional.Count) facultative(s) non installée(s) : $(($optional | ForEach-Object { & $short $_ }) -join ', ') (préversions, elles arrivent avec la mise à jour du mois suivant ; pour les installer maintenant, relancer et répondre OUI à la question « mises à jour facultatives »)"
    } else { '' }
    if ($n[0] -eq '0') { return "Windows est à jour : aucune mise à jour à installer$opt" }
    $msg = "$($n[1]) mise(s) à jour installée(s) sur $($n[0]) : $(($done | ForEach-Object { & $short $_ }) -join ', ')"
    if ($n[3] -eq '1') { $msg += ' · redémarrage requis, puis relancer pour la suite' }
    $msg += $opt
    if ($bad.Count) { throw "$msg · $($bad.Count) en échec : $(($bad | ForEach-Object { & $short $_ }) -join ', ')" }
    $msg
}

# Question du lancement : mises à jour facultatives aussi (comme « Installer tout » dans Paramètres) ou non.
function Get-UpdateChoice {
    if ($script:StartupMode) { return 'Std' }   # démarrage sans surveillance : mises à jour normales seulement
    $a = Show-XMessage ("Installer aussi les mises à jour FACULTATIVES de Windows ?`n`n" +
        "Ce sont les préversions du mois (« Mise à jour de la préversion », .NET…), affichées dans Paramètres › Windows Update avec « Installer tout ». Elles arrivent de toute façon avec la mise à jour du mois suivant.`n`n" +
        "Oui : tout installer, la page Windows Update sera vide`nNon : seulement les mises à jour normales (sécurité, cumulatives), les facultatives sont signalées") 'XPhare · Windows Update' 'YesNoCancel' 'Question'
    switch ($a) { 'Yes' { 'All' } 'No' { 'Std' } default { $null } }
}

# Emplacement de l'outil du constructeur. Dell et Lenovo : Program Files uniquement (protégé).
# HP Image Assistant est portable : aussi cherché dans C:\SWSetup et le dossier de l'outil, ou sous forme de
# paquet téléchargé (hp-hpia-*.exe). Ces dossiers étant modifiables par tous, il n'y est jamais lancé :
# le processus administrateur le recopie (ou l'extrait) dans un dossier réservé aux administrateurs et
# vérifie la signature numérique HP avant de l'exécuter (voir Install-OemUpdates).
$HpiaSafeDir = Join-Path $AdminDir 'HPIA'
function Get-OemToolPath {
    $pf = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    $rel = switch ($OemTool.Brand) {
        'Dell'   { 'Dell\CommandUpdate\dcu-cli.exe' }
        'Lenovo' { 'Lenovo\System Update\tvsu.exe' }
        'HP'     { 'HP\HPIA\HPImageAssistant.exe' }
    }
    foreach ($d in $pf) { $p = Join-Path $d $rel; if (Test-Path -LiteralPath $p) { return @{ Exe = $p; Protected = $true } } }
    if ($OemTool.Brand -ne 'HP') { return }
    foreach ($d in 'C:\SWSetup', $RootPath) {
        $f = Get-ChildItem -LiteralPath $d -Filter 'HPImageAssistant.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return @{ Exe = $f.FullName; Protected = $false } }
    }
    $sp = Get-ChildItem -LiteralPath $RootPath -Filter 'hp-hpia-*.exe' -File -Recurse -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($sp) { return @{ Softpaq = $sp.FullName; Protected = $false } }
    # Rien sur le poste ni sur la clé : dernière version téléchargée chez HP par le processus administrateur.
    @{ Download = $true; Protected = $false }
}

# Page HP qui publie la dernière version de HP Image Assistant ; seul un lien vers le serveur de HP est accepté.
$HpiaPageUrl = 'https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html'

# Début du script administrateur pour HP : copie (ou extraction) dans le dossier protégé, puis contrôle
# de la signature HP. Définit $exe, le programme à lancer.
function Get-HpiaPrepareScript($Tool) {
    $check = @'
if (-not (Test-SignedBy $exe 'HP Inc.', 'HP Inc')) { throw "HP Image Assistant refusé : signature HP absente ou invalide ($exe)" }
'@
    # Dossier administrateur dans tous les cas : HP Image Assistant y télécharge ses mises à jour (Softpaqs).
    $lines = @(
        $AdminDirScript
        $SignerCheckScript
        "`$safe = $(ConvertTo-PsLiteral $HpiaSafeDir)"
        'New-Item -ItemType Directory -Path $safe -Force | Out-Null   # droits hérités du dossier administrateur'
    )
    if ($Tool.Protected) { return (@($lines) + "`$exe = $(ConvertTo-PsLiteral $Tool.Exe)" + $check) -join "`r`n" }
    $lines += @(
        '$tool = Join-Path $safe ''Outil'''
        'Remove-Item -LiteralPath $tool -Recurse -Force -ErrorAction SilentlyContinue'
    )
    if ($Tool.Softpaq -or $Tool.Download) {
        # Paquet copié (ou téléchargé) dans le dossier protégé, puis vérifié avant extraction (il s'exécute en administrateur).
        $lines += '$exe = Join-Path $safe ''hp-hpia.exe'''
        if ($Tool.Download) {
            $lines += @"
Write-Host 'HP Image Assistant absent : téléchargement de la dernière version chez HP…' -ForegroundColor Yellow
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
`$page = try { (Invoke-WebRequest -Uri $(ConvertTo-PsLiteral $HpiaPageUrl) -UseBasicParsing -TimeoutSec 60).Content } catch { throw "HP Image Assistant : site HP injoignable (`$(`$_.Exception.Message)). Sans Internet, placer hp-hpia-*.exe dans le dossier de l'outil" }
`$links = @([regex]::Matches(`$page, 'https://hpia\.hpcloud\.hp\.com/downloads/hpia/hp-hpia-(\d+(?:\.\d+)+)\.exe') | Sort-Object { [version]`$_.Groups[1].Value } -Descending)
if (-not `$links.Count) { throw "HP Image Assistant : lien de téléchargement introuvable sur la page HP. Placer hp-hpia-*.exe dans le dossier de l'outil" }
Write-Host "Version `$(`$links[0].Groups[1].Value)"
Remove-Item -LiteralPath `$exe -Force -ErrorAction SilentlyContinue
Invoke-WebRequest -Uri `$links[0].Value -OutFile `$exe -UseBasicParsing -TimeoutSec 600
"@
        }
        else { $lines += "Copy-Item -LiteralPath $(ConvertTo-PsLiteral $Tool.Softpaq) -Destination `$exe -Force" }
        $lines += $check
        $lines += 'Start-Process -FilePath $exe -ArgumentList "/s /e /f `"$tool`"" -Wait'
    }
    else {
        $lines += "Copy-Item -LiteralPath $(ConvertTo-PsLiteral (Split-Path -LiteralPath $Tool.Exe)) -Destination `$tool -Recurse -Force"
        # Dossier copié depuis un emplacement modifiable par tous : ses bibliothèques (DLL) sont chargées en
        # administrateur, chacune doit avoir une signature valide (le paquet hp-hpia-*.exe, lui, est signé HP).
        $lines += @'
# (-Include est ignoré avec -LiteralPath : les .json et .txt, jamais signés, faisaient refuser l'outil à tort.)
$bad = @(Get-ChildItem -LiteralPath $tool -Recurse -File | Where-Object { $_.Extension -in '.exe', '.dll' -and (Get-AuthenticodeSignature -LiteralPath $_.FullName).Status -ne 'Valid' } | ForEach-Object Name)
if ($bad.Count) { throw "HP Image Assistant refusé : fichier(s) sans signature valide ($(($bad | Select-Object -First 3) -join ', ')). Déposer plutôt le paquet hp-hpia-*.exe dans le dossier de l'outil" }
'@
    }
    $lines += '$exe = Join-Path $tool ''HPImageAssistant.exe'''
    $lines += $check
    $lines -join "`r`n"
}

# Bilan de HP Image Assistant lu dans son rapport JSON (le plus récent écrit depuis $Since) : installés, échecs avec
# leur raison et la solution. Rien (null) si aucun rapport : le code de sortie décide alors.
function Get-HpiaSummary([string]$Report, [datetime]$Since) {
    $f = Get-ChildItem -LiteralPath $Report -Filter '*.json' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $Since.AddSeconds(-5) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { return }
    try { $j = (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).HPIA } catch { return }
    if (-not $j) { return }
    $recs = @($j.Recommendations | Where-Object { $_ })
    Write-Log "  Rapport HP : code $($j.ExitCode) · $($recs.Count) recommandation(s) · $($f.FullName)"
    $scope = ' (BIOS, pilotes, micrologiciels ; les logiciels HP que propose l''application myHP, comme HP Notifications ou Poly Studio, ne sont pas traités : à faire depuis myHP si voulu)'
    # Analyse elle-même en échec (ex. code 8193 « Image capture failed » quand deux HP Image Assistant tournent en même
    # temps) : zéro recommandation ne veut alors PAS dire « à jour ».
    if ("$($j.LastOperationStatus)" -eq 'Failure') {
        throw "HP Image Assistant n'a pas pu analyser le poste (code $($j.ExitCode) : $($j.LastOperationStatusDesc)). Solution : vérifier qu'aucune autre fenêtre XPhare ou HP Image Assistant ne tourne, puis relancer « Mises à jour du constructeur »"
    }
    if (-not $recs.Count) { return "Pilotes et BIOS HP à jour : aucune mise à jour recommandée$scope" }
    # SoftPaq déjà installée « avec succès » lors d'un passage précédent (rapports des autres dossiers HP_*) et de nouveau
    # proposée : l'installation ne tient pas. Le dire, au lieu d'annoncer une nouvelle installation réussie.
    # Dates lues dans les rapports eux-mêmes (une copie des journaux change la date des fichiers).
    $before = @{}
    $thisRun = try { [datetime]$j.LastAnalyzedDate } catch { $f.LastWriteTime }
    foreach ($old in Get-ChildItem -LiteralPath (Split-Path $Report) -Filter '*.json' -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $f.FullName -and $_.Directory.Name -like 'HP_*' }) {
        try {
            $oj = (Get-Content -LiteralPath $old.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).HPIA
            foreach ($o in @($oj.Recommendations | Where-Object { "$($_.Remediation.ReturnDescription)" -match '^SUCCESS' })) {
                $when = try { [datetime]$o.Remediation.Date } catch { [datetime]$oj.LastAnalyzedDate }
                if ($when -lt $thisRun.AddMinutes(-1) -and (-not $before.ContainsKey("$($o.SoftPaqID)") -or $when -lt $before["$($o.SoftPaqID)"])) { $before["$($o.SoftPaqID)"] = $when }
            }
        } catch {}
    }
    $ok = @(); $bad = @(); $reboot = $false; $again = @()
    foreach ($r in $recs) {
        $desc = "$($r.Remediation.ReturnDescription)"
        Write-Log "    $($r.Name) $($r.RecommendationValue) ($($r.SoftPaqID)) : $($r.Remediation.Status) · code $($r.Remediation.ReturnCode) · $desc"
        if ($desc -match '^SUCCESS' -or ("$($r.Remediation.ReturnCode)" -in '0', '3010' -and $desc -notmatch '^FAILURE')) {
            if ($before.ContainsKey("$($r.SoftPaqID)")) { $again += [pscustomobject]@{ Name = "$($r.Name) $($r.RecommendationValue)"; Id = "$($r.SoftPaqID)"; Url = "$($r.Url)"; When = $before["$($r.SoftPaqID)"] } }
            else { $ok += "$($r.Name) $($r.RecommendationValue)" }
            if ($desc -match 'REBOOT=(Install|Required)|redémarr' -or "$($r.Remediation.ReturnCode)" -eq '3010') { $reboot = $true }
        }
        else {
            $why = if ($desc) { ($desc -replace '^FAILURE:\w+=', '') } else { "état $($r.Remediation.Status)" }
            $bad += [pscustomobject]@{ Name = "$($r.Name) $($r.RecommendationValue)"; Code = "$($r.Remediation.ReturnCode)"; Why = $why; Bios = "$($r.Name)" -match 'BIOS|Firmware'; Id = "$($r.SoftPaqID)"; Url = "$($r.Url)" }
        }
    }
    $text = "HP : $($ok.Count) installée(s)$(if ($ok.Count) { " ($($ok -join ', '))" })$(if ($reboot -and $ok.Count) { ' · redémarrage requis' })"
    if ($again.Count) {
        $text += ' · ' + (($again | ForEach-Object {
            "$($_.Name) : déjà installé le $('{0:dd/MM à HH:mm}' -f $_.When) et de nouveau proposé, l'installation ne tient pas (souvent Windows Update qui remet son propre pilote). " +
            "Solution : installer la SoftPaq $($_.Id) à la main (https://$($_.Url -replace '^https?://', '')), redémarrer et vérifier la version dans le Gestionnaire de périphériques ; si HP la propose encore, le pilote de Windows fonctionne, l'ignorer" }) -join ' · ')
    }
    $text += $scope
    if (-not $bad.Count) { return $text }
    $fails = ($bad | ForEach-Object { "$($_.Name) (code $($_.Code) : $($_.Why))" }) -join ' ; '
    $sol = if ($bad | Where-Object Bios) {
        $b = @($bad | Where-Object Bios)[0]
        "redémarrer le poste (sur secteur, BitLocker suspendu s'il est actif) puis relancer « Mises à jour du constructeur » ; si le BIOS échoue encore, installer la SoftPaq $($b.Id) à la main (https://$($b.Url -replace '^https?://', ''))"
    } else { 'redémarrer le poste puis relancer « Mises à jour du constructeur »' }
    throw "$text · échec : $fails · Solution : $sol"
}

# Pilotes, BIOS et micrologiciels par l'outil du constructeur, sans redémarrage automatique. Fenêtre visible.
function Install-OemUpdates {
    if (-not $OemTool) { throw "Aucun outil de mise à jour connu pour ce constructeur ($PcMaker)" }
    $tool = Get-OemToolPath
    if (-not $tool) {
        $hint = if ($OemTool.Brand -eq 'HP') { ' : placer HP Image Assistant (hp-hpia-*.exe) dans ' + $Root } else { ' : l''installer (son installateur peut être placé dans ce panier)' }
        throw "$($OemTool.Name) introuvable$hint"
    }
    $report = Join-Path $LogDir "$($OemTool.Brand)_$Stamp"
    $argText = switch ($OemTool.Brand) {
        'Dell'   { "/applyUpdates -reboot=disable -autoSuspendBitLocker=enable `"-outputLog=$report\dcu.log`"" }
        'Lenovo' { '/CM -search A -action INSTALL -includerebootpackages 1,3,4 -noicon -noreboot -nolicense' }
        # Téléchargements dans le dossier protégé : HP Image Assistant les exécute en administrateur.
        'HP'     { "/Operation:Analyze /Action:Install /Selection:All /Category:BIOS,Drivers,Firmware /Silent `"/ReportFolder:$report`" `"/SoftpaqDownloadFolder:$HpiaSafeDir\Softpaqs`"" }
    }
    $prepare = if ($OemTool.Brand -eq 'HP') { Get-HpiaPrepareScript $tool } else { "`$exe = $(ConvertTo-PsLiteral $tool.Exe)" }
    $result = Get-ResultFile 'Constructeur'
    $started = Get-Date
    Write-Log "  $($OemTool.Name) en cours (peut être long, suivi dans « En cours »)…"
    # HP Image Assistant (/Silent) ne montre rien : sa progression est relevée toutes les 4 s (SoftPaq téléchargées,
    # installateur en cours) pour le suivi. Fenêtre cachée : la sienne propre, il ne partage pas la console.
    $hpWatch = @"
Write-Host '2/3  Analyse du poste (BIOS, pilotes, micrologiciels)…'
`$t0 = Get-Date
`$p = Start-Process -FilePath `$exe -ArgumentList $(ConvertTo-PsLiteral $argText) -PassThru -WindowStyle Hidden
`$null = `$p.Handle
`$spDir = $(ConvertTo-PsLiteral "$HpiaSafeDir\Softpaqs")
`$phase = 2; `$said = ''
while (-not `$p.WaitForExit(4000)) {
    `$got = @(Get-ChildItem -LiteralPath `$spDir -Filter 'sp*.exe' -File -ErrorAction SilentlyContinue | Where-Object { `$_.LastWriteTime -ge `$t0 })
    `$procs = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, ExecutablePath -ErrorAction SilentlyContinue)
    `$ids = @(`$p.Id); `$kids = @()
    do {
        `$new = @(`$procs | Where-Object { `$ids -contains `$_.ParentProcessId -and `$ids -notcontains `$_.ProcessId })
        `$ids += @(`$new | ForEach-Object ProcessId); `$kids += `$new
    } while (`$new.Count)
    `$run = @(`$kids | Where-Object { `$_.Name -notmatch '^(conhost|HPImageAssistant)\.exe$' } | Select-Object -Last 1)
    if (`$got.Count -and `$phase -eq 2) { `$phase = 3; Write-Host '3/3  Téléchargement et installation des SoftPaq…' }
    `$msg = if (`$phase -eq 3) { "`$(`$got.Count) SoftPaq téléchargée(s), dernière : `$(@(`$got | Sort-Object LastWriteTime)[-1].BaseName)" } else { 'Analyse en cours' }
    if (`$run) {
        `$x = `$run[0]
        `$sp = if ("`$(`$x.ExecutablePath)" -match '\\(SP\d+)\\') { `$Matches[1] } elseif (`$x.Name -match '^(sp\d+)') { `$Matches[1] } else { `$null }
        `$msg += " · installation en cours : `$(if (`$sp) { "`$sp (`$(`$x.Name))" } else { `$x.Name })"
    }
    if (`$msg -ne `$said) { Write-Host "     `$msg"; `$said = `$msg }
}
"@
    $launch = if ($OemTool.Brand -eq 'HP') { $hpWatch } else { "`$p = Start-Process -FilePath `$exe -ArgumentList $(ConvertTo-PsLiteral $argText) -Wait -PassThru -NoNewWindow" }
    $plan = if ($OemTool.Brand -eq 'HP') { 'Préparation de HP Image Assistant', 'Analyse du poste', 'SoftPaq' } else { @("$($OemTool.Name)") }
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = $(ConvertTo-PsLiteral "XPhare · $($OemTool.Name)")
$(if ($OemTool.Brand -eq 'HP') { "Write-Host '1/3  Préparation de HP Image Assistant…'" } else { "Write-Host '1/1  $($OemTool.Name -replace "['‘’‚‛]", '$0$0')…'" })
$prepare
New-Item -ItemType Directory -Path $(ConvertTo-PsLiteral $report) -Force | Out-Null
$launch
`$c = `$p.ExitCode
# Lenovo : tvsu.exe rend la main aussitôt, le travail continue dans tvsukernel.
if ($(ConvertTo-PsLiteral $OemTool.Brand) -eq 'Lenovo') { Start-Sleep 10; `$until = (Get-Date).AddHours(2); while ((Get-Process tvsukernel -ErrorAction SilentlyContinue) -and (Get-Date) -lt `$until) { Start-Sleep 5 } }
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value `$c
"@ -Follow -Plan $plan
    $c = "$(Read-ResultFile $result)".Trim()
    # HP : le rapport de HP Image Assistant fait foi (élément par élément), même si la fenêtre XPhare a été interrompue :
    # HP Image Assistant continue alors seul, on attend sa fin avant de lire son rapport.
    if ($OemTool.Brand -eq 'HP') {
        if ($code -ne 0 -and (Get-Process HPImageAssistant -ErrorAction SilentlyContinue)) {
            Write-Log '  Fenêtre XPhare interrompue, HP Image Assistant continue : attente de sa fin…' 'WARN'
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while ((Get-Process HPImageAssistant -ErrorAction SilentlyContinue) -and $sw.Elapsed.TotalMinutes -lt 120) { Update-UI; Start-Sleep -Milliseconds 500 }
        }
        $sum = Get-HpiaSummary $report $started
        if ($sum) { return $sum }
    }
    if ($code -ne 0 -or -not $c) {
        $why = if ($script:ElevatedError) { " : $($script:ElevatedError)" } elseif ($code -eq -1073741510) { ' : fenêtre administrateur fermée ou interrompue (Ctrl+C) avant la fin' } else { " (code $code)" }
        throw "$($OemTool.Name) interrompu$why"
    }
    $c = [int]$c
    Write-Log "  Code de sortie $c · rapport : $report"
    switch ($OemTool.Brand) {
        'Dell' {
            switch ($c) {
                0       { 'Mises à jour Dell installées' }
                1       { 'Mises à jour Dell installées · redémarrage requis' }
                5       { throw 'Un redémarrage est en attente : redémarrer puis relancer' }
                500     { 'Pilotes et BIOS Dell à jour : aucune mise à jour disponible' }
                default { throw "Dell Command | Update : code $c (journal dans $report)" }
            }
        }
        'HP' {
            switch ($c) {
                0       { 'Mises à jour HP installées' }
                { $_ -in 256, 257 } { 'Pilotes et BIOS HP à jour : aucune mise à jour recommandée' }
                3010    { 'Mises à jour HP installées · redémarrage requis' }
                3020    { throw "Une ou plusieurs mises à jour HP ont échoué (rapport dans $report)" }
                4096    { throw 'Ce modèle n''est pas pris en charge par HP Image Assistant' }
                default { throw "HP Image Assistant : code $c (rapport dans $report)" }
            }
        }
        'Lenovo' { 'Terminé · détail dans C:\ProgramData\Lenovo\SystemUpdate\logs (redémarrage conseillé)' }
    }
}

# Logiciels installés (Programmes et fonctionnalités) qu'il est possible de désinstaller.
function Get-UninstallablePrograms {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    # User : logiciel installé pour ce seul compte. Sa commande de désinstallation est écrite dans une partie
    # du registre que le compte peut modifier : elle n'est jamais lancée en administrateur.
    # Une entrée par nom et version (les deux branches 32/64 bits répètent parfois la même).
    @(Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and ($_.UninstallString -or $_.QuietUninstallString) -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName -and
                       "$($_.ReleaseType)" -notmatch 'Update|Hotfix' -and $_.DisplayName -notmatch $UninstallNever } |
        ForEach-Object { [pscustomobject]@{ Name = "$($_.DisplayName)".Trim(); Version = "$($_.DisplayVersion)"; Quiet = "$($_.QuietUninstallString)"; Uninstall = "$($_.UninstallString)"
                                            RegPath = $_.PSPath; User = $_.PSPath -match 'HKEY_CURRENT_USER' } } |
        Group-Object { "$($_.Name)|$($_.Version)" } | ForEach-Object { $_.Group[0] } | Sort-Object Name, Version)
}

function Get-UninstallChoice {
    $programs = Get-UninstallablePrograms
    $proposed = @(); $others = @()
    foreach ($p in $programs) {
        $match = @($UninstallCatalog.Keys | Where-Object { $p.Name -like $_ })[0]
        $c = [pscustomobject]@{ Key = $p.RegPath; Label = $p.Name; Detail = $(if ($p.Version) { "version $($p.Version)" } else { '' }); Checked = $false; Enabled = $true }
        if ($match) { $c.Detail = "$($UninstallCatalog[$match][0])$(if ($p.Version) { " · $($p.Version)" })"; $c.Checked = $UninstallCatalog[$match][1] }
        if ($p.User) { $c.Detail = "$($c.Detail) · installé pour le compte $env:USERNAME seulement".TrimStart(' ', '·') }
        # Un logiciel proposé n'est pas répété dans « Autres logiciels installés ».
        if ($match) { $proposed += $c } else { $others += $c }
    }
    $groups = @()
    if ($proposed.Count) { $groups += @{ Header = 'Logiciels proposés'; Choices = $proposed } }
    if ($others.Count) { $groups += @{ Header = 'Autres logiciels installés'; Choices = $others } }
    if (-not $groups.Count) { return @{ Selected = @() } }
    $r = Show-ChoiceDialog 'Désinstaller des logiciels' 'Cochée = désinstallée pendant le panier, en silence quand c''est possible (sinon l''assistant du logiciel s''affiche).' $groups
    if (-not $r) { return $null }
    @{ Selected = @($programs | Where-Object { $r[$_.RegPath] }) }
}

# Commande de désinstallation, silencieuse quand le type d'installateur le permet.
function Get-UninstallCommand($Program) {
    if ($Program.Quiet) { return $Program.Quiet }
    $u = $Program.Uninstall
    if ($u -match '(?i)msiexec(\.exe)?\s.*?(\{[0-9A-F-]{36}\})') { return "msiexec.exe /x $($Matches[2]) /qn /norestart" }
    if ($u -match '(?i)unins\d{3}\.exe') { return "$u /VERYSILENT /SUPPRESSMSGBOXES /NORESTART" }   # Inno Setup
    # Microsoft 365 / Office Click-to-Run : sans DisplayLevel=False, son assistant attend une réponse (parfois caché).
    if ($u -match '(?i)OfficeClickToRun\.exe.*scenario=install' -and $u -notmatch '(?i)DisplayLevel=') { return "$u DisplayLevel=False" }
    $u
}

function Remove-Programs($Prep) {
    $list = @($Prep.Selected)
    if (-not $list.Count) { return 'Aucun logiciel sélectionné' }
    $ok = @(); $failed = @()
    foreach ($p in $list) {
        $cmd = Get-UninstallCommand $p
        $silent = $cmd -ne $p.Uninstall -or $p.Quiet
        Write-Log "  Désinstallation de $($p.Name)$(if (-not $silent) { ' (assistant du logiciel)' })"
        # cmd /s /c "…" : la ligne de commande enregistrée est exécutée telle quelle, guillemets compris.
        # Logiciel du compte : sans élévation (sa commande est modifiable par le compte lui-même).
        $code = Start-AndWait 'cmd.exe' "/s /c `"$cmd`"" -Elevate:(-not $p.User) -TrackChildren -Hidden:([bool]$silent)
        $still = Test-Path -LiteralPath $p.RegPath
        if ($code -in 0, 3010, 1641, 1605 -and -not $still) { $ok += $p.Name }
        elseif (-not $still) { $ok += $p.Name }   # code inhabituel mais logiciel retiré
        else { $failed += "$($p.Name) (code $code)"; Write-Log "  Toujours installé : $($p.Name) (code $code)" 'WARN' }
    }
    $msg = "$($ok.Count) logiciel(s) désinstallé(s)"
    if ($failed.Count) { throw "$msg · en échec : $($failed -join ', ')" }
    $msg
}

# Anciens profils. Dernière connexion réelle : heures d'ouverture et de fermeture de session écrites par Windows
# dans ProfileList (Windows 10 1903 et plus). LastUseTime (WMI) et la date du dossier changent avec les mises à jour,
# l'antivirus ou les tâches planifiées : ils ne sont pas utilisés.
$OldProfileMonths = 6   # pré-cochés au-delà

function Get-UserProfiles {
    $me = @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value, (Get-InteractiveUserSid)) | Where-Object { $_ }
    $plKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    foreach ($p in @(Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue | Where-Object { -not $_.Special -and $_.SID -match '^S-1-(5-21|12-1)-' })) {
        $reg = Get-ItemProperty (Join-Path $plKey $p.SID) -ErrorAction SilentlyContinue
        $times = foreach ($n in 'LocalProfileLoadTime', 'LocalProfileUnloadTime') {
            $hi = $reg."${n}High"; $lo = $reg."${n}Low"
            if ($null -ne $hi -and $null -ne $lo) {
                try { [datetime]::FromFileTime((([int64]$hi -band [int64]4294967295) -shl 32) -bor ([int64]$lo -band [int64]4294967295)) } catch { }
            }
        }
        $last = @($times | Where-Object { $_ -and $_.Year -gt 2000 } | Sort-Object -Descending)[0]
        $account = try { (New-Object Security.Principal.SecurityIdentifier $p.SID).Translate([Security.Principal.NTAccount]).Value } catch { $null }
        [pscustomobject]@{ Sid = $p.SID; Path = $p.LocalPath; Account = $account; Last = $last; Loaded = [bool]$p.Loaded; Mine = $me -contains $p.SID; Size = $null }
    }
}

# Taille d'un dossier sans suivre les jonctions (« Application Data »… pointent vers le profil lui-même).
function Get-FolderSize([string]$Path) {
    $total = [int64]0
    $stack = New-Object System.Collections.Stack
    $stack.Push([IO.DirectoryInfo]$Path)
    while ($stack.Count) {
        $d = $stack.Pop()
        try {
            foreach ($e in $d.EnumerateFileSystemInfos()) {
                if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($e -is [IO.DirectoryInfo]) { $stack.Push($e) } else { $total += $e.Length }
            }
        }
        catch { }
    }
    $total
}

function Format-Age([datetime]$Date) {
    $d = ((Get-Date) - $Date).TotalDays
    if ($d -lt 1) { "aujourd'hui" }
    elseif ($d -lt 45) { 'il y a {0} jour(s)' -f [math]::Floor($d) }
    elseif ($d -lt 730) { 'il y a {0} mois' -f [math]::Floor($d / 30.4) }
    else { 'il y a {0} ans' -f [math]::Floor($d / 365.25) }
}

function Get-OldProfilesChoice {
    $StatusText.Text = 'Préparation · recherche des profils du poste…'
    # Tailles lisibles en administrateur seulement (dossiers des autres comptes).
    $profiles = @(Invoke-InBackground -Functions 'Get-UserProfiles', 'Get-InteractiveUserSid', 'Get-InteractiveOwner', 'Get-FolderSize' -Variables @{ IsAdmin = $IsAdmin; InteractiveOwner = (Get-InteractiveOwner) } -Script {
        foreach ($p in Get-UserProfiles) {
            if ($IsAdmin -and -not $p.Mine -and -not $p.Loaded -and $p.Path -and (Test-Path -LiteralPath $p.Path)) { $p.Size = Get-FolderSize $p.Path }
            $p
        }
    } | Where-Object { -not $_.Mine })
    if (-not $profiles.Count) { [void](Show-XMessage 'Aucun autre profil que celui de la session sur ce poste.' 'XPhare · Anciens profils' 'OK' 'Information'); return @{ Selected = @() } }
    $limit = (Get-Date).AddMonths(-$OldProfileMonths)
    $choices = foreach ($p in $profiles | Sort-Object { if ($_.Last) { $_.Last } else { [datetime]::MinValue } }) {
        $name = if ($p.Account) { $p.Account } else { "$(Split-Path -Leaf $p.Path) (compte supprimé ou introuvable)" }
        $when = if ($p.Last) { 'dernière connexion le {0:dd/MM/yyyy}, {1}' -f $p.Last, (Format-Age $p.Last) } else { 'dernière connexion inconnue' }
        $size = if ($null -ne $p.Size) { ' · {0:N1} Go' -f ($p.Size / 1GB) } elseif (-not $IsAdmin) { ' · taille visible en administrateur' } else { '' }
        $detail = if ($p.Loaded) { "session ouverte, impossible à supprimer · $when" } else { "$when$size · $($p.Path)" }
        [pscustomobject]@{ Key = $p.Sid; Label = $name; Detail = $detail; Checked = (-not $p.Loaded -and $p.Last -and $p.Last -lt $limit); Enabled = -not $p.Loaded }
    }
    $r = Show-ChoiceDialog 'Anciens profils' "Cochée = profil supprimé pendant le panier : dossier et données du compte, irréversible. Pré-cochés : plus de $OldProfileMonths mois sans connexion. Le compte Windows lui-même n'est pas supprimé." @(@{ Header = 'Profils du poste'; Choices = @($choices) })
    if (-not $r) { return $null }
    $sel = @($profiles | Where-Object { $r[$_.Sid] })
    if ($sel.Count) {
        $list = ($sel | ForEach-Object { "•  $(if ($_.Account) { $_.Account } else { $_.Path })" }) -join "`n"
        $answer = Show-XMessage "Supprimer définitivement ces profils et toutes leurs données ?`n`n$list`n`nVérifier avant qu'il n'y reste rien d'utile : bureau, documents, fichiers Outlook (.pst)." 'XPhare · Anciens profils' 'YesNo' 'Warning'
        if ($answer -ne 'Yes') { return $null }
    }
    @{ Selected = @($sel | ForEach-Object { @{ Sid = $_.Sid; Name = $(if ($_.Account) { $_.Account } else { $_.Path }); Size = $_.Size } }) }
}

# Suppression par Windows (comme « Paramètres système avancés > Profils des utilisateurs ») : dossier et entrée
# du registre ensemble. Effacer le seul dossier laisserait un profil temporaire au compte à sa connexion suivante.
function Remove-OldProfiles($Prep) {
    $list = @($Prep.Selected)
    if (-not $list.Count) { return 'Aucun profil sélectionné' }
    $body = @"
`$failed = @()
foreach (`$s in @($(($list | ForEach-Object { ConvertTo-PsLiteral $_.Sid }) -join ', '))) {
    `$p = Get-CimInstance Win32_UserProfile -Filter "SID='`$s'"
    if (-not `$p) { continue }
    if (`$p.Loaded) { `$failed += "`$s : session ouverte"; continue }
    try { Remove-CimInstance -InputObject `$p -ErrorAction Stop } catch { `$failed += "`$s : `$(`$_.Exception.Message)" }
}
if (`$failed.Count) { throw (`$failed -join ' · ') }
"@
    foreach ($p in $list) { Write-Log "  Suppression du profil $($p.Name)" }
    $detail = ''
    if ($IsAdmin) { try { & ([scriptblock]::Create($body)) } catch { $detail = $_.Exception.Message } }
    else { if ((Invoke-Elevated $body) -ne 0) { $detail = $script:ElevatedError } }
    $left = @($list | Where-Object { Get-CimInstance Win32_UserProfile -Filter "SID='$($_.Sid)'" -ErrorAction SilentlyContinue })
    $done = @($list | Where-Object { $left -notcontains $_ })
    $freed = [int64]0
    foreach ($d in $done) { if ($d.Size) { $freed += [int64]$d.Size } }
    $msg = "$($done.Count) profil(s) supprimé(s)$(if ($freed) { ' · {0:N1} Go libérés' -f ($freed / 1GB) })"
    if ($left.Count) { throw "$msg · toujours présent(s) : $(($left | ForEach-Object { $_.Name }) -join ', ')$(if ($detail) { " ($detail)" })" }
    $msg
}

# Mise à jour des logiciels par winget (dépôt Microsoft) et des applications du Store (fenêtre visible).
# Début des scripts administrateur qui utilisent winget : définit $wg (chemin de winget.exe, vide si absent).
# winget du compte. Absent (profil récent, compte administrateur jamais ouvert) : le paquet « Programme
# d'installation d'application » est enregistré pour ce compte, ce qui crée la commande. Lancer winget.exe
# directement depuis Program Files\WindowsApps est refusé par Windows (« Accès refusé »).
$WingetScript = @'
$wg = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
if (-not $wg) {
    Write-Host "Préparation de winget pour le compte $env:USERNAME…"
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch { Write-Host $_.Exception.Message }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    for ($i = 0; $i -lt 15 -and -not $wg; $i++) { if (Test-Path -LiteralPath $alias) { $wg = $alias } else { Start-Sleep -Seconds 2 } }
}
'@

function Install-AppUpdates {
    $result = Get-ResultFile 'Logiciels'
    Write-Log '  Mise à jour des logiciels (peut être long, suivi dans « En cours »)…'
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = 'XPhare · Mise à jour des logiciels'
$WingetScript
`$w = 'absent'; `$avant = -1; `$apres = -1
if (`$wg) {
    Write-Host ''; Write-Host '1/2  Logiciels (winget)' -ForegroundColor Yellow
    # Combien de mises à jour winget propose, avant et après : son code de sortie vaut 0 même quand il n'a rien
    # installé, et la boucle des passages relançait alors cette étape jusqu'au bout (« il en reste encore »).
    # Une ligne du tableau par logiciel, terminée par la source « winget » : indépendant de la langue.
    `$compter = { try { [Console]::OutputEncoding = [Text.Encoding]::UTF8; @(& `$wg upgrade --source winget --accept-source-agreements --disable-interactivity 2>`$null | Where-Object { "`$_" -match '\swinget\s*`$' }).Count } catch { -1 } }
    `$avant = & `$compter
    try { & `$wg upgrade --all --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | ForEach-Object { XLine `$_ }; `$w = `$LASTEXITCODE }
    catch { `$w = 'refus:' + `$_.Exception.Message.Split([char]10)[0] }
    if ("`$w" -notlike 'refus:*') { `$apres = & `$compter }
}
Write-Host ''; Write-Host '2/2  Applications du Microsoft Store' -ForegroundColor Yellow
`$s = 'ok'
try { Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop | Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop | Out-Null }
catch { `$s = `$_.Exception.Message }
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value "`$w|`$avant|`$apres|`$s" -Encoding UTF8
"@ -Follow -Plan 'Logiciels (winget)', 'Applications du Store'
    $r = "$(Read-ResultFile $result)".Trim()
    if ($code -ne 0 -or -not $r) {
        $why = if ($script:ElevatedError) { " : $($script:ElevatedError)" } else { " (code $code)" }
        throw "Mise à jour des logiciels interrompue$why"
    }
    $w, $avant, $apres, $s = $r.Split('|', 4)
    $avant = [int]$avant; $apres = [int]$apres
    $store = if ($s -eq 'ok') { 'Store : mises à jour lancées en arrière-plan' } else { "Store : non lancé ($s)" }
    if ($w -eq 'absent') { throw "winget absent (installer « Programme d'installation d'application » depuis le Store) · $store" }
    if ($w -like 'refus:*') {
        throw "winget n'a pas pu être lancé par le compte administrateur ($($w.Substring(6).Trim())) : ouvrir une fois le Microsoft Store avec ce compte, ou mettre à jour « Programme d'installation d'application » · $store"
    }
    $hex = '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$w), 0)
    # « … à jour : » dans le résultat = rien de nouveau : la boucle des passages ne relance pas l'étape
    # (Test-UpdateToRedo). Comptes inconnus (-1) : l'ancien message, l'étape est relancée par prudence.
    $installes = [Math]::Max(0, $avant - $apres)
    switch ($hex) {
        '0x00000000' {
            if ($avant -eq 0) { "Logiciels déjà à jour : aucune mise à jour winget · $store" }
            elseif ($avant -gt 0 -and $apres -ge 0 -and $installes -eq 0) {
                "Logiciels à jour : winget n'a rien pu installer de plus ($apres proposée(s) mais non applicable(s)$(if ($script:ElevatedDetail) { ", détail : $($script:ElevatedDetail)" })) · $store"
            }
            elseif ($avant -gt 0 -and $apres -ge 0) {
                "$installes logiciel(s) mis à jour (winget)$(if ($apres) { " · $apres encore proposée(s)" }) · $store"
            }
            else { "Logiciels mis à jour (winget) · $store" }
        }
        '0x8A15002B' { "Logiciels déjà à jour : aucune mise à jour winget · $store" }
        '0x8A15005E' { throw "winget : certificat du serveur refusé (inspection SSL d'un pare-feu ou proxy, ou winget trop ancien) : mettre à jour « Programme d'installation d'application » · $store" }
        default     { throw "winget : certaines mises à jour ont échoué (code $hex$(if ($script:ElevatedDetail) { ", détail : $($script:ElevatedDetail)" })) · $store" }
    }
}

