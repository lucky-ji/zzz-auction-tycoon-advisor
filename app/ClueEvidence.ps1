$script:AuctionClueCategories = @{
    '工业物资' = '工业物资'; '工業物資' = '工业物资'
    '日用服饰' = '日用服饰'; '日用服飾' = '日用服饰'
    '收藏纪念' = '收藏纪念'; '收藏紀念' = '收藏纪念'
    '音像文件' = '音像文件'
    '战术装备' = '战术装备'; '戰術裝備' = '战术装备'
    '珠宝饰品' = '珠宝饰品'; '珠寶飾品' = '珠宝饰品'
}

# Only the fixed label is repairable. Require three matching category characters
# and the following item label. Never wildcard a number, rank, unit or question mark.
$script:AuctionCluePatterns = @(
    $labels = @($script:AuctionClueCategories.Values | Sort-Object -Unique) +
        @('平均单格价值','平均单件价值','单格平均价值','单件平均价值')
    foreach ($label in $labels) {
        $isMean = $label.Length -gt 4
        $variants = @(for ($i = 0; $i -lt $label.Length; $i++) {
            if ($isMean -and $label[$i] -in '件','格') { continue }
            $label.Substring(0,$i) + '[\u3400-\u9fff]?' + $label.Substring($i+1)
        })
        $suffix = if ($isMean) { '(?=为|是|[:=?\d]|$)' } else { '(?=[类類]?[藏物]?品(?:的|,|其|平均|总|共|每|单))' }
        [pscustomobject]@{ Name=$label; Pattern=[regex]('(?:' + ($variants -join '|') + ')' + $suffix) }
    }
)

function Repair-AuctionClueText {
    param([AllowEmptyString()][string]$Text)
    $plain = $Text.Normalize([Text.NormalizationForm]::FormKC) -replace '\s',''
    $plain = $plain -replace '總','总' -replace '單','单' -replace '價','价' -replace '為','为' -replace '佔','占' -replace '數','数'
    $plain = $plain -replace '工翱资(?=[撼藏纖蕕]品)','工业物资' -replace '工[韭業]物[资資]?','工业物资' -replace '收[記记紀]念','收藏纪念' -replace '服饰日用(?=类)','日用服饰'
    $plain = $plain -replace '([CBASZ])[趿圾級](?=[\u3400-\u9fff]?品)','$1级' -replace '所[襇襴禰祠](?=[CBASZ占])','所有'
    $plain = $plain -replace '([单每占用\d])[相袼恪](?=均|平|价|估|的|数|該|薮|恰|好|为|[。·!]|$)','$1格'
    $plain = $plain -replace '每占用一格','每格' -replace '占格[該薮]','占格数' -replace '占福?(?=恰好为\d{1,2}格)','占格'
    $plain = $plain -replace '(占格恰好为(?:1|2|4|6|9|12))(?=的[藏物]?品)','$1格' -replace '平均[掣草輦](?=[件格])','平均单'
    # The character distinguishing 件 from 格 must be present. In particular
    # 平均单价值 cannot be attributed to either denominator with confidence.
    $plain = $plain -replace '(?:平[均钧勻筠]|[平半乎]均)([单每]?[格件])(?:[价佾估][值佰]|值|单价|估价)','平均$1价值'
    $plain = $plain -replace '([单每]?[格件])的?(?:平[均钧勻筠]|[平半乎]均)(?:[价佾估][值佰]|值|单价|估价)','$1平均价值'
    # These glyphs occur in place of 藏. Do not infer a whole-lot scope when
    # a colored rank between 所有 and 藏品 may have vanished during OCR.
    $plain = $plain -replace '(?<!所有)(?<!全部)[縣撼溘纖蕕蒓菰]品','藏品'
    foreach ($entry in $script:AuctionClueCategories.GetEnumerator()) {
        if ($entry.Key -ne $entry.Value) { $plain = $plain.Replace($entry.Key,$entry.Value) }
    }
    foreach ($entry in $script:AuctionCluePatterns) {
        if (-not $plain.Contains($entry.Name)) { $plain = $entry.Pattern.Replace($plain,$entry.Name) }
    }
    $plain
}

