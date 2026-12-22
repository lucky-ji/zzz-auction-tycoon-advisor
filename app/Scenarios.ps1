# The distribution is a scenario model. It does not assume catalogue entry counts are drop rates.
$script:ScenarioPriceScales = @{ C=2600; B=9500; A=41000; S=175000; Z=360000 }
$script:ScenarioQualityWeights = @{ C=1.45; B=1.20; A=1.12; S=0.72; Z=0.32 }

function Get-AuctionRoomScenarioPrior {
    param([string]$Room)
    $profile = switch -Regex ($Room) {
        '大众|大眾|Public' {
            @{Name='大众场'; RecommendedCapital=300000; Center=300000; LogSpread=1.00; QualityWeights=@{C=1.30;B=1.20;A=1.00;S=0.48;Z=0.18}}
            break
        }
        '新贵|新貴|Rising' {
            @{Name='新贵场'; RecommendedCapital=4000000; Center=3000000; LogSpread=1.20; QualityWeights=@{C=1.00;B=1.00;A=1.08;S=1.15;Z=1.08}}
            break
        }
        '富豪|High\s*Roller' {
            @{Name='富豪场'; RecommendedCapital=8000000; Center=6000000; LogSpread=1.15; QualityWeights=@{C=0.78;B=0.90;A=1.04;S=1.48;Z=1.70}}
            break
        }
    }
    if ($null -eq $profile) { return }
    $profile.Basis = '总额中心按入口推荐本金与少量公开回放设定。品质使用启发式相对权重，尚无实际出货频率。'
    [pscustomobject]$profile
}

function New-AuctionScenarioPiece {
    param($Entry, [int]$Width, [int]$Height, [hashtable]$Indexes, $RoomPrior)
    $piece = [AuctionTycoon.ScenarioPiece]::new()
    $piece.Width = $Width
    $piece.Height = $Height
    $piece.Value = [int]$Entry.Value
    $piece.Prior = $script:ScenarioQualityWeights[$Entry.Quality] /
        [math]::Pow(1.0 + $piece.Value / $script:ScenarioPriceScales[$Entry.Quality],0.95)
    if ($RoomPrior -and $RoomPrior.QualityWeights.ContainsKey($Entry.Quality)) {
        $piece.Prior *= $RoomPrior.QualityWeights[$Entry.Quality]
    }
    $piece.Groups = [int[]]@(
        0
        $Indexes['Quality:' + $Entry.Quality]
        $Indexes['Category:' + $Entry.Category]
        $Indexes['Area:' + $Entry.Cells]
    )
    $piece
}

function Get-AuctionScenarioSummary {
    param([object[]]$Rows)
    if ($Rows.Count -eq 0) { return $null }
    $total = ($Rows | Measure-Object Weight -Sum).Sum
    if ($total -le 0) { return $null }
    $targets = @(0.1, 0.5, 0.9)
    $values = [System.Collections.Generic.List[int]]::new()
    $portion = 0.0
    foreach ($row in ($Rows | Sort-Object Value)) {
        $portion += $row.Weight / $total
        while ($values.Count -lt $targets.Count -and $portion -ge $targets[$values.Count]) { $values.Add($row.Value) }
    }
    while ($values.Count -lt $targets.Count) { $values.Add(($Rows | Measure-Object Value -Maximum).Maximum) }
    [pscustomobject]@{ Low=$values[0]; Median=$values[1]; High=$values[2] }
}

