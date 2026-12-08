#region Configuration Windows : comptes Active Directory (serveur avec le module ActiveDirectory)
# Listes lues par ADSI (tout compte du domaine peut les lire) ; écritures par le module ActiveDirectory, en
# administrateur. Mots de passe : en mémoire seulement (outil en administrateur) ou saisis dans la fenêtre
# administrateur ; jamais écrits, retirés des réponses gardées pour la reprise.
$HasAdModule = $IsServer -and (Test-Path -LiteralPath "$env:windir\System32\WindowsPowerShell\v1.0\Modules\ActiveDirectory")
if ($HasAdModule) {
    $SystemGroups.Insert(2, 'Active Directory', 'E716')
    $SystemActions['AdNewUser'] = @{ Name = 'Créer un utilisateur du domaine'; Desc = 'Prénom, nom, identifiant, mot de passe provisoire, unité d''organisation et groupes · choix au clic sur LANCER'; Group = 'Active Directory'; Script = $null; Check = $null }
    $SystemActions['AdResetPassword'] = @{ Name = 'Réinitialiser un mot de passe'; Desc = 'Mot de passe provisoire, à changer à la connexion suivante · compte déverrouillé · choix au clic sur LANCER'; Group = 'Active Directory'; Script = $null; Check = $null }
    $SystemActions['AdUnlock'] = @{ Name = 'Déverrouiller des comptes'; Desc = 'Comptes bloqués après trop d''essais · choix au clic sur LANCER'; Group = 'Active Directory'; Script = $null; Check = $null }
    $SystemActions['AdEnable'] = @{ Name = 'Activer ou désactiver des comptes'; Desc = 'Réactiver un compte désactivé, ou désactiver un compte · choix au clic sur LANCER'; Group = 'Active Directory'; Script = $null; Check = $null }
}

# Valeur sûre dans un filtre LDAP (RFC 4515).
function ConvertTo-LdapFilterValue([string]$Value) {
    $Value.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29').Replace([string][char]0, '\00')
}

# Chemin lisible d'une unité : « OU=Compta,OU=Paris,DC=x,DC=local » → « Paris › Compta ».
function ConvertTo-OuPath([string]$Dn) {
    $parts = @([regex]::Matches($Dn, '(?i)(?:^|,)(?:OU|CN)=((?:\\,|[^,])+)') | ForEach-Object { $_.Groups[1].Value -replace '\\,', ',' })
    [array]::Reverse($parts)
    $parts -join ' › '
}

# lockoutTime reste rempli après la fin du verrouillage (jusqu'à la connexion suivante) : verrouillé seulement
# s'il date de moins que la durée de verrouillage du domaine ($DurationTicks, négatif ; Int64.MinValue = jusqu'au déverrouillage).
function Test-AdLockActive([int64]$LockTime, [int64]$DurationTicks, [datetime]$Now = (Get-Date)) {
    if ($LockTime -le 0) { return $false }
    if ($DurationTicks -eq [int64]::MinValue -or $DurationTicks -eq 0) { return $true }
    [datetime]::FromFileTime($LockTime).AddTicks([math]::Abs($DurationTicks)) -gt $Now
}

# Comptes de personnes : Name, Display, Enabled, Rid, Locked, LockedAt, Dn.
function Get-AdDirectoryUsers {
    $ds = [adsisearcher]'(objectClass=domainDNS)'
    $ds.SearchScope = 'Base'
    [void]$ds.PropertiesToLoad.Add('lockoutduration')
    $dom = $ds.FindOne()
    $dur = if ($dom -and $dom.Properties['lockoutduration'].Count) { [int64]"$($dom.Properties['lockoutduration'][0])" } else { [int64]::MinValue }
    $s = [adsisearcher]'(&(objectCategory=person)(objectClass=user))'
    $s.PageSize = 1000
    foreach ($p in 'samaccountname', 'displayname', 'useraccountcontrol', 'objectsid', 'lockouttime', 'distinguishedname') { [void]$s.PropertiesToLoad.Add($p) }
    $res = $s.FindAll()
    try {
        @(foreach ($r in $res) {
            $p = $r.Properties
            $uac = [int]"$($p['useraccountcontrol'][0])"
            $lock = if ($p['lockouttime'].Count) { [int64]"$($p['lockouttime'][0])" } else { 0 }
            $sid = (New-Object Security.Principal.SecurityIdentifier ([byte[]]$p['objectsid'][0]), 0).Value
            [pscustomobject]@{ Name = "$($p['samaccountname'][0])"; Display = "$($p['displayname'][0])"; Enabled = -not ($uac -band 2); Rid = [int]($sid -split '-')[-1]
                               Locked = (Test-AdLockActive $lock $dur); LockedAt = $(if ($lock -gt 0) { [datetime]::FromFileTime($lock) }); Dn = "$($p['distinguishedname'][0])" }
        })
    }
    finally { $res.Dispose() }
}

