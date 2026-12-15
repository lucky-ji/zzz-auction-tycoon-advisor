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

    public sealed class PriceAnswer
    {
        public bool Feasible;
        public int Low;
        public int High;
        public bool Enumerated;
        public int[] Counts = new int[0];
        public string Example = "";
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

        public JointPrice(JointChoice[][] slots, JointChoice[] extras, PriceQuestion[] constraints,
            int extrasNeeded, int low, int high)
        {
            shown = slots.OrderBy(slot => slot.Length).ToArray();
            hidden = extras;
            rules = constraints;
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
            return result;
        }

        private void Search(int index, int firstHidden)
        {
            if (++nodes > 90000 || (nodes % 256 == 0 && timer.ElapsedMilliseconds > 90))
                result.Complete = false;
            if (!result.Complete)
                return;

            if (index == picked.Length)
            {
                int sum = values[0];
                if (sum < minTotal || sum > maxTotal)
                    return;
                for (int i = 0; i < rules.Length; i++)
                {
                    var rule = rules[i];
                    if ((rule.Count >= 0 && counts[i] != rule.Count) || counts[i] < rule.MinCount ||
                        (rule.Cells >= 0 && tiles[i] != rule.Cells) ||
                        values[i] < rule.ValueLow || values[i] > rule.ValueHigh ||
                        !MeanMatches(values[i], counts[i], rule.ItemAverage, rule.ItemUnit) ||
                        !MeanMatches(values[i], tiles[i], rule.TileAverage, rule.TileUnit))
                        return;
                }
                result.Low = Math.Min(result.Low, sum);
                result.High = Math.Max(result.High, sum);
                if (result.Example.Length == 0)
                    result.Example = picked.Select(choice => choice.Name + " " + choice.Value).ToArray();
                return;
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

        private static bool MeanMatches(int sum, int units, decimal mean, decimal precision)
        {
            return precision == 0 || (units > 0 && sum >= (mean - precision) * units &&
                sum <= (mean + precision) * units);
        }
    }

    public static class DiscretePrice
    {
        private struct Bound
        {
            public int Low;
            public int High;

            public Bound(int low, int high)
            {
                Low = low;
                High = high;
            }
        }

        private static Dictionary<int, Bound> ByCell(PriceOption[] options)
        {
            var groups = new Dictionary<int, Bound>();
            foreach (var option in options)
                Merge(groups, option.Cells, option.Value, option.Value);
            return groups;
        }

        private static void Merge(Dictionary<int, Bound> states, int key, int low, int high)
        {
            Bound prior;
            if (states.TryGetValue(key, out prior))
                states[key] = new Bound(Math.Min(prior.Low, low), Math.Max(prior.High, high));
            else
                states[key] = new Bound(low, high);
        }

        public static PriceAnswer Solve(PriceQuestion q)
        {
            if (q.MaxCells < 0 || q.MaxCells > 120 || q.Count > q.MaxCells ||
                q.Cells > q.MaxCells || q.ValueLow > q.ValueHigh)
                return new PriceAnswer();

            int maxArea = q.Cells >= 0 ? q.Cells : q.MaxCells;
            bool trackCount = q.Count >= 0 || q.MinCount > 0 || q.ItemUnit > 0;
            int maxCount = q.Count >= 0 ? q.Count : maxArea;
            int stride = maxArea + 1;
            var shown = new Dictionary<int, Bound> { { 0, new Bound(0, 0) } };
            foreach (var options in q.Shown)
            {
                var next = new Dictionary<int, Bound>();
                var groups = ByCell(options);
                foreach (var prior in shown)
                {
                    int priorCount = prior.Key / stride;
                    int priorArea = prior.Key % stride;
                    foreach (var pair in groups)
                    {
                        int count = priorCount + (trackCount && pair.Key > 0 ? 1 : 0);
                        int area = priorArea + pair.Key;
                        if (count > maxCount || area > maxArea)
                            continue;
                        Merge(next, count * stride + area, prior.Value.Low + pair.Value.Low,
                            prior.Value.High + pair.Value.High);
                    }
                }
                shown = next;
                if (shown.Count == 0)
                    return new PriceAnswer();
            }

            int hiddenArea = Math.Min(q.HiddenCells, maxArea);
            // Tracking this count also respects a global cap on the number of unseen pieces.
            bool hiddenTracksCount = trackCount || q.HiddenCount < hiddenArea;
            int hiddenCount = hiddenTracksCount ? Math.Min(q.HiddenCount, maxCount) : 0;
            var hidden = new Dictionary<int, Bound> { { 0, new Bound(0, 0) } };
            var hiddenGroups = ByCell(q.Hidden);
            for (int area = 0; area <= hiddenArea; area++)
            {
                for (int count = 0; count <= hiddenCount; count++)
                {
                    Bound state;
                    if (!hidden.TryGetValue(count * stride + area, out state))
                        continue;
                    foreach (var pair in hiddenGroups)
                    {
                        if (pair.Key == 0)
                            continue;
                        int nextArea = area + pair.Key;
                        int nextCount = count + (hiddenTracksCount ? 1 : 0);
                        if (nextArea > hiddenArea || nextCount > hiddenCount)
                            continue;
                        Merge(hidden, nextCount * stride + nextArea, state.Low + pair.Value.Low,
                            state.High + pair.Value.High);
                    }
                }
            }

            int low = Int32.MaxValue;
            int high = -1;
            var counts = new SortedSet<int>();
            foreach (var visible in shown)
            {
                foreach (var unseen in hidden)
                {
                    int count = trackCount ? visible.Key / stride + unseen.Key / stride : 0;
                    int area = visible.Key % stride + unseen.Key % stride;
                    if (area > maxArea || count > maxCount || count < q.MinCount || (q.Count >= 0 && count != q.Count) ||
                        (q.Cells >= 0 && area != q.Cells) || (q.ItemUnit > 0 && count == 0) ||
                        (q.TileUnit > 0 && area == 0))
                        continue;

                    int min = Math.Max(q.ValueLow, visible.Value.Low + unseen.Value.Low);
                    int max = Math.Min(q.ValueHigh, visible.Value.High + unseen.Value.High);
                    if (q.ItemUnit > 0)
                        RestrictMean(q.ItemAverage, q.ItemUnit, count, ref min, ref max);
                    if (q.TileUnit > 0)
                        RestrictMean(q.TileAverage, q.TileUnit, area, ref min, ref max);
                    if (max < min)
                        continue;
                    long latticeLow = ((long)min + q.PriceStep - 1) / q.PriceStep * q.PriceStep;
                    int latticeHigh = max / q.PriceStep * q.PriceStep;
                    if (latticeLow > latticeHigh)
                        continue;
                    low = Math.Min(low, (int)latticeLow);
                    high = Math.Max(high, latticeHigh);
                    if (trackCount)
                        counts.Add(count);
                }
            }
            if (high < low)
                return new PriceAnswer();

            var answer = new PriceAnswer { Feasible = true, Low = low, High = high, Counts = counts.ToArray() };
            int largestCount = counts.Count > 0 ? counts.Max : maxArea;
            if (largestCount <= 7 && (q.ValueHigh != Int32.MaxValue || q.ItemUnit > 0 ||
                q.TileUnit > 0 || q.HiddenCells == 0))
            {
                var exact = new EnumeratePrices(q, low, high, largestCount);
                exact.Run();
                if (exact.Exhausted)
                {
                    answer.Feasible = exact.High >= 0;
                    answer.Low = exact.Low;
                    answer.High = exact.High;
                    answer.Enumerated = true;
                    answer.Counts = exact.Counts.ToArray();
                }
                answer.Example = exact.Example;
            }
            return answer;
        }

        private static void RestrictMean(decimal mean, decimal unit, int count, ref int low, ref int high)
        {
            decimal min = (mean - unit) * count;
            decimal max = (mean + unit) * count;
            if (min > Int32.MaxValue || max < 0)
            {
                low = 1;
                high = 0;
                return;
            }
            low = Math.Max(low, (int)Math.Max(0, Math.Ceiling(min)));
            high = Math.Min(high, (int)Math.Min(Int32.MaxValue, Math.Floor(max)));
        }

        private sealed class EnumeratePrices
        {
            private readonly PriceQuestion q;
            private readonly PriceOption[][] shown;
            private readonly PriceOption[] hidden;
            private readonly int low;
            private readonly int high;
            private readonly int maxCount;
            private readonly int[] prices;
            private int nodes;

            public bool Exhausted = true;
            public int Low = Int32.MaxValue;
            public int High = -1;
            public string Example = "";
            public readonly SortedSet<int> Counts = new SortedSet<int>();

            public EnumeratePrices(PriceQuestion question, int min, int max, int largestCount)
            {
                q = question;
                shown = q.Shown.Select(Distinct).Where(s => s.Length != 1 || s[0].Cells != 0)
                    .OrderBy(s => s.Length).ToArray();
                hidden = Distinct(q.Hidden);
                low = min;
                high = max;
                maxCount = largestCount;
                prices = new int[largestCount];
            }

            private static PriceOption[] Distinct(PriceOption[] options)
            {
                return options.GroupBy(o => new { o.Cells, o.Value }).Select(g => g.First())
                    .OrderBy(o => o.Value).ThenBy(o => o.Cells).ToArray();
            }

            public void Run()
            {
                PlaceShown(0, 0, 0, 0);
            }

            private bool Visit(int count, int area, int sum)
            {
                if (++nodes > 80000)
                    Exhausted = false;
                return Exhausted && count <= maxCount && area <= (q.Cells >= 0 ? q.Cells : q.MaxCells) && sum <= high;
            }

            private void PlaceShown(int slot, int count, int area, int sum)
            {
                if (!Visit(count, area, sum))
                    return;
                if (slot == shown.Length)
                {
                    PlaceHidden(0, count, area, sum, 0, 0);
                    return;
                }
                foreach (var item in shown[slot])
                {
                    if (!Exhausted)
                        break;
                    if (item.Cells == 0)
                        PlaceShown(slot + 1, count, area, sum);
                    else if (count < maxCount)
                    {
                        prices[count] = item.Value;
                        PlaceShown(slot + 1, count + 1, area + item.Cells, sum + item.Value);
                    }
                }
            }

            private void PlaceHidden(int first, int count, int area, int sum, int used, int hiddenArea)
            {
                if (!Visit(count, area, sum) || used > q.HiddenCount || hiddenArea > q.HiddenCells)
                    return;
                if ((q.Count < 0 || count == q.Count) && count >= q.MinCount && (q.Cells < 0 || area == q.Cells) &&
                    sum >= low && (q.ItemUnit == 0 || count > 0) && (q.TileUnit == 0 || area > 0))
                {
                    int min = q.ValueLow;
                    int max = q.ValueHigh;
                    if (q.ItemUnit > 0)
                        RestrictMean(q.ItemAverage, q.ItemUnit, count, ref min, ref max);
                    if (q.TileUnit > 0)
                        RestrictMean(q.TileAverage, q.TileUnit, area, ref min, ref max);
                    if (sum >= min && sum <= max)
                    {
                        Low = Math.Min(Low, sum);
                        High = Math.Max(High, sum);
                        Counts.Add(count);
                        if (Example.Length == 0)
                            Example = String.Join(" + ", prices.Take(count)) + " = " + sum;
                    }
                }
                if (count == maxCount || used == q.HiddenCount || hiddenArea == q.HiddenCells)
                    return;
                for (int j = first; j < hidden.Length && Exhausted; j++)
                {
                    var item = hidden[j];
                    prices[count] = item.Value;
                    PlaceHidden(j, count + 1, area + item.Cells, sum + item.Value, used + 1, hiddenArea + item.Cells);
                }
            }
        }
    }
}