# Normalized silhouettes used by the confirmed glyphs in the clue table.
$script:AuctionClueCategoryGlyphs = @{
    '工业物资' = @(960,4088,16380,16382,8184,33761,57731,61455,65087,65151,65151,65151,32383,15996,3696,576)
    '珠宝饰品' = @(2016,2016,2016,2016,58983,28686,29070,14748,15420,7800,7224,3696,1984,960,8184,8184)
    '日用服饰' = @(8176,6168,14364,30748,64574,65535,65535,32766,12276,4080,4080,4080,4080,4080,4080,4080)
    '收藏纪念' = @(768,1820,1852,4088,4088,53240,53240,53244,53247,53247,49152,65535,65535,6644,768,2040)
}
$script:AuctionClueAllGlyph = @(29552,30584,30584,30588,30588,30588,30572,30572,30574,30590,30590,30590,30590,65382,65382,65383)
$script:AuctionClueGrayBadge = @(384,4088,15484,16398,14,7,32771,1,1,0,32769,0,16384,8196,12288,1056)

function New-AuctionClueEvidence {
    param([string]$Scope, [string]$Key, [string]$Metric, [string]$Raw, [string]$Source)
    $canonical = $Raw.Normalize([Text.NormalizationForm]::FormKC).Trim().ToUpperInvariant()
    $canonical = $canonical -replace '[\p{Zs}\t]', '' -replace '，', ','
    if ($canonical -match '^\d+[,，]\d{1,2}[KM]$') { $canonical = $canonical.Replace(',', '.') }
    if ($Metric -eq 'HighestQuality') {
        if ($canonical -notmatch '^[CBASZ]$') { return }
    } elseif ($canonical -notmatch '^(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,6})?[万萬亿億KM]?$') { return }
    if ($Metric -in 'Count','Tiles') {
        if ($canonical -notmatch '^\d{1,3}$' -or [int]$canonical -gt 120) { return }
        $canonical = ([int]$canonical).ToString([Globalization.CultureInfo]::InvariantCulture)
    }
    [pscustomobject]@{
        Scope = $Scope; Key = $Key; Metric = $Metric; Raw = $canonical; Source = $Source
        Id = "$Scope|$Key|$Metric"
    }
}

