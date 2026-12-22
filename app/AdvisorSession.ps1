function Initialize-AuctionAdvisorSession {
    Initialize-AuctionCapture
    $catalog = @(Import-Csv -LiteralPath (Join-Path $PSScriptRoot 'auction-catalog.csv') -Encoding UTF8)
    $boardCatalog = [AuctionTycoonAdvisor.BoardCatalogEntry[]]@(foreach ($entry in $catalog) {
        $row = [AuctionTycoonAdvisor.BoardCatalogEntry]::new()
        $row.Width=$entry.Width; $row.Height=$entry.Height; $row.Quality=$entry.Quality
        $row.Category=$entry.Category; $row.Price=$entry.Value
        $row
    })
    $script:auctionSession = @{
        Catalog=$catalog; BoardCatalog=$boardCatalog; Engine=(New-AuctionOcrEngine)
        DigitsEngine=$(if ((Get-AuctionOcrLanguages) -contains 'en-US') { New-AuctionOcrEngine -LanguageTag 'en-US' })
        Agent=$null; Room=''; Serial=0; WindowToken=''; Stage='unknown'; Round=''; VerifiedPhase=''; LastCountdown=$null; FusionKey=$null
        Facts=@{}; Board=@{}; LastFacts=@{}; LastBoard=@{}; Warnings=@{}
        History=[System.Collections.Generic.List[object]]::new()
        PreviousOpponent=@{}; PreviousClueOffers=@{}
        StaticFields=@{}; PreviousFields=@{}; ReferenceFields=@{}; ReferenceFloor=$null; HighestGood=$null; LastRoll=$null
        ReminderState=@{}
        Statistics=(New-AuctionStats); OwnCost=$null
        Forecast=$null; ForecastClosed=$false
        BannerPending=$false; LastHudAt=$null
    }
}

function Clear-AuctionAdvisorRound {
    $s = $script:auctionSession
    foreach ($key in 'Facts','Board','LastFacts','LastBoard','Warnings','StaticFields','PreviousFields','ReferenceFields','History','PreviousOpponent','PreviousClueOffers') { $s[$key].Clear() }
    $s.Serial++
    $s.FusionKey = $null
    $s.LastRoll = $null
    $s.HighestGood = $null
    $s.ReferenceFloor = $null
    $s.Round = ''
    $s.VerifiedPhase = ''
    $s.LastCountdown = $null
    $s.BannerPending=$false
    $s.LastHudAt=$null
    $s.ReminderState.Clear()
    $s.OwnCost = $null
    $s.Forecast = $null
    $s.ForecastClosed = $false
}

function Reset-AuctionAdvisorStatistics {
    $s = $script:auctionSession
    if ($s.Stage -eq 'settled') { [void](Reset-AuctionStats -State $s.Statistics -MatchId $s.Serial) }
    else { [void](Reset-AuctionStats -State $s.Statistics) }
    $s.Forecast = $null
    Get-AuctionStats -State $s.Statistics
}

function Get-AuctionSessionFactId {
    param($Fact)
    $scope = if ($Fact.Scope -eq 'Cells') { 'Area' } else { $Fact.Scope }
    "$scope|$($Fact.Key)|$($Fact.Metric)"
}

function Get-AuctionFactPrecision {
    param($Fact,$Amount)
    if ($Fact.Metric -in 'ItemMean','TileMean') { return Get-AuctionMeanTolerance $Amount }
    if ($Amount.Abbreviated) { return $Amount.Unit }
    return [decimal]0
}

