#region Interface : fenêtres des réglages du serveur (services, mot de passe d'un compte du domaine)
$ServiceModeLabels = [ordered]@{ '' = 'INCHANGÉ'; Automatic = 'AUTOMATIQUE'; Manual = 'MANUEL'; Disabled = 'DÉSACTIVÉ' }

# Démarrage suivant au clic : inchangé → automatique → manuel → désactivé (sauté pour un service vital) → inchangé.
function Get-NextServiceMode([string]$Mode, [bool]$NoDisable) {
    $order = @('', 'Automatic', 'Manual', 'Disabled')
    $i = [array]::IndexOf($order, $Mode)
    $next = $order[($i + 1) % $order.Count]
    if ($next -eq 'Disabled' -and $NoDisable) { $next = '' }
    $next
}

# Services : une ligne par service, bouton du démarrage voulu (un clic passe au suivant), recherche. Rows : Name,
# Display, Current (état lisible), Want (démarrage conseillé, '' sinon), Why, NoDisable, Advised. Renvoie
# nom → démarrage pour les lignes modifiées, ou $null si annulé.
function Show-ServiceModeDialog($Rows) {
    if ($SelfTest) { Write-Log 'Test automatique : choix des services annulé.'; return $null }
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Services du serveur" Width="640" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" Padding="26,20,26,20">
    <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
    <Grid>
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <StackPanel Name="Head" Background="Transparent">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/>
          <TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock Text="Services du serveur" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
        <TextBlock FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,10" TextWrapping="Wrap" Text="Un clic sur le bouton d'un service change son démarrage : inchangé, automatique, manuel, désactivé. Les changements conseillés sont déjà réglés. Les services vitaux de Windows ne peuvent pas être désactivés."/>
        <Border Background="#17171B" BorderBrush="#3A3A42" BorderThickness="1" CornerRadius="6" Padding="8,6" Margin="0,0,0,6">
          <Grid>
            <TextBlock Name="FindHint" Text="Rechercher un service…" FontFamily="Consolas" FontSize="12" Foreground="#5C5C66" IsHitTestVisible="False"/>
            <TextBox Name="Find" Background="Transparent" BorderThickness="0" Foreground="#F4F4F6" CaretBrush="#0067C0" FontFamily="Consolas" FontSize="12"/>
          </Grid>
        </Border>
      </StackPanel>
      <ScrollViewer Name="Scroll" Grid.Row="1" VerticalScrollBarVisibility="Auto"><StackPanel Name="List" Margin="0,0,8,0"/></ScrollViewer>
      <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
        <Button Name="Cancel" Style="{DynamicResource XGhost}" Margin="0,0,10,0" IsCancel="True"><TextBlock Text="Annuler"/></Button>
        <Button Name="Ok" Style="{DynamicResource XPrimary}" IsDefault="True"><TextBlock Text="VALIDER"/></Button>
      </StackPanel>
    </Grid>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.FindName('Scroll').MaxHeight = [Math]::Max(240, [Windows.SystemParameters]::WorkArea.Height - 320)
    $list = $dlg.FindName('List')
    $states = New-Object System.Collections.ArrayList
    $dlg.Resources['XStates'] = $states
    $paint = { param($St) $St.Text.Text = $ServiceModeLabels[$St.Want]; $St.Text.Foreground = Get-Brush $(if ($St.Want -eq 'Disabled') { '#FF6A60' } elseif ($St.Want) { '#5FBF77' } else { '#7A7A84' }) }
    $dlg.Resources['XPaint'] = $paint
    foreach ($section in @(@('CONSEILLÉ', $true), @('TOUS LES SERVICES', $false))) {
        $part = @($Rows | Where-Object { [bool]$_.Advised -eq $section[1] })
        if (-not $part.Count) { continue }
        $hdr = New-Object Windows.Controls.TextBlock -Property @{ Text = $section[0]; FontFamily = 'Consolas'; FontSize = 10; FontWeight = 'Bold'; Margin = '0,12,0,10' }
        $hdr.Foreground = Get-Brush '#0067C0'
        [void]$list.Children.Add($hdr)
        foreach ($r in $part) {
            $grid = New-Object Windows.Controls.Grid -Property @{ Margin = '2,0,0,10' }
            [void]$grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
            [void]$grid.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition -Property @{ Width = 'Auto' }))
            $info = New-Object Windows.Controls.StackPanel -Property @{ Margin = '0,0,12,0' }
            [void]$info.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = "$($r.Display)"; FontSize = 13; FontWeight = 'Bold'; TextWrapping = 'Wrap' }))
            $detail = New-Object Windows.Controls.TextBlock -Property @{ Text = "$($r.Name) · $($r.Current)$(if ($r.Why) { " · $($r.Why)" })"; FontFamily = 'Consolas'; FontSize = 10.5; Margin = '0,2,0,0'; TextWrapping = 'Wrap' }
            $detail.Foreground = Get-Brush '#7A7A84'
            [void]$info.Children.Add($detail)
            [void]$grid.Children.Add($info)
            $label = New-Object Windows.Controls.TextBlock -Property @{ FontFamily = 'Consolas'; FontSize = 10.5; FontWeight = 'Bold' }
            $btn = New-Object Windows.Controls.Button -Property @{ Content = $label; Width = 120; VerticalAlignment = 'Center' }
            $btn.Style = $dlg.Resources['XGhost']
            [Windows.Controls.Grid]::SetColumn($btn, 1)
            $st = @{ Name = "$($r.Name)"; Want = "$($r.Want)"; NoDisable = [bool]$r.NoDisable; Text = $label; Row = $grid; Find = "$($r.Display) $($r.Name)" }
            if ($st.Want -eq 'Disabled' -and $st.NoDisable) { $st.Want = '' }
            $btn.Tag = $st
            & $paint $st
            $btn.Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $s.Tag.Want = Get-NextServiceMode $s.Tag.Want $s.Tag.NoDisable; & $w.Resources['XPaint'] $s.Tag })
            [void]$grid.Children.Add($btn)
            [void]$list.Children.Add($grid)
            [void]$states.Add($st)
        }
    }
    $dlg.FindName('Find').Add_TextChanged({
        param($s)
        $w = [Windows.Window]::GetWindow($s); $q = $s.Text.Trim()
        $w.FindName('FindHint').Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
        foreach ($st in $w.Resources['XStates']) { $st.Row.Visibility = if (-not $q -or $st.Find.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) { 'Visible' } else { 'Collapsed' } }
    })
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    if ($Window.IsVisible) { $dlg.Owner = $Window } else { $dlg.WindowStartupLocation = 'CenterScreen' }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -ne 'ok') { return $null }
    $res = [ordered]@{}
    foreach ($st in $states) { if ($st.Want) { $res[$st.Name] = $st.Want } }
    $res
}

