using System;
using System.Collections.Generic;
using System.Linq;

namespace AuctionTycoon
{
    public sealed class PriceOption
    {
        public int Cells;
        public int Value;

        public PriceOption(int cells, int value)
        {
            Cells = cells;
            Value = value;
        }
    }

    public sealed class PriceQuestion
    {
        public PriceOption[][] Shown = new PriceOption[0][];
        public PriceOption[] Hidden = new PriceOption[0];
        public int Count = -1;
        public int MinCount;
        public int Cells = -1;
        public int MaxCells = 120;
        public int MinCells;
        public int[] AllowedCells;
        private readonly int[] minCount = new int[121], maxCount = new int[121];
        private readonly int[] priceFloor = new int[121], priceCeiling = new int[121];
        private readonly bool[] hasLayout = new bool[121];

        public void SetLayout(int cells, int least, int most, int low, int high)
        {
            hasLayout[cells] = true;
            minCount[cells] = least;
            maxCount[cells] = most;
            priceFloor[cells] = low;
            priceCeiling[cells] = high;
        }

        internal bool CheckLayout(int count, int cells, ref int low, ref int high)
        {
            if (!hasLayout[cells]) return true;
            low = Math.Max(low, priceFloor[cells]);
            high = Math.Min(high, priceCeiling[cells]);
            return count >= minCount[cells] && count <= maxCount[cells];
        }
        public PriceAnswer Domain;
        public int HiddenCells = 120;
        public int HiddenCount = 120;
        public int ValueLow = 0;
        public int ValueHigh = Int32.MaxValue;
        public decimal ItemAverage;
        public decimal ItemUnit;
        public decimal TileAverage;
        public decimal TileUnit;
        public int PriceStep = 1;
    }

    // A band belongs to one (item count, occupied cells) pair.  Its endpoints
    // are inclusive, and all prices in it have the same remainder modulo Step.
    public sealed class PriceBand
    {
        public int Count, Cells, Low, High, Step;

        internal bool Limit(int min, int max)
        {
            if (min > High || max < Low) return false;
            if (min > Low) Low += (min - Low + Step - 1) / Step * Step;
            if (max < High) High -= (High - max + Step - 1) / Step * Step;
            return Low <= High;
        }

        public bool Contains(int value)
        {
            return value >= Low && value <= High && (value - Low) % Step == 0;
        }
    }

    public sealed class PriceAnswer
    {
        public bool Feasible;
        public int Low, High;
        public bool Enumerated;
        public int[] Counts = new int[0];
        public int[] Tiles = new int[0];
        public PriceBand[] Bands = new PriceBand[0];
        private Dictionary<int, PriceBand[]> index;

        internal void Update()
        {
            index = null;
            Feasible = Bands.Length != 0;
            Low = Feasible ? Bands.Min(b => b.Low) : 0;
            High = Feasible ? Bands.Max(b => b.High) : -1;
            Counts = Bands.Select(b => b.Count).Distinct().OrderBy(n => n).ToArray();
            Tiles = Bands.Select(b => b.Cells).Distinct().OrderBy(n => n).ToArray();
        }

        public bool Allows(int count, int cells, int value)
        {
            if (index == null) index = Bands.GroupBy(b => b.Count * 121 + b.Cells)
                .ToDictionary(g => g.Key, g => g.ToArray());
            PriceBand[] options;
            if (!index.TryGetValue(count * 121 + cells, out options)) return false;
            foreach (var band in options) if (band.Contains(value)) return true;
            return false;
        }

