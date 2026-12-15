function ConvertTo-AuctionOutcomeNumber {
    param($InputValue)
    if ($null -eq $InputValue) { return }
    if ($InputValue.PSObject.Properties['Value'] -and $InputValue.PSObject.Properties['Abbreviated']) {
        if (-not $InputValue.Abbreviated) { return [double]$InputValue.Value }
        return
    }
    $number = 0.0
    $style = [Globalization.NumberStyles]::Float -bor [Globalization.NumberStyles]::AllowThousands
    if ([double]::TryParse(([string]$InputValue).Trim(), $style,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$number) -and
        -not [double]::IsNaN($number) -and -not [double]::IsInfinity($number)) { $number }
}

function New-AuctionOutcomeAction {
    param([string]$Id,[string]$Name,$TargetBid,[string]$Conditions,[double]$AdditionalCost=0,[bool]$Available=$true)
    [pscustomobject]@{
        Id=$Id; Name=$Name; TargetBid=$TargetBid; Available=$Available
        WinProbability=$null; Probability=$null; ProfitProbability=$null; LossProbability=$null
        ExpectedNet=$null; ExpectedMarginal=$null; Downside=$null; NetIfWin=$null; NetIfLose=$null
        RebateIfLose=$null; ExpectedRebate=$null; NetGainVsPass=$null; ExpectedNewLoss=$null
        MarginalIfWin=$null; MarginalIfLose=$null
        WinLossProbability=$null; WorstNetIfWin=$null
        ProbeRebateGain=$null; AccidentalWinProbability=$null; AccidentalWinLossProbability=$null
        NewLossProbability=$null; Outcomes=@()
        InformationValue=$null; InformationEstimate=$null; InformationRank=$null; AdditionalCost=$AdditionalCost
        CluePending=$false; ClueRankTier=0
        RecommendationIndex=$null; IndexMethod=$null; IndexBasis=$null; CluePriceCeiling=$null
        EarlyOpeningCeiling=$null; EarlyBreakEvenSavings=$null; EarlyAdvantage=$null
        Conditions=$Conditions; Confidence='待核对'; Conditional=$true
    }
}

function Get-AuctionOutcomeRoomProfile {
    param([string]$Room)
    switch -Regex ($Room) {
        '大众|大眾|Public' { return [pscustomobject]@{Name='大众场'; Entry=0; Reply=0.38} }
        '新贵|新貴|Rising' { return [pscustomobject]@{Name='新贵场'; Entry=50000; Reply=0.48} }
        '富豪|High\s*Roller' { return [pscustomobject]@{Name='富豪场'; Entry=100000; Reply=0.55} }
    }
}

function Get-AuctionOutcomeValueSamples {
    param([object[]]$Scenarios,$Fusion)
    if (@($Fusion.Warnings | Where-Object { $_ }).Count -gt 0) { return }
    $maxAllowed = ConvertTo-AuctionOutcomeNumber $Fusion.High
    $minAllowed = ConvertTo-AuctionOutcomeNumber $Fusion.Low
    $samples = [System.Collections.Generic.List[object]]::new()
    $weightSum = 0.0
    foreach ($scenario in $Scenarios) {
        $value = ConvertTo-AuctionOutcomeNumber $scenario.Value
        $weight = ConvertTo-AuctionOutcomeNumber $scenario.Weight
        if ($null -eq $value -or $value -lt 0 -or $null -eq $weight -or $weight -le 0) { continue }
        if (($null -ne $minAllowed -and $value -lt $minAllowed) -or
            ($null -ne $maxAllowed -and $value -gt $maxAllowed)) { continue }
        $samples.Add([pscustomobject]@{Value=$value;Weight=$weight;Signals=$scenario.Signals})
        $weightSum += $weight
    }
    if ($samples.Count -eq 0 -and $null -ne $minAllowed -and $minAllowed -eq $maxAllowed -and $minAllowed -ge 0) {
        return [pscustomobject]@{Value=$minAllowed;Weight=1.0;Signals=$null}
    }
    if ($weightSum -le 0 -or [double]::IsInfinity($weightSum)) { return }
    foreach ($sample in $samples) { $sample.Weight /= $weightSum; $sample }
}

function Get-AuctionOutcomeOpponents {
    param($Frame,[object[]]$BidHistory,$RoomProfile,$CurrentBid,[bool]$Leading)
    $seats = @{}
    $seatInputs = @($Frame.Opponents | Where-Object { $null -ne $_ })
    if ($seatInputs.Count -eq 0) { $seatInputs = @($Frame.OpponentBids | Where-Object { $null -ne $_ }) }
    foreach ($source in @($BidHistory | Where-Object { $null -ne $_ }) + $seatInputs) {
        if ($source.IsSelf -eq $true -or $source.Phase -in 'clues','rare','purchase','public') { continue }
        $id = if ($source.PlayerId) { [string]$source.PlayerId }
            elseif ($source.Seat) { [string]$source.Seat }
            elseif ($source.Id) { [string]$source.Id } else { $null }
        if (-not $id -or $id -in '1P','self','own') { continue }
        if (-not $seats.ContainsKey($id)) {
            $seats[$id] = [pscustomobject]@{
                Id=$id; Bid=0.0; Remaining=$null; Balance=$null; TotalFees=$null
                Bids=[System.Collections.Generic.HashSet[double]]::new(); IsStanding=$false
            }
        }
        $seat = $seats[$id]
        $bid = ConvertTo-AuctionOutcomeNumber $source.Bid
        if ($null -eq $bid) { $bid = ConvertTo-AuctionOutcomeNumber $source.CurrentBid }
        if ($null -eq $bid) { $bid = ConvertTo-AuctionOutcomeNumber $source.Price }
        if ($null -eq $bid) { $bid = ConvertTo-AuctionOutcomeNumber $source.Amount }
        if ($source.Confirmed -ne $false -and $null -ne $bid -and $bid -gt 0 -and ($null -eq $CurrentBid -or $bid -le $CurrentBid)) {
            [void]$seat.Bids.Add($bid)
            $seat.Bid = [math]::Max($seat.Bid,$bid)
        }
        $remaining = ConvertTo-AuctionOutcomeNumber $source.Remaining
        if ($null -eq $remaining) { $remaining = ConvertTo-AuctionOutcomeNumber $source.Attempts }
        if ($null -ne $remaining -and $remaining -ge 0 -and $remaining -le 5) { $seat.Remaining = $remaining }
        $balance = ConvertTo-AuctionOutcomeNumber $source.Balance
        if ($null -ne $balance -and $balance -ge 0) { $seat.Balance = $balance }
        $total = ConvertTo-AuctionOutcomeNumber $source.TotalFees
        if ($null -eq $total -and $null -ne $RoomProfile) {
            $spend = ConvertTo-AuctionOutcomeNumber $source.Spend
            if ($null -ne $spend -and $spend -ge 0) { $total = $spend + $RoomProfile.Entry }
        }
        if ($null -ne $total -and $total -ge 0) { $seat.TotalFees = $total }
    }
    if ($seats.Count -eq 0 -and $seatInputs.Count -gt 0) {
        # Rank is valid in this frame only and cannot identify a bidder across frames.
        $visible = @($seatInputs | Where-Object { -not $_.IsSelf -and $_.Rank -gt 0 } |
            Sort-Object -Property @{Expression='IdentityKnown';Descending=$true}, Rank | Select-Object -First 3)
        foreach ($entry in $visible) {
            $bid = ConvertTo-AuctionOutcomeNumber $entry.Bid
            if ($entry.Confirmed -eq $false -or $null -eq $bid -or $bid -lt 0 -or
                ($null -ne $CurrentBid -and $bid -gt $CurrentBid)) { continue }
            $id = 'Rank' + $entry.Rank
            $seats[$id] = [pscustomobject]@{
                Id=$id; Bid=$bid; Remaining=$null; Balance=$null; TotalFees=$null
                Bids=[System.Collections.Generic.HashSet[double]]::new(); IsStanding=$false
            }
            if ($bid -gt 0 -and $entry.IdentityKnown -and $entry.Confirmed) {
                [void]$seats[$id].Bids.Add($bid)
            }
        }
    }
    if ($seats.Count -gt 3) { return }
    $ranked = @($seats.Values | Sort-Object -Property @{Expression='Bid';Descending=$true}, Id)
    if (-not $Leading -and $null -ne $CurrentBid -and $CurrentBid -gt 0) {
        $standing = @($ranked | Where-Object Bid -eq $CurrentBid | Select-Object -First 1)
        if ($standing.Count -gt 0) { $standing[0].IsStanding = $true }
        elseif ($ranked.Count -lt 3) {
            $ranked = @([pscustomobject]@{
                Id='Standing'; Bid=$CurrentBid; Remaining=$null; Balance=$null; TotalFees=$null
                Bids=[System.Collections.Generic.HashSet[double]]::new(); IsStanding=$true
            }) + $ranked
        }
    }
    for ($i = $ranked.Count; $i -lt 3; $i++) {
        $ranked += [pscustomobject]@{
            Id="Unknown$i"; Bid=0.0; Remaining=$null; Balance=$null; TotalFees=$null
            Bids=[System.Collections.Generic.HashSet[double]]::new(); IsStanding=$false
        }
    }
    $ranked
}

