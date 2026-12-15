function ConvertTo-AuctionStatsNumber {
    param($Value, [switch]$Signed)
    if ($null -eq $Value -or $Value -is [bool]) { return }
    $text = ([string]$Value).Normalize([Text.NormalizationForm]::FormKC).Trim() -replace '^[−–—﹣]','-'
    if ($text -notmatch '^(?<sign>[+-])?\s*(?<digits>\d{1,3}(?:\s*[,，.]\s*\d{3})+|\d{1,12})$') { return }
    if (-not $Signed -and $Matches.sign -eq '-') { return }
    $number = [long]($Matches.digits -replace '[^0-9]','')
    if ($number -gt 999999999999) { return }
    if ($Matches.sign -eq '-') { -$number } else { $number }
}

function New-AuctionStats {
    [pscustomobject]@{
        Records=[Collections.Specialized.OrderedDictionary]::new()
        Pending=$null
        IgnoredMatchId=''
        StartedAt=[datetime]::Now
    }
}

function Reset-AuctionStats {
    param([Parameter(Mandatory)]$State, [AllowEmptyString()][string]$MatchId='')
    $State.Records.Clear()
    $State.Pending = $null
    $State.IgnoredMatchId = $MatchId
    $State.StartedAt = [datetime]::Now
}

function Set-AuctionStatsForecastResult {
    param($Record)
    if ($null -eq $Record.Forecast -or $null -eq $Record.LotValue) { return }
    $forecast = $Record.Forecast
    $actual = $Record.LotValue
    $Record.ForecastError = [math]::Abs($forecast.Median - $actual)
    $Record.ForecastRelativeError = if ($actual -gt 0) { [decimal]$Record.ForecastError / $actual }
    $Record.ForecastCovered = $actual -ge $forecast.Low -and $actual -le $forecast.High
}

function Update-AuctionStats {
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)]$Frame,
        [Parameter(Mandatory)][AllowEmptyString()][string]$MatchId, $OwnCost, [AllowEmptyString()][string]$Room='', $Forecast)
    if (-not $MatchId -or $MatchId -eq $State.IgnoredMatchId) { return }
    if ($Frame.Stage -ne 'settled' -and $Frame.Phase -ne 'settled') { $State.Pending = $null; return }
    $fields = $Frame.Fields
    if ($null -eq $fields) { return }
    $ready = $Frame.SettlementReady
    if ($null -eq $ready) { $ready = $fields.SettlementReady }
    if ($null -ne $ready -and $ready -ne $true) { $State.Pending = $null; return }
    $winner = $Frame.IsWinner
    if ($winner -isnot [bool]) { $winner = $fields.IsWinner }
    if ($winner -isnot [bool]) { $winner = $null }
    $lotValue = ConvertTo-AuctionStatsNumber $fields.LotValue
    $winnerCost = ConvertTo-AuctionStatsNumber $fields.WinnerCost
    $ownNet = ConvertTo-AuctionStatsNumber $fields.OwnNet -Signed
    $verifiedCost = ConvertTo-AuctionStatsNumber $fields.OwnSettlementCost
    if ($null -eq $ownNet) { $ownNet = ConvertTo-AuctionStatsNumber $Frame.OwnNet -Signed }
    if ($null -eq $verifiedCost) { $verifiedCost = ConvertTo-AuctionStatsNumber $Frame.OwnSettlementCost }
    if ($winner -eq $true) {
        if ($null -eq $verifiedCost) { $verifiedCost = $winnerCost }
        if ($null -ne $lotValue -and $null -ne $verifiedCost) {
            $calculated = $lotValue - $verifiedCost
            if ($null -eq $ownNet) { $ownNet = $calculated }
            elseif ($ownNet -ne $calculated) { $ownNet = $null }
        }
    } elseif ($winner -eq $false) {
        if ($null -eq $verifiedCost) { $verifiedCost = ConvertTo-AuctionStatsNumber $OwnCost }
        if ($null -ne $ownNet -and $null -ne $verifiedCost -and $ownNet -lt -$verifiedCost) { $verifiedCost = $null }
    } else {
        $ownNet = $null
        $verifiedCost = $null
    }
    # Older callers can supply complete explicit data without the pixel-level ready flag.
    if ($null -eq $ready -and ($null -eq $winner -or $null -eq $ownNet)) { return }
    if (-not $Room) { $Room = [string]$Frame.Room }
    $roomName = switch -Regex ($Room.Trim()) {
        '^(大众场|大眾場)$' { '大众场'; break }
        '^(新贵场|新貴場)$' { '新贵场'; break }
        '^富豪[场場]$' { '富豪场'; break }
        default { '场次未识别' }
    }
    $signature = "$MatchId|$roomName|$winner|$lotValue|$winnerCost|$ownNet|$verifiedCost"
    if ($null -eq $State.Pending -or $State.Pending.Signature -ne $signature) {
        $State.Pending = [pscustomobject]@{ Signature=$signature; Forecast=$Forecast }
        return
    }
    if ($State.Records.Contains($MatchId)) {
        $record = $State.Records[$MatchId]
        if ($record.Room -eq '场次未识别') { $record.Room = $roomName }
        if ($null -eq $record.IsWinner) { $record.IsWinner = $winner }
        if ($null -eq $record.LotValue -and $null -ne $lotValue) {
            $record.LotValue = $lotValue
            Set-AuctionStatsForecastResult -Record $record
        }
        if ($null -eq $record.WinnerCost) { $record.WinnerCost = $winnerCost }
        if ($null -eq $record.Net) { $record.Net = $ownNet }
        if ($null -eq $record.Cost -and ($null -eq $record.Net -or $record.Net -eq $ownNet)) { $record.Cost = $verifiedCost }
        return
    }
    $record = [pscustomobject]@{
        MatchId=$MatchId; Room=$roomName; IsWinner=$winner; Net=$ownNet; Cost=$verifiedCost
        LotValue=$lotValue; WinnerCost=$winnerCost; RecordedAt=[datetime]::Now
        Forecast=$State.Pending.Forecast; ForecastError=$null; ForecastRelativeError=$null; ForecastCovered=$null
    }
    Set-AuctionStatsForecastResult -Record $record
    $State.Records.Add($MatchId,$record)
    $record
}

