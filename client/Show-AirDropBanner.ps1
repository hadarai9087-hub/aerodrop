# =========================================================================
# AeroDrop / AirDrop Visual Desktop Notification Card (Show-AirDropBanner.ps1)
# macOS Sequoia + Liquid Glass interactive 3D Cover Flow & Right-Click Copy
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
        CardTop         = "#F7F8FAFD"
        CardBot         = "#F7EDF1F8"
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
        StageBg         = "#E2E7F0"
        DeckFrameBrush  = "#FFFFFFFF"
        DeckFrameHover  = "#007AFF"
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
        VideoBadgeBg    = "#B3000000"
        TextCardBgTop   = "#FFFFFF"
        TextCardBgBot   = "#F1F5F9"
    }
} else {
    $pal = @{
        CardTop         = "#F622252B"
        CardBot         = "#F815171C"
        CardBorder      = "#38FFFFFF"
        RimTop          = "#28FFFFFF"
        ShadowOpacity   = "0.54"
        TextPrimary     = "#F9FAFB"
        TextMuted       = "#A7ADB8"
        TextFaint       = "#7D8490"
        CloseHover      = "#22FFFFFF"
        CloseStroke     = "#B4BAC5"
        SurfaceGlass    = "#1AFFFFFF"
        SurfaceBorder   = "#2AFFFFFF"
        SurfaceItemBg   = "#14FFFFFF"
        StageBg         = "#0D0E12"
        DeckFrameBrush  = "#90FFFFFF"
        DeckFrameHover  = "#0A84FF"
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
        VideoBadgeBg    = "#99000000"
        TextCardBgTop   = "#282C36"
        TextCardBgBot   = "#1B1E26"
    }
}

$T = if ($isHe) {
    @{
        JustNow      = "הרגע"
        StatusDone   = "התקבל • קליק ימני על כל פריט להעתקה"
        CopiedNote   = "הועתק ללוח ✓"
        TextCopied   = "הטקסט עצמו הועתק ללוח ✓"
        HoverItem    = "שמאלי: פתח • ימני: העתק — {0}"
        HoverText    = "שמאלי או ימני: העתק את הטקסט — {0}"
        HoverLink    = "שמאלי: פתח קישור • ימני: העתק — {0}"
        RightClickHint = "קליק ימני להעתקה ללוח"
        Open         = "פתח"
        OpenAll      = "פתח הכל"
        OpenLink     = "פתח קישור"
        Copy         = "העתק"
        CopyText     = "העתק טקסט"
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
        StatusDone   = "Received · Right-click any item to copy"
        CopiedNote   = "Copied to clipboard ✓"
        TextCopied   = "Text content copied ✓"
        HoverItem    = "Left-click: Open · Right-click: Copy — {0}"
        HoverText    = "Click or Right-click: Copy text — {0}"
        HoverLink    = "Left-click: Open URL · Right-click: Copy — {0}"
        RightClickHint = "Right-click to copy"
        Open         = "Open"
        OpenAll      = "Open All"
        OpenLink     = "Open Link"
        Copy         = "Copy"
        CopyText     = "Copy Text"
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
        $summaryText = if ($single.FilePath) { "$($single.FileName) · $Subtitle" } else { $Subtitle }
    }
}

