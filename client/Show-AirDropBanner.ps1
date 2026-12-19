# =========================================================================
# AeroDrop / AirDrop Visual Desktop Notification Card (Show-AirDropBanner.ps1)
# Frosted Halo Minimal — Apple Liquid Glass with live backdrop refraction,
# 2.5D interactive cards, right-click copy, and pure text extraction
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
# 1. Payload Ingestion, Text-File Extraction & Item Normalization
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

function Read-SafeTextContent([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $fi = Get-Item -LiteralPath $path
        if ($fi.Length -le 0) { return "" }
        if ($fi.Length -gt 2097152) { return $null }
        $bytes = [System.IO.File]::ReadAllBytes($path)
        $hasBom16 = ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF)))
        if (-not $hasBom16) {
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -eq 0) { return $null }
            }
        }
        $sr = New-Object System.IO.StreamReader($path, [System.Text.Encoding]::UTF8, $true)
        $txt = $sr.ReadToEnd()
        $sr.Close()
        if ($txt.Contains([char]0xFFFD)) {
            $txt1255 = [System.Text.Encoding]::GetEncoding(1255).GetString($bytes)
            if (-not $txt1255.Contains([char]0xFFFD)) { return $txt1255 }
        }
        return $txt
    } catch {
        return $null
    }
}

function Resolve-ItemKind([string]$path, [string]$hintKind, [string]$txtContent) {
    if ($hintKind -in @("Photo", "Video", "Link", "Text")) { return $hintKind }
    $ext = ([System.IO.Path]::GetExtension($path)).ToLowerInvariant()
    if ($ext -match "^\.(jpg|jpeg|png|bmp|gif|webp|heic|tif|tiff)$") { return "Photo" }
    if ($ext -match "^\.(mp4|mov|m4v|mkv|webm|avi|wmv)$") { return "Video" }
    if ($ext -match "^\.(txt|text)$" -or $txtContent) { return "Text" }
    return "File"
}

function New-NormalizedItem([hashtable]$raw) {
    $fPath = if ($raw.FilePath) { [string]$raw.FilePath } else { "" }
    $tPath = if ($raw.ThumbnailPath) { [string]$raw.ThumbnailPath } else { "" }
    if ($tPath) { $script:tempThumbs.Add($tPath) | Out-Null }

    $txtVal = if ($raw.TextContent) { [string]$raw.TextContent } else { "" }
    $lnkVal = if ($raw.LinkUrl) { [string]$raw.LinkUrl } else { "" }
    $kind   = Resolve-ItemKind $fPath ([string]$raw.Kind) $txtVal

    if ($kind -eq "Text" -and -not $txtVal -and $fPath -and (Test-Path -LiteralPath $fPath)) {
        $extTxt = Read-SafeTextContent $fPath
        if ($null -ne $extTxt) { $txtVal = $extTxt }
    } elseif ($kind -eq "File" -and $fPath -and (([System.IO.Path]::GetExtension($fPath)).ToLowerInvariant() -match "^\.(txt|text)$")) {
        $extTxt = Read-SafeTextContent $fPath
        if ($null -ne $extTxt -and $extTxt.Length -gt 0) {
            $txtVal = $extTxt
            $kind = "Text"
        }
    }

    $fName = if ($raw.FileName) {
        [string]$raw.FileName
    } elseif ($fPath) {
        [System.IO.Path]::GetFileName($fPath)
    } elseif ($lnkVal) {
        $lnkVal
    } elseif ($txtVal) {
        $txtVal
    } else {
        $FileName
    }

    $sz = 0L
    if ($null -ne $raw.SizeBytes -and [long]$raw.SizeBytes -gt 0) {
        try { $sz = [long]$raw.SizeBytes } catch {}
    } elseif ($fPath -and (Test-Path -LiteralPath $fPath)) {
        try { $sz = (Get-Item -LiteralPath $fPath).Length } catch {}
    }

    return @{
        Kind          = $kind
        FileName      = $fName
        FilePath      = $fPath
        ThumbnailPath = $tPath
        LinkUrl       = $lnkVal
        TextContent   = $txtVal
        Subtitle      = if ($raw.Subtitle) { [string]$raw.Subtitle } else { $Subtitle }
        SizeBytes     = $sz
    }
}

$script:bannerItems = [System.Collections.Generic.List[hashtable]]::new()

if ($payloadObj -and $null -ne $payloadObj.Items) {
    foreach ($it in @($payloadObj.Items)) {
        if (-not $it) { continue }
        $norm = New-NormalizedItem @{
            Kind          = [string]$it.Kind
            FileName      = [string]$it.FileName
            FilePath      = [string]$it.FilePath
            ThumbnailPath = [string]$it.ThumbnailPath
            LinkUrl       = [string]$it.LinkUrl
            TextContent   = [string]$it.TextContent
            Subtitle      = [string]$it.Subtitle
            SizeBytes     = $it.SizeBytes
        }
        $script:bannerItems.Add($norm) | Out-Null
    }
}

if ($script:bannerItems.Count -eq 0) {
    if ($ActionType -eq "Link" -or $LinkUrl) {
        $u = if ($LinkUrl) { $LinkUrl } else { $FileName }
        $script:bannerItems.Add((New-NormalizedItem @{ Kind = "Link"; FileName = $u; LinkUrl = $u; Subtitle = $Subtitle })) | Out-Null
    } elseif ($ActionType -eq "Text" -or $TextContent) {
        $t = if ($TextContent) { $TextContent } else { $FileName }
        $script:bannerItems.Add((New-NormalizedItem @{ Kind = "Text"; FileName = $t; TextContent = $t; Subtitle = $Subtitle })) | Out-Null
    } elseif ($BatchPaths) {
        $idx = 0
        foreach ($bp in ($BatchPaths -split '\|')) {
            $p = $bp.Trim()
            if (-not $p) { continue }
            $thumb = if ($idx -eq 0) { $ThumbnailPath } else { "" }
            $script:bannerItems.Add((New-NormalizedItem @{ FilePath = $p; ThumbnailPath = $thumb; Subtitle = $Subtitle })) | Out-Null
            $idx++
        }
    } else {
        $script:bannerItems.Add((New-NormalizedItem @{
            Kind = $ActionType; FileName = $FileName; FilePath = $FilePath
            ThumbnailPath = $ThumbnailPath; Subtitle = $Subtitle
        })) | Out-Null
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
# 2. Language, Localization & Adaptive Frosted Halo Theme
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
        TintTop         = "#AEFFFFFF"
        TintBot         = "#B8EBF0F7"
        FallbackTop     = "#EAF4F7FB"
        FallbackBot     = "#ECE5ECF5"
        RimTop          = "#E0FFFFFF"
        RimMid          = "#50FFFFFF"
        RimBot          = "#90FFFFFF"
        ShadowOpacity   = "0.22"
        TextPrimary     = "#0F172A"
        TextMuted       = "#475569"
        TextFaint       = "#64748B"
        CloseBg         = "#20000000"
        CloseHover      = "#38000000"
        CloseStroke     = "#1E293B"
        SurfaceGlass    = "#70FFFFFF"
        SurfaceBorder   = "#55FFFFFF"
        SurfaceItemBg   = "#88FFFFFF"
        DeckFrameBrush  = "#FFFFFFFF"
        DeckFrameHover  = "#007AFF"
        PillBg          = "#62FFFFFF"
        PillHover       = "#88FFFFFF"
        PillBorder      = "#75FFFFFF"
        PillText        = "#0F172A"
        CopyBg          = "#78FFFFFF"
        CopyHover       = "#A8FFFFFF"
        CopyBorder      = "#88FFFFFF"
        CopyText        = "#0F172A"
        OrbActionBg     = "#0F172A"
        OrbActionHover  = "#1E293B"
        OrbActionFg     = "#FFFFFF"
        SuccessBg       = "#16A34A"
        SuccessBorder   = "#15803D"
        SuccessText     = "#FFFFFF"
        TrackBg         = "#28000000"
        TrackFill       = "#0F172A"
        VideoBadgeBg    = "#AA000000"
        TextCardBgTop   = "#FFFFFF"
        TextCardBgBot   = "#F1F5F9"
        AccentBlue      = "#007AFF"
    }
} else {
    $pal = @{
        TintTop         = "#8A1D212B"
        TintBot         = "#9C0E1117"
        FallbackTop     = "#EB222630"
        FallbackBot     = "#F0111319"
        RimTop          = "#B8FFFFFF"
        RimMid          = "#28FFFFFF"
        RimBot          = "#55FFFFFF"
        ShadowOpacity   = "0.56"
        TextPrimary     = "#F8FAFC"
        TextMuted       = "#CBD5E1"
        TextFaint       = "#94A3B8"
        CloseBg         = "#1CFFFFFF"
        CloseHover      = "#34FFFFFF"
        CloseStroke     = "#E2E8F0"
        SurfaceGlass    = "#22FFFFFF"
        SurfaceBorder   = "#34FFFFFF"
        SurfaceItemBg   = "#20FFFFFF"
        DeckFrameBrush  = "#D8FFFFFF"
        DeckFrameHover  = "#FFFFFF"
        PillBg          = "#20FFFFFF"
        PillHover       = "#34FFFFFF"
        PillBorder      = "#36FFFFFF"
        PillText        = "#F8FAFC"
        CopyBg          = "#24FFFFFF"
        CopyHover       = "#38FFFFFF"
        CopyBorder      = "#42FFFFFF"
        CopyText        = "#FFFFFF"
        OrbActionBg     = "#FFFFFF"
        OrbActionHover  = "#E2E8F0"
        OrbActionFg     = "#0F172A"
        SuccessBg       = "#22C55E"
        SuccessBorder   = "#4ADE80"
        SuccessText     = "#FFFFFF"
        TrackBg         = "#30FFFFFF"
        TrackFill       = "#FFFFFF"
        VideoBadgeBg    = "#99000000"
        TextCardBgTop   = "#262B35"
        TextCardBgBot   = "#161920"
        AccentBlue      = "#38BDF8"
    }
}

