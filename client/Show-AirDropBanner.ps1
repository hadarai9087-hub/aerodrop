# Show-AirDropBanner.ps1
# באנר Apple AirDrop יוקרתי לווינדוס בסגנון macOS Sequoia / iOS
# תומך בקבצים בודדים, אצוות מרובות קבצים (Multi-Item Stack), קישורים, וטקסט
# כולל כפתור "שמור בשם...", כפתור "פתח", העתקה חכמה ללוח, ופס ספירה לאחור 15 שניות Fluid

param(
    [string]$Title = "AirDrop",
    [string]$Subtitle = "AeroDrop",
    [string]$FileName = "New file",
    [string]$FilePath = "",
    [string]$ThumbnailPath = "",
    [string]$LinkUrl = "",
    [string]$TextContent = "",
    [string]$ActionType = "File",
    [int]$ItemCount = 1,
    [string]$BatchPaths = "",
    [string]$Language = "",
    [string]$PayloadB64 = ""
)

if ($PayloadB64) {
    try {
        $payloadJson = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($PayloadB64))
        $payloadObj = $payloadJson | ConvertFrom-Json
        if ($payloadObj.Title)       { $Title = [string]$payloadObj.Title }
        if ($payloadObj.Subtitle)    { $Subtitle = [string]$payloadObj.Subtitle }
        if ($payloadObj.FileName)    { $FileName = [string]$payloadObj.FileName }
        if ($payloadObj.TextContent) { $TextContent = [string]$payloadObj.TextContent }
        if ($payloadObj.LinkUrl)     { $LinkUrl = [string]$payloadObj.LinkUrl }
        if ($payloadObj.Language)    { $Language = [string]$payloadObj.Language }
    } catch {}
}

if (-not $Language) {
    try {
        $cfgFile = Join-Path $env:LOCALAPPDATA "AirDrop-Relay\config.json"
        if (Test-Path $cfgFile) {
            $cfgObj = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfgObj.Language) { $Language = [string]$cfgObj.Language }
        }
    } catch {}
}
$uiLang = if ($Language -eq "he") { "he" } else { "en" }

$bannerStrings = @{
    en = @{
        JustNow      = " • just now"
        Copy         = "Copy"
        Copied       = "Copied ✓"
        SaveAs       = "Save As..."
        SavedMulti   = "Saved ✓"
        SavedSingle  = "Saved ✓"
        Open         = "Open"
        OpenFolder   = "Open Folder"
        FolderDesc   = "Choose where to save all {0} items from AirDrop"
        FileFilter1  = "{0} file (*{0})|*{0}|All Files (*.*)|*.*"
        AllFilter    = "All Files (*.*)|*.*"
        SaveTitle    = "Save AeroDrop file as..."
    }
    he = @{
        JustNow      = " • הרגע"
        Copy         = "העתק"
        Copied       = "הועתק ✓"
        SaveAs       = "שמור בשם..."
        SavedMulti   = "נשמרו ✓"
        SavedSingle  = "נשמר ✓"
        Open         = "פתח"
        OpenFolder   = "פתח תיקייה"
        FolderDesc   = "בחר היכן לשמור את כל {0} הקבצים מ-AirDrop"
        FileFilter1  = "קובץ {0} (*{0})|*{0}|כל הקבצים (*.*)|*.*"
        AllFilter    = "כל הקבצים (*.*)|*.*"
        SaveTitle    = "שמור קובץ מ-AirDrop בשם..."
    }
}
$L = $bannerStrings[$uiLang]
$safeJustNow = [System.Security.SecurityElement]::Escape($L.JustNow)

$safeTitle    = [System.Security.SecurityElement]::Escape($Title)
$safeSubtitle = [System.Security.SecurityElement]::Escape($Subtitle)
$displayFile  = ($FileName -replace "[\r\n]+", " ").Trim()
$safeFileName = [System.Security.SecurityElement]::Escape($displayFile)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing, System.Windows.Forms

