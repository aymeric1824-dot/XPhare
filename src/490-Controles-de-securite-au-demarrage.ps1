#region Contrôles de sécurité au démarrage
# Dossier source modifiable par tous : en administrateur, proposer de le verrouiller.
$script:RootWriters = @(Get-RootWriters $RootPath)
# Sécurisation proposée seulement pour un dossier d'un disque local : à la racine d'un disque, elle changerait
# les droits de tout le disque ; sur un partage, ceux du dossier sur le serveur du client.
# Type du disque lu sans WMI (0,1 s de moins au démarrage) et sans accès au disque : mêmes numéros que Win32_LogicalDisk
# (2 amovible, 3 local, 4 réseau).
$rootDisk = if ($RootPath -match '^([A-Za-z]:)') { try { [pscustomobject]@{ DriveType = [int](New-Object IO.DriveInfo $Matches[1]).DriveType } } catch { $null } }
$isLocalDir = $rootDisk.DriveType -eq 3 -and $RootPath -eq $Root
# Droits du dossier laissés tels quels (choix du technicien) : simple avertissement. Dossier modifiable par tous :
# pas de tâche de reprise en administrateur (Register-ResumeTask), la reprise demandera la confirmation de Windows.
if ($script:RootWriters.Count) {
    if ($IsAdmin -and -not $isLocalDir) {
        $where = if ($RootPath -ne $Root) { "à la racine du disque $Root" } elseif ($RootPath -like '\\*' -or $rootDisk.DriveType -eq 4) { 'sur un partage réseau' } else { 'sur un disque amovible' }
        [void]$script:StartupNotes.Add("Outil $where : le placer dans un dossier dédié d'un disque local (C:\Utilitaires)")
    }
    [void]$script:StartupNotes.Add('Dossier source modifiable par tous les utilisateurs')
}

# Lancé en administrateur avec un autre compte que celui de la session ouverte.
$script:OtherAccount = $null
if ($IsAdmin) {
    $sessionUser = Get-InteractiveUser
    if ($sessionUser -and $sessionUser -ne $env:USERNAME) {
        $script:OtherAccount = $sessionUser
        [void]$script:StartupNotes.Add("Compte admin $env:USERNAME ≠ session $sessionUser : favoris et réglages iront sur $env:USERNAME")
    }
}
#endregion