$T = if ($isHe) {
    @{
        MetaHeader   = "AIRDROP • הרגע"
        StatusDone   = "התקבל • קליק ימני להעתקה"
        CopiedNote   = "הועתק ללוח ✓"
        TextCopied   = "הטקסט עצמו הועתק ✓"
        HoverItem    = "שמאלי: פתח • ימני: העתק — {0}"
        HoverText    = "שמאלי או ימני: העתק טקסט — {0}"
        HoverLink    = "שמאלי: פתח קישור • ימני: העתק — {0}"
        RightClickHint = "קליק ימני להעתקה ללוח"
        OpenTip      = "פתח"
        OpenAllTip   = "פתח הכל"
        OpenLinkTip  = "פתח קישור"
        Copy         = "העתק"
        CopyText     = "העתק טקסט"
        Copied       = "הועתק ✓"
        SaveAs       = "שמור בשם"
        Saved        = "נשמר ✓"
        HeaderPhoto  = "תמונה חדשה"
        HeaderVideo  = "סרטון חדש"
        HeaderFile   = "קובץ חדש"
        HeaderText   = "הודעת טקסט"
        HeaderLink   = "קישור חדש"
        HeaderColl   = "אוסף חדש • {0} פריטים"
        ExpandTip    = "הצג כל הפריטים"
        RowOpen      = "פתח"
        RowCopy      = "העתק"
        ChooseFolder = "בחר תיקייה לשמירת כל הקבצים"
        AllFiles     = "כל הקבצים (*.*)|*.*"
        ExtText      = "טקסט"
        ExtLink      = "קישור"
    }
} else {
    @{
        MetaHeader   = "AIRDROP · JUST NOW"
        StatusDone   = "Received · Right-click to copy"
        CopiedNote   = "Copied to clipboard ✓"
        TextCopied   = "Text content copied ✓"
        HoverItem    = "Click: Open · Right-click: Copy — {0}"
        HoverText    = "Click or Right-click: Copy text — {0}"
        HoverLink    = "Click: Open URL · Right-click: Copy — {0}"
        RightClickHint = "Right-click to copy"
        OpenTip      = "Open"
        OpenAllTip   = "Open All"
        OpenLinkTip  = "Open Link"
        Copy         = "Copy"
        CopyText     = "Copy Text"
        Copied       = "Copied ✓"
        SaveAs       = "Save As"
        Saved        = "Saved ✓"
        HeaderPhoto  = "New Photo"
        HeaderVideo  = "New Video"
        HeaderFile   = "New File"
        HeaderText   = "Text Message"
        HeaderLink   = "Shared Link"
        HeaderColl   = "New Collection · {0} items"
        ExpandTip    = "View all items"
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
        if ($textItems.Count -eq 1)       { $parts.Add("טקסט 1") | Out-Null }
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
    return ($parts -join " · ")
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
        $summaryText = if ($single.FilePath) { "$($single.FileName) · $Subtitle" } else { $Subtitle }
    }
}

# =========================================================================
# 3. Helpers (Brushes, Animations, Live Desktop Refraction, Clipboard)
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

function Capture-DesktopRegionBitmapSource([int]$x, [int]$y, [int]$w, [int]$h) {
    try {
        if ($w -le 0 -or $h -le 0) { return $null }
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($x, $y, 0, 0, [System.Drawing.Size]::new($w, $h), [System.Drawing.CopyPixelOperation]::SourceCopy)
        $g.Dispose()

        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $ms.Position = 0

        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit()
        $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bi.StreamSource = $ms
        $bi.EndInit()
        $bi.Freeze()
        $ms.Dispose()
        return $bi
    } catch {
        return $null
    }
}

function Invoke-EaseAnim($target, $dp, [double]$toVal, [int]$ms = 220) {
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
    $anim.To = $toVal
    $anim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms))
    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
    $anim.EasingFunction = $ease
    $target.BeginAnimation($dp, $anim)
}

function Resolve-ItemTextString([hashtable]$it) {
    if ($it.TextContent) { return [string]$it.TextContent }
    if ($it.FilePath -and (Test-Path -LiteralPath $it.FilePath)) {
        $readTxt = Read-SafeTextContent $it.FilePath
        if ($null -ne $readTxt) { return $readTxt }
    }
    return [string]$it.FileName
}

