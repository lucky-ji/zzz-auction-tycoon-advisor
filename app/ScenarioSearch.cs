using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;

namespace AuctionTycoon
{
    public sealed class ScenarioPiece
    {
        public int Width;
        public int Height;
        public int Value;
        public double Prior;
        public int[] Groups;
        public int Cells { get { return Width * Height; } }
    }

    public sealed class ScenarioAnchor
    {
        public int Row;
        public int Column;
        public ScenarioPiece[] Options;
    }

    public sealed class ScenarioRequest
    {
        public ScenarioAnchor[] Anchors;
        public ScenarioPiece[] Hidden;
        public PriceQuestion[] Rules;
        public int[][] AllowedCounts;
        public string[] GroupNames;
        public int MinTiles;
        public int MaxTiles = 120;
        public int MinValue;
        public int MaxValue = Int32.MaxValue;
        public int ReferenceLow;
        public int ReferenceHigh;
        public int RoomValueCenter;
        public double RoomLogSpread;
        public int Columns = 12;
        public int Rows = 10;
        public bool PackedTail = true;
        public int Seed;
        public int BudgetMs = 380;
    }

    public sealed class ValueScenario
    {
        public int Value { get; set; }
        public double Weight { get; set; }
        public Dictionary<string, double> Signals { get; set; }
    }

    public sealed class ScenarioBatch
    {
        public ValueScenario[] Scenarios { get; set; }
        public ValueScenario[] ApproximateScenarios { get; set; }
        public int Attempts { get; set; }
        public int CompatibleSamples { get; set; }
        public string Method { get; set; }
    }

    public sealed class ScenarioSearch
    {
        private sealed class Slot
        {
            public ScenarioPiece Piece;
            public ScenarioPiece[] Replacements;
        }

        private readonly ScenarioRequest input;
        private readonly Random rng;
        private readonly ScenarioAnchor[] anchors;
        private readonly Dictionary<int, ScenarioPiece[]> byShape;
        private readonly bool[] used;
        private readonly int[] counts;
        private readonly int[] tiles;
        private readonly int[] values;
        private readonly int minTile;
        private readonly int maxTile;
        private readonly int totalCount;
        private readonly int[] limits;
        private readonly int[] maximumCounts;
        private readonly int[] minimumCounts;
        private readonly int[] countPartitions;
        private readonly int maxPieceCells;
        private readonly int[] partitionDeficits = new int[3];
        private readonly List<Slot> placed = new List<Slot>();

        public ScenarioSearch(ScenarioRequest request)
        {
            input = request;
            rng = new Random(request.Seed);
            anchors = request.Anchors.OrderBy(a => a.Options.Length).ToArray();
            byShape = request.Hidden.GroupBy(p => p.Width * 16 + p.Height)
                .ToDictionary(g => g.Key, g => g.ToArray());
            used = new bool[request.Columns * request.Rows];
            counts = new int[request.Rules.Length];
            tiles = new int[counts.Length];
            values = new int[counts.Length];
            totalCount = request.Rules[0].Count;
            minTile = Math.Max(Math.Max(1, request.MinTiles), totalCount);
            maxTile = Math.Min(used.Length, request.MaxTiles);
            limits = request.Rules.Select(UpperValue).ToArray();
            maximumCounts = request.Rules.Select((rule, index) =>
                request.AllowedCounts[index].Length > 0 ? request.AllowedCounts[index].Max() :
                rule.Count >= 0 ? rule.Count : used.Length).ToArray();
            minimumCounts = request.Rules.Select((rule, index) =>
                rule.Count >= 0 ? rule.Count : Math.Max(rule.MinCount,
                    request.AllowedCounts[index].Length > 0 ? request.AllowedCounts[index].Min() : 0)).ToArray();
            countPartitions = request.GroupNames.Select(GroupPartition).ToArray();
            maxPieceCells = request.Hidden.Concat(anchors.SelectMany(anchor => anchor.Options))
                .Select(piece => piece.Cells).DefaultIfEmpty(1).Max();
        }