# =========================================================================
# 3. Helpers (Brushes, Animations, Safe Image Loader, Smart Clipboard)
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
        # Text (including .txt text files!) MUST copy actual text content, never the file handle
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

    # Multi-item collection: exclude Text / .txt items from file drop; copy non-text files OR all texts if text/link-only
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
        $script:StatusLabel.Foreground = New-Brush $pal.SuccessBg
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
# 4. Crisp XAML Card Shell (Sibling Shadow Backing -> Zero Blurry Text)
# =========================================================================
$winWidth = if ($totalCount -gt 1) { 472 } else { 428 }
$centerX  = $winWidth / 2.0
$trackW   = $winWidth - 76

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
                <ScaleTransform x:Name="CardScale" ScaleX="0.96" ScaleY="0.96" CenterX="$centerX" CenterY="125"/>
                <TranslateTransform x:Name="CardSlide" X="24" Y="-6"/>
            </TransformGroup>
        </Grid.RenderTransform>

        <!-- Sibling Shadow Backing -->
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
                    <!-- Row 1: Header -->
                    <DockPanel LastChildFill="True">
                        <Border DockPanel.Dock="Left" Width="42" Height="42" CornerRadius="9.2"
                                VerticalAlignment="Center" Margin="0,0,12,0" ClipToBounds="True">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                    <GradientStop Color="#0A84FF" Offset="0"/>
                                    <GradientStop Color="#0055D4" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <Viewbox Width="42" Height="42" Stretch="Uniform">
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
                                VerticalAlignment="Top" Background="Transparent" Cursor="Hand" Margin="8,0,0,0">
                            <Path Width="10" Height="10" Stretch="Uniform"
                                  Stroke="$($pal.CloseStroke)" StrokeThickness="1.8"
                                  StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                  Data="M 1,1 L 9,9 M 9,1 L 1,9"/>
                        </Border>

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

                    <!-- Row 2: Hero Stage (3D Cover Flow OR Single Showcase) -->
                    <StackPanel Name="HeroHost" Margin="0,11,0,0"/>

                    <!-- Cover Flow Controls Row + Expand Pill (Multi-Item Only) -->
                    <DockPanel Name="CarouselNavRow" Visibility="Collapsed" Margin="0,7,0,0" LastChildFill="True">
                        <Border Name="BreakdownPill" DockPanel.Dock="Right" Padding="10,3.5" CornerRadius="10"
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
                                       Foreground="$($pal.TextPrimary)" VerticalAlignment="Center" MaxWidth="195"
                                       TextTrimming="CharacterEllipsis"/>
                        </StackPanel>
                    </DockPanel>

                    <!-- Collapsible Scrollable Item Picker Drawer -->
                    <Border Name="DrawerHost" Visibility="Collapsed" Margin="0,8,0,0" Padding="6"
                            CornerRadius="12" Background="$($pal.SurfaceGlass)"
                            BorderBrush="$($pal.SurfaceBorder)" BorderThickness="1">
                        <ScrollViewer MaxHeight="142" VerticalScrollBarVisibility="Auto">
                            <StackPanel Name="DrawerList"/>
                        </ScrollViewer>
                    </Border>

                    <!-- Row 3: Status Row + Fluid Gradient Progress Bar -->
                    <DockPanel Margin="0,10,0,0" LastChildFill="False">
                        <TextBlock Name="StatusLabel" DockPanel.Dock="Left" FontFamily="Segoe UI" FontSize="11"
                                   FontWeight="Medium" Foreground="$($pal.TextMuted)" MaxWidth="330" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Name="PercentLabel" DockPanel.Dock="Right" Text="100%" FontFamily="Segoe UI"
                                   FontSize="11" FontWeight="SemiBold" Foreground="$($pal.TextMuted)"/>
                    </DockPanel>

                    <Border Name="ProgressTrack" Height="5" CornerRadius="2.5" Margin="0,5,0,12"
                            Background="$($pal.TrackBg)" ClipToBounds="True" FlowDirection="LeftToRight">
                        <Border Name="ProgressFill" Height="5" CornerRadius="2.5" HorizontalAlignment="Left" Width="$trackW">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="$($pal.TrackFillStart)" Offset="0"/>
                                    <GradientStop Color="$($pal.TrackFillEnd)" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                        </Border>
                    </Border>

                    <!-- Row 4: Pill Action Buttons -->
                    <StackPanel Name="ActionRow" Orientation="Horizontal" HorizontalAlignment="Right"/>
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
$progressTrack   = $window.FindName("ProgressTrack")
$progressFill    = $window.FindName("ProgressFill")
$actionRow       = $window.FindName("ActionRow")

$appTitleText.Text   = $Title
$justNowText.Text    = $T.JustNow
$headlineTextEl.Text = $headlineText
$sublineTextEl.Text  = if ($summaryText) { $summaryText } else { $Subtitle }
$script:StatusLabel.Text = $T.StatusDone

$workArea = [System.Windows.SystemParameters]::WorkArea
$window.Left = $workArea.Right - ($winWidth + 6)
$window.Top  = $workArea.Top + 14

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

