#region Détection des logiciels installés
function ConvertTo-Norm([string]$s) { $s.ToLower() -replace '[^a-z0-9]', '' }

# Lecture directe du registre (Get-ItemProperty : 0,5 à 0,8 s, appelé avant et après chaque installateur, en fin de
# panier et pour les alertes ; ici quelques dizaines de millisecondes). System : composant caché de Windows.
function Get-InstalledApps {
    $roots = @(@([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'),
               @([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'),
               @([Microsoft.Win32.Registry]::CurrentUser, 'Software\Microsoft\Windows\CurrentVersion\Uninstall'))
    $list = New-Object System.Collections.ArrayList
    foreach ($r in $roots) {
        $base = try { $r[0].OpenSubKey($r[1]) } catch { $null }
        if (-not $base) { continue }
        try {
            foreach ($sub in $base.GetSubKeyNames()) {
                $k = try { $base.OpenSubKey($sub) } catch { $null }
                if (-not $k) { continue }
                try {
                    $name = "$($k.GetValue('DisplayName'))"
                    if (-not $name) { continue }
                    [void]$list.Add([pscustomobject]@{ Name = $name; Key = $sub; Norm = ConvertTo-Norm $name; Version = "$($k.GetValue('DisplayVersion'))"; System = "$($k.GetValue('SystemComponent'))" -eq '1' })
                }
                finally { $k.Close() }
            }
        }
        finally { $base.Close() }
    }
    $list.ToArray()
}

function Get-NameTokens([string]$s) {
    $s = $s -creplace '(?<=[a-z])(?=[A-Z])', ' '
    # La virgule garde un tableau même avec un seul mot (sinon PowerShell renvoie la chaîne seule).
    , @($s.ToLower() -split '[^a-z0-9]+' | Where-Object { $_.Length -ge 2 -and $_ -notmatch '^\d+$' -and $NoiseWords -notcontains $_ })
}

function Get-MsiProperties([string]$Path) {
    $r = @{}
    try {
        $wi = New-Object -ComObject WindowsInstaller.Installer
        $db = $wi.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $wi, @($Path, 0))
        foreach ($prop in 'ProductCode', 'ProductName') {
            $view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @("SELECT Value FROM Property WHERE Property='$prop'"))
            [void]$view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
            $rec = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
            if ($rec) { $r[$prop] = $rec.GetType().InvokeMember('StringData', 'GetProperty', $null, $rec, @(1)) }
            [void]$view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null)
        }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($db)
    }
    catch {}
    return $r
}

# Renvoie le nom du logiciel installé correspondant à l'installateur, sinon $null.
function Find-Installed($File) {
    if ($File.Extension -eq '.msi') {
        $p = Get-MsiProperties $File.FullName
        $hit = $script:Installed | Where-Object { ($p.ProductCode -and $_.Key -eq $p.ProductCode) -or ($p.ProductName -and $_.Norm -eq (ConvertTo-Norm $p.ProductName)) } | Select-Object -First 1
        return $(if ($hit) { $hit.Name })
    }
    $norm = ConvertTo-Norm $File.BaseName
    foreach ($k in $InstallAliases.Keys) {
        if ($norm -match $k) {
            $hit = $script:Installed | Where-Object { $_.Norm -match $InstallAliases[$k] } | Select-Object -First 1
            return $(if ($hit) { $hit.Name })
        }
    }
    $tokens = Get-NameTokens $File.BaseName
    if ($File.BaseName -match '^Ninite') {
        # Pack Ninite : "installé" seulement si tous les logiciels du pack sont présents.
        $found = @($tokens | Where-Object { $t = $_; @($script:Installed | Where-Object { $_.Norm.Contains($t) }).Count })
        return $(if ($tokens.Count -and $found.Count -eq $tokens.Count) { 'Pack complet : ' + ($tokens -join ', ') })
    }
    if (-not $tokens.Count -or $tokens[0].Length -lt 3) { return $null }
    $hit = $script:Installed | Where-Object { $_.Norm.Contains($tokens[0]) -and ($tokens.Count -lt 2 -or $_.Norm.Contains($tokens[1])) } | Select-Object -First 1
    if ($hit) { $hit.Name }
}

function Update-InstalledState {
    $script:Installed = Get-InstalledApps
    $desktops = [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory')
    foreach ($it in $script:Items) {
        $it.Installed = $null
        $it.InstalledInfo = $null
        switch ($it.Type) {
            'Setup' {
                # Fichier disparu depuis l'analyse (supprimé, mis en quarantaine, clé USB retirée).
                $file = Get-Item -LiteralPath $it.Path -ErrorAction SilentlyContinue
                if (-not $file) { $it.Installed = 'INTROUVABLE'; $it.InstalledInfo = "Fichier absent : $($it.Path)"; continue }
                $hit = Find-Installed $file
                if ($hit) { $it.Installed = 'DÉJÀ INSTALLÉ'; $it.InstalledInfo = $hit }
            }
            'Shortcut' {
                $leaf = Get-ShortcutTargetName $it.Path
                if ($desktops | Where-Object { Test-Path -LiteralPath (Join-Path $_ $leaf) }) { $it.Installed = 'DÉJÀ PRÉSENT' }
            }
            'System' {
                $check = $SystemActions[$it.Path].Check
                if ($check -and (& $check)) { $it.Installed = 'DÉJÀ ACTIF' }
            }
            'Web' {
                # Déjà installé : le lancement le met à jour.
                $hit = if ($it.Path -eq 'Microsoft365') { (Get-OfficeC2RProducts) -join ', ' }
                       elseif ($WebApps[$it.Path][1]) { $p = $WebApps[$it.Path][1]; @($script:Installed | Where-Object { $_.Name -match $p } | Select-Object -First 1).Name }
                if ($hit) { $it.Installed = 'DÉJÀ INSTALLÉ'; $it.InstalledInfo = "$hit · mis à jour au lancement" }
            }
        }
    }
}
#endregion

