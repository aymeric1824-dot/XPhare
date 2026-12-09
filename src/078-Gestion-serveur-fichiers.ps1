#region Gestion du serveur : sessions et fichiers ouverts, partages et droits, clichés instantanés
# Vues de la section GÉRER (cadre : 439-Interface-gestion-serveur.ps1). Ce module crée $ManageViews.
$ManageViews = [ordered]@{}

# --- Sessions et fichiers ouverts ---------------------------------------------------------------------------------

function Read-ManageSessions {
    $err = @()
    $rds = @(ConvertFrom-QuserOutput @(& quser.exe 2>$null))
    $smb = @(try { Get-SmbSession -ErrorAction Stop | Select-Object SessionId, ClientComputerName, ClientUserName, NumOpens, SecondsIdle } catch { $err += "connexions aux partages : $($_.Exception.Message)" })
    $files = @(try { Get-SmbOpenFile -ErrorAction Stop | Select-Object -First 1000 FileId, Path, ClientUserName, ClientComputerName } catch { $err += "fichiers ouverts : $($_.Exception.Message)" })
    @{ Rds = $rds; Smb = $smb; Files = $files; Errors = $err; Me = [Diagnostics.Process]::GetCurrentProcess().SessionId }
}

function Format-IdleTime([int]$Minutes) {
    if ($Minutes -lt 1) { 'active' } elseif ($Minutes -lt 60) { "inactive depuis $Minutes min" } elseif ($Minutes -lt 1440) { 'inactive depuis {0} h {1:00}' -f [math]::Floor($Minutes / 60), ($Minutes % 60) } else { "inactive depuis $([math]::Floor($Minutes / 1440)) j" }
}

