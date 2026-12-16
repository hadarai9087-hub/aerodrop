# =========================================================================
# AeroDrop / AirDrop Visual Desktop Notification Card (Show-AirDropBanner.ps1)
# macOS Sequoia + Liquid Glass interactive multi-item notification popup
# =========================================================================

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
    [string]$PayloadB64 = "",
    [string]$PayloadFile = "",
    [string]$ThemeMode = "",
    [switch]$NoSound
)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
[System.Threading.Thread]::CurrentThread.CurrentUICulture = [System.Globalization.CultureInfo]::InvariantCulture

# =========================================================================
# 1. Payload Ingestion & Normalization (File -> B64 -> Legacy Params)
# =========================================================================
$script:tempThumbs = [System.Collections.Generic.List[string]]::new()
$payloadObj = $null

if ($PayloadFile -and (Test-Path -LiteralPath $PayloadFile)) {
    try {
        $rawJson = [System.IO.File]::ReadAllText($PayloadFile, [System.Text.Encoding]::UTF8)
        if ($rawJson) { $payloadObj = $rawJson | ConvertFrom-Json }
    } catch {}
    Remove-Item -LiteralPath $PayloadFile -Force -ErrorAction SilentlyContinue
}

if (-not $payloadObj -and $PayloadB64) {
    try {
        $rawJson = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($PayloadB64))
        if ($rawJson) { $payloadObj = $rawJson | ConvertFrom-Json }
    } catch {}
}

if ($payloadObj) {
    if ($payloadObj.Title)       { $Title       = [string]$payloadObj.Title }
    if ($payloadObj.Subtitle)    { $Subtitle    = [string]$payloadObj.Subtitle }
    if ($payloadObj.FileName)    { $FileName    = [string]$payloadObj.FileName }
    if ($payloadObj.LinkUrl)     { $LinkUrl     = [string]$payloadObj.LinkUrl }
    if ($payloadObj.TextContent) { $TextContent = [string]$payloadObj.TextContent }
    if ($payloadObj.Language)    { $Language    = [string]$payloadObj.Language }
}

$script:bannerItems = [System.Collections.Generic.List[hashtable]]::new()

function Resolve-ItemKind([string]$path, [string]$hintKind) {
    if ($hintKind -in @("Photo", "Video", "File", "Link", "Text")) { return $hintKind }
    $ext = ([System.IO.Path]::GetExtension($path)).ToLowerInvariant()
    if ($ext -match "^\.(jpg|jpeg|png|bmp|gif|webp|heic|tif|tiff)$") { return "Photo" }
    if ($ext -match "^\.(mp4|mov|m4v|mkv|webm|avi|wmv)$") { return "Video" }
    return "File"
}

if ($payloadObj -and $null -ne $payloadObj.Items) {
    foreach ($it in @($payloadObj.Items)) {
        if (-not $it) { continue }
        $fPath = if ($it.FilePath) { [string]$it.FilePath } else { "" }
        $tPath = if ($it.ThumbnailPath) { [string]$it.ThumbnailPath } else { "" }
        if ($tPath) { $script:tempThumbs.Add($tPath) | Out-Null }
        $kind = Resolve-ItemKind $fPath ([string]$it.Kind)
        $fName = if ($it.FileName) {
            [string]$it.FileName
        } elseif ($fPath) {
            [System.IO.Path]::GetFileName($fPath)
        } elseif ($it.LinkUrl) {
            [string]$it.LinkUrl
        } elseif ($it.TextContent) {
            [string]$it.TextContent
        } else {
            $FileName
        }
        $sz = 0L
        if ($null -ne $it.SizeBytes) {
            try { $sz = [long]$it.SizeBytes } catch {}
        } elseif ($fPath -and (Test-Path -LiteralPath $fPath)) {
            try { $sz = (Get-Item -LiteralPath $fPath).Length } catch {}
        }
        $script:bannerItems.Add(@{
            Kind          = $kind
            FileName      = $fName
            FilePath      = $fPath
            ThumbnailPath = $tPath
            LinkUrl       = if ($it.LinkUrl) { [string]$it.LinkUrl } else { "" }
            TextContent   = if ($it.TextContent) { [string]$it.TextContent } else { "" }
            Subtitle      = if ($it.Subtitle) { [string]$it.Subtitle } else { $Subtitle }
            SizeBytes     = $sz
        }) | Out-Null
    }
}

if ($script:bannerItems.Count -eq 0) {
    if ($ThumbnailPath) { $script:tempThumbs.Add($ThumbnailPath) | Out-Null }
    if ($ActionType -eq "Link" -or $LinkUrl) {
        $u = if ($LinkUrl) { $LinkUrl } else { $FileName }
        $script:bannerItems.Add(@{
            Kind = "Link"; FileName = $u; FilePath = ""; ThumbnailPath = ""
            LinkUrl = $u; TextContent = ""; Subtitle = $Subtitle; SizeBytes = 0L
        }) | Out-Null
    } elseif ($ActionType -eq "Text" -or $TextContent) {
        $t = if ($TextContent) { $TextContent } else { $FileName }
        $script:bannerItems.Add(@{
            Kind = "Text"; FileName = $t; FilePath = ""; ThumbnailPath = ""
            LinkUrl = ""; TextContent = $t; Subtitle = $Subtitle; SizeBytes = 0L
        }) | Out-Null
    } elseif ($BatchPaths) {
        $idx = 0
        foreach ($bp in ($BatchPaths -split '\|')) {
            $p = $bp.Trim()
            if (-not $p) { continue }
            $k = Resolve-ItemKind $p ""
            $thumb = if ($idx -eq 0) { $ThumbnailPath } else { "" }
            $sz = 0L
            if (Test-Path -LiteralPath $p) { try { $sz = (Get-Item -LiteralPath $p).Length } catch {} }
            $script:bannerItems.Add(@{
                Kind = $k; FileName = [System.IO.Path]::GetFileName($p); FilePath = $p
                ThumbnailPath = $thumb; LinkUrl = ""; TextContent = ""; Subtitle = $Subtitle; SizeBytes = $sz
            }) | Out-Null
            $idx++
        }
    } else {
        $k = Resolve-ItemKind $FilePath $ActionType
        $fn = if ($FileName) { $FileName } elseif ($FilePath) { [System.IO.Path]::GetFileName($FilePath) } else { "New file" }
        $sz = 0L
        if ($FilePath -and (Test-Path -LiteralPath $FilePath)) { try { $sz = (Get-Item -LiteralPath $FilePath).Length } catch {} }
        $script:bannerItems.Add(@{
            Kind = $k; FileName = $fn; FilePath = $FilePath
            ThumbnailPath = $ThumbnailPath; LinkUrl = ""; TextContent = ""; Subtitle = $Subtitle; SizeBytes = $sz
        }) | Out-Null
    }
}

$totalCount = $script:bannerItems.Count
$photoItems = @($script:bannerItems | Where-Object { $_.Kind -eq "Photo" })
$videoItems = @($script:bannerItems | Where-Object { $_.Kind -eq "Video" })
$otherFiles = @($script:bannerItems | Where-Object { $_.Kind -eq "File" })
$textItems  = @($script:bannerItems | Where-Object { $_.Kind -eq "Text" })
$linkItems  = @($script:bannerItems | Where-Object { $_.Kind -eq "Link" })
$diskFiles  = @($script:bannerItems | Where-Object { $_.FilePath -and (Test-Path -LiteralPath $_.FilePath) })

# =========================================================================
# 2. Language, Localization & Adaptive Theme Detection
# =========================================================================
if (-not $Language) {
    try {
        $cfgPath = Join-Path $env:LOCALAPPDATA "AirDrop-Relay\config.json"
        if (Test-Path -LiteralPath $cfgPath) {
            $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.Language -eq "he" -or $cfg.Language -eq "en") { $Language = $cfg.Language }
        }
    } catch {}
}
if (-not $Language) {
    $uiIso = [System.Globalization.CultureInfo]::InstalledUICulture.TwoLetterISOLanguageName
    $Language = if ($uiIso -eq "he") { "he" } else { "en" }
}
$isHe = ($Language -eq "he")
$flowDir = if ($isHe) { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }

$isLight = $false
if ($ThemeMode -eq "light") {
    $isLight = $true
} elseif ($ThemeMode -eq "dark") {
    $isLight = $false
} else {
    try {
        $pers = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -ErrorAction SilentlyContinue
        if ($null -ne $pers -and $pers.AppsUseLightTheme -eq 1) { $isLight = $true }
    } catch {}
}