        private static int GroupPartition(string name)
        {
            if (name.StartsWith("Quality|", StringComparison.OrdinalIgnoreCase)) return 0;
            if (name.StartsWith("Category|", StringComparison.OrdinalIgnoreCase)) return 1;
            return name.StartsWith("Area|", StringComparison.OrdinalIgnoreCase) ? 2 : -1;
        }

        private static int UpperValue(PriceQuestion rule)
        {
            decimal high = rule.ValueHigh;
            if (rule.ItemUnit > 0 && rule.Count >= 0)
                high = Math.Min(high, (rule.ItemAverage + rule.ItemUnit) * rule.Count);
            if (rule.TileUnit > 0 && rule.Cells >= 0)
                high = Math.Min(high, (rule.TileAverage + rule.TileUnit) * rule.Cells);
            return (int)Math.Min(Int32.MaxValue, high);
        }

        public static double RoomValueWeight(int value, int center, double logSpread)
        {
            if (center <= 0 || logSpread <= 0) return 1.0;
            // Keep both tails while reducing the weight of prices far from the room prior.
            double distance = Math.Log((Math.Max(0, value) + 25000.0) / (center + 25000.0)) / logSpread;
            return Math.Pow(1.0 + distance * distance / 3.0, -2.0);
        }

        public static double ReferenceValueWeight(int value, int low, int high, int roomCenter, double roomSpread)
        {
            double room = RoomValueWeight(value, roomCenter, roomSpread);
            if (low <= 0 || high <= low || value <= 0) return room;
            double lowLog = Math.Log(low);
            double highLog = Math.Log(high);
            double distance = (Math.Log(value) - (lowLog + highLog) / 2.0) /
                Math.Max(0.35, (highLog - lowLog) / 2.56);
            // A heavy-tailed density keeps prices outside the displayed range possible.
            // Its mass still decays with distance when the mathematical upper bound is very wide.
            return Math.Pow(1.0 + distance * distance / 3.0, -2.0) * Math.Sqrt(room);
        }

        public ScenarioBatch Run()
        {
            var sample = new List<ValueScenario>();
            var nearby = new List<KeyValuePair<double, ValueScenario>>();
            var clock = Stopwatch.StartNew();
            int attempts = 0;
            while (attempts < 760 && minTile <= maxTile && sample.Count < 110 &&
                (attempts < 2 || clock.ElapsedMilliseconds < input.BudgetMs))
            {
                attempts++;
                bool spatial = anchors.Length > 0;
                if (!Generate(spatial))
                    continue;
                if (Distance() > 0 && !Repair())
                {
                    double error = ApproximatePriceError();
                    if (error <= 1)
                    {
                        var scenario = MakeScenario(false);
                        scenario.Weight /= Math.Pow(1 + error, 2);
                        nearby.Add(new KeyValuePair<double, ValueScenario>(error, scenario));
                        if (nearby.Count > 35)
                            nearby.RemoveAt(nearby.FindIndex(p => p.Key == nearby.Max(x => x.Key)));
                    }
                    continue;
                }
                sample.Add(MakeScenario(true));
            }
            return new ScenarioBatch
            {
                Scenarios = sample.ToArray(),
                ApproximateScenarios = nearby.Select(p => p.Value).ToArray(),
                Attempts = attempts,
                CompatibleSamples = sample.Count,
                Method = anchors.Length > 0 ?
                    (input.PackedTail ? "棋盘、线索与图鉴的联合抽样" : "按已揭晓轮廓与总占格抽样") :
                    "件数、占格与图鉴的联合抽样"
            };
        }