function Get-ManageSessionsSections($Info) {
    # Erreur de lecture rattachée à sa propre liste : une liste illisible n'affiche pas « aucun… ».
    $noteOf = { param($prefix) $e = @(@($Info.Errors) | Where-Object { "$_" -like "$prefix*" }); if ($e.Count) { "Lecture incomplète : $(($e | ForEach-Object { "$_".Trim().TrimEnd('.') }) -join ' ; ')" } }
    $denied = & $noteOf 'connexions aux partages'
    $filesDenied = & $noteOf 'fichiers ouverts'
    $rds = foreach ($s in @($Info.Rds)) {
        $mine = $s.Id -eq $Info.Me
        $d = @{ User = $s.User; Id = $s.Id }
        $acts = @(
            @{ Label = 'Message'; Name = "Message à $($s.User)"; Data = $d
               Prepare = { param($d) $t = Show-XInput "Message affiché à l'écran de $($d.User) :" 'XPhare · Message' ''; if ($t) { $d + @{ Text = $t } } }
               Confirm = { param($d) "Envoyer ce message à $($d.User) ?`n`n« $($d.Text) »" }
               Do = { param($d) Invoke-ManageScript "& msg.exe $($d.Id) /TIME:600 $(ConvertTo-PsLiteral $d.Text); if (`$LASTEXITCODE) { throw 'message refusé par Windows' }" "Message à $($d.User)"; 'Message envoyé' } })
        if (-not $mine -and -not $s.Disconnected) {
            $acts += @{ Label = 'Déconnecter'; Name = "Déconnecter la session de $($s.User)"; Data = $d
                        Confirm = { param($d) "Déconnecter la session de $($d.User) ?`n`nLa session reste ouverte sur le serveur (programmes et documents gardés) : $($d.User) la retrouve en se reconnectant." }
                        Do = { param($d) Invoke-ManageScript "& tsdiscon.exe $($d.Id); if (`$LASTEXITCODE) { throw 'déconnexion refusée par Windows' }" "Déconnexion de $($d.User)"; 'Session déconnectée' } }
        }
        if (-not $mine) {
            $acts += @{ Label = 'Fermer la session'; Name = "Fermer la session de $($s.User)"; Data = $d
                        Confirm = { param($d) "Fermer la session de $($d.User) ?`n`nSes programmes sont fermés de force : tout travail non enregistré est perdu. Prévenir l'utilisateur avant (bouton Message)." }
                        Do = { param($d) Invoke-ManageScript "& logoff.exe $($d.Id); if (`$LASTEXITCODE) { throw 'fermeture refusée par Windows' }" "Fermeture de la session de $($d.User)"; 'Session fermée' } }
        }
        @{ Title = "$($s.User)$(if ($mine) { ' (votre session)' })"; Detail = "session $($s.Id) · $(if ($s.Disconnected) { 'déconnectée' } else { 'connectée' }) · $(Format-IdleTime $s.IdleMinutes)"
           State = $(if ($s.Disconnected -and $s.IdleMinutes -gt 1440) { 'warn' } else { 'ok' }); Actions = $acts }
    }
    $smb = foreach ($s in @($Info.Smb | Sort-Object ClientUserName)) {
        $d = @{ Id = [uint64]$s.SessionId; User = "$($s.ClientUserName)"; From = "$($s.ClientComputerName)" }
        @{ Title = "$($s.ClientUserName)"; Detail = "depuis $($s.ClientComputerName) · $($s.NumOpens) fichier(s) ouvert(s) · $(Format-IdleTime ([int]($s.SecondsIdle / 60)))"; State = 'ok'
           Actions = @(@{ Label = 'Fermer la connexion'; Name = "Fermer la connexion de $($d.User) ($($d.From))"; Data = $d
                          Confirm = { param($d) "Fermer la connexion de $($d.User) depuis $($d.From) ?`n`nLes fichiers qu'il a ouverts sur les partages sont fermés de force : ses modifications non enregistrées sont perdues. Le poste se reconnecte seul au prochain accès." }
                          Do = { param($d) Invoke-ManageScript "Close-SmbSession -SessionId $($d.Id) -Force -ErrorAction Stop" "Fermeture de la connexion de $($d.User)"; 'Connexion fermée' } }) }
    }
    $files = foreach ($f in @($Info.Files | Sort-Object Path)) {
        $d = @{ Id = [uint64]$f.FileId; Path = "$($f.Path)"; User = "$($f.ClientUserName)" }
        @{ Title = (Split-Path "$($f.Path)" -Leaf); Detail = "$($f.Path) · $($f.ClientUserName) depuis $($f.ClientComputerName)"; State = 'info'
           Actions = @(@{ Label = 'Fermer le fichier'; Name = "Fermer $(Split-Path $d.Path -Leaf) ($($d.User))"; Data = $d
                          Confirm = { param($d) "Fermer de force « $($d.Path) » ouvert par $($d.User) ?`n`nÀ faire quand le fichier est bloqué (« déjà ouvert par… »). Les modifications non enregistrées de $($d.User) dans ce fichier sont perdues." }
                          Do = { param($d) Invoke-ManageScript "Close-SmbOpenFile -FileId $($d.Id) -Force -ErrorAction Stop" "Fermeture de $($d.Path)"; 'Fichier fermé' } }) }
    }
    $all = @{ Label = 'Message à tous'; Name = 'Message à tous les utilisateurs connectés'; Data = @{}
              Prepare = { param($d) $t = Show-XInput 'Message affiché à l''écran de tous les utilisateurs connectés au serveur :' 'XPhare · Message à tous' ''; if ($t) { @{ Text = $t } } }
              Confirm = { param($d) "Envoyer ce message à TOUS les utilisateurs connectés au serveur ?`n`n« $($d.Text) »" }
              Do = { param($d) Invoke-ManageScript "& msg.exe * /TIME:600 $(ConvertTo-PsLiteral $d.Text)" 'Message à tous'; 'Message envoyé' } }
    @(
        @{ Header = 'SESSIONS SUR LE SERVEUR (BUREAU À DISTANCE ET CONSOLE)'; Rows = @($rds); Empty = 'Aucune session ouverte.'; Actions = @($all) }
        @{ Header = 'CONNEXIONS AUX PARTAGES'; Note = $denied; Rows = @($smb); Empty = 'Aucun poste connecté aux partages.' }
        @{ Header = 'FICHIERS OUVERTS SUR LES PARTAGES'; Note = $filesDenied; Rows = @($files); Empty = 'Aucun fichier ouvert.' }
    )
}