function Get-AuctionOutcomeForecast {
    param([object[]]$Samples,[object[]]$Opponents,$RoomProfile,[double]$Increment)
    $prior = if ($null -ne $RoomProfile) { $RoomProfile.Reply } else { 0.45 }
    foreach ($sample in $Samples) {
        $money = [double]$sample.Value
        $forecasts = foreach ($seat in $Opponents) {
            $seen = $seat.Bids.Count
            $continuation = ((3.0 * $prior) + [math]::Min(5,$seen)) / (3.0 + [math]::Min(5,$seen))
            if (($null -ne $seat.Remaining -and $seat.Remaining -eq 0) -or $seen -ge 5) { $continuation = 0.0 }
            $willingness = @()
            $conditionalWeight = 0.0
            foreach ($point in @(@(0.58,0.18),@(0.84,0.37),@(1.08,0.32),@(1.44,0.13))) {
                $ceiling = [math]::Floor($money * $point[0])
                if ($null -ne $seat.Balance) { $ceiling = [math]::Min($ceiling,$seat.Balance) }
                if ($ceiling -lt $seat.Bid) { continue }
                $willingness += [pscustomobject]@{Ceiling=$ceiling;Weight=$point[1]}
                $conditionalWeight += $point[1]
            }
            if ($conditionalWeight -le 0 -and $seat.Bid -gt 0 -and
                ($null -eq $seat.Balance -or $seat.Balance -ge $seat.Bid)) {
                # Preserve an observed aggressive bidder beyond the sparse reservation prior.
                $ceiling = $seat.Bid + $Increment
                if ($null -ne $seat.Balance) { $ceiling = [math]::Min($ceiling,$seat.Balance) }
                $conditionalWeight = 1.0
                $willingness = @([pscustomobject]@{Ceiling=$seat.Bid;Weight=0.7},[pscustomobject]@{Ceiling=$ceiling;Weight=0.3})
            }
            [pscustomobject]@{
                IsStanding=$seat.IsStanding; Continue=$continuation; Options=$willingness; Mass=$conditionalWeight
                Fees=$(if ($null -ne $seat.TotalFees) { $seat.TotalFees } elseif ($null -ne $RoomProfile) { $RoomProfile.Entry } else { 0 })
            }
        }
        [pscustomobject]@{Value=$money;Weight=$sample.Weight;Seats=@($forecasts);Entry=$(if ($RoomProfile) { $RoomProfile.Entry } else { 0 })}
    }
}

function Get-AuctionJumpSearchLevels {
    param([long]$Maximum,[double]$MinimumBid,[double]$Increment,[object[]]$Predictions)
    if ($Maximum -le 0) { return }
    if ($Maximum -le 64) { return (1..([int]$Maximum)) }

    $grid = [Collections.Generic.HashSet[long]]::new()
    for ($i=1; $i -le 32; $i++) {
        [void]$grid.Add([long][math]::Ceiling($Maximum * ($i / 32.0)))
    }
    $changes = @{}
    foreach ($forecast in $Predictions) {
        foreach ($seat in $forecast.Seats) {
            if ($seat.Continue -le 0 -or $seat.Mass -le 0) { continue }
            foreach ($option in $seat.Options) {
                # This is the first level whose counterbid exceeds the seat's ceiling.
                $level = [long][math]::Floor(($option.Ceiling - $MinimumBid) / $Increment)
                if ($level -lt 1 -or $level -gt $Maximum) { continue }
                $changes[$level] += $forecast.Weight * $seat.Continue * $option.Weight / $seat.Mass
            }
        }
    }
    $strongest = $changes.GetEnumerator() | Sort-Object -Property @{Expression='Value';Descending=$true},Key | Select-Object -First 16
    foreach ($entry in $strongest) {
        $level = [long]$entry.Key
        [void]$grid.Add($level)
        if ($level -gt 1) { [void]$grid.Add($level - 1) }
    }
    $grid
}

function Measure-AuctionOutcomeAction {
    param($Action,[object[]]$Predictions,$CurrentBid,$StartBid,$Increment,[bool]$Leading,$SunkCost,[string]$Confidence)
    $expected = $win = $lose = $loss = $profit = $winningNet = $losingNet = $rebate = $newLoss = $newLossProbability = 0.0
    $worst = [double]::PositiveInfinity
    $worstWin = [double]::PositiveInfinity
    $winLoss = 0.0
    $target = if ($null -ne $Action.TargetBid) { [double]$Action.TargetBid } elseif ($Leading) { $CurrentBid } else { $null }
    $floor = if ($null -ne $target) { $target + $Increment }
        elseif ($CurrentBid -gt 0) { $CurrentBid + $Increment } else { $StartBid }
    $weights = [double[]]::new(4)
    $payouts = [double[]]::new(4)
    foreach ($forecast in $Predictions) {
        $remaining = 1.0
        $count = 0
        $standingFees = $forecast.Entry
        foreach ($model in $forecast.Seats) {
            if ($model.IsStanding) { $standingFees = $model.Fees }
            if (($model.IsStanding -and $null -eq $target) -or $model.Continue -le 0 -or $model.Mass -le 0 -or $floor -le 0) { continue }
            $eligible = 0.0
            foreach ($option in $model.Options) { if ($option.Ceiling -ge $floor) { $eligible += $option.Weight } }
            if ($eligible -le 0) { continue }
            $reply = [math]::Min(1.0,$model.Continue * $eligible / $model.Mass)
            $weights[$count] = $reply * $remaining
            $payouts[$count] = [math]::Floor(0.25 * [math]::Max(0.0, $floor + $model.Fees - $forecast.Value))
            $remaining *= 1.0 - $reply
            $count++
        }
        $wonAt = -1
        if ($remaining -gt 0) {
            $weights[$count] = $remaining
            if ($null -ne $target) {
                $payouts[$count] = $forecast.Value - $target
                $wonAt = $count
            } elseif ($CurrentBid -gt 0) {
                $payouts[$count] = [math]::Floor(0.25 * [math]::Max(0.0, $CurrentBid + $standingFees - $forecast.Value))
            } else {
                $payouts[$count] = 0.0
            }
            $count++
        }
        for ($i = 0; $i -lt $count; $i++) {
            $probability = $weights[$i] * $forecast.Weight
            if ($probability -le 0) { continue }
            $additional = $payouts[$i] - $Action.AdditionalCost
            $expected += $probability * $additional
            if ($i -eq $wonAt) {
                $win += $probability
                $winningNet += $probability * $additional
                if ($additional -lt 0) {
                    $newLoss += $probability * -$additional
                    $newLossProbability += $probability
                }
            } else {
                $lose += $probability
                $losingNet += $probability * $additional
                $rebate += $probability * $payouts[$i]
            }
            if ($null -eq $SunkCost) { continue }
            $net = $additional - $SunkCost
            if ($i -eq $wonAt) {
                $worstWin = [math]::Min($worstWin,$net)
                if ($net -lt 0) { $winLoss += $probability }
            }
            if ($net -lt 0) { $loss += $probability }
            if ($net -gt 0) { $profit += $probability }
            $worst = [math]::Min($worst,$net)
        }
    }
    $Action.ExpectedMarginal = $expected
    $Action.WinProbability = [math]::Min(1.0,$win)
    $Action.Probability = $Action.WinProbability
    $Action.ExpectedRebate = $rebate
    $Action.ExpectedNewLoss = $newLoss
    $Action.NewLossProbability = [math]::Min(1.0,$newLossProbability)
    if ($win -gt 0) { $Action.MarginalIfWin = $winningNet / $win }
    if ($lose -gt 0) {
        $Action.RebateIfLose = $rebate / $lose
        $Action.MarginalIfLose = $losingNet / $lose
    }
    $outcomes = [System.Collections.Generic.List[object]]::new()
    if ($null -ne $SunkCost) {
        $Action.ExpectedNet = $expected - $SunkCost
        $Action.LossProbability = [math]::Min(1.0,$loss)
        $Action.ProfitProbability = [math]::Min(1.0,$profit)
        $Action.Downside = $worst
        $Action.WinLossProbability = [math]::Min(1.0,$winLoss)
        if ($win -gt 0) {
            $Action.NetIfWin = $Action.MarginalIfWin - $SunkCost
            $Action.WorstNetIfWin = $worstWin
        }
        if ($lose -gt 0) { $Action.NetIfLose = $Action.MarginalIfLose - $SunkCost }
    }
    if ($win -gt 0) {
        $outcomes.Add([pscustomobject]@{Id='won';Name='获拍';Probability=[math]::Min(1.0,$win);Net=$Action.NetIfWin;Rebate=0})
    }
    if ($lose -gt 0) {
        $outcomes.Add([pscustomobject]@{Id='not-won';Name='未获拍或流拍';Probability=[math]::Min(1.0,$lose);Net=$Action.NetIfLose;Rebate=$Action.RebateIfLose})
    }
    $Action.Outcomes = $outcomes.ToArray()
    $Action.Confidence = $Confidence
}

function Get-AuctionClueSignal {
    param($Sample,[string]$Id)
    if ($null -eq $Sample.Signals -or -not $Id) { return }
    if ($Sample.Signals -is [Collections.IDictionary]) { return $Sample.Signals[$Id] }
    $member = $Sample.Signals.PSObject.Properties[$Id]
    if ($null -ne $member) { $member.Value }
}