function Set-ClipboardSmart([hashtable[]]$itemsToCopy) {
    if (-not $itemsToCopy -or $itemsToCopy.Count -eq 0) { return $false }

    if ($itemsToCopy.Count -eq 1) {
        $it = $itemsToCopy[0]
        if ($it.Kind -eq "Text") {
            $txtToCopy = Resolve-ItemTextString $it
            if ($null -ne $txtToCopy -and $txtToCopy.Length -gt 0) {
                [System.Windows.Forms.Clipboard]::SetText($txtToCopy)
                return $true
            }
            return $false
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

    $nonTextFileItems = @($itemsToCopy | Where-Object { $_.Kind -ne "Text" -and $_.FilePath -and (Test-Path -LiteralPath $_.FilePath) })
    if ($nonTextFileItems.Count -eq 1) {
        return (Set-ClipboardSmart @($nonTextFileItems[0]))
    }
    if ($nonTextFileItems.Count -gt 1) {
        $sc = New-Object System.Collections.Specialized.StringCollection
        foreach ($fi in $nonTextFileItems) { $sc.Add($fi.FilePath) | Out-Null }
        [System.Windows.Forms.Clipboard]::SetFileDropList($sc)
        return $true
    }

    $lines = @($itemsToCopy | ForEach-Object {
        if ($_.Kind -eq "Text") { Resolve-ItemTextString $_ }
        elseif ($_.LinkUrl) { $_.LinkUrl }
        else { $_.FileName }
    } | Where-Object { $_ })
    if ($lines.Count -gt 0) {
        [System.Windows.Forms.Clipboard]::SetText(($lines -join ([Environment]::NewLine + [Environment]::NewLine)))
        return $true
    }
    return $false
}

function Flash-StatusSuccess([string]$msg) {
    if ($script:StatusLabel) {
        $script:StatusLabel.Text = $msg
        $script:StatusLabel.Foreground = New-Brush $pal.SuccessBorder
    }
    if ($script:statusResetTimer) { $script:statusResetTimer.Stop() }
    $script:statusResetTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:statusResetTimer.Interval = [TimeSpan]::FromMilliseconds(1850)
    $script:statusResetTimer.Add_Tick({
        param($s, $e)
        $s.Stop()
        Restore-StatusDefault
    })
    $script:statusResetTimer.Start()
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

function Flash-ElementCopiedBorder($borderEl, [string]$restoreBrushHex) {
    if (-not $borderEl) { return }
    $borderEl.BorderBrush = New-Brush $pal.SuccessBorder
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(1250)
    $t.Tag = @{ El = $borderEl; Hex = $restoreBrushHex }
    $t.Add_Tick({
        param($s, $e)
        $s.Stop()
        try { $s.Tag.El.BorderBrush = New-Brush $s.Tag.Hex } catch {}
    })
    $t.Start()
}

function Invoke-RightClickCopyItem([hashtable]$item, $visualBorder = $null, [string]$restoreBorderHex = "") {
    if (Set-ClipboardSmart @($item)) {
        $msg = if ($item.Kind -eq "Text") { $T.TextCopied } else { $T.CopiedNote }
        Flash-StatusSuccess $msg
        if ($visualBorder -and $restoreBorderHex) {
            Flash-ElementCopiedBorder $visualBorder $restoreBorderHex
        }
        Pause-AutoClose
    }
}

function Invoke-SingleItemAction([hashtable]$item, [switch]$ForceCopy, $visualBorder = $null, [string]$restoreBorderHex = "") {
    if ($ForceCopy -or $item.Kind -eq "Text") {
        Invoke-RightClickCopyItem $item $visualBorder $restoreBorderHex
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
# 4. Frosted Halo Minimal XAML Shell (Live Refractive Backdrop + Specular Rim)
# =========================================================================
$winWidth = if ($totalCount -gt 1) { 446 } else { 412 }
$cardW    = $winWidth - 40
$stageW   = $cardW - 36
$centerX  = $winWidth / 2.0

$workArea = [System.Windows.SystemParameters]::WorkArea
$winLeft  = [int]($workArea.Right - ($winWidth + 10))
$winTop   = [int]($workArea.Top + 14)

# Capture live desktop region behind the notification BEFORE showing window for real color refraction
$desktopSnap = Capture-DesktopRegionBitmapSource ($winLeft + 20) ($winTop + 16) $cardW 420

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AeroDrop Notification"
        Width="$winWidth" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        TextOptions.TextRenderingMode="ClearType"
        RenderOptions.BitmapScalingMode="HighQuality">

    <Grid Name="RootGrid" Margin="20,16,20,24" FlowDirection="$flowDir">
        <Grid.RenderTransform>
            <TransformGroup>
                <ScaleTransform x:Name="CardScale" ScaleX="0.96" ScaleY="0.96" CenterX="$centerX" CenterY="140"/>
                <TranslateTransform x:Name="CardSlide" X="20" Y="-6"/>
            </TransformGroup>
        </Grid.RenderTransform>

        <!-- Soft Outer Shadow Backing -->
        <Border Name="ShadowBacking" CornerRadius="34" Background="#01000000">
            <Border.Effect>
                <DropShadowEffect BlurRadius="32" ShadowDepth="10" Direction="270" Opacity="$($pal.ShadowOpacity)" Color="#000000"/>
            </Border.Effect>
        </Border>

        <!-- Main Super-Rounded Frosted Halo Lens -->
        <Border Name="CardBorder" CornerRadius="34" ClipToBounds="True">
            <Grid>
                <!-- Rounded Clip Mask for Refractive Backdrop & Blur -->
                <Border Name="GlassClipMask" CornerRadius="34" Background="Black"/>

                <!-- Layer 1: Live Refracted Backdrop (blurred & zoomed 1.05x for edge lens refraction) -->
                <Grid IsHitTestVisible="False">
                    <Grid.OpacityMask>
                        <VisualBrush Visual="{Binding ElementName=GlassClipMask}"/>
                    </Grid.OpacityMask>

                    <!-- Fallback gradient if screen capture unavailable -->
                    <Border>
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="0.1,1">
                                <GradientStop Color="$($pal.FallbackTop)" Offset="0"/>
                                <GradientStop Color="$($pal.FallbackBot)" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                    </Border>

                    <!-- Live Desktop Snapshot with Optical Lens Scale + Heavy Frost Blur -->
                    <Image Name="BackdropImage" Stretch="UniformToFill" RenderTransformOrigin="0.5,0.5" Opacity="0.95">
                        <Image.RenderTransform>
                            <ScaleTransform ScaleX="1.06" ScaleY="1.06"/>
                        </Image.RenderTransform>
                        <Image.Effect>
                            <BlurEffect Radius="44" KernelType="Gaussian"/>
                        </Image.Effect>
                    </Image>

                    <!-- Frosted Translucent Glass Tint -->
                    <Border>
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="0.15,1">
                                <GradientStop Color="$($pal.TintTop)" Offset="0"/>
                                <GradientStop Color="$($pal.TintBot)" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                    </Border>
                </Grid>

                <!-- Specular Glass Rim Stroke (Bright Refraction Edge) -->
                <Border CornerRadius="34" BorderThickness="1.4" IsHitTestVisible="False">
                    <Border.BorderBrush>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="0.3,1">
                            <GradientStop Color="$($pal.RimTop)" Offset="0"/>
                            <GradientStop Color="$($pal.RimMid)" Offset="0.42"/>
                            <GradientStop Color="$($pal.RimBot)" Offset="1"/>
                        </LinearGradientBrush>
                    </Border.BorderBrush>
                </Border>

                <!-- Layer 2: Crisp Foreground Content -->
                <StackPanel Margin="18,16,18,16">
                    <!-- Top Meta Row: Official Squircle Icon + Spaced Header + Round Close -->
                    <DockPanel LastChildFill="True">
                        <Border DockPanel.Dock="Left" Width="30" Height="30" CornerRadius="7.5"
                                VerticalAlignment="Center" Margin="0,0,9,0" ClipToBounds="True">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#0A84FF" Offset="0"/>
                                    <GradientStop Color="#0055D4" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Viewbox Width="30" Height="30" Stretch="Uniform">
                                <Canvas Width="512" Height="512">
                                    <Ellipse Canvas.Left="232" Canvas.Top="292" Width="48" Height="48" Fill="#FFFFFF"/>
                                    <Path Stroke="#FFFFFF" StrokeThickness="26" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                          Data="M 196,276 A 84,84 0 0 1 316,276"/>
                                    <Path Stroke="#FFFFFF" StrokeThickness="26" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                          Data="M 148,228 A 152,152 0 0 1 364,228"/>
                                    <Path Stroke="#D1FFFFFF" StrokeThickness="26" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                          Data="M 100,180 A 220,220 0 0 1 412,180"/>
                                </Canvas>
                            </Viewbox>
                        </Border>

                        <Border Name="CloseBtn" DockPanel.Dock="Right" Width="26" Height="26" CornerRadius="13"
                                VerticalAlignment="Center" Background="$($pal.CloseBg)" Cursor="Hand" Margin="8,0,0,0">
                            <Path Width="9" Height="9" Stretch="Uniform"
                                  Stroke="$($pal.CloseStroke)" StrokeThickness="1.8"
                                  StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                  Data="M 1,1 L 9,9 M 9,1 L 1,9"/>
                        </Border>

                        <TextBlock Name="MetaText" FontFamily="Segoe UI" FontSize="11" FontWeight="SemiBold"
                                   Foreground="$($pal.TextMuted)" VerticalAlignment="Center" Opacity="0.88"/>
                    </DockPanel>

                    <!-- Reference Step-Halo Gauge Line -->
                    <Grid Margin="14,12,14,10" Height="16" FlowDirection="LeftToRight">
                        <Border Height="2" VerticalAlignment="Center" Background="$($pal.TrackBg)" CornerRadius="1"/>
                        <Border Name="StepProgressLine" Height="2" VerticalAlignment="Center" HorizontalAlignment="Left"
                                Width="180" Background="$($pal.TrackFill)" CornerRadius="1"/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <Ellipse Name="DotStart" Grid.Column="0" Width="7" Height="7" Fill="$($pal.TrackFill)" VerticalAlignment="Center"/>
                            <Grid Grid.Column="2" HorizontalAlignment="Center" VerticalAlignment="Center">
                                <Ellipse Width="16" Height="16" Fill="#28FFFFFF"/>
                                <Ellipse Name="DotMid" Width="8.5" Height="8.5" Fill="$($pal.TrackFill)"/>
                            </Grid>
                            <Ellipse Name="DotEnd" Grid.Column="4" Width="7" Height="7" Fill="$($pal.TrackBg)" VerticalAlignment="Center"/>
                        </Grid>
                    </Grid>

                    <!-- Centered Editorial Headline & Subline (Matches Reference Rhythm) -->
                    <StackPanel HorizontalAlignment="Center" Margin="0,0,0,11">
                        <TextBlock Name="HeadlineText" FontFamily="Segoe UI" FontSize="16.5" FontWeight="SemiBold"
                                   Foreground="$($pal.TextPrimary)" TextAlignment="Center" TextTrimming="CharacterEllipsis" MaxWidth="$stageW"/>
                        <TextBlock Name="SublineText" FontFamily="Segoe UI" FontSize="11.5"
                                   Foreground="$($pal.TextMuted)" TextAlignment="Center" Margin="0,2,0,0"
                                   TextTrimming="CharacterEllipsis" MaxWidth="$stageW"/>
                    </StackPanel>

                    <!-- Hero Content Stage (2.5D Cards OR Single Showcase) -->
                    <StackPanel Name="HeroHost"/>

                    <!-- Multi-Item Carousel Nav + Drawer Toggle -->
                    <DockPanel Name="CarouselNavRow" Visibility="Collapsed" Margin="0,8,0,0" LastChildFill="True">
                        <Border Name="BreakdownPill" DockPanel.Dock="Right" Padding="10,4" CornerRadius="11"
                                Background="$($pal.PillBg)" BorderBrush="$($pal.PillBorder)" BorderThickness="1"
                                Cursor="Hand" Margin="8,0,0,0" VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal">
                                <TextBlock Name="BreakdownChevron" Text="▾" FontSize="10" Foreground="$($pal.TextMuted)"
                                           VerticalAlignment="Center" Margin="0,0,5,0"/>
                                <TextBlock Name="BreakdownLabel" FontFamily="Segoe UI" FontSize="11" FontWeight="SemiBold"
                                           Foreground="$($pal.PillText)"/>
                            </StackPanel>
                        </Border>

                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight">
                            <Border Name="PrevBtn" Width="24" Height="24" CornerRadius="12" Background="$($pal.PillBg)"
                                    BorderBrush="$($pal.PillBorder)" BorderThickness="1" Cursor="Hand" Margin="0,0,6,0">
                                <TextBlock Text="‹" FontSize="14" FontWeight="Bold" Foreground="$($pal.TextPrimary)"
                                           HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,1,0"/>
                            </Border>
                            <Border Name="NextBtn" Width="24" Height="24" CornerRadius="12" Background="$($pal.PillBg)"
                                    BorderBrush="$($pal.PillBorder)" BorderThickness="1" Cursor="Hand" Margin="0,0,8,0">
                                <TextBlock Text="›" FontSize="14" FontWeight="Bold" Foreground="$($pal.TextPrimary)"
                                           HorizontalAlignment="Center" VerticalAlignment="Center" Margin="1,-2,0,0"/>
                            </Border>
                            <TextBlock Name="ActiveItemLabel" FontFamily="Segoe UI" FontSize="11.5" FontWeight="SemiBold"
                                       Foreground="$($pal.TextPrimary)" VerticalAlignment="Center" MaxWidth="165"
                                       TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </DockPanel>

                    <!-- Collapsible Scrollable Item Picker Drawer -->
                    <Border Name="DrawerHost" Visibility="Collapsed" Margin="0,8,0,0" Padding="6"
                            CornerRadius="16" Background="$($pal.SurfaceGlass)"
                            BorderBrush="$($pal.SurfaceBorder)" BorderThickness="1">
                        <ScrollViewer MaxHeight="136" VerticalScrollBarVisibility="Auto">
                            <StackPanel Name="DrawerList"/>
                        </ScrollViewer>
                    </Border>

                    <!-- Thin Subtle Auto-Close Progress Line + Status -->
                    <DockPanel Margin="4,10,4,0" LastChildFill="False">
                        <TextBlock Name="StatusLabel" DockPanel.Dock="Left" FontFamily="Segoe UI" FontSize="11"
                                   FontWeight="Medium" Foreground="$($pal.TextMuted)" MaxWidth="290" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Name="TimerSecondsLabel" DockPanel.Dock="Right" Text="15s" FontFamily="Segoe UI"
                                   FontSize="10.5" FontWeight="SemiBold" Foreground="$($pal.TextFaint)"/>
                    </DockPanel>
                    <Border Name="ProgressTrack" Height="2.5" CornerRadius="1.25" Margin="4,4,4,12"
                            Background="$($pal.TrackBg)" ClipToBounds="True" FlowDirection="LeftToRight">
                        <Border Name="ProgressFill" Height="2.5" CornerRadius="1.25" HorizontalAlignment="Left"
                                Width="$($stageW - 8)" Background="$($pal.TrackFill)" Opacity="0.85"/>
                    </Border>

                    <!-- Bottom Row: Frosted Pill Buttons (Copy | Save As) + High-Contrast Round Open Orb -->
                    <DockPanel Name="BottomDock" LastChildFill="False">
                        <StackPanel Name="ActionRow" DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center"/>
                        <Border Name="OpenOrbWrap" DockPanel.Dock="Right" VerticalAlignment="Center"/>
                    </DockPanel>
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
$backdropImage   = $window.FindName("BackdropImage")
$closeBtn        = $window.FindName("CloseBtn")
$metaText        = $window.FindName("MetaText")
$stepLine        = $window.FindName("StepProgressLine")
$headlineTextEl  = $window.FindName("HeadlineText")
$sublineTextEl   = $window.FindName("SublineText")
$heroHost        = $window.FindName("HeroHost")
$carouselNavRow  = $window.FindName("CarouselNavRow")
$prevBtn         = $window.FindName("PrevBtn")
$nextBtn         = $window.FindName("NextBtn")
$activeItemLabel = $window.FindName("ActiveItemLabel")
$breakdownPill   = $window.FindName("BreakdownPill")
$breakdownChev   = $window.FindName("BreakdownChevron")
$breakdownLabel  = $window.FindName("BreakdownLabel")
$drawerHost      = $window.FindName("DrawerHost")
$drawerList      = $window.FindName("DrawerList")
$script:StatusLabel = $window.FindName("StatusLabel")
$timerSecLabel   = $window.FindName("TimerSecondsLabel")
$progressTrack   = $window.FindName("ProgressTrack")
$progressFill    = $window.FindName("ProgressFill")
$actionRow       = $window.FindName("ActionRow")
$openOrbWrap     = $window.FindName("OpenOrbWrap")

if ($desktopSnap -and $backdropImage) {
    $backdropImage.Source = $desktopSnap
}

$metaText.Text           = $T.MetaHeader
$headlineTextEl.Text     = $headlineText
$sublineTextEl.Text      = if ($summaryText) { $summaryText } else { $Subtitle }
$script:StatusLabel.Text = $T.StatusDone

$window.Left = $winLeft
$window.Top  = $winTop

# =========================================================================
# 5. Banner Close / Timer Lifecycle
# =========================================================================
$script:deckCards = [System.Collections.Generic.List[object]]::new()
$script:drawerExpanded = $false
$script:isClosing = $false
$script:countdownTimer = $null
$script:statusResetTimer = $null
$script:countdownSecondsLeft = 15.0

function Invoke-CloseBanner {
    if ($script:isClosing) { return }
    $script:isClosing = $true
    try { if ($script:countdownTimer) { $script:countdownTimer.Stop() } } catch {}

    Invoke-EaseAnim $rootGrid ([System.Windows.UIElement]::OpacityProperty) 0.0 190
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::XProperty) 20.0 190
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

function Add-PlayBadge($grid, [int]$sz = 28) {
    $circle = New-Object System.Windows.Controls.Border
    $circle.Width = $sz; $circle.Height = $sz
    $circle.CornerRadius = [System.Windows.CornerRadius]::new($sz / 2.0)
    $circle.Background = New-Brush $pal.VideoBadgeBg
    $circle.BorderBrush = New-Brush "#A0FFFFFF"
    $circle.BorderThickness = [System.Windows.Thickness]::new(1.2)
    $circle.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $circle.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

    $tri = New-Object System.Windows.Shapes.Path
    $tri.Data = [System.Windows.Media.Geometry]::Parse("M 0,0 L 10,6 L 0,12 Z")
    $tri.Fill = [System.Windows.Media.Brushes]::White
    $tri.Margin = [System.Windows.Thickness]::new(2, 0, 0, 0)
    $tri.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
    $tri.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $circle.Child = $tri
    $grid.Children.Add($circle) | Out-Null
}

function Build-CoverFlowVisual([hashtable]$item) {
    $outer = New-Object System.Windows.Controls.Border
    $outer.Width = 104
    $outer.Height = 132
    $outer.CornerRadius = [System.Windows.CornerRadius]::new(14)
    $outer.BorderThickness = [System.Windows.Thickness]::new(1.5)
    $outer.BorderBrush = New-Brush $pal.DeckFrameBrush
    $outer.Background = New-Brush $(if ($isLight) { "#FFFFFF" } else { "#1F232B" })
    $outer.Cursor = [System.Windows.Input.Cursors]::Hand
    $outer.ClipToBounds = $true

    $g = New-Object System.Windows.Controls.Grid
    $imgSrc = $null
    if ($item.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $item.ThumbnailPath 260 }
    elseif ($item.Kind -eq "Photo" -and $item.FilePath) { $imgSrc = Load-SafeBitmapImage $item.FilePath 260 }

    if ($imgSrc) {
        $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
        $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
        $imgPanel = New-Object System.Windows.Controls.Border
        $imgPanel.CornerRadius = [System.Windows.CornerRadius]::new(12.5)
        $imgPanel.Background = $ib
        $g.Children.Add($imgPanel) | Out-Null
        if ($item.Kind -eq "Video") { Add-PlayBadge $g 26 }
    } elseif ($item.Kind -eq "Text" -or $item.Kind -eq "Link") {
        $lg = New-Object System.Windows.Media.LinearGradientBrush
        $lg.StartPoint = [System.Windows.Point]::new(0, 0)
        $lg.EndPoint   = [System.Windows.Point]::new(1, 1)
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($pal.TextCardBgTop)), 0))) | Out-Null
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($pal.TextCardBgBot)), 1))) | Out-Null
        $g.Background = $lg

        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Margin = [System.Windows.Thickness]::new(8, 10, 8, 8)
        $sp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $hdr = New-Object System.Windows.Controls.Border
        $hdr.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $hdr.Padding = [System.Windows.Thickness]::new(6, 2, 6, 2)
        $hdr.Background = New-Brush $pal.CopyBg
        $hdr.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $hdr.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
        $hdrTxt = New-Object System.Windows.Controls.TextBlock
        $hdrTxt.Text = if ($item.Kind -eq "Link") { "🔗 $($T.ExtLink)" } else { "📝 $($T.ExtText)" }
        $hdrTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $hdrTxt.FontSize = 9.5; $hdrTxt.FontWeight = [System.Windows.FontWeights]::Bold
        $hdrTxt.Foreground = New-Brush $pal.AccentBlue
        $hdr.Child = $hdrTxt
        $sp.Children.Add($hdr) | Out-Null

        $previewTxt = if ($item.Kind -eq "Link") { $item.LinkUrl } else { ($item.TextContent -replace "\r?\n", " ").Trim() }
        if ($previewTxt.Length -gt 70) { $previewTxt = $previewTxt.Substring(0, 67) + "..." }
        $body = New-Object System.Windows.Controls.TextBlock
        $body.Text = $previewTxt; $body.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $body.FontSize = 10; $body.FontWeight = [System.Windows.FontWeights]::Medium
        $body.Foreground = New-Brush $(if ($item.Kind -eq "Link") { $pal.AccentBlue } else { $pal.TextPrimary })
        $body.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $body.TextAlignment = [System.Windows.TextAlignment]::Center
        $body.FlowDirection = if ($previewTxt -match "[\u0590-\u05FF]") { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }
        $body.MaxHeight = 76; $body.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $sp.Children.Add($body) | Out-Null
        $g.Children.Add($sp) | Out-Null
    } else {
        $ext = ([System.IO.Path]::GetExtension($item.FileName)).TrimStart('.').ToUpperInvariant()
        if (-not $ext) { $ext = "FILE" }
        if ($ext.Length -gt 4) { $ext = $ext.Substring(0, 4) }
        $badgeHex = switch -regex ($ext) {
            "^(PDF)$"               { "#EF4444"; break }
            "^(ZIP|RAR|7Z|TAR|GZ)$" { "#F59E0B"; break }
            "^(DOC|DOCX)$"          { "#3B82F6"; break }
            "^(XLS|XLSX|CSV)$"      { "#10B981"; break }
            "^(MP4|MOV|MKV)$"       { "#8B5CF6"; break }
            default                 { "#0A84FF" }
        }
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $sp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $sp.Margin = [System.Windows.Thickness]::new(8)

        $pill = New-Object System.Windows.Controls.Border
        $pill.CornerRadius = [System.Windows.CornerRadius]::new(7)
        $pill.Padding = [System.Windows.Thickness]::new(9, 4, 9, 4)
        $pill.Background = New-Brush $badgeHex
        $pill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $pt = New-Object System.Windows.Controls.TextBlock
        $pt.Text = $ext; $pt.FontSize = 11.5; $pt.FontWeight = [System.Windows.FontWeights]::Bold; $pt.Foreground = [System.Windows.Media.Brushes]::White
        $pill.Child = $pt

        $fn = New-Object System.Windows.Controls.TextBlock
        $fn.Text = $item.FileName; $fn.FontSize = 9.5; $fn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $fn.Foreground = New-Brush $pal.TextPrimary; $fn.Margin = [System.Windows.Thickness]::new(0, 7, 0, 0)
        $fn.TextWrapping = [System.Windows.TextWrapping]::Wrap; $fn.TextAlignment = [System.Windows.TextAlignment]::Center
        $fn.MaxHeight = 40; $fn.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $sp.Children.Add($pill) | Out-Null
        $sp.Children.Add($fn) | Out-Null
        $g.Children.Add($sp) | Out-Null
    }

    $dimScrim = New-Object System.Windows.Controls.Border
    $dimScrim.CornerRadius = [System.Windows.CornerRadius]::new(12.5)
    $dimScrim.Background = [System.Windows.Media.Brushes]::Black
    $dimScrim.Opacity = 0.0
    $dimScrim.IsHitTestVisible = $false
    $g.Children.Add($dimScrim) | Out-Null

    $outer.Child = $g
    return @{ Outer = $outer; Dim = $dimScrim }
}

