#region Infos poste
function Get-PosteInfo {
    $cs   = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
    $os   = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $prod = Get-CimInstance Win32_ComputerSystemProduct -ErrorAction SilentlyContinue
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction SilentlyContinue
    $cv   = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $brand = "$($cs.Manufacturer)".Split(' ')[0]
    $model = if ($cs.Manufacturer -match 'LENOVO' -and $prod.Version) { "Lenovo $($prod.Version)" }
             elseif ($brand -and "$($cs.Model)" -like "$brand*") { "$($cs.Model)" }
             else { "$($cs.Manufacturer) $($cs.Model)".Trim() }
    $ip = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = True' -ErrorAction SilentlyContinue | Where-Object DefaultIPGateway |
        ForEach-Object { $_.IPAddress | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } } | Select-Object -First 1
    $domain = if ($cs.PartOfDomain) { $cs.Domain }
              elseif (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo\*') { 'Entra ID (Azure AD)' }
              else { "Groupe de travail $($cs.Workgroup)" }
    [ordered]@{
        'PC'         = $env:COMPUTERNAME
        # Textes d'usine des PC assemblés (« To be filled by O.E.M. ») : pas un numéro.
        'N° série'   = $(if ($sn = "$($bios.SerialNumber)".Trim() -replace '(?i)^\s*(to be filled.*|default string|system serial number|not (specified|available|applicable)|none|n/?a|0+)\s*$', '') { $sn } else { 'non renseigné' })
        'Modèle'     = $model
        'Windows'    = '{0} {1} ({2}.{3})' -f ($os.Caption -replace '^Microsoft\s+', ''), $cv.DisplayVersion, $cv.CurrentBuild, $cv.UBR
        'RAM'        = $(if ($cs.TotalPhysicalMemory) { '{0:N0} Go' -f ($cs.TotalPhysicalMemory / 1GB) })
        'Disque C:'  = $(if ($disk.Size) { '{0:N0} Go libres / {1:N0} Go' -f ($disk.FreeSpace / 1GB), ($disk.Size / 1GB) })
        'IP'         = $ip
        'Domaine'    = $domain
        'BitLocker'  = Get-BitLockerState
        'Compte'     = "$env:USERDOMAIN\$env:USERNAME"
    }
}

# BitLocker : WMI exact en administrateur, sinon la propriété Explorateur (lisible sans droits).
function Get-BitLockerState {
    $bitlocker = $null
    if ($IsAdmin) {
        $vol = Get-CimInstance -Namespace root\cimv2\Security\MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume -Filter "DriveLetter='$env:SystemDrive'" -ErrorAction SilentlyContinue
        # Protection à 0 sur un disque chiffré : BitLocker suspendu (mise à jour du BIOS) ou chiffrement en cours, pas désactivé.
        if ($vol) {
            $bitlocker = if ($vol.ProtectionStatus -eq 1) { 'Activé' } elseif ($vol.ProtectionStatus -ne 0) { 'Inconnu' }
                         else { switch ($vol.ConversionStatus) { 1 { 'Suspendu' } 2 { 'Chiffrement en cours' } 3 { 'Déchiffrement en cours' } 4 { 'Chiffrement en pause' } 5 { 'Déchiffrement en pause' } default { 'Désactivé' } } }
        }
    }
    if (-not $bitlocker) {
        $bl = try { (New-Object -ComObject Shell.Application).NameSpace($env:SystemDrive).Self.ExtendedProperty('System.Volume.BitLockerProtection') } catch { $null }
        $bitlocker = switch ($bl) {
            { $_ -in 1, 6 } { 'Activé' }
            2 { 'Désactivé' }
            3 { 'Chiffrement en cours' }
            4 { 'Déchiffrement en cours' }
            5 { 'Suspendu' }
            8 { "En attente d'activation" }
            default { 'Inconnu' }
        }
        # Sans droits admin, lecture indirecte : le code Windows brut est indiqué pour vérification.
        if ($null -ne $bl) { $bitlocker += " (code $bl)" }
    }
    $bitlocker
}

$PosteInfoInCards = @('RAM', 'Disque C:', 'Domaine', 'BitLocker')
function Show-PosteInfo {
    $InfoPanel.Children.Clear()
    $info = Get-PosteInfo
    # Panneau = identité du poste ; mémoire, disque, domaine et BitLocker sont dans les cartes de la vue d'ensemble
    # (gardés dans Get-PosteInfo pour la fiche d'intervention).
    foreach ($k in @($info.Keys | Where-Object { $_ -notin $PosteInfoInCards })) {
        $v = if ($info[$k]) { "$($info[$k])" } else { '—' }
        $row = New-Xaml @"
<Grid XMLNS Margin="0,0,0,5">
  <Grid.ColumnDefinitions><ColumnDefinition Width="78"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <TextBlock Text="$(ConvertTo-XmlText $k.ToUpper())" FontFamily="Consolas" FontSize="9.5" Foreground="#5C5C66" VerticalAlignment="Center"/>
  <TextBlock Name="Val" Grid.Column="1" Text="$(ConvertTo-XmlText $v)" FontFamily="Consolas" FontSize="11" Foreground="#F4F4F6" TextTrimming="CharacterEllipsis" Cursor="Hand"/>
</Grid>
"@
        $val = $row.FindName('Val')
        $val.Tag = $v
        $val.ToolTip = "$v`n(cliquer pour copier)"
        if ($k -eq 'BitLocker' -and $v -notlike 'Activé*') { $val.Foreground = Get-Brush '#0067C0' }
        $val.Add_MouseEnter({ param($s) $s.TextDecorations = [Windows.TextDecorations]::Underline })
        $val.Add_MouseLeave({ param($s) $s.TextDecorations = $null })
        $val.Add_MouseLeftButtonUp({
            param($s)
            # Le presse-papiers peut être verrouillé un instant par une autre application.
            try { [Windows.Clipboard]::SetText([string]$s.Tag); Show-Toast "Copié : $($s.Tag)" }
            catch { Show-Toast 'Presse-papiers occupé, réessayez' 'warn' }
        })
        [void]$InfoPanel.Children.Add($row)
    }
    $PosteSummary.Text = "$($info['PC'])$(if ($info['N° série'] -ne 'non renseigné') { " · $($info['N° série'])" })"
}
#endregion

