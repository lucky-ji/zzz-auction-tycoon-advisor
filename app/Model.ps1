$script:AuctionAmountPattern = '(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,6})?[万萬亿億KkMm]?'

function ConvertFrom-AuctionAmount {
    param([AllowEmptyString()][string]$Text)
    $valueText = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim()
    $valueText = $valueText -replace '，', ',' -replace '\s*([,\.])\s*', '$1' -replace '\s+([万萬亿億KkMm])$', '$1'
    if ($valueText -notmatch ('^(' + $script:AuctionAmountPattern + ')$')) { return $null }
    $scale = 1
    if ($valueText -match '[万萬]$') { $scale = 10000 }
    if ($valueText -match '[亿億]$') { $scale = 100000000 }
    if ($valueText -match 'K$') { $scale = 1000 }
    if ($valueText -match 'M$') { $scale = 1000000 }
    $digits = $valueText -replace '[,万萬亿億KkMm]', ''
    $precision = if ($digits.Contains('.')) { $digits.Length - $digits.IndexOf('.') - 1 } else { 0 }
    try {
        $value = [decimal]::Parse($digits, [Globalization.CultureInfo]::InvariantCulture) * $scale
        if ($value -gt 999999999999) { return $null }
        [pscustomobject]@{ Value = $value; Unit = [decimal]$scale / [decimal][math]::Pow(10, $precision); Abbreviated = $scale -gt 1 }
    } catch [OverflowException] { return $null }
}

function Get-AuctionMeanTolerance {
    param($Amount)
    # Records and revealed cards omit trailing zeroes. Leave a full last
    # digit for abbreviated table values, which may have been truncated.
    if ($Amount.Abbreviated) { return $Amount.Unit }
    [math]::Min([decimal]0.01, [decimal]$Amount.Unit) / 2
}

