using System;
using System.Collections.Generic;
using System.Diagnostics;

namespace AuctionTycoonAdvisor
{
    public class BoardCell
    {
        public int Row { get; set; }
        public int Column { get; set; }
    }

    public sealed class BoardItem : BoardCell
    {
        public string Id { get; set; }
        public int? Width { get; set; }
        public int? Height { get; set; }
        public string Quality { get; set; }
        public string Category { get; set; }
        public bool IsAnchor { get; set; }
        public string Confidence { get; set; }
    }

    public class BoardShape
    {
        public int Width { get; set; }
        public int Height { get; set; }
    }

    public sealed class BoardCatalogEntry : BoardShape
    {
        public string Quality { get; set; }
        public string Category { get; set; }
        public long Price { get; set; }
    }

    public sealed class BoardQuestion
    {
        public int Rows { get; set; }
        public int Columns { get; set; }
        public BoardItem[] Items { get; set; }
        public BoardCatalogEntry[] Catalog { get; set; }
        public int? OccupiedMin { get; set; }
        public int? OccupiedMax { get; set; }
        public int? TotalItemCount { get; set; }
        public BoardCell[] KnownEmpty { get; set; }
        public BoardCell[] KnownOccupied { get; set; }
        public bool AssumeTailOnly { get; set; }
        public bool AllowRotation { get; set; }
        public int MaxNodes { get; set; }
        public int TimeoutMs { get; set; }

        public BoardQuestion()
        {
            Rows = 10;
            Columns = 12;
            AssumeTailOnly = true;
            MaxNodes = 30000;
            TimeoutMs = 140;
        }
    }

    public sealed class BoardBounds
    {
        public long ValueMin { get; set; }
        public long ValueMax { get; set; }
        public int UnknownItemMin { get; set; }
        public int UnknownItemMax { get; set; }
        public int OccupiedMin { get; set; }
        public int OccupiedMax { get; set; }
        public bool IsExact { get; set; }
    }

    public sealed class BoardItemResult : BoardCell
    {
        public string Id { get; set; }
        public BoardShape[] FeasibleShapes { get; set; }
        public long? PriceMin { get; set; }
        public long? PriceMax { get; set; }
    }

    public sealed class BoardProfile : BoardShape
    {
        public int MinCount { get; set; }
        public int MaxCount { get; set; }
    }

    public sealed class BoardPlacement : BoardShape
    {
        public string Id { get; set; }
        public int Row { get; set; }
        public int Column { get; set; }
        public bool IsUnknown { get; set; }
    }

    public sealed class BoardLayout
    {
        public int OccupiedCount { get; set; }
        public BoardPlacement[] Placements { get; set; }
    }

    public sealed class BoardResult
    {
        public string Status { get; set; }
        public bool AssumptionApplied { get; set; }
        public bool AssumptionRejected { get; set; }
        public BoardBounds Bounds { get; set; }
        public BoardItemResult[] Items { get; set; }
        public BoardProfile[] Profiles { get; set; }
        public BoardLayout[] Examples { get; set; }
        public int Nodes { get; set; }
        public long ElapsedMs { get; set; }
        public string Message { get; set; }
    }

    public static class BoardPacking
    {
        private const int MaximumCells = 128;

        private struct Cells : IEquatable<Cells>
        {
            public ulong Low;
            public ulong High;

            public void Add(int i)
            {
                if (i < 64) Low |= 1UL << i;
                else High |= 1UL << (i - 64);
            }

            public bool Has(int i)
            {
                return i < 64 ? (Low & (1UL << i)) != 0 : (High & (1UL << (i - 64))) != 0;
            }

            public bool Overlaps(Cells other)
            {
                return ((Low & other.Low) | (High & other.High)) != 0;
            }

            public Cells Union(Cells other)
            {
                return new Cells { Low = Low | other.Low, High = High | other.High };
            }

            public Cells Except(Cells other)
            {
                return new Cells { Low = Low & ~other.Low, High = High & ~other.High };
            }

            public Cells Intersect(Cells other)
            {
                return new Cells { Low = Low & other.Low, High = High & other.High };
            }