# =========================================================================
# 6. Hero Stage Builder: Crisp 2.5D Stacked Cards (2+) OR Single Card (1)
# =========================================================================
$script:cfItems = [System.Collections.Generic.List[object]]::new()
$script:activeCfIndex = 0

function Get-CoverFlowPose([int]$offset) {
    $abs = [Math]::Abs($offset)
    $sgn = if ($offset -lt 0) { -1.0 } elseif ($offset -gt 0) { 1.0 } else { 0.0 }

    switch ($abs) {
        0 { return @{ X = 0.0;          Y = 0.0;  Z = 50; Scale = 1.00; Dim = 0.00; CardOpacity = 1.0; Interactive = $true } }
        1 { return @{ X = $sgn * 66.0;  Y = 3.0;  Z = 40; Scale = 0.87; Dim = 0.28; CardOpacity = 1.0; Interactive = $true } }
        2 { return @{ X = $sgn * 112.0; Y = 6.0;  Z = 30; Scale = 0.75; Dim = 0.50; CardOpacity = 1.0; Interactive = $true } }
        3 { return @{ X = $sgn * 144.0; Y = 9.0;  Z = 20; Scale = 0.65; Dim = 0.68; CardOpacity = 0.90; Interactive = $true } }
        default {
            return @{
                X = $sgn * 154.0
                Y = 12.0
                Z = 10
                Scale = 0.55
                Dim = 0.80
                CardOpacity = 0.0
                Interactive = $false
            }
        }
    }
}