function Add-PlayBadge($grid, [int]$sz = 28) {
    $circle = New-Object System.Windows.Controls.Border
    $circle.Width = $sz; $circle.Height = $sz
    $circle.CornerRadius = [System.Windows.CornerRadius]::new($sz / 2.0)
    $circle.Background = New-Brush $pal.VideoBadgeBg
    $circle.BorderBrush = New-Brush "#90FFFFFF"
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
    $outer.Width = 208
    $outer.Height = 252
    $outer.CornerRadius = [System.Windows.CornerRadius]::new(0)
    $outer.BorderThickness = [System.Windows.Thickness]::new(2)
    $outer.BorderBrush = New-Brush $pal.DeckFrameBrush
    $outer.Background = New-Brush $(if ($isLight) { "#FFFFFF" } else { "#1F232B" })
    $outer.Cursor = [System.Windows.Input.Cursors]::Hand

    $g = New-Object System.Windows.Controls.Grid
    $imgSrc = $null
    if ($item.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $item.ThumbnailPath 360 }
    elseif ($item.Kind -eq "Photo" -and $item.FilePath) { $imgSrc = Load-SafeBitmapImage $item.FilePath 360 }

    if ($imgSrc) {
        $ib = New-Object System.Windows.Media.ImageBrush($imgSrc)
        $ib.Stretch = [System.Windows.Media.Stretch]::UniformToFill
        $imgPanel = New-Object System.Windows.Controls.Border
        $imgPanel.Background = $ib
        $g.Children.Add($imgPanel) | Out-Null
        if ($item.Kind -eq "Video") { Add-PlayBadge $g 34 }
    } elseif ($item.Kind -eq "Text" -or $item.Kind -eq "Link") {
        $lg = New-Object System.Windows.Media.LinearGradientBrush
        $lg.StartPoint = [System.Windows.Point]::new(0, 0)
        $lg.EndPoint   = [System.Windows.Point]::new(1, 1)
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($pal.TextCardBgTop)), 0))) | Out-Null
        $lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($pal.TextCardBgBot)), 1))) | Out-Null
        $g.Background = $lg

        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Margin = [System.Windows.Thickness]::new(16, 18, 16, 16)
        $sp.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $hdr = New-Object System.Windows.Controls.Border
        $hdr.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $hdr.Padding = [System.Windows.Thickness]::new(8, 3, 8, 3)
        $hdr.Background = New-Brush $pal.CopyBg
        $hdr.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $hdr.Margin = [System.Windows.Thickness]::new(0, 0, 0, 12)
        $hdrTxt = New-Object System.Windows.Controls.TextBlock
        $hdrTxt.Text = if ($item.Kind -eq "Link") { "🔗  $($T.ExtLink)" } else { "📝  $($T.ExtText)" }
        $hdrTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $hdrTxt.FontSize = 12
        $hdrTxt.FontWeight = [System.Windows.FontWeights]::Bold
        $hdrTxt.Foreground = New-Brush $pal.CopyText
        $hdr.Child = $hdrTxt
        $sp.Children.Add($hdr) | Out-Null

        $previewTxt = if ($item.Kind -eq "Link") { $item.LinkUrl } else { ($item.TextContent -replace "\r?\n", " ").Trim() }
        if ($previewTxt.Length -gt 120) { $previewTxt = $previewTxt.Substring(0, 117) + "..." }
        $body = New-Object System.Windows.Controls.TextBlock
        $body.Text = $previewTxt
        $body.FontFamily = New-Object System.Windows.Media.FontFamily("Segoe UI")
        $body.FontSize = 13.5
        $body.FontWeight = [System.Windows.FontWeights]::Medium
        $body.Foreground = New-Brush $(if ($item.Kind -eq "Link") { $pal.CopyText } else { $pal.TextPrimary })
        $body.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $body.TextAlignment = [System.Windows.TextAlignment]::Center
        $body.FlowDirection = if ($previewTxt -match "[\u0590-\u05FF]") { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }
        $body.MaxHeight = 148
        $body.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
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
        $sp.Margin = [System.Windows.Thickness]::new(14)

        $pill = New-Object System.Windows.Controls.Border
        $pill.CornerRadius = [System.Windows.CornerRadius]::new(10)
        $pill.Padding = [System.Windows.Thickness]::new(14, 7, 14, 7)
        $pill.Background = New-Brush $badgeHex
        $pill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $pt = New-Object System.Windows.Controls.TextBlock
        $pt.Text = $ext; $pt.FontSize = 18; $pt.FontWeight = [System.Windows.FontWeights]::Bold; $pt.Foreground = [System.Windows.Media.Brushes]::White
        $pill.Child = $pt

        $fn = New-Object System.Windows.Controls.TextBlock
        $fn.Text = $item.FileName; $fn.FontSize = 13; $fn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $fn.Foreground = New-Brush $pal.TextPrimary; $fn.Margin = [System.Windows.Thickness]::new(0, 14, 0, 0)
        $fn.TextWrapping = [System.Windows.TextWrapping]::Wrap; $fn.TextAlignment = [System.Windows.TextAlignment]::Center
        $fn.MaxHeight = 64; $fn.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $sp.Children.Add($pill) | Out-Null
        $sp.Children.Add($fn) | Out-Null
        $g.Children.Add($sp) | Out-Null
    }

    # Perspective Depth Dimming Scrim (opaque black with animated Opacity = zero Z-Buffer alpha leak)
    $dimScrim = New-Object System.Windows.Controls.Border
    $dimScrim.Background = [System.Windows.Media.Brushes]::Black
    $dimScrim.Opacity = 0.0
    $dimScrim.IsHitTestVisible = $false
    $g.Children.Add($dimScrim) | Out-Null

    $outer.Child = $g
    return @{ Outer = $outer; Dim = $dimScrim }
}

