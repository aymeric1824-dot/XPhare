
function Get-BrowserChoice {
    $choices = @{}
    foreach ($k in $BrowserPolicies.Keys) {
        $b = $BrowserPolicies[$k]
        if (-not $choices.Contains($b.Group)) { $choices[$b.Group] = @() }
        $detail = (@($b.Values | ForEach-Object { $_.Split('|')[1] }) -join ', ')
        $choices[$b.Group] += [pscustomobject]@{ Key = $k; Label = $b.Label; Detail = $detail; Checked = $b.Default; Enabled = $true }
    }
    $both = @(   # pas $home : variable réservée de PowerShell
        [pscustomobject]@{ Key = 'Home'; Label = 'Page d''accueil et de démarrage'; Detail = 'adresse demandée ensuite · proposée, modifiable par l''utilisateur'; Checked = $false; Enabled = $true }
        [pscustomobject]@{ Key = 'EdgeGoogle'; Label = 'Recherche Google dans Edge'; Detail = 'imposée : l''utilisateur ne peut plus la changer'; Checked = $false; Enabled = $true }
    )
    $r = Show-ChoiceDialog 'Edge et Chrome' 'Stratégies pour tous les comptes. Les navigateurs afficheront « Géré par votre organisation ».' @(
        @{ Header = 'Microsoft Edge'; Choices = $choices['Microsoft Edge'] }
        @{ Header = 'Google Chrome'; Choices = $choices['Google Chrome'] }
        @{ Header = 'Les deux navigateurs'; Choices = $both })
    if (-not $r) { return $null }
    $url = $null
    if ($r.Home) {
        Add-Type -AssemblyName Microsoft.VisualBasic
        while ($true) {
            $url = (Show-XInput ('Adresse de la page d''accueil (ex. https://intranet.client.fr) :') ('XPhare · Edge et Chrome') ('https://'))
            if (-not $url) { return $null }
            if ($url -match '^https?://[^\s/]+\.[^\s]+') { break }
            [void](Show-XMessage ("Adresse invalide : $url") ('XPhare · Edge et Chrome') ('OK') ('Warning'))
        }
    }
    @{ Choices = $r; Url = $url }
}

function Set-BrowserPolicies($Prep) {
    $r = $Prep.Choices
    $lines = @('function Set-Pol($k, $n, $v, $t) { if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }; Set-ItemProperty -Path $k -Name $n -Value $v -Type $t }')
    $done = @()
    foreach ($k in $BrowserPolicies.Keys) {
        if (-not $r[$k]) { continue }
        foreach ($v in $BrowserPolicies[$k].Values) {
            $b, $n, $d = $v.Split('|')
            $lines += "Set-Pol $(ConvertTo-PsLiteral $BrowserKeys[$b]) '$n' $d DWord"
        }
        $done += $BrowserPolicies[$k].Label.ToLower()
    }
    if ($Prep.Url) {
        foreach ($b in 'Edge', 'Chrome') {
            $rec = "$($BrowserKeys[$b])\Recommended"
            $lines += "Set-Pol $(ConvertTo-PsLiteral $rec) 'HomepageLocation' $(ConvertTo-PsLiteral $Prep.Url) String"
            $lines += "Set-Pol $(ConvertTo-PsLiteral $rec) 'ShowHomeButton' 1 DWord"
            $lines += "Set-Pol $(ConvertTo-PsLiteral $rec) 'RestoreOnStartup' 4 DWord"
            $lines += "Set-Pol $(ConvertTo-PsLiteral "$rec\RestoreOnStartupURLs") '1' $(ConvertTo-PsLiteral $Prep.Url) String"
        }
        $done += "page d'accueil $($Prep.Url)"
    }
    if ($r.EdgeGoogle) {
        $e = ConvertTo-PsLiteral $BrowserKeys.Edge
        $lines += "Set-Pol $e 'DefaultSearchProviderEnabled' 1 DWord", "Set-Pol $e 'DefaultSearchProviderName' 'Google' String",
                  "Set-Pol $e 'DefaultSearchProviderSearchURL' '{google:baseURL}search?q={searchTerms}' String"
        $done += 'recherche Google dans Edge'
    }
    if (-not $done.Count) { return 'Aucun réglage choisi' }
    $code = Invoke-Elevated ($lines -join "`r`n")
    if ($code -ne 0) { throw "Stratégies des navigateurs : échec$(if ($script:ElevatedError) { " ($($script:ElevatedError))" } else { " (code $code)" })" }
    "$($done.Count) réglage(s) · effet au prochain lancement des navigateurs"
}

