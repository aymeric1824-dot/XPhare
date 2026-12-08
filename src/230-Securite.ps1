#region Sécurité
# Comptes « tout le monde » : Utilisateurs authentifiés, Utilisateurs, Tout le monde, Interactif.
$BroadSids = 'S-1-5-11', 'S-1-5-32-545', 'S-1-1-0', 'S-1-5-4'

# Renvoie les comptes non administrateurs qui peuvent écrire dans le dossier (vide = dossier sûr).
function Get-RootWriters([string]$Path) {
    $writeMask = 0x2 -bor 0x4 -bor 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x40000000 -bor 0x10000000
    $acl = Get-Acl -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $acl) { return @() }
    @($acl.Access | Where-Object {
        $_.AccessControlType -eq 'Allow' -and ([int64]$_.FileSystemRights -band $writeMask) -and
        $(try { $BroadSids -contains $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { $false })
    } | ForEach-Object { "$($_.IdentityReference)" } | Sort-Object -Unique)
}

# Éléments du panier sans signature numérique valide (exe, msi, ps1). Les .cmd/.bat ne peuvent pas être
# signés : toujours signalés tant que leur empreinte n'est pas validée.
function Get-UnsignedItems($Queue) {
    @(foreach ($it in $Queue) {
        if ($it.Type -notin 'Setup', 'Script') { continue }
        if ($it.Path -match '\.(cmd|bat)$') { [pscustomobject]@{ Item = $it; Status = 'Batch' }; continue }
        if ($it.Path -notmatch '\.(exe|msi|ps1)$') { continue }
        $sig = Get-AuthenticodeSignature -LiteralPath $it.Path -ErrorAction SilentlyContinue
        if ($sig.Status -ne 'Valid') { [pscustomobject]@{ Item = $it; Status = "$($sig.Status)" } }
        else { Write-Log "  Signé : $($it.Name) · $($sig.SignerCertificate.GetNameInfo('SimpleName', $false))" }
    })
}

# Compte de la session Windows ouverte (propriétaire de l'Explorateur).
# Compte de la session ouverte (propriétaire de l'Explorateur). Requête lente (≈ 0,8 s) : faite une fois, puis gardée,
# la session ne changeant pas tant que l'outil tourne. Sinon chaque lecture d'un fichier partagé figeait la fenêtre.
function Get-InteractiveOwner {
    if (-not $script:InteractiveOwner) {
        $sid = (Get-Process -Id $PID).SessionId
        $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sid | Select-Object -First 1
        if (-not $explorer) { return }
        $script:InteractiveOwner = @{ User = (Invoke-CimMethod -InputObject $explorer -MethodName GetOwner -ErrorAction SilentlyContinue).User
                                      Sid = (Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid -ErrorAction SilentlyContinue).Sid }
    }
    $script:InteractiveOwner
}
function Get-InteractiveUser { (Get-InteractiveOwner).User }
function Get-InteractiveUserSid { (Get-InteractiveOwner).Sid }

# Chemin du script pour une relance par un autre compte (administrateur) : un lecteur réseau (Z:) n'existe
# que dans la session qui l'a connecté, il est remplacé par son chemin \\serveur\partage.
function Get-LaunchPath {
    $p = $PSCommandPath
    if ($p -match '^([A-Za-z]:)\\') {
        $drive = $Matches[1]
        $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'" -ErrorAction SilentlyContinue
        if ($d.DriveType -eq 4 -and $d.ProviderName) { return $d.ProviderName.TrimEnd('\') + $p.Substring(2) }
        # Lecteur créé par « subst » (vu comme un disque local, mais propre à la session) : dossier réel.
        foreach ($l in @(& subst.exe 2>$null)) {
            if ($l -match "^$([regex]::Escape($drive))\\: => (.+)$") { return $Matches[1].TrimEnd('\') + $p.Substring(2) }
        }
    }
    $p
}

# Fichier partagé entre comptes (reprise, instantané) : modifiable par le compte de la session ouverte,
# en plus de son créateur et des administrateurs, et non par tous les utilisateurs du poste.
function Grant-SessionAccess([string]$Path) {
    $sid = Get-InteractiveUserSid
    if (-not $sid) { $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    & icacls.exe $Path /grant "*${sid}:(M)" | Out-Null
    # Écrit par un administrateur : propriétaire « Administrateurs », reconnu par Test-TrustedFile quel que soit le compte.
    if ($IsAdmin) { & icacls.exe $Path /setowner '*S-1-5-32-544' | Out-Null }
}

# Fichier partagé de ProgramData\XPhare, où tout compte peut déposer un fichier : accepté seulement s'il
# appartient aux administrateurs, au système, au compte qui lance l'outil ou au compte de la session.
function Test-TrustedFile([string]$Path) {
    $owner = try { (Get-Acl -LiteralPath $Path).GetOwner([Security.Principal.SecurityIdentifier]).Value } catch { $null }
    if (-not $owner) { return $false }
    $trusted = @('S-1-5-32-544', 'S-1-5-18', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value, (Get-InteractiveUserSid)) | Where-Object { $_ }
    $trusted -contains $owner
}
#endregion

