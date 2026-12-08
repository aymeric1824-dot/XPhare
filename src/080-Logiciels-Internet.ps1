#region Logiciels Internet
# Liste : $WebApps (configuration, avant le catalogue).
# winget absent (poste neuf avant la mise à jour du Store) : téléchargement direct chez l'éditeur, signature vérifiée.
$WebDirect = @{
    'Google.Chrome'      = @{ Url = 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi'; File = 'chrome.msi'; Signer = 'O=Google LLC' }
    'Mozilla.Firefox.fr' = @{ Url = 'https://download.mozilla.org/?product=firefox-msi-latest-ssl&os=win64&lang=fr'; File = 'firefox.msi'; Signer = 'O=Mozilla Corporation' }
}
$OfficeSetupUrl = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'   # Office Deployment Tool, signé Microsoft
$OfficeApps = [ordered]@{ Word = 'Word'; Excel = 'Excel'; PowerPoint = 'PowerPoint'; Outlook = 'Outlook (classique)'; OneNote = 'OneNote'; OneDrive = 'OneDrive'; Access = 'Access' }
$OfficeAppsOff = @('Access')   # décochées par défaut

function Get-OfficeC2RProducts { @("$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue).ProductReleaseIds)".Split(',') | Where-Object { $_ }) }

# Code de sortie winget (entier signé) en hexadécimal.
function ConvertTo-HexCode($Code) { '0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$Code), 0) }

function Install-WebApp([string]$Id) {
    if ($Id -eq 'Microsoft365') { return Install-Microsoft365 $script:Prepared['Microsoft365'] }
    $label = $WebApps[$Id][0]
    $d = $WebDirect[$Id]
    $result = Get-ResultFile 'Internet'
    Write-Log "  Téléchargement de $label depuis la source officielle (suivi dans « En cours »)…"
    $direct = if ($d) { @"
if (-not `$wg) {
    Write-Host 'winget absent : téléchargement direct chez l''éditeur.' -ForegroundColor Yellow
$AdminDirScript
    `$f = Join-Path `$adm $(ConvertTo-PsLiteral $d.File)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $(ConvertTo-PsLiteral $d.Url) -OutFile `$f -UseBasicParsing
    `$sig = Get-AuthenticodeSignature -LiteralPath `$f
    if (`$sig.Status -ne 'Valid' -or `$sig.SignerCertificate.Subject -notmatch $(ConvertTo-PsLiteral ([regex]::Escape($d.Signer)))) { Remove-Item -LiteralPath `$f -Force; throw "Fichier téléchargé refusé : signature de l'éditeur absente ou invalide" }
    for (`$try = 0; `$try -lt 3; `$try++) {
        Wait-Msi
        `$p = Start-Process msiexec.exe -ArgumentList "/i ```"`$f```" /qn /norestart" -Wait -PassThru
        if (`$p.ExitCode -ne 1618) { break }
        Start-Sleep -Seconds 5
    }
    Remove-Item -LiteralPath `$f -Force -ErrorAction SilentlyContinue
    `$r = 'direct:' + `$p.ExitCode
}
"@ } else { '' }
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = 'XPhare · $($label -replace "'", "''")'
Write-Host '1/1  Téléchargement et installation de $($label -replace "'", "''")…'
$WingetScript
# Installations en parallèle : Windows Installer n'en accepte qu'une à la fois. Attente qu'il soit libre (30 min max).
function Wait-Msi { for (`$i = 0; `$i -lt 360; `$i++) { try { ([Threading.Mutex]::OpenExisting('Global\_MSIExecute')).Dispose(); if (-not `$i) { Write-Host 'Windows Installer occupé par une autre installation : attente…' }; Start-Sleep -Seconds 5 } catch { return } } }
`$r = 'absent'
if (`$wg) {
    # Dépôt winget seul : sans --source, winget interroge aussi le Microsoft Store, dont le certificat est épinglé ;
    # une inspection SSL (pare-feu, proxy) ou un winget ancien fait alors tout échouer (0x8A15005E).
    `$common = @('--id', $(ConvertTo-PsLiteral $Id), '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    # Installation occupée par une autre (0x8A150102, code 1618) : attente puis nouvel essai, 3 fois au plus.
    for (`$try = 0; `$try -lt 3; `$try++) {
        Wait-Msi
        & `$wg install @common --scope machine | ForEach-Object { XLine `$_ }; `$c = `$LASTEXITCODE; `$how = 'install'
        # Pas d'installateur « pour tous les comptes » (0x8A150010) : installation standard.
        if (`$c -eq -1978335216) { Wait-Msi; & `$wg install @common | ForEach-Object { XLine `$_ }; `$c = `$LASTEXITCODE }
        # Déjà installé (0x8A150061) : mise à jour.
        if (`$c -eq -1978335135) { Wait-Msi; & `$wg upgrade @common | ForEach-Object { XLine `$_ }; `$c = `$LASTEXITCODE; `$how = 'upgrade' }
        if (`$c -ne -1978334974) { break }
        Start-Sleep -Seconds 5
    }
    `$r = "`${how}:`$c"
    # winget en échec (certificat, dépôt injoignable…) : téléchargement direct chez l'éditeur quand il existe.
    if (`$c -notin 0, -1978335189, -1978335135, -1978334967 -and `$c -ne -1978335212) {
        Write-Host "winget en échec (code `$('0x{0:X8}' -f `$c)) : essai par téléchargement direct." -ForegroundColor Yellow
        `$wingetFail = `$r; `$wg = `$null
    }
}
$direct
if (`$wingetFail -and `$r -notlike 'direct:*') { `$r = `$wingetFail }
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value `$r -Encoding UTF8
"@ -Follow -Plan 'Téléchargement et installation'
    $r = "$(Read-ResultFile $result)".Trim()
    if ($code -ne 0 -or -not $r) { throw "$label non installé$(if ($script:ElevatedError) { " : $($script:ElevatedError)" } else { " (code $code)" })" }
    if ($r -eq 'absent') { throw "winget absent sur ce poste : mettre à jour « Programme d'installation d'application » depuis le Microsoft Store, puis relancer" }
    $how, $c = $r.Split(':', 2)
    if ($how -eq 'direct') {
        if ($c -in '0', '3010') { return "Installé (dernière version, téléchargement direct)$(if ($c -eq '3010') { ' · redémarrage requis' })" }
        throw "Échec de l'installation de $label (code $c)"
    }
    switch (ConvertTo-HexCode $c) {
        '0x00000000' { if ($how -eq 'upgrade') { 'Mis à jour (dernière version)' } else { 'Installé (dernière version)' } }
        '0x8A15002B' { 'Déjà à jour : dernière version installée' }
        '0x8A150061' { 'Déjà installé' }
        '0x8A150109' { 'Installé (redémarrage requis pour terminer)' }
        '0x8A150014' { throw "Identifiant winget introuvable : $Id (vérifier la ligne du catalogue)" }
        '0x8A150102' { throw "Windows Installer resté occupé par une autre installation : relancer $label" }
        '0x8A15005E' { throw "winget : certificat du serveur refusé (inspection SSL d'un pare-feu ou proxy, ou winget trop ancien) : mettre à jour « Programme d'installation d'application » depuis le Microsoft Store, ou essayer sur un autre réseau" }
        default      { throw "winget : échec de l'installation de $label (code $(ConvertTo-HexCode $c)$(if ($script:ElevatedDetail) { ", détail : $($script:ElevatedDetail)" }))" }
    }
}

# Choix au lancement : abonnement, applications, retrait des Office préinstallés.
function Get-OfficeChoice {
    # Abonnement coché d'après l'Office déjà installé : jamais remplacé (ni retiré) par erreur.
    $installed = @(Get-OfficeC2RProducts)
    $ent = $installed -contains 'O365ProPlusRetail' -and $installed -notcontains 'O365BusinessRetail'
    $editions = @(
        [pscustomobject]@{ Key = 'Business'; Label = 'Microsoft 365 Business Standard / Premium'; Detail = "Microsoft 365 Apps for business$(if ($installed -contains 'O365BusinessRetail') { ' · installé' })"; Checked = -not $ent; Enabled = $true }
        [pscustomobject]@{ Key = 'Enterprise'; Label = 'Microsoft 365 E3 / E5 (Entreprise)'; Detail = "Microsoft 365 Apps for enterprise$(if ($installed -contains 'O365ProPlusRetail') { ' · installé' })"; Checked = $ent; Enabled = $true }
    )
    $apps = @(foreach ($k in $OfficeApps.Keys) { [pscustomobject]@{ Key = $k; Label = $OfficeApps[$k]; Detail = ''; Checked = ($OfficeAppsOff -notcontains $k); Enabled = $true } })
    $options = @([pscustomobject]@{ Key = 'RemoveOthers'; Label = 'Retirer les Office préinstallés'; Checked = $true; Enabled = $true
        Detail = $(if ($installed.Count) { "présents : $($installed -join ', ') · gardés si Visio ou Project est installé" } else { 'aucun sur ce poste' }) })
    $r = Show-ChoiceDialog 'Microsoft 365' 'Dernière version, en français, 64 bits, mises à jour automatiques. Le client active Office en se connectant avec son compte Microsoft 365.' @(
        @{ Header = 'Abonnement du client'; Choices = $editions; Single = $true }
        @{ Header = 'Applications'; Choices = $apps }
        @{ Header = 'Options'; Choices = $options })
    if (-not $r) { return $null }
    $chosen = @($OfficeApps.Keys | Where-Object { $r[$_] })
    if (-not $chosen.Count) { [void](Show-XMessage 'Aucune application Office cochée : Microsoft 365 ne sera pas installé.' 'XPhare · Microsoft 365' 'OK' 'Warning'); return $null }
    @{ Edition = $(if ($r.Enterprise) { 'Enterprise' } else { 'Business' }); Apps = $chosen; RemoveOthers = [bool]$r.RemoveOthers }
}

# Office Deployment Tool : téléchargé chez Microsoft (signature vérifiée), dans le dossier réservé aux administrateurs.
function Install-Microsoft365($Prep) {
    if (-not $Prep) { $Prep = @{ Edition = 'Business'; Apps = @($OfficeApps.Keys | Where-Object { $OfficeAppsOff -notcontains $_ }); RemoveOthers = $true } }
    $product = if ($Prep.Edition -eq 'Enterprise') { 'O365ProPlusRetail' } else { 'O365BusinessRetail' }
    $exclude = @($OfficeApps.Keys | Where-Object { $Prep.Apps -notcontains $_ }) + 'Groove', 'Lync', 'Bing', 'Teams', 'Publisher'
    $xml = @"
<Configuration>
  <Add OfficeClientEdition="64" Channel="Current">
    <Product ID="$product">
      <Language ID="fr-fr" />
$(($exclude | ForEach-Object { "      <ExcludeApp ID=`"$_`" />" }) -join "`r`n")
    </Product>
  </Add>
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
  <Updates Enabled="TRUE" Channel="Current" />
$(if ($Prep.RemoveOthers) { "  <RemoveMSI />`r`n" })  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@
    $result = Get-ResultFile 'Office'
    Write-Log "  Téléchargement et installation de Microsoft 365 (10 à 30 minutes, suivi dans « En cours »)…"
    $code = Invoke-Elevated @"
`$Host.UI.RawUI.WindowTitle = 'XPhare · Microsoft 365'
$AdminDirScript
`$dir = Join-Path `$adm 'Office'
New-Item -ItemType Directory -Path `$dir -Force | Out-Null
`$setup = Join-Path `$dir 'setup.exe'
Write-Host ''; Write-Host '1/3  Outil de déploiement Office (Microsoft)' -ForegroundColor Yellow
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -Uri $(ConvertTo-PsLiteral $OfficeSetupUrl) -OutFile `$setup -UseBasicParsing
`$sig = Get-AuthenticodeSignature -LiteralPath `$setup
if (`$sig.Status -ne 'Valid' -or `$sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { Remove-Item -LiteralPath `$setup -Force; throw "Outil Office refusé : signature Microsoft absente ou invalide" }
Set-Content -LiteralPath (Join-Path `$dir 'config.xml') -Value $(ConvertTo-PsLiteral $xml) -Encoding UTF8
Write-Host ''; Write-Host 'Téléchargement de Microsoft 365 (avant de retirer quoi que ce soit)' -ForegroundColor Yellow
`$p = Start-Process `$setup -ArgumentList '/download config.xml' -WorkingDirectory `$dir -Wait -PassThru
if (`$p.ExitCode -ne 0) { throw "téléchargement de Microsoft 365 impossible (code `$(`$p.ExitCode)) : rien n'a été retiré" }
`$rm = ''
`$ids = @("`$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue).ProductReleaseIds)".Split(',') | Where-Object { `$_ })
`$others = @(`$ids | Where-Object { `$_ -ne '$product' })
if ($(if ($Prep.RemoveOthers) { '$true' } else { '$false' }) -and `$others.Count) {
    if (`$ids -match '^(Visio|Project)') { `$rm = 'garde:' + (`$others -join ', ') }
    else {
        Write-Host ''; Write-Host "2/3  Retrait des Office préinstallés : `$(`$others -join ', ')" -ForegroundColor Yellow
        Set-Content -LiteralPath (Join-Path `$dir 'retrait.xml') -Value '<Configuration><Remove All="TRUE" /><Display Level="None" AcceptEULA="TRUE" /></Configuration>' -Encoding UTF8
        `$p = Start-Process `$setup -ArgumentList '/configure retrait.xml' -WorkingDirectory `$dir -Wait -PassThru
        `$rm = if (`$p.ExitCode -eq 0) { 'retire:' + (`$others -join ', ') } else { 'echec:' + `$p.ExitCode }
    }
}
Write-Host ''; Write-Host '3/3  Installation de Microsoft 365 (10 à 30 minutes)' -ForegroundColor Yellow
`$p = Start-Process `$setup -ArgumentList '/configure config.xml' -WorkingDirectory `$dir -Wait -PassThru
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value "`$(`$p.ExitCode)|`$rm" -Encoding UTF8
"@ -Follow -Plan 'Outil de déploiement Office', 'Retrait des Office préinstallés', 'Téléchargement et installation'
    $r = "$(Read-ResultFile $result)".Trim()
    if ($code -ne 0 -or -not $r) { throw "Microsoft 365 non installé$(if ($script:ElevatedError) { " : $($script:ElevatedError)" } else { " (code $code)" })" }
    $c, $rm = $r.Split('|', 2)
    $notes = @()
    if ($rm -like 'retire:*') { $notes += "retiré : $($rm.Substring(7))" }
    if ($rm -like 'garde:*') { $notes += "Office préinstallés gardés (Visio ou Project présent) : $($rm.Substring(6))"; Write-Log "  Office préinstallés non retirés : Visio ou Project est installé" 'WARN' }
    if ($rm -like 'echec:*') { $notes += "retrait des Office préinstallés en échec (code $($rm.Substring(6)))"; Write-Log "  Retrait des Office préinstallés en échec (code $($rm.Substring(6)))" 'WARN' }
    if ($c -ne '0') { throw "Échec de l'installation de Microsoft 365 (code $c)$(if ($notes.Count) { ' · ' + ($notes -join ' · ') })" }
    $ed = if ($Prep.Edition -eq 'Enterprise') { 'Entreprise' } else { 'Business' }
    "Microsoft 365 $ed installé (français, 64 bits) : $(@($Prep.Apps | ForEach-Object { $OfficeApps[$_] }) -join ', ')$(if ($notes.Count) { ' · ' + ($notes -join ' · ') }) · activation à la connexion du client"
}
#endregion