        private bool Generate(bool spatial)
        {
            Array.Clear(used, 0, used.Length);
            Array.Clear(values, 0, values.Length);
            Array.Clear(counts, 0, counts.Length);
            Array.Clear(tiles, 0, tiles.Length);
            placed.Clear();

            int tail = minTile;
            if (spatial && input.PackedTail)
                foreach (var anchor in anchors)
                    tail = Math.Max(tail, anchor.Row * input.Columns + anchor.Column + 1);
            if (tail > maxTile)
                return false;
            int tileGoal = tail == maxTile ? tail : rng.Next(tail, maxTile + 1);
            int maxPosition = input.PackedTail && spatial ? tileGoal : used.Length;

            foreach (var anchor in anchors)
            {
                var candidate = Choose(anchor.Options, anchor.Row, anchor.Column, maxPosition, tileGoal, spatial);
                if (candidate == null)
                    return false;
                if (spatial)
                    Mark(candidate, anchor.Row, anchor.Column);
                Apply(candidate, 1);
                placed.Add(new Slot
                {
                    Piece = candidate,
                    Replacements = anchor.Options.Where(p => p.Width == candidate.Width && p.Height == candidate.Height).ToArray()
                });
            }
            while (tiles[0] < tileGoal)
            {
                if (totalCount >= 0 && counts[0] >= totalCount)
                    return false;
                int first = 0;
                ScenarioPiece extra;
                if (!spatial)
                {
                    extra = Choose(input.Hidden, 0, 0, maxPosition, tileGoal, false);
                }
                else if (input.PackedTail)
                {
                    first = Array.IndexOf(used, false, 0, maxPosition);
                    if (first < 0)
                        return false;
                    extra = Choose(input.Hidden, first / input.Columns, first % input.Columns, maxPosition, tileGoal, true);
                }
                else
                {
                    extra = null;
                    int start = rng.Next(used.Length);
                    int tested = 0;
                    for (int offset = 0; offset < used.Length && tested < 6 && extra == null; offset++)
                    {
                        first = (start + offset) % used.Length;
                        if (used[first]) continue;
                        tested++;
                        extra = Choose(input.Hidden, first / input.Columns, first % input.Columns, maxPosition, tileGoal, true);
                    }
                }
                if (extra == null)
                    return false;
                if (spatial)
                    Mark(extra, first / input.Columns, first % input.Columns);
                Apply(extra, 1);
                placed.Add(new Slot { Piece = extra, Replacements = byShape[extra.Width * 16 + extra.Height] });
            }
            return (totalCount < 0 || counts[0] == totalCount) && tiles[0] == tileGoal;
        }

        private ScenarioPiece Choose(ScenarioPiece[] options, int row, int col, int maxPosition, int tileGoal, bool spatial)
        {
            if (options.Length == 0)
                return null;
            int remainingPieces = totalCount - counts[0];
            int requiredPartitions = 0;
            if (totalCount >= 0)
            {
                Array.Clear(partitionDeficits, 0, partitionDeficits.Length);
                for (int g = 1; g < minimumCounts.Length; g++)
                    if (countPartitions[g] >= 0)
                        partitionDeficits[countPartitions[g]] += Math.Max(0, minimumCounts[g] - counts[g]);
                for (int p = 0; p < partitionDeficits.Length; p++)
                {
                    if (partitionDeficits[p] > remainingPieces) return null;
                    if (partitionDeficits[p] > 0 && partitionDeficits[p] == remainingPieces)
                        requiredPartitions |= 1 << p;
                }
            }
            ScenarioPiece chosen = null;
            double weightSum = 0;
            int amount = options.Length <= 35 ? options.Length : 35;
            int optionIndex = rng.Next(options.Length);
            int stride = options.Length > 35 ? RandomCoprimeStride(options.Length) : 1;
            for (int i = 0; i < options.Length; i++)
            {
                if (i == amount && chosen != null)
                    break;
                var piece = options[optionIndex];
                optionIndex = (optionIndex + stride) % options.Length;
                int left = tileGoal - tiles[0] - piece.Cells;
                int piecesLeft = remainingPieces - 1;
                if (left < 0 || (totalCount >= 0 && (piecesLeft < 0 || left < piecesLeft || left > piecesLeft * maxPieceCells)) ||
                    (spatial && !Fits(piece, row, col, maxPosition)))
                    continue;
                double score = 1;
                int covered = 0;
                foreach (int g in piece.Groups)
                {
                    var rule = input.Rules[g];
                    if (counts[g] >= maximumCounts[g] ||
                        (rule.Cells >= 0 && tiles[g] + piece.Cells > rule.Cells) || values[g] + piece.Value > limits[g])
                    {
                        score = 0;
                        break;
                    }
                    if (requiredPartitions != 0 && countPartitions[g] >= 0 && counts[g] < minimumCounts[g])
                        covered |= 1 << countPartitions[g];
                    if (g > 0 && rule.Count >= 0)
                        score *= 1.0 + Math.Min(4, (rule.Count - counts[g]) * 0.26);
                    else if (g > 0 && counts[g] < rule.MinCount)
                        score *= 2;
                }
                if (score <= 0 || (covered & requiredPartitions) != requiredPartitions)
                    continue;
                score *= piece.Prior;
                weightSum += score;
                if (rng.NextDouble() * weightSum <= score)
                    chosen = piece;
            }
            return chosen;
        }