function Read-AuctionScreenFields {
    param([AllowEmptyString()][string]$Text)
    $lines = @($Text.Normalize([Text.NormalizationForm]::FormKC) -split '\r?\n' | ForEach-Object {
        $_ -replace '[\p{Zs}\t]', '' -replace '，', ',' -replace '。(?=\d)', '.'
    })
    $all = $lines -join "`n"
    $amount = $script:AuctionAmountPattern + '(?![\d,.万萬亿億KkMm])'
    $fields = @{}
    $labels = @{
        ReferenceLow = '最低参考估值|最低參考估值|参考估值下限|參考估值下限'
        ReferenceHigh = '最高参考估值|最高參考估值|参考估值上限|參考估值上限'
        CurrentBid = '当前最高(?:报价|出价)|當前最高(?:報價|出價)|最高(?:报价|出价)|最高(?:報價|出價)'
        NextBid = '最低(?:有效)?(?:出价|报价)|最低(?:出價|報價)|下次出价'
        StartBid = '起拍价|起拍價'
        Increment = '最低加价(?:额|幅度)?|最小加价(?:额|幅度)?|最低加價'
        Balance = '可用余额|可用餘額|可用竞拍硬币'
        Attempts = '可出[价價]次[数數]|(?:剩余|剩餘)(?:出[价價])?次[数數]|(?:出[价價])?(?:剩余|剩餘)(?=\d+次)'
        ItemCount = '(?:盲盒|盒玩)(?:内|內|中)?(?:共有|共包含|总件数|藏品总数|藏品数量)|(?:全部|所有|本场|本箱)藏品(?:的)?(?:总件数|总数量|总数|数量)'
        TileCount = '(?:全部|所有|本场|本箱|盲盒内)(?:物品|藏品)(?:的)?(?:(?:总共|共|合计)?(?:占用|占据|占)(?:了)?|总占格(?:数)?|总占用格数)'
        ItemMean = '(?:(?:盲盒(?:内|中)?|本场|本箱)(?:全部|所有)?(?:物品|藏品)(?:的)?(?:平均(?:单件)?价值|单件平均价值|平均单价)|(?:全部|所有)(?:物品|藏品)的平均单件价值(?=为|為))'
        TileMean = '(?:全部|所有|本场|本箱)(?:物品|藏品)(?:的|,其)?(?:(?:每格|占格|每占用一格)(?:的)?(?:平均价值|平均估值|均价)|平均(?:单格|每格)(?:价值|估值|单价))|(?:全部|所有)(?:已占用|占用)格(?:子)?(?:的)?平均价值'
        SpentShown = '本局投入'
        LotValue = '盲盒(?:总)?价值|盒玩價值|盲盒实际价值'
        WinnerCost = '获拍者花费|得標者花費'
        SalePrice = '最终成交价|成交价|成交價'
    }
    foreach ($key in $labels.Keys) {
        $found = @([regex]::Matches($all, '(?:' + $labels[$key] + ')(?:为|為|是|共)?[:=]?\n?(?<n>' + $amount + ')') |
            ForEach-Object { $_.Groups['n'].Value } | Select-Object -Unique)
        if ($found.Count -eq 1) { $fields[$key] = $found[0] }
    }
    foreach ($quality in 'C','B','A','S','Z') {
        $scope = "(?:所有|全部)${quality}(?:级|級)藏品(?:的)?总"
        $counts = @([regex]::Matches($all, $scope + '(?:件数|数量|数)[:为為=]?(?<n>\d{1,3})件') |
            ForEach-Object { $_.Groups['n'].Value } | Select-Object -Unique)
        $tiles = @([regex]::Matches($all, $scope + '占格数?[:为為=]?(?<n>\d{1,3})格') |
            ForEach-Object { $_.Groups['n'].Value } | Select-Object -Unique)
        if ($counts.Count -eq 1 -and [int]$counts[0] -le 120) { $fields["TierCount$quality"] = $counts[0] }
        if ($tiles.Count -eq 1 -and [int]$tiles[0] -le 120) { $fields["TierTiles$quality"] = $tiles[0] }
    }
    if (-not $fields.ContainsKey('CurrentBid') -and $all -match '暂无(?:人)?出价|暫無(?:人)?出價|无人出价|無人出價') {
        $fields.CurrentBid = '0'
    }
    $ranges = @([regex]::Matches($all, '(?<![最低高])(?:参考估值(?:区间)?|參考估值(?:區間)?|估值区间|估值區間)[:=]?\n?(?<low>' + $amount + ')\n?[~～—–至到-]\n?(?<high>' + $amount + ')') |
        ForEach-Object { $_.Groups['low'].Value + '|' + $_.Groups['high'].Value } | Select-Object -Unique)
    if ($ranges.Count -eq 1 -and -not $fields.ContainsKey('ReferenceLow') -and -not $fields.ContainsKey('ReferenceHigh')) {
        $fields.ReferenceLow, $fields.ReferenceHigh = $ranges[0] -split '\|'
    }
    $stage = 'unknown'
    if ($all -match '拍卖结算|拍賣結算|收支结果|收支結果|结算详情|競拍結果|竞拍结果|获拍者收益|得標者收益|BID(?:WON|LOST)|盲盒价值.{0,20}成交价' -or
        ($fields.ContainsKey('LotValue') -and ($fields.ContainsKey('SalePrice') -or $fields.ContainsKey('WinnerCost')))) {
        $stage = 'settled'
    } elseif ($all -match '最终拍卖|最終拍賣') {
        $stage = 'auction'
    } elseif ($all -match '线索拍卖|線索拍賣|(?:公共|共享)线索(?:公示)?|個人線索購買|个人线索购买|线索购买|線索購買|抢拍阶段') {
        $stage = 'clues'
    } elseif ($all -match '出价阶段|出價階段|确认出价|確認出價|最低出价|最低出價|已领先|已領先|请提高出价') {
        $stage = 'auction'
    } elseif ($all -match '已有线索|已有線索') {
        $stage = 'clues'
    }
    if ($stage -eq 'auction' -and $all -match '已领先|已領先') { $fields.OwnLeading = '1' }
    if ($stage -eq 'auction') {
        $countdown = [regex]::Match($all, '(?:最终拍卖|最終拍賣)\n?(?<n>\d{1,2})\n?(?:出价阶段|出價階段)')
        if ($countdown.Success) { $fields.Countdown = $countdown.Groups['n'].Value }
    }
    $room = [regex]::Match($all, '大众场|大眾場|新贵场|新貴場|富豪[场場]').Value
    $round = [regex]::Match($all, '第([1-4一二三四])(?:回合|轮|輪)').Value
    [pscustomobject]@{ Fields = $fields; Stage = $stage; Room = $room; Round = $round }
}

