# Run with Windows PowerShell 5.1. No OCR installation or screenshots required.
$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot '..\app'
if (-not ('AuctionTycoon.DiscretePrice' -as [type])) {
    Add-Type -Path @('DiscretePrice.cs','BoardPacking.cs','ScenarioSearch.cs' | ForEach-Object { Join-Path $app $_ })
}
foreach ($file in 'Model','ClueEvidence','Fusion','Scenarios','AdvisorSession') { . (Join-Path $app "$file.ps1") }
$catalog = Import-Csv -LiteralPath (Join-Path $app 'auction-catalog.csv') -Encoding UTF8
$boardCatalog = [AuctionTycoonAdvisor.BoardCatalogEntry[]]@(foreach ($e in $catalog) {
    [AuctionTycoonAdvisor.BoardCatalogEntry]@{Width=$e.Width;Height=$e.Height;Category=$e.Category;Quality=$e.Quality;Price=$e.Value}
})

function Assert-Estimate {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
}

function Measure-TestBox {
    param([string]$Text,[string]$Board='',[hashtable]$Fields=@{},[int]$Floor=0)
    $facts = @(Read-AuctionClueEvidence -Text $Text)
    $items = @(ConvertFrom-AuctionBoardNotes $Board)
    $layout = Get-AuctionBoardPackingResult -Items $items -Facts $facts -Fields $Fields -BoardCatalog $boardCatalog -AssumeTailOnly $true
    $box = Get-AuctionFusedEvidence -Fields $Fields -Facts $facts -BoardItems $items -Packing $layout -Catalog $catalog -MinimumValue $Floor -IncludeScenarioInputs
    if ($box.Warnings.Count) { throw ($box.Warnings -join ' / ') }
    $box
}

# Synthetic rounded means derived from a 39-item, 99-cell box worth 3,475,350.
# The exact total is not supplied to the solver.
$perCell = '所有物品平均单格价值为35,104.55。'
$perItem = '所有物品平均单件价值为89,111.54。'
Assert-Estimate ((Read-AuctionScreenFields $perCell).Fields.TileMean -eq '35,104.55') 'Whole-screen field reader lost the per-cell mean.'
$box = Measure-TestBox $perCell 'R9C3 B 1x1'
Assert-Estimate (($box.ScopeResults.All.Tiles -join ',') -eq '99,110') 'Hidden prefix or printed mean precision was ignored.'
Assert-Estimate ($box.Low -eq 3475350 -and $box.High -eq 3861500) 'Wrong cell-price bounds.'
Assert-Estimate (($box.ScopeResults.All.PriceGrid(45) -join ',') -eq '3475350,3861500') 'Fallback pricing filled an impossible gap.'
$dist = Get-AuctionValuationScenarios -Fusion $box -Fields @{} -Catalog $catalog -Room '富豪场' -Seed 43
Assert-Estimate ($dist.Scenarios.Count -gt 0 -and @($dist.Scenarios | Where-Object Value -notin 3475350,3861500).Count -eq 0) 'Bid model reintroduced rejected amounts.'

$top = Measure-TestBox $perCell 'R9C3 有' -Floor 3475351
Assert-Estimate ($top.Low -eq 3861500 -and $top.High -eq 3861500) 'Reference floor must select the next reachable amount.'
$limited = Measure-TestBox $perCell "R9C3 有`nR10C2 空"
Assert-Estimate ($limited.Low -eq 3475350 -and $limited.High -eq 3475350) 'Confirmed empty tail was ignored.'
$exact = Measure-TestBox "$perCell`n$perItem" 'R9C3 B 1x1'
Assert-Estimate ($exact.Low -eq 3475350 -and $exact.High -eq 3475350 -and
    ($exact.ScopeResults.All.Counts -join ',') -eq '39' -and ($exact.ScopeResults.All.Tiles -join ',') -eq '99') 'Means were not joined on the same total.'

