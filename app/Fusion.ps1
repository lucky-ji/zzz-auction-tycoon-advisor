# Known table/record facts keep their original printed precision for the price solver.
function ConvertFrom-AuctionBoardNotes {
    param([AllowEmptyString()][string]$Text)
    foreach ($line in ($Text -split '\r?\n')) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $match = [regex]::Match($line.Trim(), '^(R(?<row>\d{1,2})C(?<col>\d{1,2}))\s+(?<detail>.+)$', 'IgnoreCase')
        if (-not $match.Success) { continue }
        $row = [int]$match.Groups['row'].Value
        $column = [int]$match.Groups['col'].Value
        $detail = $match.Groups['detail'].Value.Trim()
        $kind = if ($detail -in '空','有') { $detail } else { '物品' }
        $parts = $detail -split '\|',2
        $quality = [regex]::Match($parts[0], '(?i)(?:^|\s)([CBASZ])(?:级)?(?=\s|$)').Groups[1].Value.ToUpperInvariant()
        $category = [regex]::Match($parts[0], '工业物资|日用服饰|收藏纪念|音像文件|战术装备|珠宝饰品').Value
        $shape = [regex]::Match($parts[0], '(\d{1,2})\s*[xX×]\s*(\d{1,2})')
        [pscustomobject]@{
            Id="R${row}C${column}"; Row=$row; Column=$column; Kind=$kind; Quality=$quality; Category=$category
            Width=[int]$shape.Groups[1].Value; Height=[int]$shape.Groups[2].Value; IsAnchor=-not $shape.Success
            Name=$(if ($parts.Count -gt 1) { $parts[1].Trim() }); Confidence=1.0
        }
    }
}

function ConvertTo-AuctionPriceOptions {
    param([object[]]$Entries)
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($entry in $Entries) {
        $cells = [int]$entry.Cells
        $value = [int]$entry.Value
        if ($seen.Add("$cells/$value")) { [AuctionTycoon.PriceOption]::new($cells, $value) }
    }
}

function Get-AuctionGroupRows {
    param([string]$Group, [object[]]$Catalog)
    $type, $key = $Group -split ':',2
    switch ($type) {
        'All' { $Catalog }
        'Quality' { $Catalog | Where-Object Quality -eq $key }
        'Category' { $Catalog | Where-Object Category -eq $key }
        'Area' { $Catalog | Where-Object Cells -eq $key }
    }
}

