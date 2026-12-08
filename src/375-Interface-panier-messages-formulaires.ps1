function New-BasketRow($Item, [string]$Num) {
    $row = New-FromTemplate 'BasketRow' { @"
<Grid Margin="0,0,12,8" Background="Transparent">
$GlowLayer
  <!-- Repères d'insertion pendant un glisser-déposer -->
  <Border Name="LineTop" Height="2" CornerRadius="1" Background="#0067C0" VerticalAlignment="Top" Margin="0,-5,0,0" Visibility="Hidden" IsHitTestVisible="False" Panel.ZIndex="2"/>
  <Border Name="LineBottom" Height="2" CornerRadius="1" Background="#0067C0" VerticalAlignment="Bottom" Margin="0,0,0,-5" Visibility="Hidden" IsHitTestVisible="False" Panel.ZIndex="2"/>
  <Border Name="Card" Padding="14,10" CornerRadius="8" BorderThickness="1">
    <Border.RenderTransform><TranslateTransform/></Border.RenderTransform>
    <Border.Style>
      <Style TargetType="Border">
        <Setter Property="Background" Value="#131316"/>
        <Setter Property="BorderBrush" Value="#24242A"/>
        <Style.Triggers>
$HoverTrigger
        </Style.Triggers>
      </Style>
    </Border.Style>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="62"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Cursor="SizeNS" Background="Transparent" ToolTip="Glisser pour changer l'ordre">
        <TextBlock Text="&#xE76F;" FontFamily="$IconFont" FontSize="12" Foreground="#5C5C66" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <TextBlock Name="NumText" FontFamily="Consolas" Foreground="#0067C0" VerticalAlignment="Center"/>
      </StackPanel>
      <Border Grid.Column="1" Width="30" Height="30" CornerRadius="7" Background="#3A0E0C" Margin="0,0,12,0">
        <TextBlock Name="Glyph" FontFamily="$IconFont" FontSize="13" Foreground="#FF3B30" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <StackPanel Grid.Column="2" VerticalAlignment="Center">
        <TextBlock Name="NameText" FontWeight="Bold" FontSize="13" Foreground="#F4F4F6" TextTrimming="CharacterEllipsis"/>
        <TextBlock Name="WhereText" FontFamily="Consolas" FontSize="11" Foreground="#8A8A94" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
      </StackPanel>
      <Border Name="StaBox" Grid.Column="3" CornerRadius="9" Padding="7,2" VerticalAlignment="Center" Margin="12,0,0,0" Visibility="Collapsed">
        <TextBlock Name="Sta" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold"/>
      </Border>
      <Button Name="Retry" Grid.Column="4" Style="{DynamicResource XGhost}" Padding="10,5" FontSize="10.5" Margin="10,0,0,0" Visibility="Collapsed">
        <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="$IconFont" FontSize="10" VerticalAlignment="Center" Margin="0,0,6,0"/><TextBlock Text="Réessayer" VerticalAlignment="Center"/></StackPanel>
      </Button>
      <Button Name="Del" Grid.Column="5" Style="{DynamicResource XClose}" Margin="12,0,0,0" ToolTip="Retirer du panier">
        <TextBlock Text="&#xE711;" FontFamily="$IconFont" FontSize="11"/>
      </Button>
    </Grid>
  </Border>
</Grid>
"@ }
    $row.FindName('NumText').Text = $Num
    $row.FindName('Glyph').Text = ConvertTo-Glyph $TypeIcons[$Item.Type]
    $row.FindName('NameText').Text = $Item.Name
    $row.FindName('WhereText').Text = if ($Item.Type -eq 'System') { $Item.Where } else { "$($Types[$Item.Type].Label) · $($Item.Where)" }
    Set-LazyItemTip $row $Item
    $row.Tag = $Item
    $del = $row.FindName('Del')
    $del.Tag = $Item
    $del.Add_Click($Handlers.BasketDel)
    # Élément en erreur : relancé seul, sans refaire tout le panier.
    $retry = $row.FindName('Retry')
    $retry.Tag = $Item
    $retry.Add_Click($Handlers.BasketRetry)
    $Item.RetryButton = $retry
    $Item.StatusText = $row.FindName('Sta')
    $Item.StatusBox = $row.FindName('StaBox')
    Set-ItemState $Item $Item.State
    $row
}

# Emplacements animés pendant un chargement : lignes grises au contour des résultats à venir, parcourues
# par un reflet. L'animation ne tourne que tant que les lignes sont affichées.
function New-Skeleton([int]$Rows = 5) {
    $panel = New-Object Windows.Controls.StackPanel
    $brush = New-Object Windows.Media.LinearGradientBrush
    $brush.StartPoint = New-Object Windows.Point 0, 0; $brush.EndPoint = New-Object Windows.Point 1, 0
    foreach ($gs in @(@('#00FFFFFF', 0.3), @('#16FFFFFF', 0.5), @('#00FFFFFF', 0.7))) { $brush.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString($gs[0])), $gs[1])) }
    $brush.RelativeTransform = New-Object Windows.Media.TranslateTransform -1, 0
    $widths = 260, 180, 320, 220, 280, 200, 240, 300
    for ($i = 0; $i -lt $Rows; $i++) {
        $row = New-Xaml @"
<Grid XMLNS Margin="0,0,12,8" Height="54">
  <Border CornerRadius="8" Background="#131316" BorderBrush="#24242A" BorderThickness="1"/>
  <Border Width="30" Height="30" CornerRadius="15" Background="#1C1C21" HorizontalAlignment="Left" Margin="14,0,0,0"/>
  <StackPanel Margin="58,13,0,0">
    <Border Height="11" Width="$($widths[$i % 8])" CornerRadius="3" Background="#1E1E24" HorizontalAlignment="Left"/>
    <Border Height="8" Width="$([int]($widths[($i + 3) % 8] * 1.4))" CornerRadius="3" Background="#18181D" HorizontalAlignment="Left" Margin="0,8,0,0"/>
  </StackPanel>
  <Rectangle Name="Shine" RadiusX="8" RadiusY="8" IsHitTestVisible="False"/>
</Grid>
"@
        $row.FindName('Shine').Fill = $brush
        $row.Opacity = 1 - $i * 0.11
        [void]$panel.Children.Add($row)
    }
    $panel.Tag = $brush
    $panel.Add_Loaded({
        param($s)
        if ($LightMode) { return }
        $a = New-Animation -1 1 1400
        $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $s.Tag.RelativeTransform.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $a)
    })
    $panel.Add_Unloaded({ param($s) $s.Tag.RelativeTransform.BeginAnimation([Windows.Media.TranslateTransform]::XProperty, $null) })
    $panel
}

