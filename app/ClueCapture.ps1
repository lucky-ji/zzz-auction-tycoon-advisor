function Initialize-AuctionBoardReader {
    if ('AuctionTycoonBoard.Reader' -as [type]) { return }
    Initialize-AuctionCapture
    Add-Type -ReferencedAssemblies System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace AuctionTycoonBoard
{
    public sealed class Item
    {
        public string Id { get { return "R" + Row + "C" + Column; } }
        public int Row { get; set; }
        public int Column { get; set; }
        public string Quality { get; set; }
        public string Category { get; set; }
        public string Icon { get; set; }
        public int? Width { get; set; }
        public int? Height { get; set; }
        public bool IsAnchor { get; set; }
        public string Confidence { get; set; }
    }

    public sealed class Result
    {
        public Item[] Items { get; set; }
        public string[] Warnings { get; set; }
        public long ElapsedMs { get; set; }
    }

    public sealed class Reader
    {
        private const int Gray = 1;
        private const int GlyphSize = 15;
        private static readonly string[] Qualities = { null, null, "C", "B", "A", "S", "Z" };
        private static readonly string[] Icons = { "shirt", "necklace", "triangle", "document", "cube", "knight" };
        private static readonly string[] Categories = {
            "日用服饰", "珠宝饰品", "战术装备", "音像文件", "工业物资", "收藏纪念"
        };
        // Thresholded feature samples from the public 3.4 gameplay footage.
        private static readonly int[][] Glyphs = {
            new[] { 0, 0, 0, 0x618, 0xe1c, 0x1f3e, 0x3ffe, 0x1ffc, 0x7f0, 0x7f0, 0x7f0, 0x7f0, 0, 0, 0 },
            new[] { 0, 0x1e0, 0x1e0, 0x3e0, 0x1b6c, 0xcac, 0xc9c, 0xe38, 0x778, 0x730, 0x3f0, 0x1c0, 0x7f8, 0x7f0, 0 },
            new[] { 0, 0, 0x80, 0x1c0, 0x1e0, 0xffc, 0xff8, 0x638, 0x730, 0x1be6, 0x39ee, 0xc0, 0x80, 0, 0 },
            new[] { 0, 0x60, 0x1f0, 0x7f0, 0xbf0, 0x9f0, 0x1ff8, 0xfe8, 0xe3c, 0x4fc, 0x71c, 0x678, 0x380, 0x200, 0 },
            new[] { 0, 0, 0x1c0, 0x7e0, 0x7f0, 0x3e0, 0x188c, 0x1e3c, 0x1e7c, 0x1f7c, 0x1f7c, 0x760, 0x140, 0, 0 },
            new[] { 0, 0x180, 0x1b0, 0x1f0, 0x3f0, 0xbf0, 0xbf0, 0xbf8, 0xbf8, 0xff8, 0x7f8, 0x1e0, 0x3f0, 0, 0 }
        };
        private readonly byte[] pixels;
        private readonly int imageWidth, imageHeight, columns, rows;
        private readonly double cellWidth, cellHeight, gridLeft, gridTop;
        private readonly double horizontalFit, verticalFit;
        private readonly int[,] tones, fillBrightness, fillMinimum;
        private readonly bool[,] visited;

        private Reader(Bitmap source, int columns, int rows)
        {
            this.columns = columns;
            this.rows = rows;
            imageWidth = source.Width;
            imageHeight = source.Height;
            tones = new int[rows, columns];
            fillBrightness = new int[rows, columns];
            fillMinimum = new int[rows, columns];
            visited = new bool[rows, columns];
            pixels = new byte[imageWidth * imageHeight * 4];
            Rectangle bounds = new Rectangle(0, 0, imageWidth, imageHeight);
            using (Bitmap bitmap = source.Clone(bounds, PixelFormat.Format32bppRgb))
            {
                BitmapData data = bitmap.LockBits(bounds, ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                try
                {
                    int bytesPerRow = imageWidth * 4;
                    for (int row = 0; row < imageHeight; row++)
                        Marshal.Copy(IntPtr.Add(data.Scan0, row * data.Stride), pixels, row * bytesPerRow, bytesPerRow);
                }
                finally { bitmap.UnlockBits(data); }
            }
            horizontalFit = CalibrateGridAxis(true, columns, out gridLeft, out cellWidth);
            verticalFit = CalibrateGridAxis(false, rows, out gridTop, out cellHeight);
        }

        public static Result Read(Bitmap source, int columns, int rows)
        {
            var timer = System.Diagnostics.Stopwatch.StartNew();
            double width = (double)source.Width / columns;
            double height = (double)source.Height / rows;
            if (width < 22 || height < 22 || Math.Abs(width / height - 1) > 0.12)
            {
                return new Result {
                    Items = new Item[0],
                    Warnings = new[] { "board-aspect" },
                    ElapsedMs = timer.ElapsedMilliseconds
                };
            }
            Reader reader = new Reader(source, columns, rows);
            Result result;
            if (reader.horizontalFit < 2.0 || reader.verticalFit < 2.0)
                result = new Result { Items = new Item[0], Warnings = new[] { "board-unverified" } };
            else
                result = reader.ReadItems();
            result.ElapsedMs = timer.ElapsedMilliseconds;
            return result;
        }

        private int At(double x, double y)
        {
            int px = Math.Max(0, Math.Min(imageWidth - 1, (int)Math.Round(x)));
            int py = Math.Max(0, Math.Min(imageHeight - 1, (int)Math.Round(y)));
            return (py * imageWidth + px) * 4;
        }

        private int AtCell(double x, double y)
        {
            return At(gridLeft + x * cellWidth, gridTop + y * cellHeight);
        }

        private double CalibrateGridAxis(bool horizontal, int count, out double origin, out double pitch)
        {
            int length = horizontal ? imageWidth : imageHeight;
            int cross = horizontal ? imageHeight : imageWidth;
            double initialPitch = (double)length / count;
            int radius = Math.Max(2, Math.Min(18, (int)(0.25 * initialPitch)));
            int offset = Math.Max(2, (int)(0.10 * initialPitch));
            var strength = new double[length];
            for (int p = offset; p < length - offset; p++)
            {
                double sum = 0;
                for (int j = 0; j < 75; j++)
                {
                    double fixedPoint = cross * (0.07 + 0.84 * ((j + 0.5) / 75));
                    int c = Brightness(horizontal ? At(p, fixedPoint) : At(fixedPoint, p));
                    int a = Brightness(horizontal ? At(p - offset, fixedPoint) : At(fixedPoint, p - offset));
                    int b = Brightness(horizontal ? At(p + offset, fixedPoint) : At(fixedPoint, p + offset));
                    sum += Math.Max(0, Math.Min(65, Math.Min(a, b) - c - 2));
                }
                strength[p] = sum / 75;
            }

            double highest = 0;
            origin = 0;
            pitch = initialPitch;
            for (int start = -radius; start <= radius; start++)
            for (int end = -radius; end <= radius; end++)
            {
                double spacing = (double)(length + end - start) / count;
                double score = -0.075 * (Math.Abs(start) + Math.Abs(end));
                for (int line = 1; line < count; line++)
                {
                    double position = start + line * spacing;
                    int floor = (int)position;
                    if (floor < 1 || floor >= length - 1) continue;
                    double portion = position - floor;
                    score += strength[floor] * (1 - portion) + strength[floor + 1] * portion;
                }
                if (score <= highest) continue;
                highest = score;
                origin = start;
                pitch = spacing;
            }
            return highest / Math.Max(1, count - 1);
        }

        private int Brightness(int offset)
        {
            return Math.Max(pixels[offset], Math.Max(pixels[offset + 1], pixels[offset + 2]));
        }

        private int Minimum(int offset)
        {
            return Math.Min(pixels[offset], Math.Min(pixels[offset + 1], pixels[offset + 2]));
        }

        private int Tone(int offset)
        {
            int b = pixels[offset], g = pixels[offset + 1], r = pixels[offset + 2];
            int high = Math.Max(r, Math.Max(g, b)), low = Math.Min(r, Math.Min(g, b));
            int chroma = high - low;
            if (high <= 34) return 0;
            if (chroma * 5 < high) return high >= 63 ? Gray : 0;
            double hue;
            if (r == high) hue = (g - b) * 60.0 / chroma;
            else if (g == high) hue = 120 + (b - r) * 60.0 / chroma;
            else hue = 240 + (r - g) * 60.0 / chroma;
            if (hue < 0) hue += 360;
            if ((hue <= 18 || hue >= 335) && r >= 43) return 6;
            if (hue >= 30 && hue <= 68 && r >= 43) return 5;
            if (hue >= 91 && hue <= 171 && g >= 35) return 2;
            if (hue >= 177 && hue <= 238 && b >= 42) return 3;
            if (hue >= 249 && hue <= 309 && b >= 42) return 4;
            return 0;
        }

        private void SampleCell(int row, int col)
        {
            var bins = new int[7];
            var brightness = new int[7];
            var minimum = new int[7];
            int samples = 0;
            for (int y = 0; y < 7; y++)
            for (int x = 0; x < 7; x++)
            {
                if (x > 0 && x < 6 && y > 0 && y < 6) continue;
                int pixel = AtCell(col + 0.17 + x * 0.11, row + 0.17 + y * 0.11);
                int tone = Tone(pixel);
                bins[tone]++;
                brightness[tone] += Brightness(pixel);
                minimum[tone] += Minimum(pixel);
                samples++;
            }
            for (int k = 1; k < bins.Length; k++)
            {
                if (bins[k] < samples * 0.63) continue;
                tones[row, col] = k;
                fillBrightness[row, col] = brightness[k] / bins[k];
                fillMinimum[row, col] = minimum[k] / bins[k];
                break;
            }
        }

        private bool Continuous(int row, int col, int otherRow, int otherCol)
        {
            int tone = tones[row, col];
            if (tone != tones[otherRow, otherCol]) return false;
            bool vertical = row != otherRow;
            int nearFill = Math.Min(fillBrightness[row, col], fillBrightness[otherRow, otherCol]);
            int dark = Math.Max(33, nearFill * 46 / 100);
            int bright = Math.Min(224, nearFill + Math.Max(41, nearFill / 3));
            int separations = 0;
            bool first = false, last = false;
            var alignedDips = new int[9];
            for (int i = 1; i <= 9; i++)
            {
                double along = 0.08 + i * 0.084;
                int trough = 255, left = 0, right = 0;
                int dipPosition = 0;
                for (int scan = -9; scan <= 9; scan++)
                {
                    double across = scan * 0.014;
                    double x = vertical ? col + along : Math.Max(col, otherCol) + across;
                    double y = vertical ? Math.Max(row, otherRow) + across : row + along;
                    int value = Brightness(AtCell(x, y));
                    if (Math.Abs(scan) <= 4 && value < trough)
                    {
                        trough = value;
                        dipPosition = scan + 4;
                    }
                    if (scan < -2) left = Math.Max(left, value);
                    if (scan > 2) right = Math.Max(right, value);
                }
                int outer = Math.Min(left, right);
                if (outer >= nearFill + 5 && trough * 100 < outer * 64) alignedDips[dipPosition]++;
                if (trough >= dark && (outer < bright || trough * 100 >= outer * 56)) continue;
                separations++;
                if (i == 1) first = true;
                if (i == 9) last = true;
            }
            // A faint seam remains aligned at one position, unlike the dark parts of an illustration.
            for (int i = 1; i < alignedDips.Length - 1; i++)
                if (alignedDips[i - 1] + alignedDips[i] + alignedDips[i + 1] >= 6) return false;
            // A revealed illustration can obscure the center while both ends of its silhouette still connect.
            return separations < 6 && !(separations >= 4 && first && last);
        }

        private void Enqueue(Queue<Point> work, int row, int col, int otherRow, int otherCol)
        {
            if (otherRow < 0 || otherRow >= rows || otherCol < 0 || otherCol >= columns ||
                visited[otherRow, otherCol] || !Continuous(row, col, otherRow, otherCol)) return;
            visited[otherRow, otherCol] = true;
            work.Enqueue(new Point(otherCol, otherRow));
        }

        private int BorderCoverage(int row, int col, int width, int height, int side, int cutoff, out int transitions)
        {
            const int probes = 23;
            var trace = new int[probes];
            for (int i = 0; i < probes; i++)
            {
                double fraction = (i + 0.50) / probes;
                double alongX = col + 0.13 + fraction * (width - 0.26);
                double alongY = row + 0.13 + fraction * (height - 0.26);
                for (int depth = 1; depth <= 7; depth++)
                {
                    double inward = depth * 0.024;
                    double x = side == 1 ? col + width - inward : side == 3 ? col + inward : alongX;
                    double y = side == 0 ? row + inward : side == 2 ? row + height - inward : alongY;
                    trace[i] = Math.Max(trace[i], Brightness(AtCell(x, y)));
                }
            }
            var sorted = (int[])trace.Clone();
            Array.Sort(sorted);
            int highlight = Math.Max(cutoff, sorted[18] * 84 / 100);
            int bright = 0;
            bool previous = false;
            transitions = 0;
            for (int i = 0; i < probes; i++)
            {
                bool hit = trace[i] >= highlight;
                if (hit) bright++;
                if (i > 0 && hit != previous) transitions++;
                previous = hit;
            }
            return bright;
        }

        private Result ReadItems()
        {
            var items = new List<Item>();
            var warnings = new List<string>();
            for (int row = 0; row < rows; row++)
            for (int col = 0; col < columns; col++)
                SampleCell(row, col);

            for (int row = 0; row < rows; row++)
            for (int col = 0; col < columns; col++)
            {
                if (tones[row, col] == 0 || visited[row, col]) continue;
                visited[row, col] = true;
                int left = col, top = row, right = col, bottom = row, count = 0;
                var work = new Queue<Point>();
                work.Enqueue(new Point(col, row));
                while (work.Count > 0)
                {
                    Point cell = work.Dequeue();
                    count++;
                    left = Math.Min(left, cell.X);
                    top = Math.Min(top, cell.Y);
                    right = Math.Max(right, cell.X);
                    bottom = Math.Max(bottom, cell.Y);
                    Enqueue(work, cell.Y, cell.X, cell.Y - 1, cell.X);
                    Enqueue(work, cell.Y, cell.X, cell.Y + 1, cell.X);
                    Enqueue(work, cell.Y, cell.X, cell.Y, cell.X - 1);
                    Enqueue(work, cell.Y, cell.X, cell.Y, cell.X + 1);
                }

                int width = right - left + 1, height = bottom - top + 1;
                if (width * height != count)
                {
                    warnings.Add("outline-conflict");
                    continue;
                }
                int total = 0, worst = 23, variable = 0;
                for (int side = 0; side < 4; side++)
                {
                    // Revealed artwork can shade one end of the same silhouette very differently.
                    bool horizontal = side == 0 || side == 2;
                    int sideLength = horizontal ? width : height;
                    int brightness = 0;
                    for (int cell = 0; cell < sideLength; cell++)
                    {
                        int edgeRow = horizontal ? (side == 0 ? top : bottom) : top + cell;
                        int edgeCol = horizontal ? left + cell : (side == 1 ? right : left);
                        brightness += fillBrightness[edgeRow, edgeCol];
                    }
                    int fill = brightness / sideLength;
                    int cutoff = Math.Min(218, Math.Max(55, fill + Math.Max(19, fill * 22 / 100)));
                    int transitions;
                    int coverage = BorderCoverage(top, left, width, height, side, cutoff, out transitions);
                    total += coverage;
                    worst = Math.Min(worst, coverage);
                    if (transitions >= 3) variable++;
                }
                bool anchor = count == 1 && variable >= 2 && total >= 22;
                bool solid = variable == 0 && total >= 77 && worst >= 15;
                if (!anchor && !solid)
                {
                    // Colored video overlays and partially covered boards are not observations.
                    warnings.Add("outline-unverified");
                    continue;
                }
                var item = new Item {
                    Row = top + 1, Column = left + 1,
                    Quality = Qualities[tones[row, col]], IsAnchor = anchor,
                    Width = solid ? (int?)width : null,
                    Height = solid ? (int?)height : null,
                    Confidence = anchor ? "dashed" : "solid"
                };
                AttachIcon(item, left, top, width, height, fillMinimum[row, col]);
                items.Add(item);
            }
            if (warnings.Count >= 3 && warnings.Count * 2 > items.Count)
                return new Result { Items = new Item[0], Warnings = new[] { "board-unverified" } };
            if (items.Count == 0) warnings.Add("no-confirmed-items");
            return new Result { Items = items.ToArray(), Warnings = new List<string>(new HashSet<string>(warnings)).ToArray() };
        }

        private void AttachIcon(Item item, int left, int top, int width, int height, int background)
        {
            int threshold = Math.Max(82, background + 24);
            var scores = new double[Glyphs.Length];
            // The known category symbol is centered in the revealed rectangle or anchor cell.
            for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++)
            {
                var sampled = new int[GlyphSize];
                for (int y = 0; y < GlyphSize; y++)
                for (int x = 0; x < GlyphSize; x++)
                {
                    double px = left + width / 2.0 + (x - 7 + dx) * 0.054;
                    double py = top + height / 2.0 + (y - 7 + dy) * 0.054;
                    if (Minimum(AtCell(px, py)) >= threshold) sampled[y] |= 1 << x;
                }
                for (int glyph = 0; glyph < Glyphs.Length; glyph++)
                {
                    int intersection = 0, union = 0;
                    for (int y = 0; y < GlyphSize; y++)
                    {
                        intersection += CountBits(sampled[y] & Glyphs[glyph][y]);
                        union += CountBits(sampled[y] | Glyphs[glyph][y]);
                    }
                    scores[glyph] = Math.Max(scores[glyph], (double)intersection / union);
                }
            }
            int best = -1;
            double high = 0, runnerUp = 0;
            for (int i = 0; i < scores.Length; i++)
            {
                if (scores[i] > high)
                {
                    runnerUp = high;
                    high = scores[i];
                    best = i;
                }
                else runnerUp = Math.Max(scores[i], runnerUp);
            }
            if (best < 0 || high < 0.64 || high - runnerUp < 0.08) return;
            item.Icon = Icons[best];
            item.Category = Categories[best];
        }

        private static int CountBits(int mask)
        {
            int result = 0;
            while (mask != 0)
            {
                mask &= mask - 1;
                result++;
            }
            return result;
        }
    }
}
'@
}