# Dossier du profil d'un compte d'après le registre du poste (ProfileList, modifiable par les seuls administrateurs),
# et non d'après ses variables d'environnement. Par défaut : le compte de la session ouverte.
function Get-ProfileRoot([string]$Sid) {
    if (-not $Sid) { $Sid = Get-InteractiveUserSid }
    if (-not $Sid) { $Sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    $p = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid" -ErrorAction SilentlyContinue).ProfileImagePath
    if ($p) { [Environment]::ExpandEnvironmentVariables($p).TrimEnd('\') }
}

# Chemin vidé en administrateur : sous $Under, sans lien (jonction, lien symbolique) sur tout le trajet,
# sinon un lien posé par l'utilisateur ferait supprimer le contenu d'un autre dossier.
function Test-PlainPathUnder([string]$Path, [string]$Under) {
    if (-not $Path -or -not $Under) { return $false }
    $full = try { [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    $base = [IO.Path]::GetFullPath($Under).TrimEnd('\')
    if (-not $full.StartsWith("$base\", 'OrdinalIgnoreCase')) { return $false }
    for ($p = $full; $p.Length -gt $base.Length; $p = Split-Path $p) {
        $i = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if ($i -and ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    }
    $true
}

# Dossier Temp du compte acceptable pour un nettoyage en administrateur : il vient de l'environnement
# de l'utilisateur, qui peut le modifier. Refus d'un dossier système, d'une racine, d'un lien, ou d'un
# dossier hors du profil du compte (le Temp d'un autre compte, par exemple).
function Test-SafeTempPath([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not $item.PSIsContainer) { return $false }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    $full = $item.FullName.TrimEnd('\')
    if (-not (Test-PlainPathUnder $full (Get-ProfileRoot))) { return $false }
    if ($full -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) { return $false }
    if ($full -notmatch '\\(Temp|Tmp)(\\|$)') { return $false }
    foreach ($p in $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $Root) {
        if (-not $p) { continue }
        $p = $p.TrimEnd('\')
        if ($full -eq $p -or $full.StartsWith("$p\", 'OrdinalIgnoreCase')) { return $false }
    }
    $true
}

# Fichiers temporaires de plus d'une heure (ceux des installations en cours sont épargnés).
# Le dossier de travail de l'outil (journaux) n'est jamais touché, même s'il se trouve dans Temp.
function Clear-TempFiles {
    $userTemp = [IO.Path]::GetTempPath().TrimEnd('\')
    # Outil lancé avec un autre compte administrateur : Temp du compte de la session ouverte (celui du client), pas
    # celui de l'administrateur. Même contrôle ensuite (sous son profil, sans lien).
    if ($script:OtherAccount) {
        $prof = Get-ProfileRoot
        $userTemp = if ($prof) { Join-Path $prof 'AppData\Local\Temp' } else { '' }
        Write-Log "  Dossier Temp du compte de la session ($($script:OtherAccount)) : $userTemp"
    }
    $dirs = @("$env:SystemRoot\Temp")
    if (Test-SafeTempPath $userTemp) { $dirs = @($userTemp) + $dirs }
    else { Write-Log "  Dossier Temp du compte ignoré (emplacement inattendu) : $userTemp" 'WARN' }
    # Cache Windows Update : conservé si une mise à jour peut être en cours.
    $wuBusy = @()
    if (@($script:CurrentQueue | Where-Object { $_.Type -eq 'System' -and $_.Path -eq 'Update' }).Count) { $wuBusy += 'Windows Update lancé par le panier' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $wuBusy += 'redémarrage en attente' }
    if (Get-Process TiWorker -ErrorAction SilentlyContinue) { $wuBusy += 'installation Windows en cours' }
    if ($wuBusy.Count) { Write-Log "  Cache Windows Update conservé : $($wuBusy -join ', ')" }
    $result = Get-ResultFile 'Nettoyage'
    $code = Invoke-Elevated @"
`$ErrorActionPreference = 'SilentlyContinue'
`$free = { ([IO.DriveInfo]`$env:SystemDrive).AvailableFreeSpace }
`$before = & `$free
`$limit = (Get-Date).AddHours(-1)
`$keep = $(ConvertTo-PsLiteral $WorkDir)
# Parcours sans suivre les jonctions ni les liens : un dossier Temp est modifiable par tous, un lien vers un autre
# dossier y ferait supprimer, en administrateur, des fichiers hors du dossier Temp.
`$walk = { param(`$p) foreach (`$i in @(Get-ChildItem -LiteralPath `$p -Force)) { if (`$i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }; `$i; if (`$i.PSIsContainer) { & `$walk `$i.FullName } } }
foreach (`$d in @($(($dirs | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ','))) {
    `$all = @(& `$walk `$d)
    `$all | Where-Object { -not `$_.PSIsContainer } | Where-Object { `$_.LastWriteTime -lt `$limit -and -not `$_.FullName.StartsWith("`$keep\", 'OrdinalIgnoreCase') } | Remove-Item -Force
    `$all | Where-Object { `$_.PSIsContainer } | Sort-Object { `$_.FullName.Length } -Descending |
        Where-Object { `$_.LastWriteTime -lt `$limit -and -not `$_.FullName.StartsWith(`$keep, 'OrdinalIgnoreCase') -and -not (Get-ChildItem -LiteralPath `$_.FullName -Force | Select-Object -First 1) } | Remove-Item -Force
}
if (-not `$$([bool]$wuBusy.Count)) {
    # Cache de téléchargement de Windows Update (service arrêté le temps du nettoyage)
    Stop-Service wuauserv, bits -Force
    Remove-Item "`$env:SystemRoot\SoftwareDistribution\Download\*" -Recurse -Force
    Start-Service wuauserv, bits
}
Delete-DeliveryOptimizationCache -Force
Set-Content -LiteralPath $(ConvertTo-PsLiteral $result) -Value ((& `$free) - `$before)
"@
    $freed = "$(Read-ResultFile $result)"
    if ($code -ne 0 -or -not $freed) { throw "Échec du nettoyage (code $code)" }
    '{0:N0} Mo libérés' -f [Math]::Max(0, [double]$freed / 1MB)
}
#endregion

