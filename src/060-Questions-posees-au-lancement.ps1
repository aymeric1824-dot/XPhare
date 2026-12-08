#region Questions posées au lancement
# Toutes les questions sont posées avant la première installation : le panier tourne ensuite sans surveillance
# (sauf la saisie du compte de domaine quand l'outil n'est pas lancé en administrateur).
function Initialize-SystemChoices($Queue, [switch]$Keep) {
    # -Keep (relance des erreurs) : réponses du lancement précédent reprises, seules les nouvelles questions sont posées.
    if (-not $Keep -or -not $script:Prepared) { $script:Prepared = @{} }
    # Reprise après redémarrage : réponses du lancement d'origine, sans reposer les questions.
    $saved = if ($script:ResumeAnswersId) { Read-ResumeAnswers }
    # Favoris : Chrome doit être fermé au moment de l'import, en fin de panier. L'accord est demandé maintenant.
    $script:CloseChromeOk = [bool]($saved -and $saved.CloseChromeOk)
    if (-not $script:CloseChromeOk -and @($Queue | Where-Object Type -eq 'Bookmarks').Count -and (Get-Process chrome -ErrorAction SilentlyContinue)) {
        $answer = (Show-XMessage ("Google Chrome est ouvert. Il sera fermé automatiquement au moment d'importer les favoris, en fin de panier (les onglets se rouvrent au lancement suivant).`n`nOui : d'accord`nNon : annuler le lancement (fermer Chrome soi-même avant)") ('XPhare · Favoris') ('YesNo') ('Question'))
        if ($answer -ne 'Yes') { Write-Log 'Lancement annulé : Chrome ouvert.' 'WARN'; return $false }
        $script:CloseChromeOk = $true
    }
    $steps = [ordered]@{ Rename = { Get-RenameChoice }; Domain = { Get-DomainChoice }; LocalUser = { Get-LocalUserChoice }; Bloat = { Get-BloatChoice }; Taskbar = { Get-TaskbarChoice }
                         StartMenu = { Get-StartChoice }; DefaultApps = { Get-DefaultAppsChoice }
                         Uninstall = { Get-UninstallChoice }; OldProfiles = { Get-OldProfilesChoice }; Browsers = { Get-BrowserChoice }; Microsoft365 = { Get-OfficeChoice }
                         ServerFeatures = { Get-ServerFeaturesChoice }; ServerServices = { Get-ServerServicesChoice }; AdNewUser = { Get-AdNewUserChoice }
                         AdResetPassword = { Get-AdResetPasswordChoice }; AdUnlock = { Get-AdUnlockChoice }; AdEnable = { Get-AdEnableChoice }
                         DataBackup = { Get-DataBackupChoice }; Privacy = { Get-PrivacyChoice }
                         Update = { Get-UpdateChoice } }
    $ids = @($Queue | Where-Object { $_.Type -in 'System', 'Web' } | ForEach-Object Path)
    foreach ($id in $steps.Keys) {
        if ($ids -notcontains $id) { continue }
        if ($Keep -and $script:Prepared.ContainsKey($id)) { continue }
        $label = if ($SystemActions.Contains($id)) { $SystemActions[$id].Name } else { $WebApps[$id][0] }
        if ($saved -and $saved.Prepared -and $saved.Prepared.ContainsKey($id)) {
            $script:Prepared[$id] = $saved.Prepared[$id]
            Write-Log "  Réponse d'avant le redémarrage reprise : $label"
            continue
        }
        $StatusText.Text = "Préparation · $label"
        Update-UI
        $answer = & $steps[$id]
        if ($null -eq $answer) { Write-Log "Lancement annulé à l'étape « $label »." 'WARN'; return $false }
        $script:Prepared[$id] = $answer
    }
    # Passages automatiques des mises à jour (Invoke-UpdateLoopNext) : demandé une fois, au premier passage seulement.
    if (-not $Keep -and -not $script:StartupMode -and $script:LoopRound -eq 0 -and
        @($Queue | Where-Object { $_.Type -eq 'System' -and $_.Path -in 'Update', 'OemUpdate', 'AppsUpdate' }).Count) {
        $a = Show-XMessage ("Repasser les mises à jour jusqu'à ce que tout soit à jour ?`n`n" +
            "Windows Update et les mises à jour du constructeur en proposent souvent de nouvelles après un redémarrage.`n`n" +
            "Oui : l'outil redémarre le poste si besoin et relance les mises à jour tout seul, $UpdateLoopMax passages au plus (la session doit être rouverte après chaque redémarrage si elle ne s'ouvre pas seule)`n" +
            "Non : un seul passage") 'XPhare · Mises à jour' 'YesNoCancel' 'Question'
        if ($a -eq 'Cancel' -or -not $a) { Write-Log 'Lancement annulé à la question des passages de mises à jour.' 'WARN'; return $false }
        if ($a -eq 'Yes') { $script:LoopRound = 1; Write-Log "Mises à jour : passages automatiques, $UpdateLoopMax au plus." }
    }
    $true
}