# =========================================================================
# 6. Hero Stage Builder: 3D Cover Flow Carousel (2+) OR Single Card (1)
# =========================================================================
$script:cfItems = [System.Collections.Generic.List[object]]::new()
$script:activeCfIndex = 0
$script:viewport3d = $null

function Get-CoverFlowPose([int]$offset) {
    $abs = [Math]::Abs($offset)
    $sgn = if ($offset -lt 0) { -1.0 } elseif ($offset -gt 0) { 1.0 } else { 0.0 }

    switch ($abs) {
        0 { return @{ X = 0.0;         Y = 0.0; Z =  0.55; Angle = 0.0;             Scale = 1.00; Dim = 0.00; Interactive = $true } }
        1 { return @{ X = $sgn * 1.36; Y = 0.0; Z = -0.26; Angle = -$sgn * 41.0;    Scale = 0.88; Dim = 0.25; Interactive = $true } }
        2 { return @{ X = $sgn * 2.12; Y = 0.0; Z = -0.84; Angle = -$sgn * 46.5;    Scale = 0.78; Dim = 0.48; Interactive = $true } }
        3 { return @{ X = $sgn * 2.72; Y = 0.0; Z = -1.36; Angle = -$sgn * 50.5;    Scale = 0.70; Dim = 0.68; Interactive = $true } }
        default {
            return @{
                X = $sgn * (3.14 + 0.30 * ($abs - 3))
                Y = 0.0
                Z = -1.86 - 0.12 * ($abs - 3)
                Angle = -$sgn * 54.0
                Scale = 0.56
                Dim = 0.86
                Interactive = $false
            }
        }
    }
}

