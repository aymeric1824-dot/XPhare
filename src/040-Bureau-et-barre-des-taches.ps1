#region Bureau et barre des tâches
# Valeur DWORD du compte actuel, puis prévient l'Explorateur pour un effet immédiat.
function Set-UserDword([string]$Key, [string]$Name, [int]$Value) {
    if (-not (Test-Path $Key)) { New-Item -Path $Key -Force -ErrorAction Stop | Out-Null }   # uniquement si absente : -Force écraserait la clé
    Set-ItemProperty -Path $Key -Name $Name -Value $Value -Type DWord -ErrorAction Stop
    Update-Shell
}

function Update-Shell {
    if (-not ('XPhare.Shell' -as [type])) {
        Add-Type -Namespace XPhare -Name Shell -MemberDefinition @'
[DllImport("shell32.dll")] public static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);
'@
    }
    [XPhare.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)   # rafraîchit le bureau
    $r = [UIntPtr]::Zero
    [void][XPhare.Shell]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'TraySettings', 2, 3000, [ref]$r)   # barre des tâches
}

function Get-StartMenuLink([string]$Name) {
    foreach ($d in "$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs") {
        $l = Get-ChildItem -LiteralPath $d -Filter $Name -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($l) { return $l.FullName }
    }
}

function Get-LinkPinXml([string]$Path) { "<taskbar:DesktopApp DesktopApplicationLinkPath=`"$([Security.SecurityElement]::Escape($Path))`"/>" }

# Copie durable d'une épingle existante : Windows supprime l'original quand le modèle remplace les épingles.
function Save-PinnedLink($File) {
    $dir = Join-Path $env:LOCALAPPDATA 'XPhare\Epingles'
    New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue | Out-Null
    $dst = Join-Path $dir $File.Name
    Copy-Item -LiteralPath $File.FullName -Destination $dst -Force -ErrorAction Stop
    $dst
}

# Applications de la barre des tâches : catalogue $TaskbarApps + autres épingles du compte (raccourcis et Store).
# Xml = élément d'épingle ($null si non installée) ; Pinned = épinglée actuellement.
function Get-TaskbarState {
    $pinDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    # Les applications du Store épinglées n'ont pas de raccourci : leur identifiant figure dans Taskband\Favorites.
    $favorites = try { [Text.Encoding]::Unicode.GetString((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' -ErrorAction Stop).Favorites) } catch { '' }
    $wsh = New-Object -ComObject WScript.Shell
    $links = @(Get-ChildItem -LiteralPath $pinDir -Filter *.lnk -File -ErrorAction SilentlyContinue | ForEach-Object {
        $target = try { $wsh.CreateShortcut($_.FullName).TargetPath } catch { '' }
        [pscustomobject]@{ File = $_; Exe = $(if ($target) { (Split-Path -Leaf $target).ToLower() } else { '' }) }
    })
    $used = New-Object 'System.Collections.Generic.HashSet[string]'
    $apps = New-Object System.Collections.ArrayList
    foreach ($name in $TaskbarApps.Keys) {
        $def = $TaskbarApps[$name]
        $xml = $null
        if ($name -eq 'Explorateur') { $xml = '<taskbar:DesktopApp DesktopApplicationID="Microsoft.Windows.Explorer"/>' }
        foreach ($l in @($def.Lnk | Where-Object { $_ })) { if (-not $xml) { $p = Get-StartMenuLink $l; if ($p) { $xml = Get-LinkPinXml $p } } }
        if (-not $xml -and $def.Uwa -and (Get-AppxPackage -Name $def.Uwa[0] -ErrorAction SilentlyContinue)) { $xml = "<taskbar:UWA AppUserModelID=`"$($def.Uwa[1])`"/>" }
        $link = $links | Where-Object { ($def.Exe -and $_.Exe -eq $def.Exe) -or ($name -eq 'Explorateur' -and $_.File.BaseName -match 'Explor') } | Select-Object -First 1
        if ($link) {
            [void]$used.Add($link.File.FullName)
            if (-not $xml) { $xml = Get-LinkPinXml (Save-PinnedLink $link.File) }
        }
        $pinned = [bool]$link -or [bool]($def.Uwa -and $favorites.Contains($def.Uwa[0]))
        [void]$apps.Add([pscustomobject]@{ Key = $name; Label = $name; Xml = $xml; Pinned = $pinned })
    }
    # Autres raccourcis épinglés (logiciels métier…) : proposés pour être gardés ou retirés.
    foreach ($l in $links | Where-Object { -not $used.Contains($_.File.FullName) }) {
        [void]$apps.Add([pscustomobject]@{ Key = "lnk:$($l.File.Name)"; Label = $l.File.BaseName; Xml = (Get-LinkPinXml (Save-PinnedLink $l.File)); Pinned = $true })
    }
    # Autres applications du Store épinglées (Photos, WhatsApp…), sinon retirées sans avoir été proposées.
    $known = @($TaskbarApps.Values | Where-Object { $_.Uwa } | ForEach-Object { $_.Uwa[1] })
    $extra = @([regex]::Matches($favorites, '[A-Za-z0-9][A-Za-z0-9.\-]*_[a-z0-9]{13}![A-Za-z0-9.\-_]+') | ForEach-Object Value | Sort-Object -Unique | Where-Object { $known -notcontains $_ })
    if ($extra.Count) {
        $packages = @(Get-AppxPackage -ErrorAction SilentlyContinue)
        foreach ($aumid in $extra) {
            $family = $aumid.Split('!')[0]
            $pkg = $packages | Where-Object PackageFamilyName -eq $family | Select-Object -First 1
            $label = try { "$((Get-AppxPackageManifest $pkg -ErrorAction Stop).Package.Properties.DisplayName)" } catch { '' }
            if (-not $label -or $label -like 'ms-resource:*') { $label = if ($pkg) { $pkg.Name -replace '^[^.]+\.', '' } else { $family.Split('_')[0] } }
            $xml = if ($pkg) { "<taskbar:UWA AppUserModelID=`"$([Security.SecurityElement]::Escape($aumid))`"/>" }
            [void]$apps.Add([pscustomobject]@{ Key = "uwa:$aumid"; Label = $label; Xml = $xml; Pinned = $true })
        }
    }
    , $apps
}

# Choix de la barre des tâches, demandés au lancement du panier : épingles (ajout et retrait), boutons, alignement.
function Get-TaskbarChoice {
    if (-not (Confirm-OtherAccount 'Gérer la barre des tâches')) { return $null }
    $apps = Get-TaskbarState
    $search = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -ErrorAction SilentlyContinue).SearchboxTaskbarMode
    $adv = Get-ItemProperty $ExplorerAdv -ErrorAction SilentlyContinue
    $was = @{ SearchIcon = $search -eq 1; TaskView = $adv.ShowTaskViewButton -ne 0; AlignLeft = $adv.TaskbarAl -eq 0 }
    $pinChoices = foreach ($a in $apps) {
        $detail = if (-not $a.Xml) { "pas encore installée : épinglée si elle l'est au moment de cette étape" } elseif ($a.Pinned) { 'épinglée actuellement' } else { '' }
        [pscustomobject]@{ Key = $a.Key; Label = $a.Label; Detail = $detail; Checked = ($TaskbarPins -contains $a.Key); Enabled = $true }
    }
    $toggles = @(
        [pscustomobject]@{ Key = 'SearchIcon'; Label = 'Recherche : icône seule'; Detail = 'sinon grande zone de recherche'; Checked = $TaskbarDefaults.SearchIcon; Enabled = $true }
        [pscustomobject]@{ Key = 'TaskView'; Label = 'Bouton « Vue des tâches »'; Detail = 'bureaux virtuels'; Checked = $TaskbarDefaults.TaskView; Enabled = $true }
    )
    if ([Environment]::OSVersion.Version.Build -ge 22000) {
        $toggles += [pscustomobject]@{ Key = 'AlignLeft'; Label = 'Aligner à gauche'; Detail = 'menu Démarrer à gauche'; Checked = $TaskbarDefaults.AlignLeft; Enabled = $true }
    }
    $toggles += [pscustomobject]@{ Key = 'Reorder'; Label = "Réappliquer l'ordre des épingles"; Detail = "même sans ajout ni retrait (redémarre l'Explorateur)"; Checked = $false; Enabled = $true }
    $r = Show-ChoiceDialog 'Barre des tâches' "Cochée = épinglée (dans cet ordre), décochée = retirée. Compte $env:USERNAME. Appliqué en fin de panier." @(
        @{ Header = 'Applications'; Choices = @($pinChoices) }
        @{ Header = 'Boutons et alignement'; Choices = $toggles })
    if (-not $r) { return $null }
    @{ Choices = $r; Was = $was }
}

# Applique les choix : l'état est relu, pour épingler les logiciels installés entre-temps par le panier.
function Set-TaskbarConfig($Prep) {
    $searchKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'
    $r = $Prep.Choices
    $was = $Prep.Was
    $done = @()
    if ($r.SearchIcon -ne $was.SearchIcon) { Set-UserDword $searchKey 'SearchboxTaskbarMode' $(if ($r.SearchIcon) { 1 } else { 2 }); $done += $(if ($r.SearchIcon) { 'recherche en icône' } else { 'zone de recherche' }) }
    if ($r.TaskView -ne $was.TaskView) { Set-UserDword $ExplorerAdv 'ShowTaskViewButton' $(if ($r.TaskView) { 1 } else { 0 }); $done += $(if ($r.TaskView) { 'Vue des tâches affichée' } else { 'Vue des tâches masquée' }) }
    if ($r.ContainsKey('AlignLeft') -and $r.AlignLeft -ne $was.AlignLeft) { Set-UserDword $ExplorerAdv 'TaskbarAl' $(if ($r.AlignLeft) { 0 } else { 1 }); $done += $(if ($r.AlignLeft) { 'alignée à gauche' } else { 'centrée' }) }

    $apps = Get-TaskbarState
    $wanted = @($apps | Where-Object { $r[$_.Key] })
    foreach ($m in $wanted | Where-Object { -not $_.Xml }) { Write-Log "  $($m.Label) n'est pas installée : non épinglée" 'WARN' }
    $wanted = @($wanted | Where-Object Xml)
    $removed = @($apps | Where-Object { $_.Pinned -and -not $r[$_.Key] } | ForEach-Object Label)
    $added = @($wanted | Where-Object { -not $_.Pinned } | ForEach-Object Label)
    if ($added.Count -or $removed.Count -or $r.Reorder) {
        Set-TaskbarPins $wanted
        if ($added.Count) { $done += "épinglé : $($added -join ', ')" }
        if ($removed.Count) { $done += "retiré : $($removed -join ', ')" }
        if (-not ($added.Count + $removed.Count)) { $done += 'ordre des épingles réappliqué' }
    }
    if (-not $done.Count) { return 'Aucun changement' }
    $text = $done -join ' · '
    $text.Substring(0, 1).ToUpper() + $text.Substring(1)
}

function Get-TaskbarLayoutXml($Apps) {
    $pins = @($Apps | ForEach-Object Xml)
    @"
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"
    xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"
    xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"
    xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
        $($pins -join "`r`n        ")
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
"@
}

# Épingles de la barre des tâches : modèle XML appliqué par la stratégie « Disposition de l'écran de démarrage »
# le temps d'un redémarrage de l'Explorateur, puis la stratégie est retirée (l'utilisateur garde la main).
function Set-TaskbarPins($Apps) {
    $xml = Get-TaskbarLayoutXml $Apps
    $cmdText = @"
$AdminDirScript
`$dst = Join-Path `$adm 'TaskbarLayout.xml'
[IO.File]::WriteAllText(`$dst, @'
$xml
'@, (New-Object Text.UTF8Encoding `$false))
`$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
if (-not (Test-Path `$k)) { New-Item -Path `$k -Force | Out-Null }
# Stratégie toujours retirée, même si le script est interrompu (sinon les épingles seraient réimposées à chaque session).
try {
    Set-ItemProperty `$k StartLayoutFile `$dst -Type ExpandString
    Set-ItemProperty `$k LockedStartLayout 1 -Type DWord
    # Session ouverte seulement : sur un serveur, les bureaux des autres utilisateurs ne sont pas relancés.
    `$me = [Diagnostics.Process]::GetCurrentProcess().SessionId
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { `$_.SessionId -eq `$me } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 15
}
finally { Remove-ItemProperty `$k -Name LockedStartLayout, StartLayoutFile -ErrorAction SilentlyContinue }
"@
    Write-Log '  Application du modèle de barre des tâches (redémarrage de l''Explorateur)…'
    $code = Invoke-Elevated $cmdText
    # L'Explorateur redémarre normalement seul ; sinon on le relance dans la session.
    if (-not (Get-SessionProcess explorer)) { Start-Process explorer.exe }
    if ($code -ne 0) { throw "Échec de l'application du modèle (code $code)" }
}
#endregion