function Set-CoverFlowIndex([int]$targetIdx, [switch]$Instant) {
    if ($script:cfItems.Count -eq 0) { return }
    $clamped = [Math]::Max(0, [Math]::Min($script:cfItems.Count - 1, $targetIdx))
    $script:activeCfIndex = $clamped

    $dur = if ($Instant) { 1 } else { 220 }
    foreach ($cf in $script:cfItems) {
        $pose = Get-CoverFlowPose ($cf.Index - $clamped)
        $cf.BasePose = $pose
        $cf.Border.IsHitTestVisible = $pose.Interactive
        [System.Windows.Controls.Panel]::SetZIndex($cf.Border, $pose.Z)
        $cf.Border.BorderBrush = New-Brush $(if ($cf.Index -eq $clamped) { $pal.DeckFrameBrush } else { "#55FFFFFF" })

        if ($Instant) {
            $cf.Scale.ScaleX = $pose.Scale; $cf.Scale.ScaleY = $pose.Scale
            $cf.Trans.X = $pose.X; $cf.Trans.Y = $pose.Y
            $cf.Dim.Opacity = $pose.Dim
            $cf.Border.Opacity = $pose.CardOpacity
        } else {
            Invoke-EaseAnim $cf.Scale  ([System.Windows.Media.ScaleTransform]::ScaleXProperty) $pose.Scale $dur
            Invoke-EaseAnim $cf.Scale  ([System.Windows.Media.ScaleTransform]::ScaleYProperty) $pose.Scale $dur
            Invoke-EaseAnim $cf.Trans  ([System.Windows.Media.TranslateTransform]::XProperty) $pose.X $dur
            Invoke-EaseAnim $cf.Trans  ([System.Windows.Media.TranslateTransform]::YProperty) $pose.Y $dur
            Invoke-EaseAnim $cf.Dim    ([System.Windows.UIElement]::OpacityProperty) $pose.Dim $dur
            Invoke-EaseAnim $cf.Border ([System.Windows.UIElement]::OpacityProperty) $pose.CardOpacity $dur
        }
    }

    $curItem = $script:cfItems[$clamped].Item
    $disp = if ($curItem.Kind -eq "Text") {
        ($curItem.TextContent -replace "\r?\n", " ").Trim()
    } else {
        $curItem.FileName
    }
    if ($disp.Length -gt 24) { $disp = $disp.Substring(0, 22) + "..." }
    $activeItemLabel.Text = "$disp  ($($clamped + 1)/$($script:cfItems.Count))"
    if ($prevBtn) { $prevBtn.Opacity = if ($clamped -le 0) { 0.35 } else { 1.0 } }
    if ($nextBtn) { $nextBtn.Opacity = if ($clamped -ge ($script:cfItems.Count - 1)) { 0.35 } else { 1.0 } }

    # Sync top step line dynamically with active card position
    if ($stepLine -and $script:cfItems.Count -gt 1) {
        $ratio = ($clamped + 1) / [double]$script:cfItems.Count
        $stepLine.Width = [Math]::Max(20.0, ($stageW - 28) * $ratio)
    }
}

