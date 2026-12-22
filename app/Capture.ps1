function Initialize-AuctionCapture {
    if ((Test-Path variable:script:auctionCaptureInitialized) -and $script:auctionCaptureInitialized) { return }
    if ($PSVersionTable.PSEdition -ne 'Desktop') {
        throw 'Start the advisor in Windows PowerShell 5.1 (powershell.exe).'
    }

    Add-Type -AssemblyName System.Drawing, System.Windows.Forms, System.Runtime.WindowsRuntime -ErrorAction Stop
    if (-not ('AuctionTycoonCapture.ScreenTools' -as [type])) {
        Add-Type -ReferencedAssemblies 'System.Drawing', 'System.Windows.Forms' -ErrorAction Stop -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace AuctionTycoonCapture
{
    public static class ScreenTools
    {
        [DllImport("user32.dll")]
        private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

        public static void EnablePhysicalPixels()
        {
            try { SetThreadDpiAwarenessContext(new IntPtr(-4)); }
            catch (EntryPointNotFoundException) { }
        }

        public static Rectangle SelectRegion()
        {
            using (var selector = new RegionSelector())
            {
                return selector.ShowDialog() == DialogResult.OK
                    ? selector.RegionOnScreen
                    : Rectangle.Empty;
            }
        }

        public static void ApplyBrightTextMask(Bitmap bitmap, int threshold)
        {
            ConvertTextPixels(bitmap, threshold);
        }

        // A colored tier letter may be invisible in standard grayscale. Keep
        // its brightest channel and antialiasing for the second OCR pass.
        public static void ApplyColorTextMask(Bitmap bitmap)
        {
            ConvertTextPixels(bitmap, null);
        }

        private static void ConvertTextPixels(Bitmap bitmap, int? threshold)
        {
            var box = new Rectangle(Point.Empty, bitmap.Size);
            var data = bitmap.LockBits(box, System.Drawing.Imaging.ImageLockMode.ReadWrite,
                System.Drawing.Imaging.PixelFormat.Format32bppRgb);
            try
            {
                var pixels = new byte[bitmap.Width * 4];
                for (int y = 0; y < bitmap.Height; y++)
                {
                    var row = IntPtr.Add(data.Scan0, y * data.Stride);
                    Marshal.Copy(row, pixels, 0, pixels.Length);
                    for (int i = 0; i < pixels.Length; i += 4)
                    {
                        // White and yellow text retain strong red and green channels.
                        byte mono = threshold.HasValue
                            ? (Math.Min(pixels[i + 1], pixels[i + 2]) >= threshold.Value ? (byte)0 : (byte)255)
                            : Math.Max(pixels[i], Math.Max(pixels[i + 1], pixels[i + 2]));
                        pixels[i] = pixels[i + 1] = pixels[i + 2] = mono;
                    }
                    Marshal.Copy(pixels, 0, row, pixels.Length);
                }
            }
            finally { bitmap.UnlockBits(data); }
        }
    }

    internal sealed class RegionSelector : Form
    {
        private Point anchor;
        private Rectangle selection;
        private bool dragging;

        public Rectangle RegionOnScreen { get; private set; }

        public RegionSelector()
        {
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            Bounds = SystemInformation.VirtualScreen;
            BackColor = Color.FromArgb(20, 31, 45);
            Opacity = 0.46;
            Cursor = Cursors.Cross;
            DoubleBuffered = true;
        }

        protected override bool ProcessCmdKey(ref Message message, Keys keyData)
        {
            if (keyData != Keys.Escape) return base.ProcessCmdKey(ref message, keyData);
            DialogResult = DialogResult.Cancel;
            return true;
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;
            anchor = e.Location;
            selection = Rectangle.Empty;
            dragging = true;
            Capture = true;
            Invalidate();
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            if (!dragging) return;
            UpdateSelection(e.Location);
            Invalidate();
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            if (!dragging || e.Button != MouseButtons.Left) return;
            UpdateSelection(e.Location);
            dragging = false;
            Capture = false;
            if (selection.Width < 32 || selection.Height < 16) return;
            RegionOnScreen = RectangleToScreen(selection);
            DialogResult = DialogResult.OK;
        }

        private void UpdateSelection(Point cursor)
        {
            var rectangle = Rectangle.FromLTRB(
                Math.Min(anchor.X, cursor.X), Math.Min(anchor.Y, cursor.Y),
                Math.Max(anchor.X, cursor.X), Math.Max(anchor.Y, cursor.Y));
            selection = Rectangle.Intersect(ClientRectangle, rectangle);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            if (selection.IsEmpty) return;
            using (var outline = new Pen(Color.White, 3))
            {
                outline.DashStyle = DashStyle.Dash;
                e.Graphics.DrawRectangle(outline, selection);
            }
        }
    }
}
'@
    }

    [AuctionTycoonCapture.ScreenTools]::EnablePhysicalPixels()
    $script:auctionOcrType = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]
    $script:auctionResultType = [Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType=WindowsRuntime]
    $script:auctionLanguageType = [Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime]
    $script:auctionBitmapType = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $script:auctionPixelFormat = [Windows.Graphics.Imaging.BitmapPixelFormat, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $script:auctionAlphaMode = [Windows.Graphics.Imaging.BitmapAlphaMode, Windows.Graphics.Imaging, ContentType=WindowsRuntime]
    $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and
        $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    } | Select-Object -First 1
    $script:auctionOcrAsTask = $asTask.MakeGenericMethod($script:auctionResultType)
    $script:auctionCaptureInitialized = $true
}