function Read-AuctionBoardBitmap {
    param(
        [Parameter(Mandatory)][System.Drawing.Bitmap] $Bitmap,
        [ValidateRange(2, 20)][int] $Columns = 12,
        [ValidateRange(2, 20)][int] $Rows = 10
    )
    Initialize-AuctionBoardReader
    [AuctionTycoonBoard.Reader]::Read($Bitmap, $Columns, $Rows)
}

function Read-AuctionBoardScreen {
    param(
        [Parameter(Mandatory)][System.Drawing.Rectangle] $Region,
        [ValidateRange(2, 20)][int] $Columns = 12,
        [ValidateRange(2, 20)][int] $Rows = 10
    )
    Initialize-AuctionBoardReader
    $desktop = [System.Windows.Forms.SystemInformation]::VirtualScreen
    if ($Region.Width -lt 22 * $Columns -or $Region.Height -lt 22 * $Rows -or -not $desktop.Contains($Region)) {
        throw 'The board region is outside the desktop or too small.'
    }

    $timer = [Diagnostics.Stopwatch]::StartNew()
    $bitmap = [Drawing.Bitmap]::new($Region.Width, $Region.Height, [Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try { $graphics.CopyFromScreen($Region.Location, [Drawing.Point]::Empty, $Region.Size) }
        finally { $graphics.Dispose() }
        $result = Read-AuctionBoardBitmap -Bitmap $bitmap -Columns $Columns -Rows $Rows
        $result.ElapsedMs = $timer.ElapsedMilliseconds
        return $result
    } finally { $bitmap.Dispose() }
}