            public int Count()
            {
                return CountBits(Low) + CountBits(High);
            }

            private static int CountBits(ulong bits)
            {
                unchecked
                {
                    bits -= (bits >> 1) & 0x5555555555555555UL;
                    bits = (bits & 0x3333333333333333UL) + ((bits >> 2) & 0x3333333333333333UL);
                    bits = (bits + (bits >> 4)) & 0x0f0f0f0f0f0f0f0fUL;
                    return (int)((bits * 0x0101010101010101UL) >> 56);
                }
            }

            public bool Equals(Cells other)
            {
                return Low == other.Low && High == other.High;
            }

            public override bool Equals(object obj)
            {
                return obj is Cells && Equals((Cells)obj);
            }

            public override int GetHashCode()
            {
                unchecked { return (Low.GetHashCode() * 397) ^ High.GetHashCode(); }
            }
        }

        private struct State : IEquatable<State>
        {
            public int Position;
            public int Occupied;
            public int Hidden;
            public Cells Used;

            public bool Equals(State other)
            {
                return Position == other.Position && Occupied == other.Occupied &&
                    Hidden == other.Hidden && Used.Equals(other.Used);
            }

            public override bool Equals(object obj)
            {
                return obj is State && Equals((State)obj);
            }

            public override int GetHashCode()
            {
                unchecked { return (((Used.GetHashCode() * 397) ^ Position) * 397 ^ Occupied) * 397 ^ Hidden; }
            }
        }

        private sealed class ShapePrice
        {
            public int Index;
            public int Width;
            public int Height;
            public long Min;
            public long Max;
            public int Area { get { return Width * Height; } }
        }

        private sealed class Candidate
        {
            public ShapePrice Shape;
            public Cells Mask;
            public int Position;
            public int ItemIndex;
        }

        private sealed class Setup
        {
            public BoardQuestion Question;
            public int Size;
            public int MinTiles;
            public int MaxTiles;
            public int? ExactUnknownItems;
            public Cells Empty;
            public Cells Required;
            public BoardItem[] Items;
            public ShapePrice[] Shapes;
            public Candidate[][] ByItem;
            public Candidate[][] ByPosition;
        }

        private sealed class Budget
        {
            public readonly Stopwatch Clock = Stopwatch.StartNew();
            public int Nodes;
            public int NodeLimit;
            public int TimeLimit;

            public void Visit()
            {
                ++Nodes;
                if (Nodes > NodeLimit || ((Nodes & 31) == 1 && Clock.ElapsedMilliseconds >= TimeLimit))
                    throw new BudgetExceededException();
            }
        }

        private sealed class BudgetExceededException : Exception { }
        private sealed class ImpossibleException : Exception
        {
            public ImpossibleException(string message) : base(message) { }
        }

        private struct AreaBounds
        {
            public bool Found;
            public long MinPrice;
            public long MaxPrice;
            public int MinCount;
            public int MaxCount;

            public void Include(long minPrice, long maxPrice, int minCount, int maxCount)
            {
                if (!Found)
                {
                    Found = true;
                    MinPrice = minPrice;
                    MaxPrice = maxPrice;
                    MinCount = minCount;
                    MaxCount = maxCount;
                    return;
                }
                MinPrice = Math.Min(MinPrice, minPrice);
                MaxPrice = Math.Max(MaxPrice, maxPrice);
                MinCount = Math.Min(MinCount, minCount);
                MaxCount = Math.Max(MaxCount, maxCount);
            }
        }

