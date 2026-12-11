#region Gestion du serveur : annuaire (groupes, utilisateurs, ordinateurs)
# Vue de la section GÉRER (cadre : 439-Interface-gestion-serveur.ps1) ; écritures par Invoke-AdBody (077).
$AdInactiveDays = 90    # ordinateur signalé sans connexion depuis plus longtemps
$AdExpireSoonDays = 30  # compte signalé quand il expire dans moins de jours

# accountExpires, lastLogonTimestamp : 0 ou valeur maximale = jamais.
function ConvertFrom-AdFileTime($Value) {
    $v = [int64]"$(if ($null -ne $Value -and "$Value" -ne '') { $Value } else { 0 })"
    if ($v -le 0 -or $v -eq [int64]::MaxValue) { return $null }
    [datetime]::FromFileTime($v)
}

function Read-AdObjects([string]$Filter, [string[]]$Props) {
    $s = [adsisearcher]$Filter
    $s.PageSize = 1000
    foreach ($p in $Props) { [void]$s.PropertiesToLoad.Add($p) }
    $res = $s.FindAll()
    try { @(foreach ($r in $res) { $r.Properties }) } finally { $res.Dispose() }
}

function Read-ManageDirectory {
    $t = Get-AdTargets
    $users = @(foreach ($p in Read-AdObjects '(&(objectCategory=person)(objectClass=user))' @('samaccountname', 'displayname', 'useraccountcontrol', 'objectsid', 'accountexpires', 'lastlogontimestamp', 'memberof', 'distinguishedname')) {
        $rid = [int]((New-Object Security.Principal.SecurityIdentifier ([byte[]]$p['objectsid'][0]), 0).Value -split '-')[-1]
        [pscustomobject]@{ Name = "$($p['samaccountname'][0])"; Display = "$($p['displayname'][0])"; Enabled = -not ([int]"$($p['useraccountcontrol'][0])" -band 2); Rid = $rid
                           Expires = ConvertFrom-AdFileTime $p['accountexpires'][0]; LastLogon = ConvertFrom-AdFileTime $p['lastlogontimestamp'][0]
                           MemberOf = @($p['memberof'] | ForEach-Object { "$_" }); Dn = "$($p['distinguishedname'][0])" }
    })
    $computers = @(foreach ($p in Read-AdObjects '(objectCategory=computer)' @('name', 'operatingsystem', 'useraccountcontrol', 'lastlogontimestamp', 'distinguishedname')) {
        $uac = [int]"$($p['useraccountcontrol'][0])"
        [pscustomobject]@{ Name = "$($p['name'][0])"; Os = "$($p['operatingsystem'][0])"; Enabled = -not ($uac -band 2); Dc = [bool]($uac -band 0x04002000)
                           LastLogon = ConvertFrom-AdFileTime $p['lastlogontimestamp'][0]; Dn = "$($p['distinguishedname'][0])" }
    })
    @{ Groups = @($t.Groups); Users = $users; Computers = $computers; Dns = $t.Dns }
}

# Différence entre les cases cochées et l'état actuel : clés à ajouter et à retirer.
function Get-MembershipChanges([string[]]$Current, $Checked) {
    @{ Add = @($Checked.Keys | Where-Object { $Checked[$_] -and $Current -notcontains $_ } | Sort-Object)
       Remove = @($Current | Where-Object { $Checked.ContainsKey($_) -and -not $Checked[$_] } | Sort-Object) }
}

function Format-AdDate($Date) { if ($Date) { '{0:dd/MM/yyyy}' -f $Date } else { 'jamais' } }