$area = Measure-TestBox '所有占格恰好为4格的藏品，其平均单件价值为12,850。'
Assert-Estimate ($area.ScopeResults['Area:4'].Counts[0] -eq 2 -and $area.Low -eq 25700) 'No single 4-cell item costs 12,850. The pair 25,000 + 700 is feasible.'
$step = Measure-TestBox '所有占格恰好为4格的藏品，其平均单件价值为101,260。'
Assert-Estimate (($step.ScopeResults['Area:4'].Counts -join ',') -eq '5,10,15,20,25,30') 'An integral card mean gained spurious counts.'
$industrial = Measure-TestBox '工业物资藏品平均单件价值为16,691.67。' -Fields @{ItemCount='39'}
Assert-Estimate (($industrial.ScopeResults['Category:工业物资'].Counts -join ',') -eq '6,12,18,24,30,36') 'Non-contiguous counts were lost.'
Assert-Estimate ((Format-AuctionQuantityCandidates (1..12 | ForEach-Object { $_*6 })) -eq '6/12/18/…/72') 'Spaced counts presented as a continuous range.'
$fallback = @(New-AuctionRangeScenarios 20001 39999 20001 39999 $null $null 50)
Assert-Estimate ($fallback[0].Value -eq 20050 -and $fallback[-1].Value -eq 39950 -and
    -not @($fallback | Where-Object { $_.Value % 50 }).Count) 'Reference-only fallback is off the catalog price grid.'
$group = "工业物资藏品平均单件价值为450。`n工业物资藏品平均单格价值为300。"
$multiple = Measure-TestBox $group -Fields @{ItemCount='5'}
$part = $multiple.ScopeResults['Category:工业物资']
Assert-Estimate (($part.Counts -join ',') -eq '2,4' -and ($part.Tiles -join ',') -eq '3,6' -and -not $part.Allows(2,6,900)) 'Category quantity pairs were lost.'
$single = Measure-TestBox "$group`n日用服饰藏品总件数为2件。" -Fields @{ItemCount='5'}
$part = $single.ScopeResults['Category:工业物资']
Assert-Estimate (($part.Counts -join ',') -eq '2' -and ($part.Tiles -join ',') -eq '3' -and $part.Low -eq 900 -and $part.High -eq 900) 'Other categories did not constrain the remaining box.'

# An amount inside the min/max interval and divisible by the global price
# unit can still be unreachable, even above the old seven-item search cap.
$question = [AuctionTycoon.PriceQuestion]::new()
$question.Hidden = @([AuctionTycoon.PriceOption]::new(1,100),[AuctionTycoon.PriceOption]::new(1,300),[AuctionTycoon.PriceOption]::new(1,450))
$question.Count=9; $question.ItemAverage=116.67; $question.ItemUnit=0.005; $question.PriceStep=50
Assert-Estimate (-not [AuctionTycoon.DiscretePrice]::Solve($question).Feasible) 'Impossible nine-item total of 1,050 was accepted.'
$question.ItemAverage=122.22
Assert-Estimate ([AuctionTycoon.DiscretePrice]::Solve($question).Low -eq 1100) 'Feasible nine-item total was rejected.'

# Repeated display of the K abbreviation must not erase a precise card.
$script:auctionSession = @{Facts=@{};LastFacts=@{};Warnings=@{};Board=@{};LastBoard=@{};PreviousFields=@{};StaticFields=@{}}
foreach ($source in 'Table','Card','Table') {
    $raw = if ($source -eq 'Card') { '16,691.67' } else { '16.69K' }
    $fact = New-AuctionClueEvidence Category 工业物资 ItemMean $raw $source
    1..2 | ForEach-Object { Add-AuctionSessionEvidence ([pscustomobject]@{Fields=@{};Facts=@($fact);BoardItems=@()}) }
}
Assert-Estimate ($script:auctionSession.Facts['Category|工业物资|ItemMean'].Raw -eq '16,691.67') 'More precise reading was overwritten.'

