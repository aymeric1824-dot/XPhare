#region Actions
# Nom du raccourci sur le bureau : suffixé par son sous-dossier si deux raccourcis portent le même nom.
function Get-ShortcutTargetName([string]$Path) {
    if ($script:ShortcutNames -and $script:ShortcutNames.ContainsKey($Path)) { return $script:ShortcutNames[$Path] }
    Split-Path -Leaf $Path
}

function Install-Shortcut([string]$Path) {
    $file = Get-Item -LiteralPath $Path
    $leaf = Get-ShortcutTargetName $Path
    $base = [IO.Path]::GetFileNameWithoutExtension($leaf)
    $where = if ($IsAdmin) { 'le bureau commun' } else { "le bureau de $env:USERNAME" }
    if ($script:OtherAccount -and -not $IsAdmin) { Write-Log "  Attention : bureau du compte $env:USERNAME" 'WARN' }
    if ($file.Extension -eq '.lnk') {
        Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $Desktop $leaf) -Force -ErrorAction Stop
        return "Raccourci « $base » copié sur $where"
    }
    $content = Get-Content -LiteralPath $file.FullName
    $target = $content | Where-Object { $_ -match '^URL=' } | Select-Object -First 1
    if (-not $target) { throw 'Aucune URL dans le fichier .url' }
    $lines = @('[InternetShortcut]', $target)

    # Icône : .ico du même nom, sinon l'unique .ico du dossier, sinon l'icône d'origine si elle existe.
    $icos = @(Get-ChildItem -LiteralPath $file.DirectoryName -Filter *.ico -File)
    $ico = $icos | Where-Object BaseName -eq $file.BaseName | Select-Object -First 1
    if (-not $ico -and $icos.Count -eq 1) { $ico = $icos[0] }
    if (-not $ico) {
        $orig = $content | Where-Object { $_ -match '^IconFile=' } | ForEach-Object { $_ -replace '^IconFile=', '' } |
            Where-Object { Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($orig) { $ico = Get-Item -LiteralPath $orig }
    }
    if ($ico) {
        New-Item -ItemType Directory -Path $IconStore -Force -ErrorAction Stop | Out-Null
        $icoDest = Join-Path $IconStore ($base + '.ico')
        Copy-Item -LiteralPath $ico.FullName -Destination $icoDest -Force -ErrorAction Stop
        $lines += "IconFile=$icoDest", 'IconIndex=0'
    }
    Set-Content -LiteralPath (Join-Path $Desktop $leaf) -Value $lines -Encoding Default -ErrorAction Stop
    if (Test-Path "$env:SystemRoot\System32\ie4uinit.exe") { Start-Process ie4uinit.exe -ArgumentList '-show' -WindowStyle Hidden }
    "Raccourci « $base » créé sur $where"
}

function Read-BookmarksHtml([string]$Path) {
    $html = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $root = @{ Type = 'folder'; Name = ''; Children = New-Object System.Collections.ArrayList }
    $stack = New-Object System.Collections.Stack
    $current = $root
    $pending = $null
    foreach ($m in [regex]::Matches($html, '(?is)<DL>|</DL>|<H3([^>]*)>(.*?)</H3>|<A\s([^>]*)>(.*?)</A>')) {
        $tag = $m.Value.Substring(0, 3).ToUpper()
        if ($tag -eq '<DL') {
            $stack.Push($current)
            if ($pending) { $current = $pending; $pending = $null }
        }
        elseif ($tag -eq '</D') {
            if ($stack.Count) { $current = $stack.Pop() }
        }
        elseif ($tag -eq '<H3') {
            $pending = @{
                Type     = 'folder'
                Name     = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
                Toolbar  = $m.Groups[1].Value -match 'PERSONAL_TOOLBAR_FOLDER="true"'
                Added    = if ($m.Groups[1].Value -match 'ADD_DATE="(\d+)"') { [long]$Matches[1] } else { 0 }
                Children = New-Object System.Collections.ArrayList
            }
            [void]$current.Children.Add($pending)
        }
        else {
            $attrs = $m.Groups[3].Value
            if ($attrs -notmatch 'HREF="([^"]*)"') { continue }
            $href = [Net.WebUtility]::HtmlDecode($Matches[1])
            [void]$current.Children.Add(@{
                Type  = 'url'
                Name  = [Net.WebUtility]::HtmlDecode(($m.Groups[4].Value -replace '<[^>]+>', '')).Trim()
                Url   = $href
                Added = if ($attrs -match 'ADD_DATE="(\d+)"') { [long]$Matches[1] } else { 0 }
            })
        }
    }
    # Le contenu du dossier "Barre de favoris" va directement dans la barre Chrome.
    $items = New-Object System.Collections.ArrayList
    foreach ($n in $root.Children) {
        if ($n.Type -eq 'folder' -and $n.Toolbar) { $items.AddRange($n.Children) } else { [void]$items.Add($n) }
    }
    , $items
}