function Get-ManageDirectorySections($Info) {
    $now = Get-Date
    $groupName = @{}; foreach ($g in @($Info.Groups)) { $groupName[$g.Dn] = $g.Name }
    $people = @(Select-AdManagedUsers @($Info.Users))
    $userLabel = @{}; foreach ($u in $people) { $userLabel[$u.Dn] = $(if ($u.Display) { "$($u.Display) ($($u.Name))" } else { $u.Name }) }
    $groups = foreach ($g in @($Info.Groups)) {
        $members = @($people | Where-Object { $_.MemberOf -contains $g.Dn })
        $d = @{ Dn = $g.Dn; Name = $g.Name; Current = @($members | ForEach-Object Dn); Labels = $userLabel }
        @{ Title = $g.Name; Detail = "$(if ($g.Description) { "$($g.Description) · " })$($members.Count) membre(s)$(if ($members.Count) { ' : ' + ((@($members | Select-Object -First 8 | ForEach-Object { $_.Name })) -join ', ') + $(if ($members.Count -gt 8) { '…' }) })"
           State = 'info'; Search = (@($members | ForEach-Object Name) -join ' ')
           Actions = @(@{ Label = 'Membres…'; Name = "Membres du groupe $($g.Name)"; Data = $d
                          Prepare = { param($d) Get-GroupMembersChoice $d }
                          Confirm = { param($d) "Modifier le groupe $($d.Name) ?$(Format-MembershipChanges $d.Changes $d.Labels)`n`nPris en compte à la prochaine ouverture de session des utilisateurs concernés." }
                          Do = { param($d) Invoke-AdBody (New-GroupMembersBody $d.Dn $d.Changes) "Membres du groupe $($d.Name)"; "Groupe $($d.Name) : $(@($d.Changes.Add).Count) ajout(s), $(@($d.Changes.Remove).Count) retrait(s)" } }) }
    }
    $users = foreach ($u in $people) {
        $mine = @($u.MemberOf | Where-Object { $groupName.ContainsKey($_) })
        $d = @{ Dn = $u.Dn; Name = $u.Name; Current = $mine; Labels = $groupName; Groups = @($Info.Groups) }
        $exp = if ($u.Expires) { ($u.Expires - $now).TotalDays }
        @{ Title = $userLabel[$u.Dn]; Detail = "$(if (-not $u.Enabled) { 'désactivé · ' })groupes : $(if ($mine.Count) { (@($mine | ForEach-Object { $groupName[$_] }) | Sort-Object) -join ', ' } else { 'aucun groupe du client' }) · dernière connexion $(Format-AdDate $u.LastLogon)$(if ($u.Expires) { " · expire le $(Format-AdDate $u.Expires)" })"
           State = $(if ($null -ne $exp -and $exp -lt 0) { 'err' } elseif ($null -ne $exp -and $exp -lt $AdExpireSoonDays) { 'warn' } elseif (-not $u.Enabled) { 'info' } else { 'ok' })
           Actions = @(@{ Label = 'Groupes…'; Name = "Groupes de $($u.Name)"; Data = $d
                          Prepare = { param($d) Get-UserGroupsChoice $d }
                          Confirm = { param($d) "Modifier les groupes de $($d.Name) ?$(Format-MembershipChanges $d.Changes $d.Labels)`n`nPris en compte à sa prochaine ouverture de session." }
                          Do = { param($d) Invoke-AdBody (New-UserGroupsBody $d.Dn $d.Changes) "Groupes de $($d.Name)"; "$($d.Name) : $(@($d.Changes.Add).Count) groupe(s) ajouté(s), $(@($d.Changes.Remove).Count) retiré(s)" } }) }
    }
    $expiring = @($people | Where-Object { $_.Enabled -and $_.Expires -and ($_.Expires - $now).TotalDays -lt $AdExpireSoonDays } | Sort-Object Expires | ForEach-Object {
        $left = [int][math]::Floor(($_.Expires - $now).TotalDays)
        @{ Title = $userLabel[$_.Dn]; Detail = $(if ($left -lt 0) { "expiré depuis le $(Format-AdDate $_.Expires) : connexion refusée" } else { "expire le $(Format-AdDate $_.Expires) (dans $left jour(s))" }); State = $(if ($left -lt 0) { 'err' } else { 'warn' }) } })
    $computers = foreach ($c in @($Info.Computers | Sort-Object { if ($_.LastLogon) { $_.LastLogon } else { [datetime]::MinValue } })) {
        $idle = if ($c.LastLogon) { ($now.Date - $c.LastLogon.Date).Days }
        $d = @{ Dn = $c.Dn; Name = $c.Name }
        $acts = @()
        $self = $c.Name -eq $env:COMPUTERNAME
        if (-not $c.Dc -and -not $self) {
            if ($c.Enabled) {
                $acts += @{ Label = 'Désactiver'; Name = "Désactiver l'ordinateur $($c.Name)"; Data = $d
                            Confirm = { param($d) "Désactiver l'ordinateur $($d.Name) dans l'annuaire ?`n`nLes comptes du domaine ne pourront plus ouvrir de session sur ce poste. Réversible : bouton Activer." }
                            Do = { param($d) Invoke-AdBody "Disable-ADAccount -Identity $(ConvertTo-PsLiteral $d.Dn) -ErrorAction Stop" "Désactivation de $($d.Name)"; "Ordinateur $($d.Name) désactivé" } }
            }
            else {
                $acts += @{ Label = 'Activer'; Name = "Activer l'ordinateur $($c.Name)"; Data = $d
                            Do = { param($d) Invoke-AdBody "Enable-ADAccount -Identity $(ConvertTo-PsLiteral $d.Dn) -ErrorAction Stop" "Activation de $($d.Name)"; "Ordinateur $($d.Name) activé" } }
            }
            $acts += @{ Label = 'Supprimer'; Name = "Supprimer l'ordinateur $($c.Name)"; Data = $d
                        Confirm = { param($d) "Supprimer l'ordinateur $($d.Name) de l'annuaire ?`n`nSes clés de récupération BitLocker enregistrées dans l'annuaire sont supprimées avec lui. Si le poste sert encore, il devra rejoindre le domaine à nouveau (compte administrateur local nécessaire sur le poste)." }
                        Confirm2 = { param($d) "Dernière confirmation : la suppression de $($d.Name) est définitive (pas de corbeille de l'annuaire sauf si elle a été activée).`n`nDésactiver suffit le plus souvent. Supprimer quand même ?" }
                        Do = { param($d) Invoke-AdBody "Remove-ADObject -Identity $(ConvertTo-PsLiteral $d.Dn) -Recursive -Confirm:`$false -ErrorAction Stop" "Suppression de $($d.Name)"; "Ordinateur $($d.Name) supprimé de l'annuaire" } }
        }
        @{ Title = "$($c.Name)$(if ($c.Dc) { '  (contrôleur de domaine)' } elseif ($self) { '  (ce serveur)' })"; Detail = "$(if ($c.Os) { "$($c.Os) · " })$(if (-not $c.Enabled) { 'désactivé · ' })dernière connexion $(Format-AdDate $c.LastLogon)$(if ($null -ne $idle) { " (il y a $idle j)" })"
           State = $(if (-not $c.Enabled) { 'info' } elseif ($null -eq $idle -or $idle -gt $AdInactiveDays) { 'warn' } else { 'ok' }); Search = (ConvertTo-OuPath $c.Dn); Actions = $acts }
    }
    @(
        @{ Header = "COMPTES QUI EXPIRENT (MOINS DE $AdExpireSoonDays JOURS)"; Rows = @($expiring); Empty = 'Aucun compte actif n''expire bientôt.' }
        @{ Header = 'GROUPES DU CLIENT'; Rows = @($groups); Empty = 'Aucun groupe créé pour le client.'; Note = 'Groupes d''administration (Admins du domaine…) non proposés : à gérer dans « Utilisateurs et ordinateurs Active Directory ».' }
        @{ Header = 'UTILISATEURS'; Rows = @($users); Empty = 'Aucun compte de personne.' }
        @{ Header = 'ORDINATEURS (LES PLUS ANCIENNES CONNEXIONS EN PREMIER)'; Rows = @($computers); Empty = 'Aucun ordinateur.'; Note = "Point orange : aucune connexion depuis plus de $AdInactiveDays jours (poste disparu ou éteint longtemps)." }
    )
}