function Get-AuctionClueDecisionPrices {
    param($Frame,[object[]]$Samples)
    $weights = @{}
    foreach ($entry in @($Frame.ClueDecisionPrices | Where-Object { $null -ne $_ })) {
        $price = ConvertTo-AuctionOutcomeNumber $entry
        $weight = 1.0
        if ($null -eq $price) {
            $price = ConvertTo-AuctionOutcomeNumber $entry.Price
            if ($null -ne $entry.Weight) { $weight = ConvertTo-AuctionOutcomeNumber $entry.Weight }
        }
        if ($price -gt 0 -and $weight -gt 0) { $weights[$price] += $weight }
    }
    if ($weights.Count -lt 2) {
        $anchor = if ($weights.Count -eq 1) { @($weights.Keys)[0] } else { ConvertTo-AuctionOutcomeNumber $Frame.ClueDecisionBid }
        $weights.Clear()
        if ($anchor -gt 0) {
            $weights[$anchor * 0.9] = 1.0
            $weights[$anchor] = 1.0
            $weights[$anchor * 1.1] = 1.0
        } elseif ($Samples.Count -gt 1) {
            $center = 0.0
            $low = $null
            $high = $null
            $cumulative = 0.0
            foreach ($sample in ($Samples | Sort-Object Value)) {
                $cumulative += $sample.Weight
                $center += $sample.Value * $sample.Weight
                if ($null -eq $low -and $cumulative -ge 0.25) { $low = $sample.Value }
                if ($null -eq $high -and $cumulative -ge 0.75) { $high = $sample.Value }
            }
            foreach ($price in ((($low + $center) / 2.0),$center,(($high + $center) / 2.0))) {
                if ($price -gt 0) { $weights[$price] = 1.0 }
            }
        }
    }
    foreach ($price in ($weights.Keys | Sort-Object)) { [pscustomobject]@{Price=[double]$price;Weight=$weights[$price]} }
}

function Get-AuctionClueInformationValue {
    param($Option,[string]$Id,[string]$FactId,[object[]]$Samples,[object[]]$DecisionPrices)
    $estimate = [pscustomobject]@{
        Method='unavailable';Value=$null;Low=$null;High=$null;SampleCount=0;EffectiveSamples=0
        Thresholds=@();Reason='缺少带有这条线索读数的联合情景。'
    }
    $published = ConvertTo-AuctionOutcomeNumber $Option.OutcomeValueOfInformation
    if ($null -ne $published -and $published -ge 0) {
        $estimate.Method = 'provided'
        $estimate.Value = $estimate.Low = $estimate.High = $published
        $estimate.Reason = '使用显式提供的线索信息价值。'
        return $estimate
    }
    if ($Samples.Count -eq 0) { return $estimate }

    # Consolidate copies of the same value and signal before assigning folds.
    $joint = @{}
    $coverage = 0.0
    $numeric = $true
    foreach ($sample in $Samples) {
        $signal = Get-AuctionClueSignal $sample $FactId
        if ($null -eq $signal) { $signal = Get-AuctionClueSignal $sample $Id }
        if ($null -eq $signal -or ($signal -isnot [ValueType] -and $signal -isnot [string]) -or [string]::IsNullOrWhiteSpace([string]$signal)) { continue }
        $number = ConvertTo-AuctionOutcomeNumber $signal
        if ($null -eq $number) { $numeric = $false }
        $signalKey = if ($null -eq $number) { ([string]$signal).Trim() } else { $number.ToString('R',[Globalization.CultureInfo]::InvariantCulture) }
        $key = $sample.Value.ToString('R',[Globalization.CultureInfo]::InvariantCulture) + '|' + $signalKey
        if (-not $joint.ContainsKey($key)) {
            $joint[$key] = [pscustomobject]@{Signal=$signalKey;Number=$number;Value=$sample.Value;Weight=0.0;Fold=0}
        }
        $joint[$key].Weight += $sample.Weight
        $coverage += $sample.Weight
    }
    $estimate.SampleCount = $joint.Count
    if ($joint.Count -eq 0) { return $estimate }
    if ($coverage -lt 0.85) {
        $estimate.Reason = '联合情景缺少足够的线索读数，暂不估算金额。'
        return $estimate
    }
    $rows = @($joint.Values | Sort-Object Value,Signal)
    $weightSquares = 0.0
    foreach ($row in $rows) { $weightSquares += $row.Weight * $row.Weight }
    $estimate.EffectiveSamples = $coverage * $coverage / $weightSquares
    if ($rows.Count -lt 24 -or $estimate.EffectiveSamples -lt 18) {
        $estimate.Reason = '不同的价值与线索组合太少，暂不估算金额。'
        return $estimate
    }
    if ($DecisionPrices.Count -lt 2) {
        $estimate.Reason = '至少需要两个可比较的假设盲盒成交价。'
        return $estimate
    }

    $foldCount = 4
    $random = [Random]::new(131)
    for ($offset=0; $offset -lt $rows.Count; $offset += $foldCount) {
        $end = [math]::Min($rows.Count,$offset + $foldCount)
        $folds = @(0..($end - $offset - 1))
        for ($i=$folds.Count-1; $i -gt 0; $i--) {
            $other = $random.Next($i + 1)
            $saved = $folds[$i]
            $folds[$i] = $folds[$other]
            $folds[$other] = $saved
        }
        for ($i=$offset; $i -lt $end; $i++) { $rows[$i].Fold = $folds[$i - $offset] }
    }
    $bySignal = if ($numeric) { @($rows | Sort-Object Number) } else { $rows }
    $totals = @($DecisionPrices | ForEach-Object { [pscustomobject]@{Price=$_.Price;Weight=$_.Weight;Gain=0.0;SquaredGain=0.0} })
    $supportedWeight = 0.0
    for ($fold=0; $fold -lt $foldCount; $fold++) {
        $trainWeight = 0.0
        $trainValue = 0.0
        foreach ($row in $rows) {
            if ($row.Fold -eq $fold) { continue }
            $trainWeight += $row.Weight
            $trainValue += $row.Weight * $row.Value
        }
        $baseline = $trainValue / $trainWeight
        $cuts = [Collections.Generic.List[double]]::new()
        if ($numeric) {
            $cumulative = 0.0
            $previous = $null
            foreach ($row in $bySignal) {
                if ($row.Fold -eq $fold) { continue }
                if ($null -ne $previous -and $row.Number -gt $previous -and
                    (($cuts.Count -eq 0 -and $cumulative -ge $trainWeight / 3.0) -or
                     ($cuts.Count -eq 1 -and $cumulative -ge $trainWeight * 2.0 / 3.0))) {
                    $cuts.Add($previous)
                }
                $previous = $row.Number
                $cumulative += $row.Weight
            }
        }

        $groups = @{}
        foreach ($row in $rows) {
            if ($row.Fold -eq $fold) { continue }
            $key = $row.Signal
            if ($numeric) {
                $key = 0
                foreach ($cut in $cuts) { if ($row.Number -gt $cut) { $key++ } }
            }
            if (-not $groups.ContainsKey($key)) { $groups[$key] = [double[]]@(0,0,0) }
            $group = $groups[$key]
            $group[0] += $row.Weight
            $group[1] += $row.Weight * $row.Value
            $group[2] += $row.Weight * $row.Weight
        }
        if ($groups.Count -lt 2) { continue }
        $means = @{}
        foreach ($key in $groups.Keys) {
            $group = $groups[$key]
            $support = $group[0] * $group[0] / $group[2]
            if ($support -ge 3.0) {
                $means[$key] = ($support * ($group[1] / $group[0]) + 3.0 * $baseline) / ($support + 3.0)
            }
        }
        foreach ($row in $rows) {
            if ($row.Fold -ne $fold) { continue }
            $key = $row.Signal
            if ($numeric) {
                $key = 0
                foreach ($cut in $cuts) { if ($row.Number -gt $cut) { $key++ } }
            }
            if (-not $means.ContainsKey($key)) { continue }
            $supportedWeight += $row.Weight
            foreach ($entry in $totals) {
                $buyWithout = $baseline -gt $entry.Price
                $buyWith = $means[$key] -gt $entry.Price
                if ($buyWith -eq $buyWithout) { continue }
                $gain = $row.Value - $entry.Price
                if ($buyWithout) { $gain = -$gain }
                $entry.Gain += $row.Weight * $gain
                $entry.SquaredGain += $row.Weight * $gain * $gain
            }
        }
    }
    if ($supportedWeight -lt 0.8 * $coverage) {
        $estimate.Reason = '线索读数缺少可留出复核的分组，暂不估算金额。'
        return $estimate
    }

    $expected = 0.0
    $priceWeight = 0.0
    $low = [double]::PositiveInfinity
    $high = 0.0
    $thresholds = foreach ($entry in $totals) {
        $gain = $entry.Gain / $coverage
        $variance = [math]::Max(0.0,($entry.SquaredGain / $coverage) - ($gain * $gain))
        # The penalty stabilizes the decision on synthetic scenarios. It is not a confidence interval.
        $penalty = [math]::Sqrt($variance / $estimate.EffectiveSamples)
        $floor = [math]::Max(0.0,$gain - $penalty)
        $ceiling = [math]::Max(0.0,$gain + $penalty)
        $expected += $entry.Weight * $gain
        $priceWeight += $entry.Weight
        $low = [math]::Min($low,$floor)
        $high = [math]::Max($high,$ceiling)
        [pscustomobject]@{Price=$entry.Price;Weight=$entry.Weight;Value=[math]::Max(0.0,$gain);Low=$floor;High=$ceiling}
    }
    $estimate.Method = 'held-out-scenarios'
    $estimate.Value = [math]::Max(0.0,$expected / $priceWeight)
    $estimate.Low = $low
    $estimate.High = $high
    $estimate.Thresholds = @($thresholds)
    $estimate.Reason = '按多个假设成交价留出评估出价策略，区间反映模型在这些价格下的波动。'
    $estimate
}