function Get-RenameChoice {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $name = $env:COMPUTERNAME
    while ($true) {
        $name = (Show-XInput ('Nouveau nom du PC (15 caractères max : lettres, chiffres, tirets) :') ('XPhare · Renommer le PC') ($name))
        if (-not $name) { return $null }
        if ($name -match '^[A-Za-z0-9-]{1,15}$' -and $name -notmatch '^\d+$') { return $name }
        [void](Show-XMessage ("Nom invalide : $name`n`n15 caractères maximum, lettres, chiffres et tirets, pas uniquement des chiffres.") ('XPhare · Renommer le PC') ('OK') ('Warning'))
    }
}

function Get-DomainChoice {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $dom = ''   # jamais prérempli : le domaine du technicien n'est pas celui du client
    while ($true) {
        $dom = (Show-XInput ('Nom DNS du domaine du client à joindre (ex. client.local) :') ('XPhare · Joindre un domaine') ($dom))
        if (-not $dom) { return $null }
        if ($dom -notmatch '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$') {
            [void](Show-XMessage ("Nom de domaine invalide : $dom") ('XPhare · Joindre un domaine') ('OK') ('Warning'))
            continue
        }
        try { Resolve-DnsName "_ldap._tcp.dc._msdcs.$dom" -Type SRV -DnsOnly -ErrorAction Stop | Out-Null; break }
        catch {
            $answer = (Show-XMessage ("Aucun contrôleur de domaine trouvé pour $dom.`nLe poste doit être sur le réseau du client, avec son DNS.`n`nOui : saisir un autre nom`nNon : annuler le lancement") ('XPhare · Joindre un domaine') ('YesNo') ('Warning'))
            if ($answer -ne 'Yes') { return $null }
        }
    }
    # En administrateur, le compte est demandé dès maintenant et la jonction se fait dans l'outil.
    $cred = $null
    if ($IsAdmin) {
        $cred = Get-Credential -Message "Compte autorisé à joindre le domaine $dom (ex. $dom\administrateur)"
        if (-not $cred) { return $null }
    }
    @{ Domain = $dom; Credential = $cred }
}

# Compte client : nom vérifié maintenant. En administrateur, le mot de passe est saisi maintenant (gardé en mémoire
# seulement, jamais écrit) ; sinon il est saisi dans la fenêtre administrateur qui crée le compte.
function Get-LocalUserChoice {
    $v = @{}; $err = ''
    while ($true) {
        # Sans droits administrateur, le mot de passe est saisi (deux fois) dans la fenêtre administrateur.
        $v = Show-XAccountForm $v $err -WithPassword:$IsAdmin
        if (-not $v) { return $null }
        $name = $v.Login
        $err = if (-not $v.First -or -not $v.Last) { 'Prénom et nom obligatoires.' }
               elseif (-not $name) { 'Identifiant de connexion obligatoire.' }
               elseif ($name -notmatch '^[^\\/\[\]:;|=,+*?<>@"\s]{1,20}$' -or $name -match '^\.+$') { "Identifiant invalide : 20 caractères maximum, sans espace ni \ / [ ] : ; | = , + * ? < > @ `"." }
               elseif (Get-LocalUser -Name $name -ErrorAction SilentlyContinue) { "Le compte $name existe déjà sur ce poste." }
               elseif ($v.Full.Length -gt 256) { 'Nom complet trop long (256 caractères maximum).' }
               elseif ($v.Desc.Length -gt 48) { "Description trop longue : $($v.Desc.Length) caractères (48 maximum pour Windows)." }
               elseif ($IsAdmin -and -not $v.Password.Length) { 'Mot de passe obligatoire.' }
               elseif ($IsAdmin -and -not (Test-SamePassword $v.Password $v.Confirm)) { 'Les deux mots de passe sont différents : les saisir à nouveau.' }
        if (-not $err) { break }
    }
    if (-not $v.Full) { $v.Full = "$($v.First) $($v.Last)" }
    # Mot de passe gardé en mémoire seulement (jamais écrit : retiré des réponses enregistrées pour la reprise).
    $cred = if ($IsAdmin) { New-Object Management.Automation.PSCredential $name, $v.Password }
    @{ Name = $name; FullName = $v.Full; Description = $v.Desc; MustChange = $v.MustChange; CannotChange = $v.CannotChange
       NeverExpires = $v.NeverExpires; Disabled = $v.Disabled; Credential = $cred }
}

function Get-BloatChoice {
    $present = @(Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object Name)
    # Applications prévues pour les futurs comptes (lisible sans droits administrateur).
    $present += @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Applications' -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName.Split('_')[0] })
    $choices = @(foreach ($pattern in $BloatApps.Keys) {
        $names = @($present | Where-Object { $_ -like $pattern } | Sort-Object -Unique)
        if ($names.Count) { [pscustomobject]@{ Key = $pattern; Label = $BloatApps[$pattern][0]; Detail = ($names -join ', '); Checked = $BloatApps[$pattern][1]; Enabled = $true } }
    })
    if (-not $choices.Count) { return @{ Selected = @() } }
    $r = Show-ChoiceDialog 'Applications inutiles' 'Cochée = désinstallée pour tous les comptes du poste, et pour les futurs comptes. Appliqué pendant le panier.' @(@{ Header = 'Présentes sur ce poste'; Choices = $choices })
    if (-not $r) { return $null }
    @{ Selected = @($choices | Where-Object { $r[$_.Key] }) }
}
#endregion

