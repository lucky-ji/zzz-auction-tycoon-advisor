$script:AuctionLiveCategories = '工业物资','日用服饰','收藏纪念','音像文件','战术装备','珠宝饰品'

if (-not (Test-Path Function:Repair-AuctionClueText)) { . (Join-Path $PSScriptRoot 'ClueEvidence.ps1') }

function ConvertFrom-AuctionLiveClueText {
    param([AllowEmptyString()][string]$Text)
    $plain = Repair-AuctionClueText $Text
    $plain = $plain -replace '占相','占格' -replace '鸵廓|驼廓|轮郭|輪廓','轮廓' -replace '髓机|隨機','随机' -replace '占格(?=多)','占格最'
    $plain = $plain -replace '战[术術*]?[装裝裴][备備西0]?(?=类)','战术装备'
    # Keep the visible count and repair the missing glyphs only in a known reveal title.
    $plain = $plain -replace '(?:随机|跹机|^机)显示(?<count>[1-9]\d?)件?[藏纖蒓]?品(?=的(?:品质|品类|轮廓|完整信息))','随机显示${count}件藏品'
    $scope = 'Unknown'
    $key = ''
    $revealCount = $null
    $metric = ''
    $kind = 'Unknown'
    if ($plain -match '占格恰?好(?:为|為)(?<area>\d{1,2})[格相]') { $scope = 'Area'; $key = $Matches.area }
    elseif ($plain -match '(?<rank>[CBASZ])(?:[级級趿圾]|(?=[藏物]?品))') { $scope = 'Quality'; $key = $Matches.rank.ToUpperInvariant() }
    else {
        $category = @($script:AuctionLiveCategories | Where-Object { $plain.Contains($_) })
        if ($category.Count -eq 1) { $scope = 'Category'; $key = $category[0] }
        elseif ($plain -match '(?:所有|全部|本场|本場|本箱|盲盒|全场)(?:的)?(?:藏品|物品)') { $scope = 'All' }
    }
    if ($plain -match '(?:随机(?:显示)?|^机显示)(?<n>\d{1,2})(?:件|(?=藏品))') {
        $revealCount = [int]$Matches.n
        if ($scope -eq 'Unknown') { $scope = 'Random' }
    }
    if ($plain -match '占格(?:最多|最大)') { $scope = 'Largest'; $key = '' }
    if ($plain -match '最高(?:品[质質]|稀有度)') { $kind = 'Statistic'; $metric = 'HighestQuality'; $scope = 'All' }
    elseif ($plain -match '平均[每单]?格|(?:每格|单格|占格|每占用一格)的?(?:平均|均价)') { $kind = 'Statistic'; $metric = 'TileMean' }
    elseif ($plain -match '平均(?:[单每]?件|单价(?!值)|价[值佰格])|[单每]件平均') { $kind = 'Statistic'; $metric = 'ItemMean' }
    elseif ($plain -match '总占(?:用)?[格相]|總[占佔](?:用)?格|共占(?:用)?\S{0,8}格|占[格相]数?(?:为|為)[?\d]+[格相]') { $kind = 'Statistic'; $metric = 'Tiles' }
    elseif ($plain -match '总[件数數]|總[件数數]|总数量|總數量|[数數]量(?:为|為)|为[?\d]+件[。.!·]?') { $kind = 'Statistic'; $metric = 'Count' }
    elseif ($plain -match '(?:总|總)[价價][值佰]|价[值佰]总和|價值總和|占格(?:最多|最大).{0,10}价值') { $kind = 'Statistic'; $metric = 'Value' }
    elseif ($plain -match '完整信息|完整資訊|完整[讯訊]息') { $kind = 'RevealFull' }
    else {
        $hasShape = $plain -match '轮廓|形状|形狀'
        $hasQuality = $plain -match '品质|品質|稀有度'
        $hasCategory = $plain -match '品类|品類|分类|分類|类别|類別'
        if ($hasShape -and $hasQuality -and $hasCategory) { $kind = 'RevealShapeQualityCategory' }
        elseif ($hasShape -and $hasQuality) { $kind = 'RevealShapeQuality' }
        elseif ($hasShape -and $hasCategory) { $kind = 'RevealShapeCategory' }
        elseif ($hasQuality -and $hasCategory) { $kind = 'RevealQualityCategory' }
        elseif ($hasShape) { $kind = 'RevealShape' }
        elseif ($hasQuality) { $kind = 'RevealQuality' }
        elseif ($hasCategory) { $kind = 'RevealCategory' }
    }
    [pscustomobject]@{ Text = $plain; Kind = $kind; Scope = $scope; Key = $key; Metric = $metric; RevealCount = $revealCount }
}