function Set-AuctionClueRecommendationIndex {
    param($Action,$Clue,$Cost,$DecisionBid,$Room,[bool]$Known,[bool]$FreeOverlap,[int]$RareBonus)
    $information = $Action.InformationValue
    if ($null -ne $Action.InformationEstimate.Low) { $Action.CluePriceCeiling = [math]::Floor($Action.InformationEstimate.Low) }
    if ($Known) {
        $Action.RecommendationIndex = 0
        $Action.IndexMethod = 'duplicate'
        $Action.IndexBasis = '该指标已有可用读数。'
        return
    }
    if (-not $Action.Available -and -not $Action.CluePending) {
        $Action.RecommendationIndex = 0
        $Action.IndexMethod = 'unavailable'
        $Action.IndexBasis = $Action.Conditions
        return
    }
    if ($Action.InformationEstimate.Method -eq 'known-total') {
        $Action.RecommendationIndex = 0
        $Action.IndexMethod = 'known-total'
        $Action.IndexBasis = $Action.InformationEstimate.Reason
        return
    }

    $scale = if ($DecisionBid -gt 0) { [math]::Max(1.0,$DecisionBid * 0.015) }
        elseif ($Room.Name -eq '富豪场') { 50000.0 }
        elseif ($Room.Name -eq '新贵场') { 25000.0 }
        else { 4000.0 }
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $information -and $null -ne $Cost) {
        $gain = if ($null -ne $Action.ExpectedMarginal) { $Action.ExpectedMarginal } else { $information - $Cost }
        $Action.IndexMethod = if ($null -ne $Action.ExpectedMarginal) { 'expected-voi' } else { 'conditional-voi' }
        $Action.ClueRankTier = 1
        if ($Action.IndexMethod -eq 'expected-voi') {
            if ($gain -gt 0) { $Action.ClueRankTier = if ($Action.InformationEstimate.Low -gt $Cost) { 6 } else { 5 } }
            $parts.Add(('按模型的期望信息净增益 {0:N0} 计分' -f $gain))
        } else {
            if ($gain -gt 0) { $Action.ClueRankTier = 4 }
            $parts.Add(('获得线索时的模型信息净增益 {0:N0}' -f $gain))
        }
        $score = if ($gain -gt 0) { 55 + 45 * $gain / ($gain + $scale) }
            elseif ($gain -eq 0) { 20 }
            else { 20 * $scale / ($scale - $gain) }
        if ($gain -le 0) { $parts.Add('情景增益未超过当前费用') }
        elseif ($Action.InformationEstimate.Low -le $Cost) { $parts.Add('保守信息价值未覆盖费用') }
    } else {
        $Action.IndexMethod = 'heuristic'
        $Action.ClueRankTier = 3
        if ($Clue.Metric -eq 'Value' -and $Clue.Scope -eq 'All') {
            $score = 94
            $parts.Add('直接获知全箱总价')
        } elseif ($Action.InformationRank -ge 4) {
            $score = if ($Clue.Scope -eq 'All') { 89 } else { 78 }
            $parts.Add('能与已有同组件数或占格、均价配对')
        } elseif ($Clue.Scope -eq 'All' -and $Clue.Metric -in 'Count','Tiles','ItemMean','TileMean','HighestQuality') {
            $score = if ($Clue.Metric -in 'Tiles','HighestQuality') { 76 } else { 69 }
            $parts.Add('能补全箱约束')
        } elseif ($Clue.Scope -in 'Quality','Category','Area' -and $Clue.Metric -in 'Value','Count','Tiles','ItemMean','TileMean') {
            $score = if ($Clue.Metric -eq 'Value') { 67 } else { 57 }
            if ($Clue.Scope -eq 'Quality' -and $Clue.Key -in 'S','Z') { $score += 8 }
            $parts.Add('补充特定品质、品类或占格分组')
        } else {
            $score = switch ($Clue.Kind) {
                'RevealFull' { 66 }
                'RevealShapeQualityCategory' { 62 }
                'RevealShapeQuality' { 55 }
                'RevealShapeCategory' { 53 }
                'RevealQualityCategory' { 52 }
                'RevealQuality' { 46 }
                'RevealShape' { 43 }
                'RevealCategory' { 40 }
                default { 24 }
            }
            $reveals = ConvertTo-AuctionOutcomeNumber $Clue.RevealCount
            if ($reveals -gt 1 -and $Clue.Kind -like 'Reveal*') { $score += 3 * [math]::Min(4,$reveals - 1) }
            $parts.Add($(if ($Clue.Kind -like 'Reveal*') { '按揭晓维度、范围与数量估量' } else { '线索类型或范围待核对' }))
        }
        if ($Cost -gt 0) {
            $score -= 34 * $Cost / ($Cost + $scale)
            $parts.Add(('费用 {0:N0} 已扣减优先级' -f $Cost))
        }
        $parts.Add('定性优先级')
    }
    if ($FreeOverlap) {
        $score *= 0.55
        $Action.ClueRankTier = [math]::Min(2,$Action.ClueRankTier)
        $parts.Add('后续角色技能可能免费取得同范围信息')
    }
    if ($Action.CluePending) {
        $score *= 0.65
        $Action.ClueRankTier = [math]::Min(2,$Action.ClueRankTier)
        $parts.Add('先核对当前费用或可操作状态')
    }
    if ($RareBonus -gt 0) {
        if ($Action.IndexMethod -eq 'heuristic') { $score += [math]::Min(12,4 * $RareBonus) }
        $parts.Add(('角色获拍后另揭晓 {0} 件；额外信息暂未计价' -f $RareBonus))
    }
    $Action.RecommendationIndex = [int][math]::Round([math]::Min(100.0,[math]::Max(0.0,$score)))
    $Action.IndexBasis = $parts -join ' · '
}

function Get-AuctionOutcomeAgentNote {
    param($Frame)
    $agent = $Frame.Agent
    if (-not $agent) { return }
    $name = if ($agent.Name) { [string]$agent.Name } else { [string]$agent }
    $round = 0
    if ([string]$Frame.Round -match '[1-4]') { $round = [int]$Matches[0] }
    if ($agent.FutureFreeClues) { return ('角色 {0} · 后续免费线索 {1}' -f $name,($agent.FutureFreeClues -join '、')) }
    $future = @($agent.Triggers | Where-Object { $_.When -eq 'RoundStart' -and @($_.Rounds | Where-Object { $_ -gt $round }).Count -gt 0 })
    if ($future.Count -gt 0) {
        $scope = @($future | ForEach-Object {
            $rounds = @($_.Rounds | Where-Object { $_ -gt $round }) -join '/'
            $kind = switch -Regex ($_.Kind) {
                'Reveal.*Shape' {'轮廓线索';break}
                'Reveal' {'揭晓藏品';break}
                default { if ($_.Metric -eq 'Count') { '件数线索' } else { '免费线索' } }
            }
            $key = if ($_.Key) { [string]$_.Key } elseif ($_.Scope -eq 'Random') { '随机范围' } else { '' }
            ('第 {0} 轮 {1}{2}' -f $rounds,$key,$kind)
        })
        return ('角色 {0} · 后续 {1}' -f $name,($scope -join '、'))
    }
    switch -Regex ($name) {
        '妮可' { if ($round -lt 4) { return '妮可第 4 轮可显示品质已知藏品的轮廓，抢拍会提前结束线索回合。' } }
        '菲欧妮' { return '菲欧妮首轮可额外付费买一条，成功抢拍另获两条随机线索。' }
        '南宫羽' { return '南宫羽首轮揭示珠宝饰品与收藏纪念的轮廓，可优先找已知件数对应的平均单价。' }
        default {
            $scope = @($agent.Scope | Where-Object { $_ }) -join '、'
            if ($scope) { return ('角色 {0} · 线索范围 {1}。' -f $name,$scope) }
            if ($agent.Passive) { return ('角色 {0} · {1}' -f $name,$agent.Passive) }
            return ('角色 {0} · 付费前先考虑本局还可获取的角色线索。' -f $name)
        }
    }
}

function Get-AuctionLobbyOutcomePlan {
    param($Frame,[string]$Phase,[System.Collections.Generic.List[string]]$Notes)
    $actions = [System.Collections.Generic.List[object]]::new()
    if ($Phase -match 'selection|选角|角色选择') {
        $action = New-AuctionOutcomeAction -Id 'agent-selection' -Name '确认本局代理人' -Conditions '优先选能与你常用线索配对的技能。确认后按角色的免费揭晓阶段选线索。'
        $actions.Add($action)
        $agentNote = Get-AuctionOutcomeAgentNote $Frame
        if ($agentNote) { $Notes.Add($agentNote) }
        foreach ($agent in @($Frame.AgentOptions | Where-Object { $_ -and $_.Name })) {
            $scope = @($agent.Scope | Where-Object { $_ }) -join '、'
            $reason = @($agent.Passive,$scope | Where-Object { $_ }) -join ' · '
            $actions.Add((New-AuctionOutcomeAction -Id ('agent:' + $agent.Name) -Name ('选择 ' + $agent.Name) -Conditions $reason))
        }
        return [pscustomobject]@{Actions=$actions.ToArray();Recommended=$action;Confidence='角色规则';Notes=$Notes.ToArray()}
    }

    $budget = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Balance
    if ($null -eq $budget) { $budget = ConvertTo-AuctionOutcomeNumber $Frame.Balance }
    $observed = @($Frame.RoomOptions | Where-Object { $_ -and $_.Name })
    foreach ($profile in @(
        @{Name='大众场';Entry=0;Principal=300000},
        @{Name='新贵场';Entry=50000;Principal=4000000},
        @{Name='富豪场';Entry=100000;Principal=8000000}
    )) {
        $current = @($observed | Where-Object Name -eq $profile.Name | Select-Object -First 1)
        $available = ($current.Count -eq 0 -or $current[0].Available -ne $false) -and ($null -eq $budget -or $budget -ge $profile.Entry)
        $condition = '入场费 {0:N0}，游戏显示推荐本金 {1:N0}。以当前场次入口的解锁状态为准。' -f $profile.Entry,$profile.Principal
        $actions.Add((New-AuctionOutcomeAction -Id ('room:' + $profile.Name) -Name ('选择 ' + $profile.Name) -Conditions $condition -AdditionalCost $profile.Entry -Available $available))
    }
    $recommended = $actions | Where-Object Available | Select-Object -First 1
    $Notes.Add('各场当前缺乏可比较的真实胜率和收益数据。以低入场投入为择场基准。')
    [pscustomobject]@{Actions=$actions.ToArray();Recommended=$recommended;Confidence='已知入场规则';Notes=$Notes.ToArray()}
}

