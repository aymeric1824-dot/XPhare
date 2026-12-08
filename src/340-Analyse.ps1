#region Analyse
function New-FolderNode([string]$Path, $Parent) {
    $node = [pscustomobject]@{
        Path      = $Path
        Name      = Split-Path -Leaf $Path
        Parent    = $Parent
        Children  = New-Object System.Collections.ArrayList
        Items     = New-Object System.Collections.ArrayList
        Total     = 0
        Selected  = 0
        TreeItem  = $null
        Mark      = $null
        CountText = $null
        CountBox  = $null
    }
    $script:Folders[$Path] = $node
    if ($Parent) { [void]$Parent.Children.Add($node) }
    $node
}

# Dossiers « Préparation POSTE… » à la racine du disque de l'outil (ex. D:\Préparation POSTE DUPONT à côté de
# D:\Utilitaires) et à la racine des clés de l'outil branchées (outil lancé depuis C:\Utilitaires, clé branchée) :
# proposés comme le dossier de l'outil, chacun avec sa propre entrée dans l'arborescence. Outil lui-même à la racine
# du disque : ceux de ce disque sont déjà dedans. Même nom sur le poste et sur la clé : celui du disque de l'outil
# seul (les paniers enregistrés retrouvent les éléments par le nom du dossier, pas par la lettre du disque).
$ExtraRootPattern = 'Préparation POSTE*'
function Get-ExtraRoots {
    $own = [IO.Path]::GetPathRoot($RootPath)
    $drives = @(if ($own -and $own.TrimEnd('\') -ne $Root) { $own }) + @(Get-KeyToolDirs | ForEach-Object { [IO.Path]::GetPathRoot($_) })
    $seen = @{}
    foreach ($drv in $drives | Where-Object { $_ } | Select-Object -Unique) {
        foreach ($x in @(Get-ChildItem -LiteralPath $drv -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $ExtraRootPattern -and $_.FullName.TrimEnd('\') -ne $Root } | Sort-Object Name)) {
            if ($seen.ContainsKey($x.Name)) { continue }
            $seen[$x.Name] = 1
            $x.FullName.TrimEnd('\')
        }
    }
}

# Dossier de base d'un chemin : celui de l'outil, ou le dossier « Préparation POSTE » qui le contient.
function Get-InventoryBase([string]$Path) {
    $Path = $Path.TrimEnd('\')
    if ($Path -eq $Root -or $Path.StartsWith("$Root\", 'OrdinalIgnoreCase')) { return $Root }
    foreach ($x in @($script:ExtraRoots)) { if ($Path -eq $x -or $Path.StartsWith("$x\", 'OrdinalIgnoreCase')) { return $x } }
    $Root
}

function Get-FolderNode([string]$Path) {
    # « D:\ » (racine d'un lecteur) = « D: » ; un chemin hors des dossiers analysés est rattaché à la racine.
    $Path = $Path.TrimEnd('\')
    if ($script:Folders.ContainsKey($Path)) { return $script:Folders[$Path] }
    $base = Get-InventoryBase $Path
    if (-not $Path.StartsWith("$base\", 'OrdinalIgnoreCase')) { return $script:RootNode }
    $parent = Get-FolderNode (Split-Path -Parent $Path)
    New-FolderNode $Path $parent
}

function Get-RelativePath([string]$Path, [string]$Base) {
    if ($Path.StartsWith("$Base\", 'OrdinalIgnoreCase')) { return $Path.Substring($Base.Length + 1) }
    ''
}

# Seuls les dossiers de premier niveau sont séparés : un élément est rattaché au dossier
# de premier niveau qui le contient, son sous-dossier d'origine est gardé dans SubPath.
function Add-InventoryItem($Type, $Name, $Path, $Desc, $Location, $SubFrom) {
    if (-not $SubFrom) { $SubFrom = $Location }
    $base = Get-InventoryBase $Location
    $rel = Get-RelativePath $Location $base
    $top = if ($rel) { Join-Path $base $rel.Split('\')[0] } else { $base }
    $node = Get-FolderNode $top
    $sub = (Get-RelativePath $SubFrom $top) -replace '\\', ' › '
    if ($sub) { $Desc = "$sub · $Desc" }
    New-InventoryItem $Type $Name $Path $Desc $node $sub
}

function New-InventoryItem($Type, $Name, $Path, $Desc, $Node, $Sub) {
    $where = (@(Get-NodeChain $Node | ForEach-Object Name) + @($Sub | Where-Object { $_ })) -join '  ›  '
    $item = [pscustomobject]@{
        Type = $Type; Phase = $Types[$Type].Phase; Name = $Name; Path = $Path; Desc = $Desc; SubPath = $Sub; Where = $where
        Folder = $Node; Selected = $false; State = 'Pret'; Order = 0; StatusText = $null; StatusBox = $null; Installed = $null; InstalledInfo = $null; Result = $null; RetryButton = $null
        StartedAt = $null; Before = $null   # début de l'exécution (durée sur la fiche) ; programmes installés avant (vérification)
        Follow = $null; FollowLast = $null; FollowCard = $null   # panneau « En cours » : avancement, dernier message, carte
    }
    [void]$Node.Items.Add($item)
    [void]$script:Items.Add($item)
    for ($n = $Node; $n; $n = $n.Parent) { $n.Total++ }
    $item
}

function Test-UnderFolder([string]$Path, [string[]]$Folders) {
    foreach ($d in $Folders) { if ($Path -eq $d -or $Path.StartsWith("$d\", 'OrdinalIgnoreCase')) { return $true } }
    $false
}

function Test-DriverInf([string]$Path) {
    try { [IO.File]::ReadAllText($Path) -match '(?im)^\s*ClassGuid\s*=' } catch { $false }
}

function Get-BookmarkCount([string]$Path) {
    # Fichier verrouillé ou illisible : ignoré, l'inventaire continue.
    $html = try { [IO.File]::ReadAllText($Path) } catch { return -1 }
    if ($html -notmatch 'NETSCAPE-Bookmark-file') { return -1 }
    ([regex]::Matches($html, '(?i)<A\s')).Count
}

function Get-ShortcutDesc($File) {
    if ($File.Extension -eq '.lnk') { return 'Raccourci Windows' }
    $url = Get-Content -LiteralPath $File.FullName | Where-Object { $_ -match '^URL=' } | Select-Object -First 1
    try { ([uri]($url -replace '^URL=', '')).Host } catch { 'Raccourci internet' }
}

# Ordre de l'arborescence : dossiers par nom, éléments par phase, sous-dossier puis nom.
function Set-TreeOrder($Node) {
    $sorted = @($Node.Items | Sort-Object Phase, SubPath, Name)
    $Node.Items.Clear()
    foreach ($i in $sorted) { [void]$Node.Items.Add($i); $script:OrderSeq++; $i.Order = $script:OrderSeq }
    $kids = @($Node.Children | Sort-Object Name)
    $Node.Children.Clear()
    foreach ($k in $kids) { [void]$Node.Children.Add($k); Set-TreeOrder $k }
}

function Get-Inventory {
    $script:Folders = @{}
    $script:Items = New-Object System.Collections.ArrayList
    $script:RootNode = New-FolderNode $Root $null
    if ($RootPath -ne $Root) {
        # Racine d'un lecteur : nom affiché « D: (nom du volume) ».
        $label = "$((Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Root'" -ErrorAction SilentlyContinue).VolumeName)".Trim()
        $script:RootNode.Name = if ($label) { "$Root ($label)" } else { $Root }
    }
    # Dossiers « Préparation POSTE » de la racine du disque : leur propre entrée, analysés comme le dossier de l'outil.
    $script:ExtraRoots = @(Get-ExtraRoots)
    $script:ExtraRootNodes = @(foreach ($x in $script:ExtraRoots) { New-FolderNode $x $null })
    $files = @(Get-ChildItem -LiteralPath $RootPath -File -Recurse -ErrorAction SilentlyContinue) +
             @(foreach ($x in $script:ExtraRoots) { Get-ChildItem -LiteralPath $x -File -Recurse -ErrorAction SilentlyContinue })
    # Dossiers de développement de l'outil (sources, tests, sauvegardes) : marqués par un fichier .xphare-dev, jamais proposés.
    $devDirs = @($files | Where-Object Name -eq '.xphare-dev' | ForEach-Object { $_.DirectoryName + '\' })
    if ($devDirs) { $files = @($files | Where-Object { $f = $_.FullName; -not ($devDirs | Where-Object { $f.StartsWith($_, 'OrdinalIgnoreCase') }) }) }

    # Dossiers de pilotes : le plus haut dossier contenant un vrai .inf de pilote (avec ClassGuid),
    # traité comme un seul élément. autorun.inf et les .inf d'installation sont ignorés.
    $driverInfs = @($files | Where-Object { $_.Extension -eq '.inf' -and $_.Name -ne 'autorun.inf' -and (Test-DriverInf $_.FullName) })
    $drivers = New-Object System.Collections.ArrayList
    foreach ($d in @($driverInfs | ForEach-Object DirectoryName | Sort-Object -Unique | Sort-Object Length)) {
        if (-not (Test-UnderFolder $d $drivers)) { [void]$drivers.Add($d) }
    }
    foreach ($d in $drivers) {
        $inf = @($driverInfs | Where-Object { Test-UnderFolder $_.DirectoryName @($d) }).Count
        [void](Add-InventoryItem 'Driver' (Split-Path -Leaf $d) $d "$inf fichier(s) .inf" $d (Split-Path -Parent $d))
    }

    # Les installateurs, scripts et raccourcis d'un dossier de pilotes restent proposés.
    foreach ($f in $files) {
        switch ($f.Extension.ToLower()) {
            { $_ -in '.exe', '.msi' } {
                # HP Image Assistant : outil de « Mises à jour du constructeur », pas un logiciel à installer.
                if ($f.Name -like 'hp-hpia-*.exe') { continue }
                [void](Add-InventoryItem 'Setup' $f.BaseName $f.FullName ('{0} · {1:N1} Mo' -f $f.Extension.TrimStart('.').ToUpper(), ($f.Length / 1MB)) $f.DirectoryName)
            }
            { $_ -in '.ps1', '.cmd', '.bat' } {
                if ($f.Name -in $LegacyToolFiles[0..1]) {
                    # Ancienne version de l'outil (avant XPhare) restée sur la clé : jamais proposée comme script.
                    Write-Log "Ancienne version de l'outil dans le dossier : $($f.Name), à supprimer (remplacée par XPhare)" 'WARN'
                }
                elseif ($f.Name -in $RdsScriptName, $LegacyToolFiles[2]) {
                    # Ancienne analyse RDS séparée : intégrée à l'outil (boutons des vues Poste et Serveur), jamais proposée.
                    Write-Log "Fichier devenu inutile dans le dossier : $($f.Name), à supprimer (l'analyse Bureau à distance est intégrée à XPhare)" 'WARN'
                }
                elseif ($SelfFiles -notcontains $f.FullName) {
                    [void](Add-InventoryItem 'Script' $f.BaseName $f.FullName ('{0} · {1:N1} Ko' -f $f.Extension.TrimStart('.').ToUpper(), ($f.Length / 1KB)) $f.DirectoryName)
                }
            }
            { $_ -in '.url', '.lnk' } {
                [void](Add-InventoryItem 'Shortcut' $f.BaseName $f.FullName (Get-ShortcutDesc $f) $f.DirectoryName)
            }
            { $_ -in '.html', '.htm' } {
                $n = Get-BookmarkCount $f.FullName
                if ($n -ge 0) { [void](Add-InventoryItem 'Bookmarks' $f.BaseName $f.FullName "$n favori(s) · $($f.Name)" $f.DirectoryName) }
            }
        }
    }
    # Raccourcis homonymes : « Lien (A).url », « Lien (B).url » pour ne pas s'écraser sur le bureau.
    $script:ShortcutNames = @{}
    foreach ($g in @($script:Items | Where-Object Type -eq 'Shortcut' | Group-Object { Split-Path -Leaf $_.Path } | Where-Object Count -gt 1)) {
        foreach ($it in $g.Group) {
            $file = Get-Item -LiteralPath $it.Path
            $suffix = Split-Path -Leaf $file.DirectoryName
            $script:ShortcutNames[$it.Path] = "$($file.BaseName) ($suffix)$($file.Extension)"
            $it.Name = "$($file.BaseName) ($suffix)"
        }
    }

    $script:OrderSeq = 0
    Set-TreeOrder $script:RootNode
    foreach ($n in $script:ExtraRootNodes) { Set-TreeOrder $n }

    # Actions Windows intégrées : dossier virtuel, dans l'ordre de $SystemActions.
    $script:SystemNode = New-FolderNode '::system' $null
    $script:SystemNode.Name = 'Configuration Windows'
    foreach ($id in $SystemActions.Keys) {
        $script:OrderSeq++
        $it = New-InventoryItem 'System' $SystemActions[$id].Name $id $SystemActions[$id].Desc $script:SystemNode $SystemActions[$id].Group
        $it.Order = $script:OrderSeq
    }
    # Logiciels téléchargés depuis Internet : dossier virtuel, dans l'ordre de $WebApps.
    $script:WebNode = New-FolderNode '::web' $null
    $script:WebNode.Name = 'Logiciels Internet'
    foreach ($id in $WebApps.Keys) {
        $script:OrderSeq++
        $desc = if ($id -eq 'Microsoft365') { 'Outil de déploiement Microsoft · dernière version, français, 64 bits' } else { "winget · $id · dernière version" }
        $it = New-InventoryItem 'Web' $WebApps[$id][0] $id $desc $script:WebNode $null
        $it.Order = $script:OrderSeq
    }
    # Premier lancement : détection faite juste après l'affichage de la fenêtre (Complete-DeferredStartup).
    if (-not $script:DeferInstalled) { Update-InstalledState }
}

function Get-NodeChain($Node) {
    $chain = @()
    for ($n = $Node; $n; $n = $n.Parent) { $chain = , $n + $chain }
    $chain
}

# La virgule garde un tableau même avec un seul élément (sinon .Count est vide en PowerShell 5.1).
# Ordre d'exécution : automatique (phase puis arborescence), ou celui choisi dans le panier par glisser-déposer.
# Un élément coché après coup est inséré à sa place automatique parmi l'ordre choisi.
$script:ManualOrder = $null