function Get-AuctionScenarioRaritySummary {
    param([object[]]$Rows)
    foreach ($quality in 'C','B','A','S','Z') {
        $key = "Quality|$quality|Count"
        $counts = @(foreach ($row in $Rows) {
            if ($row.Signals -and $null -ne $row.Signals[$key]) {
                [pscustomobject]@{Value=[int]$row.Signals[$key];Weight=$row.Weight}
            }
        })
        if ($counts.Count -lt 5) { continue }
        $mass = ($counts | Measure-Object Weight -Sum).Sum
        if ($mass -le 0) { continue }
        $present = ($counts | Where-Object Value -gt 0 | Measure-Object Weight -Sum).Sum
        $average = ($counts | ForEach-Object { $_.Value * $_.Weight } | Measure-Object -Sum).Sum / $mass
        $center = Get-AuctionScenarioSummary -Rows $counts
        [pscustomobject]@{
            Quality=$quality; MeanCount=$average; AtLeastOne=$present/$mass
            LowCount=$center.Low; MedianCount=$center.Median; HighCount=$center.High; SampleCount=$counts.Count
            Basis='符合当前约束的情景样本比重'
        }
    }
}

function New-AuctionRangeScenarios {
    param($Low,$High,$ReferenceLow,$ReferenceHigh,$RoomPrior,$Domain,[int]$PriceStep=1)
    if ($null -eq $Low -or $null -eq $High -or $High -lt $Low -or $High -le 0) { return }
    if ($Low -eq $High) {
        [pscustomobject]@{ Value=[int]$Low; Weight=1.0; Signals=$null }
        return
    }
    if ($Domain -and $Domain.Feasible) {
        foreach ($value in $Domain.PriceGrid(45)) {
            $weight=[AuctionTycoon.ScenarioSearch]::ReferenceValueWeight($value,$ReferenceLow,$ReferenceHigh,$RoomPrior.Center,$RoomPrior.LogSpread)
            [pscustomobject]@{ Value=$value; Weight=$weight; Signals=$null }
        }
        return
    }
    $Low=[math]::Ceiling($Low / $PriceStep) * $PriceStep
    $High=[math]::Floor($High / $PriceStep) * $PriceStep
    if ($Low -gt $High) { return }
    $start=[math]::Log(1 + [double]$Low / 25000)
    $end=[math]::Log(1 + [double]$High / 25000)
    for ($i=0; $i -lt 45; $i++) {
        $target=25000 * ([math]::Exp($start + ($end-$start) * $i / 44) - 1)
        $value=[int][math]::Max($Low,[math]::Min($High,[math]::Round($target / $PriceStep) * $PriceStep))
        $weight=[AuctionTycoon.ScenarioSearch]::ReferenceValueWeight($value,$ReferenceLow,$ReferenceHigh,$RoomPrior.Center,$RoomPrior.LogSpread)
        [pscustomobject]@{ Value=$value; Weight=$weight; Signals=$null }
    }
}

function Join-AuctionValuationScenarios {
    param([object[]]$Observed,[object[]]$Range,[double]$RangeShare)
    if (-not $Observed.Count) { return $Range }
    if (-not $Range.Count) { return $Observed }
    $observedMass=($Observed | Measure-Object Weight -Sum).Sum
    $rangeMass=($Range | Measure-Object Weight -Sum).Sum
    $scale=($observedMass/$rangeMass) * $RangeShare/(1.0-$RangeShare)
    $Observed
    foreach ($row in $Range) {
        [pscustomobject]@{ Value=$row.Value; Weight=$row.Weight*$scale; Signals=$null }
    }
}