function Read-AuctionClueRecordText {
    param([AllowEmptyString()][string]$Text)
    $clean = $Text.Normalize([Text.NormalizationForm]::FormKC) -replace '[\p{Zs}\t]', '' -replace '\r\n?', "`n"
    # A long result can wrap in the middle of the fixed label or a grouped number.
    $clean = $clean -replace '(?<=[\d][.,])\n(?=\d)|(?<=[为為:=])\n(?=[\d?])|(?<=[均单單每格件价價])\n(?=(?:格|件|[单單][格件]|[价價]值|值)[为為:=\d价價])',''
    $lines = @($clean -split '\n|(?<=。)' | Where-Object { $_ } | ForEach-Object { Repair-AuctionClueText $_ })
    $categories = ($script:AuctionClueCategories.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $amount = '(?<raw>(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,6})?[万萬亿億KkMm]?)'
    $scopes = '占格恰?好为(?<area>\d{1,2})格的?[藏物]?品|(?:所有|全部)(?<quality>[CBASZ])(?:级(?:[藏物]?品)?|[藏物]?品)|(?:所有|全部)?(?<category>' + $categories + ')[类類]?[藏物]?品|(?<whole>(?:本[场場箱局]|(?:盲盒|盒玩)(?:内|內|中)?)(?:全部|所有)?(?:藏品|物品)|(?:所有|全部)(?:藏品|物品))'
    $forms = @(
        @{ Metric='Count'; Pattern='(?:总件数|总数量|总数|数量|共(?:有|计|計)?)' }
        @{ Metric='Tiles'; Pattern='(?:总?占格数?|总占用格数|共占(?:用)?)' }
        @{ Metric='TileMean'; Pattern='(?:平均[单每]?格(?:价值|单价|价格|价)|(?:每占用一|每|单|占)格的?(?:平均(?:价值|单价|估价|估值|价格)|均价))' }
        @{ Metric='ItemMean'; Pattern='(?:平均(?:[单每]?件价值|单价|价值|价格)|[单每]件平均价值)' }
        @{ Metric='Value'; Pattern='(?:总价值|价值总和|价值合计)' }
    )
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '[?？]|可能为以下藏品|随机|隨機|候选|候選') { continue }
        # Catalog candidate cards have a generic average label followed by a colon.
        if ($line -match '(?:所有|全部)藏品(?:的)?平均价值[:：]') { continue }
        if ($line -match '本(?:[场場])?(?:藏)?品的(?:最|0)?高品质(?:为|為)(?<quality>[CBASZ])(?:级|級)?[。.!！]?$') {
            New-AuctionClueEvidence 'All' '' 'HighestQuality' $Matches.quality 'Record'
            continue
        }
        $scopeMatch = [regex]::Match($line, $scopes, 'IgnoreCase')
        if (-not $scopeMatch.Success) { continue }
        $tail = $line.Substring($scopeMatch.Index + $scopeMatch.Length)
        if ($tail -notmatch '[\d?]' -and $i + 1 -lt $lines.Count -and $lines[$i + 1] -match '^(?:其|平均|每格|单格|单件|总|[为:=]|\d)') {
            $tail += $lines[$i + 1]
        }
        if ($tail -match '[?？]') { continue }
        $scope = 'All'
        $key = ''
        if ($scopeMatch.Groups['quality'].Success) { $scope = 'Quality'; $key = $scopeMatch.Groups['quality'].Value.ToUpperInvariant() }
        if ($scopeMatch.Groups['category'].Success) { $scope = 'Category'; $key = $script:AuctionClueCategories[$scopeMatch.Groups['category'].Value] }
        if ($scopeMatch.Groups['area'].Success) { $scope = 'Area'; $key = $scopeMatch.Groups['area'].Value; if ([int]$key -notin 1,2,4,6,9,12) { continue } }
        if ($scope -eq 'All' -and $tail -match '^(?:的)?最高品质(?:为|為)(?<quality>[CBASZ])(?:级|級)?[。.!！]?$') {
            New-AuctionClueEvidence 'All' '' 'HighestQuality' $Matches.quality 'Record'
            continue
        }
        $found = $false
        foreach ($form in $forms) {
            $unit = switch ($form.Metric) { Count { '件' }; Tiles { '格' }; default { '' } }
            $hit = [regex]::Match($tail, '^(?:的|,)?其?' + $form.Pattern + '(?:为|是)?[:=]?' + $amount + $unit + '[。!·]?$')
            if ($hit.Success) {
                $found = $true
                New-AuctionClueEvidence $scope $key $form.Metric $hit.Groups['raw'].Value 'Record'
            }
        }
        # Windows OCR may drop parts of a short colored tier clue. The fully read
        # scope, result verb and unit still distinguish “为20件” from questions.
        if (-not $found -and $scope -eq 'Quality' -and $tail -match '^的?[总数量0口薮該能占格]{1,5}为(?<quantity>\d{1,3})(?<unit>件|格|相)[。.!！·]?$') {
            $metric = if ($Matches.unit -eq '件') { 'Count' } else { 'Tiles' }
            New-AuctionClueEvidence $scope $key $metric $Matches.quantity 'Record'
        }
    }
}

function Get-AuctionClueGlyphShape {
    param($Bitmap, [int]$X, [int]$Y, [int]$Radius, [int]$Threshold = 190)
    $left = [math]::Max(0, $X - $Radius)
    $right = [math]::Min($Bitmap.Width - 1, $X + $Radius)
    $top = [math]::Max(0, $Y - $Radius)
    $bottom = [math]::Min($Bitmap.Height - 1, $Y + $Radius)
    if ($left -ge $right -or $top -ge $bottom) { return }
    $minX = $right; $minY = $bottom; $maxX = $left; $maxY = $top
    $height = $bottom - $top + 1
    $width = $right - $left + 1
    $ink = New-Object 'bool[,]' $height,$width
    for ($row = $top; $row -le $bottom; $row++) {
        for ($col = $left; $col -le $right; $col++) {
            $color = $Bitmap.GetPixel($col, $row)
            if ([math]::Min([int]$color.R, [math]::Min([int]$color.G, [int]$color.B)) -lt $Threshold) { continue }
            $ink[($row - $top), ($col - $left)] = $true
            $minX = [math]::Min($minX, $col); $maxX = [math]::Max($maxX, $col)
            $minY = [math]::Min($minY, $row); $maxY = [math]::Max($maxY, $row)
        }
    }
    if ($maxX - $minX -lt 7 -or $maxY - $minY -lt 7) { return }
    if ($maxX - $minX -gt 2 * ($maxY - $minY) -or $maxY - $minY -gt 2 * ($maxX - $minX)) { return }
    for ($r = 0; $r -lt 16; $r++) {
        $row = $minY + [int][math]::Floor(($r + 0.5) * ($maxY - $minY + 1) / 16)
        $mask = 0
        for ($c = 0; $c -lt 16; $c++) {
            $col = $minX + [int][math]::Floor(($c + 0.5) * ($maxX - $minX + 1) / 16)
            if ($ink[($row - $top), ($col - $left)]) { $mask = $mask -bor (1 -shl $c) }
        }
        $mask
    }
}