$script:auctionSession.Facts.Clear()
$script:auctionSession.Catalog=$catalog
$script:auctionSession.BoardCatalog=$boardCatalog
$script:auctionSession.ReferenceFields=@{}
$script:auctionSession.ReferenceFloor=0
$frame = [pscustomobject]@{Fields=@{}; Room='富豪场'; Facts=@(Read-AuctionClueEvidence -Text $perCell)
    BoardItems=@(ConvertFrom-AuctionBoardNotes 'R9C3 B 收藏纪念 1x1')}
1..2 | ForEach-Object { Add-AuctionSessionEvidence $frame }
$analysis=Get-AuctionSessionAnalysis $frame
Assert-Estimate ($analysis.Fusion.Low -eq 3475350 -and $analysis.EvidenceWarnings.Count -gt 0) 'Bad icon removed a confirmed position.'
$frame.Facts=@(Read-AuctionClueEvidence -Text $perItem)
1..2 | ForEach-Object { Add-AuctionSessionEvidence $frame }
$analysis=Get-AuctionSessionAnalysis $frame
Assert-Estimate ($analysis.KnownClues['All||Count'] -eq '39' -and $analysis.KnownClues['All||Tiles'] -eq '99' -and
    $analysis.KnownClues['All||Value'] -eq '3475350') 'Inferred quantities did not reach clue ranking.'

# Recorded positions and clues from BV1KikCzdEZe at 14:47, 15:11 and 15:15.
# No price or information from the settlement is passed to the model.
$boardText = @'
R1C1 A 1x2
R1C2 A
R1C4 A 3x2
R1C8 A
R1C9 A
R1C11 A
R2C7 A 战术装备 2x3
R2C9 B
R2C10 A 日用服饰 1x2
R3C1 A
R3C4 A 珠宝饰品
R3C5 A
R3C6 S
R3C9 S 战术装备 1x1
R3C11 Z 1x2
R3C12 A 1x1
R4C2 A 日用服饰 3x2
R4C9 A 战术装备
R4C12 B
R5C1 A
R5C5 S 珠宝饰品 2x1
R5C7 C 珠宝饰品
R5C11 S 2x3
R6C2 C 工业物资
R6C4 S
R6C6 A
R7C3 C
R7C5 S 1x2
R7C7 A
R7C9 S 收藏纪念 1x2
R7C10 A
R8C6 C
R8C7 C 日用服饰 2x1
R8C11 C
R8C12 B 珠宝饰品 1x1
'@
$clueText = "所有占格恰好为4格的藏品，其平均单件价值为12,850。`n工业物资藏品的平均单件价值为16,691.67。"
$fields = @{ItemCount=39; TierCountC=8; TierCountB=3; TierCountA=20; TierCountS=7; TierCountZ=1; TierTilesZ=2}
$box = Measure-TestBox $clueText $boardText $fields 1198050
Assert-Estimate ($box.VisibleCount -eq 35 -and $box.ScopeResults.All.Allows(39,99,3475350)) 'Real settlement dropped.'
Assert-Estimate (($box.ScopeResults['Category:工业物资'].Counts -join ',') -eq '6,12,18,24') 'Incompatible counts retained.'
$dist = Get-AuctionValuationScenarios -Fusion $box -Fields $fields -Catalog $catalog -Room '富豪场' -Seed 42
Assert-Estimate ($dist.CompatibleSamples -gt 0) 'Unable to reuse a verified 39-item layout.'
foreach ($row in $dist.JointScenarios) {
    $signals = $row.Signals
    Assert-Estimate ($signals['All||Count'] -eq 39 -and $signals['All||Tiles'] -in 96..104 -and
        $signals['Category|工业物资|ItemMean'] -eq 16691.67 -and $signals['Area|4|ItemMean'] -eq 12850 -and
        $signals['Quality|Z|Tiles'] -eq 2 -and $signals['Quality|S|Count'] -eq 7) 'Joint sample violates evidence.'
}
Write-Output 'Valuation tests passed.'