function Set-CoverFlowIndex([int]$targetIdx, [switch]$Instant) {
    if ($script:cfItems.Count -eq 0) { return }
    $clamped = [Math]::Max(0, [Math]::Min($script:cfItems.Count - 1, $targetIdx))
    $script:activeCfIndex = $clamped

    # Sort Viewport3D children on initial layout (painter's order, zero runtime flicker on anims)
    if ($Instant -and $script:viewport3d) {
        $light = $script:viewport3d.Children[0]
        $ordered = @($script:cfItems | Sort-Object { - [Math]::Abs($_.Index - $clamped) })
        $script:viewport3d.Children.Clear()
        $script:viewport3d.Children.Add($light) | Out-Null
        foreach ($cf in $ordered) {
            $script:viewport3d.Children.Add($cf.Visual3D) | Out-Null
        }
    }

    $dur = if ($Instant) { 1 } else { 240 }
    foreach ($cf in $script:cfItems) {
        $pose = Get-CoverFlowPose ($cf.Index - $clamped)
        $cf.BasePose = $pose
        $cf.Border.IsHitTestVisible = $pose.Interactive
        $cf.Border.BorderBrush = New-Brush $(if ($cf.Index -eq $clamped) { $pal.DeckFrameBrush } else { "#55FFFFFF" })

        if ($Instant) {
            $cf.Rot.Angle = $pose.Angle
            $cf.Scale.ScaleX = $pose.Scale; $cf.Scale.ScaleY = $pose.Scale; $cf.Scale.ScaleZ = $pose.Scale
            $cf.Trans.OffsetX = $pose.X; $cf.Trans.OffsetY = $pose.Y; $cf.Trans.OffsetZ = $pose.Z
            $cf.Dim.Opacity = $pose.Dim
        } else {
            Invoke-EaseAnim $cf.Rot   ([System.Windows.Media.Media3D.AxisAngleRotation3D]::AngleProperty) $pose.Angle $dur
            Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleXProperty) $pose.Scale $dur
            Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleYProperty) $pose.Scale $dur
            Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleZProperty) $pose.Scale $dur
            Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetXProperty) $pose.X $dur
            Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetYProperty) $pose.Y $dur
            Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetZProperty) $pose.Z $dur
            Invoke-EaseAnim $cf.Dim   ([System.Windows.UIElement]::OpacityProperty) $pose.Dim $dur
        }
    }

    $curItem = $script:cfItems[$clamped].Item
    $disp = if ($curItem.Kind -eq "Text") {
        ($curItem.TextContent -replace "\r?\n", " ").Trim()
    } else {
        $curItem.FileName
    }
    if ($disp.Length -gt 28) { $disp = $disp.Substring(0, 26) + "..." }
    $activeItemLabel.Text = "$disp  ($($clamped + 1)/$($script:cfItems.Count))"
    if ($prevBtn) { $prevBtn.Opacity = if ($clamped -le 0) { 0.35 } else { 1.0 } }
    if ($nextBtn) { $nextBtn.Opacity = if ($clamped -ge ($script:cfItems.Count - 1)) { 0.35 } else { 1.0 } }
}

function Trigger-CoverCardHover($cf, [bool]$entering) {
    $pose = $cf.BasePose
    if (-not $pose) { return }
    if ($entering) {
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleXProperty) ($pose.Scale * 1.09) 170
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleYProperty) ($pose.Scale * 1.09) 170
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetYProperty) ($pose.Y + 0.11) 170
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetZProperty) ($pose.Z + 0.14) 170
        Invoke-EaseAnim $cf.Dim   ([System.Windows.UIElement]::OpacityProperty) 0.0 160
        $cf.Border.BorderBrush = New-Brush $pal.DeckFrameHover

        $nameHint = if ($cf.Item.Kind -eq "Text") { ($cf.Item.TextContent -replace "\r?\n", " ").Trim() } else { $cf.Item.FileName }
        if ($nameHint.Length -gt 32) { $nameHint = $nameHint.Substring(0, 30) + "..." }
        $script:StatusLabel.Text = if ($cf.Item.Kind -eq "Text") { $T.HoverText -f $nameHint }
                                   elseif ($cf.Item.Kind -eq "Link") { $T.HoverLink -f $nameHint }
                                   else { $T.HoverItem -f $nameHint }
        $script:StatusLabel.Foreground = New-Brush $pal.DeckFrameHover
    } else {
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleXProperty) $pose.Scale 200
        Invoke-EaseAnim $cf.Scale ([System.Windows.Media.Media3D.ScaleTransform3D]::ScaleYProperty) $pose.Scale 200
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetYProperty) $pose.Y 200
        Invoke-EaseAnim $cf.Trans ([System.Windows.Media.Media3D.TranslateTransform3D]::OffsetZProperty) $pose.Z 200
        Invoke-EaseAnim $cf.Dim   ([System.Windows.UIElement]::OpacityProperty) $pose.Dim 200
        $cf.Border.BorderBrush = New-Brush $(if ($cf.Index -eq $script:activeCfIndex) { $pal.DeckFrameBrush } else { "#55FFFFFF" })
        Restore-StatusDefault
    }
}