function Get-AuctionClueQualityFromBadge {
    param($Bitmap, [int]$X, [int]$Y, [int]$Radius)
    $colors = @{}
    $stride = [math]::Max(1, [int][math]::Floor($Radius / 10))
    for ($row = [math]::Max(0, $Y - $Radius); $row -le [math]::Min($Bitmap.Height - 1, $Y + $Radius); $row += $stride) {
        for ($col = [math]::Max(0, $X - $Radius); $col -le [math]::Min($Bitmap.Width - 1, $X + $Radius); $col += $stride) {
            $color = $Bitmap.GetPixel($col, $row)
            if ($color.GetSaturation() -lt 0.35 -or $color.GetBrightness() -lt 0.35) { continue }
            $hue = $color.GetHue()
            $rank = switch ($hue) {
                { $_ -lt 18 -or $_ -ge 343 } { 'Z'; break }
                { $_ -ge 28 -and $_ -lt 67 } { 'S'; break }
                { $_ -ge 75 -and $_ -lt 173 } { 'C'; break }
                { $_ -ge 180 -and $_ -lt 242 } { 'B'; break }
                { $_ -ge 250 -and $_ -lt 325 } { 'A'; break }
            }
            if ($rank) { $colors[$rank] = 1 + $colors[$rank] }
        }
    }
    $ordered = @($colors.GetEnumerator() | Sort-Object -Property Value -Descending)
    $minimum = [math]::Max(8, [math]::Pow($Radius / $stride, 2) * 0.08)
    if ($ordered.Count -eq 0 -or $ordered[0].Value -lt $minimum) { return }
    if ($ordered.Count -gt 1 -and $ordered[0].Value -lt 1.65 * $ordered[1].Value) { return }
    $ordered[0].Key
}

function Get-AuctionClueGlyphDistance {
    param([object[]]$Shape, [object[]]$Pattern)
    if ($Shape.Count -ne 16) { return 256 }
    $difference = 0
    for ($row = 0; $row -lt 16; $row++) {
        $bits = $Shape[$row] -bxor $Pattern[$row]
        while ($bits -ne 0) {
            $bits = $bits -band ($bits - 1)
            $difference++
        }
    }
    $difference
}

function Get-AuctionClueCategoryFromGlyph {
    param([object[]]$Shape)
    $scores = @(
        foreach ($glyph in $script:AuctionClueCategoryGlyphs.GetEnumerator()) {
            [pscustomobject]@{ Name = $glyph.Key; Difference = Get-AuctionClueGlyphDistance $Shape $glyph.Value }
        }
    ) | Sort-Object Difference
    if ($scores[0].Difference -le 44 -and $scores[1].Difference - $scores[0].Difference -ge 19) { $scores[0].Name }
}