function Get-ChromeTime([long]$Unix) {
    if (-not $Unix) { $Unix = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
    (($Unix + 11644473600) * 1000000).ToString()
}

function ConvertTo-ChromeNode($Node) {
    $script:BookmarkId++
    $id = "$script:BookmarkId"
    $added = Get-ChromeTime $Node.Added
    if ($Node.Type -eq 'url') {
        return [ordered]@{ date_added = $added; guid = [guid]::NewGuid().ToString(); id = $id; name = $Node.Name; type = 'url'; url = $Node.Url }
    }
    $children = @(foreach ($c in $Node.Children) { ConvertTo-ChromeNode $c })
    [ordered]@{ children = $children; date_added = $added; date_modified = $added; guid = [guid]::NewGuid().ToString(); id = $id; name = $Node.Name; type = 'folder' }
}

function Get-BookmarkStats($Node, $Stats) {
    if ($Node.id) { $n = [long]$Node.id; if ($n -gt $Stats.MaxId) { $Stats.MaxId = $n } }
    if ($Node.url) { [void]$Stats.Urls.Add($Node.url) }
    if ($Node.type -eq 'folder') { [void]$Stats.Folders.Add($Node.name) }
    foreach ($c in @($Node.children)) { if ($c) { Get-BookmarkStats $c $Stats } }
}

function Install-ChromeBookmarks([string]$HtmlPath) {
    # Pas de question en cours de panier (le technicien peut être absent) : fermeture acceptée au lancement,
    # sinon (Chrome ouvert depuis) l'import est reporté et l'élément peut être relancé (Réessayer).
    $chrome = Get-SessionProcess chrome
    if ($chrome) {
        if (-not $script:CloseChromeOk) { throw 'Chrome a été ouvert pendant le panier : favoris non importés, fermer Chrome puis « Réessayer »' }
        Write-Log '  Fermeture de Chrome pour importer les favoris (accepté au lancement).'
        $chrome | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    $items = Read-BookmarksHtml $HtmlPath
    if ($script:OtherAccount) { Write-Log "  Attention : favoris importés pour le compte $env:USERNAME, pas pour $($script:OtherAccount)" 'WARN' }

    # Tous les profils Chrome existants (Default, Profile 1…) ; à défaut le profil par défaut.
    $profiles = @(Get-ChildItem -LiteralPath $ChromeUserData -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } | ForEach-Object FullName)
    if (-not $profiles.Count) { $profiles = @(Join-Path $ChromeUserData 'Default') }
    $report = foreach ($dir in $profiles) {
        $n = Import-BookmarksToProfile $dir $items
        $prefs = Join-Path $dir 'Preferences'
        if ((Test-Path -LiteralPath $prefs) -and ([IO.File]::ReadAllText($prefs) -match '"account_info"\s*:\s*\[\s*\{')) {
            Write-Log "  Profil « $(Split-Path -Leaf $dir) » connecté à un compte Google : la synchronisation peut modifier ces favoris." 'WARN'
        }
        "$(Split-Path -Leaf $dir) : $n"
    }
    if (-not (Test-Path "${env:ProgramFiles}\Google\Chrome\Application\chrome.exe")) { Write-Log '  Chrome ne semble pas installé : les favoris seront présents au premier lancement.' 'WARN' }
    "Favoris ajoutés ($env:USERNAME) · " + ($report -join ' · ')
}

# Fusionne les favoris dans un profil Chrome, sans doublon ; sauvegarde l'ancien fichier. Renvoie le nombre ajouté.
function Import-BookmarksToProfile([string]$ProfileDir, $Items) {
    New-Item -ItemType Directory -Path $ProfileDir -Force -ErrorAction Stop | Out-Null
    $file = Join-Path $ProfileDir 'Bookmarks'
    $now = Get-ChromeTime 0
    $stats = @{ MaxId = 3; Urls = New-Object 'System.Collections.Generic.HashSet[string]'; Folders = New-Object 'System.Collections.Generic.HashSet[string]' }

    if (Test-Path -LiteralPath $file) {
        Copy-Item -LiteralPath $file -Destination "$file.bak_$(Get-Date -Format yyyyMMdd_HHmmss)" -Force -ErrorAction Stop
        $data = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        foreach ($r in $data.roots.PSObject.Properties) { if ($r.Value.type) { Get-BookmarkStats $r.Value $stats } }
        $script:BookmarkId = $stats.MaxId
        # Pas de doublon : URL déjà présente ou dossier du même nom ignorés.
        $new = @(foreach ($n in $Items) {
            if (($n.Type -eq 'url' -and $stats.Urls.Contains($n.Url)) -or ($n.Type -eq 'folder' -and $stats.Folders.Contains($n.Name))) { continue }
            ConvertTo-ChromeNode $n
        })
        $data.roots.bookmark_bar.children = @($data.roots.bookmark_bar.children | Where-Object { $_ }) + $new
        $data.PSObject.Properties.Remove('checksum')
        $added = $new.Count
    }
    else {
        $script:BookmarkId = 3
        $new = @(foreach ($n in $Items) { ConvertTo-ChromeNode $n })
        $data = [ordered]@{
            roots   = [ordered]@{
                bookmark_bar = [ordered]@{ children = $new; date_added = $now; date_modified = $now; guid = '0bc5d13f-2cba-5d74-951f-3f233fe6c908'; id = '1'; name = 'Barre de favoris'; type = 'folder' }
                other        = [ordered]@{ children = @(); date_added = $now; date_modified = '0'; guid = '82b081ec-3dd3-529c-8475-ab6c344590dd'; id = '2'; name = 'Autres favoris'; type = 'folder' }
                synced       = [ordered]@{ children = @(); date_added = $now; date_modified = '0'; guid = '4cf2e351-0e85-532b-bb37-df045d8f8d0f'; id = '3'; name = 'Favoris sur mobile'; type = 'folder' }
            }
            version = 1
        }
        $added = $new.Count
        # Profil neuf : afficher la barre de favoris.
        $prefs = Join-Path $ProfileDir 'Preferences'
        if (-not (Test-Path -LiteralPath $prefs)) {
            [IO.File]::WriteAllText($prefs, '{"bookmark_bar":{"show_on_all_tabs":true}}', (New-Object Text.UTF8Encoding $false))
        }
    }
    Write-StateFile $file ($data | ConvertTo-Json -Depth 50)
    $added
}

function Install-Drivers([string]$Folder) {
    Write-Log '  pnputil /add-driver ... /subdirs /install'
    $code = Start-AndWait 'pnputil.exe' "/add-driver `"$Folder\*.inf`" /subdirs /install" -Hidden -Elevate
    if ($code -notin 0, 259, 3010) { throw "pnputil a retourné le code $code" }
    'Pilotes ajoutés au magasin Windows'
}
#endregion

