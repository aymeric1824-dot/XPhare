#region Publicités, menu Démarrer et applications par défaut
# Valeurs DWORD « clé|nom|valeur », relatives à la racine d'un compte (HKCU ou profil par défaut).
$CdmKey = 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$AdFreeValues = @(
    "$CdmKey|SystemPaneSuggestionsEnabled|0"         # suggestions du menu Démarrer
    "$CdmKey|SilentInstalledAppsEnabled|0"           # applications sponsorisées installées sans demander
    "$CdmKey|PreInstalledAppsEnabled|0"
    "$CdmKey|PreInstalledAppsEverEnabled|0"
    "$CdmKey|OemPreInstalledAppsEnabled|0"
    "$CdmKey|FeatureManagementEnabled|0"
    "$CdmKey|SoftLandingEnabled|0"                   # astuces
    "$CdmKey|RotatingLockScreenOverlayEnabled|0"     # anecdotes et publicités de l'écran de verrouillage
    "$CdmKey|SubscribedContent-310093Enabled|0"      # écran « Bienvenue » après les mises à jour
    "$CdmKey|SubscribedContent-314563Enabled|0"
    "$CdmKey|SubscribedContent-338387Enabled|0"
    "$CdmKey|SubscribedContent-338388Enabled|0"
    "$CdmKey|SubscribedContent-338389Enabled|0"
    "$CdmKey|SubscribedContent-338393Enabled|0"      # contenu suggéré dans les Paramètres
    "$CdmKey|SubscribedContent-353694Enabled|0"
    "$CdmKey|SubscribedContent-353696Enabled|0"
    "$CdmKey|SubscribedContent-353698Enabled|0"
    'Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo|Enabled|0'
    'Software\Microsoft\Windows\CurrentVersion\Privacy|TailoredExperiencesWithDiagnosticDataEnabled|0'
    'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement|ScoobeSystemSettingEnabled|0'   # « Tirez le meilleur parti de Windows »
    'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested|Enabled|0'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|ShowSyncProviderNotifications|0'   # publicités OneDrive dans l'Explorateur
    'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|Start_IrisRecommendations|0'
    'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|Start_AccountNotifications|0'
)
$SearchAdValues = @(
    'Software\Microsoft\Windows\CurrentVersion\Search|BingSearchEnabled|0'
    'Software\Microsoft\Windows\CurrentVersion\SearchSettings|IsDynamicSearchBoxEnabled|0'
)

# Script qui écrit des valeurs « clé|nom|valeur » sous une racine de registre (HKCU: ou ruche chargée).
function Get-DwordScript([string]$Root, [string[]]$Values) {
    $lines = foreach ($v in $Values) {
        $k, $n, $d = $v.Split('|')
        "Set-XPhareDword $(ConvertTo-PsLiteral "$Root\$k") $(ConvertTo-PsLiteral $n) $d"
    }
    "function Set-XPhareDword(`$k, `$n, [int]`$v) { if (-not (Test-Path -LiteralPath `$k)) { New-Item -Path `$k -Force | Out-Null }; Set-ItemProperty -LiteralPath `$k -Name `$n -Value `$v -Type DWord }`r`n" + ($lines -join "`r`n")
}

function Set-UserValues([string[]]$Values) {
    . ([scriptblock]::Create((Get-DwordScript 'HKCU:' $Values)))
    Update-Shell
}