$ManageViews['Sessions'] = @{ Label = 'Sessions et fichiers ouverts'; Title = 'Sessions'; Sub = 'fichiers ouverts'; Glyph = 'E7F4'; Order = 10
    Intro = 'qui est connecté, fichiers ouverts sur les partages ; déconnecter, fermer, prévenir.'
    Available = { $true }; Read = 'Read-ManageSessions'; Functions = @('Read-ManageSessions', 'ConvertFrom-QuserOutput'); Build = 'Get-ManageSessionsSections'
    Tools = @('fsmgmt.msc', 'compmgmt.msc') }

# --- Partages et droits -------------------------------------------------------------------------------------------

# Droits NTFS lisibles : niveau le plus parlant pour un technicien (droits génériques des entrées « créateur » compris).
function ConvertTo-NtfsRightLabel([int64]$Rights) {
    if ($Rights -band 0x10000000 -or ($Rights -band 0x1F01FF) -eq 0x1F01FF) { return 'Contrôle total' }
    if ($Rights -band 0x40000000 -or (($Rights -band 0x10000) -and ($Rights -band 0x2))) { return 'Modification' }
    if ($Rights -band 0x6) { return 'Écriture' }
    if ($Rights -band [int64]0x80000000 -or $Rights -band 0x1) { return 'Lecture' }
    'Spécial'
}

# Résumé « qui : droit », le plus fort par compte ; Système et Créateur propriétaire omis (présents partout).
function Format-NtfsAccess($Access) {
    $rank = @{ 'Contrôle total' = 4; 'Modification' = 3; 'Écriture' = 2; 'Lecture' = 1; 'Spécial' = 0 }
    $deny = [ordered]@{}
    $best = [ordered]@{}
    foreach ($a in @($Access | Where-Object { $_ -and $_.Sid -notin 'S-1-5-18', 'S-1-3-0' })) {
        $label = ConvertTo-NtfsRightLabel $a.Rights
        $who = ($a.Who -split '\\')[-1]
        if ($a.Type -eq 'Deny') { $deny[$who] = @(@($deny[$who]) + $label | Where-Object { $_ } | Select-Object -Unique); continue }
        if (-not $best.Contains($who) -or ($rank[$label] -gt $rank[$best[$who]])) { $best[$who] = $label }
    }
    @(@($deny.Keys | ForEach-Object { "$_ : refusé ($($deny[$_] -join ', '))" }) + @($best.Keys | Sort-Object { - $rank[$best[$_]] } | ForEach-Object { "$_ : $($best[$_])" })) -join ' · '
}