if ($isLight) {
    $pal = @{
        CardTop         = "#F6F8FAFD"
        CardBot         = "#F6EDF1F8"
        CardBorder      = "#2B000000"
        RimTop          = "#AAFFFFFF"
        ShadowOpacity   = "0.24"
        TextPrimary     = "#111827"
        TextMuted       = "#4B5563"
        TextFaint       = "#6B7280"
        CloseHover      = "#14000000"
        CloseStroke     = "#4B5563"
        SurfaceGlass    = "#E8FFFFFF"
        SurfaceBorder   = "#26000000"
        SurfaceItemBg   = "#F4FFFFFF"
        DeckFrameBrush  = "#FFFFFFFF"
        DeckFrameHover  = "#007AFF"
        BubbleBg        = "#F2FFFFFF"
        BubbleBorder    = "#30000000"
        PillBg          = "#12000000"
        PillHover       = "#20000000"
        PillBorder      = "#22000000"
        PillText        = "#1F2937"
        CopyBg          = "#E5F1FF"
        CopyHover       = "#D0E5FF"
        CopyBorder      = "#55007AFF"
        CopyText        = "#0062CC"
        OpenBg          = "#007AFF"
        OpenHover       = "#0066D6"
        OpenText        = "#FFFFFF"
        SaveBg          = "#E5E7EB"
        SaveHover       = "#D1D5DB"
        SaveBorder      = "#20000000"
        SaveText        = "#1F2937"
        SuccessBg       = "#16A34A"
        SuccessBorder   = "#15803D"
        SuccessText     = "#FFFFFF"
        TrackBg         = "#1A000000"
        TrackFillStart  = "#007AFF"
        TrackFillEnd    = "#38BDF8"
        Divider         = "#16000000"
        VideoBadgeBg    = "#B3000000"
    }
} else {
    $pal = @{
        CardTop         = "#F524272D"
        CardBot         = "#F7181A1F"
        CardBorder      = "#38FFFFFF"
        RimTop          = "#28FFFFFF"
        ShadowOpacity   = "0.52"
        TextPrimary     = "#F9FAFB"
        TextMuted       = "#A7ADB8"
        TextFaint       = "#7D8490"
        CloseHover      = "#22FFFFFF"
        CloseStroke     = "#B4BAC5"
        SurfaceGlass    = "#1AFFFFFF"
        SurfaceBorder   = "#2AFFFFFF"
        SurfaceItemBg   = "#14FFFFFF"
        DeckFrameBrush  = "#E6FFFFFF"
        DeckFrameHover  = "#0A84FF"
        BubbleBg        = "#EB2A2D34"
        BubbleBorder    = "#4AFFFFFF"
        PillBg          = "#20FFFFFF"
        PillHover       = "#30FFFFFF"
        PillBorder      = "#2EFFFFFF"
        PillText        = "#E5E7EB"
        CopyBg          = "#260A84FF"
        CopyHover       = "#400A84FF"
        CopyBorder      = "#700A84FF"
        CopyText        = "#60B2FF"
        OpenBg          = "#0A84FF"
        OpenHover       = "#2895FF"
        OpenText        = "#FFFFFF"
        SaveBg          = "#2E323A"
        SaveHover       = "#3E434D"
        SaveBorder      = "#32FFFFFF"
        SaveText        = "#F3F4F6"
        SuccessBg       = "#24B84A"
        SuccessBorder   = "#30D158"
        SuccessText     = "#FFFFFF"
        TrackBg         = "#26FFFFFF"
        TrackFillStart  = "#0A84FF"
        TrackFillEnd    = "#5CE1FF"
        Divider         = "#1EFFFFFF"
        VideoBadgeBg    = "#99000000"
    }
}

$T = if ($isHe) {
    @{
        JustNow      = "הרגע"
        StatusDone   = "התקבל"
        CopiedNote   = "הועתק ללוח"
        TextCopied   = "הטקסט הועתק"
        OpenHint     = "פתח: {0}"
        CopyHint     = "העתק: {0}"
        TextPrefix   = "טקסט: "
        LinkPrefix   = "קישור: "
        Open         = "פתח"
        OpenAll      = "פתח הכל"
        OpenLink     = "פתח קישור"
        Copy         = "העתק"
        Copied       = "הועתק ✓"
        SaveAs       = "שמור בשם..."
        Saved        = "נשמר ✓"
        HeaderPhoto  = "תמונה חדשה"
        HeaderVideo  = "סרטון חדש"
        HeaderFile   = "קובץ חדש"
        HeaderText   = "הודעת טקסט"
        HeaderLink   = "קישור חדש"
        HeaderColl   = "אוסף חדש • {0} פריטים"
        ExpandTip    = "לחץ להצגת כל הפריטים"
        RowOpen      = "פתח"
        RowCopy      = "העתק"
        ChooseFolder = "בחר תיקייה לשמירת כל הקבצים"
        AllFiles     = "כל הקבצים (*.*)|*.*"
        ExtText      = "טקסט"
        ExtLink      = "קישור"
    }
} else {
    @{
        JustNow      = "Just now"
        StatusDone   = "Received"
        CopiedNote   = "Copied to clipboard"
        TextCopied   = "Text copied"
        OpenHint     = "Open: {0}"
        CopyHint     = "Copy: {0}"
        TextPrefix   = "Text: "
        LinkPrefix   = "Link: "
        Open         = "Open"
        OpenAll      = "Open All"
        OpenLink     = "Open Link"
        Copy         = "Copy"
        Copied       = "Copied ✓"
        SaveAs       = "Save As..."
        Saved        = "Saved ✓"
        HeaderPhoto  = "New Photo"
        HeaderVideo  = "New Video"
        HeaderFile   = "New File"
        HeaderText   = "Text Message"
        HeaderLink   = "Shared Link"
        HeaderColl   = "New Collection · {0} items"
        ExpandTip    = "Click to view all items"
        RowOpen      = "Open"
        RowCopy      = "Copy"
        ChooseFolder = "Choose folder to save all received files"
        AllFiles     = "All Files (*.*)|*.*"
        ExtText      = "Text"
        ExtLink      = "Link"
    }
}

function Format-Breakdown {
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($isHe) {
        if ($photoItems.Count -eq 1)      { $parts.Add("תמונה אחת") | Out-Null }
        elseif ($photoItems.Count -gt 1) { $parts.Add("$($photoItems.Count) תמונות") | Out-Null }
        if ($videoItems.Count -eq 1)      { $parts.Add("סרטון 1") | Out-Null }
        elseif ($videoItems.Count -gt 1) { $parts.Add("$($videoItems.Count) סרטונים") | Out-Null }
        if ($otherFiles.Count -eq 1)      { $parts.Add("קובץ 1") | Out-Null }
        elseif ($otherFiles.Count -gt 1) { $parts.Add("$($otherFiles.Count) קבצים") | Out-Null }
        if ($textItems.Count -eq 1)       { $parts.Add("1 טקסט") | Out-Null }
        elseif ($textItems.Count -gt 1)  { $parts.Add("$($textItems.Count) טקסטים") | Out-Null }
        if ($linkItems.Count -eq 1)       { $parts.Add("קישור 1") | Out-Null }
        elseif ($linkItems.Count -gt 1)  { $parts.Add("$($linkItems.Count) קישורים") | Out-Null }
    } else {
        if ($photoItems.Count -eq 1)      { $parts.Add("1 photo") | Out-Null }
        elseif ($photoItems.Count -gt 1) { $parts.Add("$($photoItems.Count) photos") | Out-Null }
        if ($videoItems.Count -eq 1)      { $parts.Add("1 video") | Out-Null }
        elseif ($videoItems.Count -gt 1) { $parts.Add("$($videoItems.Count) videos") | Out-Null }
        if ($otherFiles.Count -eq 1)      { $parts.Add("1 file") | Out-Null }
        elseif ($otherFiles.Count -gt 1) { $parts.Add("$($otherFiles.Count) files") | Out-Null }
        if ($textItems.Count -eq 1)       { $parts.Add("1 text") | Out-Null }
        elseif ($textItems.Count -gt 1)  { $parts.Add("$($textItems.Count) texts") | Out-Null }
        if ($linkItems.Count -eq 1)       { $parts.Add("1 link") | Out-Null }
        elseif ($linkItems.Count -gt 1)  { $parts.Add("$($linkItems.Count) links") | Out-Null }
    }
    return ($parts -join ", ")
}

function Format-ByteSize([long]$b) {
    if ($b -le 0) { return "" }
    if ($b -lt 1024) { return "$b B" }
    if ($b -lt 1048576) { return ([Math]::Round($b / 1024.0, 1)).ToString() + " KB" }
    if ($b -lt 1073741824) { return ([Math]::Round($b / 1048576.0, 1)).ToString() + " MB" }
    return ([Math]::Round($b / 1073741824.0, 2)).ToString() + " GB"
}

$summaryText = ""
if ($totalCount -gt 1) {
    $headlineText = $T.HeaderColl -f $totalCount
    $breakdown = Format-Breakdown
    $summaryText = $breakdown
} else {
    $single = $script:bannerItems[0]
    $headlineText = switch ($single.Kind) {
        "Photo" { $T.HeaderPhoto; break }
        "Video" { $T.HeaderVideo; break }
        "Link"  { $T.HeaderLink; break }
        "Text"  { $T.HeaderText; break }
        default { $T.HeaderFile }
    }
    $szLabel = Format-ByteSize $single.SizeBytes
    if ($single.Kind -in @("Photo", "Video", "File")) {
        $summaryText = if ($szLabel) { "$($single.FileName) · $szLabel" } else { $single.FileName }
    } elseif ($single.Kind -eq "Link") {
        $summaryText = $single.LinkUrl
    } else {
        $summaryText = $Subtitle
    }
}