function Add-AuctionSessionEvidence {
    param($Frame)
    $s = $script:auctionSession
    $factsNow = @{}
    foreach ($read in @($Frame.Facts | Where-Object { $_ })) {
        $id = Get-AuctionSessionFactId $read
        $clean = ([string]$read.Raw).Normalize([Text.NormalizationForm]::FormKC) -replace ',',''
        if ($factsNow.ContainsKey($id) -and $factsNow[$id].Signature -ne $clean) {
            $factsNow[$id] = @{ Signature='!conflict' }
            continue
        }
        $factsNow[$id] = @{ Signature=$clean; Fact=$read }
    }
    foreach ($id in $factsNow.Keys) {
        $entry = $factsNow[$id]
        if ($entry.Signature -eq '!conflict' -or $s.LastFacts[$id].Signature -ne $entry.Signature) { continue }
        $fact = $entry.Fact
        $prior = $s.Facts[$id]
        if ($prior) {
            $priority = @{ Card=1; Table=2; Record=3 }
            $oldRank = [int]$priority[[string]$prior.Source]
            $newRank = [int]$priority[[string]$fact.Source]
            if ($fact.Metric -eq 'HighestQuality') {
                if ($prior.Raw -ne $fact.Raw) {
                    if ($prior.Source -eq $fact.Source) { $s.Warnings[$id]='最高品质的 OCR 读数不一致，暂缓采用'; continue }
                    if ($oldRank -gt $newRank) { continue }
                }
            } else {
                $old = ConvertFrom-AuctionAmount $prior.Raw
                $new = ConvertFrom-AuctionAmount $fact.Raw
                if ($null -eq $old -or $null -eq $new) { continue }
                $olderError = Get-AuctionFactPrecision $prior $old
                $newError = Get-AuctionFactPrecision $fact $new
                if ([math]::Abs($old.Value-$new.Value) -gt ($olderError+$newError)) {
                    if ($oldRank -gt $newRank) { continue }
                    if ($oldRank -eq $newRank) {
                        $s.Warnings[$id] = "$($fact.Key) $($fact.Metric) 的 OCR 读数不一致，暂缓采用"
                        continue
                    }
                }
                $s.Warnings.Remove($id)
                if ([math]::Abs($old.Value-$new.Value) -le ($olderError+$newError) -and
                    ($olderError -lt $newError -or ($olderError -eq $newError -and $oldRank -gt $newRank))) { continue }
            }
        }
        $s.Warnings.Remove($id)
        $s.Facts[$id] = $fact
    }
    $s.LastFacts = $factsNow
    $boardNow = @{}
    foreach ($item in @($Frame.BoardItems | Where-Object { $_.Id })) {
        $id = $item.Id
        if ($item.Kind -in '有','空') {
            $boardNow[$id]=$item.Kind
            if ($s.LastBoard[$id] -eq $item.Kind -and (-not $s.Board[$id] -or $s.Board[$id].Kind -in '有','空')) {
                $s.Board[$id]=$item
            }
            continue
        }
        $dashed = $item.IsAnchor -or $item.Confidence -eq 'dashed'
        $width = if (-not $dashed -and $item.Width -gt 0 -and $item.Height -gt 0) { $item.Width } else { 0 }
        $height = if ($width -gt 0) { $item.Height } else { 0 }
        $signature = @($item.Quality,$item.Category,$width,$height,$dashed) -join '|'
        $boardNow[$id] = $signature
        if ($s.LastBoard[$id] -ne $signature) { continue }
        $former = $s.Board[$id]
        $confidence=$item.Confidence
        if ($width -eq 0 -and $former.Width -gt 0 -and $former.Height -gt 0) {
            $width=$former.Width; $height=$former.Height; $confidence=$former.Confidence
        }
        $s.Board[$id] = [pscustomobject]@{
            Id=$id; Row=$item.Row; Column=$item.Column; Kind='物品'
            Quality=$(if ($item.Quality) { $item.Quality } else { $former.Quality })
            Category=$(if ($item.Category) { $item.Category } else { $former.Category })
            Width=$width; Height=$height; IsAnchor=($width -le 0 -or $height -le 0); Confidence=$confidence
        }
    }
    $s.LastBoard = $boardNow
    foreach ($key in 'ItemCount','TileCount','ItemMean','TileMean') {
        if ($Frame.Fields[$key] -and $Frame.Fields[$key] -eq $s.PreviousFields[$key]) { $s.StaticFields[$key] = $Frame.Fields[$key] }
    }
}