        public static BoardResult Solve(BoardQuestion question)
        {
            Budget budget = new Budget();
            BoardResult output = new BoardResult
            {
                Items = new BoardItemResult[0],
                Profiles = new BoardProfile[0],
                Examples = new BoardLayout[0]
            };
            try
            {
                if (question == null) throw new ArgumentException("No board input.");
                budget.NodeLimit = Math.Max(1, Math.Min(question.MaxNodes, 1000000));
                budget.TimeLimit = Math.Max(1, Math.Min(question.TimeoutMs, 10000));
                Setup setup = Prepare(question);
                output.Items = GetItems(setup, null);
                BoardBounds relaxed = Relax(setup);
                if (relaxed == null) throw new ImpossibleException("Tile and item evidence are inconsistent.");

                bool hasExactTiles = question.OccupiedMin.HasValue && question.OccupiedMin == question.OccupiedMax;
                bool hasExplicitCells = (question.KnownEmpty != null && question.KnownEmpty.Length > 0) ||
                    (question.KnownOccupied != null && question.KnownOccupied.Length > 0);
                bool prefix = question.AssumeTailOnly && (hasExactTiles || hasExplicitCells);
                Search current = null;
                try
                {
                    if (prefix)
                    {
                        current = new Search(setup, budget, true);
                        if (current.TryComplete(output))
                        {
                            output.AssumptionApplied = true;
                            output.Status = "Exact";
                            return output;
                        }
                        output.AssumptionRejected = true;
                    }

                    current = new Search(setup, budget, false);
                    if (!current.TryComplete(output))
                        throw new ImpossibleException("No board layout matches the supplied evidence.");
                    output.Status = "Exact";
                    return output;
                }
                catch (BudgetExceededException)
                {
                    output.Bounds = relaxed;
                    output.Status = "Limited";
                    if (current != null && current.FirstExample != null)
                        output.Examples = new BoardLayout[] { current.FirstExample };
                    output.Message = "Search budget reached. Bounds include every layout allowed by item and tile totals.";
                    return output;
                }
            }
            catch (ArgumentException ex)
            {
                output.Status = "Invalid";
                output.Message = ex.Message;
                return output;
            }
            catch (ImpossibleException ex)
            {
                output.Status = "Infeasible";
                output.Message = ex.Message;
                return output;
            }
            finally
            {
                output.Nodes = budget.Nodes;
                output.ElapsedMs = budget.Clock.ElapsedMilliseconds;
            }
        }