function Get-AuctionValuationScenarios {
    param($Fusion,[hashtable]$Fields,[object[]]$Catalog,[int]$Seed,[string]$Room)
    $referenceLow = [int][math]::Min([int]::MaxValue,(ConvertFrom-AuctionAmount ([string]$Fields.ReferenceLow)).Value)
    $referenceHigh = [int][math]::Min([int]::MaxValue,(ConvertFrom-AuctionAmount ([string]$Fields.ReferenceHigh)).Value)
    $hasReference = $referenceLow -gt 0 -and $referenceHigh -gt $referenceLow
    $roomPrior = Get-AuctionRoomScenarioPrior -Room $Room
    $source = $Fusion.ScenarioInputs
    $batch = $null
    if ($null -ne $source -and $Fusion.Warnings.Count -eq 0 -and $null -ne $Fusion.Low -and $null -ne $Fusion.High) {
        $q = [AuctionTycoon.ScenarioRequest]::new()
        $q.Seed = $Seed
        $q.MinValue = [math]::Max(0, [int]$Fusion.Low)
        $q.MaxValue = [int]$Fusion.High
        $q.MinTiles = [math]::Max(1,[int]$source.MinimumTiles)
        $q.MaxTiles = [int]$source.MaximumTiles
        $q.ReferenceLow = $referenceLow
        $q.ReferenceHigh = $referenceHigh
        if ($roomPrior) {
            $q.RoomValueCenter = $roomPrior.Center
            $q.RoomLogSpread = $roomPrior.LogSpread
        }
        $q.PackedTail = $source.TailPossible
        if ($source.Layouts) { $q.Layouts=$source.Layouts }

        $names = [System.Collections.Generic.List[string]]::new()
        $rules = [System.Collections.Generic.List[AuctionTycoon.PriceQuestion]]::new()
        $possibleCounts = [System.Collections.Generic.List[int[]]]::new()
        $indexes = @{}
        $allGroups = @('All') + @($Catalog.Quality | Sort-Object -Unique | ForEach-Object {'Quality:' + $_}) +
            @($Catalog.Category | Sort-Object -Unique | ForEach-Object {'Category:' + $_}) +
            @($Catalog.Cells | Sort-Object -Unique | ForEach-Object {'Area:' + $_})
        foreach ($group in $allGroups) {
            $indexes[$group] = $names.Count
            $names.Add($(if ($group -eq 'All') { 'All|' } else { $group -replace ':','|' }))
            if ($source.ScopeIndexes.ContainsKey($group)) { $rules.Add($source.ScopeQuestions[$source.ScopeIndexes[$group]]) }
            else { $rules.Add([AuctionTycoon.PriceQuestion]::new()) }
            $possibleCounts.Add([int[]]@($Fusion.ScopeResults[$group].Counts | Where-Object { $null -ne $_ }))
        }
        $q.GroupNames = $names.ToArray()
        $q.Rules = $rules.ToArray()
        $q.AllowedCounts = $possibleCounts.ToArray()

        $pool = [System.Collections.Generic.List[AuctionTycoon.ScenarioPiece]]::new()
        $entryChoices = @{}
        foreach ($entry in $Catalog) {
            $width=[int]$entry.Width
            $height=[int]$entry.Height
            $entryChoices[$entry.Name] = @(
                New-AuctionScenarioPiece -Entry $entry -Width $width -Height $height -Indexes $indexes -RoomPrior $roomPrior
                if ($width -ne $height) { New-AuctionScenarioPiece -Entry $entry -Width $height -Height $width -Indexes $indexes -RoomPrior $roomPrior }
            )
        }
        foreach ($entry in $source.Hidden) { foreach ($choice in $entryChoices[$entry.Name]) { $pool.Add($choice) } }
        $q.Hidden = $pool.ToArray()
        $anchored = foreach ($slot in $source.Slots) {
            if ($slot.Row -le 0 -or $slot.Column -le 0) { continue }
            $anchor = [AuctionTycoon.ScenarioAnchor]::new()
            $anchor.Row = $slot.Row - 1
            $anchor.Column = $slot.Column - 1
            $allowed = @($source.ShapeIndex[$slot.Id] | Where-Object { $_ } | ForEach-Object {"$($_.Width)x$($_.Height)"})
            $anchor.Options = [AuctionTycoon.ScenarioPiece[]]@(foreach ($entry in $slot.Entries) {
                $entryChoices[$entry.Name] | Where-Object {
                    if ($slot.Width -gt 0 -and $slot.Height -gt 0) { $_.Width -eq $slot.Width -and $_.Height -eq $slot.Height }
                    elseif ($allowed.Count -gt 0) { "$($_.Width)x$($_.Height)" -in $allowed }
                    else { $true }
                }
            })
            $anchor
        }
        $q.Anchors = [AuctionTycoon.ScenarioAnchor[]]@($anchored | Where-Object { $_ })
        $batch = [AuctionTycoon.ScenarioSearch]::new($q).Run()
    }

    $domain=$Fusion.ScopeResults.All
    $jointRows=@($batch.Scenarios | Where-Object { $_ })
    $rows=$jointRows
    $rarity = @(Get-AuctionScenarioRaritySummary -Rows $jointRows)
    $method = $batch.Method
    $compatible = [int]$batch.CompatibleSamples
    if ($rows.Count -lt 5) {
        $low = $null
        $high = $null
        if ($null -ne $Fusion -and $Fusion.Warnings.Count -eq 0) { $low=$Fusion.Low; $high=$Fusion.High }
        if ($null -eq $low -and $hasReference) {
            $low = if ($null -eq $high -or $referenceLow -le $high) { $referenceLow } else { 0 }
        }
        if ($null -eq $high -and $null -ne $low -and $referenceHigh -gt 0) {
            $high = [math]::Min([int]::MaxValue,[math]::Max($referenceHigh * 1.4,$low * 1.6 + 25000))
        }
        $needsRoomRange = $null -eq $low -or $null -eq $high
        if ($needsRoomRange -and $roomPrior -and $Fusion.Warnings.Count -eq 0) {
            if ($null -eq $low) { $low = 0 }
            if ($null -eq $high) {
                $high = [math]::Min([int]::MaxValue,[math]::Max($roomPrior.Center * 6.0,$low * 1.6 + 25000))
            }
        }
        if ($Fusion.Warnings.Count -eq 0) {
            $step=if (-not $domain -and $Catalog.Count -and -not @($Catalog | Where-Object { [int]$_.Value % 50 }).Count) { 50 } else { 1 }
            $range=@(New-AuctionRangeScenarios $low $high $referenceLow $referenceHigh $roomPrior $domain $step)
            $method = if ($needsRoomRange -and $roomPrior) { '按场次宽范围生成的假设情景，缺少足够联合样本' }
                elseif ($domain) { '按离散金额估算，联合样本不足，权重为假设' }
                else { '范围情景，权重为假设，暂无足够联合样本' }
            if ($jointRows.Count -gt 0) {
                $rangeShare=12.0/(12.0+$jointRows.Count)
                $rows=@(Join-AuctionValuationScenarios $jointRows $range $rangeShare)
                $method='少量满足全部约束的组合，合并离散估值情景'
            } else { $rows=$range }
        }
    }
    $allRule=$source.ScopeQuestions | Select-Object -First 1
    $unknownFill=$allRule -and $allRule.Count -lt 0 -and $allRule.Cells -lt 0
    $sparse=$compatible -ge 5 -and ($compatible -lt 18 -or $unknownFill)
    if ($sparse -and $null -ne $Fusion.Low -and $null -ne $Fusion.High -and $Fusion.Low -lt $Fusion.High) {
        $range=@(New-AuctionRangeScenarios $Fusion.Low $Fusion.High $referenceLow $referenceHigh $roomPrior $domain)
        $rangeShare=if ($compatible -lt 18) { 0.24 } else { 0.12 }
        if ($unknownFill -and $hasReference) {
            # A large number of draws cannot make up for unknown box contents.
            $confirmedSlots=$source.Slots.Count
            $rangeShare=[math]::Max($rangeShare,0.75 - 0.30*[math]::Min(1.0,$confirmedSlots/36.0))
        }
        $rows=@(Join-AuctionValuationScenarios $jointRows $range $rangeShare)
        $method += '，按未揭晓程度保留离散估值情景'
    }
    if ($roomPrior -and $rows.Count -gt 0) {
        $method += (' · {0}先验（未校准）' -f $roomPrior.Name)
        if ($hasReference) { $method += '，结合屏幕参考分配情景权重' }
    }
    [pscustomobject]@{
        Scenarios=$rows; JointScenarios=$jointRows; Method=$method; CompatibleSamples=$compatible
        RoomPrior=$roomPrior; RaritySummary=$rarity
        Summary=(Get-AuctionScenarioSummary -Rows $rows)
    }
}