        private int RandomCoprimeStride(int length)
        {
            // The catalogue groups similar items together. Spread candidate draws over the full pool.
            int stride = rng.Next(1, length);
            for (;;)
            {
                int left = length;
                int right = stride;
                while (right > 0)
                {
                    int remainder = left % right;
                    left = right;
                    right = remainder;
                }
                if (left == 1) return stride;
                stride = stride + 1 == length ? 1 : stride + 1;
            }
        }

        private bool Fits(ScenarioPiece piece, int row, int col, int maxPosition)
        {
            if (row < 0 || col < 0 || row + piece.Height > input.Rows || col + piece.Width > input.Columns)
                return false;
            for (int y = 0; y < piece.Height; y++)
                for (int x = 0; x < piece.Width; x++)
                {
                    int cell = (row + y) * input.Columns + col + x;
                    if (cell >= maxPosition || used[cell])
                        return false;
                }
            return true;
        }

        private void Mark(ScenarioPiece piece, int row, int col)
        {
            for (int y = 0; y < piece.Height; y++)
                for (int x = 0; x < piece.Width; x++)
                    used[(row + y) * input.Columns + col + x] = true;
        }

        private void Apply(ScenarioPiece piece, int sign)
        {
            foreach (int g in piece.Groups)
            {
                counts[g] += sign;
                tiles[g] += piece.Cells * sign;
                values[g] += piece.Value * sign;
            }
        }

        private static double PriceDistance(int value, decimal low, decimal high)
        {
            decimal delta = value < low ? low - value : value > high ? value - high : 0;
            return delta == 0 ? 0 : 0.3 + (double)(delta / Math.Max(15000, low));
        }

        private static int CountDistance(int[] allowed, int number)
        {
            int index = Array.BinarySearch(allowed, number);
            if (index >= 0) return 0;
            index = ~index;
            int down = index == 0 ? Int32.MaxValue : number - allowed[index - 1];
            int up = index == allowed.Length ? Int32.MaxValue : allowed[index] - number;
            return Math.Min(down, up);
        }

        private double Distance()
        {
            double error = PriceDistance(values[0], input.MinValue, input.MaxValue);
            for (int g = 0; g < input.Rules.Length; g++)
            {
                var q = input.Rules[g];
                if (q.Count >= 0) error += Math.Abs(q.Count - counts[g]) * 2;
                else if (input.AllowedCounts[g].Length > 0)
                    error += CountDistance(input.AllowedCounts[g], counts[g]) * 1.2;
                if (q.MinCount > counts[g]) error += (q.MinCount - counts[g]) * 2;
                if (q.Cells >= 0) error += Math.Abs(q.Cells - tiles[g]) * 0.5;
                error += PriceDistance(values[g], q.ValueLow, q.ValueHigh);
                if (q.ItemUnit > 0)
                    error += counts[g] == 0 ? 3 : PriceDistance(values[g],
                        (q.ItemAverage - q.ItemUnit) * counts[g], (q.ItemAverage + q.ItemUnit) * counts[g]);
                if (q.TileUnit > 0)
                    error += tiles[g] == 0 ? 3 : PriceDistance(values[g],
                        (q.TileAverage - q.TileUnit) * tiles[g], (q.TileAverage + q.TileUnit) * tiles[g]);
            }
            return error;
        }