function Format-MembershipChanges($Changes, $Labels) {
    $t = ''
    if (@($Changes.Add).Count) { $t += "`n`nAjouter :`n" + ((@($Changes.Add) | ForEach-Object { "•  $(if ($Labels[$_]) { $Labels[$_] } else { $_ })" }) -join "`n") }
    if (@($Changes.Remove).Count) { $t += "`n`nRetirer :`n" + ((@($Changes.Remove) | ForEach-Object { "•  $(if ($Labels[$_]) { $Labels[$_] } else { $_ })" }) -join "`n") }
    $t
}

function Get-GroupMembersChoice($Info) {
    $choices = @($Info.Labels.Keys | Sort-Object { $Info.Labels[$_] } | ForEach-Object { [pscustomobject]@{ Key = $_; Label = $Info.Labels[$_]; Detail = (ConvertTo-OuPath $_); Checked = $Info.Current -contains $_; Enabled = $true } })
    $r = Show-ChoiceDialog "Membres de $($Info.Name)" 'Cochée = membre du groupe.' @(@{ Header = 'Utilisateurs'; NoAll = $true; Choices = $choices }) -Search
    if (-not $r) { return $null }
    $c = Get-MembershipChanges @($Info.Current) $r
    if (-not (@($c.Add).Count + @($c.Remove).Count)) { Show-Toast 'Aucun changement' 'info'; return $null }
    $Info + @{ Changes = $c }
}