        private static Setup Prepare(BoardQuestion question)
        {
            if (question.Rows <= 0 || question.Columns <= 0 || (long)question.Rows * question.Columns > MaximumCells)
                throw new ArgumentException("Board dimensions must contain 1–128 cells.");
            int size = question.Rows * question.Columns;
            int min = question.OccupiedMin ?? 0;
            int max = question.OccupiedMax ?? size;
            if (min < 0 || max > size || min > max)
                throw new ArgumentException("Occupied tile range is outside the board.");
            if (question.TotalItemCount < 0 || question.TotalItemCount > size)
                throw new ArgumentException("Total item count is outside the board.");
            if (question.Catalog == null || question.Catalog.Length == 0)
                throw new ArgumentException("A catalog with item dimensions and prices is required.");
            foreach (BoardCatalogEntry entry in question.Catalog)
            {
                if (entry == null || entry.Width <= 0 || entry.Height <= 0 || entry.Price < 0 ||
                    entry.Price > long.MaxValue / MaximumCells)
                    throw new ArgumentException("A catalog entry has invalid dimensions or price.");
            }
            Cells empty = ReadCells(question, question.KnownEmpty);
            Cells required = ReadCells(question, question.KnownOccupied);
            BoardItem[] items = question.Items ?? new BoardItem[0];
            int? unknownItems = question.TotalItemCount - items.Length;
            if (unknownItems < 0)
                throw new ImpossibleException("More shown items than the stated total item count.");
            Cells anchors = new Cells();
            int[] positions = new int[items.Length];
            for (int i = 0; i < items.Length; i++)
            {
                BoardItem item = items[i];
                if (item == null || item.Width <= 0 || item.Height <= 0)
                    throw new ArgumentException("A shown item has invalid dimensions.");
                int position = PositionOf(question, item);
                if (anchors.Has(position))
                    throw new ArgumentException("Two shown items share a top-left cell.");
                positions[i] = position;
                anchors.Add(position);
            }
            required = required.Union(anchors);
            if (required.Overlaps(empty))
                throw new ImpossibleException("A confirmed cell is both occupied and empty.");

            ShapePrice[] shapes = CollectShapes(question, null, null);
            Dictionary<int, int> shapeIndices = new Dictionary<int, int>();
            for (int i = 0; i < shapes.Length; i++)
            {
                shapes[i].Index = i;
                shapeIndices.Add(ShapeKey(shapes[i].Width, shapes[i].Height), i);
            }
            Candidate[][] byItem = new Candidate[items.Length][];
            Candidate[][] byPosition = new Candidate[size][];
            Cells fixedMasks = new Cells();
            for (int i = 0; i < items.Length; i++)
            {
                BoardItem item = items[i];
                ShapePrice[] matches = CollectShapes(question, item.Quality, item.Category);
                Cells own = new Cells();
                own.Add(positions[i]);
                Cells otherAnchors = anchors.Except(own);
                List<Candidate> fitting = new List<Candidate>();
                foreach (ShapePrice shape in matches)
                {
                    if ((item.Width.HasValue && item.Width != shape.Width) ||
                        (item.Height.HasValue && item.Height != shape.Height)) continue;
                    shape.Index = shapeIndices[ShapeKey(shape.Width, shape.Height)];
                    Candidate candidate = MakeCandidate(question, shape, positions[i], i, empty.Union(otherAnchors));
                    if (candidate != null) fitting.Add(candidate);
                }
                if (fitting.Count == 0) throw new ImpossibleException("No catalog shape fits shown item " + (item.Id ?? (i + 1).ToString()) + ".");
                byItem[i] = fitting.ToArray();
                if (fitting.Count != 1) continue;
                if (fixedMasks.Overlaps(fitting[0].Mask)) throw new ImpossibleException("Confirmed rectangles overlap.");
                fixedMasks = fixedMasks.Union(fitting[0].Mask);
            }

            for (int i = 0; i < items.Length; i++)
            {
                if (byItem[i].Length > 1)
                {
                    List<Candidate> clear = new List<Candidate>();
                    foreach (Candidate candidate in byItem[i])
                        if (!fixedMasks.Overlaps(candidate.Mask)) clear.Add(candidate);
                    if (clear.Count == 0) throw new ImpossibleException("No shown item shape fits beside the confirmed rectangles.");
                    byItem[i] = clear.ToArray();
                }
                byPosition[positions[i]] = byItem[i];
            }

            Cells reserved = empty.Union(anchors).Union(fixedMasks);
            for (int i = 0; i < size; i++)
            {
                if (byPosition[i] != null) continue;
                if (reserved.Has(i))
                {
                    byPosition[i] = new Candidate[0];
                    continue;
                }
                List<Candidate> fitting = new List<Candidate>();
                foreach (ShapePrice shape in shapes)
                {
                    Candidate candidate = MakeCandidate(question, shape, i, -1, reserved);
                    if (candidate != null) fitting.Add(candidate);
                }
                byPosition[i] = fitting.ToArray();
            }

            return new Setup
            {
                Question = question, Size = size,
                MinTiles = Math.Max(Math.Max(min, required.Count()), question.TotalItemCount ?? 0),
                MaxTiles = Math.Min(max, size - empty.Count()), ExactUnknownItems = unknownItems,
                Empty = empty, Required = required,
                Items = items, Shapes = shapes, ByItem = byItem, ByPosition = byPosition
            };
        }

        private static Cells ReadCells(BoardQuestion question, BoardCell[] supplied)
        {
            Cells cells = new Cells();
            if (supplied != null)
                foreach (BoardCell cell in supplied) cells.Add(PositionOf(question, cell));
            return cells;
        }

        private static int PositionOf(BoardQuestion question, BoardCell cell)
        {
            if (cell == null || cell.Row < 1 || cell.Row > question.Rows ||
                cell.Column < 1 || cell.Column > question.Columns)
                throw new ArgumentException("A cell is outside the board. Rows and columns start at 1.");
            return (cell.Row - 1) * question.Columns + cell.Column - 1;
        }

        private static bool Matches(string actual, string required)
        {
            return string.IsNullOrWhiteSpace(required) ||
                string.Equals((actual ?? "").Trim(), required.Trim(), StringComparison.OrdinalIgnoreCase);
        }

        private static int ShapeKey(int width, int height)
        {
            return width * (MaximumCells + 1) + height;
        }