function Get-AuctionClueAreaFromGlyph {
    param($Bitmap, [int]$X, [int]$Y, [double]$ColumnStep)
    # The last group renders a 4×3 glyph. Illuminated cells run left-to-right,
    # then top-to-bottom. The other cells remain visible in gray.
    $step = $ColumnStep * 0.0615
    $candidates = @{}
    foreach ($offsetX in (-0.55,-0.3,0,0.3,0.55)) {
        foreach ($offsetY in (-0.5,-0.25,0,0.25,0.5)) {
            $cells = @(
                foreach ($row in -1,0,1) {
                    foreach ($col in (-1.5,-0.5,0.5,1.5)) {
                        $px = [int][math]::Round($X + ($col + $offsetX) * $step)
                        $py = [int][math]::Round($Y + ($row + $offsetY) * $step)
                        if ($px -lt 0 -or $py -lt 0 -or $px -ge $Bitmap.Width -or $py -ge $Bitmap.Height) { 'x'; continue }
                        $pixel = $Bitmap.GetPixel($px, $py)
                        $brightness = [math]::Min([int]$pixel.R, [math]::Min([int]$pixel.G, [int]$pixel.B))
                        if ($pixel.GetSaturation() -gt 0.36 -or $brightness -lt 65) { 'x' }
                        elseif ($brightness -gt 183) { '1' }
                        else { '0' }
                    }
                }
            ) -join ''
            if ($cells -match '^(1{1,12})0*$') {
                $area = $Matches[1].Length
                if ($area -in 1,2,4,6,9,12) { $candidates[$area] = 1 + $candidates[$area] }
            }
        }
    }
    $best = @($candidates.GetEnumerator() | Sort-Object -Property Value -Descending)
    if ($best.Count -eq 1 -and $best[0].Value -ge 3) { [string]$best[0].Key }
}

function Get-AuctionClueTableColumns {
    param([object[]]$Lines)
    $headers = @(
        @{ Metric='Count'; Title='^(?:[总總忠])?件[数數該薮]$' }
        @{ Metric='Value'; Title='^(?:[总總忠])?[价價][值佰]$' }
        @{ Metric='ItemMean'; Title='^[平半][均钧][单單][价價佾]$' }
        @{ Metric='Tiles'; Title='^(?:[总總忠])?[占佔][格相袼][数數該薮]?$' }
    )
    $normalized = @($Lines | ForEach-Object {
        if ($null -ne $_.X -and $_.Width -gt 0) {
            [pscustomobject]@{ X = $_.X + $_.Width / 2; Y = $_.Y + $_.Height / 2; Text = $_.Text -replace '\s','' }
        }
    })
    $anchors = @(
        for ($i = 0; $i -lt $headers.Count; $i++) {
            $header = $headers[$i]
            $match = @($normalized | Where-Object { $_.Text -match $header.Title } | Sort-Object -Property Y | Select-Object -First 1)
            if ($match.Count -eq 1) { [pscustomobject]@{ Index = $i; X = $match[0].X; Y = $match[0].Y } }
        }
    )
    if ($anchors.Count -lt 3) { return }
    $first = $anchors[0]; $last = $anchors[-1]
    $step = ($last.X - $first.X) / ($last.Index - $first.Index)
    if ($step -lt 38 -or [math]::Abs($last.Y - $first.Y) -gt $step * 0.16) { return }
    foreach ($anchor in $anchors) {
        if ([math]::Abs($anchor.Y - $first.Y) -gt $step * 0.16 -or
            [math]::Abs($anchor.X - ($first.X + $step * ($anchor.Index - $first.Index))) -gt $step * 0.24) { return }
    }
    $meanHeader = $anchors | Where-Object Index -eq 2 | Select-Object -First 1
    $origin = if ($meanHeader) { $meanHeader.X - 2 * $step } else { $first.X - $first.Index * $step }
    [pscustomobject]@{ HeaderY = $first.Y; CountX = $origin; Step = $step; Metrics = $headers.Metric }
}