        // Even when joint sampling fails the prior must not fill gaps left by
        // discrete means. Use distinct amounts, not one vote per possible count.
        public int[] PriceGrid(int size)
        {
            var amounts = new SortedSet<int>();
            foreach (var b in Bands)
            {
                amounts.Add(b.Low);
                amounts.Add(b.High);
                if (amounts.Count > size || b.High - b.Low > b.Step) break;
            }
            if (amounts.Count <= size && Bands.All(b => b.High - b.Low <= b.Step))
                return amounts.ToArray();

            amounts.Clear();
            double start = Math.Log(1 + Low / 25000.0);
            double end = Math.Log(1 + High / 25000.0);
            for (int i = 0; i < size; i++)
            {
                int target = (int)Math.Round(25000 * (Math.Exp(start + (end - start) * i / (size - 1)) - 1));
                int best = Low;
                foreach (var b in Bands)
                {
                    int v = target <= b.Low ? b.Low : target >= b.High ? b.High :
                        b.Low + (target - b.Low + b.Step / 2) / b.Step * b.Step;
                    if (Math.Abs(v - target) < Math.Abs(best - target)) best = v;
                    if (best == target) break;
                }
                amounts.Add(best);
            }
            return amounts.ToArray();
        }
    }

    public sealed class JointChoice
    {
        public int Cells;
        public int Value;
        public int[] Groups;
        public string Name;
    }

    public sealed class JointAnswer
    {
        public bool Complete = true;
        public int Low = Int32.MaxValue;
        public int High = -1;
        public string[] Example = new string[0];
    }

    public sealed class JointPrice
    {
        private readonly JointChoice[][] shown;
        private readonly JointChoice[] hidden;
        private readonly PriceQuestion[] rules;
        private readonly int hiddenCount;
        private readonly int[] counts;
        private readonly int[] tiles;
        private readonly int[] values;
        private readonly JointChoice[] picked;
        private readonly int minTotal;
        private readonly int maxTotal;
        private readonly System.Diagnostics.Stopwatch timer = System.Diagnostics.Stopwatch.StartNew();
        private readonly JointAnswer result = new JointAnswer();
        private int nodes;
        private readonly Dictionary<long, PriceBand>[] witnesses;

        public JointPrice(JointChoice[][] slots, JointChoice[] extras, PriceQuestion[] constraints,
            int extrasNeeded, int low, int high)
        {
            shown = slots.OrderBy(slot => slot.Length).ToArray();
            hidden = extras;
            rules = constraints;
            witnesses = rules.Select(r => new Dictionary<long, PriceBand>()).ToArray();
            hiddenCount = extrasNeeded;
            counts = new int[rules.Length];
            tiles = new int[rules.Length];
            values = new int[rules.Length];
            picked = new JointChoice[shown.Length + hiddenCount];
            minTotal = low;
            maxTotal = high;
        }

        public JointAnswer Solve()
        {
            Search(0, 0);
            if (result.Complete && result.High >= 0)
            {
                for (int g = 0; g < rules.Length; g++)
                {
                    var domain = rules[g].Domain;
                    if (domain == null) continue;
                    domain.Bands = witnesses[g].Values.ToArray();
                    domain.Enumerated = true;
                    domain.Update();
                }
            }
            return result;
        }