function Read-AuctionAmountRegion {
    param(
        [AllowEmptyString()][string]$Text,
        [ValidateSet('CurrentBid','NextBid','Increment','Balance')][string]$Field
    )
    $trimmed = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim()
    if ($trimmed -match '[\r\n]') { return $null }
    if ($Field -eq 'Increment') { $trimmed = $trimmed -replace '^\+\s*', '' }
    $parsed = ConvertFrom-AuctionAmount $trimmed
    if ($null -eq $parsed -or $parsed.Abbreviated -or $parsed.Value -ne [math]::Floor($parsed.Value)) { return $null }
    if ($Field -in 'NextBid','Increment' -and $parsed.Value -le 0) { return $null }
    $parsed.Value.ToString([Globalization.CultureInfo]::InvariantCulture)
}

function Get-AuctionCatalogEvidence {
    param([AllowEmptyString()][string]$Text, [object[]]$Catalog)
    $low = [decimal]0
    $high = [decimal]0
    $found = 0
    $summary = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($Text -split '\r?\n')) {
        $query = $line.Normalize([Text.NormalizationForm]::FormKC).Trim()
        if (-not $query) { continue }
        $matchesByName = @($Catalog | Where-Object {
            $name = $_.Name.Normalize([Text.NormalizationForm]::FormKC)
            $name -eq $query -or ($name -replace ' · (哲款|铃款)$', '') -eq $query
        })
        $matchesForLine = $matchesByName
        if ($matchesByName.Count -eq 0) {
            $filter = [regex]::Match($query, '^(?<quality>[ZSCBA])(?:级|級)?\s+(?:(?<category>\S+)\s+)?(?:(?<cells>\d{1,3})\s*格|(?<width>\d{1,2})\s*[x×*]\s*(?<height>\d{1,2}))$', 'IgnoreCase')
            if ($filter.Success) {
                $quality = $filter.Groups['quality'].Value
                $category = $filter.Groups['category'].Value
                $cells = [int]$filter.Groups['cells'].Value
                $width = [int]$filter.Groups['width'].Value
                $height = [int]$filter.Groups['height'].Value
                $matchesForLine = @($Catalog | Where-Object {
                    $_.Quality -eq $quality -and (-not $category -or $_.Category -eq $category) -and
                    (($_.Cells -eq $cells) -or ($_.Width -eq $width -and $_.Height -eq $height) -or
                        ($_.Width -eq $height -and $_.Height -eq $width))
                })
            }
        }
        if ($matchesForLine.Count -gt 0) {
            $prices = @($matchesForLine | ForEach-Object { [decimal]$_.Value } | Sort-Object -Unique)
            $low += $prices[0]
            $high += $prices[-1]
            $found++
            $summary.Add(('{0}  ·  {1} 个候选 / {2:N0}–{3:N0}' -f $query, $matchesForLine.Count, $prices[0], $prices[-1]))
        } else {
            $summary.Add("$query  ·  图鉴无匹配")
        }
    }
    [pscustomobject]@{ Low = $low; High = $high; Count = $found; Summary = $summary.ToArray() }
}

