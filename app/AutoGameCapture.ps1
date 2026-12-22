function Initialize-AuctionGameCapture {
    Initialize-AuctionCapture
    if ('AuctionGameCapture.WindowReader' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;

namespace AuctionGameCapture
{
    public static class WindowReader
    {
        private static readonly long[] MinimumLabel = {
            0, 0, 0x7636cff1ff0L, 0xfe3667f1ff0L, 0x1df3fe358ff0L, 0x1dfbfefddff8L,
            0x5b8307fdff8L, 0x7bb3737cff0L, 0x6b3b3368ff8L, 0x6f1ff7f87f8L,
            0x659ff7fcff8L, 0, 0
        };
        private static readonly long[][] Attempts = {
            new long[] { 0xc00,0x1c00,0x1f00,0x1fc0,0x1fc0,0x1e40,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0x1c00,0,0 },
            new long[] { 0x200,0x1f00,0x3fc0,0x7fe0,0x70f0,0x7050,0x7800,0x3c00,0x1c00,0x1f00,0xf80,0x7c0,0x3e0,0x1e0,0x7ff0,0x7ff0,0,0 },
            new long[] { 0xf00,0x1fc0,0x7ff0,0x78f0,0x7060,0x7800,0x3c00,0x1f00,0x1f80,0x3f00,0x7000,0x7000,0x7040,0x78e0,0x3fe0,0x3fe0,0,0 },
            new long[] { 0x3c00,0x3c00,0x3e00,0x1f00,0x1f80,0x1fc0,0x1dc0,0x1dc0,0x3cf0,0x3c70,0x3c70,0xfff8,0x7ff0,0x7fd0,0x3c00,0x3800,0,0 },
            new long[] { 0x1fc0,0x1fe0,0x1f0,0x70,0x70,0x70,0x1ff0,0x3ff0,0x3c00,0x3800,0x3800,0x3800,0x3800,0x3ff0,0x1fe0,0x300,0,0 }
        };
        private static readonly long[][] Settlement = {
            new long[] { 0,0x1c1c79e701f73fL,0x3c7f39e707f77fL,0x7cffb9e70ff77fL,0x7de3b9e70e3773L,
                0xfdc199e60c3773L,0,0,0,0xdcf79ffe0ff773L,0x9cff1f7c07f77fL,0x1c3e0f3c03f73fL,0 },
            new long[] { 0,0,0xfffc7e380fddfcL,0xfffcff381fdffcL,0xfffee7b83cdf9cL,0x300fc3b838df9cL,
                0,0,0,0,0,0x307e1c3007dcfcL,0 }
        };
        private static readonly long[][] CountdownDigits = {
            new long[] {0,0,0,0x1fc0,0x3fc0,0x70f0,0xf070,0xc030,0xc030,0xc03c,0xc03c,0xc03c,0xc03c,0xc03c,0xc03c,0xc03c,0xc03c,0xf030,0xf030,0x30f0,0x30f0,0x1fc0,0xfc0,0},
            new long[] {0,0,0,0x3c00,0x3e00,0x3f00,0x3fc0,0x3fe0,0x3fe0,0x3e60,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0x3e00,0,0},
            new long[] {0,0,0,0x1f80,0x7fe0,0xfff0,0xfff0,0xf9f8,0xf0f8,0xf070,0xf800,0xfc00,0x7c00,0x3f00,0x1f80,0xfc0,0x7e0,0x3f0,0xfff8,0x1fff8,0x1fff8,0xfff8,0,0},
            new long[] {0,0,0,0x1fc0,0x7fe0,0xfff0,0xfff8,0xf8f8,0xf060,0xf800,0x7f00,0x3f80,0x3f80,0x7fc0,0xfc00,0xf000,0x1f060,0x1f8f8,0xfff8,0xfff0,0xfff0,0x3fe0,0,0},
            new long[] {0,0,0,0x7e00,0x7e00,0x7f00,0x7f00,0x7f80,0x7fc0,0x7fc0,0x7fe0,0x7df0,0x7cf0,0x7cf8,0xfcf8,0x1fffc,0x1fffc,0x1fffc,0x1fffc,0x7c00,0x7c00,0x7c00,0,0},
            new long[] {0,0,0,0xfff0,0xfff0,0xfff0,0xfff0,0xf0,0xf0,0x1ef8,0x3ff8,0xfff8,0xfff8,0x1fdf8,0x1f000,0x1f000,0x1f060,0x1f8f8,0xfff8,0xfff0,0x7ff0,0x3fc0,0,0},
            new long[] {0,0,0x1fc0,0x7fe0,0xfff0,0xfff8,0x1f0f8,0x207c,0x7c,0x1f7c,0x7ffc,0xfffc,0x1fffc,0x1f8fc,0x1f07c,0x1f07c,0x1f07c,0x1f8fc,0x1fff8,0xfff8,0x7ff0,0x3fc0,0,0},
            new long[] {0,0,0x1fffc,0x1fffc,0x1fffc,0x1fffc,0x1f800,0xf800,0x7c00,0x3e00,0x3e00,0x1f00,0x1f00,0xf80,0xf80,0xfc0,0x7c0,0x7c0,0x7c0,0x7e0,0x7e0,0x3e0,0,0},
            new long[] {0,0,0,0x1fc0,0x7fe0,0x7ff0,0xf9f0,0xf0f8,0xf0f8,0xf8f0,0x7ff0,0x3fe0,0x3fc0,0x7ff0,0xf9f8,0xf0f8,0x1f078,0xf0f8,0xfdf8,0xfff0,0x7ff0,0x3fc0,0}
        };

        [StructLayout(LayoutKind.Sequential)]
        private struct Rect { public int Left, Top, Right, Bottom; }

        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
        [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(Point point);
        [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr hwnd, uint type);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
        private delegate bool EnumerateWindow(IntPtr hwnd, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumerateWindow callback, IntPtr data);

        public static IntPtr FindGameWindow(uint pid)
        {
            IntPtr best = IntPtr.Zero;
            long area = 0;
            EnumWindows(delegate(IntPtr hwnd, IntPtr data)
            {
                uint windowPid;
                GetWindowThreadProcessId(hwnd, out windowPid);
                if (windowPid != pid || !IsWindowVisible(hwnd)) return true;
                Rectangle bounds = ClientBounds(hwnd);
                long size = (long)bounds.Width * bounds.Height;
                if (size > area) { area = size; best = hwnd; }
                return true;
            }, IntPtr.Zero);
            return best;
        }

        public static Rectangle ClientBounds(IntPtr hwnd)
        {
            Rect dimensions;
            var origin = Point.Empty;
            if (!GetClientRect(hwnd, out dimensions) || !ClientToScreen(hwnd, ref origin)) return Rectangle.Empty;
            return new Rectangle(origin.X, origin.Y, dimensions.Right - dimensions.Left, dimensions.Bottom - dimensions.Top);
        }

        public static int HighlightedCluePhase(Bitmap image)
        {
            int[] centers = { 450, 640, 828 };
            int[] scores = new int[centers.Length];
            for (int index = 0; index < centers.Length; index++)
            {
                for (int dy = -37; dy <= 37; dy += 2)
                    for (int dx = -37; dx <= 37; dx += 2)
                    {
                        int distance = dx * dx + dy * dy;
                        if (distance < 23 * 23 || distance > 37 * 37) continue;
                        Color p = image.GetPixel(centers[index] + dx, 370 + dy);
                        if (p.R >= 210 && p.G >= 150 && p.B <= p.R * 0.58) scores[index]++;
                    }
            }
            int best = 0, second = 0, active = -1;
            for (int i = 0; i < scores.Length; i++)
            {
                if (scores[i] > best) { second = best; best = scores[i]; active = i; }
                else if (scores[i] > second) second = scores[i];
            }
            return best >= 22 && best >= second * 1.6 ? active : -1;
        }

        public static IntPtr CoveringWindow(IntPtr hwnd, Rectangle bounds)
        {
            // Only test areas used by the advisor. A floating panel over unused margins is allowed.
            var critical = new[] {
                new Point(480, 45), new Point(640, 46), new Point(770, 41),
                new Point(369, 126), new Point(562, 126),
                new Point(203, 184), new Point(420, 182), new Point(702, 180),
                new Point(201, 398), new Point(422, 395), new Point(697, 400),
                new Point(204, 581), new Point(421, 581), new Point(695, 579),
                new Point(1085, 123), new Point(1087, 191), new Point(1088, 340),
                new Point(1042, 618), new Point(1110, 665)
            };
            foreach (var p in critical)
            {
                var location = new Point(bounds.X + (int)((long)p.X * bounds.Width / 1280),
                    bounds.Y + (int)((long)p.Y * bounds.Height / 720));
                IntPtr target = WindowFromPoint(location);
                if (target == IntPtr.Zero) return new IntPtr(-1);
                IntPtr root = GetAncestor(target, 2);
                if (target != hwnd && root != hwnd) return root != IntPtr.Zero ? root : target;
            }
            return IntPtr.Zero;
        }

        private static int Population(long bits)
        {
            int ones = 0;
            while (bits != 0) { bits &= bits - 1; ones++; }
            return ones;
        }

        private static bool IsCountdownInk(Color p)
        {
            return p.R > 155 && ((p.B > 105 && p.G > 80) || (p.R > p.G * 1.84 && p.R > p.B * 1.47));
        }

        private static double FingerprintScore(Bitmap image, long[] fingerprint, int width,
            int left, int top, int step, int mode)
        {
            int common = 0, total = 0;
            for (int y = 0; y < fingerprint.Length; y++)
            {
                long sample = 0;
                for (int x = 0; x < width; x++)
                {
                    Color p = image.GetPixel(left + x * step, top + y * step);
                    int minimum = Math.Min(p.R, Math.Min(p.G, p.B));
                    bool on = mode == 1
                        ? p.R > 205 && p.G > 127 && p.B < p.R * 0.53 && p.R >= p.G * 1.12
                        : mode == 2 ? minimum > 110 || (p.R > 145 && p.G > 105)
                        : mode == 3 ? IsCountdownInk(p) : minimum > 165;
                    if (on) sample |= 1L << x;
                }
                common += Population(sample & fingerprint[y]);
                total += Population(sample | fingerprint[y]);
            }
            return total == 0 ? 0 : (double)common / total;
        }

        public static bool HasMinimumButton(Bitmap image)
        {
            for (int y = -2; y <= 2; y++)
            for (int x = -3; x <= 3; x++)
                if (FingerprintScore(image, MinimumLabel, 48, 830 + x, 653 + y, 2, 0) >= 0.68) return true;
            return false;
        }

        public static bool HasSettlement(Bitmap image)
        {
            foreach (long[] sample in Settlement)
                for (int y = -3; y <= 3; y++)
                for (int x = -3; x <= 3; x++)
                    if (FingerprintScore(image, sample, 56, 554 + x, 107 + y, 3, 2) >= 0.64) return true;
            return false;
        }

        public static int ReadAttempts(Bitmap image)
        {
            double best = 0, next = 0;
            int digit = -1;
            for (int i = 0; i < Attempts.Length; i++)
            {
                double score = 0;
                for (int y = -2; y <= 2; y++)
                for (int x = -3; x <= 3; x++)
                    score = Math.Max(score, FingerprintScore(image, Attempts[i], 20, 1038 + x, 608 + y, 1, 1));
                if (score > best) { next = best; best = score; digit = i + 1; }
                else next = Math.Max(next, score);
            }
            return best >= 0.67 && best - next >= 0.09 ? digit : -1;
        }

        public static int CountdownWidth(Bitmap image)
        {
            int left = 658, right = 618;
            for (int x = 619; x <= 657; x++)
            {
                int ink = 0;
                for (int y = 28; y <= 56; y++)
                    if (IsCountdownInk(image.GetPixel(x,y))) ink++;
                if (ink < 3) continue;
                left = Math.Min(left,x);
                right = Math.Max(right,x);
            }
            return Math.Max(0, right - left + 1);
        }

        public static int ReadSingleCountdown(Bitmap image)
        {
            double strongest = 0, second = 0;
            int digit = -1;
            for (int value = 0; value < CountdownDigits.Length; value++)
            {
                double score = 0;
                for (int y = -2; y <= 2; y++)
                for (int x = -2; x <= 2; x++)
                    score = Math.Max(score, FingerprintScore(image, CountdownDigits[value], 20, 628 + x, 31 + y, 1, 3));
                if (score > strongest) { second = strongest; strongest = score; digit = value; }
                else second = Math.Max(second, score);
            }
            return strongest >= 0.79 && strongest - second >= 0.10 ? digit : -1;
        }

        public static bool ShowsExhaustedAttempts(Bitmap image)
        {
            int red = 0;
            for (int y = 607; y <= 628; y++)
            for (int x = 1008; x <= 1108; x++)
            {
                Color p = image.GetPixel(x,y);
                if (p.R >= 175 && p.R > p.G * 1.57 && p.R > p.B * 1.57) red++;
            }
            return red >= 110;
        }

        public static bool HasBalanceCoin(Bitmap image)
        {
            int blue = 0;
            for (int y = 25; y <= 44; y++)
            for (int x = 1142; x <= 1166; x++)
            {
                Color p = image.GetPixel(x,y);
                if (p.B > 135 && p.B > p.R * 1.16 && p.G > p.R * 1.08) blue++;
            }
            return blue >= 55;
        }

        public static int BidderIdentity(Bitmap image, int rank)
        {
            int y0 = 194 + 71 * (rank - 1);
            var seen = new int[5];
            for (int dy = -8; dy <= 8; dy++)
            for (int dx = -9; dx <= 9; dx++)
            {
                if (dx * dx + dy * dy > 80) continue;
                Color p = image.GetPixel(1170 + dx, y0 + dy);
                if (p.R > 147 && p.R > p.G * 1.65 && p.R > p.B * 1.55) seen[1]++;
                if (p.G > 105 && p.R > 175 && p.R < p.G * 1.60 && p.G > p.B * 1.55) seen[2]++;
                if (p.B > 115 && p.R > 109 && p.B > p.G * 1.42 && p.R > p.G * 1.32) seen[3]++;
                if (p.B > 115 && p.B > p.R * 1.35 && p.G > 38) seen[4]++;
            }
            int best = 0, runner = 0, identity = -1;
            for (int i = 1; i <= 4; i++)
            {
                if (seen[i] > best) { runner = best; best = seen[i]; identity = i; }
                else runner = Math.Max(runner, seen[i]);
            }
            return best >= (identity == 1 ? 16 : 25) && best > runner * 1.2 ? identity : -1;
        }
    }
}
'@
}

function New-AuctionGameReading {
    param([string]$Status = 'ready')
    [pscustomobject]@{
        Stage = 'unknown'; Phase = 'unknown'; Fields = @{}; Facts = @(); BoardItems = @()
        RawText = ''; CaptureStatus = $Status; ClueOptions = @(); OpponentBids = @()
        Room = ''; Round = ''; ElapsedMs = 0; Agent = $null; EvidencePanel = ''; TrustedFields = @(); PhaseSource = ''
        BoardWarnings = @(); ClientBounds = [Drawing.Rectangle]::Empty; HudBounds = [Drawing.Rectangle]::Empty; LegalMinimumControl = $false
        EarlyAvailable = $false; EarlyEligible = $false; Purchased = $null; PurchaseLimit = $null; OverlayOccluded = $false
        WindowToken = ''; IsWinner=$null; SettlementReady=$false
    }
}

function Get-AuctionGameCanvasMapping {
    param([int]$Width,[int]$Height,[Drawing.Bitmap]$Bitmap)

    if ($Width -lt 640 -or $Height -lt 360) { return }
    $aspect = $Width / [double]$Height
    if ($aspect -lt 1.57 -or $aspect -gt 2.40) { return }
    $source = [Drawing.Rectangle]::new(0, 0, $Width, $Height)
    $target = [Drawing.Rectangle]::new(0, 0, 1280, 720)
    $mode = 'direct'
    if ($aspect -gt 1.92) {
        if (-not $Bitmap) { return }
        $wideHeight = [int][Math]::Round(1280 / $aspect)
        $windowWidth = [int][Math]::Round($Height * 1280.0 / 720)
        # A letterboxed viewport has black side bands. A video crop can remove top and bottom instead.
        $bandX = [int][Math]::Round(($Width - $windowWidth) / 4)
        $left = $Bitmap.GetPixel($bandX, [int]($Height * 0.52))
        $right = $Bitmap.GetPixel($Width - 1 - $bandX, [int]($Height * 0.52))
        if ([Math]::Max($left.R, [Math]::Max($left.G,$left.B)) -lt 13 -and
            [Math]::Max($right.R,[Math]::Max($right.G,$right.B)) -lt 13) {
            $source = [Drawing.Rectangle]::new([int][Math]::Round(($Width - $windowWidth) / 2), 0, $windowWidth, $Height)
            $mode = 'letterboxed'
        } else {
            $target = [Drawing.Rectangle]::new(0, [int][Math]::Round((720 - $wideHeight) * 0.43), 1280, $wideHeight)
            $mode = 'cropped'
        }
    }
    [pscustomobject]@{ Source=$source; Target=$target; Mode=$mode }
}

function Get-AuctionGameHudBounds {
    param([Drawing.Rectangle]$ClientBounds,$Mapping,[switch]$InMatch)

    if ($ClientBounds.IsEmpty) { return [Drawing.Rectangle]::Empty }
    if (-not $Mapping) { $Mapping = Get-AuctionGameCanvasMapping $ClientBounds.Width $ClientBounds.Height }
    if (-not $Mapping) { return [Drawing.Rectangle]::Empty }
    $source=$Mapping.Source; $target=$Mapping.Target

    if ($Mapping.Mode -eq 'letterboxed' -and $source.Left -ge 156) {
        return [Drawing.Rectangle]::new($ClientBounds.Left+3,$ClientBounds.Top+3,$source.Left-6,$ClientBounds.Height-6)
    }

    # Keep the reference range (x >= 318, y >= 109), lobby title and portrait clear.
    # The crop loses the top margin, so use the gap to the right of the portrait.
    $regions=@(
        if ($Mapping.Mode -eq 'direct' -and $InMatch) { [Drawing.Rectangle]::FromLTRB(3,3,441,107) }
        if ($Mapping.Mode -eq 'cropped') { [Drawing.Rectangle]::FromLTRB(120,64,316,131) }
        [Drawing.Rectangle]::FromLTRB(250,4,440,107)
        [Drawing.Rectangle]::FromLTRB(4,615,594,718)
    )
    foreach ($region in $regions) {
        $visible=[Drawing.Rectangle]::Intersect($region,$target)
        if ($visible.IsEmpty) { continue }
        $left=[int][Math]::Ceiling($source.Left+($visible.Left-$target.Left)*$source.Width/[double]$target.Width)
        $top=[int][Math]::Ceiling($source.Top+($visible.Top-$target.Top)*$source.Height/[double]$target.Height)
        $right=[int][Math]::Floor($source.Left+($visible.Right-$target.Left)*$source.Width/[double]$target.Width)
        $bottom=[int][Math]::Floor($source.Top+($visible.Bottom-$target.Top)*$source.Height/[double]$target.Height)
        if ($Mapping.Mode -eq 'letterboxed' -and $region.Top -lt 109) {
            # Live occlusion is checked before capture, so also clear its screen-space header sample.
            $right=[Math]::Min($right,[int][Math]::Floor(480.0*$ClientBounds.Width/1280))
        }
        if ($right-$left -ge 150 -and $bottom-$top -ge 50) {
            return [Drawing.Rectangle]::new($ClientBounds.Left+$left,$ClientBounds.Top+$top,$right-$left,$bottom-$top)
        }
    }
    [Drawing.Rectangle]::Empty
}

function ConvertTo-AuctionGameCanvas {
    param([Drawing.Bitmap]$Bitmap,$Mapping)

    if (-not $Mapping) { $Mapping = Get-AuctionGameCanvasMapping $Bitmap.Width $Bitmap.Height $Bitmap }
    if (-not $Mapping) { return }
    $normalized = [Drawing.Bitmap]::new(1280, 720, [Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $graphics = [Drawing.Graphics]::FromImage($normalized)
        try {
            $graphics.Clear([Drawing.Color]::Black)
            $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBilinear
            $graphics.DrawImage($Bitmap, $Mapping.Target, $Mapping.Source, [Drawing.GraphicsUnit]::Pixel)
        } finally { $graphics.Dispose() }
        return $normalized
    } catch { $normalized.Dispose(); throw }
}

function Read-AuctionGameArea {
    param([Drawing.Bitmap]$Canvas, [int[]]$Box, $Engine, $DigitsEngine, [string]$Profile = 'Text', [double]$Scale = 3.5,
        [switch]$GuardHorizontalEdges, [int]$RangeThreshold = 215)
    $rectangle = [Drawing.Rectangle]::new($Box[0],$Box[1],$Box[2],$Box[3])
    $crop = $Canvas.Clone($rectangle, [Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $reading = Read-AuctionCaptureBitmap -Bitmap $crop -Engine $Engine -DigitsEngine $DigitsEngine -Profile $Profile -Scale $Scale -RangeThreshold $RangeThreshold
        $candidates = foreach ($result in @($reading) + @($reading.Alternates)) {
            if ($GuardHorizontalEdges -and @($result.Lines | Where-Object {
                $_.X -lt 2 -or $_.X + $_.Width -gt $crop.Width - 2
            }).Count) { continue }
            $result.Lines.Text -join "`n"
        }
        [pscustomobject]@{
            Text = ($reading.Lines.Text -join "`n")
            Candidates = @($candidates)
        }
    } finally { $crop.Dispose() }
}

function ConvertFrom-AuctionGameNumber {
    param([AllowEmptyString()][string]$Text, [long]$Maximum = 99999999999, [switch]$Signed)
    $value = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim() -replace '[ \t]*,[ \t]*', ','
    if ($Signed) { $value = $value -replace '^\+\s*','' }
    if ($value -notmatch '^(?:\d{1,3}(?:[ ,]\d{3})+|\d{1,11})$') { return }
    $digits = $value -replace '[ ,]', ''
    $number = [long]$digits
    if ($number -le $Maximum) { $number.ToString([Globalization.CultureInfo]::InvariantCulture) }
}

function Read-AuctionGameNumber {
    param([Drawing.Bitmap]$Canvas, [int[]]$Box, $Engine, $DigitsEngine, [long]$Maximum = 99999999999,
        [switch]$Signed, [switch]$WithEvidence, [switch]$GroupedCurrency)
    $reading = Read-AuctionGameArea $Canvas $Box $Engine $DigitsEngine -Profile Amount
    $texts = @($reading.Candidates)
    $valid = @($texts | ForEach-Object {
        $candidate = ConvertFrom-AuctionGameNumber $_ -Maximum $Maximum -Signed:$Signed
        if ($null -ne $candidate -and (-not $GroupedCurrency -or $candidate -eq '0' -or
            ([long]$candidate -ge 1000 -and $_.Normalize([Text.NormalizationForm]::FormKC) -match '[, ]'))) { $candidate }
    })
    if ($valid.Count -eq 0 -and $DigitsEngine) {
        $alternate = Read-AuctionGameArea $Canvas $Box $DigitsEngine -Scale 2.6
        $candidate = ConvertFrom-AuctionGameNumber $alternate.Text -Maximum $Maximum -Signed:$Signed
        if ($null -ne $candidate -and (-not $GroupedCurrency -or $candidate -eq '0' -or
            ([long]$candidate -ge 1000 -and $alternate.Text.Normalize([Text.NormalizationForm]::FormKC) -match '[, ]'))) {
            $valid = @($candidate)
        }
    }
    $seen = @($valid | Select-Object -Unique)
    if ($seen.Count -eq 1) {
        if ($WithEvidence) { [pscustomobject]@{ Value = $seen[0]; Confirmed = ($valid.Count -ge 2) } }
        else { $seen[0] }
    }
}

function Read-AuctionGameControlStep {
    param([Drawing.Bitmap]$Canvas, [int[]]$Box, $Engine, $DigitsEngine, [string]$Sign)

    $reading = Read-AuctionGameArea $Canvas $Box $Engine $DigitsEngine -Profile Amount
    $texts = @($reading.Candidates)
    if ($DigitsEngine) {
        $english = Read-AuctionGameArea $Canvas $Box $DigitsEngine $null -Scale 2.8
        $texts += $english.Text
    }
    $valid = @(
        foreach ($text in $texts) {
            $normalized = $text.Normalize([Text.NormalizationForm]::FormKC).Trim()
            $normalized = $normalized -replace '^\s*\.\s*(?=\+|-)', '' -replace '[,.]$',''
            if ($Sign -eq '+' -and $normalized -match '^\+\s*(.+)$') {
                ConvertFrom-AuctionGameNumber $Matches[1]
            } elseif ($Sign -eq '-' -and $normalized -match '^[-−–—]\s*(.+)$') {
                ConvertFrom-AuctionGameNumber $Matches[1]
            }
        }
    )
    $values = @($valid | Select-Object -Unique)
    if ($values.Count -eq 1 -and [long]$values[0] -ge 1000) { $values[0] }
}

function Confirm-AuctionGameControlStep {
    param([Drawing.Bitmap]$Canvas, [int[]]$Box, $DigitsEngine, [string]$Sign, [string]$OppositeStep)

    if (-not $DigitsEngine -or -not $OppositeStep) { return }
    $read = Read-AuctionGameArea $Canvas $Box $DigitsEngine -Scale 2.8
    $text = $read.Text.Normalize([Text.NormalizationForm]::FormKC).Trim()
    $signPattern = if ($Sign -eq '+') { '\+' } else { '[-−–—]' }
    $match = [regex]::Match($text, "^$signPattern\s*(.+)$")
    if (-not $match.Success) { return }
    $numberText = $match.Groups[1].Value -replace '[ \t]*\.[ \t]*','.'
    # Alternate OCR sometimes uses periods for this integer's thousands separators.
    # Only accept the alternate when the other control independently gives the same step.
    if ($numberText -match '^[1-9][0-9]{0,2}(?:\.[0-9]{3})+$') { $numberText = $numberText.Replace('.',',') }
    $value = ConvertFrom-AuctionGameNumber $numberText
    if ($value -ceq $OppositeStep) { $value }
}

function Read-AuctionGameBalance {
    param([Drawing.Bitmap]$Canvas, $Engine, $DigitsEngine)

    if (-not [AuctionGameCapture.WindowReader]::HasBalanceCoin($Canvas)) { return }
    $currencyEngine = if ($DigitsEngine) { $DigitsEngine } else { $Engine }
    $area = [Drawing.Rectangle]::new(1045,21,84,26)
    $image = $Canvas.Clone($area, [Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $values = @(
            foreach ($masked in $false,$true) {
                if ($masked) { [AuctionTycoonCapture.ScreenTools]::ApplyBrightTextMask($image,145) }
                $scale = if ($masked) { 3 } else { 2.8 }
                $text = (Read-AuctionBitmapText -Bitmap $image -Engine $currencyEngine -Scale $scale).Text.Trim()
                if ($text -match '^\d{5,10}$') { ConvertFrom-AuctionGameNumber $text }
            }
        )
        if ($values.Count -eq 2 -and $values[0] -eq $values[1]) { $values[0] }
    } finally { $image.Dispose() }
}

function Get-AuctionGameEvidencePanel {
    param([Drawing.Bitmap]$Canvas, $Engine, $DigitsEngine)
    $selected = @(
        foreach ($section in @(@('record',704,720,817,832),@('table',857,877,961,977))) {
            $lit = 0
            foreach ($x in $section[1..4]) {
                $color = $Canvas.GetPixel($x,37)
                if ($color.R -gt 105 -and $color.G -gt 105 -and $color.B -lt 70) { $lit++ }
            }
            if ($lit -ge 3) { $section[0] }
        }
    )
    $tableHighlighted = $selected -contains 'table'
    $recordHighlighted = $selected -contains 'record'
    if (-not $tableHighlighted -and -not $recordHighlighted) { return }
    if ($tableHighlighted) {
        $labels = Read-AuctionGameArea $Canvas @(738,111,461,43) $Engine $DigitsEngine
        $compact = $labels.Text -replace '\s',''
        $titles = @('件[数數該薮]','[价價][值佰]','[平半][均钧][单單][价價佾]','[占佔][格相袼][数數該薮]' | Where-Object { $compact -match $_ })
        if ($titles.Count -ge 2) { return 'table' }
    } else {
        $colors = @($Canvas.GetPixel(670,83),$Canvas.GetPixel(673,111),$Canvas.GetPixel(678,89))
        if (@($colors | Where-Object { $_.R -gt 70 -and [Math]::Abs($_.R - $_.G) -lt 13 -and [Math]::Abs($_.G - $_.B) -lt 13 }).Count -ge 2) {
            return 'record'
        }
    }
}

function Read-AuctionGameRoom {
    param([Drawing.Bitmap]$Canvas)
    $selected = @(
        foreach ($room in @(@('大众场',190), @('新贵场',502), @('富豪场',810))) {
            $found = 0
            foreach ($x in ([int]$room[1] - 4)..([int]$room[1] + 7)) {
                foreach ($y in @(309,323,337)) {
                    $p = $Canvas.GetPixel($x,$y)
                    if ($p.R -gt 140 -and $p.G -gt 120 -and $p.B -lt ($p.G * 0.55)) { $found++ }
                }
            }
            if ($found -ge 6) { $room[0] }
        }
    )
    if ($selected.Count -eq 1) { $selected[0] }
}

function ConvertFrom-AuctionGameRangeText {
    param([AllowEmptyString()][string]$Text)
    $normalized = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim() -replace '[ \t]*,[ \t]*', ','
    # The first group has no zero padding. A coin icon may be read as a leading zero.
    $figure = '(?:0|[1-9][0-9]{0,2}(?:[ ,][0-9]{3}){0,3})'
    $match = [regex]::Match($normalized, "^($figure)[ \t]*[~∼—–-][ \t]*($figure)$")
    if (-not $match.Success) { return }
    $low = ConvertFrom-AuctionGameNumber $match.Groups[1].Value
    $high = ConvertFrom-AuctionGameNumber $match.Groups[2].Value
    if ($null -ne $low -and $null -ne $high -and [long]$low -le [long]$high) { "$low;$high" }
}

function Read-AuctionGameRange {
    param([Drawing.Bitmap]$Canvas, $Engine, $DigitsEngine, [Drawing.Bitmap]$Original)
    $areas = @(
        [pscustomobject]@{ Image=$Canvas; Box=@(322,112,278,27); Threshold=215 }
        [pscustomobject]@{ Image=$Canvas; Box=@(325,113,275,28); Threshold=200 }
        [pscustomobject]@{ Image=$Canvas; Box=@(320,111,283,27); Threshold=200 }
    )
    if ($Original -and ($Original.Width / [double]$Original.Height) -ge 2.14 -and
        ($Original.Width / [double]$Original.Height) -le 2.23) {
        $unit = $Original.Width / 1600.0
        $areas += [pscustomobject]@{
            Image=$Original; Box=@(398,73,333,32 | ForEach-Object { [int][Math]::Round($_ * $unit) }); Threshold=215
        }
    }
    $pairs = @()
    foreach ($area in $areas) {
        $read = Read-AuctionGameArea $area.Image $area.Box $Engine $DigitsEngine -Profile Range -GuardHorizontalEdges -RangeThreshold $area.Threshold
        $pairs += @($read.Candidates | ForEach-Object { ConvertFrom-AuctionGameRangeText $_ })
        $distinct = @($pairs | Select-Object -Unique)
        if ($distinct.Count -gt 1) { return }
        if ($pairs.Count -ge 2) { $distinct[0] -split ';'; return }
    }
}

function ConvertFrom-AuctionGameHeader {
    param([AllowEmptyString()][string]$Text)
    $key = $Text.Normalize([Text.NormalizationForm]::FormKC) -replace '\s',''
    $count = [regex]::Match($key,'第(?<n>[1-4一二三四])(?:[/／][4四])?(?:回合|轮|輪)')
    $round = if ($count.Success) {
        $n = $count.Groups['n'].Value
        $map = @{ 一='1'; 二='2'; 三='3'; 四='4' }
        if ($map.ContainsKey($n)) { $n=$map[$n] }
        "第${n}回合"
    } else { '' }
    $phase = switch -Regex ($key) {
        '(?:即[将將]|准备|準備)进入?最[终終總]?拍[卖賣]' { 'early'; break }
        '最[终終總]?拍[卖賣]|出[价價][阶階]段' { 'auction'; break }
        '[抢搶]拍(?:[阶階]段)?|提前[竞競]拍' { 'early'; break }
        '[线線钱錢]索[购購]?[买買]' { 'purchase'; break }
        '(?:公共|共享)[线線]索|[线線]索公示' { 'public'; break }
        '[线線]索拍[卖賣]|珍[贵貴][线線]索' { 'rare'; break }
        default { 'unknown' }
    }
    [pscustomobject]@{ Phase=$phase; Round=$round; Key=$key }
}

function Read-AuctionGameCountdown {
    param([Drawing.Bitmap]$Canvas, [AllowEmptyString()][string]$HeaderText, $Engine, $DigitsEngine)

    $width = [AuctionGameCapture.WindowReader]::CountdownWidth($Canvas)
    if ($width -lt 5) { return }
    $expectedLength = if ($width -le 16) { 1 } elseif ($width -ge 20) { 2 } else { 0 }
    $header = @(($HeaderText -split '\r?\n') | ForEach-Object { $_.Trim() } | Where-Object {
        $_ -match '^\d{1,2}$' -and ($expectedLength -eq 0 -or $_.Length -eq $expectedLength)
    } | Select-Object -Unique)

    if ($expectedLength -eq 1) {
        $glyph = [AuctionGameCapture.WindowReader]::ReadSingleCountdown($Canvas)
        if ($glyph -ge 0) {
            if ($header.Count -eq 0 -or ($header.Count -eq 1 -and [int]$header[0] -eq $glyph)) { [string]$glyph }
            return
        }
    }
    if ($header.Count -eq 1) { return $header[0] }

    $narrow = Read-AuctionGameArea $Canvas @(619,24,38,37) $Engine $DigitsEngine -Profile Amount
    $candidates = @($narrow.Candidates)
    if ($DigitsEngine) {
        $wide = Read-AuctionGameArea $Canvas @(609,18,57,50) $DigitsEngine -Scale 2.7
        $candidates += $wide.Text
    }
    $values = @($candidates | ForEach-Object { $_.Trim() } | Where-Object {
        $_ -match '^\d{1,2}$' -and ($expectedLength -eq 0 -or $_.Length -eq $expectedLength)
    } | Select-Object -Unique)
    if ($values.Count -eq 1) { $values[0] }
}

function Read-AuctionGameBitmap {
    param([Parameter(Mandatory)][Drawing.Bitmap]$Bitmap, [Parameter(Mandatory)]$Engine, $DigitsEngine,
        [Drawing.Rectangle]$ClientBounds=[Drawing.Rectangle]::Empty)

    Initialize-AuctionGameCapture
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $reading = New-AuctionGameReading
    $mapping = Get-AuctionGameCanvasMapping $Bitmap.Width $Bitmap.Height $Bitmap
    if (-not $mapping) {
        $reading.CaptureStatus = 'unsupported-layout'
        $reading.ElapsedMs = $watch.ElapsedMilliseconds
        return $reading
    }
    $canvas = ConvertTo-AuctionGameCanvas $Bitmap $mapping
    $raw = [System.Collections.Generic.List[string]]::new()
    try {
        $header = Read-AuctionGameArea $canvas @(472,23,330,44) $Engine $DigitsEngine
        $raw.Add($header.Text)
        $reading.EvidencePanel = [string](Get-AuctionGameEvidencePanel $canvas $Engine $DigitsEngine)
        $detected = ConvertFrom-AuctionGameHeader $header.Text
        $phase = $detected.Phase
        $reading.Round = $detected.Round
        if ($reading.EvidencePanel -or $phase -eq 'unknown') {
            # The clue drawer covers the right label while the left header is still visible.
            $left = Read-AuctionGameArea $canvas @(480,24,112,38) $Engine $DigitsEngine
            $raw.Add($left.Text)
            $leftStatus = ConvertFrom-AuctionGameHeader $left.Text
            if ($leftStatus.Round) { $reading.Round = $leftStatus.Round }
            if ($leftStatus.Phase -eq 'auction' -or $phase -eq 'unknown') { $phase = $leftStatus.Phase }
        }
        if ($phase -eq 'unknown' -and -not $reading.EvidencePanel -and $reading.Round) {
            $right = Read-AuctionGameArea $canvas @(686,24,122,38) $Engine $DigitsEngine
            $raw.Add($right.Text)
            $phase = (ConvertFrom-AuctionGameHeader $right.Text).Phase
        }
        if ($phase -ne 'unknown') { $reading.PhaseSource='header' }
        if ([AuctionGameCapture.WindowReader]::HasSettlement($canvas)) {
            $phase='settled'
            $reading.PhaseSource='settlement'
        } elseif ($phase -eq 'unknown') {
            $highlighted = [AuctionGameCapture.WindowReader]::HighlightedCluePhase($canvas)
            if ($highlighted -ge 0 -or -not $reading.EvidencePanel) {
                $banner = Read-AuctionGameArea $canvas @(580,292,120,39) $Engine $DigitsEngine
                $transition = ConvertFrom-AuctionGameHeader $banner.Text
                if ($transition.Round -and $transition.Key -match '[/／][4四]回合') {
                    $reading.Round = $transition.Round
                    $phase=if ($highlighted -ge 0) { @('purchase','public','rare')[$highlighted] } else {'transition'}
                    $reading.PhaseSource='transition-banner'
                }
            }
            if ($reading.EvidencePanel -or $reading.Round) {
                if ($phase -eq 'unknown') {
                    $phase='clue-pending'
                    if ($reading.Round) { $reading.PhaseSource='round-header' }
                }
            } elseif ([AuctionGameCapture.WindowReader]::HasMinimumButton($canvas)) { $phase = 'auction' }
            else {
                $draftLabel = Read-AuctionGameArea $canvas @(877,451,211,31) $Engine $DigitsEngine
                $raw.Add($draftLabel.Text)
                if (($draftLabel.Text -replace '\s','') -match '[我默]的(?:出)?[价價]' -and
                    [AuctionGameCapture.WindowReader]::ReadAttempts($canvas) -ge 1) {
                    $phase = 'auction'
                } else {
                    $lobby = Read-AuctionGameArea $canvas @(105,10,140,50) $Engine $DigitsEngine
                    $raw.Add($lobby.Text)
                    if (($lobby.Text -replace '\s','') -match '拍[卖賣]大[亨享]') { $phase = 'lobby' }
                    else {
                        $roomCards = Read-AuctionGameArea $canvas @(263,379,789,40) $Engine $DigitsEngine -Scale 2.1
                        $roomKey = $roomCards.Text -replace '\s',''
                        $raw.Add($roomCards.Text)
                        if ([regex]::Matches($roomKey, '大众|大眾|新贵|新貴|富豪').Count -ge 2) { $phase = 'lobby' }
                    }
                }
            }
        }
        $reading.Phase = $phase
        $reading.Stage = switch ($phase) {
            auction { 'auction' }
            settled { 'settled' }
            unknown { 'unknown' }
            lobby { 'unknown' }
            default { 'clues' }
        }

        if ($phase -eq 'settled') {
            $details = Read-AuctionGameArea $canvas @(267,288,287,124) $Engine $DigitsEngine -Scale 2.5
            $raw.Add($details.Text)
            $parsed = Read-AuctionScreenFields -Text ("BID WON" + "`n" + $details.Text)
            $reading.Fields = $parsed.Fields
            $lot = Read-AuctionGameNumber $canvas @(294,318,102,24) $Engine $DigitsEngine
            $paid = Read-AuctionGameNumber $canvas @(439,318,103,24) $Engine $DigitsEngine
            if ($null -ne $lot) { $reading.Fields.LotValue = $lot }
            if ($null -ne $paid) { $reading.Fields.WinnerCost = $paid }
            $payout = Read-AuctionOwnSettlement -Bitmap $canvas -Engine $Engine -DigitsEngine $DigitsEngine -Fields $reading.Fields
            if ($payout) {
                $reading.IsWinner = $payout.IsWinner
                $reading.SettlementReady = $payout.SettlementReady
                if ($payout.Trace) { $raw.Add([string]$payout.Trace) }
            }
        } elseif ($phase -eq 'lobby') {
            $reading.Room = [string](Read-AuctionGameRoom $canvas)
            $panel = Read-AuctionGameArea $canvas @(923,670,143,33) $(if ($DigitsEngine) { $DigitsEngine } else { $Engine }) -Scale 2.5
            $lobbyBalance = [regex]::Match($panel.Text, '^\s*(?<balance>\d{1,11})\s*/\s*\d{1,8}\s*$')
            if ($lobbyBalance.Success) { $reading.Fields.Balance = $lobbyBalance.Groups['balance'].Value }
        } elseif ($phase -ne 'unknown') {
            $inTransition = $reading.PhaseSource -eq 'transition-banner'
            $range = @(Read-AuctionGameRange $canvas $Engine $DigitsEngine -Original $Bitmap)
            if ($range.Count -eq 2) {
                $reading.Fields.ReferenceLow = $range[0]
                $reading.Fields.ReferenceHigh = $range[1]
            }
            if (-not $inTransition) {
                $time = Read-AuctionGameCountdown $canvas $header.Text $Engine $DigitsEngine
                if ($null -ne $time) { $reading.Fields.Countdown = $time }
            }
            if (-not $reading.EvidencePanel -and -not $inTransition) {
                $spent = Read-AuctionGameNumber $canvas @(995,106,101,34) $Engine $DigitsEngine
                if ($null -ne $spent) { $reading.Fields.SpentShown = $spent }
                $balance = Read-AuctionGameBalance $canvas $Engine $DigitsEngine
                if ($null -ne $balance) {
                    $reading.Fields.Balance = $balance
                    $reading.TrustedFields += 'Balance'
                }
            }

            if ($reading.EvidencePanel -and -not $inTransition) {
                # The last visible table row can extend below y=640.
                $rightPanel = $canvas.Clone([Drawing.Rectangle]::new(680,106,540,556), [Drawing.Imaging.PixelFormat]::Format32bppRgb)
                try {
                    $mode = if ($reading.EvidencePanel -eq 'table') { 'Table' } else { 'Record' }
                    $facts = Read-AuctionClueCapture -Bitmap $rightPanel -Engine $Engine -Mode $mode
                    $reading.Facts = $facts.Rows
                    $raw.Add($facts.Text)
                } finally { $rightPanel.Dispose() }
            }

            if (-not $reading.EvidencePanel -and -not $inTransition) {
                $board = $canvas.Clone([Drawing.Rectangle]::new(177,157,543,455), [Drawing.Imaging.PixelFormat]::Format32bppRgb)
                try {
                    $observed = Read-AuctionBoardBitmap -Bitmap $board
                    $reading.BoardItems = $observed.Items
                    $reading.BoardWarnings = $observed.Warnings
                } finally { $board.Dispose() }
            }

            if ($phase -eq 'auction' -and -not $reading.EvidencePanel) {
                $bids = @(
                    foreach ($rank in 1..4) {
                        $y = 178 + 71 * ($rank - 1)
                        $bid = Read-AuctionGameNumber $canvas @(1028,$y,112,33) $Engine $DigitsEngine -WithEvidence -GroupedCurrency
                        if ($null -ne $bid) {
                            $identity = [AuctionGameCapture.WindowReader]::BidderIdentity($canvas,$rank)
                            $playerId = if ($identity -eq 1) { 'self' } elseif ($identity -in 2,3,4) { "${identity}P" } else { '' }
                            [pscustomobject]@{
                                Rank=$rank; Bid=$bid.Value; PlayerId=$playerId
                                IsSelf=($identity -eq 1); IdentityKnown=($identity -ge 0); Confirmed=$bid.Confirmed
                            }
                        }
                    }
                )
                $reading.OpponentBids = $bids
                if ($bids.Count -gt 0 -and $bids[0].Rank -eq 1 -and -not @($bids | Where-Object { [long]$_.Bid -gt [long]$bids[0].Bid })) {
                    $reading.Fields.CurrentBid = $bids[0].Bid
                    if ($bids[0].Confirmed) { $reading.TrustedFields += 'CurrentBid' }
                    if ($bids[0].IdentityKnown -and [long]$bids[0].Bid -gt 0) {
                        $reading.Fields.OwnLeading = if ($bids[0].IsSelf) { '1' } else { '0' }
                        if ($bids[0].Confirmed) { $reading.TrustedFields += 'OwnLeading' }
                    }
                }
                $step = Read-AuctionGameControlStep $canvas @(922,505,133,34) $Engine $DigitsEngine '+'
                $minus = Read-AuctionGameControlStep $canvas @(787,505,113,34) $Engine $DigitsEngine '-'
                if (-not $step -and $minus) {
                    $step = Confirm-AuctionGameControlStep $canvas @(924,509,119,24) $DigitsEngine '+' $minus
                } elseif ($step -and -not $minus) {
                    $minus = Confirm-AuctionGameControlStep $canvas @(790,507,109,29) $DigitsEngine '-' $step
                }
                if ($null -ne $step) {
                    $reading.Fields.EditorStep = $step
                    $reading.LegalMinimumControl = [AuctionGameCapture.WindowReader]::HasMinimumButton($canvas)
                    if (-not $reading.LegalMinimumControl -and $step -eq $minus) {
                        $legalLabel = Read-AuctionGameArea $canvas @(824,645,118,41) $Engine $DigitsEngine
                        $reading.LegalMinimumControl = ($legalLabel.Text -replace '\s','') -match '^最低出[价價]$'
                    }
                    if ($reading.LegalMinimumControl -and $step -eq $minus) {
                        $reading.Fields.Increment = $step
                        $reading.TrustedFields += 'Increment'
                    }
                }
                $draft = Read-AuctionGameNumber $canvas @(975,447,116,30) $Engine $DigitsEngine
                if ($null -ne $draft) { $reading.Fields.DraftBid = $draft }
                $attempts = [AuctionGameCapture.WindowReader]::ReadAttempts($canvas)
                $attemptText = Read-AuctionGameArea $canvas @(915,599,189,38) $Engine $DigitsEngine
                $raw.Add($attemptText.Text)
                $attemptKey = $attemptText.Text -replace '\s',''
                $foundAttempts = [regex]::Match($attemptKey, '[价價]次[数數]?[:：]?(?<n>[0-5])(?:\D|$)')
                if ($attempts -ge 0 -and (-not $foundAttempts.Success -or $attempts -eq [int]$foundAttempts.Groups['n'].Value)) {
                    $reading.Fields.Attempts = [string]$attempts
                } elseif ($attempts -lt 0 -and $foundAttempts.Success) {
                    $reading.Fields.Attempts = $foundAttempts.Groups['n'].Value
                } elseif ($attemptKey -match '无法出价|無法出價' -or [AuctionGameCapture.WindowReader]::ShowsExhaustedAttempts($canvas)) {
                    $reading.Fields.Attempts = '0'
                }
                $explicit = Read-AuctionScreenFields -Text $attemptText.Text
                foreach ($name in @('StartBid','NextBid')) {
                    if ($explicit.Fields.ContainsKey($name)) { $reading.Fields[$name] = $explicit.Fields[$name] }
                }
            } elseif ($phase -in 'purchase','rare','public','early' -and -not $reading.EvidencePanel -and -not $inTransition -and (Get-Command Read-AuctionLiveClues -ErrorAction SilentlyContinue)) {
                $live = Read-AuctionLiveClues -Bitmap $canvas -Engine $Engine -DigitsEngine $DigitsEngine -Stage $phase
                $reading.ClueOptions = $live.Options
                # The green check means the result itself is visible. Keep it
                # separate from bids and fees and require normal frame confirmation.
                $reading.Facts = @(foreach ($option in $live.Options) { Read-AuctionRevealedCard $option })
                $reading.EarlyAvailable = $live.EarlyAvailable
                $reading.EarlyEligible = $live.EarlyAvailable
                $reading.Purchased = $live.Purchased
                $reading.PurchaseLimit = $live.PurchaseLimit
                if ($null -ne $live.EarlyFee) { $reading.Fields.EarlyFee = [string]$live.EarlyFee }
                $raw.Add([string]$live.Text)
            }
        }

        if (Get-Command Read-AuctionAgentSelection -ErrorAction SilentlyContinue) {
            $inMatch = $reading.Stage -in 'auction','clues'
            if ($inMatch -or $phase -in 'unknown','lobby') {
                $reading.Agent = Read-AuctionAgentSelection -Bitmap $canvas -Engine $Engine -InMatch:$inMatch
                if ($phase -eq 'unknown' -and $reading.Agent.Source -in 'SelectionCheck','ExplicitSelection') {
                    $reading.Phase = 'selection'
                }
            }
        }
        $reading.RawText = $raw -join "`n"
        $reading.HudBounds = Get-AuctionGameHudBounds $ClientBounds $mapping -InMatch:($reading.Stage -in 'auction','clues')
        $reading.ElapsedMs = $watch.ElapsedMilliseconds
        return $reading
    } finally { $canvas.Dispose() }
}

function Read-AuctionGameFrame {
    param([Parameter(Mandatory)]$Engine, $DigitsEngine, [IntPtr]$OverlayWindow = [IntPtr]::Zero)
    Initialize-AuctionGameCapture
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $games = @(Get-Process -Name ZenlessZoneZero,ZenlessZoneZeroCN -ErrorAction SilentlyContinue)
    if ($games.Count -eq 0) { return (New-AuctionGameReading 'game-not-found') }
    $window = [IntPtr]::Zero
    $token = ''
    foreach ($game in $games) {
        $window = $game.MainWindowHandle
        if ($window -eq [IntPtr]::Zero) { $window = [AuctionGameCapture.WindowReader]::FindGameWindow([uint32]$game.Id) }
        if ($window -eq [IntPtr]::Zero) { continue }
        $token = '{0}/{1}' -f $game.Id, $window.ToInt64()
        break
    }
    if ($window -eq [IntPtr]::Zero) { return (New-AuctionGameReading 'game-not-found') }
    if ([AuctionGameCapture.WindowReader]::IsIconic($window) -or -not [AuctionGameCapture.WindowReader]::IsWindowVisible($window)) {
        $reading = New-AuctionGameReading 'minimized'
        $reading.WindowToken = $token
        return $reading
    }
    $bounds = [AuctionGameCapture.WindowReader]::ClientBounds($window)
    if ($bounds.Width -lt 640 -or $bounds.Height -lt 360) {
        $reading = New-AuctionGameReading 'unsupported-layout'
        $reading.WindowToken = $token
        $reading.ClientBounds = $bounds
        return $reading
    }
    $desktop = [Windows.Forms.SystemInformation]::VirtualScreen
    $covering = [AuctionGameCapture.WindowReader]::CoveringWindow($window,$bounds)
    if (-not $desktop.Contains($bounds) -or $covering -ne [IntPtr]::Zero) {
        $reading = New-AuctionGameReading 'covered'
        $reading.ClientBounds = $bounds
        $reading.HudBounds = Get-AuctionGameHudBounds $bounds
        $reading.WindowToken = $token
        $reading.OverlayOccluded = $OverlayWindow -ne [IntPtr]::Zero -and $OverlayWindow -eq $covering
        return $reading
    }
    $bitmap = $null
    try {
        $bitmap = New-AuctionScreenBitmap -Region $bounds
        $reading = Read-AuctionGameBitmap -Bitmap $bitmap -Engine $Engine -DigitsEngine $DigitsEngine -ClientBounds $bounds
    } catch {
        $reading = New-AuctionGameReading 'capture-failed'
        $reading.RawText = $_.Exception.Message
    } finally {
        if ($null -ne $bitmap) { $bitmap.Dispose() }
    }
    $reading.ClientBounds = $bounds
    $reading.WindowToken = $token
    $reading.ElapsedMs = $watch.ElapsedMilliseconds
    return $reading
}