function Get-UserGroupsChoice($Info) {
    $choices = @($Info.Groups | ForEach-Object { [pscustomobject]@{ Key = $_.Dn; Label = $_.Name; Detail = $_.Description; Checked = $Info.Current -contains $_.Dn; Enabled = $true } })
    if (-not $choices.Count) { [void](Show-XMessage 'Aucun groupe créé pour le client dans l''annuaire.' 'XPhare · Groupes' 'OK' 'Information'); return $null }
    $r = Show-ChoiceDialog "Groupes de $($Info.Name)" 'Cochée = membre du groupe.' @(@{ Header = 'Groupes du client'; NoAll = $true; Choices = $choices }) -Search
    if (-not $r) { return $null }
    $c = Get-MembershipChanges @($Info.Current) $r
    if (-not (@($c.Add).Count + @($c.Remove).Count)) { Show-Toast 'Aucun changement' 'info'; return $null }
    $Info + @{ Changes = $c }
}

function ConvertTo-PsList($Values) { '@(' + ((@($Values) | ForEach-Object { ConvertTo-PsLiteral $_ }) -join ', ') + ')' }

function New-GroupMembersBody([string]$GroupDn, $Changes) {
    $b = "`$g = $(ConvertTo-PsLiteral $GroupDn)`r`n"
    if (@($Changes.Add).Count) { $b += "Add-ADGroupMember -Identity `$g -Members $(ConvertTo-PsList $Changes.Add) -ErrorAction Stop`r`n" }
    if (@($Changes.Remove).Count) { $b += "Remove-ADGroupMember -Identity `$g -Members $(ConvertTo-PsList $Changes.Remove) -Confirm:`$false -ErrorAction Stop`r`n" }
    $b
}

function New-UserGroupsBody([string]$UserDn, $Changes) {
    $b = "`$u = $(ConvertTo-PsLiteral $UserDn)`r`n"
    if (@($Changes.Add).Count) { $b += "Add-ADPrincipalGroupMembership -Identity `$u -MemberOf $(ConvertTo-PsList $Changes.Add) -ErrorAction Stop`r`n" }
    if (@($Changes.Remove).Count) { $b += "Remove-ADPrincipalGroupMembership -Identity `$u -MemberOf $(ConvertTo-PsList $Changes.Remove) -Confirm:`$false -ErrorAction Stop`r`n" }
    $b
}

$ManageViews['Directory'] = @{ Label = 'Annuaire'; Title = 'Annuaire'; Sub = 'groupes et ordinateurs'; Glyph = 'E716'; Order = 50
    Intro = 'groupes et leurs membres, groupes d''un utilisateur, ordinateurs du domaine, comptes qui expirent.'
    Available = { $HasAdModule }; Read = 'Read-ManageDirectory'
    Functions = @('Read-ManageDirectory', 'Read-AdObjects', 'ConvertFrom-AdFileTime', 'Get-AdTargets', 'ConvertTo-OuPath'); Build = 'Get-ManageDirectorySections'
    Tools = @('dsa.msc', 'gpmc.msc') }
#endregion