function Update-AuctionSessionPrices {
    param($Frame)
    $s = $script:auctionSession
    $raw = $Frame.Fields
    $trusted = @($Frame.TrustedFields)
    $live = @{} + $raw
    foreach ($key in 'CurrentBid','Increment','NextBid','Balance','SpentShown','Attempts','StartBid','OwnLeading') {
        if (-not $raw.ContainsKey($key)) { continue }
        if ($key -notin $trusted -and $s.PreviousFields[$key] -ne $raw[$key]) { $live.Remove($key) }
    }
    if ($live.ContainsKey('ReferenceLow') -or $live.ContainsKey('ReferenceHigh')) {
        $lo = ConvertFrom-AuctionAmount ([string]$live.ReferenceLow)
        $hi = ConvertFrom-AuctionAmount ([string]$live.ReferenceHigh)
        $valid = $lo -and $hi -and $lo.Value -ge 0 -and $lo.Value -le $hi.Value -and $hi.Value -gt 0
        $confirmed = ('ReferenceLow' -in $trusted -and 'ReferenceHigh' -in $trusted) -or
            ($raw.ReferenceLow -eq $s.PreviousFields.ReferenceLow -and $raw.ReferenceHigh -eq $s.PreviousFields.ReferenceHigh)
        if (-not $valid -or -not $confirmed) {
            $live.Remove('ReferenceLow')
            $live.Remove('ReferenceHigh')
            if ($valid -and -not $lo.Abbreviated -and $lo.Value -gt $s.ReferenceFloor -and $Frame.Stage -in 'clues','auction') {
                $Frame | Add-Member -Force -NotePropertyName PendingReferenceFloor -NotePropertyValue $lo.Value
            }
        } elseif ($Frame.Stage -in 'clues','auction') {
            $s.ReferenceFields.ReferenceLow = $live.ReferenceLow
            $s.ReferenceFields.ReferenceHigh = $live.ReferenceHigh
            if (-not $lo.Abbreviated -and $lo.Value -gt 0) {
                $s.ReferenceFloor = [math]::Max([decimal]$s.ReferenceFloor,$lo.Value)
            }
        }
    }
    if ($Frame.Stage -eq 'auction' -and $live.ContainsKey('CurrentBid')) {
        $amount = (ConvertFrom-AuctionAmount $live.CurrentBid).Value
        if ($null -ne $s.HighestGood -and $amount -lt $s.HighestGood) { $live.Remove('CurrentBid') }
        elseif ($null -ne $amount) { $s.HighestGood = $amount }
    }
    $spent = ConvertFrom-AuctionAmount ([string]$live.SpentShown)
    $fees = @{ '大众场'=0; '新贵场'=50000; '富豪场'=100000; '教学局'=0 }
    if ($null -ne $spent -and -not $spent.Abbreviated -and $live.Countdown -ne '0' -and $Frame.Stage -in 'auction','clues') {
        $live.OperatingCost = [string]$spent.Value
        if ($fees.ContainsKey([string]$Frame.Room)) { $live.Cost = [string]($spent.Value + $fees[[string]$Frame.Room]) }
    }
    if ($Frame.Stage -eq 'auction' -and $live.ContainsKey('CurrentBid') -and $live.ContainsKey('Increment')) {
        $bid = ConvertFrom-AuctionAmount $live.CurrentBid
        $step = ConvertFrom-AuctionAmount $live.Increment
        if ($null -ne $bid -and -not $bid.Abbreviated -and $null -ne $step -and -not $step.Abbreviated -and $bid.Value -gt 0 -and $step.Value -gt 0) {
            if (-not $live.ContainsKey('NextBid')) { $live.NextBid = [string]($bid.Value + $step.Value) }
        }
    }
    $offers=@{}
    if ($Frame.Phase -in 'purchase','rare') {
        foreach ($clue in $Frame.ClueOptions) {
            if ($null -eq $clue -or $null -eq $clue.Cost) { continue }
            $id=if ($clue.Id) { $clue.Id } else { $clue.Slot }
            if ($null -eq $id) { continue }
            $signature=@($Frame.Round,$Frame.Phase,$clue.Kind,$clue.Scope,$clue.Key,$clue.Metric,$clue.RevealCount,$clue.Cost) -join '|'
            $status=if ($s.PreviousClueOffers[$id] -eq $signature) { 'confirmed' } else { 'unconfirmed' }
            $clue | Add-Member -Force -NotePropertyName PriceConfidence -NotePropertyValue $status
            $offers[$id]=$signature
        }
    }
    $s.PreviousClueOffers=$offers
    $s.PreviousFields = @{} + $raw
    $Frame.Fields = $live
}