function Limit-AuctionBoxChoices {
    param($Slots,[object[]]$Catalog,[hashtable]$Groups)
    $hidden = $Catalog
    for ($pass = 0; $pass -lt 3; $pass++) {
        $changed = $false
        foreach ($group in ($Groups.Keys | Where-Object { $_ -ne 'All' } | Sort-Object)) {
            $rules = $Groups[$group]
            $count = ConvertFrom-AuctionAmount ([string]$rules['Count'])
            $tiles = ConvertFrom-AuctionAmount ([string]$rules['Tiles'])
            $value = ConvertFrom-AuctionAmount ([string]$rules['Value'])
            $itemMean = ConvertFrom-AuctionAmount ([string]$rules['ItemMean'])
            $tileMean = ConvertFrom-AuctionAmount ([string]$rules['TileMean'])
            $maxCount = if ($null -ne $count -and -not $count.Abbreviated) { $count.Value } else { 120 }
            $maxTiles = if ($null -ne $tiles -and -not $tiles.Abbreviated) { $tiles.Value } else { 120 }
            $maxValue = if ($null -ne $value) { $value.Value + $(if ($value.Abbreviated) {$value.Unit} else {0}) } else { [int]::MaxValue }
            $minTiles = if ($null -ne $tiles -and -not $tiles.Abbreviated) { $tiles.Value } else { 0 }
            $minValue = if ($null -ne $value) { $value.Value - $(if ($value.Abbreviated) {$value.Unit} else {0}) } else { 0 }
            if ($null -ne $count -and -not $count.Abbreviated -and $null -ne $itemMean) {
                $maxValue = [math]::Min($maxValue, ($itemMean.Value+$itemMean.Unit)*$count.Value)
                $minValue = [math]::Max($minValue, ($itemMean.Value-$itemMean.Unit)*$count.Value)
            }
            if ($null -ne $tiles -and -not $tiles.Abbreviated -and $null -ne $tileMean) {
                $maxValue = [math]::Min($maxValue, ($tileMean.Value+$tileMean.Unit)*$tiles.Value)
                $minValue = [math]::Max($minValue, ($tileMean.Value-$tileMean.Unit)*$tiles.Value)
            }
            if ($maxCount -eq 120 -and $maxTiles -eq 120 -and $maxValue -eq [int]::MaxValue) { continue }
            $names = @{}
            foreach ($entry in (Get-AuctionGroupRows -Group $group -Catalog $Catalog)) { $names[$entry.Name] = $true }
            $forced = @{}
            $requiredCount = $requiredTiles = $requiredValue = 0
            $possibleTiles = $possibleValue = 0
            foreach ($slot in $Slots) {
                if ($slot.Entries.Count -eq 0 -or @($slot.Entries | Where-Object { -not $names.ContainsKey($_.Name) }).Count -gt 0) { continue }
                $areas = $slot.Entries | ForEach-Object { [int]$_.Cells } | Measure-Object -Minimum -Maximum
                $coins = $slot.Entries | ForEach-Object { [int]$_.Value } | Measure-Object -Minimum -Maximum
                $forced[$slot.Id] = @{ Cells=$areas.Minimum; Value=$coins.Minimum; MaxCells=$areas.Maximum; MaxValue=$coins.Maximum }
                $requiredCount++
                $requiredTiles += $areas.Minimum
                $requiredValue += $coins.Minimum
                $possibleTiles += $areas.Maximum
                $possibleValue += $coins.Maximum
            }
            $groupFilled = $null -ne $count -and -not $count.Abbreviated -and $requiredCount -eq $count.Value
            foreach ($slot in $Slots) {
                $minimum = $forced[$slot.Id]
                $otherCount = if ($null -ne $minimum) { $requiredCount - 1 } else { $requiredCount }
                $otherTiles = $requiredTiles - $minimum.Cells
                $otherValue = $requiredValue - $minimum.Value
                $valid = @($slot.Entries | Where-Object {
                    -not $names.ContainsKey($_.Name) -or ($otherCount + 1 -le $maxCount -and
                        $otherTiles + [int]$_.Cells -le $maxTiles -and $otherValue + [int]$_.Value -le $maxValue -and
                        (-not $groupFilled -or $null -eq $minimum -or
                            ($possibleTiles - $minimum.MaxCells + [int]$_.Cells -ge $minTiles -and
                             $possibleValue - $minimum.MaxValue + [int]$_.Value -ge $minValue)))
                })
                if ($valid.Count -eq $slot.Entries.Count) { continue }
                $slot.Entries = $valid
                $changed = $true
            }
            $hidden = @($hidden | Where-Object {
                -not $names.ContainsKey($_.Name) -or ($requiredCount + 1 -le $maxCount -and
                    $requiredTiles + [int]$_.Cells -le $maxTiles -and $requiredValue + [int]$_.Value -le $maxValue)
            })
        }
        if (-not $changed) { break }
    }
    $hidden
}

function Get-AuctionExactWholeQuantity {
    param([ValidateSet('Count','Tiles')][string]$Metric,[object[]]$Facts,[hashtable]$Fields)
    $quantity = if ($Metric -eq 'Count') { $Fields.ItemCount } else { $Fields.TileCount }
    if (-not $quantity) {
        $all = @($Facts | Where-Object { $_.Scope -eq 'All' -and $_.Metric -eq $Metric })
        if ($all.Count -eq 1) { $quantity = $all[0].Raw }
        foreach ($type in 'Quality','Category') {
            if ($quantity) { break }
            $group = @($Facts | Where-Object { $_.Scope -eq $type -and $_.Metric -eq $Metric } | Group-Object Key | ForEach-Object { $_.Group[0] })
            $size = if ($type -eq 'Quality') { 5 } else { 6 }
            if ($group.Count -ne $size) { continue }
            $values = @($group | ForEach-Object { ConvertFrom-AuctionAmount ([string]$_.Raw) } | Where-Object { -not $_.Abbreviated -and $_.Value -eq [math]::Floor($_.Value) })
            if ($values.Count -eq $size) { $quantity = [string]($values | Measure-Object Value -Sum).Sum }
        }
    }
    $converted = ConvertFrom-AuctionAmount ([string]$quantity)
    if ($null -ne $converted -and -not $converted.Abbreviated -and $converted.Value -ge 0 -and $converted.Value -le 120 -and
        $converted.Value -eq [math]::Floor($converted.Value)) { [int]$converted.Value }
}