function Trigger-CoverCardHover($cf, [bool]$entering) {
    $pose = $cf.BasePose
    if (-not $pose) { return }
    if ($entering) {
        [System.Windows.Controls.Panel]::SetZIndex($cf.Border, 90)
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.06 170
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.06 170
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.TranslateTransform]::YProperty) -6.0 170
        Invoke-EaseAnim $cf.Dim   ([System.Windows.UIElement]::OpacityProperty) 0.0 150
        $cf.Border.BorderBrush = New-Brush $pal.DeckFrameHover

        $nameHint = if ($cf.Item.Kind -eq "Text") { ($cf.Item.TextContent -replace "\r?\n", " ").Trim() } else { $cf.Item.FileName }
        if ($nameHint.Length -gt 30) { $nameHint = $nameHint.Substring(0, 28) + "..." }
        $script:StatusLabel.Text = if ($cf.Item.Kind -eq "Text") { $T.HoverText -f $nameHint }
                                   elseif ($cf.Item.Kind -eq "Link") { $T.HoverLink -f $nameHint }
                                   else { $T.HoverItem -f $nameHint }
        $script:StatusLabel.Foreground = New-Brush $pal.DeckFrameHover
    } else {
        [System.Windows.Controls.Panel]::SetZIndex($cf.Border, $pose.Z)
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) $pose.Scale 200
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) $pose.Scale 200
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.TranslateTransform]::YProperty) $pose.Y 200
        Invoke-EaseAnim $cf.Dim   ([System.Windows.UIElement]::OpacityProperty) $pose.Dim 200
        $cf.Border.BorderBrush = New-Brush $(if ($cf.Index -eq $script:activeCfIndex) { $pal.DeckFrameBrush } else { "#55FFFFFF" })
        Restore-StatusDefault
    }
}

