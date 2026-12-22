# Run with Windows PowerShell 5.1. These deterministic cases use no OCR packs.
$ErrorActionPreference = 'Stop'
$directory = Join-Path (Split-Path -Parent $PSScriptRoot) 'app'
. (Join-Path $directory 'ClueEvidence.ps1')
. (Join-Path $directory 'LiveClues.ps1')

function Assert-ClueResult {
    param([string]$Text,[string]$Id,[string]$Raw)
    $rows = @(Read-AuctionClueEvidence -Text $Text -Mode Record)
    if ($rows.Count -ne 1 -or $rows[0].Id -ne $Id -or $rows[0].Raw -ne $Raw -or $rows[0].Source -ne 'Record') {
        throw "Expected $Id=$Raw from $Text, got $($rows.Id)=$($rows.Raw)"
    }
}

Assert-ClueResult '所有物品平均单格价值为16,691.67。' 'All||TileMean' '16,691.67'
Assert-ClueResult '所有藏品的单格平均价值为12,345.60' 'All||TileMean' '12,345.60'
Assert-ClueResult '盲盒内所有藏品的每格平均单价为16.69K' 'All||TileMean' '16.69K'
Assert-ClueResult '全部物品的平钧单相价佰为12，500.00' 'All||TileMean' '12,500.00'
Assert-ClueResult "所有物品的平均单`n格价值为`n6,001.20" 'All||TileMean' '6,001.20'
Assert-ClueResult '所有物品的平均单件价值为22,700' 'All||ItemMean' '22,700'
Assert-ClueResult '所有藏品的平均单格介值为12,345.60' 'All||TileMean' '12,345.60'
Assert-ClueResult '所有藏品的单格平匀价值为12,345.60' 'All||TileMean' '12,345.60'
Assert-ClueResult "工翱资撼品的平均单件价值为16，`n691．67·" 'Category|工业物资|ItemMean' '16,691.67'
Assert-ClueResult '所占相恰好为4相的撼品，其平均单件价值为12，850·' 'Area|4|ItemMean' '12,850'
Assert-ClueResult '所有S趿撼品的占相为43相。' 'Quality|S|Tiles' '43'
Assert-ClueResult '个人索，所有C撼品的数0为20件。' 'Quality|C|Count' '20'
Assert-ClueResult '所有B级物品的总数量为0件。' 'Quality|B|Count' '0'
foreach ($name in '工业物资','战术装备','日用服饰','收藏纪念','珠宝饰品','音像文件') {
    $damaged = $name.Remove(1,1)
    Assert-ClueResult "$($damaged)类藏品的平均单格价值为18,040.50" "Category|$name|TileMean" '18,040.50'
}

foreach ($invalid in '所有物品的平均单价值为56,000', '所有物品的平均单?价值为56,000',
    '所有物品的平均单格价值为? 购买6000', '所有蕕品的总占格为43格。',
    '所有藏品平均价值：65,000', '所有物品平均单件价值为1,02', '随机显示1件物品的价值为12000',
    '所有物品平均单格价值为3,500.20费用6000', '所有占格恰好为7格的藏品，其平均单件价值为2300',
    '所有物品的平均单格价值为15,OOO', '所有A品的占格为???格。') {
    if (@(Read-AuctionClueRecordText $invalid).Count) { throw "Unexpected evidence from $invalid" }
}

$option = ConvertFrom-AuctionLiveClueText '所有物品的平均单格价值为16,691.67。'
$option | Add-Member -NotePropertyMembers @{WonOrRevealed=$false; Available=$true; Cost=6000}
if (Read-AuctionRevealedCard $option) { throw 'Unpurchased card counted' }
$option.Available=$false
$option.WonOrRevealed=$true
$card = Read-AuctionRevealedCard $option
if ($card.Id -ne 'All||TileMean' -or $card.Raw -ne '16,691.67' -or $card.Source -ne 'Card') { throw 'Missing checked card' }
$option.Text = '所有物品平均单格价值为？购买6000'
if (Read-AuctionRevealedCard $option) { throw 'Question mark or fee counted as a result' }
$option.Text = '所有物品的平均单件价值为16,691.67'
if (Read-AuctionRevealedCard $option) { throw 'Denominator mismatch accepted' }

$record = @(
    [pscustomobject]@{ Text='的平均单格价值为16，'; X=210; Y=8; Height=17 }
    [pscustomobject]@{ Text='所有物品'; X=110; Y=10; Height=16 }
    [pscustomobject]@{ Text='691.67。'; X=75; Y=31; Height=16 }
    [pscustomobject]@{ Text='所有C级藏品的总数量为20件。'; X=70; Y=57; Height=17 }
)
$facts = @(Read-AuctionClueEvidence -Lines $record -Mode Record)
if ($facts.Count -ne 2 -or $facts.Id -notcontains 'All||TileMean' -or $facts.Raw -notcontains '16,691.67' -or
    $facts.Id -notcontains 'Quality|C|Count') { throw 'Mixed OCR fragments across record rows' }

$lines = @(
    [pscustomobject]@{ Text='件数'; X=95; Y=10; Width=30; Height=16 }
    [pscustomobject]@{ Text='总价值'; X=200; Y=10; Width=40; Height=16 }
    [pscustomobject]@{ Text='占相薮'; X=420; Y=10; Width=40; Height=16 }
)
$headers = Get-AuctionClueTableColumns $lines
if ($headers.Step -ne 110 -or $headers.Metrics[2] -ne 'ItemMean') { throw 'Missing table header misaligned the columns' }
'Clue recognition tests passed.'