function Get-AuctionBoardPackingResult {
    param([object[]]$Items, [object[]]$Facts, [hashtable]$Fields, $BoardCatalog, [bool]$AssumeTailOnly)
    $q = [AuctionTycoonAdvisor.BoardQuestion]::new()
    $q.Catalog = $BoardCatalog
    $q.AssumeTailOnly = $AssumeTailOnly
    $q.AllowRotation = $true
    $q.TimeoutMs = 110
    $q.MaxNodes = 25000
    $tiles = Get-AuctionExactWholeQuantity -Metric Tiles -Facts $Facts -Fields $Fields
    $count = Get-AuctionExactWholeQuantity -Metric Count -Facts $Facts -Fields $Fields
    if ($Items.Count -eq 0 -and $null -eq $tiles -and $null -eq $count) { return }
    if ($null -ne $tiles) {
        $q.OccupiedMin = $tiles
        $q.OccupiedMax = $tiles
    }
    if ($null -ne $count) {
        $q.TotalItemCount = $count
    }
    $slots = [System.Collections.Generic.List[AuctionTycoonAdvisor.BoardItem]]::new()
    $empty = [System.Collections.Generic.List[AuctionTycoonAdvisor.BoardCell]]::new()
    $occupied = [System.Collections.Generic.List[AuctionTycoonAdvisor.BoardCell]]::new()
    foreach ($item in $Items) {
        if ($item.Kind -in '空','有') {
            $cell = [AuctionTycoonAdvisor.BoardCell]::new()
            $cell.Row=$item.Row; $cell.Column=$item.Column
            if ($item.Kind -eq '空') { $empty.Add($cell) } else { $occupied.Add($cell) }
            continue
        }
        $slot = [AuctionTycoonAdvisor.BoardItem]::new()
        $slot.Id=$item.Id; $slot.Row=$item.Row; $slot.Column=$item.Column
        $slot.Quality=$item.Quality; $slot.Category=$item.Category
        $slot.IsAnchor=$item.IsAnchor; $slot.Confidence=$item.Confidence
        if (-not $item.IsAnchor -and $item.Width -gt 0 -and $item.Height -gt 0) { $slot.Width=$item.Width; $slot.Height=$item.Height }
        $slots.Add($slot)
    }
    $q.Items = $slots.ToArray()
    $q.KnownEmpty = $empty.ToArray()
    $q.KnownOccupied = $occupied.ToArray()
    [AuctionTycoonAdvisor.BoardPacking]::Solve($q)
}

function Get-AuctionJointChoice {
    param($Entry,[hashtable]$Indexes,[hashtable]$Cache)
    if ($Cache.ContainsKey($Entry.Name)) { return $Cache[$Entry.Name] }
    $item = [AuctionTycoon.JointChoice]::new()
    $item.Name=$Entry.Name; $item.Cells=$Entry.Cells; $item.Value=$Entry.Value
    $item.Groups = [int[]]@(0; foreach ($key in "Quality:$($Entry.Quality)","Category:$($Entry.Category)","Area:$($Entry.Cells)") {
        if ($Indexes.ContainsKey($key)) { $Indexes[$key] }
    })
    $Cache[$Entry.Name] = $item
    $item
}