        private void Search(int index, int firstHidden)
        {
            if (++nodes > 90000 || (nodes % 256 == 0 && timer.ElapsedMilliseconds > 90))
                result.Complete = false;
            if (!result.Complete)
                return;

            if (index >= shown.Length)
            {
                int sum = values[0];
                if ((rules[0].Domain != null || index == picked.Length) && sum >= minTotal && sum <= maxTotal && Matches())
                {
                    result.Low = Math.Min(result.Low, sum);
                    result.High = Math.Max(result.High, sum);
                    if (result.Example.Length == 0)
                        result.Example = picked.Take(index).Select(choice => choice.Name + " " + choice.Value).ToArray();
                    for (int i = 0; i < rules.Length; i++)
                    {
                        long id = ((long)(counts[i] * 121 + tiles[i]) << 32) + values[i];
                        if (!witnesses[i].ContainsKey(id))
                            witnesses[i][id] = new PriceBand { Count=counts[i], Cells=tiles[i],
                                Low=values[i], High=values[i], Step=rules[i].PriceStep };
                    }
                }
                if (index == picked.Length) return;
            }

            bool isHidden = index >= shown.Length;
            var candidates = isHidden ? hidden : shown[index];
            for (int j = isHidden ? firstHidden : 0; j < candidates.Length && result.Complete; j++)
            {
                var option = candidates[j];
                bool valid = true;
                foreach (var g in option.Groups)
                {
                    counts[g]++;
                    tiles[g] += option.Cells;
                    values[g] += option.Value;
                    var rule = rules[g];
                    if ((rule.Count >= 0 && counts[g] > rule.Count) ||
                        tiles[g] > (rule.Cells >= 0 ? rule.Cells : rule.MaxCells) || values[g] > rule.ValueHigh)
                        valid = false;
                }
                if (valid && values[0] <= maxTotal)
                {
                    picked[index] = option;
                    Search(index + 1, isHidden ? j : 0);
                }
                foreach (var g in option.Groups)
                {
                    counts[g]--;
                    tiles[g] -= option.Cells;
                    values[g] -= option.Value;
                }
            }
        }

        private bool Matches()
        {
            for (int i = 0; i < rules.Length; i++)
            {
                var q = rules[i];
                if (q.Domain != null)
                {
                    if (!q.Domain.Allows(counts[i], tiles[i], values[i])) return false;
                }
                else if ((q.Count >= 0 && counts[i] != q.Count) || counts[i] < q.MinCount ||
                    tiles[i] < q.MinCells || (q.Cells >= 0 && tiles[i] != q.Cells) ||
                    values[i] < q.ValueLow || values[i] > q.ValueHigh ||
                    !MeanMatches(values[i], counts[i], q.ItemAverage, q.ItemUnit) ||
                    !MeanMatches(values[i], tiles[i], q.TileAverage, q.TileUnit)) return false;
            }
            return true;
        }

        private static bool MeanMatches(int sum, int units, decimal mean, decimal precision)
        {
            return precision == 0 || (units > 0 && sum >= (mean - precision) * units &&
                sum <= (mean + precision) * units);
        }
    }

    public static class DiscretePrice
    {
        private const int Stride = 121;

        private static int Gcd(int a, int b)
        {
            while (b != 0) { int r = a % b; a = b; b = r; }
            return a;
        }

        // Merge alternatives by the gcd of their differences. For example a
        // group made exclusively of 700 and 1,700 pieces has step 1,000 at a
        // fixed count, even if the full catalog uses a step of 50.
        private struct Range
        {
            public int Low, High, Delta;
            public bool Found;

            public void Include(int low, int high, int delta)
            {
                if (!Found)
                {
                    Low = low; High = high; Delta = delta; Found = true;
                    return;
                }
                if (Delta != 1) Delta = Gcd(Delta, Gcd(delta, Math.Abs(Low - low)));
                Low = Math.Min(Low, low);
                High = Math.Max(High, high);
            }

            public bool Contains(int value)
            {
                return Found && value >= Low && value <= High && (Delta == 0 || (value - Low) % Delta == 0);
            }
        }

        private static Dictionary<int, Range> ByCell(PriceOption[] options)
        {
            var groups = new Dictionary<int, Range>();
            foreach (var option in options)
            {
                Range range;
                groups.TryGetValue(option.Cells, out range);
                range.Include(option.Value, option.Value, 0);
                groups[option.Cells] = range;
            }
            return groups;
        }

        private sealed class Table
        {
            public readonly Range[] Data;
            public readonly List<int> Keys = new List<int>();
            private readonly int countLimit, cellLimit;

            public Table(int count, int cells)
            {
                countLimit = count;
                cellLimit = cells;
                Data = new Range[(count + 1) * Stride];
            }