function Test-AuctionKnownClue {
    param($Frame,[string]$Id)
    if ($Frame.KnownClues -is [Collections.IDictionary] -and $Frame.KnownClues[$Id] -ne $null) { return $true }
    foreach ($fact in @($Frame.ClueFacts | Where-Object { $_ -and $_.Metric })) {
        if ("$($fact.Scope)|$($fact.Key)|$($fact.Metric)" -eq $Id) { return $true }
    }
    $false
}

function Test-AuctionCurrentClue {
    param($Clue,[string]$Phase,[int]$Round)
    if ($Clue.Expired -eq $true -or
        ($Clue.Phase -in 'purchase','rare','public','early','auction','settled' -and $Clue.Phase -ne $Phase) -or
        ($Phase -eq 'rare' -and $Clue.PriceSource -eq 'Purchase') -or
        ($Phase -eq 'purchase' -and $Clue.PriceSource -eq 'NextClueBid')) { return $false }
    if ($Round -gt 0 -and [string]$Clue.Round -match '[1-4]' -and [int]$Matches[0] -ne $Round) { return $false }
    $true
}

function Get-AuctionClueOutcomePlan {
    param($Frame,$Fusion,[object[]]$Samples,[string]$Phase,$Room,$SunkCost,[System.Collections.Generic.List[string]]$Notes)
    $actions = [System.Collections.Generic.List[object]]::new()
    $waitName = if ($Phase -eq 'public') { '读取免费线索后继续' } else { '保留硬币并等待' }
    $wait = New-AuctionOutcomeAction -Id 'wait' -Name $waitName -Conditions '保留后续参与机会，不增加当前费用。'
    $actions.Add($wait)
    $ranked = $wait
    $preferredClue = $null
    $round = 0
    if ([string]$Frame.Round -match '[1-4]') { $round = [int]$Matches[0] }
    $clock = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Countdown
    if ($null -eq $clock) { $clock = ConvertTo-AuctionOutcomeNumber $Frame.Countdown }
    $inactive = if ($Frame.Expired -eq $true -or ($null -ne $clock -and $clock -le 0) -or $Frame.PhaseSource -eq 'transition-banner') { '当前线索阶段已结束或正在切换。' }
        elseif ($Frame.EvidencePanel) { '当前打开了线索记录或表格。' }
        elseif ($Frame.CaptureStatus -and $Frame.CaptureStatus -ne 'ready') { '当前游戏画面未确认。' }
    if ($inactive) {
        $wait.Name = '等待当前阶段确认'
        $wait.Conditions = $inactive
    } elseif ($Phase -eq 'rare') {
        $standingClue = $Frame.ClueOptions | Where-Object {
            $_.OwnLeading -eq $true -and -not $_.WonOrRevealed -and (Test-AuctionCurrentClue $_ $Phase $round)
        } | Select-Object -First 1
        $standingPrice = ConvertTo-AuctionOutcomeNumber $standingClue.CurrentPrice
        if ($standingClue -and $standingPrice -gt 0) {
            $wait.Name='保持领先的线索报价'
            $wait.TargetBid=$standingPrice
            $wait.Conditions='本条线索目前领先。等待结算，获拍时按已提交的报价付费。'
        }
    }
    $agentNote = Get-AuctionOutcomeAgentNote $Frame
    if ($agentNote) { $Notes.Add($agentNote) }
    $Notes.Add('线索收益按新增信息价值减去本次费用计算。')
    if ($Phase -in 'purchase','rare') {
        $decisionPrices = @(Get-AuctionClueDecisionPrices -Frame $Frame -Samples $Samples)
        $decisionBid = $null
        if ($decisionPrices.Count -gt 0) {
            $decisionBid = $decisionPrices[[int][math]::Floor($decisionPrices.Count / 2.0)].Price
        }
        $balanceForClue = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Balance
        if ($null -eq $balanceForClue) { $balanceForClue = ConvertTo-AuctionOutcomeNumber $Frame.Balance }
        $knownTotal = ConvertTo-AuctionOutcomeNumber $Fusion.Low
        $exactTotal = $null -ne $knownTotal -and $knownTotal -eq (ConvertTo-AuctionOutcomeNumber $Fusion.High) -and
            @($Fusion.Warnings | Where-Object { $_ }).Count -eq 0
        $isRare = $Phase -eq 'rare'
        $rareBonus = 0
        if ($isRare) {
            $certainBonuses = @($Frame.Agent.Triggers | Where-Object { $_.When -eq 'RareWin' -and $_.Kind -eq 'RevealFull' -and $round -in $_.Rounds })
            if ($certainBonuses.Count -gt 0) { $rareBonus = ($certainBonuses | Measure-Object Count -Sum).Sum }
        }
        foreach ($clue in @($Frame.ClueOptions | Where-Object { $null -ne $_ })) {
            $cost = ConvertTo-AuctionOutcomeNumber $clue.Cost
            if ($null -eq $cost) { $cost = ConvertTo-AuctionOutcomeNumber $clue.Price }
            if ($null -ne $cost -and $cost -lt 0) { $cost = $null }
            $id = if ($clue.Id) { [string]$clue.Id } else { [string]$clue.Slot }
            $factId = "$($clue.Scope)|$($clue.Key)|$($clue.Metric)"
            $name = if ($clue.Name) { [string]$clue.Name } else { [string]$clue.Text }
            if (-not $name) { $name = "线索 $id" }
            $acquired = $clue.Purchased -eq $true -or $clue.WonOrRevealed -eq $true
            $known = $acquired -or ($clue.Metric -and (Test-AuctionKnownClue $Frame $factId))
            $clueCurrent = Test-AuctionCurrentClue $clue $Phase $round
            $priceConfidence = ConvertTo-AuctionOutcomeNumber $clue.PriceConfidence
            $current = ConvertTo-AuctionOutcomeNumber $clue.CurrentPrice
            $trustedPrice = $cost -gt 0 -and $clue.PriceVerified -ne $false -and
                (-not $isRare -or $null -eq $current -or $cost -gt $current) -and
                ($null -eq $clue.PriceConfidence -or [string]$clue.PriceConfidence -in 'true','high','verified','confirmed' -or
                 ($priceConfidence -ge 0.75 -and $priceConfidence -le 1.0))
            $blocked = if ($inactive) { $inactive }
                elseif (-not $clueCurrent) { '当前回合或阶段无法使用这张线索卡。' }
                elseif ($acquired) { '已获得这条线索。' }
                elseif ($known) { '当前已有这个指标的可用读数。' }
                elseif ($isRare -and $standingClue) { '已有领先线索报价，等待结算或被超过。' }
                elseif ($clue.Available -eq $false -and $null -ne $cost) { '线索卡当前不可操作。' }
                elseif (-not $isRare -and $null -ne $Frame.Purchased -and $null -ne $Frame.PurchaseLimit -and $Frame.Purchased -ge $Frame.PurchaseLimit) { '个人线索购买次数已用完。' }
                elseif ($trustedPrice -and $null -ne $balanceForClue -and $cost -gt $balanceForClue) { '当前余额低于这条线索的费用。' }
            $pending = if (-not $blocked) {
                if (-not $trustedPrice) { '先核对线索卡当前费用。' }
                elseif ($clue.Available -ne $true) { '先确认线索卡按钮可操作。' }
                elseif ($null -eq $balanceForClue) { '先确认当前可用余额。' }
            }
            $canPay = -not $blocked -and -not $pending
            if (-not $trustedPrice -or $inactive -or -not $clueCurrent) { $cost = $null }
            $actionInput = @{
                Id="clue:$id"; Name=$(if ($isRare) { "竞价 $name" } else { "购买 $name" })
                TargetBid=$cost; AdditionalCost=$cost; Available=$canPay
                Conditions=$(if ($blocked) { $blocked } elseif ($pending) { $pending }
                    elseif ($isRare) { '只在获拍时支付该次报价。' } else { '购买后立即扣除当前线索卡显示的费用。' })
            }
            $action = New-AuctionOutcomeAction @actionInput
            $action.CluePending = [bool]$pending
            if (-not $isRare -and $canPay) {
                $action.WinProbability=1.0
                $action.Probability=1.0
            }
            $action.InformationRank = 1
            if ($clue.Metric -eq 'Value' -and $clue.Scope -eq 'All') { $action.InformationRank = 4 }
            elseif ($clue.Metric -in 'Count','Tiles','ItemMean','TileMean') {
                $action.InformationRank = if ($clue.Scope -eq 'All') { 3 } else { 2 }
                $partners = @{Count='ItemMean';Tiles='TileMean';ItemMean='Count';TileMean='Tiles'}
                $partnerId = "$($clue.Scope)|$($clue.Key)|$($partners[[string]$clue.Metric])"
                if (Test-AuctionKnownClue $Frame $partnerId) { $action.InformationRank = 4 }
            }
            $sameFreeClue = @($Frame.Agent.Triggers | Where-Object {
                $_.When -eq 'RoundStart' -and @($_.Rounds | Where-Object { $_ -gt $round }).Count -gt 0 -and
                $_.Scope -notin 'Random','Unknown' -and $_.Scope -eq $clue.Scope -and [string]$_.Key -eq [string]$clue.Key -and
                (($_.Metric -and $_.Metric -eq $clue.Metric) -or ($_.Kind -and $_.Kind -eq $clue.Kind))
            }).Count -gt 0
            if ($sameFreeClue) {
                $action.InformationRank = [math]::Max(0,$action.InformationRank - 1)
                $action.Conditions += ' 后续角色技能可能免费提供同范围线索。'
            }
            if ($known) {
                $action.InformationRank = 0
                $action.InformationValue = 0.0
                $action.CluePriceCeiling = 0
            } elseif ($canPay -or $pending) {
                $estimate = if ($exactTotal) {
                    [pscustomobject]@{Method='known-total';Value=0.0;Low=0.0;High=0.0;Thresholds=@();
                        SampleCount=0;EffectiveSamples=0;Reason='全箱总价已确定，新增线索对盲盒出价的信息价值为零。'}
                } else { Get-AuctionClueInformationValue -Option $clue -Id $id -FactId $factId -Samples $Samples -DecisionPrices $decisionPrices }
                $action.InformationEstimate = $estimate
                $action.InformationValue = $estimate.Value
                $action.Conditions += ' ' + $estimate.Reason
            }
            $information = $action.InformationValue
            if ($null -ne $information -and $null -ne $cost) {
                $probability = if ($canPay -and $isRare) { ConvertTo-AuctionOutcomeNumber $clue.WinProbability } else { $action.WinProbability }
                $action.MarginalIfWin = $information - $cost
                $action.Confidence = '条件信息价值'
                if ($isRare) { $action.MarginalIfLose = 0.0 }
                if ($null -ne $probability -and $probability -ge 0 -and $probability -le 1) {
                    $action.WinProbability = $probability
                    $action.Probability = $probability
                    $action.ExpectedMarginal = $probability * ($information - $cost)
                    $action.Confidence = '模型条件期望'
                } elseif ($isRare -and $canPay) {
                    $action.Conditions += ' 线索获拍概率待确认。'
                }
                $action.Outcomes = @([pscustomobject]@{
                    Id='clue-won';Name='获得线索';Probability=$action.WinProbability;Net=$null
                    Rebate=$null;Marginal=$action.MarginalIfWin
                })
                if ($isRare) {
                    $losingProbability = if ($null -ne $action.WinProbability) { 1.0 - $action.WinProbability }
                    $action.Outcomes += [pscustomobject]@{
                        Id='clue-lost';Name='未获线索';Probability=$losingProbability;Net=$null;Rebate=$null;Marginal=0
                    }
                }
            } elseif ($null -eq $information -and ($canPay -or $pending)) {
                $action.Conditions += ' 按线索互补程度排序，增益金额待估。'
            }
            Set-AuctionClueRecommendationIndex -Action $action -Clue $clue -Cost $cost -DecisionBid $decisionBid -Room $Room -Known $known -FreeOverlap $sameFreeClue -RareBonus $rareBonus
            $actions.Add($action)
        }
    }
    $clueOrder = @(
        @{Expression='ClueRankTier';Descending=$true},
        @{Expression='ExpectedMarginal';Descending=$true},
        @{Expression='RecommendationIndex';Descending=$true},'AdditionalCost','Id'
    )
    $offers = @($actions | Where-Object Id -ne 'wait' | Sort-Object -Property $clueOrder)
    if (@($offers | Where-Object { $_.InformationEstimate.Method -eq 'held-out-scenarios' }).Count -gt 0) {
        $prices = @($decisionPrices | ForEach-Object { '{0:N0}' -f $_.Price })
        $Notes.Add(('线索金额按假设盲盒成交价 {0} 分别计算。' -f ($prices -join '、')))
    }
    $preferredClue = $offers | Where-Object {
        $_.ClueRankTier -ge 2 -and $_.RecommendationIndex -gt 0 -and
        $_.WinProbability -ne 0 -and
        ($null -eq $_.InformationValue -or $_.InformationValue -gt 0) -and
        ($null -eq $_.MarginalIfWin -or $_.MarginalIfWin -gt 0)
    } | Select-Object -First 1
    if ($preferredClue.ClueRankTier -eq 6) { $ranked = $preferredClue }
    if ($preferredClue -and $ranked.Id -eq 'wait') {
        $Notes.Add(('先核对 {0} · {1}/100。{2}。' -f $preferredClue.Name,$preferredClue.RecommendationIndex,$preferredClue.IndexBasis.TrimEnd('。')))
    }
    $ordered = @($wait) + $offers

    $fee = ConvertTo-AuctionOutcomeNumber $Frame.Fields.EarlyFee
    if ($null -eq $fee) { $fee = ConvertTo-AuctionOutcomeNumber $Frame.EarlyFee }
    $start = ConvertTo-AuctionOutcomeNumber $Frame.Fields.StartBid
    if ($null -eq $start) { $start = ConvertTo-AuctionOutcomeNumber $Frame.StartBid }
    $activeFee = $Phase -in 'purchase','rare','public' -and $null -ne (ConvertTo-AuctionOutcomeNumber $Frame.Fields.EarlyFee)
    if (($Frame.EarlyEligible -eq $true -or $Frame.EarlyAvailable -eq $true -or $activeFee) -and
        $Phase -in 'purchase','rare','public' -and $null -ne $Room -and $null -ne $fee -and $fee -ge 0) {
        $balance = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Balance
        $playable = $null -ne $start -and $start -gt 0 -and $null -ne $balance -and
            $balance -ge $start + $fee -and -not $standingClue -and -not $inactive
        $earlyInput = @{
            Id='early'; Name='发起提前竞拍'; TargetBid=$start; AdditionalCost=$fee; Available=$playable
            Conditions='立即扣费并自动按起拍价参与，后续公共线索和角色线索将提前结束。'
        }
        $early = New-AuctionOutcomeAction @earlyInput
        $early.EarlyBreakEvenSavings = $fee
        if ($inactive) { $early.Conditions += ' ' + $inactive }
        elseif ($standingClue) { $early.Conditions += ' 当前有领先的珍贵线索报价，费用仍待结算。' }
        elseif (-not $playable) { $early.Conditions += ' 先确认实际起拍价与可用余额。' }
        $floor = ConvertTo-AuctionOutcomeNumber $Fusion.Low
        $margin = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Margin
        if ($null -eq $margin -or $margin -lt 0) { $margin = 0.0 }
        $hardFloor = $null -ne $floor -and @($Fusion.Warnings | Where-Object { $_ }).Count -eq 0
        if ($hardFloor -and $null -ne $SunkCost) {
            $early.EarlyOpeningCeiling = [math]::Floor($floor - $SunkCost - $fee - $margin)
            if ($null -ne $balance) { $early.EarlyOpeningCeiling = [math]::Min($early.EarlyOpeningCeiling,$balance - $fee) }
            if ($playable -and $start -le $early.EarlyOpeningCeiling) {
                $early.Conditions += ' 已知价值下限覆盖起拍价、抢拍费和已付费用。超出这档前应重算。'
            }
        }
        $earlyRole = @($Frame.Agent.Triggers | Where-Object {
            $_.When -eq 'EarlyOwn' -and $_.Kind -eq 'ExtraFreeClue' -and ($round -eq 0 -or $round -in $_.Rounds)
        })
        if ($earlyRole.Count -gt 0) {
            $extra = ($earlyRole | Measure-Object -Property Count -Sum).Sum
            $early.Conditions += (' 角色成功抢拍另给 {0} 条随机线索，价值待估。' -f $extra)
        }
        if ($playable -and $Samples.Count -gt 0) {
            $early.Conditions += ' 比较等待时，考虑少开的免费回合和对手线索。'
            $expectedValue = ($Samples | ForEach-Object { $_.Value * $_.Weight } | Measure-Object -Sum).Sum
            $early.MarginalIfWin = $expectedValue - $start - $fee
            if ($null -ne $SunkCost) { $early.NetIfWin = $early.MarginalIfWin - $SunkCost }
            $early.Outcomes = @([pscustomobject]@{
                Id='early-at-start';Name='以起拍价获拍的条件情景';Probability=$null
                Net=$early.NetIfWin;Rebate=0;Marginal=$early.MarginalIfWin
            })
            $step = ConvertTo-AuctionOutcomeNumber $Frame.EarlyIncrement
            if ($null -eq $step) { $step = ConvertTo-AuctionOutcomeNumber $Frame.Fields.Increment }
            if ($step -gt 0 -and $Frame.AllowOpponentPrior -ne $false) {
                $rivals = @(Get-AuctionOutcomeOpponents -Frame $Frame -RoomProfile $Room -CurrentBid 0 -Leading $false)
                if ($rivals.Count -eq 3) {
                    $forecast = @(Get-AuctionOutcomeForecast -Samples $Samples -Opponents $rivals -RoomProfile $Room -Increment $step)
                    Measure-AuctionOutcomeAction -Action $early -Predictions $forecast -CurrentBid 0 -StartBid $start -Increment $step -SunkCost $SunkCost -Confidence '抢拍条件情景'
                    $early.Conditions += ' 预测按对手当前信息、场次先验及出过起拍价后停止跟价计算。'
                    $regular = ConvertTo-AuctionOutcomeNumber $Frame.RegularAuctionExpectedMarginal
                    if ($null -ne $regular) {
                        $early.EarlyAdvantage = $early.ExpectedMarginal - $regular
                        if ($early.EarlyAdvantage -gt 0 -and $null -ne $early.EarlyOpeningCeiling -and
                            $start -le $early.EarlyOpeningCeiling -and $ranked.Id -eq 'wait') { $ranked = $early }
                    }
                }
            }
        }
        $early.Conditions += (' 若仅比较成交价格，提前入场需节省至少 {0:N0} 才覆盖抢拍费。' -f $fee)
        $ordered += $early
    }
    $confidence = if ($ranked.Id -eq 'early') { '抢拍条件情景' } elseif ($Phase -eq 'public') { '阶段规则' }
        elseif ($ranked.Id -eq 'wait') { '线索优先级' } else { '条件信息价值' }
    [pscustomobject]@{Actions=$ordered;Recommended=$ranked;PreferredClue=$preferredClue;Confidence=$confidence;Notes=$Notes.ToArray()}
}