# =========================================================================
# 3. Helpers (Brush, Animation, Image Loading, Actions, Clipboard)
# =========================================================================
function New-Brush([string]$hex) {
    $conv = New-Object System.Windows.Media.BrushConverter
    return $conv.ConvertFromString($hex)
}

function Load-SafeBitmapImage([string]$path, [int]$decodeWidth = 360) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($path)
        $ms = New-Object System.IO.MemoryStream(, $bytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        if ($decodeWidth -gt 0) { $bmp.DecodePixelWidth = $decodeWidth }
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ms.Dispose()
        return $bmp
    } catch {
        return $null
    }
}

function Invoke-EaseAnim($target, $dp, [double]$toVal, [int]$ms = 200) {
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
    $anim.To = $toVal
    $anim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms))
    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $anim.EasingFunction = $ease
    $target.BeginAnimation($dp, $anim)
}

function Set-ClipboardSmart([hashtable[]]$itemsToCopy) {
    if (-not $itemsToCopy -or $itemsToCopy.Count -eq 0) { return $false }

    if ($itemsToCopy.Count -eq 1) {
        $it = $itemsToCopy[0]
        if ($it.Kind -eq "Text" -and $it.TextContent) {
            [System.Windows.Forms.Clipboard]::SetText($it.TextContent)
            return $true
        }
        if ($it.Kind -eq "Link" -and $it.LinkUrl) {
            [System.Windows.Forms.Clipboard]::SetText($it.LinkUrl)
            return $true
        }
        if ($it.FilePath -and (Test-Path -LiteralPath $it.FilePath)) {
            if ($it.Kind -eq "Photo") {
                try {
                    $dataObj = New-Object System.Windows.Forms.DataObject
                    $sc = New-Object System.Collections.Specialized.StringCollection
                    $sc.Add($it.FilePath) | Out-Null
                    $dataObj.SetFileDropList($sc)

                    $rawBytes = [System.IO.File]::ReadAllBytes($it.FilePath)
                    $ms = New-Object System.IO.MemoryStream(, $rawBytes)
                    $srcImg = [System.Drawing.Image]::FromStream($ms)
                    $cloneBmp = New-Object System.Drawing.Bitmap($srcImg)
                    $dataObj.SetImage($cloneBmp)
                    [System.Windows.Forms.Clipboard]::SetDataObject($dataObj, $true)
                    $srcImg.Dispose()
                    $ms.Dispose()
                    return $true
                } catch {}
            }
            $sc2 = New-Object System.Collections.Specialized.StringCollection
            $sc2.Add($it.FilePath) | Out-Null
            [System.Windows.Forms.Clipboard]::SetFileDropList($sc2)
            return $true
        }
        return $false
    }

    # Multi-item collection: prefer file drop list if files exist; otherwise joined text/links
    $paths = @($itemsToCopy | Where-Object { $_.FilePath -and (Test-Path -LiteralPath $_.FilePath) } | ForEach-Object { $_.FilePath })
    if ($paths.Count -eq 1) {
        $singleFileItem = @($itemsToCopy | Where-Object { $_.FilePath -and (Test-Path -LiteralPath $_.FilePath) })[0]
        return (Set-ClipboardSmart @($singleFileItem))
    }
    if ($paths.Count -gt 1) {
        $sc = New-Object System.Collections.Specialized.StringCollection
        foreach ($p in $paths) { $sc.Add($p) | Out-Null }
        [System.Windows.Forms.Clipboard]::SetFileDropList($sc)
        return $true
    }

    $lines = @($itemsToCopy | ForEach-Object {
        if ($_.TextContent) { $_.TextContent }
        elseif ($_.LinkUrl) { $_.LinkUrl }
        else { $_.FileName }
    })
    if ($lines.Count -gt 0) {
        [System.Windows.Forms.Clipboard]::SetText(($lines -join [Environment]::NewLine))
        return $true
    }
    return $false
}

function Flash-StatusSuccess([string]$msg) {
    if ($script:StatusLabel) {
        $script:StatusLabel.Text = $msg
        $script:StatusLabel.Foreground = New-Brush $pal.SuccessBg
    }
}

function Restore-StatusDefault {
    if ($script:StatusLabel) {
        $script:StatusLabel.Text = $T.StatusDone
        $script:StatusLabel.Foreground = New-Brush $pal.TextMuted
    }
}

function Flash-ButtonSuccess($btn, $txtBlock, [string]$successText, [string]$origText, [string]$origBgHex, [string]$origBorderHex, [string]$origTextHex) {
    if (-not $btn) { return }
    if ($btn.Tag -is [hashtable]) { $btn.Tag.Flashed = $true }
    $txtBlock.Text = $successText
    $btn.Background = New-Brush $pal.SuccessBg
    $btn.BorderBrush = New-Brush $pal.SuccessBorder
    $txtBlock.Foreground = New-Brush $pal.SuccessText
    $resetT = New-Object System.Windows.Threading.DispatcherTimer
    $resetT.Interval = [TimeSpan]::FromMilliseconds(1800)
    $resetT.Tag = @{ Btn = $btn; Txt = $txtBlock; OrigText = $origText; Bg = $origBgHex; Border = $origBorderHex; Fg = $origTextHex }
    $resetT.Add_Tick({
        param($s, $e)
        $s.Stop()
        $m = $s.Tag
        try {
            if ($m.Btn.Tag -is [hashtable]) { $m.Btn.Tag.Flashed = $false }
            $m.Txt.Text = $m.OrigText
            $m.Btn.Background = New-Brush $m.Bg
            $m.Btn.BorderBrush = New-Brush $m.Border
            $m.Txt.Foreground = New-Brush $m.Fg
            Restore-StatusDefault
        } catch {}
    })
    $resetT.Start()
}

function Invoke-SingleItemAction([hashtable]$item, [switch]$ForceCopy) {
    if ($ForceCopy -or $item.Kind -eq "Text") {
        if (Set-ClipboardSmart @($item)) {
            Flash-StatusSuccess $T.CopiedNote
        }
        return
    }
    if ($item.Kind -eq "Link" -and $item.LinkUrl) {
        try { Start-Process -FilePath $item.LinkUrl } catch {}
        Invoke-CloseBanner
        return
    }
    if ($item.FilePath -and (Test-Path -LiteralPath $item.FilePath)) {
        try { Start-Process -FilePath $item.FilePath } catch {}
        Invoke-CloseBanner
    }
}