function Update-AuctionBidHistory {
    param($Frame)
    $s = $script:auctionSession
    if ($Frame.Stage -ne 'auction') { return }
    $now = [DateTime]::UtcNow
    $rows = @($Frame.OpponentBids | Where-Object { $_ })
    $nextReadings = @{}
    $high = (ConvertFrom-AuctionAmount ([string]$Frame.Fields.CurrentBid)).Value
    foreach ($row in $rows) {
        $id = if ($row.PlayerId) { $row.PlayerId } else { $row.Id }
        $raw = if ($null -ne $row.Bid) { $row.Bid } else { $row.CurrentBid }
        $amount = ConvertFrom-AuctionAmount ([string]$raw)
        if (-not $id -or $null -eq $amount -or $amount.Abbreviated) { continue }
        $bid = $amount.Value
        $nextReadings[$id] = $bid
        if (($null -ne $high -and $bid -gt $high) -or ($row.PSObject.Properties['Confirmed'] -and -not $row.Confirmed -and
            $s.PreviousOpponent[$id] -ne $bid)) { continue }
        $previous = $s.History | Where-Object PlayerId -eq $id | Select-Object -Last 1
        if ($previous -and $previous.Bid -ge $bid) { continue }
        $s.History.Add([pscustomobject]@{PlayerId=$id;Bid=$bid;IsSelf=$row.IsSelf;Remaining=$row.Remaining;Balance=$row.Balance;Spend=$row.Spend;At=$now})
    }
    $s.PreviousOpponent = $nextReadings
    while ($s.History.Count -gt 80) { $s.History.RemoveAt(0) }
}