function Get-AuctionOutcomePlan {
    param($Frame,$Fusion,[object[]]$Scenarios,[object[]]$BidHistory)
    $notes = [System.Collections.Generic.List[string]]::new()
    $actions = [System.Collections.Generic.List[object]]::new()
    $fields = $Frame.Fields
    if ($null -eq $fields) { $fields = $Frame }
    $room = Get-AuctionOutcomeRoomProfile ([string]$Frame.Room)
    $sunk = ConvertTo-AuctionOutcomeNumber $Frame.SunkCost
    if ($null -eq $sunk) { $sunk = ConvertTo-AuctionOutcomeNumber $fields.Cost }
    if ($null -eq $sunk -and $null -ne $room -and $Frame.Stage -ne 'settled') {
        $spend = ConvertTo-AuctionOutcomeNumber $fields.SpentShown
        if ($null -ne $spend) { $sunk = $spend + $room.Entry }
    }
    if ($null -ne $sunk -and $sunk -lt 0) { $sunk = $null }
    $stage = switch -Regex ([string]$Frame.Stage) {
        'settled|settlement|结算' { 'settled'; break }
        '^(auction|final)$|最终拍卖|出价阶段' { 'auction'; break }
        'clues|purchase|public|rare|early|线索|抢拍' { 'clues'; break }
        default { 'unknown' }
    }
    $phaseText = if ($Frame.Phase) { [string]$Frame.Phase } else { [string]$Frame.Stage }
    if ($phaseText -match 'selection|lobby|^room$|选角|角色选择|大厅|场次选择') {
        return Get-AuctionLobbyOutcomePlan -Frame $Frame -Phase $phaseText -Notes $notes
    }
    $phase = switch -Regex ($phaseText) {
        'public|公共|共享' { 'public'; break }
        'rare|珍贵|线索拍卖' { 'rare'; break }
        'purchase|个人|线索购买' { 'purchase'; break }
        'early|提前|抢拍' { 'early'; break }
        default { 'unknown' }
    }
    if ($stage -eq 'settled') {
        $action = New-AuctionOutcomeAction -Id 'settled' -Name '查看结算' -Conditions '等待藏品全部揭晓，核对盲盒价值与获拍者花费。'
        $action.Confidence = '结算'
        $action.Conditional = $false
        $lot = ConvertTo-AuctionOutcomeNumber $fields.LotValue
        $winnerCost = ConvertTo-AuctionOutcomeNumber $fields.WinnerCost
        if ($null -ne $lot -and $null -ne $winnerCost) {
            $notes.Add(('获拍者净收益 {0:N0}。富豪场录像中，未获拍者分成按获拍者总亏损的 25% 向下取整。' -f ($lot-$winnerCost)))
            if ($Frame.IsWinner -eq $true) {
                $action.ExpectedNet = $lot - $winnerCost
                $action.WinProbability = 1.0
            } elseif ($null -ne $Frame.IsWinner -and $Frame.IsWinner -eq $false -and $null -ne $sunk) {
                $action.ExpectedRebate = [math]::Floor(0.25 * [math]::Max(0.0,$winnerCost - $lot))
                $action.ExpectedNet = $action.ExpectedRebate - $sunk
                $action.WinProbability = 0.0
            }
        }
        return [pscustomobject]@{Actions=@($action);Recommended=$action;Confidence='结算';Notes=$notes.ToArray()}
    }
    $samples = @(Get-AuctionOutcomeValueSamples -Scenarios $Scenarios -Fusion $Fusion)
    if ($stage -eq 'clues') {
        return Get-AuctionClueOutcomePlan -Frame $Frame -Fusion $Fusion -Samples $samples -Phase $phase -Room $room -SunkCost $sunk -Notes $notes
    }
    if ($stage -ne 'auction') {
        $action = New-AuctionOutcomeAction -Id 'wait' -Name '等待确认当前阶段' -Conditions '拍卖阶段尚未识别。'
        return [pscustomobject]@{Actions=@($action);Recommended=$action;Confidence='待核对';Notes=$notes.ToArray()}
    }

    $current = ConvertTo-AuctionOutcomeNumber $fields.CurrentBid
    $quotedNext = ConvertTo-AuctionOutcomeNumber $fields.NextBid
    $step = ConvertTo-AuctionOutcomeNumber $fields.Increment
    $start = ConvertTo-AuctionOutcomeNumber $fields.StartBid
    $balance = ConvertTo-AuctionOutcomeNumber $fields.Balance
    $attempts = ConvertTo-AuctionOutcomeNumber $fields.Attempts
    $clock = ConvertTo-AuctionOutcomeNumber $fields.Countdown
    if ($null -ne $current -and ($current -lt 0 -or $current -ne [math]::Floor($current))) { $current = $null }
    if ($null -ne $start -and ($start -le 0 -or $start -ne [math]::Floor($start))) { $start = $null }
    $knownStep = $null -ne $step -and $step -gt 0 -and $step -eq [math]::Floor($step)
    if (-not $knownStep) { $step = $null }
    $leading = $false
    $leadingUnconfirmed = $false
    if ($current -gt 0) {
        $ownFlag = [string]$fields.OwnLeading
        $leading = $Frame.Leading -eq $true -or $ownFlag -eq '1'
        $hasOwnFlag = $null -ne $Frame.Leading -or $ownFlag -in '0','1'
        $identity = $Frame.OpponentBids | Where-Object { $_.Rank -eq 1 -and $null -ne $_.IdentityKnown } | Select-Object -First 1
        if ($identity) {
            $rankedBid = ConvertTo-AuctionOutcomeNumber $identity.Bid
            $leadingUnconfirmed = -not $identity.IdentityKnown -or ($null -ne $rankedBid -and $rankedBid -ne $current) -or
                ($hasOwnFlag -and [bool]$identity.IsSelf -ne $leading) -or (-not $hasOwnFlag -and $identity.Confirmed -eq $false)
            $leading = -not $leadingUnconfirmed -and [bool]$identity.IsSelf
        }
    }
    $derivedNext = if ($current -gt 0 -and $knownStep) { $current + $step }
        elseif ($null -ne $current -and $current -eq 0) { $start }
    $priceConflict = $null -ne $quotedNext -and ($quotedNext -le 0 -or $quotedNext -ne [math]::Floor($quotedNext) -or
        ($null -ne $derivedNext -and $quotedNext -ne $derivedNext) -or
        ($null -ne $current -and $quotedNext -le $current) -or ($null -ne $start -and $quotedNext -lt $start))
    if ($current -gt 0 -and $null -ne $start -and $current -lt $start) { $priceConflict = $true }
    $next = if (-not $priceConflict) {
        if ($null -ne $quotedNext) { $quotedNext } else { $derivedNext }
    }
    if (-not $knownStep -and $null -ne $next -and $current -gt 0) {
        $step = $next - $current
    }
    $inactive = if ($Frame.EvidencePanel) { '关闭游戏线索面板后再出价。' }
        elseif ($Frame.CaptureStatus -and $Frame.CaptureStatus -ne 'ready') { '等待重新识别竞拍画面。' }
    $minimumIssue = if ($inactive) { $inactive }
        elseif ($null -eq $current) { '等待确认当前最高报价。' }
        elseif ($leadingUnconfirmed) { '核对第一名是否为自己。' }
        elseif ($priceConflict) { '最低报价与当前有效价、步长或起拍价不一致。等下一帧核对。' }
        elseif ($null -eq $next) { '等待确认游戏显示的最低出价。' }
        elseif ($Frame.LegalMinimumControl -eq $false -and 'NextBid' -notin $Frame.TrustedFields) { '等待确认游戏最低出价按钮。' }
        elseif ($null -eq $clock) { '核对终拍倒计时。' }
        elseif ($null -eq $attempts -or $attempts -lt 0 -or $attempts -gt 5 -or $attempts -ne [math]::Floor($attempts)) { '核对剩余出价次数。' }
        elseif ($attempts -eq 0) { '本局出价次数已用完。' }
        elseif ($null -eq $balance) { '核对当前可用余额。' }
        elseif ($balance -lt $next) { '可用余额低于最低出价。' }
    $minimumVerified = -not $minimumIssue
    $canWait = $null -eq $clock -or $clock -gt 3
    $closed = $null -ne $clock -and $clock -le 0
    if ($closed) {
        $action = New-AuctionOutcomeAction -Id 'wait' -Name '等待结算' -Conditions '出价时限已结束。'
        return [pscustomobject]@{Actions=@($action);Recommended=$action;Confidence='阶段规则';Notes=$notes.ToArray()}
    }
    $conflicting = @($Fusion.Warnings | Where-Object { $_ }).Count -gt 0
    $margin = ConvertTo-AuctionOutcomeNumber $fields.Margin
    if ($null -eq $margin -or $margin -lt 0) { $margin = 0.0 }
    $jumpLimit = 0L
    $displayJumps = @()
    $passInput = @{
        Id=$(if ($leading) {'hold'} else {'pass'}); Name=$(if ($leading) {'保持已领先报价'} else {'放弃跟价'})
        TargetBid=$(if ($leading) { $current })
        Conditions=$(if ($leading) { '在现有价格等待，领先报价仍可能成交。' }
            else { '不再投入出价，按其他玩家的结算计可能分成。' })
    }
    $pass = New-AuctionOutcomeAction @passInput
    $actions.Add($pass)
    $preferred = $pass
    if (-not $leading -and $canWait -and ($null -eq $attempts -or $attempts -gt 0)) {
        $wait = New-AuctionOutcomeAction -Id 'wait' -Name '先观察对手' -Conditions '收益按此刻停止跟价显示，保留下一次出价机会。'
        $actions.Add($wait)
        $preferred = $wait
    }
    if (-not $leading -and $null -ne $next -and ($null -eq $attempts -or $attempts -gt 0) -and
        ($null -eq $balance -or $balance -ge $next)) {
        $condition = if ($minimumVerified) { '按这一档出价。被超过后用新画面重算。' } else { $minimumIssue }
        $minAction = New-AuctionOutcomeAction -Id 'minimum' -Name '最低有效出价' -TargetBid $next -Conditions $condition -Available ($minimumVerified -and -not $conflicting)
        $actions.Add($minAction)
        if ($minimumVerified -and $knownStep -and -not $conflicting) {
            $displayJumps = @(1L,3L)
            if ($samples.Count -gt 0) {
                $maxValue = ($samples | Measure-Object Value -Maximum).Maximum
                $maxUseful = [math]::Min($balance,$maxValue - $sunk - $margin)
                $jumpLimit = [long][math]::Max(0.0,[math]::Floor(($maxUseful - $next) / $step))
                if ($jumpLimit -ge 1 -and $jumpLimit -le 6) {
                    $displayJumps += 1..([int]$jumpLimit)
                } elseif ($jumpLimit -gt 6) {
                    $displayJumps += @(2L,5L,[long][math]::Ceiling($jumpLimit/3),[long][math]::Ceiling($jumpLimit*2/3),$jumpLimit)
                }
            }
        }
    }
    $opponents = @(Get-AuctionOutcomeOpponents -Frame $Frame -BidHistory $BidHistory -RoomProfile $room -CurrentBid $current -Leading $leading)
    $observations = ($opponents | ForEach-Object { $_.Bids.Count } | Measure-Object -Sum).Sum
    $allowPrior = $Frame.AllowOpponentPrior -ne $false
    $hasForecast = -not $inactive -and -not $conflicting -and -not $leadingUnconfirmed -and $samples.Count -gt 0 -and $opponents.Count -eq 3 -and
        ($observations -gt 0 -or ($allowPrior -and $null -ne $room)) -and
        $null -ne $current -and $null -ne $step -and $step -gt 0 -and
        ($current -gt 0 -or ($null -ne $start -and $start -gt 0) -or ($null -ne $next -and $next -gt 0))
    $confidence = '证据不足'
    if ($conflicting) { $notes.Add('估值线索存在冲突，先核对再比较出价。') }
    if (-not $leading -and $minimumIssue) { $notes.Add($minimumIssue) }
    if ($hasForecast) {
        if ($null -eq $start -or $start -le 0) { $start = if ($current -eq 0) { $next } else { 0.0 } }
        $confidence = if ($observations -gt 0) { '本局报价条件估计' } else { '低可信度场次先验' }
        $notes.Add(('对手概率基于 {0} 条去重报价和每位对手的情景保留价。各席位的响应在给定盲盒价值后独立建模。' -f $observations))
        if ($null -ne $room -and $allowPrior) { $notes.Add(('场次响应先验 {0:P0}，用于比赛内的稀疏报价估计，尚未用真实频率校准。' -f $room.Reply)) }
        $notes.Add('被超过后按下一档成交估算分成。后续继续加价、私人线索和多轮博弈会改变收益。')
        $notes.Add('对手报价用于估计竞争强度。未知的对手线索费用按零估算，藏品价值沿用线索情景。')
        if ($Frame.ScenarioMethod) { $notes.Add(('价值情景 · ' + $Frame.ScenarioMethod)) }
        if ($null -eq $sunk) { $notes.Add('本局已付费用待确认，当前显示从这一刻增加的收益。') }
        $predictions = @(Get-AuctionOutcomeForecast -Samples $samples -Opponents $opponents -RoomProfile $room -Increment $step)
    }

    $searchJumps = if ($hasForecast -and $jumpLimit -gt 0) {
        @(Get-AuctionJumpSearchLevels -Maximum $jumpLimit -MinimumBid $next -Increment $step -Predictions $predictions)
    }
    $jumpActions = @(foreach ($jump in (@($displayJumps) + @($searchJumps) | Where-Object { $_ -gt 0 } | Sort-Object -Unique)) {
        $target = $next + $jump * $step
        if ($target -gt $balance) { continue }
        New-AuctionOutcomeAction -Id "jump$jump" -Name "跳价 $jump 档" -TargetBid $target -Conditions '按已识别步长计算。获拍机会与成交支出一起变化。'
    })

    if ($hasForecast) {
        $actionValues = @{
            Predictions=$predictions; CurrentBid=$current; StartBid=$start
            Increment=$step; Leading=$leading; SunkCost=$sunk; Confidence=$confidence
        }
        $compared = $actions.ToArray() + $jumpActions
        foreach ($action in $compared) { Measure-AuctionOutcomeAction -Action $action @actionValues }
        $limit = ConvertTo-AuctionOutcomeNumber $Frame.MaxLossProbability
        if ($null -ne $limit -and ($limit -lt 0 -or $limit -gt 1)) { $limit = $null }
        $penalty = ConvertTo-AuctionOutcomeNumber $Frame.NewLossPenalty
        if ($null -eq $penalty -or $penalty -lt 0) { $penalty = 0.25 }
        foreach ($action in $compared) { $action.NetGainVsPass = $action.ExpectedMarginal - $pass.ExpectedMarginal }
        $probe = $actions | Where-Object { $_.Id -eq 'minimum' -and $_.Available } | Select-Object -First 1
        if ($probe -and $current -gt 0 -and -not $leading) {
            $probe.ProbeRebateGain = $probe.ExpectedRebate - $pass.ExpectedRebate
            $probe.AccidentalWinProbability = $probe.WinProbability
            $probe.AccidentalWinLossProbability = $probe.WinLossProbability
            $probe.Conditions += (' 若用于试探，模型分成增量 {0:+#,0;-#,0;0}，自己意外拍中的概率 {1:P1}。' -f $probe.ProbeRebateGain,$probe.AccidentalWinProbability)
            if ($null -ne $probe.WorstNetIfWin) {
                $probe.Conditions += (' 拍中的最差情景净收益 {0:+#,0;-#,0;0}。' -f $probe.WorstNetIfWin)
            }
        }
        $best = @($compared | Where-Object {
            $winReturn = if ($null -ne $_.NetIfWin) { $_.NetIfWin } else { $_.MarginalIfWin }
            $_.Available -and $_.Id -match '^(?:minimum|jump)' -and $_.WinProbability -gt 0 -and
            ($null -eq $limit -or ($null -ne $_.LossProbability -and $_.LossProbability -le $limit)) -and
            $null -ne $winReturn -and $winReturn -ge $margin -and $_.ExpectedMarginal -gt $pass.ExpectedMarginal
        } | Sort-Object -Property @{Expression={ $_.NetGainVsPass - $penalty * $_.ExpectedNewLoss };Descending=$true},TargetBid |
            Select-Object -First 1)
        if ($best.Count -gt 0 -and $best[0].NetGainVsPass -gt $penalty * $best[0].ExpectedNewLoss) { $preferred = $best[0] }
        if (-not $leading) {
            if ($jumpLimit -gt 64) {
                $notes.Add('可选跳价范围较宽。按固定间隔和对手跟价概率变化较大的档位取样比较。')
            }
            $notes.Add(('出价按相对放弃的期望增益排序，对本次出价新增的期望亏损施加 {0:P0} 权重。' -f $penalty))
            if ($null -ne $limit) { $notes.Add(('应用设定的整局亏损率上限 {0:P0}。' -f $limit)) }
        }
    } elseif (-not $conflicting -and -not $leading -and $minimumVerified -and $null -ne $sunk) {
        $floor = ConvertTo-AuctionOutcomeNumber $Fusion.Low
        if ($null -ne $floor -and $next -le $floor - $sunk - $margin) {
            $preferred = $minAction
            $confidence = '保守价值下限'
            $preferred.Confidence = $confidence
            $preferred.Conditions += ' 现有价值下限覆盖这档成交价与已知费用。'
        }
    }
    if (-not $hasForecast) { $notes.Add('价值情景、对手响应或出价字段不足，概率与期望暂无法计算。') }
    foreach ($action in $jumpActions) {
        if ($action.Id -eq $preferred.Id -or [long]$action.Id.Substring(4) -in $displayJumps) { $actions.Add($action) }
    }
    [pscustomobject]@{
        Actions=$actions.ToArray(); Recommended=$preferred; Confidence=$confidence; Notes=$notes.ToArray()
        MinimumBid=$next; MinimumIssue=$minimumIssue
    }
}