# =========================================================================
# 4. Crisp XAML Card Shell (Sibling Shadow Backing -> Zero Blurry Text)
# =========================================================================
$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AeroDrop Notification"
        Width="428" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        TextOptions.TextRenderingMode="ClearType"
        RenderOptions.BitmapScalingMode="HighQuality">

    <Grid Name="RootGrid" Margin="20,16,20,24" FlowDirection="$flowDir">
        <Grid.RenderTransform>
            <TransformGroup>
                <ScaleTransform x:Name="CardScale" ScaleX="0.96" ScaleY="0.96" CenterX="194" CenterY="110"/>
                <TranslateTransform x:Name="CardSlide" X="24" Y="-6"/>
            </TransformGroup>
        </Grid.RenderTransform>

        <!-- Sibling Shadow Backing (text stays completely outside Blur/Effect pass) -->
        <Border Name="ShadowBacking" CornerRadius="22" Background="#01000000">
            <Border.Effect>
                <DropShadowEffect BlurRadius="28" ShadowDepth="8" Direction="270" Opacity="$($pal.ShadowOpacity)" Color="#000000"/>
            </Border.Effect>
        </Border>

        <!-- Main Liquid Glass Notification Card -->
        <Border Name="CardBorder" CornerRadius="22" BorderThickness="1" BorderBrush="$($pal.CardBorder)" ClipToBounds="True">
            <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="0.1,1">
                    <GradientStop Color="$($pal.CardTop)" Offset="0"/>
                    <GradientStop Color="$($pal.CardBot)" Offset="1"/>
                </LinearGradientBrush>
            </Border.Background>

            <Grid>
                <Border VerticalAlignment="Top" Height="1" Background="$($pal.RimTop)" Margin="18,0,18,0"/>

                <StackPanel Margin="18,15,18,15">
                    <!-- Row 1: Header (Icon at Start edge, Text Center, Close Button at End edge) -->
                    <DockPanel LastChildFill="True">
                        <!-- AirDrop Emblem (42x42) -->
                        <Border DockPanel.Dock="Left" Width="42" Height="42" CornerRadius="21"
                                VerticalAlignment="Center" Margin="0,0,12,0">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#2B9DFF" Offset="0"/>
                                    <GradientStop Color="#0066E8" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Canvas Width="42" Height="42">
                                <Path Stroke="#88FFFFFF" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      Data="M 10,24.5 A 12,12 0 1 1 32,24.5"/>
                                <Path Stroke="#CCFFFFFF" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      Data="M 13.5,24.5 A 8.2,8.2 0 1 1 28.5,24.5"/>
                                <Path Stroke="#FFFFFF" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      Data="M 16.8,24.5 A 4.6,4.6 0 1 1 25.2,24.5"/>
                                <Ellipse Width="4.2" Height="4.2" Fill="#FFFFFF" Canvas.Left="18.9" Canvas.Top="23.2"/>
                            </Canvas>
                        </Border>

                        <!-- Close Button -->
                        <Border Name="CloseBtn" DockPanel.Dock="Right" Width="26" Height="26" CornerRadius="13"
                                VerticalAlignment="Top" Background="Transparent" Cursor="Hand" Margin="8,0,0,0">
                            <Path Width="10" Height="10" Stretch="Uniform"
                                  Stroke="$($pal.CloseStroke)" StrokeThickness="1.8"
                                  StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                  Data="M 1,1 L 9,9 M 9,1 L 1,9"/>
                        </Border>

                        <!-- Meta + Headline + Subline -->
                        <StackPanel VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock Name="AppTitleText" FontFamily="Segoe UI" FontSize="12" FontWeight="SemiBold"
                                           Foreground="$($pal.TextPrimary)" Opacity="0.92"/>
                                <TextBlock Name="TimeSepText" Text="  •  " FontFamily="Segoe UI" FontSize="11.5"
                                           Foreground="$($pal.TextMuted)" Opacity="0.75"/>
                                <TextBlock Name="JustNowText" FontFamily="Segoe UI" FontSize="11.5" FontWeight="Medium"
                                           Foreground="$($pal.TextMuted)"/>
                            </StackPanel>
                            <TextBlock Name="HeadlineText" FontFamily="Segoe UI" FontSize="14.5" FontWeight="Bold"
                                       Foreground="$($pal.TextPrimary)" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                            <TextBlock Name="SublineText" FontFamily="Segoe UI" FontSize="11.5"
                                       Foreground="$($pal.TextMuted)" Margin="0,1,0,0" TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </DockPanel>

                    <!-- Row 2: Hero Interactive Visual Deck / Content Stage -->
                    <StackPanel Name="HeroHost" Margin="0,12,0,0"/>

                    <!-- Expandable Breakdown Pill (Shown for Multi-Item Collections) -->
                    <Border Name="BreakdownPill" Visibility="Collapsed" HorizontalAlignment="Center"
                            Margin="0,7,0,0" Padding="11,4" CornerRadius="11"
                            Background="$($pal.PillBg)" BorderBrush="$($pal.PillBorder)" BorderThickness="1"
                            Cursor="Hand">
                        <StackPanel Orientation="Horizontal">
                            <TextBlock Name="BreakdownChevron" Text="▾" FontSize="10" Foreground="$($pal.TextMuted)"
                                       VerticalAlignment="Center" Margin="0,0,5,0"/>
                            <TextBlock Name="BreakdownLabel" FontFamily="Segoe UI" FontSize="11.5" FontWeight="SemiBold"
                                       Foreground="$($pal.PillText)"/>
                        </StackPanel>
                    </Border>

                    <!-- Collapsible Scrollable Item Picker Drawer -->
                    <Border Name="DrawerHost" Visibility="Collapsed" Margin="0,8,0,0" Padding="6"
                            CornerRadius="12" Background="$($pal.SurfaceGlass)"
                            BorderBrush="$($pal.SurfaceBorder)" BorderThickness="1">
                        <ScrollViewer MaxHeight="138" VerticalScrollBarVisibility="Auto">
                            <StackPanel Name="DrawerList"/>
                        </ScrollViewer>
                    </Border>

                    <!-- Row 3: Status Row + Fluid Gradient Progress Bar -->
                    <DockPanel Margin="0,11,0,0" LastChildFill="False">
                        <TextBlock Name="StatusLabel" DockPanel.Dock="Left" FontFamily="Segoe UI" FontSize="11.5"
                                   FontWeight="Medium" Foreground="$($pal.TextMuted)"/>
                        <TextBlock Name="PercentLabel" DockPanel.Dock="Right" Text="100%" FontFamily="Segoe UI"
                                   FontSize="11.5" FontWeight="SemiBold" Foreground="$($pal.TextMuted)"/>
                    </DockPanel>

                    <Border Name="ProgressTrack" Height="5" CornerRadius="2.5" Margin="0,5,0,12"
                            Background="$($pal.TrackBg)" ClipToBounds="True" FlowDirection="LeftToRight">
                        <Border Name="ProgressFill" Height="5" CornerRadius="2.5" HorizontalAlignment="Left" Width="352">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="$($pal.TrackFillStart)" Offset="0"/>
                                    <GradientStop Color="$($pal.TrackFillEnd)" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                        </Border>
                    </Border>

                    <!-- Row 4: Pill Action Buttons (Copy | Save As... | Open) -->
                    <StackPanel Name="ActionRow" Orientation="Horizontal" HorizontalAlignment="Left"/>
                </StackPanel>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$window = [System.Windows.Markup.XamlReader]::Load($reader)

$rootGrid        = $window.FindName("RootGrid")
$cardScale       = $window.FindName("CardScale")
$cardSlide       = $window.FindName("CardSlide")
$closeBtn        = $window.FindName("CloseBtn")
$appTitleText    = $window.FindName("AppTitleText")
$justNowText     = $window.FindName("JustNowText")
$headlineTextEl  = $window.FindName("HeadlineText")
$sublineTextEl   = $window.FindName("SublineText")
$heroHost        = $window.FindName("HeroHost")
$breakdownPill   = $window.FindName("BreakdownPill")
$breakdownChev   = $window.FindName("BreakdownChevron")
$breakdownLabel  = $window.FindName("BreakdownLabel")
$drawerHost      = $window.FindName("DrawerHost")
$drawerList      = $window.FindName("DrawerList")
$script:StatusLabel = $window.FindName("StatusLabel")
$percentLabel    = $window.FindName("PercentLabel")
$progressTrack   = $window.FindName("ProgressTrack")
$progressFill    = $window.FindName("ProgressFill")
$actionRow       = $window.FindName("ActionRow")

$appTitleText.Text   = $Title
$justNowText.Text    = $T.JustNow
$headlineTextEl.Text = $headlineText
$sublineTextEl.Text  = if ($summaryText) { $summaryText } else { $Subtitle }
$script:StatusLabel.Text = $T.StatusDone

# Position card top-right inside WorkingArea
$workArea = [System.Windows.SystemParameters]::WorkArea
$window.Left = $workArea.Right - 434
$window.Top  = $workArea.Top + 14

# =========================================================================
# 5. Build Hero Visual Area (Interactive Fanned Deck OR Single Rich Card)
# =========================================================================
$script:deckCards = [System.Collections.Generic.List[object]]::new()
$script:drawerExpanded = $false
$script:isClosing = $false
$script:countdownTimer = $null
$script:progressAnim = $null
$script:countdownSecondsLeft = 15.0

function Invoke-CloseBanner {
    if ($script:isClosing) { return }
    $script:isClosing = $true
    try { if ($script:countdownTimer) { $script:countdownTimer.Stop() } } catch {}

    Invoke-EaseAnim $rootGrid ([System.Windows.UIElement]::OpacityProperty) 0.0 190
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::XProperty) 22.0 190
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::YProperty) -8.0 190

    $closeT = New-Object System.Windows.Threading.DispatcherTimer
    $closeT.Interval = [TimeSpan]::FromMilliseconds(205)
    $closeT.Add_Tick({
        param($s, $e)
        $s.Stop()
        try { $window.Close() } catch {}
    })
    $closeT.Start()
}

function Pause-AutoClose {
    try {
        if ($script:countdownTimer) { $script:countdownTimer.Stop() }
        if ($progressFill) {
            $curW = $progressFill.ActualWidth
            if ($curW -gt 0) {
                $progressFill.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $null)
                $progressFill.Width = $curW
            }
        }
    } catch {}
}

function Resume-AutoClose {
    if ($script:isClosing -or $script:drawerExpanded) { return }
    try {
        if ($script:countdownSecondsLeft -lt 2.0) { $script:countdownSecondsLeft = 2.5 }
        $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
        $anim.From = $progressFill.Width
        $anim.To = 0.0
        $anim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromSeconds($script:countdownSecondsLeft))
        $progressFill.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $anim)
        if ($script:countdownTimer) { $script:countdownTimer.Start() }
    } catch {}
}