[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture

# צליל התראה יוקרתי
$soundPath = "C:\Windows\Media\Windows Proximity Notification.wav"
if (-not (Test-Path $soundPath)) {
    $soundPath = "C:\Windows\Media\Windows Notify Messaging.wav"
}

$screenWidth = [System.Windows.SystemParameters]::PrimaryScreenWidth
$winWidth = 440
$winHeight = 98
$targetLeft = $screenWidth - $winWidth - 24
$targetTop = 24

$hasThumb = $false
if ($ThumbnailPath -and (Test-Path $ThumbnailPath)) {
    $hasThumb = $true
}

$isMulti = ($ItemCount -gt 1)

# צבע תצוגת תוכן
$contentColor = "#30D158"
if ($ActionType -eq "Link" -or $LinkUrl) {
    $contentColor = "#0A84FF"
} elseif ($ActionType -eq "Text") {
    $contentColor = "#FFFFFF"
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AirDrop" Width="$winWidth" Height="$winHeight"
        Left="$targetLeft" Top="$targetTop"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" WindowStartupLocation="Manual">
    <Window.Resources>
        <!-- אנימציית כניסה חלקה בסגנון קפיץ (Spring / CubicEaseOut) -->
        <Storyboard x:Key="SlideIn">
            <DoubleAnimation Storyboard.TargetName="BannerContainer" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)"
                             From="160" To="0" Duration="0:0:0.35">
                <DoubleAnimation.EasingFunction>
                    <CubicEase EasingMode="EaseOut"/>
                </DoubleAnimation.EasingFunction>
            </DoubleAnimation>
            <DoubleAnimation Storyboard.TargetName="BannerContainer" Storyboard.TargetProperty="Opacity"
                             From="0" To="1" Duration="0:0:0.22"/>
        </Storyboard>
        
        <!-- אנימציית יציאה חלקה -->
        <Storyboard x:Key="SlideOut">
            <DoubleAnimation Storyboard.TargetName="BannerContainer" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)"
                             From="0" To="160" Duration="0:0:0.25">
                <DoubleAnimation.EasingFunction>
                    <CubicEase EasingMode="EaseIn"/>
                </DoubleAnimation.EasingFunction>
            </DoubleAnimation>
            <DoubleAnimation Storyboard.TargetName="BannerContainer" Storyboard.TargetProperty="Opacity"
                             From="1" To="0" Duration="0:0:0.18"/>
        </Storyboard>

        <!-- פס ספירה לאחור 15 שניות Fluid -->
        <Storyboard x:Key="CountdownAnim">
            <DoubleAnimation Storyboard.TargetName="CountdownBar"
                             Storyboard.TargetProperty="Width"
                             From="406" To="0" Duration="0:0:15"/>
        </Storyboard>
    </Window.Resources>
    
    <Grid Name="BannerContainer" Opacity="0">
        <Grid.RenderTransform>
            <TranslateTransform X="160" Y="0"/>
        </Grid.RenderTransform>

        <!-- כרטיס זכוכית OLED כהה של macOS Sequoia -->
        <Border Name="CardBorder" Background="#F218181A" CornerRadius="18" BorderBrush="#25FFFFFF" BorderThickness="1.2" Margin="6" Cursor="Hand">
            <Border.Effect>
                <DropShadowEffect BlurRadius="24" ShadowDepth="4" Opacity="0.55" Color="#000000"/>
            </Border.Effect>
            
            <Grid>
                <Grid Margin="12,8,12,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="54"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <!-- 1. אייקון AirDrop או ערימת תמונות מוערמת (Stacked Cards) -->
                    <Grid Grid.Column="0" VerticalAlignment="Center" HorizontalAlignment="Left" Width="48" Height="48">
                        <!-- כרטיס ערימה תחתון (מופיע רק במרובה פריטים) -->
                        <Border Name="StackCard2" Width="40" Height="40" Background="#242426" CornerRadius="11" BorderBrush="#1AFFFFFF" BorderThickness="1"
                                Margin="8,0,0,8" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed"/>
                        <!-- כרטיס ערימה אמצעי (מופיע רק במרובה פריטים) -->
                        <Border Name="StackCard1" Width="44" Height="44" Background="#303034" CornerRadius="13" BorderBrush="#26FFFFFF" BorderThickness="1"
                                Margin="4,0,0,4" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed"/>

                        <!-- אייקון AirDrop כחול מקורי של אפל -->
                        <Border Name="DefaultIcon" Width="48" Height="48" Background="#0A84FF" CornerRadius="24" VerticalAlignment="Center" HorizontalAlignment="Center">
                            <Viewbox Width="30" Height="30" HorizontalAlignment="Center" VerticalAlignment="Center">
                                <Canvas Width="397" Height="373.4">
                                    <Path Fill="White" Data="M0,198.4C1.2,139.3,23.2,89.5,67.3,49.8C93.7,26,124.6,10.5,159.6,3.9c62.1-11.6,118,2.6,166.6,42.9 c33.7,28,55.4,63.9,65.5,106.6c4.8,20.1,6.3,40.6,4.4,61.2c-4.6,51.6-26.1,94.9-63.9,130.1c-11.2,10.5-23.7,19.3-37.1,26.8 c-2,1.1-4,1.4-5.9,0c-1.7-1.3-2.2-3-1.8-5.1c0.4-1.8,1.6-2.8,3.1-3.6c10.7-6,20.8-12.9,30-20.9c33-28.5,54.1-64.1,62.8-106.8 c3.4-16.7,4.5-33.6,3.1-50.5c-3.3-41.8-18.6-78.6-46.2-110.2c-26.8-30.7-60.3-50.7-100-59.9c-22.7-5.3-45.7-6.1-68.8-2.8 C98,22.6,37.5,75.4,17.1,146.9c-6.6,23-9,46.4-6.2,70.2c7.6,64.3,39.6,112.9,95.4,145.8c0.8,0.5,1.6,0.8,2.3,1.3 c2.5,1.5,3.4,4.3,2.1,6.7c-1.3,2.5-4.2,3.3-6.9,1.9c-6.9-3.7-13.6-7.8-20-12.4c-41.3-29.8-67.7-69.6-79.2-119.2 C1.5,227.1,0.1,212.8,0,198.4"/>
                                    <Path Fill="White" Data="M373.2,197.4c-1.2,52.3-20.8,96.3-60,131.3c-8.9,8-18.8,14.8-29.2,20.7c-2,1.1-3.9,1.3-5.8-0.1 c-1.7-1.2-2.2-2.9-1.9-4.9c0.3-1.9,1.6-2.9,3.1-3.8c9.6-5.4,18.6-11.7,26.9-19c28.1-24.8,46.6-55.4,53.6-92.3 c9.7-50.7-1.8-96.6-34.4-136.7c-24.8-30.5-57-49.9-95.8-57.1c-50.4-9.4-96.1,2.1-135.9,34.5c-30.9,25.1-50.1,57.7-57.4,97 c-11.2,60.7,11.8,121.4,59.8,159.4c7.2,5.7,14.9,10.8,23,15.3c2.3,1.3,3.2,3.1,2.8,5.4c-0.3,1.9-1.9,3.5-4,3.9 c-1.6,0.3-2.9-0.4-4.2-1.1c-26.8-15-48.3-35.5-64.4-61.6c-13.2-21.5-21.6-44.9-24.4-70c-5.7-51.1,8.1-96.6,41.7-135.6 C93.5,52,127.2,32.3,167.4,25.7c63.2-10.4,117.2,8.1,160.8,55c22.8,24.5,36.5,53.8,42.4,86.7C372.3,177.3,373.1,187.3,373.2,197.4"/>
                                    <Path Fill="White" Data="M205.7,190.7c0,4.1-3.3,7.3-7.5,7.3c-4.1-0.1-7.3-3.4-7.2-7.5c0.1-4,3.4-7.2,7.4-7.2 C202.4,183.3,205.7,186.6,205.7,190.7"/>
                                </Canvas>
                            </Viewbox>
                        </Border>

                        <!-- תמונה ממוזערת עליונה -->
                        <Border Name="ThumbBorder" Width="48" Height="48" CornerRadius="14" BorderBrush="#35FFFFFF" BorderThickness="1.2" Visibility="Collapsed">
                            <Border.Clip>
                                <RectangleGeometry Rect="0,0,48,48" RadiusX="14" RadiusY="14"/>
                            </Border.Clip>
                            <Image Name="ThumbImg" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>

                        <!-- תגית כמות פריטים (Badge) -->
                        <Border Name="CountBadge" MinWidth="18" Height="18" Background="#0A84FF" CornerRadius="9" 
                                HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-2,-2" Padding="4,0,4,0" Visibility="Collapsed">
                            <TextBlock Name="CountBadgeText" Text="$ItemCount" Foreground="#FFFFFF" FontSize="10" FontWeight="Bold" 
                                       HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                        </Border>
                    </Grid>

                    <!-- 2. תוכן וטיפוגרפיה בסגנון Apple HIG -->
                    <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="10,0,8,0">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Text="$safeTitle" FontSize="13.5" FontWeight="SemiBold" Foreground="#FFFFFF" FontFamily="Segoe UI Variable Display, Segoe UI"/>
                            <TextBlock Text="$safeJustNow" FontSize="11" Foreground="#86868B" FontFamily="Segoe UI" VerticalAlignment="Center" Margin="4,1,0,0"/>
                        </StackPanel>
                        <TextBlock Text="$safeSubtitle" FontSize="12" Foreground="#C7C7CC" FontFamily="Segoe UI" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Text="$safeFileName" FontSize="11.5" Foreground="$contentColor" FontWeight="SemiBold" FontFamily="Segoe UI" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>

                    <!-- 3. כפתורי פעולה: שמור בשם, פתח / העתק, סגירה -->
                    <StackPanel Grid.Column="2" VerticalAlignment="Center" HorizontalAlignment="Right" Orientation="Horizontal">
                        <!-- כפתור העתק (מופיע בלינקים וטקסט) -->
                        <Button Name="CopyBtn" Content="$($L.Copy)" MinWidth="48" Height="28" Background="#38383C" Foreground="#FFFFFF" 
                                FontFamily="Segoe UI" FontSize="12" FontWeight="SemiBold" BorderThickness="0" Margin="0,0,6,0" Cursor="Hand" Visibility="Collapsed">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="CopyBtnBorder" Background="{TemplateBinding Background}" CornerRadius="14" Padding="12,0,12,1">
                                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="CopyBtnBorder" Property="Background" Value="#4C4C52"/>
                                        </Trigger>
                                        <Trigger Property="IsPressed" Value="True">
                                            <Setter TargetName="CopyBtnBorder" Property="Background" Value="#252528"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <!-- כפתור שמור בשם... (מופיע בקבצים) -->
                        <Button Name="SaveAsBtn" Content="$($L.SaveAs)" Height="28" Background="#2C2C2E" Foreground="#E5E5EA" 
                                FontFamily="Segoe UI" FontSize="11.5" FontWeight="SemiBold" BorderThickness="0" Margin="0,0,6,0" Cursor="Hand" Visibility="Collapsed">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="SaveAsBorder" Background="{TemplateBinding Background}" CornerRadius="14" Padding="11,0,11,1">
                                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="SaveAsBorder" Property="Background" Value="#3E3E42"/>
                                            <Setter Property="Foreground" Value="#FFFFFF"/>
                                        </Trigger>
                                        <Trigger Property="IsPressed" Value="True">
                                            <Setter TargetName="SaveAsBorder" Property="Background" Value="#202022"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <!-- כפתור ראשי (פתח או העתק לפי הקשר) -->
                        <Button Name="OpenBtn" Content="$($L.Open)" MinWidth="48" Height="28" Background="#38383C" Foreground="#FFFFFF" 
                                FontFamily="Segoe UI" FontSize="12" FontWeight="SemiBold" BorderThickness="0" Margin="0,0,6,0" Cursor="Hand">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="BtnBorder" Background="{TemplateBinding Background}" CornerRadius="14" Padding="13,0,13,1">
                                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="BtnBorder" Property="Background" Value="#4C4C52"/>
                                        </Trigger>
                                        <Trigger Property="IsPressed" Value="True">
                                            <Setter TargetName="BtnBorder" Property="Background" Value="#252528"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <!-- כפתור סגירה מהירה -->
                        <Button Name="CloseBtn" Content="✕" Width="22" Height="22" Background="Transparent" Foreground="#8E8E93" 
                                FontFamily="Segoe UI" FontSize="11" FontWeight="Bold" BorderThickness="0" Cursor="Hand">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="CloseBorder" Background="Transparent" CornerRadius="11">
                                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="CloseBorder" Property="Background" Value="#25FFFFFF"/>
                                            <Setter Property="Foreground" Value="#FFFFFF"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>
                    </StackPanel>
                </Grid>

                <!-- 4. פס ספירה לאחור 15 שניות Fluid ומנימליסטי של אפל בתחתית הכרטיס -->
                <Border VerticalAlignment="Bottom" Height="3" Margin="14,0,14,3" Background="#18FFFFFF" CornerRadius="1.5">
                    <Border.Clip>
                        <RectangleGeometry Rect="0,0,406,3" RadiusX="1.5" RadiusY="1.5"/>
                    </Border.Clip>
                    <Border Name="CountdownBar" Height="3" CornerRadius="1.5" HorizontalAlignment="Left" Width="406">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                <GradientStop Color="#0A84FF" Offset="0.0"/>
                                <GradientStop Color="#5AC8FA" Offset="0.6"/>
                                <GradientStop Color="#64D2FF" Offset="1.0"/>
                            </LinearGradientBrush>
                        </Border.Background>
                    </Border>
                </Border>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