function Add-EmptyMessage([string]$Text, [string]$Glyph = 'E946') {
    $el = New-Xaml @"
<StackPanel XMLNS Margin="0,48,0,0" HorizontalAlignment="Center">
  <TextBlock Text="&#x$Glyph;" FontFamily="$IconFont" FontSize="46" Foreground="#2E2E35" HorizontalAlignment="Center"/>
  <TextBlock Text="$(ConvertTo-XmlText $Text)" FontFamily="Consolas" FontSize="12" Foreground="#5C5C66" Margin="0,14,0,0" HorizontalAlignment="Center"/>
</StackPanel>
"@
    [void]$ContentPanel.Children.Add($el)
    Start-Entrance $el 0
}

# Fenêtre de choix à l'habillage de l'outil : groupes de cases à cocher.
# $Groups : @{ Header; Choices = objets Key, Label, Detail, Checked, Enabled }. Renvoie Key -> coché, ou $null si annulé.
# Message aux couleurs de l'outil, à la place de la boîte Windows standard. Mêmes paramètres et mêmes réponses
# ('OK', 'Yes', 'No', 'Cancel'). -Countdown : réponse par défaut (premier bouton) donnée seule après N secondes,
# sauf si l'on clique ou tape dans la fenêtre. Hors de la fenêtre principale (file d'exécution, interface non
# chargée) : boîte Windows standard.
function Show-XMessage([string]$Text, [string]$Title = 'XPhare', [string]$Buttons = 'OK', [string]$Icon = 'Information', [int]$Countdown = 0, [switch]$Topmost) {
    # Test automatique (-Test) : aucune question affichée, réponse négative.
    if ($SelfTest) { Write-Log "Test automatique : question « $Title » laissée sans réponse."; return $(if ($Buttons -eq 'OK') { 'OK' } else { 'No' }) }
    $styled = try { $Window -and $Window.Dispatcher.CheckAccess() -and $Window.Resources.Contains('XPrimary') } catch { $false }
    if (-not $styled) { return "$([Windows.MessageBox]::Show($Text, $Title, $Buttons, $Icon))" }
    $tag, $color = switch -Regex ($Icon) {
        'Warning|Exclamation' { 'ATTENTION', '#F0A020'; break }
        'Error|Stop|Hand'     { 'ERREUR', '#0067C0'; break }
        'Question'            { 'QUESTION', '#9A9AA3'; break }
        default               { 'INFORMATION', '#9A9AA3' }
    }
    $head = $Title -replace '^XPhare\s*·?\s*', ''
    if (-not $head) { $head = 'XPhare' }
    $names = @(switch ($Buttons) { 'YesNo' { 'Yes', 'No' } 'YesNoCancel' { 'Yes', 'No', 'Cancel' } 'OKCancel' { 'OK', 'Cancel' } default { 'OK' } })
    $labels = @{ Yes = 'OUI'; No = 'NON'; Cancel = 'ANNULER'; OK = 'OK' }
    $cancel = if ($names -contains 'Cancel') { 'Cancel' } elseif ($names -contains 'No') { 'No' } else { 'OK' }
    $dlg = New-Xaml @"
<Window XMLNS Title="$(ConvertTo-XmlText $Title)" Width="540" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" Padding="26,20,26,20">
    <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
    <Grid>
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <StackPanel Name="Head" Background="Transparent">
        <Grid>
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/>
            <TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock Text="$tag" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="$color" HorizontalAlignment="Right" VerticalAlignment="Center"/>
        </Grid>
        <TextBlock Text="$(ConvertTo-XmlText $head)" FontSize="22" FontWeight="Bold" Margin="0,10,0,12" TextWrapping="Wrap"/>
      </StackPanel>
      <ScrollViewer Name="Scroll" Grid.Row="1" VerticalScrollBarVisibility="Auto">
        <TextBlock Name="Body" FontSize="13" Foreground="#C8C8CE" TextWrapping="Wrap" LineHeight="19" Margin="0,0,8,0"/>
      </ScrollViewer>
      <Grid Grid.Row="2" Margin="0,20,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <TextBlock Name="Timer" FontFamily="Consolas" FontSize="11" Foreground="#F0A020" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,14,0"/>
        <StackPanel Name="Buttons" Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right"/>
      </Grid>
    </Grid>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.FindName('Body').Text = $Text
    $dlg.FindName('Scroll').MaxHeight = [Math]::Max(200, [Windows.SystemParameters]::WorkArea.Height - 320)
    # Boutons secondaires à gauche, réponse principale (premier bouton) à droite.
    $panel = $dlg.FindName('Buttons')
    for ($i = $names.Count - 1; $i -ge 0; $i--) {
        $b = New-Object Windows.Controls.Button
        $b.Style = $dlg.Resources[$(if ($i -eq 0) { 'XPrimary' } else { 'XGhost' })]
        $t = New-Object Windows.Controls.TextBlock; $t.Text = $labels[$names[$i]]; $b.Content = $t
        $b.Tag = $names[$i]
        $b.Margin = New-Object Windows.Thickness $(if ($i -eq 0) { 0 } else { 10 }), 0, 0, 0
        if ($i -eq 0) { $b.IsDefault = $true }
        if ($names[$i] -eq $cancel) { $b.IsCancel = $true }
        $b.Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = $s.Tag; $w.Close() })
        [void]$panel.Children.Insert(0, $b)
    }
    if ($Countdown -gt 0) {
        $timerText = $dlg.FindName('Timer')
        $state = @{ Left = $Countdown; Label = $labels[$names[0]] }
        $tm = New-Object Windows.Threading.DispatcherTimer
        $tm.Interval = [TimeSpan]::FromSeconds(1)
        $tm.Tag = @{ Dialog = $dlg; State = $state; Text = $timerText; Default = $names[0] }
        $show = { param($x) $x.Text.Text = "« $($x.State.Label) » automatique dans $($x.State.Left) s · cliquer pour arrêter" }
        & $show $tm.Tag
        $tm.Add_Tick({
            param($s)
            $x = $s.Tag; $x.State.Left--
            if ($x.State.Left -le 0) { $s.Stop(); $x.Dialog.Tag = $x.Default; $x.Dialog.Close(); return }
            $x.Text.Text = "« $($x.State.Label) » automatique dans $($x.State.Left) s · cliquer pour arrêter"
        })
        # Le technicien est là : plus de réponse automatique.
        $dlg.Tag = $null
        $stop = { param($s) $t = $s.Resources['XTimer']; if ($t -and $t.IsEnabled) { $t.Stop(); $s.FindName('Timer').Text = '' } }
        $dlg.Resources['XTimer'] = $tm
        $dlg.Add_PreviewMouseDown($stop)
        $dlg.Add_PreviewKeyDown($stop)
        $dlg.Add_Closed({ param($s) $s.Resources['XTimer'].Stop() })
        $tm.Start()
    }
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    if ($Window.IsVisible) { $dlg.Owner = $Window }
    else { $dlg.WindowStartupLocation = 'CenterScreen'; $dlg.ShowInTaskbar = $true; $dlg.Topmost = $true }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    # Au premier plan, devant les autres fenêtres (dont la fenêtre XPhare d'origine), puis rendue normale une fois vue.
    if ($Topmost) { $dlg.Topmost = $true; $dlg.ShowInTaskbar = $true; $dlg.Add_ContentRendered({ param($s) $s.Activate() | Out-Null; [Media.SystemSounds]::Asterisk.Play() }) }
    switch ($tag) { 'ATTENTION' { [Media.SystemSounds]::Exclamation.Play() } 'ERREUR' { [Media.SystemSounds]::Hand.Play() } }
    [void]$dlg.ShowDialog()
    if ($dlg.Tag) { "$($dlg.Tag)" } else { $cancel }
}