        private static ShapePrice[] CollectShapes(BoardQuestion question, string quality, string category)
        {
            Dictionary<int, ShapePrice> map = new Dictionary<int, ShapePrice>();
            foreach (BoardCatalogEntry entry in question.Catalog)
            {
                if (!Matches(entry.Quality, quality) || !Matches(entry.Category, category)) continue;
                IncludeShape(question, map, entry.Width, entry.Height, entry.Price);
                if (question.AllowRotation && entry.Width != entry.Height)
                    IncludeShape(question, map, entry.Height, entry.Width, entry.Price);
            }
            List<ShapePrice> result = new List<ShapePrice>(map.Values);
            result.Sort(delegate(ShapePrice left, ShapePrice right)
            {
                int byArea = right.Area.CompareTo(left.Area);
                return byArea != 0 ? byArea : left.Width.CompareTo(right.Width);
            });
            return result.ToArray();
        }

        private static void IncludeShape(BoardQuestion question, Dictionary<int, ShapePrice> map, int width, int height, long price)
        {
            if (width > question.Columns || height > question.Rows) return;
            int key = ShapeKey(width, height);
            ShapePrice shape;
            if (!map.TryGetValue(key, out shape))
            {
                map.Add(key, new ShapePrice { Width = width, Height = height, Min = price, Max = price });
                return;
            }
            shape.Min = Math.Min(shape.Min, price);
            shape.Max = Math.Max(shape.Max, price);
        }

        private static Candidate MakeCandidate(BoardQuestion question, ShapePrice shape, int position, int itemIndex, Cells blocked)
        {
            int row = position / question.Columns;
            int column = position % question.Columns;
            if (row + shape.Height > question.Rows || column + shape.Width > question.Columns) return null;
            Cells mask = new Cells();
            for (int y = 0; y < shape.Height; y++)
                for (int x = 0; x < shape.Width; x++) mask.Add(position + y * question.Columns + x);
            if (blocked.Overlaps(mask)) return null;
            return new Candidate { Shape = shape, Mask = mask, Position = position, ItemIndex = itemIndex };
        }

        private static BoardItemResult[] GetItems(Setup setup, HashSet<int>[] supported)
        {
            BoardItemResult[] result = new BoardItemResult[setup.Items.Length];
            for (int i = 0; i < result.Length; i++)
            {
                BoardItem item = setup.Items[i];
                List<BoardShape> shapes = new List<BoardShape>();
                long? min = null;
                long? max = null;
                foreach (Candidate candidate in setup.ByItem[i])
                {
                    ShapePrice shape = candidate.Shape;
                    if (supported != null && !supported[i].Contains(shape.Index)) continue;
                    shapes.Add(new BoardShape { Width = shape.Width, Height = shape.Height });
                    min = min.HasValue ? Math.Min(min.Value, shape.Min) : shape.Min;
                    max = max.HasValue ? Math.Max(max.Value, shape.Max) : shape.Max;
                }
                result[i] = new BoardItemResult
                {
                    Id = item.Id, Row = item.Row, Column = item.Column, FeasibleShapes = shapes.ToArray(),
                    PriceMin = min, PriceMax = max
                };
            }
            return result;
        }