        private double ApproximatePriceError()
        {
            if (values[0] < input.MinValue || values[0] > input.MaxValue) return Double.PositiveInfinity;
            double error = 0;
            for (int g = 0; g < input.Rules.Length; g++)
            {
                PriceQuestion q = input.Rules[g];
                if (counts[g] < minimumCounts[g] || (q.Count >= 0 && counts[g] != q.Count) ||
                    (input.AllowedCounts[g].Length > 0 && CountDistance(input.AllowedCounts[g], counts[g]) != 0) ||
                    (q.Cells >= 0 && tiles[g] != q.Cells) || values[g] < q.ValueLow || values[g] > q.ValueHigh ||
                    (q.ItemUnit > 0 && counts[g] == 0) || (q.TileUnit > 0 && tiles[g] == 0))
                    return Double.PositiveInfinity;
                if (q.ItemUnit > 0) error += RelativeMeanError(values[g], counts[g], q.ItemAverage, q.ItemUnit);
                if (q.TileUnit > 0) error += RelativeMeanError(values[g], tiles[g], q.TileAverage, q.TileUnit);
                if (error > 1) return Double.PositiveInfinity;
            }
            return error;
        }

        private static double RelativeMeanError(int value, int quantity, decimal mean, decimal unit)
        {
            decimal difference = Math.Max(0, Math.Abs(value - mean * quantity) - unit * quantity);
            return (double)(difference / Math.Max(50, Math.Abs(mean * quantity) * 0.03m));
        }

        private bool Repair()
        {
            double best = Distance();
            for (int i = 0; i < 135 && placed.Count > 0; i++)
            {
                var slot = placed[rng.Next(placed.Count)];
                if (slot.Replacements.Length <= 1)
                    continue;
                var replacement = slot.Replacements[rng.Next(slot.Replacements.Length)];
                if (Object.ReferenceEquals(replacement, slot.Piece))
                    continue;
                Apply(slot.Piece, -1);
                Apply(replacement, 1);
                double error = Distance();
                if (error <= best || rng.NextDouble() < (1.0 - i / 135.0) * 0.055)
                {
                    slot.Piece = replacement;
                    best = error;
                    if (best == 0) return true;
                }
                else
                {
                    Apply(replacement, -1);
                    Apply(slot.Piece, 1);
                }
            }
            return RepairDiscreteTotals(best);
        }