# Saisie d'un texte aux couleurs de l'outil. Renvoie le texte, ou une chaîne vide si l'on annule.
function Show-XInput([string]$Prompt, [string]$Title = 'XPhare', [string]$Default = '') {
    if ($SelfTest) { Write-Log "Test automatique : saisie « $Title » laissée vide."; return '' }
    $styled = try { $Window -and $Window.Dispatcher.CheckAccess() -and $Window.Resources.Contains('XPrimary') } catch { $false }
    if (-not $styled) { Add-Type -AssemblyName Microsoft.VisualBasic; return [Microsoft.VisualBasic.Interaction]::InputBox($Prompt, $Title, $Default) }
    $head = $Title -replace '^XPhare\s*·?\s*', ''
    $dlg = New-Xaml @"
<Window XMLNS Title="$(ConvertTo-XmlText $Title)" Width="500" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" Padding="26,20,26,20">
    <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
    <StackPanel>
      <StackPanel Name="Head" Background="Transparent">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/>
          <TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock Text="$(ConvertTo-XmlText $head)" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
        <TextBlock Name="Prompt" FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,12" TextWrapping="Wrap"/>
      </StackPanel>
      <TextBox Name="Value" FontFamily="Consolas" FontSize="14" Background="#17171B" Foreground="#F4F4F6" BorderBrush="#3A3A42" CaretBrush="#0067C0" SelectionBrush="#0067C0">
        <!-- Modèle simple : sans le contour bleu de Windows, bordure rouge quand le champ est actif -->
        <TextBox.Template>
          <ControlTemplate TargetType="TextBox">
            <Border Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="8,7">
              <ScrollViewer Name="PART_ContentHost" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#0067C0"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </TextBox.Template>
      </TextBox>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,20,0,0">
        <Button Name="Cancel" Style="{DynamicResource XGhost}" Margin="0,0,10,0" IsCancel="True"><TextBlock Text="ANNULER"/></Button>
        <Button Name="Ok" Style="{DynamicResource XPrimary}" IsDefault="True"><TextBlock Text="VALIDER"/></Button>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.FindName('Prompt').Text = $Prompt
    $box = $dlg.FindName('Value')
    $box.Text = $Default
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    $dlg.Add_ContentRendered({ param($s) $b = $s.FindName('Value'); $b.Focus() | Out-Null; $b.SelectAll() })
    if ($Window.IsVisible) { $dlg.Owner = $Window } else { $dlg.WindowStartupLocation = 'CenterScreen'; $dlg.ShowInTaskbar = $true }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -eq 'ok') { $box.Text.Trim() } else { '' }
}