function Measure-AuctionStatsRecords {
    param([object[]]$Records)
    $wins=0; $losses=0; $profitable=0; $flat=0; $unprofitable=0; $rateMatches=0
    $net=[decimal]0; $rateNet=[decimal]0; $cost=[decimal]0
    $forecastMatches=0; $forecastHits=0
    $relativeErrors=[Collections.Generic.List[decimal]]::new()
    foreach ($record in $Records) {
        if ($null -ne $record.ForecastCovered) {
            $forecastMatches++
            if ($record.ForecastCovered) { $forecastHits++ }
            if ($null -ne $record.ForecastRelativeError) { $relativeErrors.Add($record.ForecastRelativeError) }
        }
        if ($record.IsWinner -eq $true) { $wins++ }
        elseif ($record.IsWinner -eq $false) { $losses++ }
        if ($null -eq $record.Net) { continue }
        $net += $record.Net
        if ($record.Net -gt 0) { $profitable++ }
        elseif ($record.Net -eq 0) { $flat++ }
        else { $unprofitable++ }
        if ($null -eq $record.Cost) { continue }
        $rateMatches++
        $rateNet += $record.Net
        $cost += $record.Cost
    }
    $known=$profitable+$flat+$unprofitable
    $rate=if ($cost -gt 0) { $rateNet/$cost }
    $forecastMedianRelativeError=$null
    if ($relativeErrors.Count -gt 0) {
        $relativeErrors.Sort()
        $lowerMiddle=[int][math]::Floor(($relativeErrors.Count-1)/2)
        $upperMiddle=[int][math]::Floor($relativeErrors.Count/2)
        $forecastMedianRelativeError=($relativeErrors[$lowerMiddle]+$relativeErrors[$upperMiddle])/2
    }
    [pscustomobject]@{
        ForecastMatches=$forecastMatches; ForecastHits=$forecastHits; ForecastMedianRelativeError=$forecastMedianRelativeError
        Matches=$Records.Count; Wins=$wins; Losses=$losses; UnknownCount=$Records.Count-$known; KnownMatches=$known
        Profitable=$profitable; Flat=$flat; Unprofitable=$unprofitable; Net=$net; Cost=$cost; RateNet=$rateNet
        Rate=$rate; RatePercent=$(if ($null -ne $rate) { 100*$rate }); RateMatches=$rateMatches
        ProfitRate=$(if ($known -gt 0) { $profitable/[decimal]$known })
        ProfitRatePercent=$(if ($known -gt 0) { 100*$profitable/[decimal]$known })
        WinRate=$(if ($wins+$losses -gt 0) { $wins/[decimal]($wins+$losses) })
    }
}