# Nouveau mot de passe provisoire d'un compte du domaine (saisi deux fois, jamais écrit). Renvoie Password, Confirm
# (SecureString) et MustChange, ou $null si annulé.
function Show-XPasswordForm([string]$Account, [string]$ErrorText = '') {
    if ($SelfTest) { Write-Log 'Test automatique : mot de passe non saisi.'; return $null }
    $box = @"
<Style TargetType="PasswordBox">
  <Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="14"/><Setter Property="Background" Value="#17171B"/>
  <Setter Property="Foreground" Value="#F4F4F6"/><Setter Property="BorderBrush" Value="#3A3A42"/><Setter Property="CaretBrush" Value="#0067C0"/>
  <Setter Property="SelectionBrush" Value="#0067C0"/><Setter Property="Margin" Value="0,0,0,12"/>
  <Setter Property="Template"><Setter.Value>
    <ControlTemplate TargetType="PasswordBox">
      <Border Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="8,7">
        <ScrollViewer Name="PART_ContentHost" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
      </Border>
      <ControlTemplate.Triggers><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#0067C0"/></Trigger></ControlTemplate.Triggers>
    </ControlTemplate>
  </Setter.Value></Setter>
</Style>
"@
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Mot de passe" Width="460" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" Padding="26,20,26,20">
    <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
    <StackPanel>
      <StackPanel.Resources>$box</StackPanel.Resources>
      <StackPanel Name="Head" Background="Transparent">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/>
          <TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock Text="Nouveau mot de passe" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
        <TextBlock FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,16" TextWrapping="Wrap" Text="$(ConvertTo-XmlText "Compte $Account · mot de passe provisoire, à communiquer à l'utilisateur. Le compte est aussi déverrouillé.")"/>
      </StackPanel>
      <TextBlock Text="MOT DE PASSE" FontFamily="Consolas" FontSize="10" Foreground="#9A9AA3" Margin="0,0,0,5"/><PasswordBox Name="Password"/>
      <TextBlock Text="CONFIRMATION" FontFamily="Consolas" FontSize="10" Foreground="#9A9AA3" Margin="0,0,0,5"/><PasswordBox Name="Confirm"/>
      <CheckBox Name="MustChange" Style="{DynamicResource XCheck}" Margin="2,0,0,4" IsChecked="True"><TextBlock Text="L'utilisateur doit changer le mot de passe à la prochaine ouverture de session" FontSize="12.5" TextWrapping="Wrap"/></CheckBox>
      <TextBlock Name="Err" FontSize="12" Foreground="#FF6A60" TextWrapping="Wrap" Margin="0,6,0,0"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
        <Button Name="Cancel" Style="{DynamicResource XGhost}" Margin="0,0,10,0" IsCancel="True"><TextBlock Text="ANNULER"/></Button>
        <Button Name="Ok" Style="{DynamicResource XPrimary}" IsDefault="True"><TextBlock Text="VALIDER"/></Button>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $err = $dlg.FindName('Err'); $err.Text = $ErrorText; if (-not $ErrorText) { $err.Visibility = 'Collapsed' }
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    $dlg.Add_ContentRendered({ param($s) [void]$s.FindName('Password').Focus() })
    if ($Window.IsVisible) { $dlg.Owner = $Window } else { $dlg.WindowStartupLocation = 'CenterScreen' }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -ne 'ok') { return $null }
    @{ Password = $dlg.FindName('Password').SecurePassword.Copy(); Confirm = $dlg.FindName('Confirm').SecurePassword.Copy(); MustChange = [bool]$dlg.FindName('MustChange').IsChecked }
}
#endregion