function Get-AuctionTierCatalog {
    param([object[]]$Catalog)
    $index = @{}
    foreach ($group in ($Catalog | Group-Object -Property Quality)) {
        $prices = @($group.Group | ForEach-Object { [decimal]$_.Value } | Sort-Object)
        $ratios = @($group.Group | ForEach-Object { [decimal]$_.Value / [int]$_.Cells } | Sort-Object)
        $maxCells = ($group.Group | ForEach-Object { [int]$_.Cells } | Measure-Object -Maximum).Maximum
        $index[$group.Name] = @{
            MinPrice = $prices[0]; MaxPrice = $prices[-1]; MinRatio = $ratios[0]; MaxRatio = $ratios[-1]; MaxCells = $maxCells
        }
    }
    return $index
}

function Get-AuctionTierEvidence {
    param([hashtable]$Values, [hashtable]$TierCatalog)
    $sumLow = [decimal]0
    $sumHigh = [decimal]0
    $knownItems = 0
    $knownTiles = 0
    $notes = [System.Collections.Generic.List[string]]::new()
    foreach ($quality in 'C','B','A','S','Z') {
        $profile = $TierCatalog[$quality]
        if (-not $profile) { continue }
        $count = $Values["TierCount$quality"].Value
        $tiles = $Values["TierTiles$quality"].Value
        if ($null -eq $count -and $null -eq $tiles) { continue }
        if (($null -ne $count -and $count -gt 120) -or ($null -ne $tiles -and $tiles -gt 120) -or
            ($null -ne $count -and $null -ne $tiles -and ($tiles -lt $count -or $tiles -gt $count * $profile.MaxCells))) {
            return [pscustomobject]@{ Warning = "${quality}级藏品件数与占格不符" }
        }
        $groupLow = [decimal]0
        $groupHigh = [decimal]::MaxValue
        if ($null -ne $count) {
            $groupLow = $count * $profile.MinPrice
            $groupHigh = $count * $profile.MaxPrice
            $knownItems += $count
        }
        if ($null -ne $tiles) {
            # Round outwards to cover decimal division at exact integer boundaries.
            $groupLow = [math]::Max($groupLow, [math]::Floor($tiles * $profile.MinRatio))
            $groupHigh = [math]::Min($groupHigh, [math]::Ceiling($tiles * $profile.MaxRatio))
            $knownTiles += $tiles
        }
        if ($groupLow -gt $groupHigh) { return [pscustomobject]@{ Warning = "${quality}级的图鉴价格与线索冲突" } }
        $sumLow += $groupLow
        $sumHigh += $groupHigh
        $quantity = @($(if ($null -ne $count) { "${count}件" }), $(if ($null -ne $tiles) { "${tiles}格" })) -join '/'
        $notes.Add("${quality}级 $quantity")
    }
    if ($notes.Count -eq 0) { return $null }
    $totalCount = $Values.ItemCount.Value
    $totalTiles = $Values.TileCount.Value
    if (($null -ne $totalCount -and $knownItems -gt $totalCount) -or ($null -ne $totalTiles -and $knownTiles -gt $totalTiles)) {
        return [pscustomobject]@{ Warning = '品质线索合计超过全箱总数' }
    }
    $complete = ($null -ne $totalCount -and $knownItems -eq $totalCount) -or ($null -ne $totalTiles -and $knownTiles -eq $totalTiles)
    [pscustomobject]@{ Low = $sumLow; High = $(if ($complete) { $sumHigh }); Summary = $notes -join '、' }
}