            public void Add(int count, int cells, Range prior, Range extra)
            {
                if (count > countLimit || cells > cellLimit) return;
                int key = count * Stride + cells;
                if (!Data[key].Found) Keys.Add(key);
                Data[key].Include(prior.Low + extra.Low, prior.High + extra.High, Gcd(prior.Delta, extra.Delta));
            }

            public void Extend(int key, Dictionary<int, Range> options, Table target)
            {
                foreach (var group in options)
                    target.Add(key / Stride + (group.Key > 0 ? 1 : 0), key % Stride + group.Key, Data[key], group.Value);
            }
        }

        public static PriceAnswer Solve(PriceQuestion q)
        {
            if (q.MaxCells < 0 || q.MaxCells > 120 || q.Count > q.MaxCells || q.Cells > q.MaxCells ||
                q.ValueLow > q.ValueHigh || q.HiddenCells < 0 || q.HiddenCount < 0) return new PriceAnswer();

            int maxArea = q.Cells >= 0 ? q.Cells : q.MaxCells;
            int maxCount = q.Count >= 0 ? q.Count : Math.Min(maxArea, q.Shown.Length + q.HiddenCount);
            if (maxArea < q.MinCells || maxCount < q.MinCount) return new PriceAnswer();
            var shown = new Table(Math.Min(maxCount, q.Shown.Length), maxArea);
            shown.Add(0, 0, new Range(), new Range());
            foreach (var slot in q.Shown)
            {
                var options = ByCell(slot);
                if (options.Count == 1 && options.ContainsKey(0)) continue;
                var next = new Table(Math.Min(maxCount, q.Shown.Length), maxArea);
                foreach (int key in shown.Keys) shown.Extend(key, options, next);
                shown = next;
                if (shown.Keys.Count == 0) return new PriceAnswer();
            }

            int hiddenArea = Math.Min(q.HiddenCells, maxArea);
            int hiddenCount = Math.Min(Math.Min(q.HiddenCount, maxCount), hiddenArea);
            var hidden = new Table(hiddenCount, hiddenArea);
            var hiddenOptions = ByCell(q.Hidden);
            hiddenOptions.Remove(0);
            hidden.Add(0, 0, new Range(), new Range());
            // Children always have one more item than their parents.
            for (int i = 0; i < hidden.Keys.Count; i++)
                hidden.Extend(hidden.Keys[i], hiddenOptions, hidden);

            var combined = new Table(maxCount, maxArea);
            foreach (int a in shown.Keys)
            foreach (int b in hidden.Keys)
            {
                int count = a / Stride + b / Stride, area = a % Stride + b % Stride;
                if (count < q.MinCount || count > maxCount || area < q.MinCells || area > maxArea ||
                    (q.Count >= 0 && count != q.Count) || (q.Cells >= 0 && area != q.Cells)) continue;
                combined.Add(count, area, shown.Data[a], hidden.Data[b]);
            }

            var bands = new List<PriceBand>();
            foreach (int key in combined.Keys)
            {
                int count = key / Stride, area = key % Stride;
                if ((q.AllowedCells != null && Array.BinarySearch(q.AllowedCells, area) < 0) ||
                    (q.ItemUnit > 0 && count == 0) || (q.TileUnit > 0 && area == 0)) continue;
                var bound = combined.Data[key];
                var band = new PriceBand { Count=count, Cells=area, Low=bound.Low, High=bound.High,
                    Step=bound.Delta > 0 ? bound.Delta : Math.Max(1, q.PriceStep) };
                int low = q.ValueLow, high = q.ValueHigh;
                if (!q.CheckLayout(count, area, ref low, ref high)) continue;
                if (q.ItemUnit > 0) RestrictMean(q.ItemAverage, q.ItemUnit, count, ref low, ref high);
                if (q.TileUnit > 0) RestrictMean(q.TileAverage, q.TileUnit, area, ref low, ref high);
                if (low <= high && band.Limit(low, high)) bands.Add(band);
            }

            var answer = new PriceAnswer();
            if (bands.Count != 0 && (q.ItemUnit > 0 || q.TileUnit > 0 || q.ValueHigh < Int32.MaxValue))
            {
                var probe = new PriceProbe(q, hidden);
                answer.Bands = probe.Refine(bands);
                answer.Enumerated = probe.Complete;
            }
            else answer.Bands = bands.ToArray();
            answer.Update();
            return answer;
        }