function Build-FileTypeTile([string]$fileName, [string]$kind) {
    $ext = ([System.IO.Path]::GetExtension($fileName)).TrimStart('.').ToUpperInvariant()
    if (-not $ext) {
        $ext = switch ($kind) { "Video" { "VID" } "Photo" { "IMG" } "Text" { "TXT" } "Link" { "URL" } default { "FILE" } }
    }
    if ($ext.Length -gt 4) { $ext = $ext.Substring(0, 4) }

    $badgeHex = switch -regex ($ext) {
        "^(PDF)$"                 { "#EF4444"; break }
        "^(ZIP|RAR|7Z|TAR|GZ)$"   { "#F59E0B"; break }
        "^(DOC|DOCX|TXT|MD)$"     { "#3B82F6"; break }
        "^(XLS|XLSX|CSV)$"        { "#10B981"; break }
        "^(MP4|MOV|MKV|VID)$"     { "#8B5CF6"; break }
        "^(JPG|JPEG|PNG|HEIC)$"   { "#06B6D4"; break }
        default                   { "#0A84FF" }
    }

    $tile = New-Object System.Windows.Controls.Border
    $tile.Background = New-Brush $(if ($isLight) { "#EEF2F7" } else { "#2D313B" })
    $inner = New-Object System.Windows.Controls.StackPanel
    $inner.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $inner.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

    $pill = New-Object System.Windows.Controls.Border
    $pill.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $pill.Padding = [System.Windows.Thickness]::new(7, 2, 7, 2)
    $pill.Background = New-Brush $badgeHex
    $pill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center

    $pt = New-Object System.Windows.Controls.TextBlock
    $pt.Text = $ext
    $pt.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
    $pt.FontSize = 10.5
    $pt.FontWeight = [System.Windows.FontWeights]::Bold
    $pt.Foreground = [System.Windows.Media.Brushes]::White
    $pill.Child = $pt

    $fnLbl = New-Object System.Windows.Controls.TextBlock
    $fnLbl.Text = $fileName
    $fnLbl.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
    $fnLbl.FontSize = 9.5
    $fnLbl.Foreground = New-Brush $pal.TextMuted
    $fnLbl.MaxWidth = 72
    $fnLbl.Margin = [System.Windows.Thickness]::new(4, 4, 4, 0)
    $fnLbl.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $fnLbl.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $inner.Children.Add($pill) | Out-Null
    $inner.Children.Add($fnLbl) | Out-Null
    $tile.Child = $inner
    return $tile
}

function Add-PlayBadge($grid) {
    $circle = New-Object System.Windows.Controls.Border
    $circle.Width = 26; $circle.Height = 26
    $circle.CornerRadius = [System.Windows.CornerRadius]::new(13)
    $circle.Background = New-Brush $pal.VideoBadgeBg
    $circle.BorderBrush = New-Brush "#80FFFFFF"
    $circle.BorderThickness = [System.Windows.Thickness]::new(1)
    $circle.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $circle.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

    $tri = New-Object System.Windows.Shapes.Path
    $tri.Data = [System.Windows.Media.Geometry]::Parse("M 0,0 L 9,5.5 L 0,11 Z")
    $tri.Fill = [System.Windows.Media.Brushes]::White
    $tri.Margin = [System.Windows.Thickness]::new(2, 0, 0, 0)
    $tri.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $tri.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $circle.Child = $tri
    $grid.Children.Add($circle) | Out-Null
}

function Trigger-CardHover($cardObj, [bool]$entering) {
    $b = $cardObj.Border
    if ($entering) {
        [System.Windows.Controls.Panel]::SetZIndex($b, 90)
        Invoke-EaseAnim $cardObj.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.15 180
        Invoke-EaseAnim $cardObj.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.15 180
        Invoke-EaseAnim $cardObj.Rot   ([System.Windows.Media.RotateTransform]::AngleProperty) 0.0 180
        Invoke-EaseAnim $cardObj.Trans ([System.Windows.Media.TranslateTransform]::YProperty) ($cardObj.BaseY - 12.0) 180
        $b.BorderBrush = New-Brush $pal.DeckFrameHover
        $b.BorderThickness = [System.Windows.Thickness]::new(2.2)
        if ($cardObj.Item.Kind -eq "Text") {
            $script:StatusLabel.Text = ($T.CopyHint -f $cardObj.Item.FileName)
        } else {
            $script:StatusLabel.Text = ($T.OpenHint -f $cardObj.Item.FileName)
        }
        $script:StatusLabel.Foreground = New-Brush $pal.DeckFrameHover
    } else {
        [System.Windows.Controls.Panel]::SetZIndex($b, $cardObj.BaseZ)
        Invoke-EaseAnim $cardObj.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 210
        Invoke-EaseAnim $cardObj.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 210
        Invoke-EaseAnim $cardObj.Rot   ([System.Windows.Media.RotateTransform]::AngleProperty) $cardObj.BaseAngle 210
        Invoke-EaseAnim $cardObj.Trans ([System.Windows.Media.TranslateTransform]::YProperty) $cardObj.BaseY 210
        $b.BorderBrush = New-Brush $pal.DeckFrameBrush
        $b.BorderThickness = [System.Windows.Thickness]::new(1.8)
        Restore-StatusDefault
    }
}

# Build either Fanned Deck (Collection OR Visual + Floating Text/Link) OR Single Showcase
$deckCandidates = @($script:bannerItems | Where-Object { $_.Kind -in @("Photo", "Video", "File") } | Select-Object -First 4)
$floatingNote = if ($textItems.Count -gt 0) { $textItems[0] } elseif ($linkItems.Count -gt 0) { $linkItems[0] } else { $null }