if ($totalCount -gt 1) {
    $stageGrid = New-Object System.Windows.Controls.Grid
    $stageGrid.Height = 148
    $stageGrid.Width = $stageW
    $stageGrid.Background = [System.Windows.Media.Brushes]::Transparent
    $stageGrid.ClipToBounds = $false
    $stageGrid.FlowDirection = [System.Windows.FlowDirection]::LeftToRight

    for ($i = 0; $i -lt $totalCount; $i++) {
        $item = $script:bannerItems[$i]
        $visParts = Build-CoverFlowVisual $item
        $card = $visParts.Outer
        $card.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $card.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $card.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)

        $scaleT = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $transT = New-Object System.Windows.Media.TranslateTransform(0.0, 0.0)
        $tg     = New-Object System.Windows.Media.TransformGroup
        $tg.Children.Add($scaleT) | Out-Null
        $tg.Children.Add($transT) | Out-Null
        $card.RenderTransform = $tg

        $stageGrid.Children.Add($card) | Out-Null

        $cfMeta = @{
            Index    = $i
            Item     = $item
            Border   = $card
            Dim      = $visParts.Dim
            Scale    = $scaleT
            Trans    = $transT
            BasePose = $null
        }
        $card.Tag = $cfMeta
        $script:cfItems.Add($cfMeta) | Out-Null
        $script:deckCards.Add($cfMeta) | Out-Null

        $card.Add_MouseEnter({
            param($s, $e)
            Trigger-CoverCardHover $s.Tag $true
        })
        $card.Add_MouseLeave({
            param($s, $e)
            Trigger-CoverCardHover $s.Tag $false
        })
        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            Invoke-SingleItemAction $m.Item -visualBorder $s -restoreBorderHex $pal.DeckFrameHover
        })
        $card.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            Invoke-RightClickCopyItem $m.Item $s $pal.DeckFrameBrush
        })
    }

    $stageGrid.Add_PreviewMouseWheel({
        param($s, $e)
        $e.Handled = $true
        $delta = if ($e.Delta -lt 0) { 1 } else { -1 }
        Set-CoverFlowIndex ($script:activeCfIndex + $delta)
    })

    $heroHost.Children.Add($stageGrid) | Out-Null

    $carouselNavRow.Visibility = [System.Windows.Visibility]::Visible
    $breakdownLabel.Text = $breakdown
    $breakdownPill.ToolTip = $T.ExpandTip

    $prevBtn.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Set-CoverFlowIndex ($script:activeCfIndex - 1) })
    $nextBtn.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Set-CoverFlowIndex ($script:activeCfIndex + 1) })
    $prevBtn.Add_MouseEnter({ $prevBtn.Background = New-Brush $pal.PillHover })
    $prevBtn.Add_MouseLeave({ $prevBtn.Background = New-Brush $pal.PillBg })
    $nextBtn.Add_MouseEnter({ $nextBtn.Background = New-Brush $pal.PillHover })
    $nextBtn.Add_MouseLeave({ $nextBtn.Background = New-Brush $pal.PillBg })

    $initialIdx = if ($totalCount -ge 3) { [Math]::Min([Math]::Floor($totalCount / 2), 3) } else { 0 }
    Set-CoverFlowIndex $initialIdx -Instant
} else {
    $single = $script:bannerItems[0]

    if ($single.Kind -in @("Photo", "Video")) {
        $imgSrc = $null
        if ($single.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $single.ThumbnailPath 360 }
        elseif ($single.Kind -eq "Photo" -and $single.FilePath) { $imgSrc = Load-SafeBitmapImage $single.FilePath 360 }

        $mediaScale = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $mediaCard = New-Object System.Windows.Controls.Border
        $mediaCard.Height = 118
        $mediaCard.CornerRadius = [System.Windows.CornerRadius]::new(18)
        $mediaCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $mediaCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $mediaCard.Background = New-Brush $(if ($isLight) { "#88FFFFFF" } else { "#22000000" })
        $mediaCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $mediaCard.ToolTip = $T.RightClickHint
        $mediaCard.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
        $mediaCard.RenderTransform = $mediaScale

        $mg = New-Object System.Windows.Controls.Grid
        if ($imgSrc) {
            $ibWrap = New-Object System.Windows.Controls.Border
            $ibWrap.CornerRadius = [System.Windows.CornerRadius]::new(16.5)
            $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
            $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $ibWrap.Background = $ib
            $mg.Children.Add($ibWrap) | Out-Null
        } else {
            $tile = New-Object System.Windows.Controls.TextBlock
            $tile.Text = $single.FileName; $tile.Foreground = New-Brush $pal.TextMuted
            $tile.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
            $tile.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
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
        $mediaCard.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Invoke-SingleItemAction $s.Tag.Item })
        $mediaCard.Add_PreviewMouseRightButtonUp({ param($s, $e) $e.Handled = $true; Invoke-RightClickCopyItem $s.Tag.Item $s $pal.SurfaceBorder })

        $heroHost.Children.Add($mediaCard) | Out-Null
    } elseif ($single.Kind -eq "Text" -or $single.Kind -eq "Link") {
        $textCard = New-Object System.Windows.Controls.Border
        $textCard.Padding = [System.Windows.Thickness]::new(14, 11, 14, 11)
        $textCard.CornerRadius = [System.Windows.CornerRadius]::new(18)
        $textCard.Background = New-Brush $pal.SurfaceGlass
        $textCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $textCard.BorderThickness = [System.Windows.Thickness]::new(1.4)
        $textCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $textCard.ToolTip = $T.RightClickHint

        $sv = New-Object System.Windows.Controls.ScrollViewer
        $sv.MaxHeight = 104
        $sv.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto

        $rawDisplay = if ($single.Kind -eq "Link") { $single.LinkUrl } else { $single.TextContent }
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $rawDisplay
        $tb.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $tb.FontSize = 12.5
        $tb.Foreground = New-Brush $(if ($single.Kind -eq "Link") { $pal.AccentBlue } else { $pal.TextPrimary })
        $tb.FlowDirection = if ($rawDisplay -match "[\u0590-\u05FF]") { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }
        $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $sv.Content = $tb
        $textCard.Child = $sv

        $textCard.Tag = $single
        $textCard.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Invoke-SingleItemAction $s.Tag -visualBorder $s -restoreBorderHex $pal.SurfaceBorder })
        $textCard.Add_PreviewMouseRightButtonUp({ param($s, $e) $e.Handled = $true; Invoke-RightClickCopyItem $s.Tag $s $pal.SurfaceBorder })

        $heroHost.Children.Add($textCard) | Out-Null
    } else {
        $imgSrc = if ($single.ThumbnailPath) { Load-SafeBitmapImage $single.ThumbnailPath 340 } else { $null }
        $fileCard = New-Object System.Windows.Controls.Border
        $fileCard.Padding = [System.Windows.Thickness]::new(13, 11, 13, 11)
        $fileCard.CornerRadius = [System.Windows.CornerRadius]::new(18)
        $fileCard.Background = New-Brush $pal.SurfaceGlass
        $fileCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $fileCard.BorderThickness = [System.Windows.Thickness]::new(1.4)
        $fileCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $fileCard.ToolTip = $T.RightClickHint

        $dp = New-Object System.Windows.Controls.DockPanel
        if ($imgSrc) {
            $thumbWrap = New-Object System.Windows.Controls.Border
            $thumbWrap.Width = 46; $thumbWrap.Height = 46
            $thumbWrap.CornerRadius = [System.Windows.CornerRadius]::new(10)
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
            $badge.Width = 42; $badge.Height = 42
            $badge.CornerRadius = [System.Windows.CornerRadius]::new(11)
            $badge.Background = New-Brush $pal.CopyBg
            $badge.BorderBrush = New-Brush $pal.CopyBorder
            $badge.BorderThickness = [System.Windows.Thickness]::new(1)
            $badge.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
            $bt = New-Object System.Windows.Controls.TextBlock
            $bt.Text = $ext; $bt.FontWeight = [System.Windows.FontWeights]::Bold; $bt.FontSize = 11; $bt.Foreground = New-Brush $pal.TextPrimary
            $bt.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center; $bt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $badge.Child = $bt
            [System.Windows.Controls.DockPanel]::SetDock($badge, [System.Windows.Controls.Dock]::Left)
            $dp.Children.Add($badge) | Out-Null
        }

        $infoSp = New-Object System.Windows.Controls.StackPanel
        $infoSp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $fnTb = New-Object System.Windows.Controls.TextBlock
        $fnTb.Text = $single.FileName; $fnTb.FontSize = 13; $fnTb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $fnTb.Foreground = New-Brush $pal.TextPrimary; $fnTb.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $szTb = New-Object System.Windows.Controls.TextBlock
        $szTb.Text = Format-ByteSize $single.SizeBytes; $szTb.FontSize = 11; $szTb.Foreground = New-Brush $pal.TextMuted
        $infoSp.Children.Add($fnTb) | Out-Null
        if ($szTb.Text) { $infoSp.Children.Add($szTb) | Out-Null }
        $dp.Children.Add($infoSp) | Out-Null
        $fileCard.Child = $dp

        $fileCard.Tag = $single
        $fileCard.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Invoke-SingleItemAction $s.Tag })
        $fileCard.Add_PreviewMouseRightButtonUp({ param($s, $e) $e.Handled = $true; Invoke-RightClickCopyItem $s.Tag $s $pal.SurfaceBorder })

        $heroHost.Children.Add($fileCard) | Out-Null
    }
}