function Get-AuctionLiveSourceRectangle {
    param($Bitmap,[int]$X,[int]$Y,[int]$Width,[int]$Height)
    [Drawing.Rectangle]::FromLTRB([int]($X * $Bitmap.Width / 1280), [int]($Y * $Bitmap.Height / 720),
        [int](($X + $Width) * $Bitmap.Width / 1280), [int](($Y + $Height) * $Bitmap.Height / 720))
}

function Read-AuctionLiveArea {
    param($Bitmap,$Engine,[int]$X,[int]$Y,[int]$Width,[int]$Height,[double]$Scale=3.5)
    $bounds = Get-AuctionLiveSourceRectangle $Bitmap $X $Y $Width $Height
    if ($bounds.Width -le 1 -or $bounds.Height -le 1) { return }
    $area = $Bitmap.Clone($bounds,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try { Read-AuctionBitmapText -Bitmap $area -Engine $Engine -Scale $Scale }
    finally { $area.Dispose() }
}

function Get-AuctionLiveAmount {
    param([AllowEmptyString()][string]$Text)
    $value = $Text.Normalize([Text.NormalizationForm]::FormKC).Trim()
    if ($value -notmatch '^(?:\d{1,3}(?:(?:\s*[,，.]+\s*|\s+)\d{3})+|\d{1,9})$') { return }
    $number = [long]($value -replace '[^0-9]','')
    if ($number -gt 0) { $number }
}

function Read-AuctionLiveCoin {
    param($Bitmap,$Engine,[int]$X,[int]$Y,[int]$Width,[int]$Height)
    $reading = Read-AuctionLiveArea $Bitmap $Engine $X $Y $Width $Height 4
    $primary = Get-AuctionLiveAmount (($reading.Lines.Text -join ' ').Trim())
    if ($null -ne $primary) { return $primary }
    $bounds = Get-AuctionLiveSourceRectangle $Bitmap $X $Y $Width $Height
    $area = $Bitmap.Clone($bounds,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try {
        [AuctionTycoonCapture.ScreenTools]::ApplyBrightTextMask($area,183)
        $masked = Read-AuctionBitmapText -Bitmap $area -Engine $Engine -Scale 4
        Get-AuctionLiveAmount (($masked.Lines.Text -join ' ').Trim())
    } finally { $area.Dispose() }
}

function Test-AuctionLivePixels {
    param($Bitmap,[Drawing.Rectangle]$Area,[ValidateSet('White','Green','Yellow','Badge','OwnBadge')][string]$Color)
    $total = 0
    $match = 0
    $stride = [math]::Max(1, [int][math]::Floor($Bitmap.Width / 640))
    for ($y = $Area.Top; $y -lt $Area.Bottom; $y += $stride) {
        for ($x = $Area.Left; $x -lt $Area.Right; $x += $stride) {
            $pixel = $Bitmap.GetPixel($x,$y)
            $total++
            $hit = switch ($Color) {
                White { $pixel.R -ge 195 -and $pixel.G -ge 195 -and $pixel.B -ge 185 }
                Green { $pixel.G -ge 127 -and ($pixel.G - $pixel.R) -ge 36 -and ($pixel.G - $pixel.B) -ge 30 }
                Yellow { $pixel.R -ge 165 -and $pixel.G -ge 145 -and $pixel.B -le 135 -and ($pixel.G - $pixel.B) -ge 25 }
                Badge { $pixel.GetSaturation() -ge 0.46 -and $pixel.GetBrightness() -ge 0.31 }
                OwnBadge { $pixel.R -ge 147 -and ($pixel.R-$pixel.G) -ge 53 -and ($pixel.R-$pixel.B) -ge 52 -and ($pixel.GetHue() -lt 14 -or $pixel.GetHue() -gt 348) }
            }
            if ($hit) { $match++ }
        }
    }
    if ($total -gt 0) { $match / [double]$total }
    else { 0 }
}

function Get-AuctionLivePhase {
    param([AllowEmptyString()][string]$Text)
    $visible = $Text -replace '\s',''
    if ($visible -match '最终拍卖|最終拍賣|出价阶段|出價階段') { 'auction' }
    elseif ($visible -match '(?:抢|搶|枪)拍(?:阶段|階段|酚殿)') { 'early' }
    elseif ($visible -match '公共线索|公共線索|共享线索|共享線索') { 'public' }
    elseif ($visible -match '线索拍卖|線索拍賣') { 'rare' }
    elseif ($visible -match '线索(?:购|晌|@)?买|線索購買|线索选购|線索選購') { 'purchase' }
    else { 'unknown' }
}

$script:AuctionAgentNames = @{
    '菲欧妮'='菲欧妮'; '菲欧姬'='菲欧妮'; '菲欧妮蕾法爱茨'='菲欧妮'; '妮可'='妮可'; '妮可德玛拉'='妮可'
    '黿欧妮'='菲欧妮'; '黿欧迮'='菲欧妮'; '欧妮'='菲欧妮'
    '卡芙卡'='卡芙卡'; '南宫羽'='南宫羽'; '叶瞬光'='叶瞬光'; '挽昼'='挽昼'; '挽晝'='挽昼'
    '赛维里安'='赛维里安'; '赛维里安洛威尔'='赛维里安'; '蕾米埃尔'='蕾米埃尔'; '蕾米埃爾'='蕾米埃尔'
    '佩洛伊斯'='佩洛伊斯'; '艾莲'='艾莲'; '雅'='星见雅'; '星见雅'='星见雅'; '薇薇安'='薇薇安'
}

# These effects are transcribed from the Chinese release role cards. They
# describe when to look for additional information, never an item result.
$script:AuctionAgentPassives = @{
    '菲欧妮'=@{Title='额外线索'; Passive='第1回合可额外付费购买1条；第2至4回合由我方成功抢拍时额外获得2条随机线索。'; Triggers=@(
        @{When='Purchase';Rounds=@(1);Scope='Random';Key='';Metric='';Kind='ExtraPaidOption';Count=1},
        @{When='EarlyOwn';Rounds=@(2,3,4);Scope='Random';Key='';Metric='';Kind='ExtraFreeClue';Count=2})}
    '妮可'=@{Title='轮廓透视'; Passive='第1、2回合各随机揭示一个品类的全体藏品品质与品类；第4回合显示所有品质已知藏品的轮廓。'; Triggers=@(
        @{When='RoundStart';Rounds=@(1,2);Scope='Category';Key='';Metric='';Kind='RevealQualityCategory'},
        @{When='RoundStart';Rounds=@(4);Scope='KnownQuality';Key='';Metric='';Kind='RevealShape'})}
    '卡芙卡'=@{Title='Z级检测'; Passive='第1回合开始时获知Z级藏品件数。'; Triggers=@(
        @{When='RoundStart';Rounds=@(1);Scope='Quality';Key='Z';Metric='Count';Kind='Statistic'})}
    '南宫羽'=@{Title='贵重检测'; Passive='第1回合开始时显示珠宝饰品和收藏纪念两类的全部轮廓。'; Triggers=@(
        @{When='RoundStart';Rounds=@(1);Scope='Category';Key='珠宝饰品';Metric='';Kind='RevealShape'},
        @{When='RoundStart';Rounds=@(1);Scope='Category';Key='收藏纪念';Metric='';Kind='RevealShape'})}
    '叶瞬光'=@{Title='品类揭示'; Passive='第1至3回合各揭示一个不同品类的全部轮廓、品质和所属品类。'; Triggers=@(
        @{When='RoundStart';Rounds=@(1,2,3);Scope='Category';Key='';Metric='';Kind='RevealShapeQualityCategory'})}
    '挽昼'=@{Title='高阶线索'; Passive='个人线索阶段只刷新4星及以上品质的线索。'; Triggers=@(
        @{When='Purchase';Rounds=@(1,2,3,4);Scope='All';Key='';Metric='';Kind='MinimumClueStars';Count=4})}
    '赛维里安'=@{Title='额外揭示'; Passive='每次拍得线索时，额外随机显示2件藏品的完整信息。'; Triggers=@(
        @{When='RareWin';Rounds=@(1,2,3,4);Scope='Random';Key='';Metric='';Kind='RevealFull';Count=2})}
}

function Get-AuctionAgentMetadata {
    param([string]$Name,[string]$Source,[string]$Trace,[string]$LiveTitle='', [string]$LiveDescription='')
    if (-not $Name) { return }
    $known = $script:AuctionAgentPassives[$Name]
    [pscustomobject]@{
        Name=$Name; Title=if ($known) { $known.Title } else { $LiveTitle }
        Passive=if ($known) { $known.Passive } else { $LiveDescription }
        Triggers=if ($known) { @($known.Triggers | ForEach-Object { [pscustomobject]$_ }) } else { @() }
        Confidence='Confirmed'; Source=$Source; Trace=$Trace
    }
}

function Test-AuctionAgentYellow {
    param($Bitmap,[double]$X,[double]$Y)
    $px = [int]($X * $Bitmap.Width / 1280)
    $py = [int]($Y * $Bitmap.Height / 720)
    $pixel = $Bitmap.GetPixel($px,$py)
    $pixel.R -ge 165 -and $pixel.G -ge 145 -and $pixel.B -le 135 -and ($pixel.G - $pixel.B) -ge 28
}

function Get-AuctionAgentCheckedMarker {
    param($Bitmap)
    $anchors = @(@(-11,0),@(11,0),@(0,-11),@(0,11),@(-8,-8),@(8,-8),@(-8,8),@(8,8))
    $darkInside = @(@(-5,-5),@(5,-6),@(5,6),@(-5,5))
    $checkInside = @(@(-3,0),@(0,2),@(4,-1))
    $marks = [Collections.Generic.List[object]]::new()
    foreach ($column in 0..3) {
        $markX = 337 + $column * 113.5
        for ($y=219; $y -le 466; $y+=2) {
            if (-not (Test-AuctionAgentYellow $Bitmap ($markX-11) $y) -or -not (Test-AuctionAgentYellow $Bitmap $markX ($y+11))) { continue }
            $ring = @($anchors | Where-Object { Test-AuctionAgentYellow $Bitmap ($markX+$_[0]) ($y+$_[1]) }).Count
            if ($ring -lt 6) { continue }
            $inside = @($checkInside | Where-Object { Test-AuctionAgentYellow $Bitmap ($markX+$_[0]) ($y+$_[1]) }).Count
            $outside = @($darkInside | Where-Object { -not (Test-AuctionAgentYellow $Bitmap ($markX+$_[0]) ($y+$_[1])) }).Count
            if ($inside -lt 2 -or $outside -lt 3) { continue }
            $marks.Add([pscustomobject]@{ X=$markX; Y=$y; Column=$column; Score=$ring+$inside+$outside })
        }
    }
    $ordered = @($marks | Sort-Object Score -Descending)
    if ($ordered.Count -eq 0) { return }
    $best = $ordered[0]
    if (@($ordered | Where-Object { $_.Column -ne $best.Column -or [math]::Abs($_.Y-$best.Y) -gt 8 }).Count -gt 0) { return }
    $best
}

# Coarse color signatures of verified portraits in the player's own roster slot.
# Role identity was checked against the selected marker or the red own-skill banner.
$script:AuctionAgentPortraits = @{
    '菲欧妮'=@(2048,2713,3821,2985,3531,4077,2183,802,3805,3821,2985,4077,3821,3531,
    3549,3259,3804,3548,3805,3805,3820,819,1348,3258,3531,4078,2986,2712,3512,4057,3805,3531,4078,3260,2439,
    4078,4078,4078,3788,3259,4094,4073,3259,4078,4078,4078,4078,4078,4078,4078,4094,4078,4078,4078,4078,
    4078,4078,4078,4078,4078,4078,4078,3804)
    '叶瞬光'=@(2576,2148,2951,3805,2693,2693,1619,529,2148,4078,3787,2950,2676,2420,1859,2968,4077,3531,2951,
        2677,2404,529,1059,1347,3805,3258,2711,2679,2951,3173,4095,4094,4094,4094,3208,4060,4077,4078,
        4094,4094,4078,4094,3805,4077,4078,4094,4094,4094,4094,2167,3532,4094,4094,4094,4094,4094,2440,
        4094,4094,4094,4078,4094,4094)
}

function Get-AuctionAgentFromOwnPortrait {
    param($Bitmap)
    $signature = @(
        foreach ($y in 119,125,131,137,143,149,155,161,167) {
            foreach ($x in 79,85,91,97,103,109,115) {
                $red=0; $green=0; $blue=0
                foreach ($dy in -1..1) {
                    foreach ($dx in -1..1) {
                        $pixel = $Bitmap.GetPixel([int](($x+$dx)*$Bitmap.Width/1280),[int](($y+$dy)*$Bitmap.Height/720))
                        $red += $pixel.R; $green += $pixel.G; $blue += $pixel.B
                    }
                }
                [int]([math]::Floor($red/144)*256 + [math]::Floor($green/144)*16 + [math]::Floor($blue/144))
            }
        }
    )
    $matches = @(
        foreach ($candidate in $script:AuctionAgentPortraits.GetEnumerator()) {
            $difference = 0
            for ($i=0; $i -lt $signature.Count; $i++) {
                foreach ($offset in 0,4,8) { $difference += [math]::Abs((($signature[$i]-shr $offset)-band 15)-(($candidate.Value[$i]-shr $offset)-band 15)) }
            }
            if ($difference / ($signature.Count*3) -le 0.52) { $candidate.Key }
        }
    )
    if ($matches.Count -eq 1) { $matches[0] }
}

function Read-AuctionAgentSelection {
    param($Bitmap,$Engine,[AllowEmptyString()][string]$Text='', [switch]$InMatch)
    if ($Text) {
        $clean = $Text.Normalize([Text.NormalizationForm]::FormKC) -replace '\s',''
        if ($clean -match '^(?:当前|已选|已選|已确认|已確認)(?:代理人|角色)[:：]?(?<name>[\p{L}·]{1,16})[。]?$') {
            $alias = $Matches.name -replace '·',''
            $name = $script:AuctionAgentNames[$alias]
            if ($name) { Get-AuctionAgentMetadata $name 'ExplicitSelection' $clean }
        }
        return
    }
    if ($null -eq $Bitmap) { return }
    if ($InMatch) {
        $bannerBadge = Get-AuctionLiveSourceRectangle $Bitmap 196 166 23 24
        if ($Engine -and (Test-AuctionLivePixels $Bitmap $bannerBadge OwnBadge) -gt 0.16) {
            $banner = Read-AuctionLiveArea $Bitmap $Engine 61 159 122 29 4
            $skill = ($banner.Text -replace '\s','') -replace '^品类(?:囤|揭)?示$','品类揭示'
            $own = @($script:AuctionAgentPassives.GetEnumerator() | Where-Object { $skill -eq $_.Value.Title })
            if ($own.Count -eq 1) { Get-AuctionAgentMetadata $own[0].Key 'OwnSkillBanner' $skill; return }
        }
        $name = Get-AuctionAgentFromOwnPortrait $Bitmap
        if ($name) { Get-AuctionAgentMetadata $name 'OwnPortraitVerified' 'Own roster slot' }
        return
    }
    if ($null -eq $Engine) { return }
    $header = Read-AuctionLiveArea $Bitmap $Engine 226 134 148 36 3.8
    if (($header.Text -replace '\s','') -match '角[色邑](?:选择|選擇|选)') {
        $marker = Get-AuctionAgentCheckedMarker $Bitmap
        if ($null -eq $marker) { return }
        $label = Read-AuctionLiveArea $Bitmap $Engine ([int](246+$marker.Column*113.8)) ([int]($marker.Y+84)) 94 31 4
        $alias = ($label.Text -replace '[\s·]','').Normalize([Text.NormalizationForm]::FormKC)
        $name = $script:AuctionAgentNames[$alias]
        if (-not $name) { return }
        $title = ''
        $description = ''
        if (-not $script:AuctionAgentPassives.ContainsKey($name)) {
            $details = Read-AuctionLiveArea $Bitmap $Engine 750 223 292 191 3.2
            $detailName = ($details.Lines[0].Text -replace '[\s·]','')
            if ($script:AuctionAgentNames[$detailName] -eq $name) {
                $title = ($details.Lines | Where-Object { $_.Y -gt 65 -and $_.Y -lt 106 }).Text -join ''
                $description = ($details.Lines | Where-Object Y -ge 106).Text -join ''
            }
        }
        Get-AuctionAgentMetadata $name 'SelectionCheck' $alias $title $description
        return
    }
    $badge = Read-AuctionLiveArea $Bitmap $Engine 1148 494 86 35 4
    $skill = ($badge.Text -replace '\s','') -replace '^顧外线索$','额外线索'
    $own = @($script:AuctionAgentPassives.GetEnumerator() | Where-Object { $skill -eq $_.Value.Title })
    if ($own.Count -ne 1) { return }
    $lobby = Read-AuctionLiveArea $Bitmap $Engine 246 379 763 46 2.5
    if (($lobby.Text -replace '\s','') -match '大众|大眾|新贵|新貴|富豪') {
        $matchButton = Read-AuctionLiveArea $Bitmap $Engine 1076 661 150 43 3.5
        if (($matchButton.Text -replace '\s','') -notmatch '匹配') { return }
        Get-AuctionAgentMetadata $own[0].Key 'LobbyOwnSkill' $skill
    }
}

function Read-AuctionRevealedCard {
    param($Option)
    if (-not $Option.WonOrRevealed -or $Option.Available -or $Option.Text -match '[?？]' -or
        $Option.Scope -notin 'All','Quality','Category','Area' -or $Option.Kind -ne 'Statistic') { return }
    $rows = @(Read-AuctionClueRecordText $Option.Text)
    if ($rows.Count -ne 1 -or $rows[0].Id -ne "$($Option.Scope)|$($Option.Key)|$($Option.Metric)") { return }
    $rows[0].Source = 'Card'
    $rows[0]
}

function Read-AuctionLiveClues {
    param([Parameter(Mandatory)]$Bitmap,[Parameter(Mandatory)]$Engine,$DigitsEngine,
        [ValidateSet('purchase','rare','public','early','auction','settled','unknown')][string]$Stage='unknown')
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $options = [Collections.Generic.List[object]]::new()
    $earlyFee = $null
    $earlyAvailable = $false
    $purchased = $null
    $purchaseLimit = $null
    $trace = [Collections.Generic.List[string]]::new()
    $readySeats = [Collections.Generic.List[int]]::new()
    $amountEngine = if ($DigitsEngine) { $DigitsEngine } else { $Engine }
    if ($Stage -eq 'unknown') {
        $heading = Read-AuctionLiveArea $Bitmap $Engine 445 15 382 52
        $trace.Add([string]$heading.Text)
        $Stage = Get-AuctionLivePhase -Text $heading.Text
    }
    if ($Stage -in 'purchase','rare','public','early') {
        # OCR the narrow text areas together. Their per-slot coordinates avoid
        # treating player bid badges or the buy button as part of a clue title.
        $atlas = [Drawing.Bitmap]::new(334,279,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
        try {
            $graphics = [Drawing.Graphics]::FromImage($atlas)
            try {
                $graphics.Clear([Drawing.Color]::FromArgb(27,26,25))
                for ($slot=0; $slot -lt 3; $slot++) {
                    $source = Get-AuctionLiveSourceRectangle $Bitmap 900 (166 + $slot*145) 306 62
                    $target = [Drawing.Rectangle]::new(8,(8 + $slot*84),306,62)
                    $graphics.DrawImage($Bitmap,$target,$source,[Drawing.GraphicsUnit]::Pixel)
                }
                $source = Get-AuctionLiveSourceRectangle $Bitmap 906 602 172 29
                $graphics.DrawImage($Bitmap,[Drawing.Rectangle]::new(8,248,172,29),$source,[Drawing.GraphicsUnit]::Pixel)
            } finally { $graphics.Dispose() }
            $panel = Read-AuctionBitmapText -Bitmap $atlas -Engine $Engine -Scale 3.5
            $colorPass = $null
            # Only retry revealed quantity lines missing a rank. Question-mark
            # options must remain unknown if a colored quality letter is absent.
            if (($panel.Text -replace '\s','') -match '为\d{1,3}[件格相]') {
                [AuctionTycoonCapture.ScreenTools]::ApplyColorTextMask($atlas)
                $colorPass = Read-AuctionBitmapText -Bitmap $atlas -Engine $Engine -Scale 3.5
            }
        } finally { $atlas.Dispose() }
        $footer = (($panel.Lines | Where-Object Y -ge 245).Text -join '') -replace '\s',''
        if ($Stage -eq 'purchase' -and $footer -match '已[购購][^\d]?(?<n>[0-2])\s*[/／]\s*(?<max>[12])') {
            $purchased = [int]$Matches.n
            $purchaseLimit = [int]$Matches.max
        }
        for ($slot=0; $slot -lt 3; $slot++) {
            $lines = @($panel.Lines | Where-Object { $_.Y -ge $slot*84 -and $_.Y -lt ($slot*84 + 76) } | Sort-Object Y,X)
            $raw = ($lines.Text -join ' ').Trim()
            if (-not $raw) { continue }
            $parsed = ConvertFrom-AuctionLiveClueText -Text $raw
            # A missing glyph in 平均单…价值 can flip the denominator. Re-read
            # just that title at a different scale, keeping the first pass's
            # original digits and requiring the same group on both readings.
            if ($parsed.Scope -ne 'Unknown' -and $parsed.Text -match '平均单#?价值') {
                foreach ($scale in 4,3.5) {
                    $detail = Read-AuctionLiveArea $Bitmap $Engine 900 (166+$slot*145) 306 62 $scale
                    $other = ConvertFrom-AuctionLiveClueText ($detail.Lines.Text -join '')
                    if ($other.Scope -eq $parsed.Scope -and $other.Key -eq $parsed.Key -and $other.Text -match '平均单[件格]价值') {
                        $parsed = ConvertFrom-AuctionLiveClueText ($parsed.Text -replace '平均单#?价值',$Matches[0])
                        break
                    }
                }
            }
            $button = Get-AuctionLiveSourceRectangle $Bitmap 1085 (266 + $slot*145) 91 20
            $check = Get-AuctionLiveSourceRectangle $Bitmap 1128 (219 + $slot*145) 67 67
            $active = (Test-AuctionLivePixels $Bitmap $button White) -gt 0.028
            $hasCheck = (Test-AuctionLivePixels $Bitmap $check Green) -gt 0.11
            if ($hasCheck -and $colorPass -and $parsed.Scope -eq 'Unknown' -and $parsed.Text -notmatch '[?？]') {
                $retry = @($colorPass.Lines | Where-Object { $_.Y -ge $slot*84 -and $_.Y -lt ($slot*84 + 76) } | Sort-Object Y,X)
                $other = ConvertFrom-AuctionLiveClueText ($retry.Text -join '')
                if ($parsed.Text -match '为(\d{1,3}[件格])[。·!]?$') {
                    $result = $Matches[1]
                    if ($other.Scope -eq 'Quality' -and $other.Metric -eq $parsed.Metric -and $other.Text -match "为$result[。·!]?$") {
                        $parsed = $other
                    }
                }
            }
            $cost = $null
            $currentPrice = $null
            $ownLeading = $false
            if ($Stage -in 'purchase','rare' -and -not $hasCheck) {
                $cost = Read-AuctionLiveCoin $Bitmap $amountEngine 981 (259 + $slot*145) 70 35
                if ($null -eq $cost -and $active) {
                    $cost = Read-AuctionLiveCoin $Bitmap $amountEngine 978 (256 + $slot*145) 75 40
                }
            }
            if ($Stage -eq 'rare' -and -not $hasCheck) {
                $bidderBadge = Get-AuctionLiveSourceRectangle $Bitmap 906 (229+$slot*145) 19 20
                if ((Test-AuctionLivePixels $Bitmap $bidderBadge Badge) -gt 0.12) {
                    $currentPrice = Read-AuctionLiveCoin $Bitmap $amountEngine 926 (226+$slot*145) 68 30
                    if ($null -ne $cost -and $currentPrice -ge $cost) {
                        $currentPrice = Read-AuctionLiveCoin $Bitmap $amountEngine 933 (229+$slot*145) 54 23
                        if ($currentPrice -ge $cost) { $currentPrice = $null }
                    }
                    $ownLeading = $null -ne $currentPrice -and (Test-AuctionLivePixels $Bitmap $bidderBadge OwnBadge) -gt 0.13
                }
            }
            if ($parsed.Kind -eq 'Unknown' -and $null -eq $cost -and -not $hasCheck) { continue }
            $options.Add([pscustomobject]@{
                Slot=$slot+1; Text=$parsed.Text; Kind=$parsed.Kind; Scope=$parsed.Scope; Key=$parsed.Key; Metric=$parsed.Metric
                RevealCount=$parsed.RevealCount; Cost=$cost; PriceSource=if ($Stage -eq 'rare') { 'NextClueBid' } else { 'Purchase' }
                Available=($Stage -in 'purchase','rare') -and $active -and -not $hasCheck -and $null -ne $cost
                CurrentPrice=$currentPrice; OwnLeading=$ownLeading
                WonOrRevealed=$hasCheck; Bounds=(Get-AuctionLiveSourceRectangle $Bitmap 769 (158+$slot*145) 441 137)
            })
            $trace.Add("$($slot+1) $($parsed.Text) $cost")
        }
        if ($Stage -ne 'early') {
            $earlyButton = Get-AuctionLiveSourceRectangle $Bitmap 600 661 96 29
            $earlyAvailable = (Test-AuctionLivePixels $Bitmap $earlyButton White) -gt 0.044
            if ($earlyAvailable) {
                $earlyFee = Read-AuctionLiveCoin $Bitmap $amountEngine 435 655 105 42
                if ($null -eq $earlyFee) { $earlyAvailable = $false }
            }
        }
        if ($Stage -in 'purchase','public','early') {
            foreach ($seat in 2..4) {
                $ready = Get-AuctionLiveSourceRectangle $Bitmap 118 (213+($seat-2)*113) 27 25
                if ((Test-AuctionLivePixels $Bitmap $ready Green) -gt 0.105) { $readySeats.Add($seat) }
            }
        }
    }
    [pscustomobject]@{
        Options=$options.ToArray(); EarlyFee=$earlyFee; EarlyAvailable=$earlyAvailable; Stage=$Stage
        Purchased=$purchased; PurchaseLimit=$purchaseLimit; ReadySeats=$readySeats.ToArray()
        Text=($trace -join "`n"); ElapsedMs=$watch.ElapsedMilliseconds
    }
}