if ($totalCount -gt 1 -and $deckCandidates.Count -ge 1) {
    # Multi-item Interactive Fanned Deck
    $stageHeight = if ($floatingNote) { 126 } else { 102 }
    $stageGrid = New-Object System.Windows.Controls.Grid
    $stageGrid.Height = $stageHeight
    $stageGrid.Width = 352
    $stageGrid.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
    $stageGrid.ClipToBounds = $false

    $nCards = $deckCandidates.Count
    $configs = switch ($nCards) {
        1 { @(@{ X = 0.0;   Y = -2.0; Angle = -2.0; Z = 10 }) }
        2 { @(@{ X = -34.0; Y = 4.0;  Angle = -7.0; Z = 10 }, @{ X = 34.0; Y = 0.0; Angle = 7.0; Z = 11 }) }
        3 { @(@{ X = -64.0; Y = 7.0;  Angle = -10.0; Z = 10 }, @{ X = 0.0; Y = -1.0; Angle = 0.0; Z = 12 }, @{ X = 64.0; Y = 7.0; Angle = 10.0; Z = 11 }) }
        default { @(
            @{ X = -92.0; Y = 9.0; Angle = -11.0; Z = 10 },
            @{ X = -31.0; Y = 1.0; Angle = -4.0;  Z = 11 },
            @{ X = 31.0;  Y = 1.0; Angle = 4.0;   Z = 12 },
            @{ X = 92.0;  Y = 9.0; Angle = 11.0;  Z = 13 }
        ) }
    }

    for ($i = 0; $i -lt $nCards; $i++) {
        $item = $deckCandidates[$i]
        $cfg = $configs[$i]

        $scaleT = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $rotT   = New-Object System.Windows.Media.RotateTransform($cfg.Angle)
        $transT = New-Object System.Windows.Media.TranslateTransform($cfg.X, ($cfg.Y - 6.0))
        $tg = New-Object System.Windows.Media.TransformGroup
        $tg.Children.Add($scaleT) | Out-Null
        $tg.Children.Add($rotT)   | Out-Null
        $tg.Children.Add($transT) | Out-Null

        $cardWrap = New-Object System.Windows.Controls.Border
        $cardWrap.Width = 86
        $cardWrap.Height = 68
        $cardWrap.CornerRadius = [System.Windows.CornerRadius]::new(11)
        $cardWrap.BorderThickness = [System.Windows.Thickness]::new(1.8)
        $cardWrap.BorderBrush = New-Brush $pal.DeckFrameBrush
        $cardWrap.Background = New-Brush $(if ($isLight) { "#F8FAFC" } else { "#2B2F37" })
        $cardWrap.Cursor = [System.Windows.Input.Cursors]::Hand
        $cardWrap.ToolTip = $item.FileName
        $cardWrap.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
        $cardWrap.RenderTransform = $tg
        $cardWrap.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $cardWrap.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        [System.Windows.Controls.Panel]::SetZIndex($cardWrap, $cfg.Z)

        $innerContent = New-Object System.Windows.Controls.Grid
        $imgSrc = $null
        if ($item.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $item.ThumbnailPath 260 }
        elseif ($item.Kind -eq "Photo" -and $item.FilePath) { $imgSrc = Load-SafeBitmapImage $item.FilePath 260 }

        if ($imgSrc) {
            $imgBorder = New-Object System.Windows.Controls.Border
            $imgBorder.CornerRadius = [System.Windows.CornerRadius]::new(9)
            $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
            $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $imgBorder.Background = $ib
            $innerContent.Children.Add($imgBorder) | Out-Null
        } else {
            $tile = Build-FileTypeTile $item.FileName $item.Kind
            $tile.CornerRadius = [System.Windows.CornerRadius]::new(9)
            $innerContent.Children.Add($tile) | Out-Null
        }
        if ($item.Kind -eq "Video") { Add-PlayBadge $innerContent }

        $cardWrap.Child = $innerContent
        $stageGrid.Children.Add($cardWrap) | Out-Null

        $cardMeta = @{
            Border = $cardWrap; Scale = $scaleT; Rot = $rotT; Trans = $transT
            BaseAngle = [double]$cfg.Angle; BaseY = [double]($cfg.Y - 6.0); BaseZ = [int]$cfg.Z
            Item = $item
        }
        $cardWrap.Tag = $cardMeta
        $script:deckCards.Add($cardMeta) | Out-Null

        $cardWrap.Add_MouseEnter({
            param($s, $e)
            Trigger-CardHover $s.Tag $true
        })
        $cardWrap.Add_MouseLeave({
            param($s, $e)
            Trigger-CardHover $s.Tag $false
        })
        $cardWrap.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag.Item
        })
    }

    # Floating frosted Text / Link snippet pill overlapping lower corner (just like mockup!)
    if ($floatingNote) {
        $bubbleScale = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $bubbleBtn = New-Object System.Windows.Controls.Border
        $bubbleBtn.MaxWidth = 228
        $bubbleBtn.Padding = [System.Windows.Thickness]::new(11, 7, 11, 7)
        $bubbleBtn.CornerRadius = [System.Windows.CornerRadius]::new(13)
        $bubbleBtn.Background = New-Brush $pal.BubbleBg
        $bubbleBtn.BorderBrush = New-Brush $pal.BubbleBorder
        $bubbleBtn.BorderThickness = [System.Windows.Thickness]::new(1)
        $bubbleBtn.Cursor = [System.Windows.Input.Cursors]::Hand
        $bubbleBtn.FlowDirection = $flowDir
        $bubbleBtn.HorizontalAlignment = if ($isHe) { [System.Windows.HorizontalAlignment]::Left } else { [System.Windows.HorizontalAlignment]::Left }
        $bubbleBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Bottom
        $bubbleBtn.Margin = [System.Windows.Thickness]::new(4, 0, 4, 2)
        $bubbleBtn.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
        $bubbleBtn.RenderTransform = $bubbleScale
        [System.Windows.Controls.Panel]::SetZIndex($bubbleBtn, 45)

        $bubbleStack = New-Object System.Windows.Controls.DockPanel
        $noteIcon = New-Object System.Windows.Controls.TextBlock
        $noteIcon.Text = if ($floatingNote.Kind -eq "Link") { "🔗" } else { "📝" }
        $noteIcon.FontSize = 11.5
        $noteIcon.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        $noteIcon.Margin = [System.Windows.Thickness]::new(0, 1, 6, 0)
        [System.Windows.Controls.DockPanel]::SetDock($noteIcon, [System.Windows.Controls.Dock]::Left)

        $rawSnippet = if ($floatingNote.TextContent) { $floatingNote.TextContent } else { $floatingNote.LinkUrl }
        $rawSnippet = ($rawSnippet -replace "\r?\n", " ").Trim()
        if ($rawSnippet.Length -gt 54) { $rawSnippet = $rawSnippet.Substring(0, 52) + "..." }
        $prefix = if ($floatingNote.Kind -eq "Link") { $T.LinkPrefix } else { $T.TextPrefix }

        $bubbleTxt = New-Object System.Windows.Controls.TextBlock
        $bubbleTxt.Text = if ($floatingNote.Kind -eq "Text") { "$prefix`"$rawSnippet`"" } else { "$prefix$rawSnippet" }
        $bubbleTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $bubbleTxt.FontSize = 11.2
        $bubbleTxt.FontWeight = [System.Windows.FontWeights]::Medium
        $bubbleTxt.Foreground = New-Brush $pal.TextPrimary
        $bubbleTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $bubbleTxt.MaxHeight = 34
        $bubbleTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis

        $bubbleStack.Children.Add($noteIcon) | Out-Null
        $bubbleStack.Children.Add($bubbleTxt) | Out-Null
        $bubbleBtn.Child = $bubbleStack
        $stageGrid.Children.Add($bubbleBtn) | Out-Null

        $bubbleBtn.Tag = @{ Item = $floatingNote; Scale = $bubbleScale; Txt = $bubbleTxt }
        $bubbleBtn.Add_MouseEnter({
            param($s, $e)
            $m = $s.Tag
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.04 170
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.04 170
            $s.BorderBrush = New-Brush $pal.DeckFrameHover
            $script:StatusLabel.Text = if ($m.Item.Kind -eq "Link") { $T.OpenLink } else { $T.TextCopied }
        })
        $bubbleBtn.Add_MouseLeave({
            param($s, $e)
            $m = $s.Tag
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 190
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 190
            $s.BorderBrush = New-Brush $pal.BubbleBorder
            Restore-StatusDefault
        })
        $bubbleBtn.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            if ($m.Item.Kind -eq "Text") {
                if (Set-ClipboardSmart @($m.Item)) {
                    $m.Txt.Text = $T.Copied
                    $s.BorderBrush = New-Brush $pal.SuccessBg
                    Flash-StatusSuccess $T.TextCopied
                }
            } else {
                Invoke-SingleItemAction $m.Item
            }
        })
    }

    $heroHost.Children.Add($stageGrid) | Out-Null

    # Show clickable summary pill for Multi-item drawer
    $breakdownPill.Visibility = [System.Windows.Visibility]::Visible
    $breakdownLabel.Text = if ($textItems.Count -gt 0 -and $photoItems.Count -gt 0) {
        ($breakdown -replace ", ", " • ")
    } else {
        $breakdown
    }
    $breakdownPill.ToolTip = $T.ExpandTip
} else {
    # Single Item Hero Card (Photo, Video, File, Text, or Link)
    $single = $script:bannerItems[0]

    if ($single.Kind -in @("Photo", "Video")) {
        $imgSrc = $null
        if ($single.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $single.ThumbnailPath 360 }
        elseif ($single.Kind -eq "Photo" -and $single.FilePath) { $imgSrc = Load-SafeBitmapImage $single.FilePath 360 }

        $mediaScale = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $mediaCard = New-Object System.Windows.Controls.Border
        $mediaCard.Height = 112
        $mediaCard.CornerRadius = [System.Windows.CornerRadius]::new(14)
        $mediaCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $mediaCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $mediaCard.Background = New-Brush $(if ($isLight) { "#E5EAF2" } else { "#14161A" })
        $mediaCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $mediaCard.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
        $mediaCard.RenderTransform = $mediaScale

        $mg = New-Object System.Windows.Controls.Grid
        if ($imgSrc) {
            $ibWrap = New-Object System.Windows.Controls.Border
            $ibWrap.CornerRadius = [System.Windows.CornerRadius]::new(12.5)
            $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
            $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $ibWrap.Background = $ib
            $mg.Children.Add($ibWrap) | Out-Null
        } else {
            $tile = Build-FileTypeTile $single.FileName $single.Kind
            $tile.CornerRadius = [System.Windows.CornerRadius]::new(12.5)
            $mg.Children.Add($tile) | Out-Null
        }
        if ($single.Kind -eq "Video") { Add-PlayBadge $mg }
        $mediaCard.Child = $mg

        $mediaCard.Tag = @{ Item = $single; Scale = $mediaScale }
        $mediaCard.Add_MouseEnter({
            param($s, $e)
            $m = $s.Tag
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.025 180
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.025 180
            $s.BorderBrush = New-Brush $pal.DeckFrameHover
        })
        $mediaCard.Add_MouseLeave({
            param($s, $e)
            $m = $s.Tag
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 200
            Invoke-EaseAnim $m.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 200
            $s.BorderBrush = New-Brush $pal.SurfaceBorder
        })
        $mediaCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag.Item
        })

        $heroHost.Children.Add($mediaCard) | Out-Null
    } elseif ($single.Kind -eq "Text" -or $single.Kind -eq "Link") {
        $textCard = New-Object System.Windows.Controls.Border
        $textCard.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
        $textCard.CornerRadius = [System.Windows.CornerRadius]::new(13)
        $textCard.Background = New-Brush $pal.SurfaceGlass
        $textCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $textCard.BorderThickness = [System.Windows.Thickness]::new(1)
        $textCard.Cursor = [System.Windows.Input.Cursors]::Hand

        $sv = New-Object System.Windows.Controls.ScrollViewer
        $sv.MaxHeight = 96
        $sv.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto

        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = if ($single.Kind -eq "Link") { $single.LinkUrl } else { $single.TextContent }
        $tb.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $tb.FontSize = 12.5
        $tb.Foreground = New-Brush $(if ($single.Kind -eq "Link") { $pal.CopyText } else { $pal.TextPrimary })
        $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $sv.Content = $tb
        $textCard.Child = $sv

        $textCard.Tag = $single
        $textCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag
        })

        $heroHost.Children.Add($textCard) | Out-Null
    } else {
        # Single non-media File (check for PDF thumbnail or render sleek File Card)
        $imgSrc = if ($single.ThumbnailPath) { Load-SafeBitmapImage $single.ThumbnailPath 340 } else { $null }
        $fileCard = New-Object System.Windows.Controls.Border
        $fileCard.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
        $fileCard.CornerRadius = [System.Windows.CornerRadius]::new(13)
        $fileCard.Background = New-Brush $pal.SurfaceGlass
        $fileCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $fileCard.BorderThickness = [System.Windows.Thickness]::new(1)
        $fileCard.Cursor = [System.Windows.Input.Cursors]::Hand

        $dp = New-Object System.Windows.Controls.DockPanel
        if ($imgSrc) {
            $thumbWrap = New-Object System.Windows.Controls.Border
            $thumbWrap.Width = 48; $thumbWrap.Height = 48
            $thumbWrap.CornerRadius = [System.Windows.CornerRadius]::new(8)
            $thumbWrap.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
            $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
            $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $thumbWrap.Background = $ib
            [System.Windows.Controls.DockPanel]::SetDock($thumbWrap, [System.Windows.Controls.Dock]::Left)
            $dp.Children.Add($thumbWrap) | Out-Null
        } else {
            $ext = ([System.IO.Path]::GetExtension($single.FileName)).TrimStart('.').ToUpperInvariant()
            if (-not $ext) { $ext = "FILE" }
            if ($ext.Length -gt 4) { $ext = $ext.Substring(0, 4) }
            $badge = New-Object System.Windows.Controls.Border
            $badge.Width = 44; $badge.Height = 44
            $badge.CornerRadius = [System.Windows.CornerRadius]::new(10)
            $badge.Background = New-Brush "#260A84FF"
            $badge.BorderBrush = New-Brush "#500A84FF"
            $badge.BorderThickness = [System.Windows.Thickness]::new(1)
            $badge.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
            $bt = New-Object System.Windows.Controls.TextBlock
            $bt.Text = $ext
            $bt.FontWeight = [System.Windows.FontWeights]::Bold
            $bt.FontSize = 11
            $bt.Foreground = New-Brush $pal.CopyText
            $bt.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
            $bt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $badge.Child = $bt
            [System.Windows.Controls.DockPanel]::SetDock($badge, [System.Windows.Controls.Dock]::Left)
            $dp.Children.Add($badge) | Out-Null
        }

        $infoSp = New-Object System.Windows.Controls.StackPanel
        $infoSp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $fnTb = New-Object System.Windows.Controls.TextBlock
        $fnTb.Text = $single.FileName
        $fnTb.FontSize = 13; $fnTb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $fnTb.Foreground = New-Brush $pal.TextPrimary
        $fnTb.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $szTb = New-Object System.Windows.Controls.TextBlock
        $szTb.Text = Format-ByteSize $single.SizeBytes
        $szTb.FontSize = 11; $szTb.Foreground = New-Brush $pal.TextMuted
        $infoSp.Children.Add($fnTb) | Out-Null
        if ($szTb.Text) { $infoSp.Children.Add($szTb) | Out-Null }
        $dp.Children.Add($infoSp) | Out-Null
        $fileCard.Child = $dp

        $fileCard.Tag = $single
        $fileCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag
        })

        $heroHost.Children.Add($fileCard) | Out-Null
    }
}

# =========================================================================
# 6. Populate Collapsible Drawer Rows for All Items (Multi-Item Drop)
# =========================================================================
if ($totalCount -gt 1) {
    foreach ($rowItem in $script:bannerItems) {
        $rBorder = New-Object System.Windows.Controls.Border
        $rBorder.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $rBorder.Padding = [System.Windows.Thickness]::new(7, 5, 7, 5)
        $rBorder.Margin = [System.Windows.Thickness]::new(0, 1.5, 0, 1.5)
        $rBorder.Background = [System.Windows.Media.Brushes]::Transparent

        $rDock = New-Object System.Windows.Controls.DockPanel

        # Mini thumbnail or badge
        $rThumb = New-Object System.Windows.Controls.Border
        $rThumb.Width = 26; $rThumb.Height = 26
        $rThumb.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $rThumb.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
        $thumbBmp = if ($rowItem.ThumbnailPath) { Load-SafeBitmapImage $rowItem.ThumbnailPath 80 }
                    elseif ($rowItem.Kind -eq "Photo" -and $rowItem.FilePath) { Load-SafeBitmapImage $rowItem.FilePath 80 }
                    else { $null }
        if ($thumbBmp) {
            $rib = New-Object System.Windows.Media.ImageBrush($thumbBmp)
            $rib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $rThumb.Background = $rib
        } else {
            $rThumb.Background = New-Brush $pal.CopyBg
            $rt = New-Object System.Windows.Controls.TextBlock
            $rt.Text = switch ($rowItem.Kind) { "Text" { "📝" } "Link" { "🔗" } "Video" { "▶" } default { "📄" } }
            $rt.FontSize = 11
            $rt.Foreground = New-Brush $pal.CopyText
            $rt.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
            $rt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $rThumb.Child = $rt
        }
        [System.Windows.Controls.DockPanel]::SetDock($rThumb, [System.Windows.Controls.Dock]::Left)
        $rDock.Children.Add($rThumb) | Out-Null

        # Right side mini Copy + Open buttons
        $rActions = New-Object System.Windows.Controls.StackPanel
        $rActions.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        [System.Windows.Controls.DockPanel]::SetDock($rActions, [System.Windows.Controls.Dock]::Right)

        $miniCopyBtn = New-Object System.Windows.Controls.Border
        $miniCopyBtn.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $miniCopyBtn.Padding = [System.Windows.Thickness]::new(7, 3, 7, 3)
        $miniCopyBtn.Background = New-Brush $pal.CopyBg
        $miniCopyBtn.BorderBrush = New-Brush $pal.CopyBorder
        $miniCopyBtn.BorderThickness = [System.Windows.Thickness]::new(1)
        $miniCopyBtn.Cursor = [System.Windows.Input.Cursors]::Hand
        $miniCopyTxt = New-Object System.Windows.Controls.TextBlock
        $miniCopyTxt.Text = $T.RowCopy; $miniCopyTxt.FontSize = 10.5
        $miniCopyTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $miniCopyTxt.Foreground = New-Brush $pal.CopyText
        $miniCopyBtn.Child = $miniCopyTxt
        $miniCopyBtn.Tag = @{ Item = $rowItem; Txt = $miniCopyTxt }
        $miniCopyBtn.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            if (Set-ClipboardSmart @($m.Item)) {
                Flash-ButtonSuccess $s $m.Txt $T.Copied $T.RowCopy $pal.CopyBg $pal.CopyBorder $pal.CopyText
                Flash-StatusSuccess $T.CopiedNote
            }
        })
        $rActions.Children.Add($miniCopyBtn) | Out-Null

        if ($rowItem.Kind -ne "Text") {
            $miniOpenBtn = New-Object System.Windows.Controls.Border
            $miniOpenBtn.CornerRadius = [System.Windows.CornerRadius]::new(6)
            $miniOpenBtn.Padding = [System.Windows.Thickness]::new(7, 3, 7, 3)
            $miniOpenBtn.Margin = [System.Windows.Thickness]::new(5, 0, 0, 0)
            $miniOpenBtn.Background = New-Brush $pal.PillBg
            $miniOpenBtn.Cursor = [System.Windows.Input.Cursors]::Hand
            $miniOpenTxt = New-Object System.Windows.Controls.TextBlock
            $miniOpenTxt.Text = $T.RowOpen; $miniOpenTxt.FontSize = 10.5
            $miniOpenTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
            $miniOpenTxt.Foreground = New-Brush $pal.TextPrimary
            $miniOpenBtn.Child = $miniOpenTxt
            $miniOpenBtn.Tag = $rowItem
            $miniOpenBtn.Add_MouseLeftButtonUp({
                param($s, $e)
                $e.Handled = $true
                Invoke-SingleItemAction $s.Tag
            })
            $rActions.Children.Add($miniOpenBtn) | Out-Null
        }
        $rDock.Children.Add($rActions) | Out-Null

        # Title + Sub
        $rInfo = New-Object System.Windows.Controls.StackPanel
        $rInfo.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $rName = New-Object System.Windows.Controls.TextBlock
        $disp = if ($rowItem.Kind -eq "Text") { ($rowItem.TextContent -replace "\r?\n", " ").Trim() } else { $rowItem.FileName }
        $rName.Text = $disp
        $rName.FontSize = 11.5; $rName.FontWeight = [System.Windows.FontWeights]::SemiBold
        $rName.Foreground = New-Brush $pal.TextPrimary
        $rName.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $rInfo.Children.Add($rName) | Out-Null

        $subMeta = if ($rowItem.Kind -eq "Text") { $T.ExtText }
                   elseif ($rowItem.Kind -eq "Link") { $T.ExtLink }
                   else { Format-ByteSize $rowItem.SizeBytes }
        if ($subMeta) {
            $rSub = New-Object System.Windows.Controls.TextBlock
            $rSub.Text = $subMeta; $rSub.FontSize = 10; $rSub.Foreground = New-Brush $pal.TextMuted
            $rInfo.Children.Add($rSub) | Out-Null
        }
        $rDock.Children.Add($rInfo) | Out-Null
        $rBorder.Child = $rDock

        $rBorder.Add_MouseEnter({ param($s, $e) $s.Background = New-Brush $pal.SurfaceItemBg })
        $rBorder.Add_MouseLeave({ param($s, $e) $s.Background = [System.Windows.Media.Brushes]::Transparent })

        $drawerList.Children.Add($rBorder) | Out-Null
    }

    $breakdownPill.Add_MouseEnter({ $breakdownPill.Background = New-Brush $pal.PillHover })
    $breakdownPill.Add_MouseLeave({ $breakdownPill.Background = New-Brush $pal.PillBg })
    $breakdownPill.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true
        $script:drawerExpanded = -not $script:drawerExpanded
        if ($script:drawerExpanded) {
            $drawerHost.Visibility = [System.Windows.Visibility]::Visible
            $breakdownChev.Text = "▴"
            Pause-AutoClose
        } else {
            $drawerHost.Visibility = [System.Windows.Visibility]::Collapsed
            $breakdownChev.Text = "▾"
        }
    })
}

# =========================================================================
# 7. Action Pill Buttons (Copy + Save As... + Open / Open All)
# =========================================================================
function New-ActionPill([string]$text, [string]$bgHex, [string]$hoverHex, [string]$borderHex, [string]$fgHex, [bool]$hasMargin = $true) {
    $btn = New-Object System.Windows.Controls.Border
    $btn.Height = 32
    $btn.Padding = [System.Windows.Thickness]::new(14, 0, 14, 0)
    $btn.CornerRadius = [System.Windows.CornerRadius]::new(12)
    $btn.Background = New-Brush $bgHex
    $btn.BorderBrush = New-Brush $borderHex
    $btn.BorderThickness = [System.Windows.Thickness]::new(1)
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand
    if ($hasMargin) { $btn.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0) }

    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $text
    $tb.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
    $tb.FontSize = 12
    $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
    $tb.Foreground = New-Brush $fgHex
    $tb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $btn.Child = $tb

    $btn.Tag = @{ Bg = $bgHex; Hover = $hoverHex; Flashed = $false }
    $btn.Add_MouseEnter({
        param($s, $e)
        if (-not $s.Tag.Flashed) { $s.Background = New-Brush $s.Tag.Hover }
    })
    $btn.Add_MouseLeave({
        param($s, $e)
        if (-not $s.Tag.Flashed) { $s.Background = New-Brush $s.Tag.Bg }
    })

    return @{ Border = $btn; Text = $tb; Bg = $bgHex; BorderHex = $borderHex; Fg = $fgHex }
}

$actionRow.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right

# Copy Button (Always present for Text, Link, Photo, Video, File & Collections)
$copyMeta = New-ActionPill $T.Copy $pal.CopyBg $pal.CopyHover $pal.CopyBorder $pal.CopyText ($diskFiles.Count -gt 0 -or $linkItems.Count -gt 0)
$script:CopyBtnMeta = $copyMeta
$copyMeta.Border.Add_MouseLeftButtonUp({
    param($s, $e)
    $e.Handled = $true
    if (Set-ClipboardSmart $script:bannerItems.ToArray()) {
        Flash-ButtonSuccess $copyMeta.Border $copyMeta.Text $T.Copied $T.Copy $pal.CopyBg $pal.CopyBorder $pal.CopyText
        Flash-StatusSuccess $T.CopiedNote
    }
})
$actionRow.Children.Add($copyMeta.Border) | Out-Null

# Save As... Button (Visible when >=1 disk file exists)
if ($diskFiles.Count -gt 0) {
    $saveMeta = New-ActionPill $T.SaveAs $pal.SaveBg $pal.SaveHover $pal.SaveBorder $pal.SaveText $true
    $saveMeta.Border.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true
        Pause-AutoClose
        $topForm = New-Object System.Windows.Forms.Form
        $topForm.TopMost = $true
        try {
            if ($diskFiles.Count -eq 1) {
                $targetFile = $diskFiles[0].FilePath
                $sfd = New-Object System.Windows.Forms.SaveFileDialog
                $sfd.FileName = [System.IO.Path]::GetFileName($targetFile)
                $sfd.InitialDirectory = [System.IO.Path]::GetDirectoryName($targetFile)
                $sfd.Filter = $T.AllFiles
                if ($sfd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    Copy-Item -LiteralPath $targetFile -Destination $sfd.FileName -Force
                    Flash-ButtonSuccess $saveMeta.Border $saveMeta.Text $T.Saved $T.SaveAs $pal.SaveBg $pal.SaveBorder $pal.SaveText
                }
            } else {
                $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
                $fbd.Description = $T.ChooseFolder
                if ($fbd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    foreach ($df in $diskFiles) {
                        $dest = Join-Path $fbd.SelectedPath ([System.IO.Path]::GetFileName($df.FilePath))
                        Copy-Item -LiteralPath $df.FilePath -Destination $dest -Force
                    }
                    Flash-ButtonSuccess $saveMeta.Border $saveMeta.Text $T.Saved $T.SaveAs $pal.SaveBg $pal.SaveBorder $pal.SaveText
                }
            }
        } catch {}
        $topForm.Dispose()
    })
    $actionRow.Children.Add($saveMeta.Border) | Out-Null
}

# Primary Open / Open All / Open Link Button
if ($diskFiles.Count -gt 0 -or $linkItems.Count -gt 0) {
    $openLabel = if ($diskFiles.Count -gt 1) {
        $T.OpenAll
    } elseif ($diskFiles.Count -eq 1) {
        $T.Open
    } else {
        $T.OpenLink
    }
    $openMeta = New-ActionPill $openLabel $pal.OpenBg $pal.OpenHover $pal.OpenBg $pal.OpenText $false
    $openMeta.Border.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true
        if ($diskFiles.Count -gt 1) {
            $firstDir = [System.IO.Path]::GetDirectoryName($diskFiles[0].FilePath)
            if (Test-Path -LiteralPath $firstDir) {
                Start-Process -FilePath "explorer.exe" -ArgumentList "/select,`"$($diskFiles[0].FilePath)`""
            }
        } elseif ($diskFiles.Count -eq 1) {
            Start-Process -FilePath $diskFiles[0].FilePath
        } elseif ($linkItems.Count -gt 0) {
            Start-Process -FilePath $linkItems[0].LinkUrl
        }
        Invoke-CloseBanner
    })
    $actionRow.Children.Add($openMeta.Border) | Out-Null
}