        private static BoardBounds Relax(Setup setup)
        {
            if (setup.MinTiles > setup.MaxTiles) return null;
            int capacity = setup.MaxTiles;
            AreaBounds[] known = new AreaBounds[capacity + 1];
            known[0].Include(0, 0, 0, 0);
            foreach (Candidate[] candidates in setup.ByItem)
            {
                AreaBounds[] next = new AreaBounds[capacity + 1];
                for (int area = 0; area <= capacity; area++)
                {
                    if (!known[area].Found) continue;
                    foreach (Candidate placement in candidates)
                    {
                        ShapePrice shape = placement.Shape;
                        int total = area + shape.Area;
                        if (total <= capacity)
                            next[total].Include(known[area].MinPrice + shape.Min, known[area].MaxPrice + shape.Max, 0, 0);
                    }
                }
                known = next;
            }

            AreaBounds[] unknown = CollectUnknownAreas(setup);
            BoardBounds result = new BoardBounds
            {
                ValueMin = long.MaxValue, UnknownItemMin = int.MaxValue, OccupiedMin = int.MaxValue
            };
            for (int shown = 0; shown <= capacity; shown++)
            {
                if (!known[shown].Found) continue;
                for (int hidden = Math.Max(0, setup.MinTiles - shown); hidden <= capacity - shown; hidden++)
                {
                    if (!unknown[hidden].Found) continue;
                    result.ValueMin = Math.Min(result.ValueMin, known[shown].MinPrice + unknown[hidden].MinPrice);
                    result.ValueMax = Math.Max(result.ValueMax, known[shown].MaxPrice + unknown[hidden].MaxPrice);
                    result.UnknownItemMin = Math.Min(result.UnknownItemMin, unknown[hidden].MinCount);
                    result.UnknownItemMax = Math.Max(result.UnknownItemMax, unknown[hidden].MaxCount);
                    result.OccupiedMin = Math.Min(result.OccupiedMin, shown + hidden);
                    result.OccupiedMax = Math.Max(result.OccupiedMax, shown + hidden);
                }
            }
            return result.OccupiedMin == int.MaxValue ? null : result;
        }

        private static AreaBounds[] CollectUnknownAreas(Setup setup)
        {
            // Drop placement constraints while preserving possible prices for each total area.
            int capacity = setup.MaxTiles;
            AreaBounds[] areas = new AreaBounds[capacity + 1];
            areas[0].Include(0, 0, 0, 0);
            if (setup.ExactUnknownItems.HasValue)
            {
                for (int count = 0; count < setup.ExactUnknownItems.Value; count++)
                {
                    AreaBounds[] next = new AreaBounds[capacity + 1];
                    for (int area = 0; area <= capacity; area++)
                    {
                        if (!areas[area].Found) continue;
                        foreach (ShapePrice shape in setup.Shapes)
                        {
                            int total = area + shape.Area;
                            if (total <= capacity)
                                next[total].Include(areas[area].MinPrice + shape.Min,
                                    areas[area].MaxPrice + shape.Max, count + 1, count + 1);
                        }
                    }
                    areas = next;
                }
                return areas;
            }

            for (int area = 1; area <= capacity; area++)
            {
                foreach (ShapePrice shape in setup.Shapes)
                {
                    int rest = area - shape.Area;
                    if (rest < 0 || !areas[rest].Found) continue;
                    AreaBounds prior = areas[rest];
                    areas[area].Include(prior.MinPrice + shape.Min, prior.MaxPrice + shape.Max,
                        prior.MinCount + 1, prior.MaxCount + 1);
                }
            }
            return areas;
        }

        private sealed class Summary
        {
            public bool Found;
            public long ValueMin;
            public long ValueMax;
            public int UnknownMin;
            public int UnknownMax;
            public int TilesMin;
            public int TilesMax;
            public byte[] Profile;

            public void Include(Summary child, Candidate placement)
            {
                if (!child.Found) return;
                ShapePrice shape = placement == null ? null : placement.Shape;
                int unknown = placement != null && placement.ItemIndex < 0 ? 1 : 0;
                int shapeIndex = unknown == 1 ? shape.Index * 2 : -1;
                long minValue = child.ValueMin + (shape == null ? 0 : shape.Min);
                long maxValue = child.ValueMax + (shape == null ? 0 : shape.Max);
                int minTiles = child.TilesMin + (shape == null ? 0 : shape.Area);
                int maxTiles = child.TilesMax + (shape == null ? 0 : shape.Area);
                if (!Found)
                {
                    Found = true;
                    ValueMin = minValue;
                    ValueMax = maxValue;
                    UnknownMin = child.UnknownMin + unknown;
                    UnknownMax = child.UnknownMax + unknown;
                    TilesMin = minTiles;
                    TilesMax = maxTiles;
                    Profile = (byte[])child.Profile.Clone();
                    if (shapeIndex >= 0)
                    {
                        Profile[shapeIndex]++;
                        Profile[shapeIndex + 1]++;
                    }
                    return;
                }
                ValueMin = Math.Min(ValueMin, minValue);
                ValueMax = Math.Max(ValueMax, maxValue);
                UnknownMin = Math.Min(UnknownMin, child.UnknownMin + unknown);
                UnknownMax = Math.Max(UnknownMax, child.UnknownMax + unknown);
                TilesMin = Math.Min(TilesMin, minTiles);
                TilesMax = Math.Max(TilesMax, maxTiles);
                for (int i = 0; i < Profile.Length; i += 2)
                {
                    int increment = i == shapeIndex ? 1 : 0;
                    Profile[i] = (byte)Math.Min(Profile[i], child.Profile[i] + increment);
                    Profile[i + 1] = (byte)Math.Max(Profile[i + 1], child.Profile[i + 1] + increment);
                }
            }
        }