function Read-AuctionClueTable {
    param([object[]]$Lines, $Bitmap, [object[]]$MaskedLines = @())
    $columns = Get-AuctionClueTableColumns -Lines $Lines
    if ($null -eq $columns) { $columns = Get-AuctionClueTableColumns -Lines @($Lines + $MaskedLines) }
    if ($null -eq $columns -or $null -eq $Bitmap) { return }
    $areaHeading = @($Lines + $MaskedLines | Where-Object {
        $_.Y -gt $columns.HeaderY + $columns.Step * 0.35 -and $_.X -lt $columns.CountX - $columns.Step * 0.25 -and
        ($_.Text -replace '\s','') -match '^[占佔][格相袼][数數該薮]$'
    } | Sort-Object -Property Y | Select-Object -First 1)
    $rows = [Collections.Generic.List[object]]::new()
    for ($pass = 0; $pass -le 1; $pass++) {
        $readings = if ($pass -eq 0) { $Lines } else { $MaskedLines }
        foreach ($line in $readings) {
            if ($line.Y -lt $columns.HeaderY + $columns.Step * 0.24 -or $line.Height -le 0 -or $line.Height -gt $columns.Step * 0.29) { continue }
            $x = $line.X + $line.Width / 2
            $y = $line.Y + $line.Height / 2
            $col = [int][math]::Round(($x - $columns.CountX) / $columns.Step)
            $raw = $line.Text.Normalize([Text.NormalizationForm]::FormKC).Trim().ToUpperInvariant()
            if ($raw -match '^ALL\s*(\d{1,3})$' -and $line.X -lt $columns.CountX - $columns.Step * 0.3 -and $y -lt $columns.HeaderY + $columns.Step * 0.72) {
                New-AuctionClueEvidence 'All' '' 'Count' $Matches[1] 'Table'
                continue
            }
            if ($col -lt 0 -or $col -gt 3 -or $line.Width -gt $columns.Step * 0.96) { continue }
            if ([math]::Abs($x - ($columns.CountX + $col * $columns.Step)) -gt $columns.Step * 0.33) { continue }
            if ($raw -match '[?？]') { continue }
            if ($pass -eq 1 -and $raw -match '^(?<whole>\d{1,4})[\s.,，．·。]+(?<fraction>\d{1,2})(?<suffix>[KM])$') {
                $raw = $Matches.whole + '.' + $Matches.fraction + $Matches.suffix
            }
            # Space inside a normal number may be a group of unrelated OCR glyphs.
            if ($raw -match '\s' -or $raw -notmatch '^\d') { continue }
            # The game uses question-mark cells. OCR can reduce them to a single
            # zero, so take explicit zeroes only from the scoped record text.
            if ($raw -eq '0') { continue }
            if ($col -in 1,2 -and $raw -match '^\d{1,3}(?:\.\d+)?$' -and [decimal]$raw -lt 300) { continue }
            $row = $rows | Where-Object { [math]::Abs($_.Y - $y) -le $columns.Step * 0.135 } | Select-Object -First 1
            if ($null -eq $row) {
                $row = [pscustomobject]@{ Y = $y; Values = [Collections.Generic.List[object]]::new() }
                $rows.Add($row)
            }
            $row.Values.Add([pscustomobject]@{ Column = $col; Raw = $raw; Pass = $pass })
        }
    }
    $iconX = [int][math]::Round($columns.CountX - $columns.Step * 0.55)
    $radius = [int][math]::Round($columns.Step * 0.185)
    foreach ($row in $rows) {
        $y = [int][math]::Round($row.Y - $columns.Step * 0.02)
        if ($areaHeading.Count -eq 1 -and $y -gt $areaHeading[0].Y + $columns.Step * 0.17) {
            $key = Get-AuctionClueAreaFromGlyph -Bitmap $Bitmap -X $iconX -Y $y -ColumnStep $columns.Step
            $scope = 'Area'
        } else {
            $key = Get-AuctionClueQualityFromBadge -Bitmap $Bitmap -X $iconX -Y $y -Radius $radius
            $scope = 'Quality'
            if (-not $key) {
                $shape = @(Get-AuctionClueGlyphShape -Bitmap $Bitmap -X $iconX -Y $y -Radius $radius)
                if ((Get-AuctionClueGlyphDistance $shape $script:AuctionClueAllGlyph) -le 37) { $scope = 'All'; $key = '' }
                elseif ((Get-AuctionClueGlyphDistance $shape $script:AuctionClueGrayBadge) -le 32) { $key = 'C' }
                else { $scope = 'Category'; $key = Get-AuctionClueCategoryFromGlyph -Shape $shape }
            }
        }
        if (-not $key -and $scope -ne 'All') { continue }
        foreach ($value in $row.Values) {
            # A pass without currency icon pixels has priority for money values.
            if ($value.Column -in 1,2 -and $value.Pass -eq 0 -and @($row.Values | Where-Object { $_.Column -eq $value.Column -and $_.Pass -eq 1 }).Count -gt 0) { continue }
            New-AuctionClueEvidence $scope $key $columns.Metrics[$value.Column] $value.Raw 'Table'
        }
    }
}