        private bool RepairDiscreteTotals(double error)
        {
            if (error > 5 || placed.Count == 0)
                return false;
            for (int g = 0; g < input.Rules.Length; g++)
            {
                var q = input.Rules[g];
                if (q.ValueHigh == Int32.MaxValue && q.ItemUnit <= 0 && q.TileUnit <= 0)
                    continue;
                decimal min = q.ValueLow;
                decimal max = q.ValueHigh;
                if (q.ItemUnit > 0)
                {
                    min = Math.Max(min, (q.ItemAverage - q.ItemUnit) * counts[g]);
                    max = Math.Min(max, (q.ItemAverage + q.ItemUnit) * counts[g]);
                }
                if (q.TileUnit > 0)
                {
                    min = Math.Max(min, (q.TileAverage - q.TileUnit) * tiles[g]);
                    max = Math.Min(max, (q.TileAverage + q.TileUnit) * tiles[g]);
                }
                if (values[g] >= min && values[g] <= max)
                    continue;
                int deltaLow = (int)Math.Max(Int32.MinValue, Math.Ceiling(min - values[g]));
                int deltaHigh = (int)Math.Min(Int32.MaxValue, Math.Floor(max - values[g]));
                var byDelta = new Dictionary<int, KeyValuePair<Slot, ScenarioPiece>>();
                bool improved = false;
                foreach (var slot in placed.Where(s => s.Piece.Groups.Contains(g)))
                {
                    foreach (var substitute in slot.Replacements)
                    {
                        if (!substitute.Groups.SequenceEqual(slot.Piece.Groups))
                            continue;
                        int delta = substitute.Value - slot.Piece.Value;
                        if (delta == 0)
                            continue;
                        if (delta >= deltaLow && delta <= deltaHigh && TryReplace(slot, substitute, null, null, ref error))
                        {
                            improved = true;
                            break;
                        }
                        long lower = Math.Max(-4000000, (long)deltaLow - delta);
                        long upper = Math.Min(4000000, (long)deltaHigh - delta);
                        foreach (int complement in byDelta.Keys)
                        {
                            if (complement < lower || complement > upper)
                                continue;
                            var other = byDelta[complement];
                            if (other.Key != slot && TryReplace(slot, substitute, other.Key, other.Value, ref error))
                            {
                                improved = true;
                                break;
                            }
                        }
                        if (improved) break;
                        if (!byDelta.ContainsKey(delta))
                            byDelta.Add(delta, new KeyValuePair<Slot, ScenarioPiece>(slot, substitute));
                    }
                    if (improved) break;
                }
                if (error == 0)
                    return true;
            }
            return false;
        }

        private bool TryReplace(Slot first, ScenarioPiece change, Slot second, ScenarioPiece other, ref double error)
        {
            Apply(first.Piece, -1);
            Apply(change, 1);
            if (second != null)
            {
                Apply(second.Piece, -1);
                Apply(other, 1);
            }
            double newError = Distance();
            if (newError < error)
            {
                first.Piece = change;
                if (second != null) second.Piece = other;
                error = newError;
                return true;
            }
            Apply(change, -1);
            Apply(first.Piece, 1);
            if (second != null)
            {
                Apply(other, -1);
                Apply(second.Piece, 1);
            }
            return false;
        }

        private ValueScenario MakeScenario(bool includeSignals)
        {
            Dictionary<string, double> signals = null;
            if (includeSignals)
            {
                signals = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
                int highestQuality = -1;
                for (int i = 0; i < input.GroupNames.Length; i++)
                {
                    string scope = input.GroupNames[i];
                    signals[scope + "|Count"] = counts[i];
                    signals[scope + "|Tiles"] = tiles[i];
                    signals[scope + "|Value"] = values[i];
                    if (counts[i] > 0) signals[scope + "|ItemMean"] = Math.Round((double)values[i] / counts[i], 2);
                    if (tiles[i] > 0) signals[scope + "|TileMean"] = Math.Round((double)values[i] / tiles[i], 2);
                    if (counts[i] > 0 && countPartitions[i] == 0)
                        highestQuality = Math.Max(highestQuality, "CBASZ".IndexOf(scope[scope.Length - 1]));
                }
                if (highestQuality >= 0) signals["All||HighestQuality"] = highestQuality;

                int maximumArea = 0;
                int largestValue = 0;
                bool uniqueValue = false;
                foreach (var slot in placed)
                {
                    if (slot.Piece.Cells > maximumArea)
                    {
                        maximumArea = slot.Piece.Cells;
                        largestValue = slot.Piece.Value;
                        uniqueValue = true;
                    }
                    else if (slot.Piece.Cells == maximumArea && slot.Piece.Value != largestValue) uniqueValue = false;
                }
                // A tie with different prices cannot determine which item the clue will show.
                if (uniqueValue) signals["Largest||Value"] = largestValue;
            }
            double weight = ReferenceValueWeight(values[0], input.ReferenceLow, input.ReferenceHigh,
                input.RoomValueCenter, input.RoomLogSpread);
            return new ValueScenario { Value = values[0], Weight = weight, Signals = signals };
        }
    }
}