function Get-AuctionStats {
    param([Parameter(Mandatory)]$State)
    $records=@($State.Records.Values)
    $totals=Measure-AuctionStatsRecords -Records $records
    $rooms=[ordered]@{}
    foreach ($name in '大众场','新贵场','富豪场','场次未识别') {
        $rooms[$name]=Measure-AuctionStatsRecords -Records @($records | Where-Object Room -eq $name)
    }
    $totals | Add-Member -NotePropertyMembers @{ Rooms=$rooms; Records=$records; StartedAt=$State.StartedAt } -PassThru
}

function Get-AuctionSettlementColorCounts {
    param($Bitmap, [Drawing.Rectangle]$Area)
    $green=0; $red=0; $bright=0; $gold=0; $badgeRed=0
    for ($y=$Area.Top; $y -lt $Area.Bottom; $y+=2) {
        for ($x=$Area.Left; $x -lt $Area.Right; $x+=2) {
            $p=$Bitmap.GetPixel($x,$y)
            if ($p.G -ge 72 -and $p.G-$p.R -ge 23 -and $p.G-$p.B -ge 20) { $green++ }
            if ($p.R -ge 92 -and $p.R-$p.G -ge 30 -and $p.R-$p.B -ge 26) { $red++ }
            if ($p.R -ge 135 -and $p.GetSaturation() -ge 0.62 -and ($p.GetHue() -le 24 -or $p.GetHue() -ge 350)) { $badgeRed++ }
            if ($p.R -ge 100 -and $p.G -ge 100 -and $p.B -ge 100) { $bright++ }
            if ($p.R -ge 160 -and $p.G -ge 110 -and $p.R-$p.B -ge 42 -and $p.G-$p.B -ge 24) { $gold++ }
        }
    }
    [pscustomobject]@{ Green=$green; Red=$red; Bright=$bright; Gold=$gold; BadgeRed=$badgeRed }
}

function Read-AuctionSettlementNumber {
    param($Bitmap, $Engine, [Drawing.Rectangle]$Area, [ValidateSet('red','green','neutral')][string]$SignColor)
    $cut = $Bitmap.Clone($Area,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $reader = Read-AuctionBitmapText -Bitmap $cut -Engine $Engine -Scale 4
        $raw = ($reader.Lines.Text -join '').Trim()
        $value = ConvertTo-AuctionStatsNumber $raw -Signed
        if ($null -eq $value) {
            for ($y=0; $y -lt $cut.Height; $y++) {
                for ($x=0; $x -lt $cut.Width; $x++) {
                    $p=$cut.GetPixel($x,$y)
                    $ink = switch ($SignColor) {
                        red { $p.R -ge 92 -and $p.R-$p.G -ge 30 -and $p.R-$p.B -ge 26 }
                        green { $p.G -ge 72 -and $p.G-$p.R -ge 23 -and $p.G-$p.B -ge 20 }
                        neutral { $p.R -ge 100 -and $p.G -ge 100 -and $p.B -ge 100 }
                    }
                    $cut.SetPixel($x,$y,$(if ($ink) { [Drawing.Color]::Black } else { [Drawing.Color]::White }))
                }
            }
            $reader = Read-AuctionBitmapText -Bitmap $cut -Engine $Engine -Scale 4
            $raw = ($reader.Lines.Text -join '').Trim()
            $value = ConvertTo-AuctionStatsNumber $raw -Signed
        }
        if ($null -eq $value) { return }
        if ($value -eq 0) { return [long]0 }
        if ($SignColor -eq 'neutral') { return }
        if ($SignColor -eq 'red') {
            if ($raw -match '^\+') { return }
            return -[math]::Abs($value)
        }
        if ($value -gt 0) { return $value }
    } finally { $cut.Dispose() }
}