        private sealed class Search
        {
            private readonly Setup setup;
            private readonly Budget budget;
            private readonly bool prefix;
            private readonly int minimum;
            private readonly int maximum;
            private readonly Cells blocked;
            private readonly Cells required;
            private readonly Cells[] availableAfter;
            private readonly HashSet<int>[] supported;
            private readonly List<Candidate> fixedItems = new List<Candidate>();
            private readonly List<Candidate> activePlacements = new List<Candidate>();
            private readonly Dictionary<State, Summary> memo = new Dictionary<State, Summary>();
            private readonly Summary success;
            private readonly Summary failure = new Summary();
            private readonly Cells fixedCells;
            private readonly long fixedMin;
            private readonly long fixedMax;
            private readonly bool impossible;
            public BoardLayout FirstExample { get; private set; }

            public Search(Setup setup, Budget budget, bool prefix)
            {
                this.setup = setup;
                this.budget = budget;
                this.prefix = prefix;
                blocked = setup.Empty;
                required = setup.Required;
                minimum = setup.MinTiles;
                maximum = setup.MaxTiles;
                supported = new HashSet<int>[setup.Items.Length];
                for (int i = 0; i < setup.ByItem.Length; i++)
                {
                    supported[i] = new HashSet<int>();
                    if (setup.ByItem[i].Length != 1) continue;
                    Candidate placement = setup.ByItem[i][0];
                    if (fixedCells.Overlaps(placement.Mask))
                    {
                        impossible = true;
                        return;
                    }
                    fixedCells = fixedCells.Union(placement.Mask);
                    fixedItems.Add(placement);
                    supported[i].Add(placement.Shape.Index);
                    fixedMin += placement.Shape.Min;
                    fixedMax += placement.Shape.Max;
                }
                required = required.Union(fixedCells);

                if (prefix)
                {
                    for (int i = 0; i < setup.Size; i++)
                    {
                        if (required.Has(i)) minimum = Math.Max(minimum, i + 1);
                        if (blocked.Has(i)) maximum = Math.Min(maximum, i);
                    }
                    if (minimum > maximum)
                    {
                        impossible = true;
                        return;
                    }
                    for (int i = 0; i < minimum; i++) required.Add(i);
                    for (int i = maximum; i < setup.Size; i++) blocked.Add(i);
                }

                availableAfter = new Cells[setup.Size + 1];
                for (int i = setup.Size - 1; i >= 0; i--)
                {
                    availableAfter[i] = availableAfter[i + 1];
                    if (!blocked.Has(i)) availableAfter[i].Add(i);
                }
                success = new Summary { Found = true, Profile = new byte[setup.Shapes.Length * 2] };
            }

            public bool TryComplete(BoardResult result)
            {
                if (impossible) return false;
                int fixedCount = fixedCells.Count();
                Summary complete = Visit(0, fixedCells, fixedCount, 0);
                if (!complete.Found) return false;
                result.Bounds = new BoardBounds
                {
                    ValueMin = fixedMin + complete.ValueMin, ValueMax = fixedMax + complete.ValueMax,
                    UnknownItemMin = complete.UnknownMin, UnknownItemMax = complete.UnknownMax,
                    OccupiedMin = fixedCount + complete.TilesMin, OccupiedMax = fixedCount + complete.TilesMax,
                    IsExact = true
                };
                result.Items = GetItems(setup, supported);
                List<BoardProfile> profiles = new List<BoardProfile>();
                foreach (ShapePrice shape in setup.Shapes)
                {
                    int max = complete.Profile[shape.Index * 2 + 1];
                    if (max == 0) continue;
                    profiles.Add(new BoardProfile
                    {
                        Width = shape.Width, Height = shape.Height,
                        MinCount = complete.Profile[shape.Index * 2], MaxCount = max
                    });
                }
                result.Profiles = profiles.ToArray();
                result.Examples = new BoardLayout[] { FirstExample };
                return true;
            }