function Get-AuctionAdvice {
    param(
        [hashtable]$Fields,
        [ValidateSet('unknown','clues','auction','settled')][string]$Stage = 'unknown',
        [switch]$AllowReference,
        [switch]$AllowCatalog,
        [switch]$Leading,
        [switch]$ManualAuction,
        [object]$CatalogEvidence,
        [hashtable]$TierCatalog = @{},
        [object]$FusedEvidence
    )
    $values = @{}
    $warnings = [System.Collections.Generic.List[string]]::new()
    foreach ($key in $Fields.Keys) {
        if ([string]::IsNullOrWhiteSpace($Fields[$key])) { continue }
        $number = ConvertFrom-AuctionAmount $Fields[$key]
        if ($null -eq $number -or ($key -notin 'ItemMean','TileMean' -and $number.Value -ne [math]::Floor($number.Value))) {
            $warnings.Add("数字格式有误 · $key")
        } else {
            $values[$key] = $number
        }
    }
    foreach ($key in @('ItemCount','TileCount','Attempts')) {
        if (-not $values.ContainsKey($key)) { continue }
        $v = $values[$key].Value
        $limit = if ($key -eq 'Attempts') { 5 } else { 120 }
        if ($v -ne [math]::Floor($v) -or $v -gt $limit -or ($key -ne 'Attempts' -and $v -lt 1)) {
            $warnings.Add("数量超出有效范围 · $key")
            $values.Remove($key)
        }
    }
    $low = $null
    $high = $null
    $basis = [System.Collections.Generic.List[string]]::new()
    foreach ($pair in @(@('ItemMean','ItemCount','全箱每件均价 × 总件数'), @('TileMean','TileCount','全箱每格均价 × 确认占格'))) {
        if (-not $values.ContainsKey($pair[0]) -or -not $values.ContainsKey($pair[1])) { continue }
        $mean = $values[$pair[0]]
        $count = $values[$pair[1]].Value
        $min = [math]::Max([decimal]0, [math]::Ceiling(($mean.Value - $mean.Unit) * $count))
        $max = [math]::Floor(($mean.Value + $mean.Unit) * $count)
        $low = if ($null -eq $low) { $min } else { [math]::Max($min, $low) }
        $high = if ($null -eq $high) { $max } else { [math]::Min($max, $high) }
        $basis.Add($pair[2])
    }
    $referenceLow = $values.ReferenceLow.Value
    $referenceHigh = $values.ReferenceHigh.Value
    if ($referenceLow -eq 0 -and $referenceHigh -eq 0) {
        $referenceLow = $null
        $referenceHigh = $null
    }
    if ($null -ne $referenceLow -and $null -ne $referenceHigh -and $referenceLow -gt $referenceHigh) {
        $warnings.Add('参考估值上下限倒置')
        $referenceLow = $null
        $referenceHigh = $null
    }
    $catalogLow = $null
    $catalogHigh = $null
    if ($null -ne $CatalogEvidence -and $CatalogEvidence.Count -gt 0) {
        $catalogLow = $CatalogEvidence.Low
        if ($values.ItemCount.Value -eq $CatalogEvidence.Count) { $catalogHigh = $CatalogEvidence.High }
        if ($null -ne $values.ItemCount -and $CatalogEvidence.Count -gt $values.ItemCount.Value) {
            $warnings.Add('图鉴录入行数超过盲盒总件数，请检查重复或件数')
            $catalogLow = $null
        }
    }
    $tier = Get-AuctionTierEvidence -Values $values -TierCatalog $TierCatalog
    if ($null -ne $tier.Warning) { $warnings.Add($tier.Warning) }
    if ($null -ne $tier.Low) {
        if ($null -eq $catalogLow -or $tier.Low -gt $catalogLow) { $catalogLow = $tier.Low }
        if ($null -ne $tier.High -and ($null -eq $catalogHigh -or $tier.High -lt $catalogHigh)) { $catalogHigh = $tier.High }
    }
    if ($null -ne $catalogHigh -and $catalogLow -gt $catalogHigh) {
        $warnings.Add('图鉴藏品与品质线索的估值冲突')
        $catalogLow = $null
        $catalogHigh = $null
    }
    if ($null -ne $low -and $null -ne $high -and $low -gt $high) {
        $warnings.Add('全箱均价线索相互冲突，请核对单位、总数与 OCR')
        $low = $null
        $high = $null
    }
    if ($null -ne $FusedEvidence) {
        foreach ($warning in $FusedEvidence.Warnings) { $warnings.Add($warning) }
        if ($null -ne $FusedEvidence.Low -and $FusedEvidence.Warnings.Count -eq 0) {
            $low = if ($null -eq $low) { $FusedEvidence.Low } else { [math]::Max($low,$FusedEvidence.Low) }
            if ($null -ne $FusedEvidence.High) { $high = if ($null -eq $high) { $FusedEvidence.High } else { [math]::Min($high,$FusedEvidence.High) } }
            $basis.Add('线索、物品候选及可行布局')
            if ($null -ne $high -and $low -gt $high) {
                $warnings.Add('组合估值和全箱均价线索无交集')
                $low = $null
                $high = $null
            }
        }
    }
    $valuationFloor = $low
    $risk = '线索'
    if ($null -eq $valuationFloor -and $AllowReference -and $null -ne $referenceLow -and $null -ne $referenceHigh) {
        $valuationFloor = $referenceLow
        if ($values.ReferenceLow.Abbreviated) { $valuationFloor = [math]::Max([decimal]0, $referenceLow - $values.ReferenceLow.Unit) }
        $risk = '参考'
    }
    if ($null -eq $low -and $AllowCatalog -and $null -ne $catalogLow -and
        ($null -eq $valuationFloor -or $catalogLow -gt $valuationFloor)) {
        $valuationFloor = $catalogLow
        $risk = '图鉴'
    }
    $cost = $values.Cost.Value
    $margin = if ($values.ContainsKey('Margin')) { $values.Margin.Value } else { [decimal]0 }
    $cap = $null
    $wholeCap = $null
    if ($null -ne $valuationFloor) {
        $cap = [math]::Floor($valuationFloor - $margin)
        if ($null -ne $cost) { $wholeCap = [math]::Floor($valuationFloor - $cost - $margin) }
        if ($null -ne $values.Balance) {
            $balance = $values.Balance.Value
            if ($values.Balance.Abbreviated) { $balance = [math]::Max([decimal]0, $balance - $values.Balance.Unit) }
            $cap = [math]::Min($cap, $balance)
            if ($null -ne $wholeCap) { $wholeCap = [math]::Min($wholeCap, $balance) }
        }
    }
    $nextBid = $null
    $currentBid = $values.CurrentBid.Value
    if ($values.ContainsKey('NextBid') -and -not $values.NextBid.Abbreviated) {
        $nextBid = $values.NextBid.Value
    } elseif ($null -ne $currentBid -and $currentBid -gt 0 -and -not $values.CurrentBid.Abbreviated -and
              $null -ne $values.Increment -and -not $values.Increment.Abbreviated -and $values.Increment.Value -gt 0) {
        $nextBid = $currentBid + $values.Increment.Value
    } elseif ($currentBid -eq 0 -and $null -ne $values.StartBid -and -not $values.StartBid.Abbreviated) {
        $nextBid = $values.StartBid.Value
    }
    if ($null -ne $nextBid -and $null -ne $values.StartBid -and -not $values.StartBid.Abbreviated -and $nextBid -lt $values.StartBid.Value) {
        $warnings.Add('最低出价低于起拍价')
        $nextBid = $null
    }
    if ($null -ne $nextBid -and ($nextBid -le 0 -or ($null -ne $currentBid -and $nextBid -le $currentBid))) {
        $warnings.Add('最低出价与当前报价不一致')
        $nextBid = $null
    }
    $stopBid = if ($null -ne $wholeCap) { $wholeCap } else { $cap }
    if ($null -ne $nextBid -and $null -ne $stopBid -and $stopBid -ge $nextBid -and
        $null -ne $values.Increment -and -not $values.Increment.Abbreviated -and $values.Increment.Value -gt 0) {
        $stopBid = $nextBid + [math]::Floor(($stopBid - $nextBid) / $values.Increment.Value) * $values.Increment.Value
    }
    if ($warnings.Count -gt 0) { $stopBid = $null }
    $suggested = $null
    if ($Stage -eq 'settled') {
        $message = '本局已结算'
        if ($null -ne $values.LotValue -and -not $values.LotValue.Abbreviated) {
            if ($null -ne $values.WinnerCost -and -not $values.WinnerCost.Abbreviated) {
                $net = $values.LotValue.Value - $values.WinnerCost.Value
                $message += "  ·  获拍者净收益 $('{0:N0}' -f $net)"
            } elseif ($null -ne $values.SalePrice -and -not $values.SalePrice.Abbreviated) {
                $spread = $values.LotValue.Value - $values.SalePrice.Value
                $message += "  ·  成交毛收益 $('{0:N0}' -f $spread)"
            }
        }
    } elseif ($Stage -eq 'clues') {
        $message = switch ($true) {
            ($warnings.Count -gt 0) { '先核对现有线索，再决定是否买线索'; break }
            ($null -ne $low) { '已有全箱估值，优先等公共线索'; break }
            ($values.ContainsKey('ItemCount')) { '已有全箱件数，优先找全箱单件均价'; break }
            ($values.ContainsKey('TileCount')) { '已有实际占格，优先找全箱每格均价'; break }
            ($values.ContainsKey('ItemMean')) { '已有全箱单件均价，优先找总件数'; break }
            ($values.ContainsKey('TileMean')) { '已有全箱每格均价，优先确认实际占格'; break }
            default { '等公共线索。优先补全箱均价和对应总数' }
        }
    } elseif ($Stage -ne 'auction' -and -not $ManualAuction) {
        $message = '等待识别最终拍卖，或手动确认阶段'
    } elseif ($values.ContainsKey('Countdown') -and $values.Countdown.Value -eq 0) {
        $message = '出价倒计时结束，等待结算'
    } elseif ($Leading -or $values.OwnLeading.Value -eq 1) {
        $message = if ($currentBid -gt 0 -and -not $values.CurrentBid.Abbreviated) { '保持 {0:N0}，继续等对手' -f $currentBid } else { '当前领先，保持报价' }
    } elseif ($values.ContainsKey('Attempts') -and $values.Attempts.Value -eq 0) {
        $message = '出价次数用完，等待结算'
    } elseif ($warnings.Count -gt 0) {
        $message = '先核对字段，再决定是否出价'
    } elseif ($null -eq $cap) {
        $message = '暂缓出价，价值下限未确定'
    } elseif ($null -eq $nextBid) {
        $message = '核对游戏里的最低出价与余额'
    } elseif ($nextBid -gt $cap) {
        $message = '放弃跟价，最低价 {0:N0} 超过上限' -f $nextBid
    } elseif ($null -ne $wholeCap -and $nextBid -gt $wholeCap) {
        $message = '停止跟价，最低价 {0:N0} 超过整局上限' -f $nextBid
    } else {
        $suggested = $nextBid
        $message = switch ($risk) {
            '参考' { '可按参考估值试最低价，确认余额及次数' }
            '图鉴' { '可按图鉴下限试最低价，核对藏品、余额及次数' }
            default { '用这一档出价，遇到加价再重算' }
        }
    }
    [pscustomobject]@{
        Low = $low; High = $high; Basis = $basis.ToArray(); ReferenceLow = $referenceLow; ReferenceHigh = $referenceHigh
        CatalogLow = $catalogLow; CatalogHigh = $catalogHigh; TierSummary = $tier.Summary; Warnings = $warnings.ToArray()
        Cap = $cap; WholeCap = $wholeCap; StopBid = $stopBid; Risk = $risk; NextBid = $nextBid; SuggestedBid = $suggested; Message = $message
        ProfitAtTarget = $(if ($null -ne $suggested -and $null -ne $cost) { $valuationFloor - $suggested - $cost })
    }
}