function Read-AuctionOwnSettlement {
    param([Parameter(Mandatory)]$Bitmap, [Parameter(Mandatory)]$Engine, $DigitsEngine,
        [Parameter(Mandatory)][hashtable]$Fields)
    $amountEngine=if ($DigitsEngine) { $DigitsEngine } else { $Engine }
    $wing = Get-AuctionLiveSourceRectangle $Bitmap 498 98 284 7
    $title = Get-AuctionLiveSourceRectangle $Bitmap 550 108 180 37
    $edgeColor=Get-AuctionSettlementColorCounts $Bitmap $wing
    $titleColor=Get-AuctionSettlementColorCounts $Bitmap $title
    $winner=$null
    if ($titleColor.Bright+$titleColor.Gold -gt 85) {
        if ($edgeColor.Gold -gt 45 -and $titleColor.Gold -gt 45) { $winner=$true }
        elseif ($edgeColor.Bright -gt 45 -and $edgeColor.Gold -lt 7 -and $titleColor.Gold -lt 12) { $winner=$false }
    }
    $filled=[Collections.Generic.List[object]]::new()
    $ownMarker=[Collections.Generic.List[object]]::new()
    foreach ($index in 0..2) {
        $area=Get-AuctionLiveSourceRectangle $Bitmap (285+90*$index) 507 86 22
        $color=Get-AuctionSettlementColorCounts $Bitmap $area
        $sign=if ($color.Red -ge 12 -and $color.Red -gt 2*$color.Green) { 'red' }
            elseif ($color.Green -ge 12 -and $color.Green -gt 2*$color.Red) { 'green' }
            elseif ($color.Bright -ge 6) { 'neutral' }
        if ($sign) { $filled.Add([pscustomobject]@{ Index=$index; Sign=$sign; Area=$area }) }
        if ($winner -eq $false) {
            $tag=Get-AuctionLiveSourceRectangle $Bitmap (296+90*$index) 429 19 22
            $tagColor=Get-AuctionSettlementColorCounts $Bitmap $tag
            if ($tagColor.BadgeRed -ge 10 -and $tagColor.Bright -ge 8) {
                $seat=Get-AuctionLiveSourceRectangle $Bitmap (297+90*$index) 485 59 18
                if ((Get-AuctionSettlementColorCounts $Bitmap $seat).BadgeRed -ge 40) { $ownMarker.Add($index) }
            }
        }
    }
    $ready=$null -ne $winner -and $filled.Count -ge 2
    $ownNet=$null
    $ownCost=$null
    if ($ready -and $winner -eq $true) {
        $netArea=Get-AuctionLiveSourceRectangle $Bitmap 355 386 130 24
        $netColor=Get-AuctionSettlementColorCounts $Bitmap $netArea
        $netSign=if ($netColor.Red -ge 12 -and $netColor.Red -gt $netColor.Green) { 'red' }
            elseif ($netColor.Green -ge 12) { 'green' } else { 'neutral' }
        $ownNet=Read-AuctionSettlementNumber $Bitmap $amountEngine $netArea $netSign
        $lot=ConvertTo-AuctionStatsNumber $Fields.LotValue
        $ownCost=ConvertTo-AuctionStatsNumber $Fields.WinnerCost
        if ($null -ne $lot -and $null -ne $ownCost) {
            $difference=$lot-$ownCost
            if ($null -eq $ownNet) { $ownNet=$difference }
            elseif ($ownNet -ne $difference) { $ready=$false; $ownNet=$null; $ownCost=$null }
        }
    } elseif ($ready -and $winner -eq $false -and $ownMarker.Count -eq 1) {
        $ownRow = $filled | Where-Object Index -eq $ownMarker[0] | Select-Object -First 1
        if ($ownRow) { $ownNet=Read-AuctionSettlementNumber $Bitmap $amountEngine $ownRow.Area $ownRow.Sign }
    }
    if ($null -ne $winner) { $Fields.IsWinner=$winner }
    $Fields.SettlementReady=$ready
    if ($null -ne $ownNet) { $Fields.OwnNet=$ownNet }
    if ($null -ne $ownCost) { $Fields.OwnSettlementCost=$ownCost }
    [pscustomobject]@{
        IsWinner=$winner; OwnNet=$ownNet; OwnSettlementCost=$ownCost; SettlementReady=$ready
        Trace="win=$winner ready=$ready rows=$($filled.Count) own markers=$($ownMarker.Count) net=$ownNet"
    }
}