# Unités d'organisation, conteneur « Users » par défaut, groupes proposés et domaine DNS.
function Get-AdTargets {
    $root = [adsi]'LDAP://RootDSE'
    $base = "$($root.defaultNamingContext)"
    $dns = ($base -split ',' | ForEach-Object { $_ -replace '^DC=', '' }) -join '.'
    $ou = [adsisearcher]'(objectCategory=organizationalUnit)'; $ou.PageSize = 1000; [void]$ou.PropertiesToLoad.Add('distinguishedname')
    $res = $ou.FindAll()
    try { $ous = @($res | ForEach-Object { "$($_.Properties['distinguishedname'][0])" } | Where-Object { $_ -notmatch '(?i)^OU=Domain Controllers,' } | Sort-Object { ConvertTo-OuPath $_ }) }
    finally { $res.Dispose() }
    # Groupes proposés : créés pour le client (RID 1000 et plus) et « Utilisateurs du Bureau à distance » (555), sans les
    # groupes d'administration (adminCount = 1) ni ceux du DNS.
    $g = [adsisearcher]'(objectCategory=group)'; $g.PageSize = 1000
    foreach ($p in 'name', 'description', 'objectsid', 'admincount', 'distinguishedname') { [void]$g.PropertiesToLoad.Add($p) }
    $res = $g.FindAll()
    try {
        $groups = @(foreach ($r in $res) {
            $p = $r.Properties
            $rid = [int]((New-Object Security.Principal.SecurityIdentifier ([byte[]]$p['objectsid'][0]), 0).Value -split '-')[-1]
            if ("$($p['admincount'][0])" -eq '1' -or "$($p['name'][0])" -in 'DnsAdmins', 'DnsUpdateProxy' -or ($rid -lt 1000 -and $rid -ne 555)) { continue }
            [pscustomobject]@{ Name = "$($p['name'][0])"; Description = "$($p['description'][0])"; Dn = "$($p['distinguishedname'][0])" }
        })
        $groups = @($groups | Sort-Object Name)
    }
    finally { $res.Dispose() }
    @{ Dns = $dns; Users = "CN=Users,$base"; Ous = $ous; Groups = $groups }
}

# Lecture en arrière-plan ; erreur montrée au technicien, $null alors.
function Read-AdInBackground([scriptblock]$Script) {
    $r = @(Invoke-InBackground -Functions 'Get-AdDirectoryUsers', 'Test-AdLockActive', 'Get-AdTargets', 'ConvertTo-OuPath' -Script ([scriptblock]::Create("try { $Script } catch { [pscustomobject]@{ AdError = `$_.Exception.Message } }")))
    $bad = @($r | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['AdError'] })
    if ($bad.Count) { [void](Show-XMessage "Annuaire illisible : $($bad[0].AdError)" 'XPhare · Active Directory' 'OK' 'Warning'); return $null }
    , $r
}

function Test-AdAccountExists([string]$Name) {
    $s = [adsisearcher]"(sAMAccountName=$(ConvertTo-LdapFilterValue $Name))"
    [bool]$s.FindOne()
}

# Nom (CN) déjà pris dans l'unité choisie (deux « Jean Dupont ») : le refus d'Active Directory n'arriverait qu'à la création.
function Test-AdCnTaken([string]$Cn, [string]$OuDn) {
    try {
        $s = New-Object DirectoryServices.DirectorySearcher ([adsi]"LDAP://$OuDn"), "(cn=$(ConvertTo-LdapFilterValue $Cn))"
        $s.SearchScope = 'OneLevel'
        [bool]$s.FindOne()
    }
    catch { $false }
}