# Identifiant proposé à partir du prénom et du nom : prenom.nom, sans accents ni caractères interdits, 20 caractères.
function ConvertTo-LoginName([string]$First, [string]$Last) {
    $s = "$First.$Last".Trim('.') -creplace 'œ', 'oe' -creplace 'Œ', 'OE' -creplace 'æ', 'ae' -creplace 'Æ', 'AE' -creplace 'ß', 'ss'
    $s = $s.Normalize([Text.NormalizationForm]::FormD)
    $s = -join ($s.ToCharArray() | Where-Object { [Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' })
    $s = ($s.ToLower() -replace '\s+', '-' -replace '[^a-z0-9._-]', '').Trim('.')
    # Trop long : initiale du prénom (m.grosjean-desmarais), puis coupé à 20.
    if ($s.Length -gt 20 -and $s -match '^([^.])[^.]*\.(.+)$') { $s = "$($Matches[1]).$($Matches[2])" }
    if ($s.Length -gt 20) { $s = $s.Substring(0, 20).TrimEnd('.', '-') }
    $s
}

# Formulaire du compte client : prénom, nom, nom complet et identifiant. Nom complet et identifiant se remplissent
# d'après le prénom et le nom tant qu'ils n'ont pas été modifiés à la main. Renvoie les valeurs, ou $null si annulé.
# -WithPassword : mot de passe et confirmation (SecureString, jamais écrits), effacés si le formulaire est réaffiché.
# -Heading / -Intro : titre et explication (compte du domaine : même formulaire).
function Show-XAccountForm($Values, [string]$ErrorText = '', [switch]$WithPassword, [string]$Heading = 'Compte client',
                           [string]$Intro = "Compte local standard, sans droits d'administration. Le nom complet s'affiche sur l'écran de connexion.") {
    $styled = try { $Window -and $Window.Dispatcher.CheckAccess() -and $Window.Resources.Contains('XPrimary') } catch { $false }
    if (-not $styled) {
        $r = @{}
        foreach ($f in @('First', 'Prénom'), @('Last', 'Nom'), @('Full', 'Nom complet affiché'), @('Login', 'Identifiant de connexion')) {
            $r[$f[0]] = Show-XInput "$($f[1]) :" 'XPhare · Compte client' "$($Values[$f[0]])"
            if (-not $r[$f[0]]) { return $null }
        }
        $r.Desc = ''; $r.MustChange = $false; $r.CannotChange = $false; $r.NeverExpires = $true; $r.Disabled = $false
        if ($WithPassword) {
            foreach ($f in @('Password', 'Mot de passe'), @('Confirm', 'Confirmer le mot de passe')) {
                $c = Get-Credential -UserName $r.Login -Message "$($f[1]) du compte $($r.Login)"
                if (-not $c) { return $null }
                $r[$f[0]] = $c.Password
            }
        }
        return $r
    }
    $pwdXaml = if ($WithPassword) { @"
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
        <StackPanel><TextBlock Text="MOT DE PASSE" Style="{StaticResource Lbl}"/><PasswordBox Name="Password"/></StackPanel>
        <StackPanel Grid.Column="2"><TextBlock Text="CONFIRMATION" Style="{StaticResource Lbl}"/><PasswordBox Name="Confirm"/></StackPanel>
      </Grid>
"@ } else { @"
      <TextBlock FontSize="11" Foreground="#9A9AA3" TextWrapping="Wrap" Margin="0,0,0,4" Text="Mot de passe : saisi deux fois dans la fenêtre administrateur qui crée le compte."/>
"@ }
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · Compte client" Width="500" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <WindowChrome.WindowChrome><WindowChrome CaptionHeight="0" ResizeBorderThickness="0" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/></WindowChrome.WindowChrome>
  <Border Background="#0E0E10" BorderThickness="1" Padding="26,20,26,20">
    <Border.BorderBrush><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
    <StackPanel>
      <StackPanel.Resources>
        <Style TargetType="TextBox">
          <Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="14"/><Setter Property="Background" Value="#17171B"/>
          <Setter Property="Foreground" Value="#F4F4F6"/><Setter Property="BorderBrush" Value="#3A3A42"/><Setter Property="CaretBrush" Value="#0067C0"/>
          <Setter Property="SelectionBrush" Value="#0067C0"/><Setter Property="Margin" Value="0,0,0,12"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="TextBox">
                <Border Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="8,7">
                  <ScrollViewer Name="PART_ContentHost" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#0067C0"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Style>
        <Style TargetType="PasswordBox">
          <Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="14"/><Setter Property="Background" Value="#17171B"/>
          <Setter Property="Foreground" Value="#F4F4F6"/><Setter Property="BorderBrush" Value="#3A3A42"/><Setter Property="CaretBrush" Value="#0067C0"/>
          <Setter Property="SelectionBrush" Value="#0067C0"/><Setter Property="Margin" Value="0,0,0,12"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="PasswordBox">
                <Border Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="8,7">
                  <ScrollViewer Name="PART_ContentHost" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#0067C0"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Style>
        <Style TargetType="TextBlock" x:Key="Lbl"><Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="10"/><Setter Property="Foreground" Value="#9A9AA3"/><Setter Property="Margin" Value="0,0,0,5"/></Style>
      </StackPanel.Resources>
      <StackPanel Name="Head" Background="Transparent">
        <StackPanel Orientation="Horizontal">
          <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="12"/>
          <TextBlock Text="■" FontSize="9" Foreground="#0067C0" Margin="7,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock Text="$(ConvertTo-XmlText $Heading)" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
        <TextBlock FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,16" TextWrapping="Wrap" Text="$(ConvertTo-XmlText $Intro)"/>
      </StackPanel>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
        <StackPanel><TextBlock Text="PRÉNOM" Style="{StaticResource Lbl}"/><TextBox Name="First"/></StackPanel>
        <StackPanel Grid.Column="2"><TextBlock Text="NOM" Style="{StaticResource Lbl}"/><TextBox Name="Last"/></StackPanel>
      </Grid>
      <TextBlock Text="NOM COMPLET" Style="{StaticResource Lbl}"/><TextBox Name="Full"/>
      <TextBlock Text="IDENTIFIANT DE CONNEXION  ·  20 caractères max" Style="{StaticResource Lbl}"/><TextBox Name="Login"/>
      <TextBlock Text="DESCRIPTION  ·  facultative, 48 caractères max" Style="{StaticResource Lbl}"/><TextBox Name="Desc"/>
$pwdXaml
      <!-- Mêmes options que Gestion de l'ordinateur › Utilisateurs locaux -->
      <TextBlock Text="OPTIONS DU COMPTE" Style="{StaticResource Lbl}" Margin="0,4,0,9"/>
      <CheckBox Name="MustChange" Style="{DynamicResource XCheck}" Margin="2,0,0,9"><TextBlock Text="L'utilisateur doit changer le mot de passe à la prochaine ouverture de session" FontSize="12.5" TextWrapping="Wrap"/></CheckBox>
      <CheckBox Name="CannotChange" Style="{DynamicResource XCheck}" Margin="2,0,0,9"><TextBlock Text="L'utilisateur ne peut pas changer de mot de passe" FontSize="12.5"/></CheckBox>
      <CheckBox Name="NeverExpires" Style="{DynamicResource XCheck}" Margin="2,0,0,9"><TextBlock Text="Le mot de passe n'expire jamais" FontSize="12.5"/></CheckBox>
      <CheckBox Name="Disabled" Style="{DynamicResource XCheck}" Margin="2,0,0,4"><TextBlock Text="Le compte est désactivé" FontSize="12.5"/></CheckBox>
      <TextBlock Name="Err" FontSize="12" Foreground="#FF6A60" TextWrapping="Wrap" Margin="0,2,0,0"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
        <Button Name="Cancel" Style="{DynamicResource XGhost}" Margin="0,0,10,0" IsCancel="True"><TextBlock Text="ANNULER"/></Button>
        <Button Name="Ok" Style="{DynamicResource XPrimary}" IsDefault="True"><TextBlock Text="VALIDER"/></Button>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
"@
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $box = @{}; foreach ($k in 'First', 'Last', 'Full', 'Login', 'Desc') { $box[$k] = $dlg.FindName($k); $box[$k].Text = "$($Values[$k])" }
    # Options : par défaut, mot de passe sans expiration. « Doit changer » exclut les deux suivantes (comme Windows).
    $opt = @{}; foreach ($k in 'MustChange', 'CannotChange', 'NeverExpires', 'Disabled') { $opt[$k] = $dlg.FindName($k); $opt[$k].IsChecked = if ($Values.ContainsKey($k)) { [bool]$Values[$k] } else { $k -eq 'NeverExpires' } }
    $sync = {
        param($s)
        $w = [Windows.Window]::GetWindow($s); $must = [bool]$w.FindName('MustChange').IsChecked
        foreach ($k in 'CannotChange', 'NeverExpires') { $c = $w.FindName($k); if ($must) { $c.IsChecked = $false }; $c.IsEnabled = -not $must; $c.Opacity = if ($must) { 0.45 } else { 1 } }
    }
    $opt['MustChange'].Add_Checked($sync); $opt['MustChange'].Add_Unchecked($sync)
    if ($opt['MustChange'].IsChecked) { & $sync $opt['MustChange'] }
    $err = $dlg.FindName('Err'); $err.Text = $ErrorText; if (-not $ErrorText) { $err.Visibility = 'Collapsed' }
    # Champ modifié à la main (Tag = 'main') : plus rempli automatiquement. Valeurs reprises après une erreur : gardées.
    foreach ($k in 'Full', 'Login') { if ($box[$k].Text) { $box[$k].Tag = 'main' } }
    $auto = {
        param($s)
        $w = [Windows.Window]::GetWindow($s)
        $f = $w.FindName('First').Text.Trim(); $l = $w.FindName('Last').Text.Trim()
        $full = $w.FindName('Full'); $login = $w.FindName('Login')
        $w.Resources['XAuto'] = $true
        if ($full.Tag -ne 'main') { $full.Text = "$f $l".Trim() }
        if ($login.Tag -ne 'main') { $login.Text = ConvertTo-LoginName $f $l }
        $w.Resources['XAuto'] = $false
    }
    $box['First'].Add_TextChanged($auto); $box['Last'].Add_TextChanged($auto)
    $manual = { param($s) $w = [Windows.Window]::GetWindow($s); if (-not $w.Resources['XAuto']) { $s.Tag = if ($s.Text) { 'main' } else { $null } } }
    $box['Full'].Add_TextChanged($manual); $box['Login'].Add_TextChanged($manual)
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    $dlg.Add_ContentRendered({ param($s) $b = $s.FindName('First'); $b.Focus() | Out-Null; $b.SelectAll() })
    if ($Window.IsVisible) { $dlg.Owner = $Window } else { $dlg.WindowStartupLocation = 'CenterScreen'; $dlg.ShowInTaskbar = $true }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -ne 'ok') { return $null }
    $r = @{}; foreach ($k in $box.Keys) { $r[$k] = $box[$k].Text.Trim() }
    foreach ($k in $opt.Keys) { $r[$k] = [bool]$opt[$k].IsChecked }
    if ($WithPassword) { foreach ($k in 'Password', 'Confirm') { $r[$k] = $dlg.FindName($k).SecurePassword.Copy() } }
    $r
}

# Deux SecureString identiques ? Texte en clair le temps de la comparaison seulement, mémoire effacée ensuite.
function Test-SamePassword([Security.SecureString]$A, [Security.SecureString]$B) {
    if ($A.Length -ne $B.Length) { return $false }
    $pa = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($A); $pb = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($B)
    try {
        $same = $true
        for ($i = 0; $i -lt $A.Length * 2; $i++) { if ([Runtime.InteropServices.Marshal]::ReadByte($pa, $i) -ne [Runtime.InteropServices.Marshal]::ReadByte($pb, $i)) { $same = $false } }
        $same
    }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pa); [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pb) }
}

# -Search : champ de recherche (libellé et détail) pour les longues listes. Groupe avec NoAll : sans « Tout cocher ».
function Show-ChoiceDialog([string]$Title, [string]$Text, $Groups, [switch]$Search) {
    if ($SelfTest) { Write-Log "Test automatique : choix « $Title » annulé."; return $null }
    # Liste simple de choix (sans groupe) : un seul groupe, sans titre de section.
    $first = @($Groups)[0]
    if ($first -and -not ($first.Header -or $first.Choices)) { $Groups = @(@{ Header = 'Choix'; Choices = @($Groups) }) }
    $dlg = New-Xaml @"
<Window XMLNS Title="XPhare · $(ConvertTo-XmlText $Title)" Width="560" SizeToContent="Height" WindowStyle="None" ResizeMode="NoResize"
        Background="#0E0E10" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Foreground="#F4F4F6" FontFamily="Arial">
  <!-- Fenêtre opaque (rendu par la carte graphique) : ombre et coins arrondis fournis par Windows -->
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
        <TextBlock Text="$(ConvertTo-XmlText $Title)" FontSize="22" FontWeight="Bold" Margin="0,10,0,0"/>
        <TextBlock Text="$(ConvertTo-XmlText $Text)" FontSize="12" Foreground="#9A9AA3" Margin="0,6,0,10" TextWrapping="Wrap"/>
        <Border Visibility="$(if ($Search) { 'Visible' } else { 'Collapsed' })" Background="#17171B" BorderBrush="#3A3A42" BorderThickness="1" CornerRadius="6" Padding="8,6" Margin="0,0,0,6">
          <Grid>
            <TextBlock Name="FindHint" Text="Rechercher…" FontFamily="Consolas" FontSize="12" Foreground="#5C5C66" IsHitTestVisible="False"/>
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
    $dlg.FindName('Scroll').MaxHeight = [Math]::Max(240, [Windows.SystemParameters]::WorkArea.Height - 300)
    $list = $dlg.FindName('List')
    $boxes = @{}
    $findRows = New-Object System.Collections.ArrayList
    $dlg.Resources['XFindRows'] = $findRows
    $dlg.FindName('Find').Add_TextChanged({
        param($s)
        $w = [Windows.Window]::GetWindow($s); $q = $s.Text.Trim()
        $w.FindName('FindHint').Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
        foreach ($r in $w.Resources['XFindRows']) { $r.Row.Visibility = if (-not $q -or $r.Text.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0) { 'Visible' } else { 'Collapsed' } }
    })
    foreach ($g in $Groups) {
        $hdr = New-Xaml @"
<Grid XMLNS Margin="0,12,0,10">
  <TextBlock Text="$(ConvertTo-XmlText $g.Header.ToUpper())" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" VerticalAlignment="Center"/>
  <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
    <TextBlock Name="All" Text="Tout cocher" FontFamily="Consolas" FontSize="10" Foreground="#7A7A84" Cursor="Hand" Margin="0,0,12,0"/>
    <TextBlock Name="None" Text="Tout décocher" FontFamily="Consolas" FontSize="10" Foreground="#7A7A84" Cursor="Hand"/>
  </StackPanel>
</Grid>
"@
        [void]$list.Children.Add($hdr)
        # Groupe à choix unique : cocher une case décoche les autres (aucune cochée reste possible).
        if ($g.Single) { $hdr.FindName('All').Visibility = 'Collapsed'; $hdr.FindName('None').Text = 'Aucune' }
        if ($g.NoAll) { $hdr.FindName('All').Visibility = 'Collapsed'; $hdr.FindName('None').Visibility = 'Collapsed' }
        $groupBoxes = New-Object System.Collections.ArrayList
        foreach ($c in $g.Choices) {
            $detailColor = if ($c.Detail -like 'épinglée*') { '#5FBF77' } else { '#7A7A84' }
            $row = New-Xaml @"
<CheckBox XMLNS Style="{DynamicResource XCheck}" Margin="2,0,0,11">
  <StackPanel>
    <TextBlock Text="$(ConvertTo-XmlText $c.Label)" FontSize="13" FontWeight="Bold" TextWrapping="Wrap"/>
    <TextBlock Text="$(ConvertTo-XmlText $c.Detail)" FontFamily="Consolas" FontSize="10.5" Foreground="$detailColor" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"
               Visibility="$(if ($c.Detail) { 'Visible' } else { 'Collapsed' })"/>
  </StackPanel>
</CheckBox>
"@
            $row.IsChecked = [bool]$c.Checked
            $row.IsEnabled = [bool]$c.Enabled
            $boxes[$c.Key] = $row
            if ($c.Enabled) { [void]$groupBoxes.Add($row) }
            if ($g.Single) {
                $row.Tag = $groupBoxes
                $row.Add_Click({ param($s) if ($s.IsChecked) { foreach ($b in $s.Tag) { if ($b -ne $s) { $b.IsChecked = $false } } } })
            }
            [void]$list.Children.Add($row)
            [void]$findRows.Add(@{ Row = $row; Text = "$($c.Label) $($c.Detail)" })
        }
        foreach ($pair in @(@('All', $true), @('None', $false))) {
            $link = $hdr.FindName($pair[0])
            $link.Tag = @{ Boxes = $groupBoxes; Value = $pair[1] }
            $link.Add_MouseEnter({ param($s) $s.Foreground = Get-Brush '#F4F4F6' })
            $link.Add_MouseLeave({ param($s) $s.Foreground = Get-Brush '#7A7A84' })
            $link.Add_MouseLeftButtonUp({ param($s) foreach ($b in $s.Tag.Boxes) { $b.IsChecked = $s.Tag.Value } })
        }
    }
    $dlg.FindName('Head').Add_MouseLeftButtonDown({ param($s) [Windows.Window]::GetWindow($s).DragMove() })
    $dlg.FindName('Ok').Add_Click({ param($s) $w = [Windows.Window]::GetWindow($s); $w.Tag = 'ok'; $w.Close() })
    if ($Window.IsVisible) { $dlg.Owner = $Window } else { $dlg.WindowStartupLocation = 'CenterScreen' }
    $dlg.Add_SourceInitialized({ param($s) Set-WindowLook $s })
    [void]$dlg.ShowDialog()
    if ($dlg.Tag -ne 'ok') { return $null }
    $res = @{}
    foreach ($k in $boxes.Keys) { $res[$k] = [bool]$boxes[$k].IsChecked }
    $res
}

