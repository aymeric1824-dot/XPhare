#region Fenêtre
$MainXamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="XPhare" Width="1308" Height="928"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResizeWithGrip" MinWidth="1060" MinHeight="640"
        Background="#0E0E10" Foreground="#F4F4F6" FontFamily="Arial">
  <!-- Fenêtre sans bordure mais opaque : rendu par la carte graphique (une fenêtre transparente est
       redessinée par le processeur à chaque image). Ombre et coins arrondis fournis par Windows. -->
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="0" ResizeBorderThickness="6" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>

    <!-- Infobulles aux couleurs de l'outil (tuiles, boutons) -->
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#16161A"/>
      <Setter Property="Foreground" Value="#E6E6EA"/>
      <Setter Property="BorderBrush" Value="#4A1210"/>
      <Setter Property="FontFamily" Value="Arial"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="MaxWidth" Value="400"/>
      <Setter Property="HasDropShadow" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToolTip">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="12,9">
              <ContentPresenter>
                <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources>
              </ContentPresenter>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Case à cocher : carré rouge qui "pop" à la sélection -->
    <Style x:Key="XCheck" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#F4F4F6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="Box" Width="18" Height="18" BorderBrush="#5C5C66" BorderThickness="1.5" CornerRadius="4" VerticalAlignment="Center" Background="Transparent">
                <Rectangle x:Name="Mark" Width="0" Height="0" Fill="#0067C0" RadiusX="1.5" RadiusY="1.5" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <ContentPresenter Grid.Column="1" Margin="14,0,0,0" VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#0067C0"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Mark" Property="Width" Value="9"/>
                <Setter TargetName="Mark" Property="Height" Value="9"/>
                <Setter TargetName="Box" Property="BorderBrush" Value="#0067C0"/>
                <Setter TargetName="Box" Property="Background" Value="#2A0B0A"/>
                <Trigger.EnterActions><BeginStoryboard><Storyboard FillBehavior="Stop">
                  <DoubleAnimation Storyboard.TargetName="Mark" Storyboard.TargetProperty="Width" From="0" To="9" Duration="0:0:0.22"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.8"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="Mark" Storyboard.TargetProperty="Height" From="0" To="9" Duration="0:0:0.22"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.8"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard FillBehavior="Stop">
                  <DoubleAnimation Storyboard.TargetName="Mark" Storyboard.TargetProperty="Width" From="9" To="0" Duration="0:0:0.12"/>
                  <DoubleAnimation Storyboard.TargetName="Mark" Storyboard.TargetProperty="Height" From="9" To="0" Duration="0:0:0.12"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Bouton principal : dégradé rouge, halo au survol, enfoncement au clic -->
    <Style x:Key="XPrimary" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background">
        <Setter.Value><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#1A84E0" Offset="0"/><GradientStop Color="#00539F" Offset="1"/></LinearGradientBrush></Setter.Value>
      </Setter>
      <Setter Property="BorderBrush" Value="#FF3B30"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontFamily" Value="Consolas"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Padding" Value="24,11"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Tag" Value="0.75"/>
      <Setter Property="Template">
        <Setter.Value>
          <!-- Survol : halo, léger soulèvement et reflet qui traverse le bouton ; clic : enfoncement avec rebond -->
          <ControlTemplate TargetType="Button">
            <Grid x:Name="Root" RenderTransformOrigin="0.5,0.5">
              <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Sc"/><TranslateTransform x:Name="Tr"/></TransformGroup></Grid.RenderTransform>
              <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6">
                <Border.Effect><DropShadowEffect Color="#0067C0" BlurRadius="20" ShadowDepth="0" Opacity="0"/></Border.Effect>
              </Border>
              <Border CornerRadius="6" ClipToBounds="True" IsHitTestVisible="False" Margin="1">
                <Rectangle x:Name="Shine" RadiusX="5" RadiusY="5">
                  <Rectangle.Fill>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                      <LinearGradientBrush.RelativeTransform><TranslateTransform X="-1"/></LinearGradientBrush.RelativeTransform>
                      <GradientStop Color="#00FFFFFF" Offset="0.3"/><GradientStop Color="#55FFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="0.7"/>
                    </LinearGradientBrush>
                  </Rectangle.Fill>
                </Rectangle>
              </Border>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Bd" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.Opacity)" To="0.8" Duration="0:0:0.2"/>
                  <DoubleAnimation Storyboard.TargetName="Tr" Storyboard.TargetProperty="Y" To="-1.5" Duration="0:0:0.18"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="Shine" Storyboard.TargetProperty="(Shape.Fill).(Brush.RelativeTransform).(TranslateTransform.X)" From="-1" To="1" Duration="0:0:0.7"><DoubleAnimation.EasingFunction><QuadraticEase EasingMode="EaseInOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Bd" Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.Opacity)" To="0" Duration="0:0:0.3"/>
                  <DoubleAnimation Storyboard.TargetName="Tr" Storyboard.TargetProperty="Y" To="0" Duration="0:0:0.25"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleX" To="0.95" Duration="0:0:0.08"/>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleY" To="0.95" Duration="0:0:0.08"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.3"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.6"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.3"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.6"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Root" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Bouton secondaire : contour, s'éclaire au survol -->
    <Style x:Key="XGhost" TargetType="Button">
      <Setter Property="Foreground" Value="#A8A8B0"/>
      <Setter Property="Background" Value="#0DFFFFFF"/>
      <Setter Property="BorderBrush" Value="#34343C"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="FontFamily" Value="Consolas"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="16,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <!-- Survol : teinte rouge en fondu (calque par-dessus, les couleurs propres au bouton restent) et léger
               soulèvement ; clic : enfoncement avec rebond -->
          <ControlTemplate TargetType="Button">
            <Grid x:Name="Root" RenderTransformOrigin="0.5,0.5">
              <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="Sc"/><TranslateTransform x:Name="Tr"/></TransformGroup></Grid.RenderTransform>
              <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6"/>
              <Border x:Name="Hover" Background="#1F0067C0" BorderBrush="#0067C0" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Opacity="0" IsHitTestVisible="False"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter Property="Foreground" Value="#F4F4F6"/>
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Hover" Storyboard.TargetProperty="Opacity" To="1" Duration="0:0:0.15"/>
                  <DoubleAnimation Storyboard.TargetName="Tr" Storyboard.TargetProperty="Y" To="-1" Duration="0:0:0.15"><DoubleAnimation.EasingFunction><CubicEase EasingMode="EaseOut"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Hover" Storyboard.TargetProperty="Opacity" To="0" Duration="0:0:0.25"/>
                  <DoubleAnimation Storyboard.TargetName="Tr" Storyboard.TargetProperty="Y" To="0" Duration="0:0:0.25"/>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Trigger.EnterActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleX" To="0.95" Duration="0:0:0.08"/>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleY" To="0.95" Duration="0:0:0.08"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><BeginStoryboard><Storyboard>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleX" To="1" Duration="0:0:0.3"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.6"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                  <DoubleAnimation Storyboard.TargetName="Sc" Storyboard.TargetProperty="ScaleY" To="1" Duration="0:0:0.3"><DoubleAnimation.EasingFunction><BackEase EasingMode="EaseOut" Amplitude="0.6"/></DoubleAnimation.EasingFunction></DoubleAnimation>
                </Storyboard></BeginStoryboard></Trigger.ExitActions>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Root" Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="XWin" TargetType="Button" BasedOn="{StaticResource XGhost}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="11,7"/>
      <Setter Property="FontSize" Value="11"/>
    </Style>
    <Style x:Key="XClose" TargetType="Button" BasedOn="{StaticResource XWin}">
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#0067C0"/>
          <Setter Property="Foreground" Value="#FFFFFF"/>
        </Trigger>
      </Style.Triggers>
    </Style>

    <!-- Recherche : bordure rouge au focus -->
    <Style x:Key="XSearch" TargetType="TextBox">
      <Setter Property="Foreground" Value="#F4F4F6"/>
      <Setter Property="CaretBrush" Value="#FF3B30"/>
      <Setter Property="SelectionBrush" Value="#0067C0"/>
      <Setter Property="FontFamily" Value="Consolas"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="Bd" Background="#131316" BorderBrush="#34343C" BorderThickness="1" CornerRadius="6">
              <ScrollViewer x:Name="PART_ContentHost" Margin="30,0,8,0" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#5C5C66"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#0067C0"/>
                <Setter TargetName="Bd" Property="Background" Value="#1A1214"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Barre de progression : dégradé lumineux -->
    <Style x:Key="XProgress" TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="#22222A" CornerRadius="3"/>
              <Border x:Name="PART_Indicator" HorizontalAlignment="Left" CornerRadius="3">
                <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#8A0E0A" Offset="0"/><GradientStop Color="#FF3B30" Offset="1"/></LinearGradientBrush></Border.Background>
                <Border.Effect><DropShadowEffect Color="#0067C0" BlurRadius="12" ShadowDepth="0" Opacity="0.9"/></Border.Effect>
                <!-- Reflet qui parcourt la barre, seulement quand elle est visible (panier en cours) -->
                <Rectangle RadiusX="3" RadiusY="3" IsHitTestVisible="False">
                  <Rectangle.Fill>
                    <LinearGradientBrush x:Name="ProgressShine" StartPoint="0,0" EndPoint="1,0">
                      <LinearGradientBrush.RelativeTransform><TranslateTransform X="-1"/></LinearGradientBrush.RelativeTransform>
                      <GradientStop Color="#00FFFFFF" Offset="0.35"/><GradientStop Color="#77FFFFFF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="0.65"/>
                    </LinearGradientBrush>
                  </Rectangle.Fill>
                </Rectangle>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsVisible" Value="True">
                <Trigger.EnterActions><BeginStoryboard x:Name="ShineRun"><Storyboard RepeatBehavior="Forever">
                  <DoubleAnimation Storyboard.TargetName="ProgressShine" Storyboard.TargetProperty="(Brush.RelativeTransform).(TranslateTransform.X)" From="-1" To="1" Duration="0:0:1.6" BeginTime="0:0:0.4"/>
                </Storyboard></BeginStoryboard></Trigger.EnterActions>
                <Trigger.ExitActions><StopStoryboard BeginStoryboardName="ShineRun"/></Trigger.ExitActions>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Barres de défilement fines -->
    <ControlTemplate x:Key="XThumb" TargetType="Thumb">
      <Border x:Name="T" Background="#34343C" CornerRadius="4" Margin="1"/>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="#5C5C66"/></Trigger>
        <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="#0067C0"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb><Thumb Template="{StaticResource XThumb}"/></Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="8"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track">
                  <Track.Thumb><Thumb Template="{StaticResource XThumb}"/></Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style x:Key="XPanel" TargetType="Border">
      <Setter Property="Background" Value="#B30B0B0D"/>
      <Setter Property="BorderBrush" Value="#24242A"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="10"/>
    </Style>
  </Window.Resources>

  <Grid Name="Shell" RenderTransformOrigin="0.5,0.5">
    <Grid.RenderTransform><ScaleTransform x:Name="ShellScale"/></Grid.RenderTransform>
    <Border Background="#0E0E10"/>
    <Rectangle IsHitTestVisible="False">
      <Rectangle.Fill>
        <RadialGradientBrush x:Name="GlowTop" Center="1,0" GradientOrigin="1,0" RadiusX="0.75" RadiusY="0.65">
          <GradientStop Color="#600067C0" Offset="0"/>
          <GradientStop Color="#000067C0" Offset="1"/>
        </RadialGradientBrush>
      </Rectangle.Fill>
    </Rectangle>
    <Rectangle IsHitTestVisible="False">
      <Rectangle.Fill>
        <RadialGradientBrush x:Name="GlowBottom" Center="0,1" GradientOrigin="0,1" RadiusX="0.45" RadiusY="0.35">
          <GradientStop Color="#350067C0" Offset="0"/>
          <GradientStop Color="#000067C0" Offset="1"/>
        </RadialGradientBrush>
      </Rectangle.Fill>
    </Rectangle>
    <Border Name="ShellBorder" CornerRadius="8" BorderThickness="1" IsHitTestVisible="False">
      <Border.BorderBrush>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#3A3A42" Offset="0"/><GradientStop Color="#18181C" Offset="0.5"/><GradientStop Color="#4A1210" Offset="1"/></LinearGradientBrush>
      </Border.BorderBrush>
    </Border>

    <Grid Margin="34,0,34,22">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <!-- En-tête -->
      <Grid Name="TitleBar" Background="Transparent" Height="60">
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="XPhare" FontFamily="Consolas" FontWeight="Bold" FontSize="17"/>
          <TextBlock Name="LogoMark" Text="■" FontSize="12" Foreground="#0067C0" Margin="8,0,0,0" VerticalAlignment="Center">
            <TextBlock.Effect><DropShadowEffect Color="#0067C0" BlurRadius="10" ShadowDepth="0" Opacity="0.9"/></TextBlock.Effect>
          </TextBlock>
          <StackPanel Name="BrandBy" Orientation="Horizontal" VerticalAlignment="Center">
            <Border Width="1" Height="16" Background="#34343C" Margin="18,0,0,0"/>
            <TextBlock Text="PAR MARQUE" FontFamily="Consolas" FontSize="11" Foreground="#9A9AA3" Margin="18,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock Name="VersionText" FontFamily="Consolas" FontSize="10" Foreground="#5C5C66" Margin="12,0,0,0" VerticalAlignment="Center"/>
          <Button Name="BtnNewer" Style="{StaticResource XGhost}" Padding="9,3" FontSize="10" Margin="10,0,0,0" VerticalAlignment="Center" Visibility="Collapsed" BorderBrush="#E3A008">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE777;" FontFamily="{StaticResource Icons}" FontSize="10" Foreground="#E3A008" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBlock Text="Lancer la version plus récente" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
          <Button Name="BtnAlerts" Style="{StaticResource XGhost}" FontSize="10" Padding="10,6" Margin="0,0,10,0" VerticalAlignment="Center" Visibility="Collapsed">
            <StackPanel Orientation="Horizontal">
              <TextBlock Name="AlertIcon" Text="&#xE7BA;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Name="AlertsText" FontWeight="Bold" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button Name="BtnInterface" Style="{StaticResource XGhost}" FontSize="10" Padding="10,6" Margin="0,0,10,0" VerticalAlignment="Center">
            <StackPanel Orientation="Horizontal">
              <TextBlock Name="InterfaceIcon" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Name="InterfaceText" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button Name="BtnAdmin" Style="{StaticResource XGhost}" FontSize="10" Padding="10,6" Margin="0,0,16,0" VerticalAlignment="Center">
            <StackPanel Orientation="Horizontal">
              <TextBlock Name="AdminIcon" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Name="AdminText" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <TextBlock Text="&#xE787;" FontFamily="{StaticResource Icons}" FontSize="12" Foreground="#5C5C66" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <TextBlock Name="DateText" FontFamily="Consolas" FontSize="11" Foreground="#9A9AA3" VerticalAlignment="Center" Margin="0,0,14,0"/>
          <Button Name="BtnLook" Style="{StaticResource XWin}" Margin="0,0,4,0" ToolTip="Apparence : taille de l'interface (aussi Ctrl + molette, Ctrl +, Ctrl -, Ctrl 0) et thème clair ou sombre"><TextBlock Text="&#xE771;" FontFamily="{StaticResource Icons}" FontSize="11"/></Button>
          <Button Name="BtnMin" Style="{StaticResource XWin}" ToolTip="Réduire"><TextBlock Text="&#xE921;" FontFamily="{StaticResource Icons}" FontSize="10"/></Button>
          <Button Name="BtnMax" Style="{StaticResource XWin}" Margin="4,0,0,0" ToolTip="Agrandir"><TextBlock Name="MaxIcon" Text="&#xE922;" FontFamily="{StaticResource Icons}" FontSize="10"/></Button>
          <Button Name="BtnClose" Style="{StaticResource XClose}" Margin="4,0,0,0"><TextBlock Text="&#xE8BB;" FontFamily="{StaticResource Icons}" FontSize="10"/></Button>
        </StackPanel>
        <Border Height="1" VerticalAlignment="Bottom">
          <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#0067C0" Offset="0"/><GradientStop Color="#3A3A42" Offset="0.18"/><GradientStop Color="#1A1A1F" Offset="1"/></LinearGradientBrush></Border.Background>
        </Border>
      </Grid>

      <!-- Contenu : poste + arborescence | dossier -->
      <Grid Grid.Row="1" Margin="0,20,0,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="292"/>
          <ColumnDefinition Width="28"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>

        <Grid Name="LeftColumn">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <Border Style="{StaticResource XPanel}" Margin="0,0,0,12" Padding="14,12,12,8">
            <StackPanel>
              <Grid Name="PosteHeader" Background="Transparent" Cursor="Hand" ToolTip="Afficher / masquer les infos du poste">
                <DockPanel Margin="0,0,18,0">
                  <TextBlock Text="&#xE7F8;" FontFamily="{StaticResource Icons}" FontSize="12" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,8,0"/>
                  <TextBlock Name="PosteLabel" Text="POSTE" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" VerticalAlignment="Center"/>
                  <TextBlock Name="PosteSummary" FontFamily="Consolas" FontSize="10" Foreground="#8A8A94" Margin="10,0,0,0" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                </DockPanel>
                <TextBlock Name="PosteChevron" Text="&#xE70E;" FontFamily="{StaticResource Icons}" FontSize="10" Foreground="#7A7A84" HorizontalAlignment="Right" VerticalAlignment="Center"/>
              </Grid>
              <StackPanel Name="InfoPanel" Margin="0,10,0,0"/>
            </StackPanel>
          </Border>
          <Border Grid.Row="1" Style="{StaticResource XPanel}" Margin="0,0,0,12">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
              <Grid Margin="14,10,6,6">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock Text="&#xE8B7;" FontFamily="{StaticResource Icons}" FontSize="12" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,8,0"/>
                  <TextBlock Text="DOSSIERS" FontFamily="Consolas" FontSize="10" FontWeight="Bold" Foreground="#0067C0" VerticalAlignment="Center"/>
                </StackPanel>
                <Button Name="BtnRefresh" Style="{StaticResource XWin}" HorizontalAlignment="Right" ToolTip="Relancer l'analyse">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Name="RefreshIcon" Text="&#xE72C;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
                      <TextBlock.RenderTransform><RotateTransform/></TextBlock.RenderTransform>
                    </TextBlock>
                    <TextBlock Text="Actualiser" FontSize="10" Margin="6,0,0,0" VerticalAlignment="Center"/>
                  </StackPanel>
                </Button>
              </Grid>
              <TreeView Name="Tree" Grid.Row="1" Background="Transparent" BorderThickness="0" Margin="6,0,6,8"
                        ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <TreeView.Resources>
                  <SolidColorBrush x:Key="{x:Static SystemColors.HighlightBrushKey}" Color="#3A1214"/>
                  <SolidColorBrush x:Key="{x:Static SystemColors.HighlightTextBrushKey}" Color="#FFFFFF"/>
                  <SolidColorBrush x:Key="{x:Static SystemColors.InactiveSelectionHighlightBrushKey}" Color="#2A1214"/>
                  <SolidColorBrush x:Key="{x:Static SystemColors.InactiveSelectionHighlightTextBrushKey}" Color="#FFFFFF"/>
                  <Style TargetType="TreeViewItem">
                    <Setter Property="Foreground" Value="#F4F4F6"/>
                    <Setter Property="Cursor" Value="Hand"/>
                    <Setter Property="Padding" Value="4,1"/>
                  </Style>
                </TreeView.Resources>
              </TreeView>
            </Grid>
          </Border>
        </Grid>

        <Grid Grid.Column="2">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <StackPanel Margin="0,0,0,14">
            <TextBlock Name="Breadcrumb" FontFamily="Consolas" FontSize="11" FontWeight="Bold" Foreground="#0067C0" TextTrimming="CharacterEllipsis"/>
            <TextBlock Name="TitleBlock" FontSize="31" FontWeight="Bold" Margin="0,8,0,0" TextTrimming="CharacterEllipsis">
              <Run Name="TitleMain"/><Run Name="TitleSub" Foreground="#8A8A94"/>
            </TextBlock>
            <Grid Margin="0,6,0,0">
              <TextBlock Name="Subtitle" FontSize="13" Foreground="#9A9AA3" Margin="0" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
              <StackPanel Name="FolderTools" Orientation="Horizontal" HorizontalAlignment="Right">
                <Grid Width="200" Margin="0,0,10,0">
                  <TextBox Name="SearchBox" Style="{StaticResource XSearch}" Height="32"/>
                  <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" FontSize="12" Foreground="#7A7A84" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
                  <TextBlock Name="SearchHint" Text="Rechercher…" FontFamily="Consolas" FontSize="11.5" Foreground="#5C5C66" Margin="32,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
                </Grid>
                <Button Name="BtnView" Style="{StaticResource XGhost}" Padding="10,7" FontSize="11" Margin="0,0,8,0">
                  <TextBlock Name="ViewIcon" Text="&#xE8FD;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center"/>
                </Button>
                <Button Name="BtnAll" Style="{StaticResource XGhost}" Padding="12,7" FontSize="11" Margin="0,0,8,0">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE73A;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Tout cocher" VerticalAlignment="Center"/></StackPanel>
                </Button>
                <Button Name="BtnNone" Style="{StaticResource XGhost}" Padding="12,7" FontSize="11">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE739;" FontFamily="{StaticResource Icons}" FontSize="11" VerticalAlignment="Center" Margin="0,0,7,0"/><TextBlock Text="Tout décocher" VerticalAlignment="Center"/></StackPanel>
                </Button>
              </StackPanel>
            </Grid>
          </StackPanel>
          <ScrollViewer Name="ContentScroll" Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
            <StackPanel Name="ContentPanel" Margin="0,0,6,0"/>
          </ScrollViewer>
        </Grid>
      </Grid>

      <!-- Journal -->
      <Grid Grid.Row="2" Margin="0,6,0,0">
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <!-- En cours : une carte par élément en cours (étape, temps, détail), pendant le panier -->
        <StackPanel Name="FollowPanel" Grid.Row="0" Margin="0,0,0,8" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" Margin="0,0,0,6">
            <TextBlock Text="&#xE916;" FontFamily="{StaticResource Icons}" FontSize="11" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,7,0"/>
            <TextBlock Name="FollowHead" FontFamily="Consolas" FontSize="10" Foreground="#9A9AA3" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
          <ScrollViewer Height="150" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
            <WrapPanel Name="FollowCards"/>
          </ScrollViewer>
        </StackPanel>
        <Grid Grid.Row="1" Margin="0,0,0,6">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="&#xE9D9;" FontFamily="{StaticResource Icons}" FontSize="11" Foreground="#5C5C66" VerticalAlignment="Center" Margin="0,0,7,0"/>
            <TextBlock Text="JOURNAL" FontFamily="Consolas" FontSize="10" Foreground="#5C5C66" VerticalAlignment="Center"/>
            <Button Name="LogFilterAll" Style="{StaticResource XGhost}" Padding="8,2" FontSize="10" Margin="14,0,0,0" Tag="all" ToolTip="Tout le journal"><TextBlock Text="Tout"/></Button>
            <Button Name="LogFilterWarn" Style="{StaticResource XGhost}" Padding="8,2" FontSize="10" Margin="4,0,0,0" Tag="warn" ToolTip="Avertissements et erreurs seulement"><TextBlock Text="Alertes"/></Button>
            <Button Name="LogFilterErr" Style="{StaticResource XGhost}" Padding="8,2" FontSize="10" Margin="4,0,0,0" Tag="err" ToolTip="Erreurs seulement"><TextBlock Text="Erreurs"/></Button>
            <Grid Margin="10,0,0,0" Width="170" VerticalAlignment="Center">
              <TextBox Name="LogSearch" Background="#0A0A0C" Foreground="#F4F4F6" BorderBrush="#24242A" FontSize="11" Padding="6,2" CaretBrush="#F4F4F6" ToolTip="Ne garder que les lignes qui contiennent ce texte (nom d'un logiciel, d'une tâche…)"/>
              <TextBlock Name="LogSearchHint" Text="Rechercher dans le journal" FontSize="11" Foreground="#5C5C66" Margin="9,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
            <Button Name="BtnLogSize" Style="{StaticResource XGhost}" Padding="7,2" FontSize="10" Margin="6,0,0,0" ToolTip="Agrandir ou réduire le journal"><TextBlock Name="LogSizeIcon" Text="&#xE740;" FontFamily="{StaticResource Icons}" FontSize="10"/></Button>
          </StackPanel>
          <Button Name="BtnTrouble" Style="{StaticResource XGhost}" Padding="9,3" FontSize="10" HorizontalAlignment="Right"
                  ToolTip="Rassemble dans un seul fichier .zip tout ce qu'il faut pour comprendre un problème : journaux et transcriptions des 2 derniers jours, détail des fenêtres administrateur, rapports HP, état du poste et du dernier panier.&#x0a;Enregistré dans les journaux et dans le dossier Depannage de l'outil (clé).">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xEBE8;" FontFamily="{StaticResource Icons}" FontSize="10" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBlock Text="Rapport de dépannage" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </Grid>
        <Border Name="LogBorder" Grid.Row="2" Background="#0A0A0C" BorderBrush="#24242A" BorderThickness="1" CornerRadius="8" Height="86">
          <TextBox Name="LogBox" Background="Transparent" BorderThickness="0" Foreground="#9A9AA3" FontFamily="Consolas" FontSize="11.5"
                   IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="10,8" SelectionBrush="#0067C0"/>
        </Border>
        <Grid Name="ProgressPanel" Grid.Row="3" Margin="0,10,0,0" Visibility="Collapsed">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <ProgressBar Name="Progress" Style="{StaticResource XProgress}" Height="5" VerticalAlignment="Center"/>
          <TextBlock Name="ProgressText" Grid.Column="1" FontFamily="Consolas" FontSize="10" Foreground="#9A9AA3" Margin="12,0,0,0" VerticalAlignment="Center"/>
          <Button Name="BtnSkip" Grid.Column="2" Style="{StaticResource XGhost}" Padding="10,4" FontSize="10" Margin="12,0,0,0" Visibility="Collapsed"
                  ToolTip="Passer à l'élément suivant sans attendre la fin des processus en cours">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE893;" FontFamily="{StaticResource Icons}" FontSize="10" VerticalAlignment="Center" Margin="0,0,6,0"/>
              <TextBlock Text="Ne plus attendre" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </Grid>
      </Grid>

      <!-- Pied -->
      <Grid Grid.Row="3" Margin="0,14,0,0">
        <StackPanel VerticalAlignment="Center">
          <TextBlock Name="StatusText" FontFamily="Consolas" FontSize="11" Foreground="#F4F4F6"/>
          <TextBlock Name="SourceText" FontFamily="Consolas" FontSize="10" Foreground="#5A6673" Margin="0,4,0,0"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <!-- Démarrage d'un poste neuf : panier essentiel enregistré, redémarrages enchaînés -->
          <Button Name="BtnStartup" Style="{StaticResource XGhost}" Margin="0,0,10,0" BorderBrush="#0067C0"
                  ToolTip="Lance le panier « Démarrage » enregistré : toutes les questions au départ, puis installations, réglages et redémarrages automatiques jusqu'au contrôle du poste.">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE7E8;" FontFamily="{StaticResource Icons}" FontSize="13" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Name="StartupText" Text="DÉMARRAGE" FontWeight="Bold" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <!-- Session d'un nouvel utilisateur : réglages du compte enregistrés, sans redémarrage -->
          <Button Name="BtnSession" Style="{StaticResource XGhost}" Margin="0,0,22,0" BorderBrush="#0067C0"
                  ToolTip="Lance le panier « Session » enregistré sur le compte connecté : raccourcis, favoris et réglages du compte, sans redémarrage automatique.">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE77B;" FontFamily="{StaticResource Icons}" FontSize="13" Foreground="#0067C0" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Name="SessionText" Text="SESSION" FontWeight="Bold" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button Name="BtnBasket" Style="{StaticResource XGhost}" Margin="0,0,10,0">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE7BF;" FontFamily="{StaticResource Icons}" FontSize="13" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Text="Voir le panier" VerticalAlignment="Center"/>
              <Border Name="BasketBadge" CornerRadius="9" Background="#0067C0" Padding="7,1" Margin="9,0,0,0" VerticalAlignment="Center" Visibility="Collapsed" RenderTransformOrigin="0.5,0.5">
                <Border.RenderTransform><ScaleTransform/></Border.RenderTransform>
                <TextBlock Name="BasketCount" Text="0" FontSize="10" FontWeight="Bold" Foreground="#FFFFFF"/>
              </Border>
            </StackPanel>
          </Button>
          <Button Name="BtnClear" Style="{StaticResource XGhost}" Margin="0,0,10,0">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE74D;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Text="Vider" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button Name="BtnRun" Style="{StaticResource XPrimary}">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE768;" FontFamily="{StaticResource Icons}" FontSize="13" VerticalAlignment="Center" Margin="0,0,10,0"/>
              <TextBlock Name="RunText" Text="LANCER" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
      </Grid>
    </Grid>

    <!-- Notification -->
    <Border Name="Toast" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,46,150" Background="#1A1A1F" BorderBrush="#34343C"
            BorderThickness="1" CornerRadius="10" Opacity="0" IsHitTestVisible="False">
      <Border.RenderTransform><TranslateTransform/></Border.RenderTransform>
      <Border.Effect><DropShadowEffect BlurRadius="22" ShadowDepth="4" Opacity="0.6"/></Border.Effect>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border Name="ToastBar" CornerRadius="10,0,0,10" Background="#3FB950"/>
        <StackPanel Grid.Column="1" Orientation="Horizontal" Margin="14,11,18,11">
          <TextBlock Name="ToastIcon" FontFamily="{StaticResource Icons}" FontSize="14" VerticalAlignment="Center"/>
          <TextBlock Name="ToastText" Margin="10,0,0,0" FontFamily="Consolas" FontSize="12" Foreground="#F4F4F6" VerticalAlignment="Center"/>
        </StackPanel>
      </Grid>
    </Border>

    <!-- Calque des effets passagers (pastille qui vole vers le panier), au-dessus de tout, sans gêner les clics -->
    <Canvas Name="FxLayer" IsHitTestVisible="False"/>
  </Grid>