function Read-ManageShares {
    @(foreach ($s in @(Get-SmbShare -ErrorAction Stop | Where-Object { -not $_.Special -and "$($_.ShareType)" -eq 'FileSystemDirectory' })) {
        $share = @(try { Get-SmbShareAccess -Name $s.Name -ErrorAction Stop | ForEach-Object { "$((("$($_.AccountName)") -split '\\')[-1]) : $(switch ("$($_.AccessRight)") { 'Full' { 'contrôle total' } 'Change' { 'modification' } 'Read' { 'lecture' } default { "$_" } })$(if ("$($_.AccessControlType)" -eq 'Deny') { ' (refusé)' })" } } catch { })
        $ntfs = @(try {
            (Get-Acl -LiteralPath $s.Path -ErrorAction Stop).Access | ForEach-Object {
                $sid = try { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { "$($_.IdentityReference)" }
                [pscustomobject]@{ Who = "$($_.IdentityReference)"; Sid = $sid; Rights = [int64]$_.FileSystemRights; Type = "$($_.AccessControlType)" }
            } } catch { })
        [pscustomobject]@{ Name = "$($s.Name)"; Path = "$($s.Path)"; Description = "$($s.Description)"; Users = [int]$s.CurrentUsers
                           Abe = "$($s.FolderEnumerationMode)" -eq 'AccessBased'; Share = $share; Ntfs = $ntfs; System = "$($s.Name)" -in 'NETLOGON', 'SYSVOL' }
    })
}

function Get-ManageSharesSections($Info) {
    $rows = foreach ($s in @($Info | Sort-Object System, Name)) {
        $everyone = @($s.Ntfs | Where-Object { $_.Sid -eq 'S-1-1-0' -and $_.Type -eq 'Allow' -and (ConvertTo-NtfsRightLabel $_.Rights) -in 'Contrôle total', 'Modification', 'Écriture' })
        $path = $s.Path
        @{ Title = "\\$env:COMPUTERNAME\$($s.Name)$(if ($s.System) { '  (partage de l''annuaire)' })"
           Detail = "$($s.Path)$(if ($s.Description) { " · $($s.Description)" }) · $($s.Users) connexion(s)$(if ($s.Abe) { ' · dossiers masqués selon les droits' })`nPartage : $(if (@($s.Share).Count) { @($s.Share) -join ' · ' } else { 'illisible' })`nDossier (NTFS) : $(if (@($s.Ntfs).Count) { Format-NtfsAccess $s.Ntfs } else { 'illisible' })"
           State = $(if ($everyone.Count -and -not $s.System) { 'warn' } elseif ($s.System) { 'info' } else { 'ok' })
           Actions = @(@{ Label = 'Ouvrir'; Name = "Ouvrir $path"; Direct = $true; Data = $path; Do = { param($p) Start-Process explorer.exe -ArgumentList "`"$p`"" } }) }
    }
    $create = @{ Label = 'Créer un partage'; Name = 'Créer un partage'; Data = @{}; Prepare = { param($d) Get-NewShareChoice }
                 Confirm = { param($d) "Créer le partage \\$env:COMPUTERNAME\$($d.Name) ?`n`nDossier : $($d.Path)$(if (-not (Test-Path -LiteralPath $d.Path)) { ' (créé)' })`nModification : $($d.WhoLabel)`nContrôle total : administrateurs`n$(if ($d.Abe) { 'Chaque utilisateur ne voit que les dossiers auxquels il a accès.' })`n`nLes droits déjà présents sur le dossier sont gardés." }
                 Do = { param($d) Invoke-ManageScript (New-ShareScript $d) "Création du partage $($d.Name)"; "Partage \\$env:COMPUTERNAME\$($d.Name) créé" } }
    @(@{ Header = 'PARTAGES DU SERVEUR'; Rows = @($rows); Empty = 'Aucun partage de dossier.'; Actions = @($create)
         Note = 'Droits du partage et droits du dossier (NTFS) : l''accès réel est le plus restrictif des deux. Point orange : « Tout le monde » peut modifier le dossier.' })
}

# Questions de « Créer un partage » : dossier, nom, comptes autorisés à modifier, dossiers masqués selon les droits.
function Get-NewShareChoice {
    $path = Select-XFolder 'Dossier à partager (bouton « Créer un dossier » pour un nouveau dossier) :'
    if (-not $path) { return $null }
    if ($path -notmatch '^[A-Za-z]:\\') { [void](Show-XMessage 'Choisir un dossier d''un disque du serveur (pas un dossier réseau).' 'XPhare · Créer un partage' 'OK' 'Warning'); return $null }
    # Racine d'un disque ou dossier de Windows : le droit « Modifier » des utilisateurs y serait dangereux.
    $sys = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) | Where-Object { $_ }
    $norm = $path.TrimEnd('\')
    if ($norm -match '^[A-Za-z]:$' -or $norm -ieq "$env:SystemDrive\Users" -or @($sys | Where-Object { $norm -ieq $_ -or $norm -like "$_\*" }).Count) {
        [void](Show-XMessage "« $path » ne peut pas être partagé : racine d'un disque ou dossier de Windows.`n`nCréer ou choisir un dossier dédié (exemple : D:\Partages\Compta)." 'XPhare · Créer un partage' 'OK' 'Warning'); return $null
    }
    $name = Split-Path $path -Leaf
    while ($true) {
        $name = Show-XInput 'Nom du partage (tel que les postes le verront) :' 'XPhare · Créer un partage' $name
        if (-not $name) { return $null }
        if ($name -match '^[^\\/\[\]:|<>+=;,?*"]{1,80}$' -and -not (Get-SmbShare -Name $name -ErrorAction SilentlyContinue)) { break }
        [void](Show-XMessage "Nom invalide ou déjà utilisé : $name" 'XPhare · Créer un partage' 'OK' 'Warning')
    }
    $who = @([pscustomobject]@{ Key = 'S-1-5-11'; Label = 'Utilisateurs authentifiés'; Detail = 'tous les comptes (du domaine ou du serveur)'; Checked = $true; Enabled = $true })
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
    # Groupe « Utilisateurs du domaine » (RID 513) : SID du domaine du compte connecté, s'il est un compte du domaine.
    if ($env:USERDOMAIN -ne $env:COMPUTERNAME -and (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).PartOfDomain -and $me.AccountDomainSid) {
        $who += [pscustomobject]@{ Key = "$($me.AccountDomainSid.Value)-513"; Label = 'Utilisateurs du domaine'; Detail = 'tous les comptes du domaine'; Checked = $false; Enabled = $true }
    }
    if ($HasAdModule) {
        $t = Read-AdInBackground { Get-AdTargets }
        if ($t) { $who += @($t[0].Groups | ForEach-Object { [pscustomobject]@{ Key = "nt:$env:USERDOMAIN\$($_.Name)"; Label = $_.Name; Detail = $_.Description; Checked = $false; Enabled = $true } }) }
    }
    $r = Show-ChoiceDialog "Accès à $name" 'Comptes autorisés à créer et modifier des fichiers dans ce partage (les administrateurs ont toujours le contrôle total).' @(
        @{ Header = 'Modification'; Single = $true; Choices = $who }
        @{ Header = 'Option'; NoAll = $true; Choices = @([pscustomobject]@{ Key = 'abe'; Label = 'Masquer les dossiers inaccessibles'; Detail = 'chaque utilisateur ne voit que les dossiers auxquels il a accès'; Checked = $true; Enabled = $true }) }) -Search
    if (-not $r) { return $null }
    $pick = @($who | Where-Object { $r[$_.Key] })[0]
    if (-not $pick) { [void](Show-XMessage 'Choisir les comptes autorisés à modifier.' 'XPhare · Créer un partage' 'OK' 'Warning'); return $null }
    @{ Path = $path; Name = $name; Who = $pick.Key; WhoLabel = $pick.Label; Abe = [bool]$r['abe'] }
}

# Script du partage : droits du partage larges (utilisateurs authentifiés + administrateurs), accès réglé par le dossier.
function New-ShareScript($Info) {
    $who = if ($Info.Who -like 'nt:*') { ConvertTo-PsLiteral $Info.Who.Substring(3) } else { "(& `$tr '$($Info.Who -replace "[^S0-9-]", '')')" }
    @"
`$path = $(ConvertTo-PsLiteral $Info.Path); `$name = $(ConvertTo-PsLiteral $Info.Name)
`$tr = { param(`$sid) (New-Object Security.Principal.SecurityIdentifier `$sid).Translate([Security.Principal.NTAccount]).Value }
if (-not (Test-Path -LiteralPath `$path)) { New-Item -ItemType Directory -Path `$path -Force | Out-Null }
New-SmbShare -Name `$name -Path `$path -FullAccess (& `$tr 'S-1-5-11'), (& `$tr 'S-1-5-32-544') -FolderEnumerationMode $(if ($Info.Abe) { 'AccessBased' } else { 'Unrestricted' }) -ErrorAction Stop | Out-Null
`$dir = Get-Item -LiteralPath `$path
`$acl = `$dir.GetAccessControl('Access')
`$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $who, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
`$dir.SetAccessControl(`$acl)
"@
}

$ManageViews['Shares'] = @{ Label = 'Partages et droits'; Title = 'Partages'; Sub = 'droits d''accès'; Glyph = 'E8F7'; Order = 20
    Intro = 'dossiers partagés, droits du partage et du dossier ; créer un partage.'
    Available = { $true }; Read = 'Read-ManageShares'; Functions = @('Read-ManageShares'); Build = 'Get-ManageSharesSections'
    Tools = @('fsmgmt.msc', 'fsrm.msc', 'dfsmgmt.msc') }

# --- Clichés instantanés (versions précédentes) -------------------------------------------------------------------

function Read-ManageShadows {
    $vols = @(Get-CimInstance Win32_Volume -Filter 'DriveType = 3' -ErrorAction Stop | Where-Object { $_.DriveLetter -and $_.Capacity -gt 1GB })
    $copies = @(Get-CimInstance Win32_ShadowCopy -ErrorAction Stop)
    $storage = @(Get-CimInstance Win32_ShadowStorage -ErrorAction SilentlyContinue)
    $tasks = @(Get-ScheduledTask -TaskName 'ShadowCopyVolume*' -ErrorAction SilentlyContinue | Where-Object { "$($_.State)" -ne 'Disabled' } | ForEach-Object TaskName)
    $shared = @(Get-SmbShare -ErrorAction SilentlyContinue | Where-Object { -not $_.Special } | ForEach-Object { "$($_.Path)".Substring(0, [math]::Min(2, "$($_.Path)".Length)).ToUpper() })
    @(foreach ($v in $vols) {
        $guid = if ($v.DeviceID -match '\{[0-9A-Fa-f-]+\}') { $Matches[0] } else { '' }
        $mine = @($copies | Where-Object { $_.VolumeName -eq $v.DeviceID })
        $st = @($storage | Where-Object { "$($_.Volume.DeviceID)" -eq $v.DeviceID })[0]
        [pscustomobject]@{ Letter = "$($v.DriveLetter)"; Device = "$($v.DeviceID)"; Guid = $guid; Count = $mine.Count
                           Latest = @($mine | Sort-Object InstallDate -Descending | ForEach-Object InstallDate)[0]
                           Used = $(if ($st) { [int64]$st.UsedSpace } else { 0 }); Max = $(if ($st) { [int64]$st.MaxSpace } else { 0 })
                           Scheduled = $tasks -contains "ShadowCopyVolume$guid"; Shared = $shared -contains "$($v.DriveLetter)".ToUpper(); Size = [int64]$v.Capacity }
    })
}

function Get-ManageShadowsSections($Info) {
    $rows = foreach ($v in @($Info | Sort-Object Letter)) {
        $age = if ($v.Latest) { ((Get-Date) - $v.Latest).TotalDays }
        $state = if ($v.Shared -and (-not $v.Scheduled -or -not $v.Count)) { 'warn' } elseif ($v.Scheduled -and $age -gt 3) { 'warn' } elseif ($v.Count) { 'ok' } else { 'info' }
        $d = @{ Letter = $v.Letter; Device = $v.Device; Guid = $v.Guid }
        $acts = @()
        if (-not $v.Scheduled -and $v.Guid) {
            $acts += @{ Label = 'Activer (7 h et 12 h)'; Name = "Activer les clichés instantanés sur $($v.Letter)"; Data = $d
                        Confirm = { param($d) "Activer les versions précédentes sur $($d.Letter) ?`n`n•  10 % du disque réservé aux clichés (les plus anciens sont effacés quand il est plein)`n•  un cliché à 7 h et à 12 h, du lundi au vendredi`n•  un premier cliché maintenant`n`nLes utilisateurs retrouvent une ancienne version par clic droit › Propriétés › Versions précédentes." }
                        Do = { param($d) Invoke-ManageScript (New-ShadowScheduleScript $d.Letter $d.Device $d.Guid) "Clichés instantanés sur $($d.Letter)"; "Clichés instantanés activés sur $($d.Letter)" } }
        }
        $acts += @{ Label = 'Cliché maintenant'; Name = "Cliché instantané de $($v.Letter)"; Data = $d
                    Do = { param($d) Invoke-ManageScript "`$r = Invoke-CimMethod -ClassName Win32_ShadowCopy -MethodName Create -Arguments @{ Volume = '$($d.Letter)\'; Context = 'ClientAccessible' }; if (`$r.ReturnValue) { throw ""cliché refusé (code `$(`$r.ReturnValue))"" }" "Cliché de $($d.Letter)"; "Cliché de $($d.Letter) créé" } }
        @{ Title = "$($v.Letter)$(if ($v.Shared) { '  (contient des partages)' })"
           Detail = "$($v.Count) cliché(s)$(if ($v.Latest) { ' · dernier le {0:dd/MM/yyyy à HH:mm}' -f $v.Latest }) · $(if ($v.Scheduled) { 'planifiés' } else { 'non planifiés' }) · espace réservé $(if ($v.Max) { '{0:N1} Go (utilisé {1:N1} Go)' -f ($v.Max / 1GB), ($v.Used / 1GB) } else { 'aucun' })"
           State = $state; Actions = $acts }
    }
    @(@{ Header = 'VERSIONS PRÉCÉDENTES PAR DISQUE'; Rows = @($rows); Empty = 'Aucun disque local.'
         Note = 'Point orange : disque partagé sans clichés planifiés, ou dernier cliché de plus de 3 jours. Les clichés ne remplacent pas une sauvegarde (ils sont sur le même disque).' })
}

# Même réglage que l'onglet « Clichés instantanés » de Windows Server : espace réservé, tâche ShadowCopyVolume{guid}.
function New-ShadowScheduleScript([string]$Letter, [string]$Device, [string]$Guid) {
    $l = $Letter -replace '[^A-Za-z:]', ''
    $g = $Guid -replace '[^0-9A-Fa-f{}-]', ''
    @"
`$dev = $(ConvertTo-PsLiteral $Device)
& vssadmin.exe add shadowstorage /for=$l /on=$l /maxsize=10% | Out-Null
if (`$LASTEXITCODE) { `$out = & vssadmin.exe resize shadowstorage /for=$l /on=$l /maxsize=10% 2>&1; if (`$LASTEXITCODE) { throw "espace réservé aux clichés non réglé : `$((`$out | Out-String).Trim())" } }
`$act = New-ScheduledTaskAction -Execute "`$env:windir\system32\vssadmin.exe" -Argument "Create Shadow /AutoRetry=15 /For=`$dev"
`$days = 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday'
`$trig = @((New-ScheduledTaskTrigger -Weekly -DaysOfWeek `$days -At 07:00), (New-ScheduledTaskTrigger -Weekly -DaysOfWeek `$days -At 12:00))
Register-ScheduledTask -TaskName 'ShadowCopyVolume$g' -Action `$act -Trigger `$trig -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
`$r = Invoke-CimMethod -ClassName Win32_ShadowCopy -MethodName Create -Arguments @{ Volume = '$l\'; Context = 'ClientAccessible' }
if (`$r.ReturnValue) { throw "planification faite, mais premier cliché refusé (code `$(`$r.ReturnValue))" }
"@
}

$ManageViews['Shadows'] = @{ Label = 'Clichés instantanés'; Title = 'Clichés'; Sub = 'versions précédentes'; Glyph = 'E81C'; Order = 30
    Intro = 'versions précédentes des fichiers par disque ; activer, créer un cliché.'
    Available = { $true }; Read = 'Read-ManageShadows'; Functions = @('Read-ManageShadows'); Build = 'Get-ManageShadowsSections'
    Tools = @('compmgmt.msc') }
#endregion