        private static void RestrictMean(decimal mean, decimal unit, int count, ref int low, ref int high)
        {
            decimal min = (mean - unit) * count, max = (mean + unit) * count;
            if (min > Int32.MaxValue || max < 0) { low = 1; high = 0; return; }
            low = Math.Max(low, (int)Math.Max(0, Math.Ceiling(min)));
            high = Math.Min(high, (int)Math.Min(Int32.MaxValue, Math.Floor(max)));
        }

        // Search for a witness for each narrow price band. A missing witness
        // only excludes a price if every option was checked. The work limit
        // preserves a conservative outer range on large real-time frames.
        private sealed class PriceProbe
        {
            private readonly PriceOption[][] slots;
            private readonly PriceOption[] extras;
            private readonly Table hidden;
            private readonly HashSet<long> failed = new HashSet<long>();
            private int remaining = 300000;
            private int local;
            public bool Complete = true;

            public PriceProbe(PriceQuestion question, Table table)
            {
                slots = question.Shown.Where(s => s.Any(o => o.Cells > 0)).OrderBy(s => s.Length).ToArray();
                extras = question.Hidden.Where(o => o.Cells > 0).OrderByDescending(o => o.Value).ToArray();
                hidden = table;
            }

            public PriceBand[] Refine(List<PriceBand> bands)
            {
                var result = new List<PriceBand>();
                foreach (var b in bands.OrderBy(b => b.Count))
                {
                    if (remaining <= 0 || (b.High - b.Low) / b.Step > 32)
                    {
                        Complete = false;
                        result.Add(b);
                        continue;
                    }
                    for (int v = b.Low; v <= b.High; v += b.Step)
                    {
                        local = 12000;
                        bool possible = Visit(0, b.Count, b.Cells, v);
                        if (local < 0 || remaining < 0) Complete = false;
                        if (possible) result.Add(new PriceBand { Count=b.Count, Cells=b.Cells, Low=v, High=v, Step=b.Step });
                    }
                }
                return result.ToArray();
            }

            private bool Visit(int slot, int count, int cells, int value)
            {
                if (count < 0 || cells < count || value < 0) return false;
                bool unseen = slot == slots.Length;
                long key = 0;
                if (unseen)
                {
                    int pos = count * Stride + cells;
                    if (pos >= hidden.Data.Length || !hidden.Data[pos].Contains(value)) return false;
                    if (hidden.Data[pos].Low == value || hidden.Data[pos].High == value) return true;
                    key = ((long)pos << 32) + value;
                    if (failed.Contains(key)) return false;
                }
                foreach (var o in unseen ? extras : slots[slot])
                {
                    if (--remaining < 0 || --local < 0) return true;
                    if (Visit(unseen ? slot : slot + 1, count - (o.Cells > 0 ? 1 : 0),
                        cells - o.Cells, value - o.Value)) return true;
                }
                if (unseen) failed.Add(key);
                return false;
            }
        }
    }

    // Within one partition (category, quality or item size), counts, cells
    // and prices add up to the whole. Never add across different partitions.
    public static class BoxConstraints
    {
        private struct Span
        {
            public int MinOther, MaxOther, Low, High;
            public bool Found;

            public void Add(int min, int max, int low, int high)
            {
                if (!Found)
                {
                    MinOther = min; MaxOther = max; Low = low; High = high; Found = true;
                    return;
                }
                MinOther = Math.Min(MinOther, min);
                MaxOther = Math.Max(MaxOther, max);
                Low = Math.Min(Low, low);
                High = Math.Max(High, high);
            }
        }