if ($totalCount -gt 1) {
    # 3D Cover Flow Stage Container
    $stageWrap = New-Object System.Windows.Controls.Border
    $stageWrap.Height = 162
    $stageWrap.Width = 396
    $stageWrap.CornerRadius = [System.Windows.CornerRadius]::new(15)
    $stageWrap.Background = New-Brush $pal.StageBg
    $stageWrap.BorderBrush = New-Brush $pal.SurfaceBorder
    $stageWrap.BorderThickness = [System.Windows.Thickness]::new(1)
    $stageWrap.ClipToBounds = $true
    $stageWrap.FlowDirection = [System.Windows.FlowDirection]::LeftToRight

    $vp = New-Object System.Windows.Controls.Viewport3D
    $vp.ClipToBounds = $true
    $vp.IsHitTestVisible = $true

    $cam = New-Object System.Windows.Media.Media3D.PerspectiveCamera
    $cam.Position = [System.Windows.Media.Media3D.Point3D]::new(0, 0, 5.4)
    $cam.LookDirection = [System.Windows.Media.Media3D.Vector3D]::new(0, 0, -1)
    $cam.UpDirection = [System.Windows.Media.Media3D.Vector3D]::new(0, 1, 0)
    $cam.FieldOfView = 36
    $vp.Camera = $cam

    $lightVis = New-Object System.Windows.Media.Media3D.ModelVisual3D
    $lightVis.Content = New-Object System.Windows.Media.Media3D.AmbientLight([System.Windows.Media.Colors]::White)
    $vp.Children.Add($lightVis) | Out-Null

    $sharedMesh = New-Object System.Windows.Media.Media3D.MeshGeometry3D
    foreach ($p in @(
        [System.Windows.Media.Media3D.Point3D]::new(-1.04, -1.26, 0),
        [System.Windows.Media.Media3D.Point3D]::new( 1.04, -1.26, 0),
        [System.Windows.Media.Media3D.Point3D]::new( 1.04,  1.26, 0),
        [System.Windows.Media.Media3D.Point3D]::new(-1.04,  1.26, 0)
    )) { $sharedMesh.Positions.Add($p) }
    foreach ($uv in @(
        [System.Windows.Point]::new(0, 1),
        [System.Windows.Point]::new(1, 1),
        [System.Windows.Point]::new(1, 0),
        [System.Windows.Point]::new(0, 0)
    )) { $sharedMesh.TextureCoordinates.Add($uv) }
    foreach ($ti in @(0, 1, 2, 0, 2, 3)) { $sharedMesh.TriangleIndices.Add($ti) }

    for ($i = 0; $i -lt $totalCount; $i++) {
        $item = $script:bannerItems[$i]
        $visParts = Build-CoverFlowVisual $item

        $v2d = New-Object System.Windows.Media.Media3D.Viewport2DVisual3D
        $v2d.Geometry = $sharedMesh
        $mat = New-Object System.Windows.Media.Media3D.DiffuseMaterial([System.Windows.Media.Brushes]::White)
        [System.Windows.Media.Media3D.Viewport2DVisual3D]::SetIsVisualHostMaterial($mat, $true)
        $v2d.Material = $mat
        $v2d.Visual = $visParts.Outer

        $rotAxis = New-Object System.Windows.Media.Media3D.AxisAngleRotation3D([System.Windows.Media.Media3D.Vector3D]::new(0, 1, 0), 0)
        $rotT    = New-Object System.Windows.Media.Media3D.RotateTransform3D($rotAxis)
        $scaleT  = New-Object System.Windows.Media.Media3D.ScaleTransform3D(1, 1, 1)
        $transT  = New-Object System.Windows.Media.Media3D.TranslateTransform3D(0, 0, 0)
        $tg      = New-Object System.Windows.Media.Media3D.Transform3DGroup
        $tg.Children.Add($rotT)   | Out-Null
        $tg.Children.Add($scaleT) | Out-Null
        $tg.Children.Add($transT) | Out-Null
        $v2d.Transform = $tg

        $vp.Children.Add($v2d) | Out-Null

        $cfMeta = @{
            Index    = $i
            Item     = $item
            Visual3D = $v2d
            Border   = $visParts.Outer
            Dim      = $visParts.Dim
            Rot      = $rotAxis
            Scale    = $scaleT
            Trans    = $transT
            BasePose = $null
        }
        $visParts.Outer.Tag = $cfMeta
        $script:cfItems.Add($cfMeta) | Out-Null
        $script:deckCards.Add($cfMeta) | Out-Null

        $visParts.Outer.Add_MouseEnter({
            param($s, $e)
            Trigger-CoverCardHover $s.Tag $true
        })
        $visParts.Outer.Add_MouseLeave({
            param($s, $e)
            Trigger-CoverCardHover $s.Tag $false
        })
        $visParts.Outer.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            Invoke-SingleItemAction $m.Item -visualBorder $s -restoreBorderHex $pal.DeckFrameHover
        })
        $visParts.Outer.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            $m = $s.Tag
            Invoke-RightClickCopyItem $m.Item $s $pal.DeckFrameBrush
        })
    }

    $script:viewport3d = $vp
    $stageWrap.Child = $vp

    # Wheel scroll slides the Cover Flow smoothly
    $stageWrap.Add_PreviewMouseWheel({
        param($s, $e)
        $e.Handled = $true
        $delta = if ($e.Delta -lt 0) { 1 } else { -1 }
        Set-CoverFlowIndex ($script:activeCfIndex + $delta)
    })

    $heroHost.Children.Add($stageWrap) | Out-Null

    # Navigation Row & Drawer Toggle Pill
    $carouselNavRow.Visibility = [System.Windows.Visibility]::Visible
    $breakdownLabel.Text = $breakdown
    $breakdownPill.ToolTip = $T.ExpandTip

    $prevBtn.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true
        Set-CoverFlowIndex ($script:activeCfIndex - 1)
    })
    $nextBtn.Add_MouseLeftButtonUp({
        param($s, $e)
        $e.Handled = $true
        Set-CoverFlowIndex ($script:activeCfIndex + 1)
    })
    $prevBtn.Add_MouseEnter({ $prevBtn.Background = New-Brush $pal.PillHover })
    $prevBtn.Add_MouseLeave({ $prevBtn.Background = New-Brush $pal.PillBg })
    $nextBtn.Add_MouseEnter({ $nextBtn.Background = New-Brush $pal.PillHover })
    $nextBtn.Add_MouseLeave({ $nextBtn.Background = New-Brush $pal.PillBg })

    $initialIdx = if ($totalCount -ge 3) { [Math]::Min([Math]::Floor($totalCount / 2), 3) } else { 0 }
    Set-CoverFlowIndex $initialIdx -Instant
} else {
    # Single Item Hero Showcase (Left-click = Open/Copy, Right-click = Immediate Copy)
    $single = $script:bannerItems[0]

    if ($single.Kind -in @("Photo", "Video")) {
        $imgSrc = $null
        if ($single.ThumbnailPath) { $imgSrc = Load-SafeBitmapImage $single.ThumbnailPath 360 }
        elseif ($single.Kind -eq "Photo" -and $single.FilePath) { $imgSrc = Load-SafeBitmapImage $single.FilePath 360 }

        $mediaScale = New-Object System.Windows.Media.ScaleTransform(1.0, 1.0)
        $mediaCard = New-Object System.Windows.Controls.Border
        $mediaCard.Height = 118
        $mediaCard.CornerRadius = [System.Windows.CornerRadius]::new(14)
        $mediaCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $mediaCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $mediaCard.Background = New-Brush $(if ($isLight) { "#E5EAF2" } else { "#14161A" })
        $mediaCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $mediaCard.ToolTip = $T.RightClickHint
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
        $mediaCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag.Item
        })
        $mediaCard.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-RightClickCopyItem $s.Tag.Item $s $pal.SurfaceBorder
        })

        $heroHost.Children.Add($mediaCard) | Out-Null
    } elseif ($single.Kind -eq "Text" -or $single.Kind -eq "Link") {
        $textCard = New-Object System.Windows.Controls.Border
        $textCard.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
        $textCard.CornerRadius = [System.Windows.CornerRadius]::new(13)
        $textCard.Background = New-Brush $pal.SurfaceGlass
        $textCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $textCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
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
        $tb.Foreground = New-Brush $(if ($single.Kind -eq "Link") { $pal.CopyText } else { $pal.TextPrimary })
        $tb.FlowDirection = if ($rawDisplay -match "[\u0590-\u05FF]") { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }
        $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $sv.Content = $tb
        $textCard.Child = $sv

        $textCard.Tag = $single
        $textCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag -visualBorder $s -restoreBorderHex $pal.SurfaceBorder
        })
        $textCard.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-RightClickCopyItem $s.Tag $s $pal.SurfaceBorder
        })

        $heroHost.Children.Add($textCard) | Out-Null
    } else {
        $imgSrc = if ($single.ThumbnailPath) { Load-SafeBitmapImage $single.ThumbnailPath 340 } else { $null }
        $fileCard = New-Object System.Windows.Controls.Border
        $fileCard.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
        $fileCard.CornerRadius = [System.Windows.CornerRadius]::new(13)
        $fileCard.Background = New-Brush $pal.SurfaceGlass
        $fileCard.BorderBrush = New-Brush $pal.SurfaceBorder
        $fileCard.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $fileCard.Cursor = [System.Windows.Input.Cursors]::Hand
        $fileCard.ToolTip = $T.RightClickHint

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
            $bt.Text = $ext; $bt.FontWeight = [System.Windows.FontWeights]::Bold; $bt.FontSize = 11; $bt.Foreground = New-Brush $pal.CopyText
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
        $fileCard.Add_MouseLeftButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-SingleItemAction $s.Tag
        })
        $fileCard.Add_PreviewMouseRightButtonUp({
            param($s, $e)
            $e.Handled = $true
            Invoke-RightClickCopyItem $s.Tag $s $pal.SurfaceBorder
        })

        $heroHost.Children.Add($fileCard) | Out-Null
    }
}