# Profil par défaut (modèle des nouveaux comptes) : sa ruche est chargée le temps d'un script élevé,
# sous HKEY_USERS\XPhare_Default. Dans $Body, $DefaultProfile désigne le dossier du profil.
$DefaultHive = 'Registry::HKEY_USERS\XPhare_Default'
function Invoke-DefaultProfile([string]$Body) {
    $code = Invoke-Elevated @"
`$DefaultProfile = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList').Default)
reg.exe load 'HKU\XPhare_Default' (Join-Path `$DefaultProfile 'NTUSER.DAT') | Out-Null
if (`$LASTEXITCODE -ne 0) { throw 'Profil par défaut illisible (NTUSER.DAT)' }
try {
$Body
}
finally { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); Start-Sleep -Milliseconds 500; reg.exe unload 'HKU\XPhare_Default' | Out-Null }
"@
    if ($code -ne 0) { throw "Profil par défaut : échec$(if ($script:ElevatedError) { " ($($script:ElevatedError))" } else { " (code $code)" })" }
}

function Set-AdFreeNewUsers {
    $policies = @'
$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
foreach ($n in 'DisableWindowsConsumerFeatures', 'DisableSoftLanding', 'DisableConsumerAccountStateContent') { Set-ItemProperty $k $n 1 -Type DWord }
'@
    Invoke-DefaultProfile ($policies + "`r`n" + (Get-DwordScript $DefaultHive ($AdFreeValues + $SearchAdValues)))
    'Nouveaux comptes sans suggestions, publicités ni applications sponsorisées'
}

# Réglage d'un compte qui n'est pas celui de la session ouverte : confirmation.
function Confirm-OtherAccount([string]$What) {
    if (-not $script:OtherAccount) { return $true }
    $answer = (Show-XMessage ("L'outil tourne avec le compte administrateur $env:USERNAME : « $What » modifiera ce compte, pas celui de $($script:OtherAccount).`n`nOui : continuer quand même`nNon : annuler le lancement (relancer l'outil depuis la session de $($script:OtherAccount))") ("XPhare · $What") ('YesNo') ('Warning'))
    $answer -eq 'Yes'
}

# Menu Démarrer de Windows 11 : réglages de la section Recommandations (clé = libellé, détail, coché par défaut,
# valeur quand la case est cochée), et épingles copiées d'un modèle start2.bin enregistré sur un poste de référence.
$StartOptions = [ordered]@{
    Start_IrisRecommendations  = 'Masquer les conseils et promotions', 'section Recommandations', $true, 0
    Start_AccountNotifications = 'Masquer les notifications du compte Microsoft', 'sauvegarde OneDrive, abonnements…', $true, 0
    Start_TrackProgs           = 'Masquer les applications les plus utilisées', '', $false, 0
    Start_TrackDocs            = 'Masquer les fichiers récents', 'aussi dans l''Explorateur et les listes de raccourcis', $false, 0
    Start_Layout               = 'Plus d''épingles, moins de recommandations', 'Windows 11 22H2 et plus', $false, 1
}
$StartHostDir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
$StartModelDir = Join-Path $RootPath 'Menu Démarrer'

function Get-StartModel {
    $f = Join-Path $StartModelDir 'start2.bin'
    if (Test-Path -LiteralPath $f) { return $f }
    Get-ChildItem -LiteralPath $RootPath -Filter 'start2.bin' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
}

function Get-StartChoice {
    if (-not (Confirm-OtherAccount 'Gérer le menu Démarrer')) { return $null }
    $adv = Get-ItemProperty $ExplorerAdv -ErrorAction SilentlyContinue
    $was = @{}
    $opts = foreach ($k in $StartOptions.Keys) {
        $o = $StartOptions[$k]
        $cur = $adv.$k
        $was[$k] = $null -ne $cur -and $cur -eq $o[3]
        [pscustomobject]@{ Key = $k; Label = $o[0]; Detail = $o[1]; Checked = $(if ($null -ne $cur) { $was[$k] } else { $o[2] }); Enabled = $true }
    }
    $model = Get-StartModel
    $pins = @(
        [pscustomobject]@{ Key = 'ApplyModel'; Label = 'Appliquer le modèle d''épingles'; Enabled = [bool]$model; Checked = [bool]$model
                           Detail = $(if ($model) { "modèle : $model" } else { 'aucun modèle : en enregistrer un depuis un poste de référence' }) }
        [pscustomobject]@{ Key = 'NewUsers'; Label = 'Appliquer aussi aux nouveaux comptes'; Checked = $true; Enabled = $true
                           Detail = 'épingles et réglages ci-dessus, à leur première connexion · droits administrateur' }
        [pscustomobject]@{ Key = 'SaveModel'; Label = 'Enregistrer les épingles de ce compte comme modèle'; Checked = $false; Enabled = $true
                           Detail = "dans $StartModelDir, pour les autres postes (remplace l'application du modèle)" }
    )
    $r = Show-ChoiceDialog 'Menu Démarrer' "Compte $env:USERNAME. Les épingles se disposent une fois à la main sur un poste de référence, puis s'enregistrent comme modèle." @(
        @{ Header = 'Recommandations'; Choices = @($opts) }
        @{ Header = 'Épingles'; Choices = $pins })
    if (-not $r) { return $null }
    @{ Choices = $r; Was = $was; Model = $model }
}

function Set-StartMenu($Prep) {
    $r = $Prep.Choices
    $done = @()
    $values = @()
    $changed = 0
    foreach ($k in $StartOptions.Keys) {
        $on = $StartOptions[$k][3]
        $v = if ($r[$k]) { $on } else { [int](-not $on) }
        $values += "Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced|$k|$v"
        if ($r[$k] -ne $Prep.Was[$k]) { Set-UserDword $ExplorerAdv $k $v; $changed++ }
    }
    if ($changed) { $done += "$changed réglage(s) modifié(s)" }

    $model = $null
    if ($r.SaveModel) {
        $src = Join-Path $StartHostDir 'start2.bin'
        if (-not (Test-Path -LiteralPath $src)) { throw "Épingles du menu Démarrer introuvables pour ce compte ($src)" }
        New-Item -ItemType Directory -Path $StartModelDir -Force -ErrorAction Stop | Out-Null
        Copy-Item -LiteralPath $src -Destination (Join-Path $StartModelDir 'start2.bin') -Force -ErrorAction Stop
        $done += "modèle enregistré dans $StartModelDir"
    }
    elseif ($r.ApplyModel -and $Prep.Model) {
        # Copie locale : un processus élevé ne voit pas les lecteurs réseau du compte.
        $model = Join-Path $WorkDir 'start2.bin'
        Copy-Item -LiteralPath $Prep.Model -Destination $model -Force -ErrorAction Stop
        $dst = Join-Path $StartHostDir 'start2.bin'
        $bak = "$dst.xphare.bak"
        if ((Test-Path -LiteralPath $dst) -and -not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $dst -Destination $bak -ErrorAction Stop }
        # Le menu Démarrer relit le fichier en redémarrant (il se relance seul).
        Get-SessionProcess StartMenuExperienceHost | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 400
        New-Item -ItemType Directory -Path $StartHostDir -Force -ErrorAction Stop | Out-Null
        Copy-Item -LiteralPath $model -Destination $dst -Force -ErrorAction Stop
        $done += 'modèle d''épingles appliqué'
    }
    if ($r.NewUsers) {
        $body = Get-DwordScript $DefaultHive $values
        if ($model) {
            # La copie locale est dans un dossier modifiable par tous : le processus administrateur la lit
            # en mémoire et vérifie son empreinte avant de l'écrire dans le profil des nouveaux comptes.
            $sha = (Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash
            $body += @"

`$bytes = [IO.File]::ReadAllBytes($(ConvertTo-PsLiteral $model))
`$h = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash(`$bytes)).Replace('-', '')
if (`$h -ne '$sha') { throw 'Modèle de menu Démarrer modifié pendant la copie : non appliqué aux nouveaux comptes' }
`$d = Join-Path `$DefaultProfile 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
New-Item -ItemType Directory -Path `$d -Force | Out-Null
[IO.File]::WriteAllBytes((Join-Path `$d 'start2.bin'), `$bytes)
"@
        }
        Invoke-DefaultProfile $body
        $done += 'nouveaux comptes configurés'
    }
    if (-not $done.Count) { return 'Aucun changement' }
    $text = $done -join ' · '
    $text.Substring(0, 1).ToUpper() + $text.Substring(1)
}

# Applications par défaut des nouveaux comptes (DISM /Import-DefaultAppAssociations). Windows protège le choix
# des comptes existants : il ne se règle qu'à la main. Catégorie = extensions et protocoles, applications
# proposées (libellé = motif du nom dans HKLM\SOFTWARE\RegisteredApplications).
$DefaultAppCatalog = [ordered]@{
    'Navigateur'  = @{ Assoc = '.htm', '.html', 'http', 'https'; Apps = [ordered]@{ 'Google Chrome' = '^Google Chrome'; 'Mozilla Firefox' = '^Firefox'; 'Microsoft Edge' = '^Microsoft Edge$' } }
    'Lecteur PDF' = @{ Assoc = @('.pdf'); Apps = [ordered]@{ 'Adobe Acrobat' = 'Acrobat'; 'Microsoft Edge' = '^Microsoft Edge$' } }
    'Messagerie'  = @{ Assoc = @('mailto'); Apps = [ordered]@{ 'Outlook (classique)' = 'Outlook' } }
}

# Applications déclarées à Windows, avec leurs associations (extension ou protocole -> ProgId).
function Get-RegisteredApps {
    $reg = Get-ItemProperty 'HKLM:\SOFTWARE\RegisteredApplications' -ErrorAction SilentlyContinue
    if (-not $reg) { return }
    foreach ($p in $reg.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' }) {
        $map = @{}
        foreach ($sub in 'FileAssociations', 'URLAssociations') {
            $a = Get-ItemProperty -LiteralPath "HKLM:\$($p.Value)\$sub" -ErrorAction SilentlyContinue
            if (-not $a) { continue }
            foreach ($q in $a.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' }) { $map[$q.Name.ToLower()] = "$($q.Value)" }
        }
        [pscustomobject]@{ Name = $p.Name; Map = $map }
    }
}

function Find-RegisteredApp($Registered, [string]$Pattern, [string[]]$Assoc) {
    foreach ($a in $Registered) {
        if ($a.Name -notmatch $Pattern) { continue }
        if (@($Assoc | Where-Object { $a.Map.ContainsKey($_) }).Count) { return $a }
    }
}

# Nom affiché dans Paramètres et dans la fenêtre de choix, par application du catalogue (motif).
$DefaultAppDisplay = @{ 'Google Chrome' = 'Chrome'; 'Mozilla Firefox' = 'Firefox'; 'Microsoft Edge' = 'Edge'; 'Adobe Acrobat' = 'Acrobat'; 'Outlook (classique)' = 'Outlook' }

# Choix actuel du compte pour une extension (.pdf) ou un protocole (http) : ProgId, ou rien.
function Get-UserChoiceProgId([string]$Assoc) {
    $base = if ($Assoc.StartsWith('.')) { "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Assoc" } else { "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$Assoc" }
    foreach ($k in 'UserChoiceLatest', 'UserChoice') {
        $v = (Get-ItemProperty -LiteralPath "$base\$k" -ErrorAction SilentlyContinue).ProgId
        if ($v) { return "$v" }
    }
}

# Compte actuel : Windows refuse qu'un programme écrive ce choix (protégé, et bloqué pour .pdf, http, https sur
# Windows 11). Il est donc fait comme un utilisateur le ferait, dans Paramètres, par l'automatisation d'interface de
# Windows : page de l'application (identifiants stables, indépendants de la langue), entrée de l'extension, choix de
# l'application dans la fenêtre « Ouvrir avec », « Définir par défaut ». Le résultat est relu dans le registre : un
# réglage qui n'a pas pris est signalé, jamais annoncé comme fait. Poste déverrouillé, sans toucher la souris.
function Set-UserDefaultAppsBySettings($Plan) {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
    $A = [Windows.Automation.AutomationElement]; $S = [Windows.Automation.TreeScope]; $T = [Windows.Automation.Condition]::TrueCondition
    $findWin = { @($A::RootElement.FindAll($S::Children, $T) | Where-Object { $_.Current.ClassName -eq 'ApplicationFrameWindow' -and $_.Current.Name -match '^(Paramètres|Settings)$' })[0] }
    $byId = { param($Root, [string]$Id) if ($Root) { $Root.FindFirst($S::Descendants, (New-Object Windows.Automation.PropertyCondition $A::AutomationIdProperty, $Id)) } }
    $wait = { param([scriptblock]$Get, [int]$Sec) for ($i = 0; $i -lt $Sec * 4; $i++) { $x = & $Get; if ($x) { return $x }; Start-Sleep -Milliseconds 250 } }
    $invoke = { param($El) $b = & $byId $El 'EntityItemButton'; if (-not $b) { $b = $El }; $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
    # Liste virtualisée : défilement jusqu'à ce que l'élément voulu existe.
    $scrollTo = { param($Win, [string]$Id)
        $x = & $byId $Win $Id; if ($x) { return $x }
        $lists = @($Win.FindAll($S::Descendants, (New-Object Windows.Automation.PropertyCondition $A::ControlTypeProperty, [Windows.Automation.ControlType]::List)))
        foreach ($l in $lists) {
            $sp = try { $l.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern) } catch { $null }
            if (-not $sp) { continue }
            for ($k = 0; $k -lt 40; $k++) {
                $x = & $byId $Win $Id; if ($x) { return $x }
                if ($sp.Current.VerticalScrollPercent -ge 99.9) { break }
                try { $sp.ScrollVertical([Windows.Automation.ScrollAmount]::LargeIncrement) } catch { break }
                Start-Sleep -Milliseconds 300
            }
        }
        & $byId $Win $Id }
    $results = @()
    $opened = $false
    try {
        foreach ($p in $Plan) {
            $want = $p.ProgId
            if ((Get-UserChoiceProgId $p.Assoc) -eq $want) { $results += [pscustomobject]@{ Assoc = $p.Assoc; App = $p.Label; Ok = $true; Note = 'déjà réglé' }; continue }
            $note = ''; $dlg = $null
            try {
                Start-Process 'ms-settings:defaultapps'
                $opened = $true
                $key = if ($p.Assoc.StartsWith('.')) { $p.Assoc } else { $p.Assoc.ToUpper() }
                $ids = foreach ($scope in 'Machine', 'User') { @{ App = "SystemSettings_DefaultApps_App_$($scope)_$($p.Reg)_ButtonEntityItem"; Ext = "SystemSettings_DefaultApps_App_$($scope)_$($p.Reg)$($key)DefaultAssociation_ButtonEntityItem" } }
                # Page générale, ou page de l'application déjà affichée (dernière page visitée). Paramètres peut être lent.
                $first = & $wait { $w = & $findWin; foreach ($i in $ids) { $x = & $byId $w $i.Ext; if ($x) { return $x }; $x = & $byId $w $i.App; if ($x) { return $x } } } 90
                if (-not $first) {
                    # Application plus bas dans la liste : zone « Rechercher des applications » (filtre la liste).
                    $w = & $findWin
                    $box = if ($w) { @($w.FindAll($S::Descendants, (New-Object Windows.Automation.PropertyCondition $A::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)) | Where-Object { $_.Current.Name -match 'applications|apps' })[0] }
                    if ($box) { $box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($p.Label); Start-Sleep -Seconds 2 }
                    $first = & $wait { $w = & $findWin; foreach ($i in $ids) { $x = & $byId $w $i.App; if ($x) { return $x } } } 10
                }
                if (-not $first) { throw "« $($p.Label) » introuvable dans Paramètres" }
                $idExt = ($ids | Where-Object { $first.Current.AutomationId -in $_.App, $_.Ext } | Select-Object -First 1).Ext
                if ($first.Current.AutomationId -ne $idExt) { & $invoke $first }
                $entry = & $wait { $w = & $findWin; if ($w) { & $scrollTo $w $idExt } } 20
                if (-not $entry) { throw "$($p.Assoc) introuvable sur la page de $($p.Label)" }
                $before = @($A::RootElement.FindAll($S::Children, $T) | ForEach-Object { $_.Current.NativeWindowHandle })
                & $invoke $entry
                # Fenêtre de choix (« Ouvrir avec ») : nouvelle fenêtre, ou affichée dans Paramètres.
                $dlg = & $wait { foreach ($w in $A::RootElement.FindAll($S::Children, $T)) { if ($before -notcontains $w.Current.NativeWindowHandle) { return $w } }; $null } 10
                if (-not $dlg) { $dlg = & $findWin }
                Start-Sleep -Milliseconds 800
                $pattern = $DefaultAppDisplay[$p.Label]; if (-not $pattern) { $pattern = [regex]::Escape($p.Label) }
                $item = @($dlg.FindAll($S::Descendants, $T) | Where-Object { $_.Current.ControlType -in [Windows.Automation.ControlType]::ListItem, [Windows.Automation.ControlType]::Button -and $_.Current.Name -match $pattern -and $_.Current.Name -notmatch 'Choisir|Choose|Rechercher|Search' })[0]
                if (-not $item) { throw "$($p.Label) absent de la fenêtre de choix" }
                $sel = try { $item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern) } catch { $null }
                if ($sel) { $sel.Select() } else { $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
                Start-Sleep -Milliseconds 600
                $ok = @($dlg.FindAll($S::Descendants, (New-Object Windows.Automation.PropertyCondition $A::ControlTypeProperty, [Windows.Automation.ControlType]::Button)) | Where-Object { $_.Current.Name -match '^(Définir par défaut|Set default|OK)$' -and $_.Current.IsEnabled })[0]
                if ($ok) { $ok.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
                for ($i = 0; $i -lt 12 -and (Get-UserChoiceProgId $p.Assoc) -ne $want; $i++) { Start-Sleep -Milliseconds 500 }
            }
            catch { $note = "$($_.Exception.Message)"; if ($dlg) { try { $dlg.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close() } catch { Write-Log "  Choix de l'application laissé ouvert : $($_.Exception.Message)" 'WARN' } } }
            $got = Get-UserChoiceProgId $p.Assoc
            $results += [pscustomobject]@{ Assoc = $p.Assoc; App = $p.Label; Ok = ($got -eq $want); Note = $(if ($got -eq $want) { 'réglé' } elseif ($note) { $note } else { "Windows a gardé $got" }) }
        }
    }
    finally {
        if ($opened) { $w = & $findWin; if ($w) { try { ($w.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)).Close() } catch { } } }
    }
    $results
}

function Get-DefaultAppsChoice {
    $reg = @(Get-RegisteredApps)
    $groups = foreach ($cat in $DefaultAppCatalog.Keys) {
        $def = $DefaultAppCatalog[$cat]
        $picked = $false
        $choices = foreach ($label in $def.Apps.Keys) {
            $app = Find-RegisteredApp $reg $def.Apps[$label] $def.Assoc
            # Première application installée cochée, sauf Edge (déjà celle de Windows).
            $check = [bool]$app -and -not $picked -and $label -notmatch 'Edge'
            if ($check) { $picked = $true }
            [pscustomobject]@{ Key = "$cat|$label"; Label = $label; Checked = $check; Enabled = $true
                               Detail = $(if ($app) { 'installé' } else { 'pas encore installé : appliqué s''il l''est au moment de cette étape' }) }
        }
        @{ Header = $cat; Choices = @($choices); Single = $true }
    }
    $options = @{ Header = 'Options'; Choices = @(
        [pscustomobject]@{ Key = 'Enforce'; Label = 'Réappliquer à chaque ouverture de session'; Checked = $false; Enabled = $true
                           Detail = 'stratégie Windows, suivie par un poste membre d''un domaine : les utilisateurs ne peuvent plus changer' }
        [pscustomobject]@{ Key = 'CurrentUser'; Label = "Régler aussi le compte actuel ($env:USERNAME)"; Checked = $true; Enabled = $true
                           Detail = 'Paramètres est piloté automatiquement en fin de panier : poste déverrouillé, ne pas toucher la souris' }) }
    $r = Show-ChoiceDialog 'Applications par défaut' 'Une application par catégorie, aucune cochée = inchangé. Pour les nouveaux comptes (première connexion) et, coché ci-dessous, pour le compte actuel.' (@($groups) + $options)
    if (-not $r) { return $null }
    @{ Choices = $r }
}

function Set-DefaultApps($Prep) {
    $r = $Prep.Choices
    $reg = @(Get-RegisteredApps)   # relu : logiciels installés entre-temps par le panier
    $assoc = @()
    $plan = @()
    $done = @()
    foreach ($cat in $DefaultAppCatalog.Keys) {
        $def = $DefaultAppCatalog[$cat]
        foreach ($label in $def.Apps.Keys) {
            if (-not $r["$cat|$label"]) { continue }
            $app = Find-RegisteredApp $reg $def.Apps[$label] $def.Assoc
            if (-not $app) { Write-Log "  $label n'est pas installé : $($cat.ToLower()) inchangé" 'WARN'; continue }
            foreach ($a in $def.Assoc | Where-Object { $app.Map.ContainsKey($_) }) {
                $assoc += '  <Association Identifier="{0}" ProgId="{1}" ApplicationName="{2}" />' -f $a, [Security.SecurityElement]::Escape($app.Map[$a]), [Security.SecurityElement]::Escape($label)
                $plan += [pscustomobject]@{ Assoc = $a; ProgId = $app.Map[$a]; Label = $label; Reg = $app.Name }
            }
            $done += "$($cat.ToLower()) $label"
            break   # une seule application par catégorie
        }
    }
    if (-not $assoc.Count) { return 'Aucune application à associer' }
    $xml = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`r`n<DefaultAssociations>`r`n$($assoc -join "`r`n")`r`n</DefaultAssociations>"
    $policy = if ($r.Enforce) { "if (-not (Test-Path `$k)) { New-Item -Path `$k -Force | Out-Null }; Set-ItemProperty `$k DefaultAssociationsConfiguration `$f" }
              else { "if ((Get-ItemProperty `$k -ErrorAction SilentlyContinue).DefaultAssociationsConfiguration -in `$f, (Join-Path `$env:ProgramData '$($LegacyName)\Associations.xml')) { Remove-ItemProperty `$k -Name DefaultAssociationsConfiguration }" }
    # Fichier relu à chaque ouverture de session quand la stratégie est posée : dossier administrateur.
    $code = Invoke-Elevated @"
$AdminDirScript
`$f = Join-Path `$adm 'Associations.xml'
[IO.File]::WriteAllText(`$f, @'
$xml
'@, (New-Object Text.UTF8Encoding `$false))
`$out = dism.exe /Online "/Import-DefaultAppAssociations:`$f"
if (`$LASTEXITCODE -ne 0) { throw "DISM : code `$LASTEXITCODE `$((`$out | Where-Object { `$_ -match 'Erreur|Error' }) -join ' ')" }
`$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
$policy
"@
    if ($code -ne 0) { throw "Import des associations : échec$(if ($script:ElevatedError) { " ($($script:ElevatedError))" } else { " (code $code)" })" }
    $text = "Nouveaux comptes : $($done -join ', ')$(if ($r.Enforce) { ' · réappliqué à chaque session' })"
    if (-not $r.CurrentUser) { return $text }
    # Compte actuel, par Paramètres. Outil lancé avec un autre compte que celui de la session : impossible d'ici.
    if ($script:OtherAccount) { throw "$text · compte $($script:OtherAccount) non réglé : l'outil tourne avec le compte $env:USERNAME. Solution : relancer « Applications par défaut » depuis la session de $($script:OtherAccount)" }
    Write-Log "  Compte $env:USERNAME : réglage dans Paramètres (ne pas toucher la souris)…"
    $res = @(Set-UserDefaultAppsBySettings $plan)
    $bad = @($res | Where-Object { -not $_.Ok })
    $per = ($res | Group-Object App | ForEach-Object { "$($_.Name) $(if (@($_.Group | Where-Object { -not $_.Ok }).Count) { '(incomplet)' } else { '✓' })" }) -join ', '
    $text += " · compte $env:USERNAME : $per"
    if ($bad.Count) {
        throw "$text · non réglé : $(($bad | ForEach-Object { "$($_.Assoc) ($($_.Note))" }) -join ', ') · Solution : Paramètres › Applications › Applications par défaut › $(($bad | ForEach-Object App | Select-Object -Unique) -join ', '), choisir l'application pour ces types, puis relancer l'élément pour vérifier"
    }
    $text
}
#endregion