            private int Advance(int position, Cells used)
            {
                while (position < setup.Size && (used.Has(position) || blocked.Has(position))) ++position;
                return position;
            }

            private Summary Visit(int position, Cells used, int occupied, int hidden)
            {
                if (occupied > maximum || hidden > setup.ExactUnknownItems) return failure;
                bool itemCountReached = !setup.ExactUnknownItems.HasValue || hidden == setup.ExactUnknownItems.Value;
                position = Advance(position, used);
                if (position == setup.Size) return occupied >= minimum && itemCountReached ? Accept(occupied) : failure;
                if (occupied == maximum)
                    return itemCountReached && required.Except(used).Count() == 0 ? Accept(occupied) : failure;
                int remainingTiles = availableAfter[position].Except(used).Count();
                if (occupied + remainingTiles < minimum || hidden + remainingTiles < setup.ExactUnknownItems) return failure;
                // Earlier cells can never be reached by a future top-left placement.
                State state = new State
                {
                    Position = position, Occupied = occupied,
                    Hidden = setup.ExactUnknownItems.HasValue ? hidden : 0,
                    Used = used.Intersect(availableAfter[position])
                };
                Summary result;
                if (memo.TryGetValue(state, out result)) return result;
                budget.Visit();
                result = new Summary();
                if (!required.Has(position))
                {
                    if (!prefix)
                        result.Include(Visit(position + 1, used, occupied, hidden), null);
                    else if (itemCountReached && occupied == position && occupied >= minimum)
                        result.Include(Accept(occupied), null);
                }

                Candidate[] choices = setup.ByPosition[position];
                foreach (Candidate candidate in choices)
                {
                    int nextHidden = hidden + (candidate.ItemIndex < 0 ? 1 : 0);
                    if (nextHidden > setup.ExactUnknownItems) continue;
                    if (occupied + candidate.Shape.Area > maximum || used.Overlaps(candidate.Mask) || blocked.Overlaps(candidate.Mask))
                        continue;
                    activePlacements.Add(candidate);
                    Summary child = Visit(position + 1, used.Union(candidate.Mask), occupied + candidate.Shape.Area, nextHidden);
                    activePlacements.RemoveAt(activePlacements.Count - 1);
                    if (!child.Found) continue;
                    if (candidate.ItemIndex >= 0) supported[candidate.ItemIndex].Add(candidate.Shape.Index);
                    result.Include(child, candidate);
                }
                memo.Add(state, result);
                return result;
            }

            private Summary Accept(int occupied)
            {
                if (FirstExample != null) return success;
                List<BoardPlacement> placements = new List<BoardPlacement>();
                foreach (Candidate candidate in fixedItems) placements.Add(ToPlacement(candidate));
                foreach (Candidate candidate in activePlacements) placements.Add(ToPlacement(candidate));
                placements.Sort(delegate(BoardPlacement left, BoardPlacement right)
                {
                    int row = left.Row.CompareTo(right.Row);
                    return row != 0 ? row : left.Column.CompareTo(right.Column);
                });
                FirstExample = new BoardLayout { OccupiedCount = occupied, Placements = placements.ToArray() };
                return success;
            }

            private BoardPlacement ToPlacement(Candidate candidate)
            {
                return new BoardPlacement
                {
                    Id = candidate.ItemIndex < 0 ? null : setup.Items[candidate.ItemIndex].Id,
                    Row = candidate.Position / setup.Question.Columns + 1,
                    Column = candidate.Position % setup.Question.Columns + 1,
                    Width = candidate.Shape.Width, Height = candidate.Shape.Height,
                    IsUnknown = candidate.ItemIndex < 0
                };
            }
        }
    }
}