function Get-AuctionOcrLanguages {
    Initialize-AuctionCapture
    $script:auctionOcrType::AvailableRecognizerLanguages | Select-Object -ExpandProperty LanguageTag
}

function New-AuctionOcrEngine {
    param([string] $LanguageTag = 'zh-Hans-CN')

    Initialize-AuctionCapture
    $language = $script:auctionLanguageType::new($LanguageTag)
    if (-not $script:auctionOcrType::IsLanguageSupported($language)) {
        $available = (Get-AuctionOcrLanguages) -join ', '
        throw "Windows OCR language $LanguageTag is unavailable. Installed languages: $available"
    }
    $engine = $script:auctionOcrType::TryCreateFromLanguage($language)
    if ($null -eq $engine) { throw "Windows OCR could not start for language $LanguageTag." }
    return $engine
}

function Select-AuctionCaptureRegion {
    Initialize-AuctionCapture
    $region = [AuctionTycoonCapture.ScreenTools]::SelectRegion()
    if (-not $region.IsEmpty) { return $region }
}

function Read-AuctionBitmapText {
    param(
        [Parameter(Mandatory)][System.Drawing.Bitmap] $Bitmap,
        [Parameter(Mandatory)] $Engine,
        [ValidateRange(0.1, 4)][double] $Scale = 1.5
    )

    Initialize-AuctionCapture
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $maxDimension = $script:auctionOcrType::MaxImageDimension
    $pixelScale = [Math]::Sqrt(3000000 / ([double]$Bitmap.Width * $Bitmap.Height))
    $actualScale = [Math]::Min($Scale, [Math]::Min($pixelScale, $maxDimension / [double][Math]::Max($Bitmap.Width, $Bitmap.Height)))
    $width = [Math]::Max(1, [int][Math]::Floor($Bitmap.Width * $actualScale))
    $height = [Math]::Max(1, [int][Math]::Floor($Bitmap.Height * $actualScale))
    $image = $Bitmap
    $ocrBitmap = $null
    try {
        if ($width -ne $Bitmap.Width -or $height -ne $Bitmap.Height -or
            $Bitmap.PixelFormat -ne [System.Drawing.Imaging.PixelFormat]::Format32bppRgb) {
            $image = [System.Drawing.Bitmap]::new($width, $height, [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
            $graphics = [System.Drawing.Graphics]::FromImage($image)
            try {
                $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBilinear
                $graphics.DrawImage($Bitmap, 0, 0, $width, $height)
            }
            finally { $graphics.Dispose() }
        }

        $bounds = [System.Drawing.Rectangle]::new(0, 0, $width, $height)
        $locked = $image.LockBits($bounds, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, $image.PixelFormat)
        try {
            $rowSize = $width * 4
            $pixels = [byte[]]::new($rowSize * $height)
            if ($locked.Stride -eq $rowSize) {
                [System.Runtime.InteropServices.Marshal]::Copy($locked.Scan0, $pixels, 0, $pixels.Length)
            }
            else {
                for ($row = 0; $row -lt $height; $row++) {
                    $source = [IntPtr]::Add($locked.Scan0, $row * $locked.Stride)
                    [System.Runtime.InteropServices.Marshal]::Copy($source, $pixels, $row * $rowSize, $rowSize)
                }
            }
        }
        finally { $image.UnlockBits($locked) }

        $buffer = [System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions]::AsBuffer($pixels)
        $ocrBitmap = $script:auctionBitmapType::new($script:auctionPixelFormat::Bgra8, $width, $height, $script:auctionAlphaMode::Ignore)
        $ocrBitmap.CopyFromBuffer($buffer)
        $operation = $Engine.RecognizeAsync($ocrBitmap)
        $task = $script:auctionOcrAsTask.Invoke($null, @($operation))
        $result = $task.GetAwaiter().GetResult()

        $scaleX = $Bitmap.Width / [double]$width
        $scaleY = $Bitmap.Height / [double]$height
        $lines = foreach ($line in $result.Lines) {
            $left = [double]$width
            $top = [double]$height
            $right = 0.0
            $bottom = 0.0
            foreach ($word in $line.Words) {
                $rect = $word.BoundingRect
                $left = [Math]::Min($left, $rect.X)
                $top = [Math]::Min($top, $rect.Y)
                $right = [Math]::Max($right, $rect.X + $rect.Width)
                $bottom = [Math]::Max($bottom, $rect.Y + $rect.Height)
            }
            if ($right -le $left -or $bottom -le $top) { continue }
            $x = [int][Math]::Floor($left * $scaleX)
            $y = [int][Math]::Floor($top * $scaleY)
            [pscustomobject]@{
                Text = $line.Text
                X = $x
                Y = $y
                Width = [int][Math]::Ceiling($right * $scaleX) - $x
                Height = [int][Math]::Ceiling($bottom * $scaleY) - $y
            }
        }

        [pscustomobject]@{
            Text = $result.Text
            Lines = @($lines | Where-Object { $null -ne $_ })
            ElapsedMs = $timer.ElapsedMilliseconds
        }
    }
    finally {
        if ($null -ne $ocrBitmap) { $ocrBitmap.Dispose() }
        if ($image -ne $Bitmap) { $image.Dispose() }
    }
}

function New-AuctionScreenBitmap {
    param([Parameter(Mandatory)][System.Drawing.Rectangle]$Region)
    Initialize-AuctionCapture
    $desktop = [System.Windows.Forms.SystemInformation]::VirtualScreen
    if ($Region.Width -lt 32 -or $Region.Height -lt 16 -or -not $desktop.Contains($Region)) {
        throw 'The capture region is outside the desktop or too small.'
    }
    $bitmap = [System.Drawing.Bitmap]::new($Region.Width, $Region.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try { $graphics.CopyFromScreen($Region.Location,[System.Drawing.Point]::Empty,$Region.Size) }
        finally { $graphics.Dispose() }
        return $bitmap
    } catch {
        $bitmap.Dispose()
        throw
    }
}

function Read-AuctionScreenText {
    param(
        [Parameter(Mandatory)][System.Drawing.Rectangle] $Region,
        [Parameter(Mandatory)] $Engine,
        [ValidateRange(0.1, 4)][double] $Scale = 3.5,
        [ValidateSet('Text','Amount','Range')][string] $Profile = 'Text',
        $DigitsEngine
    )

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $bitmap = New-AuctionScreenBitmap -Region $Region
    try {
        $result = Read-AuctionCaptureBitmap -Bitmap $bitmap -Engine $Engine -Scale $Scale -Profile $Profile -DigitsEngine $DigitsEngine
        $result.ElapsedMs = $timer.ElapsedMilliseconds
        return $result
    }
    finally { $bitmap.Dispose() }
}

function Read-AuctionCaptureBitmap {
    param(
        [Parameter(Mandatory)][System.Drawing.Bitmap] $Bitmap,
        [Parameter(Mandatory)] $Engine,
        [ValidateRange(0.1, 4)][double] $Scale = 3.5,
        [ValidateSet('Text','Amount','Range')][string] $Profile = 'Text',
        $DigitsEngine,
        [ValidateRange(0, 255)][int] $RangeThreshold = 215
    )

    $result = Read-AuctionBitmapText -Bitmap $Bitmap -Engine $Engine -Scale $Scale
    $alternates = @()
    if ($Profile -ne 'Text') {
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $mask = $Bitmap.Clone([System.Drawing.Rectangle]::new([System.Drawing.Point]::Empty, $Bitmap.Size),
            [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
        try {
            if ($Profile -eq 'Range') {
                [AuctionTycoonCapture.ScreenTools]::ApplyBrightTextMask($mask, $RangeThreshold)
                $alternates = @(Read-AuctionBitmapText -Bitmap $mask -Engine $Engine -Scale 3.5)
            } else {
                [AuctionTycoonCapture.ScreenTools]::ApplyBrightTextMask($mask, 130)
                if ($null -eq $DigitsEngine) { $DigitsEngine = $Engine }
                $alternates = @(Read-AuctionBitmapText -Bitmap $mask -Engine $DigitsEngine -Scale 1.5)
            }
        } finally { $mask.Dispose() }
        $result.ElapsedMs += $timer.ElapsedMilliseconds
    }
    $result | Add-Member -NotePropertyName Alternates -NotePropertyValue $alternates -PassThru
}