# Ligne d'un compte dans les listes à cocher (nom affiché, identifiant, état, unité).
function ConvertTo-AdUserChoice($U, [bool]$Checked = $false) {
    [pscustomobject]@{ Key = $U.Name; Label = $(if ($U.Display) { "$($U.Display) ($($U.Name))" } else { $U.Name }); Checked = $Checked; Enabled = $true
                       Detail = "$(if (-not $U.Enabled) { 'désactivé · ' })$(if ($U.Locked) { 'verrouillé le {0:dd/MM à HH:mm} · ' -f $U.LockedAt })$(ConvertTo-OuPath ($U.Dn -replace '^CN=(?:\\,|[^,])+,', ''))" }
}

# Comptes intégrés jamais proposés : Administrateur (500), Invité (501), krbtgt (502), ni le compte en cours.
function Select-AdManagedUsers($Users) { @($Users | Where-Object { $_.Rid -notin 500, 501, 502 -and $_.Name -ne $env:USERNAME } | Sort-Object { if ($_.Display) { $_.Display } else { $_.Name } }) }

# --- Choix au lancement -------------------------------------------------------------------------------------------
function Get-AdNewUserChoice {
    $StatusText.Text = 'Préparation · lecture de l''annuaire…'
    $t = Read-AdInBackground { Get-AdTargets }
    if (-not $t) { return $null }
    $t = $t[0]
    $v = @{ MustChange = $true; NeverExpires = $false }; $err = ''
    while ($true) {
        $v = Show-XAccountForm $v $err -WithPassword:$IsAdmin -Heading 'Utilisateur du domaine' -Intro "Compte du domaine $($t.Dns). Mot de passe provisoire à communiquer à l'utilisateur. Unité d'organisation et groupes à l'étape suivante."
        if (-not $v) { return $null }
        $name = $v.Login
        $err = if (-not $v.First -or -not $v.Last) { 'Prénom et nom obligatoires.' }
               elseif (-not $name) { 'Identifiant de connexion obligatoire.' }
               elseif ($name -notmatch '^[^\\/\[\]:;|=,+*?<>@"\s()]{1,20}$' -or $name -match '^\.+$') { "Identifiant invalide : 20 caractères maximum, sans espace ni \ / [ ] : ; | = , + * ? < > @ `" ( )." }
               elseif (Test-AdAccountExists $name) { "Le compte $name existe déjà dans le domaine." }
               elseif ($v.Desc.Length -gt 48) { "Description trop longue : $($v.Desc.Length) caractères (48 maximum)." }
               elseif ($IsAdmin -and -not $v.Password.Length) { 'Mot de passe obligatoire.' }
               elseif ($IsAdmin -and -not (Test-SamePassword $v.Password $v.Confirm)) { 'Les deux mots de passe sont différents : les saisir à nouveau.' }
        if (-not $err) { break }
    }
    if (-not $v.Full) { $v.Full = "$($v.First) $($v.Last)" }
    $ous = @(@{ Dn = $t.Users; Path = 'Users (conteneur par défaut)' }) + @($t.Ous | ForEach-Object { @{ Dn = $_; Path = ConvertTo-OuPath $_ } })
    $groups = @(@{ Header = 'Unité d''organisation'; Single = $true; Choices = @(for ($i = 0; $i -lt $ous.Count; $i++) { [pscustomobject]@{ Key = "ou|$($ous[$i].Dn)"; Label = $ous[$i].Path; Detail = $ous[$i].Dn; Checked = $i -eq 0; Enabled = $true } }) }
                @{ Header = 'Groupes'; NoAll = $true; Choices = @($t.Groups | ForEach-Object { [pscustomobject]@{ Key = "gr|$($_.Dn)"; Label = $_.Name; Detail = $_.Description; Checked = $false; Enabled = $true } }) })
    $r = Show-ChoiceDialog "Unité et groupes de $name" 'Une unité d''organisation (Users si aucune cochée), et les groupes dont l''utilisateur sera membre (en plus de « Utilisateurs du domaine »).' $groups -Search
    if (-not $r) { return $null }
    $ou = @($r.Keys | Where-Object { $_ -like 'ou|*' -and $r[$_] } | ForEach-Object { $_.Substring(3) })[0]
    $cred = if ($IsAdmin) { New-Object Management.Automation.PSCredential $name, $v.Password }
    $ouDn = if ($ou) { $ou } else { $t.Users }
    $cn = $v.Full
    if (Test-AdCnTaken $cn $ouDn) { $cn = "$($v.Full) ($name)"; Write-Log "  « $($v.Full) » existe déjà dans cette unité : compte nommé « $cn »." 'WARN' }
    @{ Name = $name; Cn = $cn; First = $v.First; Last = $v.Last; FullName = $v.Full; Description = $v.Desc; MustChange = $v.MustChange; CannotChange = $v.CannotChange
       NeverExpires = $v.NeverExpires; Disabled = $v.Disabled; Ou = $(if ($ou) { $ou } else { $t.Users })
       Groups = @($r.Keys | Where-Object { $_ -like 'gr|*' -and $r[$_] } | ForEach-Object { $_.Substring(3) }); Credential = $cred }
}

function Get-AdResetPasswordChoice {
    $StatusText.Text = 'Préparation · lecture des comptes du domaine…'
    $users = Read-AdInBackground { Get-AdDirectoryUsers }
    if ($null -eq $users) { return $null }
    $list = @(Select-AdManagedUsers $users)
    $r = Show-ChoiceDialog 'Réinitialiser un mot de passe' 'Cocher le compte. Le nouveau mot de passe provisoire est demandé ensuite ; le compte est aussi déverrouillé.' @(@{ Header = 'Comptes du domaine'; Single = $true; Choices = @($list | ForEach-Object { ConvertTo-AdUserChoice $_ }) }) -Search
    if (-not $r) { return $null }
    $u = @($list | Where-Object { $r[$_.Name] })[0]
    if (-not $u) { [void](Show-XMessage 'Aucun compte coché : rien ne sera changé.' 'XPhare · Mot de passe' 'OK' 'Information'); return @{ Name = '' } }
    $must = $true; $cred = $null
    if ($IsAdmin) {
        $err = ''
        while ($true) {
            $f = Show-XPasswordForm $u.Name $err
            if (-not $f) { return $null }
            $err = if (-not $f.Password.Length) { 'Mot de passe obligatoire.' } elseif (-not (Test-SamePassword $f.Password $f.Confirm)) { 'Les deux mots de passe sont différents.' }
            if (-not $err) { break }
        }
        $must = $f.MustChange; $cred = New-Object Management.Automation.PSCredential $u.Name, $f.Password
    }
    @{ Name = $u.Name; Display = $(if ($u.Display) { $u.Display } else { $u.Name }); MustChange = $must; Credential = $cred }
}

function Get-AdUnlockChoice {
    $StatusText.Text = 'Préparation · recherche des comptes verrouillés…'
    $users = Read-AdInBackground { Get-AdDirectoryUsers }
    if ($null -eq $users) { return $null }
    $locked = @($users | Where-Object Locked)
    if (-not $locked.Count) { [void](Show-XMessage 'Aucun compte verrouillé dans le domaine.' 'XPhare · Déverrouiller' 'OK' 'Information'); return @{ Selected = @() } }
    $r = Show-ChoiceDialog 'Déverrouiller des comptes' 'Comptes bloqués après trop de mots de passe faux. Cochés = déverrouillés (le mot de passe ne change pas).' @(@{ Header = 'Comptes verrouillés'; Choices = @($locked | ForEach-Object { ConvertTo-AdUserChoice $_ $true }) })
    if (-not $r) { return $null }
    @{ Selected = @($locked | Where-Object { $r[$_.Name] } | ForEach-Object Name) }
}

function Get-AdEnableChoice {
    $StatusText.Text = 'Préparation · lecture des comptes du domaine…'
    $users = Read-AdInBackground { Get-AdDirectoryUsers }
    if ($null -eq $users) { return $null }
    $list = @(Select-AdManagedUsers $users)
    $groups = @(@{ Header = 'Comptes désactivés · cocher pour réactiver'; NoAll = $true; Choices = @($list | Where-Object { -not $_.Enabled } | ForEach-Object { ConvertTo-AdUserChoice $_ }) }
                @{ Header = 'Comptes actifs · cocher pour désactiver'; NoAll = $true; Choices = @($list | Where-Object Enabled | ForEach-Object { ConvertTo-AdUserChoice $_ }) })
    $r = Show-ChoiceDialog 'Activer ou désactiver des comptes' 'Un compte désactivé ne peut plus se connecter ; ses fichiers et ses groupes sont gardés (réversible).' $groups -Search
    if (-not $r) { return $null }
    $enable = @($list | Where-Object { -not $_.Enabled -and $r[$_.Name] } | ForEach-Object Name)
    $disable = @($list | Where-Object { $_.Enabled -and $r[$_.Name] } | ForEach-Object Name)
    if ($disable.Count -and (Show-XMessage "Désactiver ces comptes ?`n`n$(($disable | ForEach-Object { "•  $_" }) -join "`n")`n`nIls ne pourront plus se connecter (réactivables ensuite)." 'XPhare · Comptes du domaine' 'YesNo' 'Warning') -ne 'Yes') { return $null }
    @{ Enable = $enable; Disable = $disable }
}

# --- Exécution ----------------------------------------------------------------------------------------------------
# Outil en administrateur : dans l'outil (mot de passe en mémoire, $p) ; sinon fenêtre administrateur, avec la saisie
# du mot de passe (deux fois) quand -AskPassword.
function Invoke-AdBody([string]$Body, [string]$What, [Management.Automation.PSCredential]$Credential, [switch]$AskPassword) {
    $full = "Import-Module ActiveDirectory -ErrorAction Stop`r`n$Body"
    if ($IsAdmin) {
        $p = if ($Credential) { $Credential.Password }
        try { & ([scriptblock]::Create($full)) | ForEach-Object { Write-Log "  $_" } } catch { throw "$What : $($_.Exception.Message)" }
        return
    }
    $ask = if ($AskPassword) { @"
Write-Host $(ConvertTo-PsLiteral $What) -ForegroundColor Red; Write-Host ''
`$plain = { param(`$s) `$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(`$s); try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR(`$b) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR(`$b) } }
for (`$i = 0; `$i -lt 3; `$i++) {
    `$p = Read-Host 'Mot de passe provisoire' -AsSecureString
    `$p2 = Read-Host 'Confirmer             ' -AsSecureString
    if (`$p.Length -and (& `$plain `$p) -ceq (& `$plain `$p2)) { break }
    Write-Host 'Vide ou différent : recommencer.' -ForegroundColor Yellow; `$p = `$null
}
if (-not `$p) { exit 2 }

"@ } else { '' }
    $code = Invoke-Elevated ($ask + $full) -Visible:$AskPassword -Plan $What
    if ($code -eq 2 -and $AskPassword) { throw "$What : mot de passe non saisi" }
    if ($code -ne 0) { throw "$What : échec$(if ($script:ElevatedError) { " : $($script:ElevatedError)" })" }
}

function New-DomainUser($Prep) {
    $b = { param($v) if ($v) { '$true' } else { '$false' } }
    $body = @"
`$n = $(ConvertTo-PsLiteral $Prep.Name)
if (Get-ADUser -LDAPFilter $(ConvertTo-PsLiteral "(sAMAccountName=$(ConvertTo-LdapFilterValue $Prep.Name))")) { throw "Le compte `$n existe déjà" }
`$d = Get-ADDomain
`$a = @{ Name = $(ConvertTo-PsLiteral $(if ($Prep.Cn) { $Prep.Cn } else { $Prep.FullName })); DisplayName = $(ConvertTo-PsLiteral $Prep.FullName); GivenName = $(ConvertTo-PsLiteral $Prep.First); Surname = $(ConvertTo-PsLiteral $Prep.Last)
        SamAccountName = `$n; UserPrincipalName = "`$n@`$(`$d.DNSRoot)"; Path = $(ConvertTo-PsLiteral $Prep.Ou); AccountPassword = `$p; Enabled = $(& $b (-not $Prep.Disabled))
        ChangePasswordAtLogon = $(& $b $Prep.MustChange); PasswordNeverExpires = $(& $b (-not $Prep.MustChange -and $Prep.NeverExpires)); CannotChangePassword = $(& $b (-not $Prep.MustChange -and $Prep.CannotChange)) }
$(if ($Prep.Description) { "`$a.Description = $(ConvertTo-PsLiteral $Prep.Description)" })
New-ADUser @a -ErrorAction Stop
foreach (`$g in @($((@($Prep.Groups) | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', '))) { Add-ADGroupMember -Identity `$g -Members `$n -ErrorAction Stop }
"@
    Write-Log "  Création du compte du domaine $($Prep.Name) ($($Prep.FullName)) · $(ConvertTo-OuPath $Prep.Ou)$(if (@($Prep.Groups).Count) { ' · groupes : ' + ((@($Prep.Groups) | ForEach-Object { ConvertTo-OuPath $_ }) -join ', ') })"
    Invoke-AdBody $body "Création du compte $($Prep.Name)" $Prep.Credential -AskPassword:(-not $Prep.Credential)
    "Compte du domaine $($Prep.Name) ($($Prep.FullName)) créé$(if ($Prep.MustChange) { ', mot de passe à changer à la première connexion' })"
}

function Set-DomainPassword($Prep) {
    if (-not $Prep.Name) { return 'Aucun compte choisi' }
    $body = @"
`$n = $(ConvertTo-PsLiteral $Prep.Name)
Set-ADAccountPassword -Identity `$n -Reset -NewPassword `$p -ErrorAction Stop
Unlock-ADAccount -Identity `$n -ErrorAction Stop
$(if ($Prep.MustChange) { @'
# « Changer à la connexion » est refusé sur un compte dont le mot de passe n'expire jamais : option retirée d'abord.
if ((Get-ADUser -Identity $n -Properties PasswordNeverExpires).PasswordNeverExpires) { Set-ADUser -Identity $n -PasswordNeverExpires $false -ErrorAction Stop; Write-Output 'Option « le mot de passe n''expire jamais » retirée' }
Set-ADUser -Identity $n -ChangePasswordAtLogon $true -ErrorAction Stop
'@ } else { 'Set-ADUser -Identity $n -ChangePasswordAtLogon $false -ErrorAction Stop' })
"@
    Invoke-AdBody $body "Mot de passe de $($Prep.Name)" $Prep.Credential -AskPassword:(-not $Prep.Credential)
    "Mot de passe de $($Prep.Display) réinitialisé, compte déverrouillé$(if ($Prep.MustChange) { ', à changer à la connexion suivante' })"
}

function Unlock-DomainAccounts($Prep) {
    $list = @($Prep.Selected)
    if (-not $list.Count) { return 'Aucun compte à déverrouiller' }
    Invoke-AdBody "foreach (`$n in @($(($list | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', '))) { Unlock-ADAccount -Identity `$n -ErrorAction Stop }" 'Déverrouillage des comptes'
    "$($list.Count) compte(s) déverrouillé(s) : $($list -join ', ')"
}

function Set-DomainAccountsState($Prep) {
    $on = @($Prep.Enable); $off = @($Prep.Disable)
    if (-not $on.Count -and -not $off.Count) { return 'Aucun changement' }
    $lit = { param($l) "@($(($l | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', '))" }
    Invoke-AdBody "foreach (`$n in $(& $lit $on)) { Enable-ADAccount -Identity `$n -ErrorAction Stop }`r`nforeach (`$n in $(& $lit $off)) { Disable-ADAccount -Identity `$n -ErrorAction Stop }" 'Comptes du domaine'
    "$(if ($on.Count) { "Réactivé(s) : $($on -join ', ')" })$(if ($on.Count -and $off.Count) { ' · ' })$(if ($off.Count) { "Désactivé(s) : $($off -join ', ')" })"
}
#endregion