function Get-AuctionSessionAnalysis {
    param($Frame)
    $s = $script:auctionSession
    $facts = @($s.Facts.GetEnumerator() | Where-Object { -not $s.Warnings.ContainsKey($_.Key) } | Sort-Object Key | ForEach-Object Value)
    $board = @($s.Board.Values | Sort-Object Row,Column)
    $keyFacts = ($facts | ForEach-Object { "$(Get-AuctionSessionFactId $_)=$($_.Raw)/$($_.Source)" }) -join ';'
    $keyBoard = ($board | ForEach-Object { @($_.Id,$_.Kind,$_.Quality,$_.Category,$_.Width,$_.Height) -join '/' }) -join ';'
    $fields = $s.StaticFields + $s.ReferenceFields
    $keyFields = ($fields.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';'
    $floor = $s.ReferenceFloor
    $signature = "$keyFields|$keyFacts|$keyBoard|$($Frame.Room)|$floor"
    if ($s.FusionKey -eq $signature) { return $s.LastRoll }
    $layout = Get-AuctionBoardPackingResult -Items $board -Facts $facts -Fields $fields -BoardCatalog $s.BoardCatalog -AssumeTailOnly $true
    $evidence = @{ Fields=$fields; Facts=$facts; Catalog=$s.Catalog; IncludeScenarioInputs=$true
        MinimumValue=[int][math]::Min([decimal][int]::MaxValue,[decimal]$floor) }
    $fusion = Get-AuctionFusedEvidence @evidence -BoardItems $board -Packing $layout
    $notes = @($s.Warnings.Values)
    if ($board.Count -gt 0 -and @($fusion.Warnings | Where-Object { $_ }).Count -gt 0) {
        $geometryNotes = @($fusion.Warnings)
        # A bad icon or outline need not invalidate the observed position.
        # With a packed prefix, the last occupied cell still sets a lower bound.
        $positions = @(foreach ($item in $board) {
            if ($item.Kind -in '有','空') { $item; continue }
            [pscustomobject]@{ Id=$item.Id; Row=$item.Row; Column=$item.Column; Kind='有' }
        })
        $prefix = Get-AuctionBoardPackingResult -Items $positions -Facts $facts -Fields $fields -BoardCatalog $s.BoardCatalog -AssumeTailOnly $true
        $retry = if ($prefix.Bounds) { Get-AuctionFusedEvidence @evidence -BoardItems $positions -Packing $prefix }
        if ($retry -and -not $retry.Warnings.Count) {
            $fusion = $retry
            $notes += '轮廓或图标待复核，仍按已确认的格位和数值线索计算。'
            $notes += $geometryNotes
        } else {
            $factsOnly = Get-AuctionFusedEvidence @evidence -BoardItems @()
            if (@($factsOnly.Warnings | Where-Object { $_ }).Count -eq 0) {
                $fusion = $factsOnly
                $notes += '棋盘识别与已读线索未能同时成立，本次估值暂用数值线索。'
                $notes += $geometryNotes
            }
        }
    }
    if ($null -ne $floor) {
        if ($null -eq $fusion -or @($fusion.Warnings | Where-Object { $_ }).Count -gt 0 -or
            ($null -ne $fusion.High -and $fusion.High -lt $floor)) {
            if ($fusion) {
                $notes += '当前识别约束待复核，暂保留游戏参考下限。'
                if ($null -ne $fusion.High -and $fusion.High -lt $floor) {
                    $notes += '识别约束的最高值 {0:N0} 低于本局确认的游戏参考下限 {1:N0}。' -f $fusion.High,$floor
                }
                $notes += @($fusion.Warnings)
            }
            $fusion=[pscustomobject]@{ Low=$floor; High=$null; Warnings=@(); Summary=@(); ScenarioInputs=$null }
        } else {
            $fusion.Low=[math]::Max([decimal]$fusion.Low,$floor)
        }
    }
    $seedKey="$keyFacts|$keyBoard|$($Frame.Room)"
    $distribution = Get-AuctionValuationScenarios -Fusion $fusion -Fields $fields -Catalog $s.Catalog -Room $Frame.Room -Seed $seedKey.GetHashCode()
    $knownClues = @{}
    foreach ($fact in $facts) { $knownClues[(Get-AuctionSessionFactId $fact)]=$fact.Raw }
    if ($fusion.Warnings.Count -eq 0 -and $fusion.ScenarioInputs) {
        foreach ($scope in $fusion.ScenarioInputs.ScopeIndexes.Keys) {
            $rule=$fusion.ScenarioInputs.ScopeQuestions[$fusion.ScenarioInputs.ScopeIndexes[$scope]]
            $result=$fusion.ScopeResults[$scope]
            $id=if ($scope -eq 'All') { 'All|' } else { $scope -replace ':','|' }
            if ($rule.Count -ge 0) { $knownClues["$id|Count"]=[string]$rule.Count }
            elseif ($result.Counts.Count -eq 1) { $knownClues["$id|Count"]=[string]($result.Counts[0]) }
            if ($rule.Cells -ge 0) { $knownClues["$id|Tiles"]=[string]$rule.Cells }
            elseif ($result.Tiles.Count -eq 1) { $knownClues["$id|Tiles"]=[string]($result.Tiles[0]) }
            if ($result -and $result.Low -eq $result.High) { $knownClues["$id|Value"]=[string]$result.Low }
            $quantity=ConvertFrom-AuctionAmount ([string]$knownClues["$id|Count"])
            if ($quantity -and $quantity.Value -eq 0) {
                $knownClues["$id|Tiles"]='0'
                $knownClues["$id|Value"]='0'
            }
            $value=ConvertFrom-AuctionAmount ([string]$knownClues["$id|Value"])
            if ($value -and -not $value.Abbreviated) {
                $area=ConvertFrom-AuctionAmount ([string]$knownClues["$id|Tiles"])
                if ($quantity -and -not $quantity.Abbreviated -and $quantity.Value -gt 0 -and -not $knownClues.ContainsKey("$id|ItemMean")) {
                    $knownClues["$id|ItemMean"]=[string]($value.Value/$quantity.Value)
                }
                if ($area -and -not $area.Abbreviated -and $area.Value -gt 0 -and -not $knownClues.ContainsKey("$id|TileMean")) {
                    $knownClues["$id|TileMean"]=[string]($value.Value/$area.Value)
                }
            }
        }
    }
    $s.LastRoll = [pscustomobject]@{
        Fusion=$fusion; Distribution=$distribution; Facts=$facts; Board=$board; KnownClues=$knownClues
        EvidenceWarnings=$notes
    }
    $s.FusionKey=$signature
    $s.LastRoll
}

function ConvertTo-AuctionAdvisorSnapshot {
    param($Frame)
    $s = $script:auctionSession
    if ($null -eq $Frame) { return }
    if ($Frame.CaptureStatus -ne 'ready') {
        return [pscustomobject]@{ Frame=$Frame; Plan=$null; Estimate=$null; Facts=@(); Board=@(); Trace=@(); Stats=(Get-AuctionStats -State $s.Statistics) }
    }
    if ($Frame.WindowToken -and $s.WindowToken -and $s.WindowToken -ne $Frame.WindowToken) {
        Clear-AuctionAdvisorRound
        $s.Agent=$null; $s.Room=''; $s.Stage='unknown'
    }
    if ($Frame.WindowToken) { $s.WindowToken=$Frame.WindowToken }
    $hasRoundHeader = [string]$Frame.Round -match '^(?:[1-4]|第[1-4一二三四]回合)$'
    $hasTime=[string]$Frame.Fields.Countdown -match '^\d{1,2}$'
    $countdown=if ($hasTime) { [int]$Frame.Fields.Countdown }
    $settlementReading = $Frame.Stage -eq 'settled' -or $Frame.Phase -eq 'settled' -or
        $Frame.PhaseSource -eq 'settlement' -or $Frame.SettlementReady -eq $true -or
        $Frame.Fields.SettlementReady -eq $true -or $null -ne $Frame.Fields.LotValue
    $newRound = -not $settlementReading -and (
        ($s.Stage -in 'auction','settled' -and $Frame.Stage -eq 'clues' -and $hasRoundHeader) -or
        ($s.Stage -eq 'settled' -and $Frame.Stage -eq 'auction' -and $Frame.Phase -in 'auction','final' -and $countdown -gt 0) -or
        ($s.Stage -in 'clues','auction','settled' -and $Frame.Phase -in 'selection','agent-selection','lobby','room')
    )
    if ($newRound) {
        Clear-AuctionAdvisorRound
        $s.Agent=$null
    }
    $sameRound=$hasRoundHeader -and $Frame.Round -eq $s.Round
    $now=[datetime]::UtcNow
    $recentHud=$s.LastHudAt -and ($now-$s.LastHudAt).TotalSeconds -le 8
    if ($Frame.Round) { $s.Round=$Frame.Round }
    elseif ($Frame.Stage -in 'clues','auction','settled' -and $s.Round) { $Frame.Round=$s.Round }
    if ($Frame.Phase -in 'purchase','public','rare','early','auction','settled') {
        $s.VerifiedPhase=$Frame.Phase
        $s.BannerPending=$Frame.PhaseSource -eq 'transition-banner'
        $s.LastHudAt=$now
    } elseif ($Frame.Phase -eq 'transition') {
        $s.VerifiedPhase=''
        $s.BannerPending=$false
    } elseif ($Frame.Phase -eq 'clue-pending' -and $Frame.EvidencePanel -and $sameRound -and $hasTime -and $recentHud -and
        ($s.BannerPending -or ($null -ne $s.LastCountdown -and $countdown -le $s.LastCountdown)) -and
        $s.VerifiedPhase -in 'purchase','public','rare','early') {
        $Frame.Phase=$s.VerifiedPhase
        $Frame.PhaseSource='recent-header'
        $s.BannerPending=$false
        $s.LastHudAt=$now
    } elseif ($Frame.EvidencePanel -and -not $hasRoundHeader -and $s.VerifiedPhase -eq 'auction' -and -not $newRound) {
        $Frame.Phase='auction'
        $Frame.Stage='auction'
    } elseif ($Frame.Phase -eq 'clue-pending' -and (-not $sameRound -or $hasTime -or -not $recentHud)) {
        $s.VerifiedPhase=''
        $s.BannerPending=$false
    }
    if ($hasTime) { $s.LastCountdown=$countdown }
    if ($Frame.Agent -and $Frame.Agent.Name) { $s.Agent=$Frame.Agent }
    if ($Frame.Room) { $s.Room=$Frame.Room }
    $Frame | Add-Member -Force -NotePropertyName Agent -NotePropertyValue $s.Agent
    $Frame | Add-Member -Force -NotePropertyName Room -NotePropertyValue $s.Room
    $finalAuction = $Frame.Stage -eq 'auction' -and $Frame.Phase -in 'auction','final'
    if ($settlementReading -or ($finalAuction -and ($Frame.Expired -eq $true -or ($hasTime -and $countdown -eq 0)))) {
        $s.ForecastClosed = $true
    }
    if (-not $settlementReading -and $Frame.Stage -in 'clues','auction') { Add-AuctionSessionEvidence $Frame }
    if (-not $settlementReading) {
        Update-AuctionSessionPrices $Frame
        Update-AuctionBidHistory $Frame
    }
    $beforeHammer=$Frame.Stage -eq 'clues' -or ($Frame.Stage -eq 'auction' -and $hasTime -and $countdown -gt 0)
    if (-not $settlementReading -and $beforeHammer -and [string]$Frame.Fields.Cost -match '^\d+$') {
        $s.OwnCost=[long]$Frame.Fields.Cost
    }
    $statsArgs=@{State=$s.Statistics;Frame=$Frame;MatchId=$s.Serial;Room=$s.Room;Forecast=$s.Forecast}
    if ($null -ne $s.OwnCost) { $statsArgs.OwnCost=$s.OwnCost }
    [void](Update-AuctionStats @statsArgs)
    if ($Frame.Stage -ne 'unknown' -or $newRound) { $s.Stage=$Frame.Stage }
    $analyzed = Get-AuctionSessionAnalysis $Frame
    $distribution = $analyzed.Distribution
    $Frame | Add-Member -Force -NotePropertyName ScenarioMethod -NotePropertyValue $distribution.Method
    $Frame | Add-Member -Force -NotePropertyName CompatibleSamples -NotePropertyValue $distribution.CompatibleSamples
    $Frame | Add-Member -Force -NotePropertyName KnownClues -NotePropertyValue $analyzed.KnownClues
    $awaitingFloor = $Frame.PendingReferenceFloor -gt $analyzed.Fusion.Low
    $estimate = $null
    if ($awaitingFloor) {
        $action = New-AuctionOutcomeAction -Id 'wait' -Name '正在核对游戏参考下限' -Conditions '等待下一帧确认读数后刷新估值和出价建议。'
        $plan = [pscustomobject]@{Actions=@($action); Recommended=$action; Notes=@()}
    } else {
        $estimate = $distribution.Summary
        if ($finalAuction -and -not $s.ForecastClosed -and $countdown -gt 0 -and $estimate) {
            $low = ConvertTo-AuctionStatsNumber $estimate.Low
            $median = ConvertTo-AuctionStatsNumber $estimate.Median
            $high = ConvertTo-AuctionStatsNumber $estimate.High
            if ($null -ne $low -and $null -ne $median -and $null -ne $high -and $low -le $median -and $median -le $high) {
                $s.Forecast=[pscustomobject]@{
                    Low=$low; Median=$median; High=$high; Method=$distribution.Method
                    CompatibleSamples=$distribution.CompatibleSamples
                }
            }
        }
        $scenarios = if ($Frame.Stage -eq 'clues' -and $distribution.CompatibleSamples -ge 18) { @($distribution.JointScenarios) } else { @($distribution.Scenarios) }
        $plan = Get-AuctionOutcomePlan -Frame $Frame -Fusion $analyzed.Fusion -Scenarios @($scenarios) -BidHistory $s.History.ToArray()
        if ($Frame.EvidencePanel -and $plan.Recommended) {
            $plan.Recommended.Name='汇总已显示线索'
            $plan.Recommended.Conditions='记录或表格的读数会留在本局。关闭游戏线索面板后继续比较可操作选项。'
        }
    }
    $trace = if ($awaitingFloor) { @('正在核对新的游戏参考下限。') }
        else { @($analyzed.EvidenceWarnings) + @($analyzed.Fusion.Warnings) + @($analyzed.Fusion.Summary) }
    $Frame | Add-Member -Force -NotePropertyName EstimateLow -NotePropertyValue $estimate.Low
    $Frame | Add-Member -Force -NotePropertyName EstimateHigh -NotePropertyValue $estimate.High
    $reminder = Get-AuctionEvidenceReminder -State $s.ReminderState -Frame $Frame
    [pscustomobject]@{
        Frame=$Frame; Plan=$plan; Estimate=$estimate; Method=$distribution.Method; AwaitingFloor=$awaitingFloor
        NumSamples=$distribution.Scenarios.Count; NumCompatible=$distribution.CompatibleSamples
        BoundLow=$(if (-not $awaitingFloor) { $analyzed.Fusion.Low }); BoundHigh=$(if (-not $awaitingFloor) { $analyzed.Fusion.High })
        ReferenceFloor=$s.ReferenceFloor
        Quantities=$(if (-not $awaitingFloor) { $analyzed.Fusion.Quantities })
        Facts=$analyzed.Facts; Board=$analyzed.Board; Trace=$trace; Reminder=$reminder
        RoomPrior=$distribution.RoomPrior; RaritySummary=$distribution.RaritySummary; Stats=(Get-AuctionStats -State $s.Statistics)
    }
}

function Read-AuctionAdvisorSnapshot {
    param([IntPtr]$OverlayWindow=[IntPtr]::Zero,[string]$ReplayFile)
    $s = $script:auctionSession
    if ($ReplayFile) {
        $image = [Drawing.Bitmap]::new($ReplayFile)
        try { $frame = Read-AuctionGameBitmap -Bitmap $image -Engine $s.Engine -DigitsEngine $s.DigitsEngine }
        finally { $image.Dispose() }
    } else {
        $arguments = @{ Engine=$s.Engine; DigitsEngine=$s.DigitsEngine }
        if ((Get-Command Read-AuctionGameFrame).Parameters.ContainsKey('OverlayWindow')) { $arguments.OverlayWindow=$OverlayWindow }
        $frame = Read-AuctionGameFrame @arguments
    }
    ConvertTo-AuctionAdvisorSnapshot -Frame $frame
}