# =========================================================================
# 8. Close Button, Window Hover Pause, Loaded Entrance & Timer Setup
# =========================================================================
$closeBtn.Add_MouseEnter({ $closeBtn.Background = New-Brush $pal.CloseHover })
$closeBtn.Add_MouseLeave({ $closeBtn.Background = [System.Windows.Media.Brushes]::Transparent })
$closeBtn.Add_MouseLeftButtonUp({
    param($s, $e)
    $e.Handled = $true
    Invoke-CloseBanner
})

$window.Add_MouseEnter({ Pause-AutoClose })
$window.Add_MouseLeave({ Resume-AutoClose })

$window.Add_Loaded({
    if (-not $NoSound) {
        try {
            $soundPath = "C:\Windows\Media\Windows Proximity Notification.wav"
            if (-not (Test-Path $soundPath)) { $soundPath = "C:\Windows\Media\Windows Notify Messaging.wav" }
            if (Test-Path $soundPath) {
                $player = New-Object System.Media.SoundPlayer($soundPath)
                $player.Play()
            }
        } catch {}
    }

    # Entrance animation (smooth Apple CubicEaseOut, zero bounce / zero scale(0))
    $rootGrid.Opacity = 0.0
    Invoke-EaseAnim $rootGrid ([System.Windows.UIElement]::OpacityProperty) 1.0 240
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 260
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::XProperty) 0.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::YProperty) 0.0 260

    # Sync track width cleanly before starting countdown bar
    $trackActual = if ($progressTrack) { $progressTrack.ActualWidth } else { 0 }
    if ($trackActual -le 100) { $trackActual = 352.0 }
    $progressFill.Width = $trackActual

    $script:countdownTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:countdownTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:countdownTimer.Add_Tick({
        $script:countdownSecondsLeft -= 0.25
        if ($script:countdownSecondsLeft -le 0) {
            Invoke-CloseBanner
        }
    })
    Resume-AutoClose
})

$window.Add_Closed({
    foreach ($tp in $script:tempThumbs) {
        if ($tp -and (Test-Path -LiteralPath $tp)) {
            Remove-Item -LiteralPath $tp -Force -ErrorAction SilentlyContinue
        }
    }
})

[void]$window.ShowDialog()