</Window>
'@
# Marque du catalogue affichée « PAR … » à côté du nom de l'outil ; marque par défaut (XPhare) : rien à répéter.
$brandBy = if ($Brand.Name -eq 'XPhare') { 'Name="BrandBy" Visibility="Collapsed"' } else { 'Name="BrandBy"' }
[xml]$xaml = Convert-ThemeColors $MainXamlText.Replace('Text="PAR MARQUE"', ('Text="PAR {0}"' -f (ConvertTo-XmlText $Brand.Name.ToUpper()))).Replace('Name="BrandBy"', $brandBy)

try {
    $Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
}
catch {
    (Show-XMessage ("Erreur de chargement de l'interface :`n$($_.Exception.Message)") ('XPhare') ('OK') ('Error')) | Out-Null
    exit 1
}

$work = [Windows.SystemParameters]::WorkArea
$Window.Height = [Math]::Min($Window.Height, $work.Height - 10)
$Window.Width = [Math]::Min($Window.Width, $work.Width - 10)
$Window.MinHeight = [Math]::Min($Window.MinHeight, $Window.Height)
$Window.MinWidth = [Math]::Min($Window.MinWidth, $Window.Width)
$Window.MaxHeight = $work.Height   # agrandie : ne recouvre pas la barre des tâches
$Window.MaxWidth = $work.Width
foreach ($n in 'Shell', 'ShellScale', 'GlowTop', 'GlowBottom', 'LogoMark', 'TitleBar', 'BtnInterface', 'InterfaceIcon', 'InterfaceText', 'BtnAdmin', 'AdminIcon', 'AdminText', 'DateText', 'BtnMin', 'BtnMax',
    'MaxIcon', 'BtnClose', 'BtnRefresh', 'RefreshIcon', 'Tree', 'Breadcrumb', 'TitleBlock', 'TitleMain', 'TitleSub', 'Subtitle', 'FolderTools', 'BtnAll',
    'BtnNone', 'SearchBox', 'SearchHint', 'InfoPanel', 'PosteHeader', 'PosteLabel', 'PosteSummary', 'PosteChevron', 'ContentScroll', 'ContentPanel', 'LogBox',
    'FollowPanel', 'FollowHead', 'FollowCards', 'VersionText', 'BtnNewer', 'BtnTrouble', 'ProgressPanel', 'Progress', 'ProgressText', 'BtnSkip', 'StatusText', 'SourceText', 'BtnBasket', 'BasketBadge', 'BasketCount', 'BtnClear', 'BtnRun',
    'RunText', 'Toast', 'ToastBar', 'ToastIcon', 'ToastText', 'ShellBorder', 'BtnView', 'ViewIcon', 'BtnStartup', 'StartupText', 'BtnSession', 'SessionText', 'FxLayer', 'BtnAlerts', 'AlertIcon', 'AlertsText',
    'BtnLook', 'LogFilterAll', 'LogFilterWarn', 'LogFilterErr', 'LogSearch', 'LogSearchHint', 'BtnLogSize', 'LogSizeIcon', 'LogBorder') {
    Set-Variable -Name $n -Value $Window.FindName($n)
}
$DateText.Text = (Get-Date).ToString('dd MMM yy', [Globalization.CultureInfo]'fr-FR')
$SourceText.Text = "Source : $Root"
$VersionText.Text = "v$ToolVersion"
$VersionText.ToolTip = "Version du $('{0:dd/MM/yyyy à HH:mm}' -f $ToolDate)`n$PSCommandPath"
$script:Running = $false
$script:View = 'Folder'
$script:EntranceIndex = 0
$script:CardColumns = 3
$script:StartupNotes = New-Object System.Collections.ArrayList
$newer = try { Find-NewerToolCopy } catch { $null }
if ($newer) {
    [void]$script:StartupNotes.Add("Version plus récente de l'outil : $($newer.FullName) (du $('{0:dd/MM/yyyy à HH:mm}' -f $newer.LastWriteTime)), celle-ci date du $('{0:dd/MM/yyyy à HH:mm}' -f $ToolDate) : lancer plutôt la plus récente")
    $VersionText.Text = "v$ToolVersion · plus récente ailleurs"
    $VersionText.Foreground = Get-Brush '#E3A008'
    $VersionText.ToolTip = "Une copie plus récente existe : $($newer.FullName)`ndu $('{0:dd/MM/yyyy à HH:mm}' -f $newer.LastWriteTime)"
    $BtnNewer.Tag = $newer.FullName
    $BtnNewer.ToolTip = "Ferme cette fenêtre et lance $($newer.FullName) (du $('{0:dd/MM/yyyy à HH:mm}' -f $newer.LastWriteTime)), avec le même panier coché."
    $BtnNewer.Visibility = 'Visible'
}
$BtnNewer.Add_Click({ Start-NewerCopy "$($BtnNewer.Tag)" })

# Toute erreur non prévue de l'interface : journalisée et signalée au lieu de passer inaperçue.
$Window.Dispatcher.Add_UnhandledException({
    param($s, $e)
    # Emplacement gardé dans le journal (ligne du script), pour retrouver la cause.
    $x = $e.Exception; while ($x.InnerException) { $x = $x.InnerException }
    $where = if ($x.ErrorRecord -and $x.ErrorRecord.InvocationInfo) { ' · ' + ($x.ErrorRecord.InvocationInfo.PositionMessage -replace '\s+', ' ') } else { '' }
    Write-Log "Erreur interne : $($e.Exception.Message)$where" 'ERROR'
    Show-Toast 'Erreur interne : voir le journal' 'err'
    $e.Handled = $true
})