function Select-AuctionClueFacts {
    param([object[]]$Rows)
    foreach ($group in ($Rows | Group-Object -Property Id)) {
        $raw = @($group.Group.Raw | ForEach-Object { $_ -replace ',', '' } | Select-Object -Unique)
        if ($raw.Count -eq 1) { $group.Group[0] }
    }
}

function Join-AuctionClueRecordLines {
    param([object[]]$Lines)
    # Windows may split a colored word into a separate box or return it
    # before the beginning of the same sentence. Keep separate rows apart.
    $row = [Collections.Generic.List[object]]::new()
    foreach ($line in ($Lines | Sort-Object Y,X)) {
        if ($row.Count -and $line.Y -ge $row[0].Y + $row[0].Height * 0.6) {
            ($row | Sort-Object X | ForEach-Object Text) -join ''
            $row.Clear()
        }
        $row.Add($line)
    }
    if ($row.Count) { ($row | Sort-Object X | ForEach-Object Text) -join '' }
}

function Read-AuctionClueEvidence {
    param([object[]]$Lines = @(), [AllowEmptyString()][string]$Text = '',
        [ValidateSet('Auto','Record','Table')][string]$Mode = 'Auto', $Bitmap, [object[]]$MaskedLines = @())
    if (-not $Text -and $Mode -eq 'Record' -and $Lines.Count -gt 1 -and $Lines[0].Height -gt 0) {
        $Text = (Join-AuctionClueRecordLines $Lines) -join "`n"
    }
    if (-not $Text) { $Text = ($Lines | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.Text } }) -join "`n" }
    $rows = @(
        if ($Mode -ne 'Table') { Read-AuctionClueRecordText -Text $Text }
        if ($Mode -ne 'Record') { Read-AuctionClueTable -Lines $Lines -Bitmap $Bitmap -MaskedLines $MaskedLines }
    )
    Select-AuctionClueFacts -Rows $rows
}

function Read-AuctionClueCapture {
    param([Parameter(Mandatory)]$Bitmap, [Parameter(Mandatory)]$Engine,
        [ValidateSet('Auto','Record','Table')][string]$Mode = 'Auto')
    $reading = Read-AuctionBitmapText -Bitmap $Bitmap -Engine $Engine -Scale 3
    $enhanced = @()
    if ($Mode -eq 'Table' -or ($Mode -eq 'Auto' -and (Get-AuctionClueTableColumns -Lines $reading.Lines))) {
        $mask = $Bitmap.Clone([Drawing.Rectangle]::new([Drawing.Point]::Empty, $Bitmap.Size), [Drawing.Imaging.PixelFormat]::Format32bppRgb)
        try {
            [AuctionTycoonCapture.ScreenTools]::ApplyBrightTextMask($mask, 205)
            $enhanced = (Read-AuctionBitmapText -Bitmap $mask -Engine $Engine -Scale 3).Lines
        } finally { $mask.Dispose() }
    }
    $rows = @(Read-AuctionClueEvidence -Lines $reading.Lines -Mode $Mode -Bitmap $Bitmap -MaskedLines $enhanced)
    [pscustomobject]@{ Rows = $rows; Text = $reading.Text; Lines = $reading.Lines }
}

function Read-AuctionClueScreen {
    param([Parameter(Mandatory)][Drawing.Rectangle]$Region, [Parameter(Mandatory)]$Engine,
        [ValidateSet('Auto','Record','Table')][string]$Mode = 'Auto')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $bitmap = [Drawing.Bitmap]::new($Region.Width, $Region.Height, [Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try { $graphics.CopyFromScreen($Region.Location, [Drawing.Point]::Empty, $Region.Size) }
        finally { $graphics.Dispose() }
        $reading = Read-AuctionClueCapture -Bitmap $bitmap -Engine $Engine -Mode $Mode
        $reading | Add-Member -NotePropertyName ElapsedMs -NotePropertyValue $watch.ElapsedMilliseconds -PassThru
    } finally { $bitmap.Dispose() }
}