# =========================================================================
# 7. Populate Collapsible Drawer Rows (Each supports Left Open & Right Copy)
# =========================================================================
if ($totalCount -gt 1) {
    foreach ($rowItem in $script:bannerItems) {
        $rBorder = New-Object System.Windows.Controls.Border
        $rBorder.CornerRadius = [System.Windows.CornerRadius]::new(8)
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
                Flash-StatusSuccess $(if ($m.Item.Kind -eq "Text") { $T.TextCopied } else { $T.CopiedNote })
            }
        })
        $rActions.Children.Add($miniCopyBtn) | Out-Null

        if ($rowItem.Kind -ne "Text" -or $rowItem.FilePath) {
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
# 8. Action Pill Buttons (Copy | Save As... | Open / Open All)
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

$copyBtnLabel = if ($totalCount -eq 1 -and $script:bannerItems[0].Kind -eq "Text") { $T.CopyText } else { $T.Copy }
$hasTrailingButtons = ($diskFiles.Count -gt 0 -or $linkItems.Count -gt 0)
$copyMeta = New-ActionPill $copyBtnLabel $pal.CopyBg $pal.CopyHover $pal.CopyBorder $pal.CopyText $hasTrailingButtons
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
# 9. Window Events, Entrance Animation & Auto-Close Timer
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

    $rootGrid.Opacity = 0.0
    Invoke-EaseAnim $rootGrid ([System.Windows.UIElement]::OpacityProperty) 1.0 240
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleXProperty) 1.0 260
    Invoke-EaseAnim $cardScale ([System.Windows.Media.ScaleTransform]::ScaleYProperty) 1.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::XProperty) 0.0 260
    Invoke-EaseAnim $cardSlide ([System.Windows.Media.TranslateTransform]::YProperty) 0.0 260

    $trackActual = if ($progressTrack) { $progressTrack.ActualWidth } else { 0 }
    if ($trackActual -le 100) { $trackActual = [double]$trackW }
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