        // Every item occupies at least one cell. Projecting the extra cells
        // also prevents a category from using space required by other items.
        private enum Axis { Count, Cells, Extra }
        private static int Quantity(PriceBand band, Axis axis)
        {
            if (axis == Axis.Count) return band.Count;
            return axis == Axis.Cells ? band.Cells : band.Cells - band.Count;
        }

        private static Span[] Project(PriceAnswer source, Axis axis)
        {
            var result = new Span[121];
            foreach (var b in source.Bands)
            {
                int other = axis == Axis.Count ? b.Cells : b.Count;
                result[Quantity(b, axis)].Add(other, other, b.Low, b.High);
            }
            return result;
        }

        private static void Limit(PriceAnswer source, Span[] allowed, Axis axis)
        {
            source.Bands = source.Bands.Where(b =>
            {
                Span s = allowed[Quantity(b, axis)];
                int other = axis == Axis.Count ? b.Cells : b.Count;
                return s.Found && s.MinOther <= other && other <= s.MaxOther && b.Limit(s.Low, s.High);
            }).ToArray();
        }

        private static void Propagate(PriceAnswer total, PriceAnswer[] parts, Axis axis)
        {
            var groups = parts.Select(g => Project(g, axis)).ToArray();
            var prefix = new Span[groups.Length + 1][];
            prefix[0] = new Span[121];
            prefix[0][0].Add(0, 0, 0, 0);
            for (int g = 0; g < groups.Length; g++)
            {
                var next = prefix[g + 1] = new Span[121];
                for (int i = 0; i <= 120; i++)
                {
                    var a = prefix[g][i];
                    if (!a.Found) continue;
                    for (int j = 0; j <= 120 - i; j++)
                    {
                        var b = groups[g][j];
                        if (b.Found && a.MinOther + b.MinOther <= 120)
                            next[i + j].Add(a.MinOther + b.MinOther, Math.Min(120, a.MaxOther + b.MaxOther),
                                a.Low + b.Low, a.High + b.High);
                    }
                }
            }
            Limit(total, prefix[groups.Length], axis);
            var target = Project(total, axis);
            for (int g = groups.Length - 1; g >= 0; g--)
            {
                var residual = new Span[121];
                var allowed = new Span[121];
                for (int i = 0; i <= 120; i++)
                {
                    var a = prefix[g][i];
                    if (!a.Found) continue;
                    for (int j = 0; j <= 120 - i; j++)
                    {
                        var b = groups[g][j];
                        var t = target[i + j];
                        if (!b.Found || !t.Found || a.MinOther + b.MinOther > t.MaxOther ||
                            a.MaxOther + b.MaxOther < t.MinOther || a.Low + b.Low > t.High || a.High + b.High < t.Low) continue;
                        residual[i].Add(Math.Max(a.MinOther, t.MinOther - b.MaxOther), Math.Min(a.MaxOther, t.MaxOther - b.MinOther),
                            Math.Max(a.Low, t.Low - b.High), Math.Min(a.High, t.High - b.Low));
                        allowed[j].Add(t.MinOther - a.MaxOther, t.MaxOther - a.MinOther, t.Low - a.High, t.High - a.Low);
                    }
                }
                Limit(parts[g], allowed, axis);
                target = residual;
            }
        }

        public static void Refine(PriceAnswer total, PriceAnswer[][] partitions)
        {
            // Separate projections keep work bounded even on the full 120-cell
            // board. The underlying bands always retain both dimensions.
            for (int pass = 0; pass < 3; pass++)
            foreach (var parts in partitions)
            {
                Propagate(total, parts, Axis.Count);
                Propagate(total, parts, Axis.Cells);
                Propagate(total, parts, Axis.Extra);
            }
            total.Update();
            foreach (var group in partitions.SelectMany(p => p)) group.Update();
        }
    }
}
