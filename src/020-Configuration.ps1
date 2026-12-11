#region Configuration
# Dossiers système pris auprès de Windows, pas des variables d'environnement : un compte standard peut redéfinir
# %ProgramData%, %SystemRoot%… pour sa session. Un chemin construit dans sa session puis utilisé en administrateur
# (dossier XPhare-Admin, nettoyages) pointerait alors vers un dossier qu'il contrôle. Valeurs reprises par les
# processus lancés ensuite, administrateur compris.
foreach ($pair in @(@('ProgramData', 'CommonApplicationData'), @('SystemRoot', 'Windows'), @('windir', 'Windows'), @('ProgramFiles', 'ProgramFiles'), @('ALLUSERSPROFILE', 'CommonApplicationData'))) {
    $known = [Environment]::GetFolderPath($pair[1])
    if ($known) { [Environment]::SetEnvironmentVariable($pair[0], $known, 'Process') }
}
${env:ProgramFiles(x86)} = [Environment]::GetFolderPath('ProgramFilesX86')
$env:SystemDrive = $env:SystemRoot.Substring(0, 2)
$env:CommonProgramFiles = [Environment]::GetFolderPath('CommonProgramFiles')

$Root = 'C:\Utilitaires'
if ($PSScriptRoot) { $Root = $PSScriptRoot }
$Root = $Root.TrimEnd('\')
# Outil à la racine d'un lecteur (D:\) : $Root vaut « D: », qui seul désigne le dossier courant du lecteur.
# $RootPath sert pour les accès disque.
$RootPath = if ($Root -match '^[A-Za-z]:$') { "$Root\" } else { $Root }

# Ancien nom de l'outil : fichiers, dossiers et réglages repris sous le nom XPhare (module 019), avant toute écriture.
Move-LegacyNames

# En administrateur : bureau commun (tous les utilisateurs), sinon bureau du compte actuel.
if ($IsAdmin) { $Desktop = [Environment]::GetFolderPath('CommonDesktopDirectory') }
else { $Desktop = [Environment]::GetFolderPath('Desktop') }
$WorkDir        = 'C:\Temp\XPhare'
# Icônes des raccourcis dans un dossier durable (C:\Temp peut être vidé) :
# commun en administrateur, sinon propre au compte.
$IconStore      = if ($IsAdmin) { Join-Path $env:ProgramData 'XPhare\Raccourcis' } else { Join-Path $env:LOCALAPPDATA 'XPhare\Raccourcis' }
$ChromeUserData = Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'
$LogDir         = Join-Path $WorkDir 'Logs'
$Stamp          = '{0:yyyyMMdd_HHmmss}' -f (Get-Date)
$LogFile        = Join-Path $LogDir "Utilitaires_$Stamp.log"
New-Item -ItemType Directory -Path $LogDir -Force -ErrorAction SilentlyContinue | Out-Null

# Version : date du script lui-même (une copie la garde). Affichée dans l'en-tête, le journal et la fiche ; une copie
# plus récente sur le poste ou une clé est signalée au lancement (Find-NewerToolCopy).
$ToolFile    = if ($PSCommandPath) { Get-Item -LiteralPath $PSCommandPath -ErrorAction SilentlyContinue }
$ToolDate    = if ($ToolFile) { $ToolFile.LastWriteTime } else { Get-Date }
$ToolVersion = if ($ReleaseVersion) { $ReleaseVersion } else { '{0:yyyy.MM.dd-HHmm}' -f $ToolDate }
Add-Content -LiteralPath $LogFile -Value ("INFO [{0:HH:mm:ss}] XPhare version {1} (fichier du {2:dd/MM/yyyy HH:mm}) · {3}" -f (Get-Date), $ToolVersion, $ToolDate, $PSCommandPath) -Encoding UTF8 -ErrorAction SilentlyContinue
foreach ($n in $LegacyNotes) { Add-Content -LiteralPath $LogFile -Value ("INFO [{0:HH:mm:ss}] {1}" -f (Get-Date), $n) -Encoding UTF8 -ErrorAction SilentlyContinue }

# Ménage au lancement : journaux, transcriptions, détails, rapports du constructeur et rapports de dépannage de plus
# de $LogKeepDays jours ; fichiers d'échange oubliés du dossier de travail (plus de 2 jours). Les fiches
# d'intervention (dossier Fiches) et le journal d'intervention ne sont jamais supprimés.
$LogKeepDays = 30
function Clear-OldLogs {
    $n = 0; $size = 0
    # Dossiers supprimés par .NET (ne traverse pas les jonctions) ; liens eux-mêmes ignorés : C:\Temp\XPhare est
    # modifiable par tout utilisateur, une jonction piégée ne doit pas faire supprimer sa cible en administrateur.
    $del = { param($x) if ($x.PSIsContainer) { [IO.Directory]::Delete($x.FullName, $true) } else { [IO.File]::Delete($x.FullName) } }
    $plain = { param($x) -not ($x.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    $old = (Get-Date).AddDays(-$LogKeepDays)
    foreach ($x in @(Get-ChildItem -LiteralPath $LogDir -ErrorAction SilentlyContinue | Where-Object {
            $_.LastWriteTime -lt $old -and $_.FullName -ne $LogFile -and (& $plain $_) -and
            $_.Name -match '^(Utilitaires_.+\.log|Session_.+\.txt|Detail_.+\.txt|Depannage_.+\.zip|AutoTest_.+|Reseau_.+\.(csv|html)|(HP|Dell|Lenovo)_\d{8}_\d{6})$' })) {
        try {
            $size += if ($x.PSIsContainer) { (Get-ChildItem -LiteralPath $x.FullName -Recurse -File -Attributes !ReparsePoint -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum } else { $x.Length }
            & $del $x; $n++
        } catch {}
    }
    $tmp = (Get-Date).AddDays(-2)
    foreach ($x in @(Get-ChildItem -LiteralPath $WorkDir -ErrorAction SilentlyContinue | Where-Object {
            $_.LastWriteTime -lt $tmp -and (& $plain $_) -and $_.Name -match '^(Resultat_.+\.txt|Selection_.+\.json|Script_[0-9a-f]+\.ps1|Depannage_[^.]+)$' })) {
        try { $size += [double]$x.Length; & $del $x; $n++ } catch {}
    }
    # Paniers transmis à une fenêtre administrateur coupée en route (fermée, PC éteint) : jamais repris après 2 jours.
    foreach ($x in @(Get-ChildItem -LiteralPath $SharedBasketDir -Filter 'Panier_*.json' -File -ErrorAction SilentlyContinue | Where-Object {
            $_.LastWriteTime -lt $tmp -and $_.Name -match '^Panier_[0-9a-f]{32}\.json$' })) {
        try { $size += [double]$x.Length; Remove-Item -LiteralPath $x.FullName -Force -ErrorAction Stop; $n++ } catch {}
    }
    if ($n) { Write-Log ("Ménage : {0} ancien(s) journal(aux) ou fichier(s) supprimé(s) (plus de {1} jours, {2:N0} Mo libérés)." -f $n, $LogKeepDays, ($size / 1MB)) }
}

# Relance avec une autre copie de l'outil (la plus récente), le panier coché transmis par un fichier
# (-Selection : clés des éléments, relues par Restore-Selection). Même compte et mêmes droits que cette fenêtre.
function Start-NewerCopy([string]$Path) {
    if ($script:Running -or $script:RunStarting) { Show-Toast 'Panier en cours : relancer après sa fin' 'warn'; return }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { Show-Toast 'Copie plus récente introuvable' 'err'; return }
    $queue = Get-Queue
    $keys = @($queue | ForEach-Object { Get-ItemKey $_ })
    $sel = Join-Path $WorkDir ('Selection_{0}.json' -f [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($sel, (@{ Created = (Get-Date).ToString('o'); By = "$env:USERDOMAIN\$env:USERNAME"; Items = $keys } | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
        Start-Process powershell.exe -ErrorAction Stop -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$Path`" -Selection `"$sel`""
    }
    catch { Write-Log "Version plus récente non lancée : $($_.Exception.Message)" 'ERROR'; Show-Toast 'Version plus récente non lancée (voir le journal)' 'err'; return }
    Write-Log "Relance avec la version plus récente : $Path ($($keys.Count) élément(s) cochés transmis)."
    $Window.Close()
}

# Fenêtre lancée par Start-NewerCopy : panier coché repris (fichier de ce compte, récent), puis supprimé.
function Restore-Selection {
    $i = [array]::IndexOf($script:LaunchArgs, '-Selection')
    $f = if ($i -ge 0 -and $i + 1 -lt $script:LaunchArgs.Count) { "$($script:LaunchArgs[$i + 1])" }
    if (-not $f -or -not (Test-Path -LiteralPath $f)) { return }
    try {
        if (-not (Test-TrustedFile $f)) { Write-Log "Panier transmis ignoré : $f créé par un autre compte." 'WARN'; return }
        $s = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        if (((Get-Date) - [datetime]$s.Created).TotalMinutes -gt 30) { return }
        $items = @(foreach ($k in @($s.Items)) { $script:Items | Where-Object { (Get-ItemKey $_) -eq $k } | Select-Object -First 1 })
        foreach ($it in $script:Items) { $it.Selected = $items -contains $it }
        Update-Basket
        if ($items.Count) { Show-Basket }
        Write-Log "Panier repris de la version précédente : $($items.Count) élément(s)$(if (@($s.Items).Count -gt $items.Count) { ", $(@($s.Items).Count - $items.Count) introuvable(s)" })."
        Show-Toast "Version plus récente lancée · panier repris ($($items.Count) élément(s))" 'ok'
    }
    catch { Write-Log "Panier transmis illisible : $($_.Exception.Message)" 'WARN' }
    finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
}

# Dossiers de l'outil sur les clés branchées (et disques locaux autres que celui de Windows : clés rapides et SSD USB
# se déclarent « fixes ») : XPhare.ps1 à la racine ou dans un dossier de premier niveau, quel que soit son
# nom. Seule recherche des clés de l'outil (fiches, rapports, dossiers « Préparation POSTE », version plus récente).
# Type du lecteur vérifié AVANT IsReady : sur un lecteur réseau déconnecté, IsReady peut bloquer plusieurs secondes.
# Lecteurs réseau et CD jamais lus. Copie de test : aucune clé réelle lue ($KeyScanEnabled).
$KeyScanEnabled = $true
function Get-KeyToolDirs {
    if (-not $KeyScanEnabled) { return @() }
    $sys = "$env:SystemDrive".TrimEnd('\').ToUpper()
    $dirs = New-Object System.Collections.Generic.List[string]
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try {
            $kind = "$($d.DriveType)"
            if (-not ($kind -eq 'Removable' -or ($kind -eq 'Fixed' -and $d.Name.TrimEnd('\').ToUpper() -ne $sys))) { continue }
            if (-not $d.IsReady) { continue }
            $top = $d.RootDirectory.FullName.TrimEnd('\')
            $cands = @($top) + @(Get-ChildItem -LiteralPath $d.RootDirectory.FullName -Directory -ErrorAction Stop |
                Where-Object { $_.Name -notmatch '^[\$.]' } | Select-Object -First 40 | ForEach-Object { $_.FullName.TrimEnd('\') })
            # Ancien nom de l'outil (module 019) reconnu aussi : clés pas encore mises à jour.
            foreach ($c in $cands) { if ((Test-Path -LiteralPath (Join-Path $c 'XPhare.ps1')) -or (Test-Path -LiteralPath (Join-Path $c $LegacyToolFiles[0]))) { $dirs.Add($c) } }
        }
        catch { }
    }
    @($dirs)
}

# Outil lui-même sur une clé (disque amovible, ou fixe autre que celui de Windows) : ni le disque de Windows, ni un
# partage ou un lecteur réseau.
function Test-ToolOnKey {
    if ("$RootPath" -notmatch '^([A-Za-z]:)') { return $false }
    $letter = $Matches[1].ToUpper()
    if ($letter -eq "$env:SystemDrive".TrimEnd('\').ToUpper()) { return $false }
    $kind = try { "$((New-Object IO.DriveInfo $letter).DriveType)" } catch { '' }
    $kind -in 'Removable', 'Fixed'
}

# Autres copies de l'outil (C:\Utilitaires, clés et disques locaux, Bureau) : la plus récente si elle l'est nettement
# plus que celle-ci (2 min). Disques réseau ignorés (une lecture peut bloquer).
function Find-NewerToolCopy {
    $places = New-Object System.Collections.Generic.List[string]
    $places.Add('C:\Utilitaires\XPhare.ps1')
    foreach ($k in Get-KeyToolDirs) { $places.Add((Join-Path $k 'XPhare.ps1')) }
    foreach ($desk in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'))) {
        if ($desk) { $places.Add((Join-Path $desk 'Utilitaires\XPhare.ps1')) }
    }
    $self = if ($ToolFile) { $ToolFile.FullName } else { '' }
    $best = $null
    foreach ($p in $places | Select-Object -Unique) {
        if ($p -ieq $self) { continue }
        $f = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
        # Outil lancé en administrateur : seulement une copie dont le propriétaire est sûr (pas un fichier déposé par un autre compte).
        if ($f -and $IsAdmin) {
            $owner = try { (Get-Acl -LiteralPath $f.FullName).GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { $null }
            if ($owner -notin @('S-1-5-32-544', 'S-1-5-18', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value)) { continue }
        }
        if ($f -and $f.LastWriteTime -gt $ToolDate.AddMinutes(2) -and (-not $best -or $f.LastWriteTime -gt $best.LastWriteTime)) { $best = $f }
    }
    $best
}

# Transcription complète de la session : garde une trace des erreurs même quand la console est masquée.
try { Start-Transcript -Path (Join-Path $LogDir "Session_$Stamp.txt") -ErrorAction Stop | Out-Null; $script:Transcript = $true } catch { $script:Transcript = $false }

# Journaux : droits du dossier C:\Temp\XPhare conservés, consultables par tous les comptes du poste (choix du technicien).

# Lancé depuis un partage réseau : évite l'avertissement de sécurité Windows à chaque installateur.
# ZoneCheck supprimé (sécurité) : $env:SEE_MASK_NOZONECHECKS n'est plus posé

# Mode léger (Bureau à distance ou carte graphique faible) : pas d'animations d'ambiance.
$LightMode = ($env:SESSIONNAME -like 'RDP-*') -or (([Windows.Media.RenderCapability]::Tier -shr 16) -lt 2)

# Édition et marque lues dans le registre (instantané) : par WMI, 0,3 s de plus avant l'affichage de la fenêtre.
# Windows Famille : éditions « Core » (Core, CoreN, CoreSingleLanguage, CoreCountrySpecific).
$IsHomeEdition = "$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).EditionID)" -like 'Core*'
# Windows Server (2016 à 2025, avec ou sans interface) : thèmes du serveur affichés, parties du poste client masquées.
$IsServerDetected = "$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).InstallationType)" -like '*Server*'
# Interface choisie à la main (bouton en haut de la fenêtre) si la détection se trompe : valeur Interface = Serveur ou
# Poste, propre au compte ; absente = détection automatique.
$InterfaceKey = 'HKCU:\Software\XPhare'
$InterfaceForced = "$((Get-ItemProperty $InterfaceKey -ErrorAction SilentlyContinue).Interface)"
$IsServer = switch ($InterfaceForced) { 'Serveur' { $true } 'Poste' { $false } default { $IsServerDetected } }
# Libellé du contrôle de fin de préparation (arborescence, titre, journal, fiche) : « du serveur » sur Windows Server.
$CheckLabel = if ($IsServer) { 'Contrôle du serveur' } else { 'Contrôle du poste' }

# Outil de mise à jour du constructeur (pilotes, BIOS, micrologiciels) selon la marque du PC.
$PcMaker = "$((Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue).SystemManufacturer)".Trim()
if (-not $PcMaker) { $PcMaker = "$((Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).Manufacturer)".Trim() }
$OemTool = switch -Regex ($PcMaker) {
    'Dell'         { @{ Brand = 'Dell'; Name = 'Dell Command | Update' }; break }
    'Lenovo'       { @{ Brand = 'Lenovo'; Name = 'Lenovo System Update' }; break }
    '^(HP|Hewlett)' { @{ Brand = 'HP'; Name = 'HP Image Assistant' }; break }
}

# Fichiers de l'outil lui-même, jamais proposés comme scripts : ce script et tout
# lanceur .cmd/.bat placé à côté qui l'appelle, quel que soit son nom.
$SelfFiles = @($PSCommandPath)
if ($PSCommandPath) {
    $selfName = [regex]::Escape((Split-Path $PSCommandPath -Leaf))
    $SelfFiles += @(Get-ChildItem -LiteralPath (Split-Path $PSCommandPath) -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.cmd', '.bat' -and $_.Length -lt 64KB } |
        Where-Object { (Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue) -match $selfName } |
        ForEach-Object FullName)
}

# Phase = ordre d'exécution global (Chrome installé avant l'import de ses favoris).
$Types = [ordered]@{
    Setup     = @{ Phase = 1; Label = 'Logiciels' }
    Web       = @{ Phase = 1; Label = 'Logiciels Internet' }
    Driver   = @{ Phase = 2; Label = 'Pilotes' }
    Script    = @{ Phase = 3; Label = 'Scripts' }
    Shortcut  = @{ Phase = 4; Label = 'Raccourcis' }
    Bookmarks = @{ Phase = 5; Label = 'Favoris Chrome' }
    System    = @{ Phase = 6; Label = 'Configuration Windows' }
}
$Actions = @{
    Setup     = { param($p) Invoke-Setup $p }
    Web       = { param($p) Install-WebApp $p }
    Driver   = { param($p) Install-Drivers $p }
    Script    = { param($p) Invoke-Script $p }
    Shortcut  = { param($p) Install-Shortcut $p }
    Bookmarks = { param($p) Install-ChromeBookmarks $p }
    System    = { param($p) Invoke-SystemAction $p }
}

# Actions Windows intégrées, regroupées par Group (une section chacun, dans cet ordre).
# Script texte = lancé dans un PowerShell élevé ; scriptblock = compte actuel (User = réglage du compte).
# Check = renvoie $true si le réglage est déjà en place.
$ExplorerAdv     = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$DesktopIconsKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
$SystemGroups = [ordered]@{ 'Poste' = 'E7F8'; 'Mises à jour' = 'E895'; 'Nettoyage et réparation' = 'E90F'; 'Icônes du bureau' = 'E7F4'; 'Barre des tâches' = 'E7C4'
                   'Menu Démarrer' = 'ECA5'; 'Publicités Windows' = 'EA18'; 'Applications par défaut' = 'E71D'; 'Navigateurs' = 'E774' }

# Barre des tâches : applications proposées dans « Gérer la barre des tâches », dans l'ordre d'épinglage.
# Lnk = raccourci du menu Démarrer ; Uwa = application du Store (nom du paquet, identifiant AUMID) ; Exe = exécutable reconnu dans une épingle existante.
$TaskbarApps = [ordered]@{
    'Explorateur'     = @{ Exe = 'explorer.exe' }
    'Edge'            = @{ Lnk = 'Microsoft Edge.lnk'; Exe = 'msedge.exe' }
    'Microsoft Store' = @{ Uwa = 'Microsoft.WindowsStore', 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' }
    'Outlook'         = @{ Lnk = 'Outlook (classic).lnk', 'Outlook.lnk'; Exe = 'outlook.exe'; Uwa = 'Microsoft.OutlookForWindows', 'Microsoft.OutlookForWindows_8wekyb3d8bbwe!Microsoft.OutlookforWindows' }
    'Chrome'          = @{ Lnk = 'Google Chrome.lnk'; Exe = 'chrome.exe' }
    'Firefox'         = @{ Lnk = 'Firefox.lnk'; Exe = 'firefox.exe' }
    "Capture d'écran" = @{ Uwa = 'Microsoft.ScreenSketch', 'Microsoft.ScreenSketch_8wekyb3d8bbwe!App' }
    'Word'            = @{ Lnk = 'Word.lnk'; Exe = 'winword.exe' }
    'Excel'           = @{ Lnk = 'Excel.lnk'; Exe = 'excel.exe' }
    'Teams'           = @{ Uwa = 'MSTeams', 'MSTeams_8wekyb3d8bbwe!MSTeams' }
    'Terminal'        = @{ Uwa = 'Microsoft.WindowsTerminal', 'Microsoft.WindowsTerminal_8wekyb3d8bbwe!App' }
}
# Cochées par défaut, les autres décochées (donc retirées), même si elles sont épinglées actuellement.
$TaskbarPins = 'Explorateur', 'Outlook', 'Chrome', "Capture d'écran", 'Word', 'Excel', 'Teams'
# Boutons et alignement cochés par défaut, quel que soit l'état actuel du poste.
$TaskbarDefaults = @{ SearchIcon = $false; TaskView = $true; AlignLeft = $false }

# Applications préinstallées proposées à la désinstallation : modèle de nom du paquet = libellé, cochée par défaut ($true/$false).
$BloatApps = [ordered]@{
    'Microsoft.GamingApp'                  = 'Xbox', $true
    'Microsoft.XboxApp'                    = 'Xbox (ancienne application)', $true
    'Microsoft.XboxGamingOverlay'          = 'Xbox Game Bar', $false
    'Microsoft.Xbox.TCUI'                  = 'Xbox (composant TCUI)', $true
    'Microsoft.XboxSpeechToTextOverlay'    = 'Xbox (dictée)', $true
    'Microsoft.MicrosoftSolitaireCollection' = 'Solitaire Collection', $true
    'Clipchamp.Clipchamp'                  = 'Clipchamp', $true
    'Microsoft.BingNews'                   = 'Actualités', $false
    'Microsoft.BingWeather'                = 'Météo', $false
    'Microsoft.BingSearch'                 = 'Recherche Bing', $true
    'Microsoft.GetHelp'                    = 'Obtenir de l''aide', $true
    'Microsoft.Getstarted'                 = 'Astuces', $true
    'Microsoft.MicrosoftOfficeHub'         = 'Microsoft 365 (Office) : application d''accueil', $false
    'Microsoft.People'                     = 'Contacts', $true
    'Microsoft.WindowsFeedbackHub'         = 'Hub de commentaires', $true
    'Microsoft.WindowsMaps'                = 'Cartes', $true
    'Microsoft.ZuneVideo'                  = 'Films et TV', $false
    'Microsoft.ZuneMusic'                  = 'Lecteur multimédia', $false
    'Microsoft.YourPhone'                  = 'Mobile connecté', $false
    'MicrosoftTeams'                       = 'Teams (personnel)', $true
    'Microsoft.Todos'                      = 'Microsoft To Do', $true
    'Microsoft.PowerAutomateDesktop'       = 'Power Automate', $true
    'Microsoft.MixedReality.Portal'        = 'Portail de réalité mixte', $true
    'Microsoft.SkypeApp'                   = 'Skype', $true
    'Microsoft.549981C3F5F10'              = 'Cortana', $true
    'Microsoft.Copilot'                    = 'Copilot', $false
    'microsoft.windowscommunicationsapps'  = 'Courrier et Calendrier (abandonné)', $true
    'Microsoft.MicrosoftStickyNotes'       = 'Pense-bêtes', $false
    '*CandyCrush*'                         = 'Candy Crush', $true
    'SpotifyAB.SpotifyMusic'               = 'Spotify', $true
    'Disney.*'                             = 'Disney+', $true
    '*TikTok*'                             = 'TikTok', $true
    'Facebook.*'                           = 'Facebook / Instagram', $true
    'AmazonVideo.PrimeVideo'               = 'Prime Video', $true
}

# Logiciels Internet : téléchargés au lancement depuis la source officielle (winget), donc toujours en dernière
# version ; un logiciel déjà installé est mis à jour. Identifiant winget = libellé, motif du nom installé
# (Programmes et fonctionnalités). Complété par les lignes « Internet » du catalogue (Masquer = ne plus proposer).
$WebApps = [ordered]@{
    'Microsoft365'                = 'Microsoft 365', ''
    'Google.Chrome'               = 'Google Chrome', '^Google Chrome$'
    'Mozilla.Firefox.fr'          = 'Mozilla Firefox', '^Mozilla Firefox'
    'Adobe.Acrobat.Reader.64-bit' = 'Adobe Acrobat Reader', '^Adobe Acrobat'
    '7zip.7zip'                   = '7-Zip', '^7-Zip'
    'VideoLAN.VLC'                = 'VLC media player', '^VLC media player'
}

# Logiciels classiques proposés à la désinstallation : motif du nom affiché (Programmes et fonctionnalités)
# = libellé, coché par défaut. Ajoutez ici les logiciels d'essai ou métier à retirer chez vos clients.
# Les autres logiciels installés sont aussi listés, décochés.
# Alertes : règles vérifiées sur le poste, signalées en haut de la fenêtre, dans le contrôle du poste et la fiche.
# Clé : « Présent:motif » (logiciel qui ne doit plus être là), « Absent:motif » (logiciel attendu) ou
# « Service:nom » (service qui doit tourner) ; valeur : message, niveau (err ou warn). Lignes « Alerte » du catalogue.
$AlertRules = [ordered]@{
    'Présent:McAfee*' = 'Antivirus McAfee encore installé : à désinstaller', 'err'
    'Présent:Norton*' = 'Antivirus Norton encore installé : à désinstaller', 'err'
}

$UninstallCatalog = [ordered]@{
    'McAfee*'                       = 'McAfee (antivirus d''essai)', $true
    'Norton*'                       = 'Norton (antivirus d''essai)', $true
    'WildTangent*'                  = 'WildTangent Games', $true
    'ExpressVPN*'                   = 'ExpressVPN (essai)', $true
    'Booking.com*'                  = 'Booking.com', $true
    'Dropbox*Promotion*'            = 'Dropbox (promotion constructeur)', $true
    'Microsoft 365 - *'             = 'Microsoft 365 préinstallé (version d''essai)', $false
    'Microsoft OneNote - *'         = 'OneNote préinstallé', $false
    'Dell SupportAssist*'           = 'Dell SupportAssist', $false
    'HP Wolf Security*'             = 'HP Wolf Security', $false
}
# Jamais proposés : composants dont dépendent d'autres logiciels.
$UninstallNever = 'Microsoft Visual C\+\+|\.NET|WebView2|^Microsoft Edge|Update Health|Windows Driver Package|Windows SDK|Microsoft Windows Desktop Runtime'

# Navigateurs : stratégies (HKLM\SOFTWARE\Policies). « Navigateur|valeur|donnée », Recommended = modifiable par l'utilisateur.
$BrowserKeys = @{ Edge = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Chrome = 'HKLM:\SOFTWARE\Policies\Google\Chrome' }
$BrowserPolicies = [ordered]@{
    EdgeFre        = @{ Group = 'Microsoft Edge'; Label = 'Pas d''assistant au premier lancement'; Default = $true; Values = 'Edge|HideFirstRunExperience|1', 'Edge|AutoImportAtFirstRun|4' }
    EdgeNews       = @{ Group = 'Microsoft Edge'; Label = 'Nouvel onglet sans actualités MSN'; Default = $true; Values = 'Edge|NewTabPageContentEnabled|0', 'Edge|NewTabPageHideDefaultTopSites|1' }
    EdgeSidebar    = @{ Group = 'Microsoft Edge'; Label = 'Sans barre latérale ni Copilot'; Default = $true; Values = @('Edge|HubsSidebarEnabled|0') }
    EdgeShopping   = @{ Group = 'Microsoft Edge'; Label = 'Sans assistant d''achat ni recommandations'; Default = $true; Values = 'Edge|EdgeShoppingAssistantEnabled|0', 'Edge|ShowRecommendationsEnabled|0' }
    EdgeDefault    = @{ Group = 'Microsoft Edge'; Label = 'Ne pas demander à être le navigateur par défaut'; Default = $true; Values = @('Edge|DefaultBrowserSettingEnabled|0') }
    EdgeBackground = @{ Group = 'Microsoft Edge'; Label = 'Pas de démarrage anticipé ni d''exécution en arrière-plan'; Default = $false; Values = 'Edge|StartupBoostEnabled|0', 'Edge|BackgroundModeEnabled|0' }
    ChromePromo    = @{ Group = 'Google Chrome'; Label = 'Sans écran « Privacy Sandbox » ni onglets promotionnels'; Default = $true; Values = 'Chrome|PrivacySandboxPromptEnabled|0', 'Chrome|PromotionalTabsEnabled|0' }
    ChromeDefault  = @{ Group = 'Google Chrome'; Label = 'Ne pas demander à être le navigateur par défaut'; Default = $false; Values = @('Chrome|DefaultBrowserSettingEnabled|0') }
    ChromeBackground = @{ Group = 'Google Chrome'; Label = 'Pas d''exécution en arrière-plan'; Default = $false; Values = @('Chrome|BackgroundModeEnabled|0') }
}

# Catalogue modifiable sans toucher au script (qui doit rester en UTF-8 avec BOM) : XPhare_Catalogue.csv,
# à côté de l'outil, à ouvrir dans Excel ou le Bloc-notes. Ses lignes complètent ou remplacent les listes
# ci-dessus. Créé avec le contenu actuel au premier lancement si le dossier le permet.
$CatalogFile = Join-Path $RootPath 'XPhare_Catalogue.csv'
# Serveurs et appareils du client testés par Diagnostic > Réseau du client : « hôte:port,port » = libellé.
$NetServices = [ordered]@{}
$CatalogNotes = New-Object System.Collections.ArrayList
# Contrôles ajoutés par le catalogue (type « Contrôle ») : vérifications déclaratives, sans code (voir ConvertFrom-CheckSpec).
$CatalogChecks = New-Object System.Collections.ArrayList
$CatalogOptionalColumns = 'Thème', 'Correction', 'Mots-clés', 'Si'
$CatalogCheckHelp = @(
    '#        Contrôle = vérification ajoutée au Diagnostic, sans code. Nom : Service:nom, Registre:HKLM\chemin\Valeur=1 (ou !=, <, >, Valeur seule = doit exister, Valeur! = ne doit pas exister),'
    '#                   Événement:System/7031,7034/7 (journal/ids/jours), Port:hôte:port, Fichier:chemin (Fichier!: = absent), Logiciel:motif (Logiciel!: = absent).'
    '#                   Coché : Erreur, Avertissement, Info (affiché sans compter dans le score) ou Masquer. Thème : Impression, Réseau… (vide = « Contrôles du catalogue »). Correction : identifiant d''une correction de l''outil (ex. SpoolerStart). Mots-clés : pour la recherche.'
    '#        Marque = nom et couleur affichés : Marque;Nom;Ma société et Marque;Couleur;#2E7D32'
    '#        Guide = pas-à-pas pour ce qui ne se corrige pas tout seul : Guide;Titre;Étape 1 | Étape 2 | Étape 3;;Thème;;mots-clés'
    '#        Procédure = intervention guidée, étapes automatiques possibles : Procédure;Arrivée d''un salarié;[Analyse:Security] Sécurité | [Correction:DiskClean] Place | Créer le compte'
    '#        Réglage = Réglage;Partage;\\serveur\dossier (expérience et diagnostics partagés entre techniciens) ; Réglage;Audit;Oui (lecture seule : aucune correction) ; Réglage;Antivirus;Sophos* (antivirus exigé chez ce client) ; Réglage;MiseAJour;Non (pas de mise à jour en ligne) ; Réglage;GLPI;https://glpi.client.fr (rapport joint au ticket) ; Réglage;PriseEnMain;Outils\AnyDesk.exe (sinon Assistance rapide)'
    '#        Si (dernière colonne, toute ligne) : Domaine:motif, Poste:motif, Logiciel:motif, ! devant pour « sauf », plusieurs séparées par & (ex. Domaine:dupont* & Logiciel:Sage*)'
    '#        Catalogue d''un client : XPhare_Catalogue_<Nom>.csv à côté de celui-ci, lu en plus quand <Nom> est le domaine du poste ou le début du nom du poste.'
)
# Réglages du catalogue (type « Réglage ») et guides pas-à-pas (type « Guide », complètent ceux de l'outil).
$SolutionShare = ''
$AuditMode = $false
# Manifeste de la mise à jour en ligne (Réglage;MiseAJour;https://… ou Non) : par défaut celui de GitHub (module 011).
$OnlineUpdateUrl = $UpdateManifestUrl
# GLPI du client (Réglage;GLPI;https://…) et outil de prise en main à distance (Réglage;PriseEnMain;outil.exe) : module 413.
$GlpiUrl = ''
$RemoteToolSetting = ''
# Antivirus exigé (Réglage;Antivirus;motif, dans le catalogue du client) : vide = n'importe quel antivirus actif convient.
$ExpectedAntivirus = ''
# Points du catalogue au niveau « Info » : affichés, mais sans effet sur le score de santé (libellés).
$ScoreExempt = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$CatalogGuides = New-Object System.Collections.ArrayList
$CatalogEndChecks = New-Object System.Collections.ArrayList   # vérifications de fin d'intervention (type Fin) : @{ Text; Checked; Hide }
$script:CatalogContext = $null
# Marque affichée (nom, couleur d'accent) : XPhare en bleu, réglable par les lignes « Marque » du catalogue.
$DefaultBrandColor = '#0067C0'
$Brand = @{ Name = 'XPhare'; Color = $DefaultBrandColor }
$BrandNameMaxLength = 30

# Identifiant stable d'un point de diagnostic : libellé en minuscules, sans accents ni ponctuation. Sert de clé à
# l'apprentissage (solutions qui ont marché) : un libellé dynamique (nom d'imprimante, de carte) passe un Id fixe.
function ConvertTo-DiagSlug([string]$Text) {
    $d = "$Text".Normalize([Text.NormalizationForm]::FormD)
    $plain = -join ($d.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
    (($plain.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-'))
}

# Contrôle déclaratif du catalogue : « Type:paramètres » → description vérifiable par Invoke-CatalogCheck.
#   Service:nom                       le service doit tourner
#   Registre:HKLM\chemin\Valeur=1     comparaison (=, !=, <, >) ; « Registre:HKLM\chemin\Valeur » seul : la valeur doit exister
#   Registre:HKLM\chemin\Valeur!      la valeur ne doit pas exister
#   Événement:Journal/id,id/jours     aucun de ces événements (erreurs et avertissements) dans les derniers jours (7 par défaut)
#   Port:hôte:port                    le port doit répondre
#   Fichier:chemin / Fichier!:chemin  le fichier ou dossier doit exister / ne doit pas exister (variables %…% acceptées)
#   Logiciel:motif / Logiciel!:motif  un logiciel installé correspond (ou aucun), * remplace n'importe quel texte
# Rien n'est exécuté : seulement des lectures (registre, services, journaux, fichiers) et un essai de connexion.
function ConvertFrom-CheckSpec([string]$Spec) {
    # Groupes recopiés aussitôt : chaque -match ou switch -Regex suivant remplace $Matches.
    if ($Spec -notmatch '^\s*([^:!]+?)\s*(!?)\s*:\s*(.+?)\s*$') { throw "attendu Type:paramètres (ex. Service:Spooler)" }
    $typeName = $Matches[1]; $kind = ConvertTo-DiagSlug $typeName; $neg = [bool]$Matches[2]; $arg = $Matches[3]
    switch -Regex ($kind) {
        '^service$' { return @{ Kind = 'Service'; Name = $arg } }
        '^registre$' {
            # Coupé d'abord au premier opérateur : la valeur attendue peut contenir des « \ » (C:\Dossier).
            $key = $arg; $op0 = $null; $val0 = $null
            if ($arg -match '^(?<key>[^=<>!]+)(?<op>!=|=|<|>|!)(?<val>.*)$') { $key = $Matches.key; $op0 = $Matches.op; $val0 = $Matches.val }
            if ($key -notmatch '^(?<hive>HKLM|HKCU|HKEY_LOCAL_MACHINE|HKEY_CURRENT_USER)[:\\]+(?<path>.+)\\(?<name>[^\\]+)$') { throw 'registre attendu : HKLM\chemin\Valeur=attendu' }
            $m = @{ hive = $Matches.hive; path = $Matches.path; name = $Matches.name; op = $op0; val = $val0 }
            $hive = if ($m.hive -in 'HKLM', 'HKEY_LOCAL_MACHINE') { 'HKLM:' } else { 'HKCU:' }
            $op = if ($m.op) { $m.op } else { 'existe' }
            $val = "$($m.val)".Trim()
            if ($op -in '=', '!=', '<', '>' -and $val -eq '') { throw "registre : valeur attendue après « $op »" }
            if ($op -eq '!' -and $val) { throw 'registre : « Valeur! » (absente) ne prend pas de valeur' }
            if ($op -in '<', '>' -and $val -notmatch '^-?\d+$') { throw "registre : nombre attendu après « $op »" }
            return @{ Kind = 'Registre'; Path = "$hive\$($m.path)"; Name = $m.name.Trim(); Op = $op; Value = $val }
        }
        '^evenement$' {
            $p = $arg -split '/'
            if ($p.Count -lt 2 -or $p[1] -notmatch '^\d+(\s*,\s*\d+)*$') { throw 'événement attendu : Journal/id,id/jours (ex. System/7031/7)' }
            $days = 7; if ($p.Count -ge 3) { if ($p[2] -notmatch '^\d{1,3}$') { throw 'événement : nombre de jours invalide' }; $days = [int]$p[2] }
            return @{ Kind = 'Evenement'; Log = $p[0].Trim(); Ids = @($p[1] -split '\s*,\s*' | ForEach-Object { [int]$_ }); Days = [Math]::Max(1, $days) }
        }
        '^port$' {
            if ($arg -notmatch '^(?<h>[\w\.\-]+):(?<p>\d{1,5})$') { throw 'port attendu : hôte:port (ex. srv-fichiers:445)' }
            $m = $Matches
            if ([int]$m.p -lt 1 -or [int]$m.p -gt 65535) { throw 'port attendu entre 1 et 65535' }
            return @{ Kind = 'Port'; Host = $m.h; Port = [int]$m.p }
        }
        '^fichier$' { return @{ Kind = 'Fichier'; Path = $arg; Absent = $neg } }
        '^logiciel$' { return @{ Kind = 'Logiciel'; Pattern = $arg; Absent = $neg } }
        default { throw "type de contrôle inconnu « $typeName » (Service, Registre, Événement, Port, Fichier, Logiciel)" }
    }
}

# Ce qui identifie le poste pour les conditions « Si » et les catalogues par client : nom, domaines (court et complet,
# lus sans WMI pour ne pas ralentir le démarrage), logiciels installés (lus seulement si une condition les demande).
function Get-CatalogContext {
    if ($null -eq $script:CatalogContext) {
        $tcp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' -ErrorAction SilentlyContinue
        $domains = @($env:USERDNSDOMAIN, $tcp.Domain, $tcp.'NV Domain', $(if ($env:USERDOMAIN -ne $env:COMPUTERNAME) { $env:USERDOMAIN }) | Where-Object { $_ } | Sort-Object -Unique)
        $script:CatalogContext = @{ Pc = "$env:COMPUTERNAME"; Domains = $domains; Apps = $null }
    }
    $script:CatalogContext
}
function Get-CatalogApps($Context) {
    if ($null -eq $Context.Apps) {
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $Context.Apps = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object { "$($_.DisplayName)".Trim() })
    }
    $Context.Apps
}

# Condition « Si » d'une ligne du catalogue : vraie si toutes ses parties le sont. Domaine compare le nom court et
# complet (Domaine:dupont* vaut pour DUPONT et dupont.local), Poste le nom du PC, Logiciel les programmes installés.
function Test-CatalogCondition([string]$Condition, $Context) {
    foreach ($part in @($Condition -split '\s*&\s*|\s+et\s+' | Where-Object { $_.Trim() })) {
        if ($part -notmatch '^\s*(!?)\s*([^:!]+?)\s*:\s*(.+?)\s*$') { throw "condition « $part » : attendu Domaine:motif, Poste:motif ou Logiciel:motif" }
        $neg = [bool]$Matches[1]; $kind = ConvertTo-DiagSlug $Matches[2]; $pattern = $Matches[3]
        $hit = switch ($kind) {
            'domaine'  { [bool]@($Context.Domains | Where-Object { $_ -like $pattern -or ($_ -split '\.')[0] -like $pattern }).Count }
            'poste'    { $Context.Pc -like $pattern }
            'logiciel' { [bool]@(Get-CatalogApps $Context | Where-Object { $_ -like $pattern }).Count }
            default    { throw "condition « $part » : type inconnu (Domaine, Poste ou Logiciel)" }
        }
        if ($hit -eq $neg) { return $false }
    }
    $true
}

# Catalogues propres à un client (XPhare_Catalogue_<Nom>.csv) : lus quand <Nom> est le domaine du poste (court ou
# complet) ou le début du nom du poste, comparés sans accents ni majuscules. Lus après le catalogue commun : leurs
# lignes le complètent ou le remplacent.
function Get-ClientCatalogFiles([string]$Folder, $Context) {
    $wanted = @($Context.Domains | ForEach-Object { ConvertTo-DiagSlug $_; ConvertTo-DiagSlug ($_ -split '\.')[0] } | Where-Object { $_ } | Sort-Object -Unique)
    $pc = ConvertTo-DiagSlug $Context.Pc
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter 'XPhare_Catalogue_*.csv' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $n = ConvertTo-DiagSlug ($f.BaseName.Substring('XPhare_Catalogue_'.Length))
        if ($n -and ($wanted -contains $n -or $pc.StartsWith($n))) { $f.FullName }
    }
}

function Read-TextAnyEncoding([string]$Path) {
    # Excel enregistre en UTF-8 ou en ANSI selon le format choisi : UTF-8 strict d'abord, sinon ANSI.
    $bytes = [IO.File]::ReadAllBytes($Path)
    try { (New-Object Text.UTF8Encoding $false, $true).GetString($bytes).TrimStart([char]0xFEFF) }
    catch { [Text.Encoding]::Default.GetString($bytes) }
}
function Import-Catalog {
    if (-not (Test-Path -LiteralPath $CatalogFile)) {
        $rows = @(
            '# Catalogue XPhare : modifiable dans Excel ou le Bloc-notes (séparateur point-virgule).'
            '# Type : Désinstaller = logiciel de « Programmes et fonctionnalités » (vos logiciels métier ou d''essai à retirer)'
            '#        Application = application du Microsoft Store (nom du paquet)'
            '#        Épingle = raccourci du menu Démarrer à proposer pour la barre des tâches (ex. Sage.lnk)'
            '#        Internet = logiciel téléchargé depuis Internet (identifiant winget, voir winget search ou winget.run)'
            '#        Réseau = serveur ou appareil du client testé par Diagnostic > Réseau du client : hôte:ports (ex. srv-fichiers:445 ou 192.168.1.20:9100,80)'
            '#        Alerte = règle vérifiée sur le poste : Présent:motif (ne doit plus être installé), Absent:motif (doit être installé), Service:nom (doit tourner) ; Coché : Erreur, Avertissement ou Masquer'
            $CatalogCheckHelp
            '# Nom : nom affiché ou nom du paquet, * remplace n''importe quel texte. Coché : Oui, Non, ou Masquer (ne plus proposer).'
            'Type;Nom;Libellé;Coché;Thème;Correction;Mots-clés;Si'
        )
        foreach ($k in $UninstallCatalog.Keys) { $rows += 'Désinstaller;{0};{1};{2}' -f $k, $UninstallCatalog[$k][0], $(if ($UninstallCatalog[$k][1]) { 'Oui' } else { 'Non' }) }
        foreach ($k in $BloatApps.Keys) { $rows += 'Application;{0};{1};{2}' -f $k, $BloatApps[$k][0], $(if ($BloatApps[$k][1]) { 'Oui' } else { 'Non' }) }
        foreach ($k in $WebApps.Keys) { $rows += 'Internet;{0};{1};Oui' -f $k, $WebApps[$k][0] }
        foreach ($k in $AlertRules.Keys) { $rows += 'Alerte;{0};{1};{2}' -f $k, $AlertRules[$k][0], $(if ($AlertRules[$k][1] -eq 'warn') { 'Avertissement' } else { 'Erreur' }) }
        try { [IO.File]::WriteAllLines($CatalogFile, [string[]]$rows, (New-Object Text.UTF8Encoding $true)); [void]$CatalogNotes.Add("Catalogue créé : $CatalogFile") }   # controle-ok : fichier créé, rien à perdre
        catch { [void]$CatalogNotes.Add("Catalogue introuvable et non créé ($CatalogFile) : $($_.Exception.Message) · listes par défaut utilisées") }
    }
    else { Import-CatalogFile $CatalogFile }
    foreach ($f in @(Get-ClientCatalogFiles (Split-Path -LiteralPath $CatalogFile) (Get-CatalogContext))) {
        try { Import-CatalogFile $f } catch { [void]$CatalogNotes.Add("Catalogue du client illisible ($f) : $($_.Exception.Message)") }
    }
}

$WingetIdPattern = '^[A-Za-z0-9][A-Za-z0-9+_-]*(\.[A-Za-z0-9+_-]+)+$|^Microsoft365$'
function Import-CatalogFile([string]$Path) {
    $lines = @((Read-TextAnyEncoding $Path) -split "`r?`n" | Where-Object { $_.Trim() -and $_ -notmatch '^\s*"?#' })
    $n = 0; $skipped = 0
    # Colonnes facultatives (contrôles) : ajoutées à l'en-tête si un ancien catalogue ne les a pas, pour que les valeurs
    # écrites dans les colonnes 5 à 7 soient lues sans avoir à retoucher la première ligne.
    if ($lines.Count) { foreach ($c in $CatalogOptionalColumns) { if ($lines[0] -notmatch "(^|;)\s*$([regex]::Escape($c))\s*(;|$)") { $lines[0] = $lines[0].TrimEnd(';') + ";$c" } } }
    $rows = @($lines | ConvertFrom-Csv -Delimiter ';')
    # En-tête modifiée (colonne renommée, accent perdu) : signalée au lieu d'être ignorée sans rien dire.
    $cols = if ($rows.Count) { @($rows[0].PSObject.Properties.Name) } else { @() }
    $missing = @('Type', 'Nom', 'Libellé', 'Coché' | Where-Object { $cols -notcontains $_ })
    if ($missing.Count) { [void]$CatalogNotes.Add("Catalogue : colonne(s) introuvable(s) « $($missing -join ' », « ') » dans la première ligne (attendu : Type;Nom;Libellé;Coché)") }
    foreach ($r in $rows) {
        $type = "$($r.Type)".Trim(); $name = "$($r.Nom)".Trim(); $label = "$($r.Libellé)".Trim(); $flag = "$($r.Coché)".Trim()
        if (-not $name) { continue }
        if (-not $label) { $label = $name }
        # Condition « Si » : ligne prise en compte seulement sur les postes concernés.
        $cond = "$($r.Si)".Trim()
        if ($cond) {
            $applies = try { Test-CatalogCondition $cond (Get-CatalogContext) } catch { [void]$CatalogNotes.Add("Catalogue : ligne « $name » ignorée ($($_.Exception.Message))"); $false }
            if (-not $applies) { $skipped++; continue }
        }
        $hide = $flag -match '^(masquer|cacher|ignorer)$'
        $on = $flag -match '^(oui|o|1|vrai|true|x)$'
        switch -Regex ($type) {
            '^d[ée]sinstaller$' { if ($hide) { $UninstallCatalog.Remove($name) } else { $UninstallCatalog[$name] = $label, $on }; $n++ }
            '^application$'     { if ($hide) { $BloatApps.Remove($name) } else { $BloatApps[$name] = $label, $on }; $n++ }
            # Logiciel Internet : identifiant winget ; le motif de détection connu est gardé, sinon le libellé.
            # Identifiant de la forme Éditeur.Logiciel seulement (jamais une option winget) ; un logiciel ajouté par le
            # catalogue est noté au lancement (il sera installé en administrateur depuis le dépôt winget).
            '^internet$' {
                if ($hide) { $WebApps.Remove($name); $n++ }
                elseif ($name -cnotmatch $WingetIdPattern) { [void]$CatalogNotes.Add("Catalogue : logiciel Internet « $name » ignoré (identifiant winget attendu, ex. Editeur.Logiciel)") }
                else {
                    if (-not $WebApps.Contains($name)) { [void]$CatalogNotes.Add("Catalogue : logiciel Internet ajouté « $label » (winget $name, installé en administrateur)") }
                    $WebApps[$name] = $label, $(if ($WebApps.Contains($name)) { $WebApps[$name][1] } else { '^' + [regex]::Escape($label) })
                    $n++
                }
            }
            '^r[ée]seau$' { if ($hide) { $NetServices.Remove($name) } else { $NetServices[$name] = $label }; $n++ }
            # Alerte : niveau dans la colonne « Coché » (Erreur par défaut, Avertissement, ou Masquer).
            '^alerte$' {
                if ($name -notmatch '^(pr[ée]sent|absent|service)\s*:\s*\S') { [void]$CatalogNotes.Add("Catalogue : alerte « $name » ignorée (attendu Présent:…, Absent:… ou Service:…)"); continue }
                if ($hide) { $AlertRules.Remove($name) } else { $AlertRules[$name] = $label, $(if ($flag -match '^(avert|attention|warn|info)') { 'warn' } else { 'err' }) }
                if ($flag -match '^info') { [void]$ScoreExempt.Add($label) } else { [void]$ScoreExempt.Remove($label) }
                $n++
            }
            '^[ée]pingle$' {
                if ($hide) { $TaskbarApps.Remove($label) } else { $TaskbarApps[$label] = @{ Lnk = $name } }
                $script:TaskbarPins = @($TaskbarPins | Where-Object { $_ -ne $label }) + @(if ($on -and -not $hide) { $label })
                $n++
            }
            # Contrôle déclaratif : Nom = Type:paramètres, Coché = Erreur / Avertissement / Masquer, Thème, Correction, Mots-clés.
            '^contr[ôo]le$' {
                if ($hide) { continue }
                try { $spec = ConvertFrom-CheckSpec $name }
                catch { [void]$CatalogNotes.Add("Catalogue : contrôle « $name » ignoré ($($_.Exception.Message))"); continue }
                [void]$CatalogChecks.Add(@{
                    Id = 'cat-' + (ConvertTo-DiagSlug $name); Spec = $spec; Label = $label
                    Level = $(if ($flag -match '^(avert|attention|warn|info)') { 'warn' } else { 'err' })
                    Theme = "$($r.Thème)".Trim(); Fix = "$($r.Correction)".Trim(); Words = "$($r.'Mots-clés')".Trim() })
                if ($flag -match '^info') { [void]$ScoreExempt.Add($label) }
                $n++
            }
            # Marque : Nom = « Nom » ou « Couleur », Libellé = la valeur (ex. Marque;Couleur;#2E7D32).
            '^marque$' {
                $value = "$($r.Libellé)".Trim()
                switch -Regex (ConvertTo-DiagSlug $name) {
                    '^nom$' {
                        $clean = ($value -replace '[<>&"\r\n;]', '').Trim()
                        if ($clean -and $clean.Length -le $BrandNameMaxLength) { $Brand.Name = $clean; $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : nom de marque ignoré (1 à $BrandNameMaxLength caractères, sans < > & ou guillemets)") }
                    }
                    '^couleur$' {
                        if ($value -match '^#[0-9A-Fa-f]{6}$') { $Brand.Color = $value.ToUpper(); $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : couleur de marque « $value » ignorée (attendu #RRVVBB, ex. #2E7D32)") }
                    }
                    default { [void]$CatalogNotes.Add("Catalogue : ligne Marque « $name » ignorée (attendu Nom ou Couleur)") }
                }
            }
            # Guide pas-à-pas (Guide) ou procédure d'intervention (Procédure, étapes [Analyse:Thème] et [Correction:Id]
            # possibles) : Nom = titre, Libellé = étapes séparées par « | », Thème, Mots-clés.
            '^(guide|proc[ée]dure)$' {
                if ($hide) { continue }
                $kind = if ($type -match '^proc') { 'procedure' } else { 'guide' }
                $steps = @("$($r.Libellé)" -split '\s*\|\s*' | Where-Object { $_.Trim() })
                if ($steps.Count -lt 2) { [void]$CatalogNotes.Add("Catalogue : $(if ($kind -eq 'guide') { 'guide' } else { 'procédure' }) « $name » ignoré(e) (au moins 2 étapes séparées par |)"); continue }
                [void]$CatalogGuides.Add(@{ Id = "$(if ($kind -eq 'guide') { 'guide' } else { 'proc' })-" + (ConvertTo-DiagSlug $name); Title = $name; Steps = $steps; Theme = "$($r.Thème)".Trim(); Words = "$($r.'Mots-clés')".Trim(); Kind = $kind })
                $n++
            }
            # Fin : vérification de fin d'intervention, cochée par défaut (Oui), à cocher (Non), ou retirée de la liste (Masquer).
            '^fin$' { [void]$CatalogEndChecks.Add(@{ Text = $name; Checked = $on; Hide = $hide }); $n++ }
            # Réglage : Partage (dossier commun aux techniciens) ou Audit (lecture seule).
            '^r[ée]glage$' {
                $value = "$($r.Libellé)".Trim()
                switch -Regex (ConvertTo-DiagSlug $name) {
                    '^partage$' {
                        if ($value -match '^(\\\\[^\\/:*?"<>|]+\\[^:*?"<>|]+|[A-Za-z]:\\[^:*?"<>|]*)$') { $script:SolutionShare = $value.TrimEnd('\'); $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : partage « $value » ignoré (attendu \\serveur\dossier ou X:\dossier)") }
                    }
                    '^audit$' { $script:AuditMode = $value -match '^(oui|o|1|vrai|true|x)$'; $n++ }
                    # Antivirus exigé : motif du nom affiché par Windows (Sécurité Windows), ex. Sophos* ; vide ou Non = aucun.
                    '^antivirus$' {
                        if ($value -match '^(|non|aucun|n)$') { $script:ExpectedAntivirus = ''; $n++ }
                        elseif ($value -notmatch '[;<>|"]' -and $value.Length -le 80) { $script:ExpectedAntivirus = $value; $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : antivirus « $value » ignoré (nom ou motif, ex. Sophos*)") }
                    }
                    # Mise à jour en ligne : Non pour la couper, ou adresse https d'un autre manifeste version.json.
                    '^mise-?a-?jour$' {
                        if ($value -match '^(non|n|aucune|0|faux|false)$') { $script:OnlineUpdateUrl = ''; $n++ }
                        elseif ($value -match '^https://[^\s;"<>|]+/version\.json$') { $script:OnlineUpdateUrl = $value; $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : mise à jour « $value » ignorée (Non, ou adresse https://…/version.json)") }
                    }
                    # GLPI du client : adresse https du serveur (l'API REST doit y être activée).
                    '^glpi$' {
                        if ($value -match '^(non|n|aucun|0)$') { $script:GlpiUrl = ''; $n++ }
                        elseif ($value -match '^https://[^\s;"<>|@?#]+$') { $script:GlpiUrl = $value; $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : GLPI « $value » ignoré (adresse https://…)") }
                    }
                    # Prise en main à distance : exécutable (relatif au dossier de l'outil ou absolu) ; vide = Assistance rapide.
                    '^prise-?en-?main$' {
                        if ($value -match '^(|non|n|aucun)$') { $script:RemoteToolSetting = ''; $n++ }
                        elseif ($value -match '^[^;<>|"*?]+\.exe$' -and $value.Length -le 200) { $script:RemoteToolSetting = $value; $n++ }
                        else { [void]$CatalogNotes.Add("Catalogue : prise en main « $value » ignorée (chemin d'un fichier .exe)") }
                    }
                    default { [void]$CatalogNotes.Add("Catalogue : réglage « $name » inconnu (Partage, Audit, Antivirus, MiseAJour, GLPI ou PriseEnMain)") }
                }
            }
            default { [void]$CatalogNotes.Add("Catalogue : type inconnu « $type » ($name)") }
        }
    }
    [void]$CatalogNotes.Add("Catalogue : $n ligne(s) lue(s) dans $Path$(if ($skipped) { " ($skipped réservée(s) à d'autres postes)" })")
}
try { Import-Catalog } catch { [void]$CatalogNotes.Add("Catalogue illisible : $($_.Exception.Message)") }
# -Audit (ou Réglage;Audit;Oui) : lecture seule, aucune correction ni panier. -Test : vérification automatique de
# l'interface, fenêtre hors de l'écran, aucune question posée (voir Invoke-SelfTest).
if ($LaunchArgs -contains '-Audit') { $AuditMode = $true }
$SelfTest = $LaunchArgs -contains '-Test'

# Icônes système du bureau (Paramètres des icônes du Bureau) : valeur 0 = affichée.
# Sans valeur enregistrée, Windows applique son défaut : seule la Corbeille est alors affichée.
function New-DesktopIconAction([string]$Label, [string]$Clsid, [bool]$ShownByDefault = $false) {
    @{ Name = $Label; Desc = "Bureau du compte $env:USERNAME"; Group = 'Icônes du bureau'; User = $true
       Script = [scriptblock]::Create("Set-UserDword '$DesktopIconsKey' '$Clsid' 0")
       Check  = [scriptblock]::Create("`$v = (Get-ItemProperty '$DesktopIconsKey' -ErrorAction SilentlyContinue).'$Clsid'; if (`$null -eq `$v) { `$$ShownByDefault } else { `$v -eq 0 }") }
}
$SystemActions = [ordered]@{
    Rename     = @{ Name = 'Renommer le PC'; Desc = "Nom actuel : $env:COMPUTERNAME · redémarrage requis"; Group = 'Poste'; Script = $null; Check = $null }
    Domain     = @{ Name = 'Joindre un domaine'; Desc = 'Domaine (et compte si admin) demandés au clic sur LANCER · redémarrage requis'; Group = 'Poste'; Script = $null
                    Check = { (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).PartOfDomain } }
    LocalUser  = @{ Name = 'Créer un compte client (standard)'; Desc = 'Compte local sans droits d''administration · prénom, nom, identifiant et mot de passe demandés au clic sur LANCER'; Group = 'Poste'; Script = $null; Check = $null }
    Power     = @{ Name = 'Pas de mise en veille sur secteur'; Desc = 'powercfg · veille et veille prolongée à 0'; Group = 'Poste'
                    Script = 'foreach ($s in ''standby-timeout-ac'', ''hibernate-timeout-ac'') { powercfg /change $s 0; if ($LASTEXITCODE) { throw "powercfg /change $s : code $LASTEXITCODE" } }'; Check = $null }
    Rdp        = @{ Name = 'Activer le Bureau à distance'; Desc = $(if ($IsHomeEdition) { 'Non disponible sur Windows Famille' } else { 'Autorise RDP et ouvre le pare-feu' }); Group = 'Poste'
                    Script = "Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0; Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'"
                    Check = { (Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue).fDenyTSConnections -eq 0 } }
    FastBoot   = @{ Name = 'Désactiver le démarrage rapide'; Desc = 'HiberbootEnabled = 0'; Group = 'Poste'
                    Script = "Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' HiberbootEnabled 0 -Type DWord"
                    Check = { (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled -eq 0 } }
    TimeSync   = @{ Name = "Synchroniser l'heure"; Desc = 'w32tm /resync'; Group = 'Poste'
                    Script = 'Start-Service w32time; $o = (w32tm /resync /force) -join '' ''; if ($LASTEXITCODE) { throw "w32tm /resync (code $LASTEXITCODE) : $o" }'; Check = $null }
    Extensions = @{ Name = 'Afficher les extensions de fichiers'; Desc = "Explorateur · compte $env:USERNAME"; Group = 'Poste'; User = $true
                    Script = { Set-UserDword $ExplorerAdv 'HideFileExt' 0 }
                    Check = { (Get-ItemProperty $ExplorerAdv -ErrorAction SilentlyContinue).HideFileExt -eq 0 } }
    Update     = @{ Name = 'Installer les mises à jour Windows'; Desc = 'Recherche, téléchargement et installation · suivi dans l''outil, peut être long'; Group = 'Mises à jour'; Script = $null; Check = $null }
    OemUpdate  = @{ Name = 'Mises à jour du constructeur'; Group = 'Mises à jour'; Script = $null; Check = $null
                    Desc = $(if ($OemTool) { "$($OemTool.Name) · pilotes, BIOS et micrologiciels" } else { "Aucun outil connu pour ce constructeur ($PcMaker)" }) }
    AppsUpdate = @{ Name = 'Mettre à jour les logiciels installés'; Desc = 'winget (Chrome, 7-Zip, Adobe…) et applications du Store · suivi dans l''outil'; Group = 'Mises à jour'; Script = $null; Check = $null }

    Bloat      = @{ Name = 'Désinstaller les applications inutiles'; Desc = 'Xbox, Solitaire, Clipchamp… · choix au clic sur LANCER'; Group = 'Nettoyage et réparation'; Script = $null; Check = $null }
    Uninstall  = @{ Name = 'Désinstaller des logiciels'; Desc = 'Antivirus d''essai, logiciels constructeur ou métier · choix au clic sur LANCER'; Group = 'Nettoyage et réparation'; Script = $null; Check = $null }
    OldProfiles = @{ Name = 'Supprimer des anciens profils'; Desc = 'Profils des comptes qui ne se connectent plus · dernière connexion réelle · choix au clic sur LANCER'; Group = 'Nettoyage et réparation'; Script = $null; Check = $null }
    Repair     = @{ Name = 'Réparation système'; Desc = 'DISM RestoreHealth puis SFC /scannow · 10 à 30 min'; Group = 'Nettoyage et réparation'; Script = $null; Check = $null }
    CleanTemp  = @{ Name = 'Nettoyer les fichiers temporaires'; Desc = 'Temp du compte et de Windows, cache Windows Update'; Group = 'Nettoyage et réparation'; Script = $null; Check = $null }

    IconPC      = New-DesktopIconAction 'Ordinateur (Ce PC)' '{20D04FE0-3AEA-1069-A2D8-08002B30309D}'
    IconUser    = New-DesktopIconAction "Fichiers de l'utilisateur" '{59031a47-3f72-44a7-89c5-5595fe6b30ee}'
    IconNetwork = New-DesktopIconAction 'Réseau' '{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}'
    IconBin     = New-DesktopIconAction 'Corbeille' '{645FF040-5081-101B-9F08-00AA002F954E}' $true
    IconPanel   = New-DesktopIconAction 'Panneau de configuration' '{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}'

    Taskbar     = @{ Name = 'Gérer la barre des tâches'; Desc = 'Épingler / retirer des applications, boutons, alignement · choix au clic sur LANCER'; Group = 'Barre des tâches'; User = $true; Script = $null; Check = $null }

    StartMenu   = @{ Name = 'Gérer le menu Démarrer'; Desc = 'Recommandations, épingles d''après un modèle, nouveaux comptes · choix au clic sur LANCER'; Group = 'Menu Démarrer'; User = $true; Script = $null; Check = $null }

    AdsUser     = @{ Name = 'Supprimer suggestions et publicités'; Desc = "Menu Démarrer, astuces, écran de verrouillage, applications sponsorisées · compte $env:USERNAME"; Group = 'Publicités Windows'; User = $true
                     Script = { Set-UserValues $AdFreeValues }
                     Check  = { $c = Get-ItemProperty "HKCU:\$CdmKey" -ErrorAction SilentlyContinue; $c.SystemPaneSuggestionsEnabled -eq 0 -and $c.SilentInstalledAppsEnabled -eq 0 -and $c.'SubscribedContent-338388Enabled' -eq 0 } }
    AdsSearch   = @{ Name = 'Recherche sans Bing ni actualités'; Desc = "Pas de résultats web ni de « temps forts » dans la recherche · compte $env:USERNAME"; Group = 'Publicités Windows'; User = $true
                     Script = { Set-UserValues $SearchAdValues }
                     Check  = { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -ErrorAction SilentlyContinue).BingSearchEnabled -eq 0 } }
    AdsWidgets  = @{ Name = 'Désactiver les widgets'; Desc = 'Météo et actualités de la barre des tâches, tous les comptes · effet à la prochaine session'; Group = 'Publicités Windows'
                     Script = 'foreach ($p in @(@(''HKLM:\SOFTWARE\Policies\Microsoft\Dsh'', ''AllowNewsAndInterests''), @(''HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds'', ''EnableFeeds''))) { if (-not (Test-Path $p[0])) { New-Item -Path $p[0] -Force | Out-Null }; Set-ItemProperty $p[0] $p[1] 0 -Type DWord }'
                     Check  = { (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -ErrorAction SilentlyContinue).AllowNewsAndInterests -eq 0 } }
    AdsNewUsers = @{ Name = 'Pas de publicités pour les nouveaux comptes'; Desc = 'Mêmes réglages dans le profil par défaut + applications sponsorisées bloquées'; Group = 'Publicités Windows'; Script = $null
                     Check  = { (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -ErrorAction SilentlyContinue).DisableWindowsConsumerFeatures -eq 1 } }

    DefaultApps = @{ Name = 'Applications par défaut'; Desc = 'Navigateur, lecteur PDF, messagerie · compte actuel et nouveaux comptes · choix au clic sur LANCER'; Group = 'Applications par défaut'; Script = $null; Check = $null }

    Browsers    = @{ Name = 'Configurer Edge et Chrome'; Desc = 'Premier lancement, actualités, barre latérale, page de démarrage · choix au clic sur LANCER'; Group = 'Navigateurs'; Script = $null; Check = $null }
}
# Épingles du menu Démarrer (start2.bin) : Windows 11 uniquement.
if ([Environment]::OSVersion.Version.Build -lt 22000) { $SystemActions.Remove('StartMenu') }

# Détection "déjà installé" : mots ignorés dans les noms d'installateurs, et correspondances connues.
$NoiseWords = 'setup', 'install', 'installer', 'webinstall', 'web', 'x64', 'x86', 'win', 'win32', 'win64', 'bit', 'fr', 'en', 'us',
              'full', 'offline', 'online', 'package', 'pkg', 'latest', 'ninite', 'poste', 'serveur'
$InstallAliases = [ordered]@{ '^office' = 'microsoft365|microsoftoffice'; 'ocspackage|ocsinventory|ocsagent' = 'ocsinventory' }
#endregion