try {
    $xmlReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    $window = [System.Windows.Markup.XamlReader]::Load($xmlReader)

    $defaultIcon = $window.FindName("DefaultIcon")
    $thumbBorder = $window.FindName("ThumbBorder")
    $thumbImg = $window.FindName("ThumbImg")
    $stackCard1 = $window.FindName("StackCard1")
    $stackCard2 = $window.FindName("StackCard2")
    $countBadge = $window.FindName("CountBadge")
    $cardBorder = $window.FindName("CardBorder")
    $openBtn = $window.FindName("OpenBtn")
    $saveAsBtn = $window.FindName("SaveAsBtn")
    $copyBtn = $window.FindName("CopyBtn")
    $closeBtn = $window.FindName("CloseBtn")

    $slideIn = $window.Resources["SlideIn"]
    $slideOut = $window.Resources["SlideOut"]
    $countdownAnim = $window.Resources["CountdownAnim"]

    # תצוגה מקדימה ומצב ערימה (Multi-Item Stack)
    if ($hasThumb) {
        try {
            $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit()
            $bitmap.UriSource = New-Object System.Uri($ThumbnailPath)
            $bitmap.DecodePixelWidth = 96
            $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.EndInit()

            $thumbImg.Source = $bitmap
            $defaultIcon.Visibility = [System.Windows.Visibility]::Collapsed
            $thumbBorder.Visibility = [System.Windows.Visibility]::Visible

            if ($isMulti) {
                $stackCard1.Visibility = [System.Windows.Visibility]::Visible
                $stackCard2.Visibility = [System.Windows.Visibility]::Visible
                $countBadge.Visibility = [System.Windows.Visibility]::Visible
            }
        } catch {}
    } elseif ($isMulti) {
        $countBadge.Visibility = [System.Windows.Visibility]::Visible
    }

    $isClosing = $false
    $actionClose = {
        if (-not $script:isClosing) {
            $script:isClosing = $true
            try { $countdownAnim.Stop($window) } catch {}
            $slideOut.Begin($window)
        }
    }
    $slideOut.Add_Completed({ $window.Close() })
    $closeBtn.Add_Click({ & $actionClose })

    # העתקה חכמה ללוח עם פידבק ירוק
    $actionCopy = {
        param([string]$textToCopy, [object]$targetButton)
        if ($textToCopy) {
            for ($i = 0; $i -lt 3; $i++) {
                try {
                    [System.Windows.Clipboard]::SetText($textToCopy)
                    break
                } catch {
                    [System.Threading.Thread]::Sleep(40)
                }
            }
            if ($targetButton) {
                $targetButton.Content = $L.Copied
                $targetButton.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#30D158")
            }
            $timer = New-Object System.Windows.Threading.DispatcherTimer
            $timer.Interval = [TimeSpan]::FromMilliseconds(550)
            $timer.Add_Tick({
                $timer.Stop()
                & $actionClose
            })
            $timer.Start()
        }
    }

    # רשימת קבצים עבור אצווה
    $script:batchFileList = @()
    if ($BatchPaths) {
        $script:batchFileList = $BatchPaths -split '\|' | Where-Object { $_ -and (Test-Path $_) }
    } elseif ($FilePath -and (Test-Path $FilePath)) {
        $script:batchFileList = @($FilePath)
    }

    # הגדרת כפתורים והתנהגות לפי סוג הפעולה
    if ($ActionType -eq "Text" -or (-not $FilePath -and -not $LinkUrl)) {
        $openBtn.Content = $L.Copy
        $copyBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $saveAsBtn.Visibility = [System.Windows.Visibility]::Collapsed
        
        $textPayload = if ($TextContent) { $TextContent } else { $FileName }
        $actionText = { & $actionCopy $textPayload $openBtn }
        $openBtn.Add_Click($actionText)
        $cardBorder.Add_MouseDown($actionText)

    } elseif ($ActionType -eq "Link" -or $LinkUrl) {
        $linkPayload = if ($LinkUrl) { $LinkUrl } else { $FileName }
        $openBtn.Content = $L.Open
        $copyBtn.Visibility = [System.Windows.Visibility]::Visible
        $saveAsBtn.Visibility = [System.Windows.Visibility]::Collapsed
        
        $copyBtn.Add_Click({ & $actionCopy $linkPayload $copyBtn })
        $cardBorder.Add_MouseDown({ & $actionCopy $linkPayload $copyBtn })

        $openBtn.Add_Click({
            try { [System.Windows.Clipboard]::SetText($linkPayload) } catch {}
            Start-Process $linkPayload
            $window.Close()
        })

    } else {
        $openBtn.Content = if ($isMulti) { $L.OpenFolder } else { $L.Open }
        $copyBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $saveAsBtn.Visibility = [System.Windows.Visibility]::Visible

        $saveAsBtn.Add_Click({
            try { $countdownAnim.Pause($window) } catch {}
            
            if ($isMulti) {
                $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
                $fbd.Description = ($L.FolderDesc -f $ItemCount)
                $fbd.ShowNewFolderButton = $true
                if ($FilePath -and (Test-Path $FilePath)) {
                    $fbd.SelectedPath = [System.IO.Path]::GetDirectoryName($FilePath)
                }

                $topForm = New-Object System.Windows.Forms.Form
                $topForm.TopMost = $true
                $topForm.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen

                if ($fbd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    $destDir = $fbd.SelectedPath
                    foreach ($f in $script:batchFileList) {
                        if (Test-Path $f) {
                            $dest = Join-Path $destDir ([System.IO.Path]::GetFileName($f))
                            Copy-Item -Path $f -Destination $dest -Force
                        }
                    }
                    $saveAsBtn.Content = $L.SavedMulti
                    $saveAsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#30D158")
                    $saveAsBtn.Foreground = [System.Windows.Media.Brushes]::White
                    
                    $timer = New-Object System.Windows.Threading.DispatcherTimer
                    $timer.Interval = [TimeSpan]::FromMilliseconds(700)
                    $timer.Add_Tick({ $timer.Stop(); & $actionClose })
                    $timer.Start()
                } else {
                    try { $countdownAnim.Resume($window) } catch {}
                }
                $topForm.Dispose()

            } else {
                $sfd = New-Object System.Windows.Forms.SaveFileDialog
                $sfd.FileName = [System.IO.Path]::GetFileName($FilePath)
                if ($FilePath -and (Test-Path $FilePath)) {
                    $sfd.InitialDirectory = [System.IO.Path]::GetDirectoryName($FilePath)
                }
                $ext = [System.IO.Path]::GetExtension($FilePath)
                if ($ext) {
                    $sfd.Filter = ($L.FileFilter1 -f $ext)
                } else {
                    $sfd.Filter = $L.AllFilter
                }
                $sfd.Title = $L.SaveTitle

                $topForm = New-Object System.Windows.Forms.Form
                $topForm.TopMost = $true
                $topForm.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen

                if ($sfd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    try {
                        Copy-Item -Path $FilePath -Destination $sfd.FileName -Force
                        $saveAsBtn.Content = $L.SavedSingle
                        $saveAsBtn.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#30D158")
                        $saveAsBtn.Foreground = [System.Windows.Media.Brushes]::White
                        
                        $timer = New-Object System.Windows.Threading.DispatcherTimer
                        $timer.Interval = [TimeSpan]::FromMilliseconds(700)
                        $timer.Add_Tick({ $timer.Stop(); & $actionClose })
                        $timer.Start()
                    } catch {
                        try { $countdownAnim.Resume($window) } catch {}
                    }
                } else {
                    try { $countdownAnim.Resume($window) } catch {}
                }
                $topForm.Dispose()
            }
        })

        # פעולת פתיחה
        $actionFile = {
            if ($isMulti) {
                # באצווה: פותח את התיקייה בסייר הקבצים
                if ($FilePath -and (Test-Path $FilePath)) {
                    Start-Process explorer.exe "/select,`"$FilePath`""
                }
            } else {
                if ($FilePath -and (Test-Path $FilePath)) {
                    Start-Process $FilePath
                }
            }
            $window.Close()
        }
        $cardBorder.Add_MouseDown($actionFile)
        $openBtn.Add_Click($actionFile)
    }

    # חיבור סיום פס ההתקדמות 15 שניות לסגירה חלקה
    $countdownAnim.Add_Completed({
        if (-not $script:isClosing) {
            & $actionClose
        }
    })

    # ריחוף עכבר: השהיית הספירה לאחור כדי לאפשר למשתמש לקרוא וללחוץ בנחת
    $window.Add_MouseEnter({
        try { $countdownAnim.Pause($window) } catch {}
    })

    # עזיבת עכבר: המשך הספירה לאחור בצורה חלקה
    $window.Add_MouseLeave({
        try { $countdownAnim.Resume($window) } catch {}
    })

    # הפעלה בעת טעינת החלון
    $window.Add_Loaded({
        if (Test-Path $soundPath) {
            try {
                $player = New-Object System.Media.SoundPlayer($soundPath)
                $player.Play()
            } catch {}
        }
        $slideIn.Begin($window)
        # הפעלת הספירה לאחור בתצורה שמאפשרת השהייה והמשך (isControllable = $true)
        $countdownAnim.Begin($window, $true)
    })

    $window.ShowDialog() | Out-Null
} catch {
    Write-Error "Banner error: $_"
}