function Get-AuctionFusedEvidence {
    param(
        [hashtable]$Fields, [object[]]$Facts, [object[]]$BoardItems, [object[]]$Catalog,
        [object]$Packing, [int]$BoardCells=120, [int]$ConfirmedEmpty=0, [int]$MinimumValue=0, [switch]$IncludeScenarioInputs
    )
    $groups = @{ All=@{} }
    $summary = [System.Collections.Generic.List[string]]::new()
    $warnings = [System.Collections.Generic.List[string]]::new()
    foreach ($fact in $Facts) {
        $type = [string]$fact.Scope
        if ($type -eq 'Cells') { $type = 'Area' }
        if ($type -notin 'All','Quality','Category','Area') { continue }
        $group = if ($type -eq 'All') { 'All' } else { $type + ':' + $fact.Key }
        if (-not $groups.ContainsKey($group)) { $groups[$group] = @{} }
        if ($fact.Metric -in 'Count','Tiles','Value','ItemMean','TileMean') { $groups[$group][$fact.Metric] = [string]$fact.Raw }
    }
    $rankList = @('C','B','A','S','Z')
    $highest = @($Facts | Where-Object { $_.Scope -eq 'All' -and $_.Metric -eq 'HighestQuality' })
    if ($highest.Count -eq 1 -and $highest[0].Raw -in $rankList) {
        $maxRank = [array]::IndexOf($rankList, $highest[0].Raw)
        $top = 'Quality:' + $rankList[$maxRank]
        if (-not $groups.ContainsKey($top)) { $groups[$top] = @{} }
        $groups[$top]['MinCount'] = '1'
        for ($i = $maxRank + 1; $i -lt $rankList.Count; $i++) {
            $id = 'Quality:' + $rankList[$i]
            if ($groups.ContainsKey($id) -and ((ConvertFrom-AuctionAmount ([string]$groups[$id]['Count'])).Value -gt 0 -or
                (ConvertFrom-AuctionAmount ([string]$groups[$id]['Tiles'])).Value -gt 0)) {
                $warnings.Add('最高品质与更高品质的件数或占格冲突')
            } else {
                $groups[$id] = @{ Count='0'; Tiles='0' }
            }
        }
        $summary.Add(('最高品质 {0}，排除更高品质' -f $highest[0].Raw))
    }
    $links = @{ ItemCount='Count'; TileCount='Tiles'; ItemMean='ItemMean'; TileMean='TileMean' }
    foreach ($key in $links.Keys) {
        if ($Fields.ContainsKey($key) -and $Fields[$key]) { $groups.All[$links[$key]] = $Fields[$key] }
    }
    foreach ($quality in 'C','B','A','S','Z') {
        $group = "Quality:$quality"
        foreach ($kind in 'Count','Tiles') {
            $key = "Tier${kind}${quality}"
            if (-not $Fields.ContainsKey($key)) { continue }
            if (-not $groups.ContainsKey($group)) { $groups[$group] = @{} }
            if (-not $groups[$group].ContainsKey($kind)) { $groups[$group][$kind] = $Fields[$key] }
        }
    }
    $observed = @($BoardItems | Where-Object { $_.Kind -ne '空' -and $_.Kind -ne '有' })
    if ($groups.Count -eq 1 -and $groups.All.Keys.Count -eq 0 -and $observed.Count -eq 0 -and $highest.Count -eq 0 -and $null -eq $Packing) { return }

    # A complete partition can supply the total even when the game did not disclose an all-box row.
    $partitions = @(
        @{ Group='Quality'; Keys=@('C','B','A','S','Z') }
        @{ Group='Category'; Keys=@('工业物资','日用服饰','收藏纪念','音像文件','战术装备','珠宝饰品') }
        @{ Group='Area'; Keys=@($Catalog.Cells | Sort-Object -Unique) }
    )
    foreach ($area in $partitions[2].Keys) {
        $group=$groups["Area:$area"]
        if (-not $group) { continue }
        $count=ConvertFrom-AuctionAmount ([string]$group['Count'])
        $tiles=ConvertFrom-AuctionAmount ([string]$group['Tiles'])
        if ($count -and -not $count.Abbreviated -and $count.Value -eq [math]::Floor($count.Value) -and $count.Value -ge 0) {
            $computed=$count.Value * [int]$area
            if ($tiles -and -not $tiles.Abbreviated -and $tiles.Value -ne $computed) {
                $warnings.Add("$area 格物品的件数与占格读数不一致")
            } elseif (-not $group.ContainsKey('Tiles')) { $group.Tiles=[string]$computed }
        } elseif (-not $group.ContainsKey('Count') -and $tiles -and -not $tiles.Abbreviated) {
            if ($tiles.Value -lt 0 -or $tiles.Value % [int]$area -ne 0) {
                $warnings.Add("$area 格物品的总占格不是单件占格的整数倍")
            } else { $group.Count=[string]($tiles.Value/[int]$area) }
        }
    }
    foreach ($partition in $partitions) {
        foreach ($metric in 'Count','Tiles') {
            $parts = @($partition.Keys | ForEach-Object {
                $entry = $groups[$partition.Group + ':' + $_]
                if ($null -ne $entry -and $entry.ContainsKey($metric)) { ConvertFrom-AuctionAmount $entry[$metric] }
            })
            if ($parts.Count -ne $partition.Keys.Count) { continue }
            $sum = ($parts | Measure-Object -Property Value -Sum).Sum
            if ($groups.All.ContainsKey($metric)) {
                if ((ConvertFrom-AuctionAmount $groups.All[$metric]).Value -ne $sum) {
                    $warnings.Add('全箱总数和完整分类合计冲突')
                }
            } else {
                $groups.All[$metric] = [string]$sum
                $partitionLabel = switch ($partition.Group) { 'Quality' {'品质'} 'Category' {'品类'} 'Area' {'单件占格'} }
                $summary.Add(('从{0}完整分组推得全箱{1} {2}' -f $partitionLabel, $(if ($metric -eq 'Count') { '件数' } else { '占格' }), $sum))
            }
        }
    }
    $wholeCount = (ConvertFrom-AuctionAmount ([string]$groups.All['Count'])).Value
    $wholeCells = (ConvertFrom-AuctionAmount ([string]$groups.All['Tiles'])).Value
    foreach ($partition in $partitions) {
        foreach ($metric in 'Count','Tiles') {
            $total = if ($metric -eq 'Count') { $wholeCount } else { $wholeCells }
            if ($null -eq $total) { continue }
            $known = @($partition.Keys | ForEach-Object {
                $row = $groups[$partition.Group + ':' + $_]
                if ($null -ne $row) { ConvertFrom-AuctionAmount ([string]$row[$metric]) }
            })
            if ($known.Count -eq 0) { continue }
            $sum = ($known | Measure-Object Value -Sum).Sum
            if ($sum -gt $total) {
                $warnings.Add('分组线索累计数量超过全箱总数')
            } elseif ($sum -eq $total) {
                foreach ($key in $partition.Keys) {
                    $id = $partition.Group + ':' + $key
                    if (-not $groups.ContainsKey($id)) { $groups[$id] = @{} }
                    if (-not $groups[$id].ContainsKey($metric)) { $groups[$id][$metric] = '0' }
                }
            } elseif ($known.Count -eq $partition.Keys.Count - 1 -and
                @($known | Where-Object { $_.Abbreviated -or $_.Value -ne [math]::Floor($_.Value) }).Count -eq 0) {
                foreach ($key in $partition.Keys) {
                    $id = $partition.Group + ':' + $key
                    if (-not $groups.ContainsKey($id)) { $groups[$id] = @{} }
                    if ($groups[$id].ContainsKey($metric)) { continue }
                    $difference = $total - $sum
                    $groups[$id][$metric] = [string]$difference
                    $measure = if ($metric -eq 'Count') { '件数' } else { '占格' }
                    $summary.Add("按全箱与其他分组之差得出 $key $measure $difference")
                }
            }
        }
    }
    $maxCells = $BoardCells - $ConfirmedEmpty
    if ($null -ne $wholeCells -and $wholeCells -gt $maxCells) { $warnings.Add('全箱占格多于可用棋盘格') }
    if ($null -ne $wholeCells) { $maxCells = [math]::Min($maxCells, $wholeCells) }
    if ($null -ne $Packing.Bounds) { $maxCells = [math]::Min($maxCells, $Packing.Bounds.OccupiedMax) }
    $shapeIndex = @{}
    foreach ($item in @($Packing.Items | Where-Object { $_.Id })) { $shapeIndex[$item.Id] = @($item.FeasibleShapes) }
    $slots = [System.Collections.Generic.List[object]]::new()
    $visibleMin = 0
    foreach ($item in $observed) {
        $name = if ($item.Name) { $item.Name.Normalize([Text.NormalizationForm]::FormKC) } else { '' }
        $itemOptions = @($Catalog | Where-Object {
            (-not $item.Quality -or $_.Quality -eq $item.Quality) -and
            (-not $item.Category -or $_.Category -eq $item.Category) -and
            (-not $name -or ($_.Name.Normalize([Text.NormalizationForm]::FormKC) -replace ' · (哲款|铃款)$','') -eq $name -or $_.Name.Normalize([Text.NormalizationForm]::FormKC) -eq $name) -and
            ($item.IsAnchor -or $item.Width -le 0 -or $item.Height -le 0 -or ($_.Width -eq $item.Width -and $_.Height -eq $item.Height) -or
                ($_.Height -eq $item.Width -and $_.Width -eq $item.Height))
        })
        if ($shapeIndex.ContainsKey($item.Id) -and $shapeIndex[$item.Id].Count -gt 0) {
            $allowed = @($shapeIndex[$item.Id] | ForEach-Object { '{0}x{1}' -f [math]::Min($_.Width,$_.Height), [math]::Max($_.Width,$_.Height) } | Select-Object -Unique)
            $itemOptions = @($itemOptions | Where-Object { ('{0}x{1}' -f [math]::Min([int]$_.Width,[int]$_.Height), [math]::Max([int]$_.Width,[int]$_.Height)) -in $allowed })
        }
        if ($itemOptions.Count -eq 0) {
            $warnings.Add("$($item.Id) 的轮廓、类别或品质没有共同的图鉴候选")
            continue
        }
        $minCells = ($itemOptions | ForEach-Object { [int]$_.Cells } | Measure-Object -Minimum).Minimum
        $visibleMin += $minCells
        $slots.Add([pscustomobject]@{ Id=$item.Id; Row=$item.Row; Column=$item.Column
            Width=$(if (-not $item.IsAnchor) { $item.Width }); Height=$(if (-not $item.IsAnchor) { $item.Height }); Entries=$itemOptions })
    }
    $hiddenCatalog = @(Limit-AuctionBoxChoices -Slots $slots -Catalog $Catalog -Groups $groups)
    foreach ($slot in $slots) {
        if ($slot.Entries.Count -eq 0) {
            $warnings.Add("$($slot.Id) 的候选全部被分组线索排除")
            continue
        }
        $amount = $slot.Entries | ForEach-Object { [int]$_.Value } | Measure-Object -Minimum -Maximum
        $summary.Add(('{0} · {1} 个图鉴候选 · {2:N0} 至 {3:N0}' -f $slot.Id,$slot.Entries.Count,$amount.Minimum,$amount.Maximum))
    }
    if ($visibleMin -gt $maxCells -or ($null -ne $wholeCount -and $wholeCount -lt $observed.Count)) {
        $warnings.Add('可见轮廓和全箱件数或占格冲突')
    }
    $hiddenCells = [math]::Max(0, $maxCells - $visibleMin)
    $hiddenCount = if ($null -ne $wholeCount) { [math]::Max(0,$wholeCount-$observed.Count) } else { $hiddenCells }
    if ($null -ne $Packing.Bounds) { $hiddenCount = [math]::Min($hiddenCount, $Packing.Bounds.UnknownItemMax) }

    $scopeResults = @{}
    $scopeIndexes = @{}
    $scopeQuestions = [System.Collections.Generic.List[AuctionTycoon.PriceQuestion]]::new()
    $discreteUnit = 50
    if (@($Catalog | Where-Object { [int]$_.Value % 50 -ne 0 }).Count -gt 0) { $discreteUnit=1 }
    foreach ($group in @('All') + @($groups.Keys | Where-Object { $_ -ne 'All' } | Sort-Object)) {
        $s = $groups[$group]
        if ($group -ne 'All' -and $s.Keys.Count -eq 0) { continue }
        $type, $key = $group -split ':',2
        $label = switch ($type) { 'All' {'全箱'} 'Quality' {"${key}级"} 'Category' {$key} 'Area' {"${key}格物品"} }
        $scopeCatalog = @(Get-AuctionGroupRows -Group $group -Catalog $hiddenCatalog)
        $q = [AuctionTycoon.PriceQuestion]::new()
        $q.Hidden = [AuctionTycoon.PriceOption[]]@(ConvertTo-AuctionPriceOptions -Entries $scopeCatalog)
        $q.HiddenCells = $hiddenCells
        $q.HiddenCount = $hiddenCount
        $q.MaxCells = [math]::Max(0, $maxCells)
        $q.PriceStep = $discreteUnit
        $slotOptions = [System.Collections.Generic.List[AuctionTycoon.PriceOption[]]]::new()
        foreach ($slot in $slots) {
            $allowed = @(Get-AuctionGroupRows -Group $group -Catalog $slot.Entries)
            $options = @(ConvertTo-AuctionPriceOptions -Entries $allowed)
            if ($allowed.Count -ne $slot.Entries.Count) { $options += [AuctionTycoon.PriceOption]::new(0,0) }
            $slotOptions.Add([AuctionTycoon.PriceOption[]]$options)
        }
        $q.Shown = $slotOptions.ToArray()
        foreach ($metric in $s.Keys) {
            $amount = ConvertFrom-AuctionAmount ([string]$s[$metric])
            if ($null -eq $amount) { $warnings.Add("$label $metric 读数无效"); continue }
            switch ($metric) {
                'Count' { if ($amount.Value -le 120 -and $amount.Value -eq [math]::Floor($amount.Value) -and -not $amount.Abbreviated) { $q.Count = [int]$amount.Value } else { $warnings.Add("$label 件数无效") } }
                'MinCount' { $q.MinCount = [int]$amount.Value }
                'Tiles' { if ($amount.Value -le 120 -and $amount.Value -eq [math]::Floor($amount.Value) -and -not $amount.Abbreviated) { $q.Cells = [int]$amount.Value } else { $warnings.Add("$label 占格无效") } }
                'Value' {
                    $radius = if ($amount.Abbreviated) { $amount.Unit } else { 0 }
                    $q.ValueLow = [int][math]::Min([int]::MaxValue,[math]::Max(0,[math]::Ceiling($amount.Value-$radius)))
                    $q.ValueHigh = [int][math]::Min([int]::MaxValue,[math]::Floor($amount.Value+$radius))
                }
                'ItemMean' { $q.ItemAverage=$amount.Value; $q.ItemUnit=$amount.Unit }
                'TileMean' { $q.TileAverage=$amount.Value; $q.TileUnit=$amount.Unit }
            }
        }
        if ($group -eq 'All') { $q.ValueLow = [math]::Max($q.ValueLow,$MinimumValue) }
        $scopeIndexes[$group] = $scopeQuestions.Count
        $scopeQuestions.Add($q)
        $result = [AuctionTycoon.DiscretePrice]::Solve($q)
        if (-not $result.Feasible) {
            $warnings.Add("$label 的件数、占格、均价或图鉴候选无法同时成立")
            continue
        }
        $scopeResults[$group] = $result
        $countNote = if ($result.Counts.Count -gt 8) { ' · 件数至少 {0}，至多 {1}' -f $result.Counts[0],$result.Counts[-1] }
            elseif ($result.Counts.Count -gt 0) { ' · 可能件数 ' + ($result.Counts -join '/') }
            else { '' }
        $method = if ($result.Enumerated) { '组合枚举' } else { '范围约束' }
        $summary.Add(('{0} · {1:N0} 至 {2:N0} · {3}{4}' -f $label,$result.Low,$result.High,$method,$countNote))
        if ($result.Example) { $summary.Add("$label 价格组合示例 $($result.Example)") }
    }

    $low = $scopeResults.All.Low
    $high = $scopeResults.All.High
    if ($highest.Count -eq 1 -and $highest[0].Raw -in $rankList) {
        $minimumTop = ($Catalog | Where-Object Quality -eq $highest[0].Raw | ForEach-Object { [int]$_.Value } | Measure-Object -Minimum).Minimum
        $low = if ($null -eq $low) { $minimumTop } else { [math]::Max($low,$minimumTop) }
    }
    if ($null -ne $Packing.Bounds) {
        $low = if ($null -eq $low) { $Packing.Bounds.ValueMin } else { [math]::Max($low,$Packing.Bounds.ValueMin) }
        $high = if ($null -eq $high) { $Packing.Bounds.ValueMax } else { [math]::Min($high,$Packing.Bounds.ValueMax) }
        $summary.Add(('布局 · 隐藏件数 {0} 至 {1} · 占格 {2} 至 {3}' -f $Packing.Bounds.UnknownItemMin,$Packing.Bounds.UnknownItemMax,$Packing.Bounds.OccupiedMin,$Packing.Bounds.OccupiedMax))
    }
    if ($null -ne $Packing) {
        if ($Packing.Status -in 'Infeasible','Invalid') { $warnings.Add('棋盘标记与总格数没有可行布局，请检查格位') }
        if ($Packing.Status -eq 'Limited') { $summary.Add('布局搜索到达时限，使用仍可证明的较宽范围') }
        if ($Packing.AssumptionApplied) { $summary.Add('布局采用行优先连续占格，空位留在尾部') }
        if ($Packing.AssumptionRejected) { $summary.Add('尾部连续与现有格位冲突，已按允许内部空位重新计算') }
        if ($Packing.Profiles.Count -gt 0) {
            $profiles = @($Packing.Profiles | Where-Object MaxCount -gt 0 | ForEach-Object { "{0}×{1} {2}–{3}件" -f $_.Width,$_.Height,$_.MinCount,$_.MaxCount })
            if ($profiles.Count -gt 0) { $summary.Add('隐藏藏品的形状数量范围 · ' + ($profiles -join '、')) }
        }
        if ($Packing.Examples.Count -gt 0) {
            $example = $Packing.Examples[0]
            $placements = @($example.Placements | Where-Object IsUnknown | ForEach-Object { "R{0}C{1} {2}×{3}" -f $_.Row,$_.Column,$_.Width,$_.Height })
            $summary.Add('布局示例 · ' + $example.OccupiedCount + ' 格 · 隐藏件格位 ' + $(if ($placements.Count -eq 0) { '无' } else { $placements -join '、' }))
        }
    }
    foreach ($partition in $partitions) {
        $rows = @($partition.Keys | ForEach-Object { $scopeResults[$partition.Group + ':' + $_] } | Where-Object { $null -ne $_ })
        if ($rows.Count -eq 0) { continue }
        $groupMin = ($rows | Measure-Object -Property Low -Sum).Sum
        $column = if ($partition.Group -eq 'Area') { 'Cells' } else { $partition.Group }
        foreach ($slot in $slots) {
            if ($slot.Entries.Count -eq 0) { continue }
            $covered = @($slot.Entries | Where-Object { $scopeResults.ContainsKey($partition.Group + ':' + $_.$column) }).Count
            if ($covered -eq 0) {
                $groupMin += ($slot.Entries | ForEach-Object { [int]$_.Value } | Measure-Object -Minimum).Minimum
            }
        }
        $low = if ($null -eq $low) { $groupMin } else { [math]::Max($low, $groupMin) }
        if ($rows.Count -eq $partition.Keys.Count) {
            $groupMax = ($rows | Measure-Object -Property High -Sum).Sum
            $high = if ($null -eq $high) { $groupMax } else { [math]::Min($high, $groupMax) }
        }
    }
    $exactMissing = if ($null -ne $wholeCount) { $wholeCount - $observed.Count }
        elseif ($Packing.Bounds -and $Packing.Bounds.UnknownItemMin -eq $Packing.Bounds.UnknownItemMax) { $Packing.Bounds.UnknownItemMin }
        else { -1 }
    $variable = @($slots | Where-Object { $_.Entries.Count -gt 1 }).Count
    if ($warnings.Count -eq 0 -and $null -ne $low -and $null -ne $high -and $exactMissing -ge 0 -and $exactMissing -le 3 -and $variable -le 8) {
        $choices = [System.Collections.Generic.List[AuctionTycoon.JointChoice[]]]::new()
        $cache = @{}
        foreach ($slot in $slots) {
            $choices.Add([AuctionTycoon.JointChoice[]]@($slot.Entries | ForEach-Object { Get-AuctionJointChoice $_ $scopeIndexes $cache }))
        }
        $extras = if ($exactMissing -gt 0) { @($hiddenCatalog | ForEach-Object { Get-AuctionJointChoice $_ $scopeIndexes $cache }) } else { @() }
        $search = [AuctionTycoon.JointPrice]::new($choices.ToArray(),[AuctionTycoon.JointChoice[]]@($extras),$scopeQuestions.ToArray(),$exactMissing,$low,$high)
        $joint = $search.Solve()
        if ($joint.Complete) {
            if ($joint.High -lt 0) { $warnings.Add('所有分组合在一起后，没有同时满足件数、占格与价格的组合') }
            else {
                $low=$joint.Low; $high=$joint.High
                $summary.Add(('所有价格分组联合枚举 · {0:N0} 至 {1:N0}' -f $low,$high))
            }
        } else {
            $summary.Add('联合价格枚举达到时限，保留约束范围')
        }
        if ($joint.Example.Count -gt 0) {
            $firstChoices = @($joint.Example | Select-Object -First 7)
            $summary.Add('同时满足各组价格的示例 · ' + ($firstChoices -join '、') + $(if ($joint.Example.Count -gt 7) { '…' } else { '' }))
        }
    }
    if ($null -ne $low -and $null -ne $high -and $low -gt $high) { $warnings.Add('分组、布局和全箱价格的上下界无交集') }
    [pscustomobject]@{
        Low=$low; High=$high; Warnings=$warnings.ToArray(); Summary=$summary.ToArray()
        FactCount=$Facts.Count; VisibleCount=$observed.Count; ScopeResults=$scopeResults
        ScenarioInputs=$(if ($IncludeScenarioInputs) {
            [pscustomobject]@{ Slots=$slots.ToArray(); Hidden=$hiddenCatalog; ScopeIndexes=$scopeIndexes; ScopeQuestions=$scopeQuestions.ToArray()
                MinimumTiles=$(if ($null -ne $wholeCells) { $wholeCells } elseif ($Packing.Bounds) { $Packing.Bounds.OccupiedMin } else { $visibleMin })
                MaximumTiles=$maxCells; TailPossible=(-not $Packing.AssumptionRejected); ShapeIndex=$shapeIndex }
        })
    }
}