# =========================================================================
# 7. Populate Collapsible Drawer Rows (Left Open & Right-Click Copy)
# =========================================================================
if ($totalCount -gt 1) {
    foreach ($rowItem in $script:bannerItems) {
        $rBorder = New-Object System.Windows.Controls.Border
        $rBorder.CornerRadius = [System.Windows.CornerRadius]::new(10)
        $rBorder.Padding = [System.Windows.Thickness]::new(7, 5, 7, 5)
        $rBorder.Margin = [System.Windows.Thickness]::new(0, 1.5, 0, 1.5)
        $rBorder.Background = [System.Windows.Media.Brushes]::Transparent
        $rBorder.BorderThickness = [System.Windows.Thickness]::new(1)
        $rBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent
        $rBorder.Tag = $rowItem

        $rBorder.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-RightClickCopyItem $s.Tag $s "Transparent"
        })

        $rDock = New-Object System.Windows.Controls.DockPanel

        $rThumb = New-Object System.Windows.Controls.Border
        $rThumb.Width = 26; $rThumb.Height = 26
        $rThumb.CornerRadius = [System.Windows.CornerRadius]::new(7)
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
            $rt.FontSize = 11; $rt.Foreground = New-Brush $pal.CopyText
            $rt.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
            $rt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $rThumb.Child = $rt
        }
        [System.Windows.Controls.DockPanel]::SetDock($rThumb, [System.Windows.Controls.Dock]::Left)
        $rDock.Children.Add($rThumb) | Out-Null

        $rActions = New-Object System.Windows.Controls.StackPanel
        $rActions.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        [System.Windows.Controls.DockPanel]::SetDock($rActions, [System.Windows.Controls.Dock]::Right)

        $miniCopyBtn = New-Object System.Windows.Controls.Border
        $miniCopyBtn.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $miniCopyBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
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
                Flash-StatusSuccess $(if ($m.Item.Kind -eq "Text") { $T.TextCopied } else { $T.CopiedNote })
            }
        })
        $rActions.Children.Add($miniCopyBtn) | Out-Null

        if ($rowItem.Kind -ne "Text" -or $rowItem.FilePath) {
            $miniOpenBtn = New-Object System.Windows.Controls.Border
            $miniOpenBtn.CornerRadius = [System.Windows.CornerRadius]::new(8)
            $miniOpenBtn.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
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
                $it = $s.Tag
                if ($it.Kind -eq "Link" -and $it.LinkUrl) { Start-Process -FilePath $it.LinkUrl; Invoke-CloseBanner }
                elseif ($it.FilePath -and (Test-Path -LiteralPath $it.FilePath)) { Start-Process -FilePath $it.FilePath; Invoke-CloseBanner }
            })
            $rActions.Children.Add($miniOpenBtn) | Out-Null
        }
        $rDock.Children.Add($rActions) | Out-Null

        $rInfo = New-Object System.Windows.Controls.StackPanel
        $rInfo.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $rName = New-Object System.Windows.Controls.TextBlock
        $disp = if ($rowItem.Kind -eq "Text") { ($rowItem.TextContent -replace "\r?\n", " ").Trim() } else { $rowItem.FileName }
        $rName.Text = $disp; $rName.FontSize = 11.5; $rName.FontWeight = [System.Windows.FontWeights]::SemiBold
        $rName.Foreground = New-Brush $pal.TextPrimary
        $rName.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $rInfo.Children.Add($rName) | Out-Null

        $subMeta = if ($rowItem.Kind -eq "Text") { if ($rowItem.FilePath) { "$($T.ExtText) · $($rowItem.FileName)" } else { $T.ExtText } }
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
# 8. Frosted Halo Bottom Controls: Pill Buttons + High-Contrast Round Open Orb
# =========================================================================
function New-FrostedPill([string]$text, [string]$bgHex, [string]$hoverHex, [string]$borderHex, [string]$fgHex, [bool]$hasMargin = $true) {
    $btn = New-Object System.Windows.Controls.Border
    $btn.Height = 36
    $btn.Padding = [System.Windows.Thickness]::new(16, 0, 16, 0)
    $btn.CornerRadius = [System.Windows.CornerRadius]::new(18)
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
    $btn.Add_MouseEnter({ param($s, $e) if (-not $s.Tag.Flashed) { $s.Background = New-Brush $s.Tag.Hover } })
    $btn.Add_MouseLeave({ param($s, $e) if (-not $s.Tag.Flashed) { $s.Background = New-Brush $s.Tag.Bg } })

    return @{ Border = $btn; Text = $tb; Bg = $bgHex; BorderHex = $borderHex; Fg = $fgHex }
}

$copyBtnLabel = if ($totalCount -eq 1 -and $script:bannerItems[0].Kind -eq "Text") { $T.CopyText } else { $T.Copy }
$copyMeta = New-FrostedPill $copyBtnLabel $pal.CopyBg $pal.CopyHover $pal.CopyBorder $pal.CopyText ($diskFiles.Count -gt 0)
$script:CopyBtnMeta = $copyMeta
$copyMeta.Border.Add_MouseLeftButtonUp({
    param($s, $e)
    $e.Handled = $true
    if (Set-ClipboardSmart $script:bannerItems.ToArray()) {
        Flash-ButtonSuccess $copyMeta.Border $copyMeta.Text $T.Copied $copyBtnLabel $pal.CopyBg $pal.CopyBorder $pal.CopyText
        $onlyTexts = ($null -eq ($script:bannerItems | Where-Object { $_.Kind -ne "Text" }))
        Flash-StatusSuccess $(if ($onlyTexts) { $T.TextCopied } else { $T.CopiedNote })
    }
})
$actionRow.Children.Add($copyMeta.Border) | Out-Null

if ($diskFiles.Count -gt 0) {
    $saveMeta = New-FrostedPill $T.SaveAs $pal.PillBg $pal.PillHover $pal.PillBorder $pal.PillText $false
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
                    Flash-ButtonSuccess $saveMeta.Border $saveMeta.Text $T.Saved $T.SaveAs $pal.PillBg $pal.PillBorder $pal.PillText
                }
            } else {
                $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
                $fbd.Description = $T.ChooseFolder
                if ($fbd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
                    foreach ($df in $diskFiles) {
                        $dest = Join-Path $fbd.SelectedPath ([System.IO.Path]::GetFileName($df.FilePath))
                        Copy-Item -LiteralPath $df.FilePath -Destination $dest -Force
                    }
                    Flash-ButtonSuccess $saveMeta.Border $saveMeta.Text $T.Saved $T.SaveAs $pal.PillBg $pal.PillBorder $pal.PillText
                }
            }
        } catch {}
        $topForm.Dispose()
    })
    $actionRow.Children.Add($saveMeta.Border) | Out-Null
}

# Round High-Contrast Action Orb (White in Dark mode, Slate in Light mode) — Signature Proposal 3!
if ($diskFiles.Count -gt 0 -or $linkItems.Count -gt 0) {
    $orbBtn = New-Object System.Windows.Controls.Border
    $orbBtn.Width = 40; $orbBtn.Height = 40
    $orbBtn.CornerRadius = [System.Windows.CornerRadius]::new(20)
    $orbBtn.Background = New-Brush $pal.OrbActionBg
    $orbBtn.Cursor = [System.Windows.Input.Cursors]::Hand
    $orbBtn.ToolTip = if ($diskFiles.Count -gt 1) { $T.OpenAllTip } elseif ($diskFiles.Count -eq 1) { $T.OpenTip } else { $T.OpenLinkTip }

    $orbScale = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
    $orbBtn.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
    $orbBtn.RenderTransform = $orbScale

    $orbIcon = New-Object System.Windows.Shapes.Path
    $orbIcon.Width = 14; $orbIcon.Height = 14; $orbIcon.Stretch = [System.Windows.Media.Stretch]::Uniform
    $orbIcon.Stroke = New-Brush $pal.OrbActionFg
    $orbIcon.StrokeThickness = 2.0
    $orbIcon.StrokeStartLineCap = [System.Windows.Media.PenLineCap]::Round
    $orbIcon.StrokeEndLineCap   = [System.Windows.Media.PenLineCap]::Round
    # Crisp Diagonal Open Arrow (↗)
    $orbIcon.Data = [System.Windows.Media.Geometry]::Parse("M 2,12 L 12,2 M 5,2 L 12,2 L 12,9")
    $orbBtn.Child = $orbIcon

    $orbBtn.Tag = $orbScale
    $orbBtn.Add_MouseEnter({
        param($s, $e)
        $s.Background = New-Brush $pal.OrbActionHover
        Invoke-EaseAnim $s.Tag ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.07 160
        Invoke-EaseAnim $s.Tag ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.07 160
    })
    $orbBtn.Add_MouseLeave({
        param($s, $e)
        $s.Background = New-Brush $pal.OrbActionBg
        Invoke-EaseAnim $s.Tag ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 180
        Invoke-EaseAnim $s.Tag ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 180
    })
    $orbBtn.Add_MouseLeftButtonUp({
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
    $openOrbWrap.Child = $orbBtn
}

# =========================================================================
# 9. Window Events, Entrance Animation & Auto-Close Timer
# =========================================================================
$closeBtn.Add_MouseEnter({ $closeBtn.Background = New-Brush $pal.CloseHover })
$closeBtn.Add_MouseLeave({ $closeBtn.Background = New-Brush $pal.CloseBg })
$closeBtn.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Invoke-CloseBanner })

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

    $rootGrid.Opacity = 0.0
    Invoke-EaseAnim $rootGrid ([System.Windows.UIElement]::OpacityProperty) 1.0 240
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 260
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::XProperty) 0.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::YProperty) 0.0 260

    $trackActual = if ($progressTrack) { $progressTrack.ActualWidth } else { 0 }
    if ($trackActual -le 100) { $trackActual = [double]($stageW - 8) }
    $progressFill.Width = $trackActual

    $script:countdownTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:countdownTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:countdownTimer.Add_Tick({
        $script:countdownSecondsLeft -= 0.25
        if ($timerSecLabel) {
            $timerSecLabel.Text = ([Math]::Max(0, [int][Math]::Ceiling($script:countdownSecondsLeft))).ToString() + "s"
        }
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
