$ErrorActionPreference = 'Stop'
if (-not ('AuctionTycoonAdvisor.BoardPacking' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot '..\app\BoardPacking.cs')
}

function Assert-Layout {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function New-LayoutQuestion {
    param([int]$Rows, [int]$Columns)
    $question = [AuctionTycoonAdvisor.BoardQuestion]::new()
    $question.Rows = $Rows
    $question.Columns = $Columns
    $question.Catalog = @(
        [AuctionTycoonAdvisor.BoardCatalogEntry]@{ Width=1; Height=1; Quality='C'; Price=10 }
        [AuctionTycoonAdvisor.BoardCatalogEntry]@{ Width=1; Height=2; Quality='B'; Price=100 }
        [AuctionTycoonAdvisor.BoardCatalogEntry]@{ Width=2; Height=1; Quality='B'; Price=100 }
        [AuctionTycoonAdvisor.BoardCatalogEntry]@{ Width=2; Height=3; Quality='A'; Price=500 }
    )
    $question
}

# A solid outline spans rows 7-9. Its bottom-right cell is 108, not 83 or 6.
$q = New-LayoutQuestion 10 12
$q.Items = @([AuctionTycoonAdvisor.BoardItem]@{ Row=7; Column=11; Width=2; Height=3 })
$q.MaxNodes = 1
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($r.Status -eq 'Limited' -and $r.AssumptionApplied) 'Search limit dropped the packed-tail rule.'
Assert-Layout ($r.Bounds.OccupiedMin -eq 108 -and $r.Bounds.OccupiedMax -eq 120) 'The last visible cell was not retained.'
Assert-Layout ($r.OccupiedCounts.Count -eq 13 -and $r.OccupiedCounts[0] -eq 108) 'Wrong prefix candidates.'
$q.KnownEmpty = @([AuctionTycoonAdvisor.BoardCell]@{ Row=10; Column=3 })
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout (($r.OccupiedCounts -join ',') -eq '108,109,110') 'The first confirmed empty cell must cap the prefix.'

# A dashed anchor at the right edge can only be the vertical B item, even if
# a detector supplies a placeholder 1x1 size. It cannot wrap onto the next row.
$q = New-LayoutQuestion 10 12
$q.Items = @([AuctionTycoonAdvisor.BoardItem]@{ Row=8; Column=12; Quality='B'; Width=1; Height=1; IsAnchor=$true })
$q.MaxNodes = 1
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($r.Bounds.OccupiedMin -eq 108 -and $r.Items[0].FeasibleShapes[0].Height -eq 2) 'Dashed anchor incorrectly fixed or wrapped.'
$q.Items[0].Quality = ''
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($r.Bounds.OccupiedMin -eq 96 -and $r.Items[0].FeasibleShapes.Count -eq 2) 'A dashed anchor with no quality must allow 1x1.'

# Three isolated gaps require three hidden pieces, even with dominoes in the catalog.
$q = New-LayoutQuestion 1 5
$q.Items = @(foreach ($column in 2,4) { [AuctionTycoonAdvisor.BoardItem]@{ Row=1; Column=$column; Width=1; Height=1 } })
$q.KnownOccupied = @([AuctionTycoonAdvisor.BoardCell]@{ Row=1; Column=5 })
$q.MaxNodes = 1
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($r.Bounds.UnknownItemMin -eq 3 -and $r.Bounds.ValueMax -eq 50) 'An item crossed a solid outline.'
$q.TotalItemCount = 4
Assert-Layout (([AuctionTycoonAdvisor.BoardPacking]::Solve($q)).Status -eq 'Infeasible') 'An impossible item count was accepted.'

# A hidden 2x1 catalog permits only even prefix lengths. Its exact and relaxed
# calculations must both retain the holes in that set.
$q = New-LayoutQuestion 2 4
$q.Catalog = @($q.Catalog[2])
$q.KnownOccupied = @([AuctionTycoonAdvisor.BoardCell]@{ Row=1; Column=2 })
foreach ($budget in 1,30000) {
    $q.MaxNodes = $budget
    $r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
    Assert-Layout (($r.OccupiedCounts -join ',') -eq '2,4,6,8') 'Impossible odd total retained.'
    Assert-Layout ($null -eq $r.BoundsByOccupied[3] -and $r.BoundsByOccupied[4].ValueMax -eq 200) 'Wrong conditional price lookup.'
    Assert-Layout ($r.Bounds.IsExact -eq ($budget -gt 1)) 'Unexpected search completeness.'
    Assert-Layout ($r.Bounds.ValueMin -eq 100 -and $r.Bounds.ValueMax -eq 400) 'Wrong price bounds from tile candidates.'
}

# Prefixes with different costs can have the same suffix. Cached search states
# must keep both paths and include the fixed item in prices, but only count extras.
$q = New-LayoutQuestion 1 4
$q.Items = @([AuctionTycoonAdvisor.BoardItem]@{ Row=1; Column=1; Width=1; Height=1 })
foreach ($budget in 1,30000) {
    $q.MaxNodes = $budget
    $r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
    $three = $r.BoundsByOccupied[3]
    $four = $r.BoundsByOccupied[4]
    Assert-Layout ($three.ValueMin -eq 30 -and $three.ValueMax -eq 110) 'Three-cell prefix price range failed.'
    Assert-Layout ($three.UnknownItemMin -eq 1 -and $three.UnknownItemMax -eq 2) 'Three-cell prefix item range failed.'
    Assert-Layout ($four.ValueMin -eq 40 -and $four.ValueMax -eq 120) 'Four-cell prefix price range failed.'
    Assert-Layout ($four.UnknownItemMin -eq 2 -and $four.UnknownItemMax -eq 3) 'Four-cell prefix item range failed.'
    Assert-Layout ($three.IsExact -eq ($budget -gt 1) -and $four.IsExact -eq $three.IsExact) 'Wrong per-prefix completeness.'
}

# Two confirmed cells cannot be separated by an empty cell under the game rule.
$q = New-LayoutQuestion 1 3
$q.KnownOccupied = @([AuctionTycoonAdvisor.BoardCell]@{ Row=1; Column=3 })
$q.KnownEmpty = @([AuctionTycoonAdvisor.BoardCell]@{ Row=1; Column=2 })
Assert-Layout (([AuctionTycoonAdvisor.BoardPacking]::Solve($q)).Status -eq 'Infeasible') 'Switched to a layout with an internal hole.'
$q.AssumeTailOnly = $false
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($r.Status -eq 'Exact' -and $r.Bounds.OccupiedMin -eq 1) 'Explicit non-prefix mode failed.'

function Get-LayoutSignature {
    param($Layout)
    ($Layout.Placements | ForEach-Object { '{0},{1},{2},{3}' -f $_.Row,$_.Column,$_.Width,$_.Height }) -join '|'
}

# Five cells with a fixed 1x1 first item permit 1, 1, 2, 3, 5 arrangements.
$q = New-LayoutQuestion 1 5
$q.Items = @([AuctionTycoonAdvisor.BoardItem]@{ Id='R1C1'; Row=1; Column=1; Width=1; Height=1 })
$first = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
Assert-Layout ($first.Examples.Count -eq 1) 'Default sample count changed.'
foreach ($limit in 5,96) {
    $q.SampleLimit = $limit
    $r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
    Assert-Layout ($r.Examples.Count -eq [math]::Min(12,$limit)) 'Sample cap or complete enumeration failed.'
    Assert-Layout ((Get-LayoutSignature $r.Examples[0]) -eq (Get-LayoutSignature $first.Examples[0])) 'First layout changed.'
    Assert-Layout (@($r.Examples.OccupiedCount | Sort-Object -Unique).Count -eq 5) 'Failed to cover different prefixes.'
    $keys = @($r.Examples | ForEach-Object { Get-LayoutSignature $_ } | Sort-Object -Unique)
    Assert-Layout ($keys.Count -eq $r.Examples.Count) 'Repeated layout in samples.'
    foreach ($layout in $r.Examples) {
        Assert-Layout ($layout.Placements[0].Id -eq 'R1C1' -and -not $layout.Placements[0].IsUnknown) 'Missing fixed item.'
        Assert-Layout (($layout.Placements | Measure-Object Width -Sum).Sum -eq $layout.OccupiedCount) 'Bad sample coverage.'
    }
}

# More paths than fit in 64 bits must not overflow or force exhaustive enumeration.
$q = New-LayoutQuestion 1 120
$q.OccupiedMin = 120
$q.SampleLimit = 96
$r = [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
$keys = @($r.Examples | ForEach-Object { Get-LayoutSignature $_ } | Sort-Object -Unique)
Assert-Layout ($r.Status -eq 'Exact' -and $keys.Count -eq 96) 'Large path-count sampling failed.'

Write-Output 'Layout tests passed.'
