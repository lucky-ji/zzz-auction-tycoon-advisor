param([switch]$SmokeTest,[string]$ReplayFile)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw '请用 Start-Advisor.cmd 启动 Windows PowerShell 5.1。' }
Add-Type -AssemblyName System.Drawing,System.Windows.Forms

$bootstrap = {
    param($directory)
    $ErrorActionPreference = 'Stop'
    $models = @('DiscretePrice.cs','BoardPacking.cs','ScenarioSearch.cs' | ForEach-Object { Join-Path $directory $_ })
    Add-Type -Path $models
    foreach ($source in 'Capture.ps1','Model.ps1','ClueEvidence.ps1','ClueCapture.ps1','Fusion.ps1','Scenarios.ps1','LiveClues.ps1','AuctionStats.ps1','AutoGameCapture.ps1','OutcomeModel.ps1','EvidenceReminder.ps1','AdvisorSession.ps1') {
        . (Join-Path $directory $source)
    }
    Initialize-AuctionAdvisorSession
}

if ($SmokeTest) {
    . $bootstrap $PSScriptRoot
    $fact = @(Read-AuctionClueEvidence -Text '所有占格恰好为4格的藏品，其平均单件价值为101,260。')
    if ($fact.Count -ne 1) { throw 'Clue scope parsing failed.' }
    $makeFrame = {
        param($Stage,$Phase,$Fields,$Facts)
        [pscustomobject]@{ Stage=$Stage; Phase=$Phase; Fields=$Fields; Facts=$Facts; BoardItems=@()
            CaptureStatus='ready'; Room='大众场'; Round='1'; Agent=$null; ClueOptions=@(); OpponentBids=@(); TrustedFields=@($Fields.Keys) }
    }
    $read = & $makeFrame 'clues' 'public' @{} $fact
    [void](ConvertTo-AuctionAdvisorSnapshot -Frame $read)
    [void](ConvertTo-AuctionAdvisorSnapshot -Frame $read)
    $buy = & $makeFrame 'auction' 'final' @{
        CurrentBid='400000'; Increment='20000'; Attempts='3'; Balance='10000000'; SpentShown='35000'; Countdown='12'
     } @()
    $buy.OpponentBids = @(
        [pscustomobject]@{Id='2P';PlayerId='2P';Bid=400000;CurrentBid=400000;IsSelf=$false}
        [pscustomobject]@{Id='3P';PlayerId='3P';Bid=0;CurrentBid=0;IsSelf=$false}
        [pscustomobject]@{Id='4P';PlayerId='4P';Bid=0;CurrentBid=0;IsSelf=$false}
    )
    $check = ConvertTo-AuctionAdvisorSnapshot -Frame $buy
    if ($check.Facts.Count -ne 1 -or $check.BoundLow -ne 506300 -or $check.Frame.Fields.NextBid -ne '420000') {
        throw 'Automatic session did not retain facts or derive the current legal bid.'
    }
    if ($check.Plan.Actions.Count -lt 2 -or $check.NumSamples -lt 5) { throw 'Outcome comparison is unavailable.' }
    $range = @{ReferenceLow='1000000'; ReferenceHigh='1400000'; Countdown='11'}
    $unconfirmed = & $makeFrame 'auction' 'auction' $range @()
    $unconfirmed.TrustedFields = @()
    $check = ConvertTo-AuctionAdvisorSnapshot -Frame $unconfirmed
    if (-not $check.AwaitingFloor -or $check.Estimate -or $check.Plan.Recommended.TargetBid) {
        throw 'A new reference floor must be checked before publishing a lower estimate or bid.'
    }
    $confirmed = & $makeFrame 'auction' 'auction' $range @()
    $confirmed.TrustedFields = @()
    $check = ConvertTo-AuctionAdvisorSnapshot -Frame $confirmed
    if ($check.ReferenceFloor -ne 1000000 -or $check.BoundLow -lt 1000000 -or $check.Estimate.Low -lt 1000000 -or
        @($script:auctionSession.LastRoll.Distribution.Scenarios | Where-Object Value -lt 1000000).Count -gt 0) {
        throw 'The confirmed reference floor was not carried through the valuation.'
    }
    $check = ConvertTo-AuctionAdvisorSnapshot -Frame (& $makeFrame 'auction' 'auction' @{} @())
    if ($check.ReferenceFloor -ne 1000000 -or $check.Estimate.Low -lt 1000000) {
        throw 'The confirmed reference floor was lost on an unreadable frame.'
    }
    if ($ReplayFile) {
        Clear-AuctionAdvisorRound
        $script:auctionSession.Room=''; $script:auctionSession.Agent=$null; $script:auctionSession.Stage='unknown'
        $fixture = Read-AuctionAdvisorSnapshot -ReplayFile $ReplayFile
        if ($fixture.Frame.CaptureStatus -ne 'ready') { throw 'Full-window replay could not recognize the game.' }
        $fixture.Frame | Select-Object Stage,Phase,Room,Round,CaptureStatus,ElapsedMs
    }
    'Auction Tycoon Advisor automatic smoke test passed.'
    return
}

# Match the capture worker's physical coordinates before any WinForms HWND is created.
. (Join-Path $PSScriptRoot 'Capture.ps1')
Initialize-AuctionCapture
[Windows.Forms.Application]::EnableVisualStyles()
[Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$paper = [Drawing.Color]::FromArgb(239,243,250)
$surface = [Drawing.Color]::White
$ink = [Drawing.Color]::FromArgb(18,36,53)
$subtle = [Drawing.Color]::FromArgb(74,95,114)
$accent = [Drawing.Color]::FromArgb(0,105,96)
$tint = [Drawing.Color]::FromArgb(218,244,237)
$line = [Drawing.Color]::FromArgb(213,224,234)
$stripe = [Drawing.Color]::FromArgb(247,250,253)
$navy = [Drawing.Color]::FromArgb(20,32,52)
$lightInk = [Drawing.Color]::FromArgb(201,220,231)
$gold = [Drawing.Color]::FromArgb(255,215,139)
$positive = [Drawing.Color]::FromArgb(0,105,76)
$negative = [Drawing.Color]::FromArgb(171,44,53)
$font = [Drawing.Font]::new('Microsoft YaHei UI',10)
$small = [Drawing.Font]::new('Microsoft YaHei UI',9)
$strong = [Drawing.Font]::new('Microsoft YaHei UI',10,[Drawing.FontStyle]::Bold)
$titleFont = [Drawing.Font]::new('Microsoft YaHei UI',17,[Drawing.FontStyle]::Bold)
$decisionFont = [Drawing.Font]::new('Microsoft YaHei UI',17,[Drawing.FontStyle]::Bold)
$amountFont = [Drawing.Font]::new('Microsoft YaHei UI',24,[Drawing.FontStyle]::Bold)
$metricFont = [Drawing.Font]::new('Microsoft YaHei UI',13,[Drawing.FontStyle]::Bold)
$hudFont = [Drawing.Font]::new('Microsoft YaHei UI',12,[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
$developerGitHub = 'https://github.com/lucky-ji'

function New-DisplayLabel {
    param([string]$Text,[Drawing.Font]$Font=$font,[Drawing.Color]$Color=$ink)
    $control = [Windows.Forms.Label]::new()
    $control.Text=$Text; $control.Font=$Font; $control.ForeColor=$Color
    $control.Dock='Fill'; $control.Margin=[Windows.Forms.Padding]::new(0); $control.UseMnemonic=$false
    $control
}

function New-DisplayText {
    $box = [Windows.Forms.TextBox]::new()
    $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars='Vertical'; $box.Dock='Fill'
    $box.Margin=[Windows.Forms.Padding]::new(0); $box.BorderStyle='None'
    $box.BackColor=$surface; $box.ForeColor=$ink; $box.Font=$font
    $box
}

function New-AdvisorButton {
    param([string]$Text,[switch]$Primary)
    $button=[Windows.Forms.Button]::new()
    $button.Text=$Text; $button.Dock='Fill'; $button.Font=$strong
    $button.Margin=[Windows.Forms.Padding]::new(6,5,0,5)
    $button.FlatStyle='Flat'; $button.FlatAppearance.BorderColor=$line
    $button.BackColor=$surface; $button.ForeColor=$ink
    $button.FlatAppearance.MouseOverBackColor=$tint
    if ($Primary) {
        $button.FlatAppearance.BorderSize=0; $button.BackColor=$accent; $button.ForeColor=$surface
        $button.FlatAppearance.MouseOverBackColor=[Drawing.Color]::FromArgb(0,85,79)
    }
    $button
}

function New-AdvisorGrid {
    $grid=[AuctionAdvisorUi.BufferedGrid]::new()
    $grid.Dock='Fill'; $grid.Margin=[Windows.Forms.Padding]::new(0); $grid.ReadOnly=$true
    $grid.AllowUserToAddRows=$false; $grid.AllowUserToDeleteRows=$false; $grid.RowHeadersVisible=$false
    $grid.AllowUserToResizeRows=$false; $grid.AutoSizeRowsMode='AllCells'
    $grid.BorderStyle='None'; $grid.BackgroundColor=$surface; $grid.GridColor=$line
    $grid.CellBorderStyle='SingleHorizontal'; $grid.ColumnHeadersBorderStyle='None'
    $grid.EnableHeadersVisualStyles=$false; $grid.ColumnHeadersHeightSizeMode='AutoSize'
    $grid.ColumnHeadersDefaultCellStyle.BackColor=$paper; $grid.ColumnHeadersDefaultCellStyle.ForeColor=$subtle
    $grid.ColumnHeadersDefaultCellStyle.Font=$strong
    $grid.ColumnHeadersDefaultCellStyle.Padding=[Windows.Forms.Padding]::new(5,4,5,4)
    $grid.ColumnHeadersDefaultCellStyle.WrapMode='True'
    $grid.DefaultCellStyle.BackColor=$surface; $grid.AlternatingRowsDefaultCellStyle.BackColor=$stripe
    $grid.DefaultCellStyle.ForeColor=$ink; $grid.DefaultCellStyle.Font=$font
    $grid.DefaultCellStyle.Padding=[Windows.Forms.Padding]::new(5,5,5,5)
    $grid.DefaultCellStyle.WrapMode='True'; $grid.DefaultCellStyle.Alignment='TopLeft'
    $grid.DefaultCellStyle.SelectionBackColor=$tint; $grid.DefaultCellStyle.SelectionForeColor=$ink
    $grid.SelectionMode='FullRowSelect'; $grid.MultiSelect=$false
    $grid.ScrollBars='Both'; $grid.ShowCellToolTips=$true
    $grid
}

function New-AdvisorTextSection {
    param([string]$Heading,[Windows.Forms.Control]$Content)
    $section=[Windows.Forms.TableLayoutPanel]::new()
    $section.BackColor=$surface; $section.Dock='Fill'; $section.Margin=[Windows.Forms.Padding]::new(0)
    $section.Padding=[Windows.Forms.Padding]::new(14,5,12,9)
    $section.ColumnCount=1; $section.RowCount=2
    [void]$section.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    [void]$section.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    $header=New-DisplayLabel $Heading $strong $accent
    $header.TextAlign='MiddleLeft'; $header.AutoSize=$true
    $header.Margin=[Windows.Forms.Padding]::new(0,4,0,5)
    $section.Controls.Add($header,0,0)
    $section.Controls.Add($Content,0,1)
    $section
}

Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;
namespace AuctionAdvisorUi
{
    public sealed class BufferedGrid : DataGridView
    {
        public BufferedGrid() { DoubleBuffered = true; }
    }

    public sealed class BufferedLayout : TableLayoutPanel
    {
        public BufferedLayout() { DoubleBuffered = true; }
    }

    public static class TextViewport
    {
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern IntPtr SendMessage(IntPtr handle, int message, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")]
        private static extern bool RedrawWindow(IntPtr handle, IntPtr rect, IntPtr region, uint flags);

        public static int FirstLine(IntPtr handle)
        {
            return SendMessage(handle, 0x00CE, IntPtr.Zero, IntPtr.Zero).ToInt32();
        }

        public static void MoveToLine(IntPtr handle, int firstLine)
        {
            SendMessage(handle, 0x00B6, IntPtr.Zero, new IntPtr(firstLine - FirstLine(handle)));
        }

        public static void SetText(TextBox box, string text)
        {
            if (box.Text == text) return;
            if (!box.IsHandleCreated) { box.Text = text; return; }
            IntPtr handle = box.Handle;
            int firstLine = FirstLine(handle);
            int start = box.SelectionStart;
            int length = box.SelectionLength;
            bool visible = box.Visible;
            if (visible) SendMessage(handle, 0x000B, IntPtr.Zero, IntPtr.Zero); // WM_SETREDRAW
            try
            {
                box.Text = text;
                start = Math.Min(start, box.TextLength);
                box.Select(start, Math.Min(length, box.TextLength - start));
                MoveToLine(handle, firstLine);
            }
            finally
            {
                if (visible)
                {
                    SendMessage(handle, 0x000B, new IntPtr(1), IntPtr.Zero);
                    RedrawWindow(handle, IntPtr.Zero, IntPtr.Zero, 0x0405); // Invalidate text and scrollbar.
                }
            }
        }
    }
}
'@

function Set-AdvisorReadout {
    param([Windows.Forms.TextBox]$Control,[string]$Text)
    [AuctionAdvisorUi.TextViewport]::SetText($Control,$Text)
}

function Set-AdvisorTableWidths {
    param([Windows.Forms.DataGridView]$Grid,[switch]$WrapActions)
    if ($Grid.ClientSize.Width -le 0) { return }
    $visible=@($Grid.Columns | Where-Object Visible)
    $minimums=@{}
    $minimum=0; $weight=0
    foreach ($column in $visible) {
        $header=[Windows.Forms.TextRenderer]::MeasureText($column.HeaderText,$Grid.ColumnHeadersDefaultCellStyle.Font)
        $cellWidth=if ($WrapActions -and $column.Index -eq 0) {
            [Windows.Forms.TextRenderer]::MeasureText('查看完整操作内容',$Grid.DefaultCellStyle.Font).Width + 16
        } else {
            $column.GetPreferredWidth('AllCellsExceptHeader',$true)
        }
        $minimums[$column.Index]=[math]::Max($column.MinimumWidth,[math]::Max($header.Width+14,$cellWidth))
        $minimum+=$minimums[$column.Index]
        $weight+=$column.FillWeight
    }
    $space=[math]::Max(0,$Grid.ClientSize.Width - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - $minimum - 1)
    $Grid.SuspendLayout()
    try {
        foreach ($column in $visible) {
            $width=$minimums[$column.Index] + [int][math]::Floor($space*$column.FillWeight/$weight)
            if ($column.Width -ne $width) { $column.Width=$width }
        }
    } finally { $Grid.ResumeLayout() }
}

function Format-AdvisorNumber {
    param($Amount,[switch]$Signed)
    if ($null -eq $Amount -or [string]::IsNullOrWhiteSpace([string]$Amount)) { return '—' }
    if ($Signed -and $Amount -gt 0) { return '+{0:N0}' -f $Amount }
    '{0:N0}' -f $Amount
}

function Format-AdvisorProbability {
    param($Probability)
    if ($null -eq $Probability) { return '—' }
    '{0:P0}' -f $Probability
}

function Format-AdvisorEvidence {
    param($Snapshot)
    $labels = @{ Count='件数'; Tiles='占格'; Value='价值'; ItemMean='单件均价'; TileMean='每格均价'; HighestQuality='最高品质' }
    $valuation = @(
        if ($null -ne $Snapshot.ReferenceFloor) {
            '本局已确认的游戏参考下限 {0}' -f (Format-AdvisorNumber $Snapshot.ReferenceFloor)
        }
        if (-not $Snapshot.AwaitingFloor -and $null -ne $Snapshot.BoundLow -and $null -ne $Snapshot.BoundHigh) {
            '线索与布局推算的上下限 {0}–{1}' -f (Format-AdvisorNumber $Snapshot.BoundLow),(Format-AdvisorNumber $Snapshot.BoundHigh)
        }
        if ($Snapshot.Quantities) {
            ''
            '件数与占格推算（斜线分隔候选值）'
            $Snapshot.Quantities
            ''
        }
        if ($Snapshot.Method) { "$($Snapshot.Method) · $($Snapshot.NumCompatible) 个联合样本" }
        if ($Snapshot.RoomPrior) { "$($Snapshot.RoomPrior.Name) · $($Snapshot.RoomPrior.Basis)" }
        foreach ($rarity in @($Snapshot.RaritySummary | Where-Object Quality -in 'S','Z')) {
            '{0}级 · 至少有一件的情景占比 {1} · 情景件数 {2}–{3}' -f $rarity.Quality,
                (Format-AdvisorProbability $rarity.AtLeastOne),$rarity.LowCount,$rarity.HighCount
        }
    )
    $facts = foreach ($fact in $Snapshot.Facts) {
        $scope = switch ($fact.Scope) {
            'All' {'全箱'} 'Quality' {"$($fact.Key)级"} 'Area' {"$($fact.Key) 格藏品"} default {$fact.Key}
        }
        $source = switch ($fact.Source) { Record {'记录'} Table {'表格'} Card {'已揭晓线索卡'} default {$fact.Source} }
        "$scope · $($labels[$fact.Metric]) $($fact.Raw) · $source"
    }
    $pieces = foreach ($piece in $Snapshot.Board) {
        if ($piece.Kind -in '有','空') { "$($piece.Id) · $($piece.Kind)"; continue }
        $size = if ($piece.IsAnchor) { '虚线锚点 · 尺寸未知' }
            elseif ($piece.Width -gt 0 -and $piece.Height -gt 0) { "实线轮廓 $($piece.Width)×$($piece.Height)" } else { '轮廓待揭晓' }
        @($piece.Id,$piece.Quality,$piece.Category,$size | Where-Object { $_ }) -join ' · '
    }
    $lines=@($valuation)
    if ($facts) { $lines += @('', '已确认线索') + @($facts) }
    if ($pieces) { $lines += @('', '轮廓识别') + @($pieces) }
    if ($Snapshot.Trace) { $lines += @('', '约束与组合推导') + @($Snapshot.Trace | Where-Object { $_ }) }
    $lines -join [Environment]::NewLine
}

$form = [Windows.Forms.Form]::new()
$form.Text='拍卖大亨决策助手'
$windowIcon=$null
if ($PSScriptRoot) {
    $iconPath=Join-Path $PSScriptRoot 'auction-advisor.ico'
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $windowIcon=[Drawing.Icon]::new($iconPath)
        $form.Icon=$windowIcon
    }
}
$form.Font=$font; $form.AutoScaleMode='Dpi'; $form.BackColor=$paper
$form.StartPosition='Manual'; $form.TopMost=$true
$form.ClientSize=[Drawing.Size]::new(990,690)
$form.MinimumSize=[Drawing.Size]::new(625,460)
$game = Get-Process -Name ZenlessZoneZero,ZenlessZoneZeroCN -ErrorAction SilentlyContinue | Where-Object MainWindowHandle | Select-Object -First 1
$gameScreen = if ($game) { [Windows.Forms.Screen]::FromHandle($game.MainWindowHandle) } else { [Windows.Forms.Screen]::PrimaryScreen }
$display = @([Windows.Forms.Screen]::AllScreens | Where-Object DeviceName -ne $gameScreen.DeviceName | Select-Object -First 1)
if ($display.Count -eq 0) { $display=@($gameScreen) }
$workArea=$display[0].WorkingArea
$form.Location=[Drawing.Point]::new($workArea.Left+12,[math]::Max($workArea.Top+12,$workArea.Bottom-$form.Height-12))

$layout=[AuctionAdvisorUi.BufferedLayout]::new()
$layout.Dock='Fill'; $layout.Padding=[Windows.Forms.Padding]::new(18,11,18,16); $layout.ColumnCount=1; $layout.RowCount=5
[void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',58))
[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',36))
[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',150))
[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',0))
[void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
$form.Controls.Add($layout)

$toolbar=[Windows.Forms.TableLayoutPanel]::new()
$toolbar.Dock='Fill'; $toolbar.ColumnCount=3; $toolbar.RowCount=1; $toolbar.Margin=[Windows.Forms.Padding]::new(0)
[void]$toolbar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
[void]$toolbar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',108))
[void]$toolbar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',92))
$title=New-DisplayLabel '拍卖大亨决策助手' $titleFont
$title.TextAlign='MiddleLeft'; $title.AutoEllipsis=$true
$pause=New-AdvisorButton '暂停识别'
$compact=New-AdvisorButton '小窗' -Primary
$toolbar.Controls.Add($title,0,0); $toolbar.Controls.Add($pause,1,0); $toolbar.Controls.Add($compact,2,0)
$layout.Controls.Add($toolbar,0,0)
$status=New-DisplayLabel '正在启动整窗自动识别…' $strong $subtle
$status.TextAlign='MiddleLeft'; $status.AutoEllipsis=$true
$layout.Controls.Add($status,0,1)

$summary=[AuctionAdvisorUi.BufferedLayout]::new()
$summary.Dock='Fill'; $summary.BackColor=$navy; $summary.Margin=[Windows.Forms.Padding]::new(0,0,0,10)
$summary.Padding=[Windows.Forms.Padding]::new(17,10,17,6)
$summary.RowCount=3; $summary.ColumnCount=2
[void]$summary.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
[void]$summary.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',0))
[void]$summary.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',43))
[void]$summary.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',31))
[void]$summary.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
$decision=New-DisplayLabel '等待游戏画面' $decisionFont $surface
$decision.TextAlign='MiddleLeft'; $decision.AutoEllipsis=$true
$helpTip=[Windows.Forms.ToolTip]::new()
$helpTip.ShowAlways=$true; $helpTip.AutoPopDelay=15000
$helpTip.SetToolTip($title,$title.Text)
$interval=New-DisplayLabel '' $font $lightInk
$interval.TextAlign='MiddleLeft'; $interval.AutoEllipsis=$true
$next=New-DisplayLabel '' $font $lightInk
$next.AutoEllipsis=$true
$amount=New-DisplayLabel '' $amountFont $gold
$amount.TextAlign='MiddleRight'; $amount.AutoEllipsis=$true
$amountCaption=New-DisplayLabel '' $small $lightInk
$amountCaption.TextAlign='TopRight'
$summary.Controls.Add($decision,0,0); $summary.Controls.Add($interval,0,1); $summary.Controls.Add($next,0,2)
$summary.SetColumnSpan($next,2)
$summary.Controls.Add($amount,1,0); $summary.Controls.Add($amountCaption,1,1)
$layout.Controls.Add($summary,0,2)

$metrics=[Windows.Forms.TableLayoutPanel]::new()
$metrics.Dock='Fill'; $metrics.Margin=[Windows.Forms.Padding]::new(0,0,0,10)
$metrics.RowCount=1; $metrics.ColumnCount=4
[void]$metrics.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
$metricCards=foreach ($index in 0..3) {
    [void]$metrics.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',25))
    $card=[Windows.Forms.TableLayoutPanel]::new()
    $card.Dock='Fill'; $card.BackColor=$surface; $card.ColumnCount=1; $card.RowCount=2
    $card.Padding=[Windows.Forms.Padding]::new(10,5,10,5)
    $card.Margin=[Windows.Forms.Padding]::new(0,0,$(if ($index -lt 3) { 8 } else { 0 }),0)
    [void]$card.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
    [void]$card.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
    $caption=New-DisplayLabel '' $small $subtle
    $caption.AutoSize=$true
    $value=New-DisplayLabel '' $metricFont
    $value.TextAlign='MiddleLeft'; $value.AutoEllipsis=$true
    $card.Controls.Add($caption,0,0); $card.Controls.Add($value,0,1)
    $metrics.Controls.Add($card,$index,0)
    [pscustomobject]@{Panel=$card;Caption=$caption;Value=$value}
}
$metrics.Visible=$false
$layout.Controls.Add($metrics,0,3)

$tabs=[Windows.Forms.TabControl]::new(); $tabs.Dock='Fill'
$tabs.Margin=[Windows.Forms.Padding]::new(0); $tabs.SizeMode='Fixed'; $tabs.ItemSize=[Drawing.Size]::new(106,36)
$tabs.Multiline=$true
$tabs.DrawMode='OwnerDrawFixed'; $tabs.HotTrack=$true
$tabBackground=[Drawing.SolidBrush]::new($paper)
$tabSelected=[Drawing.SolidBrush]::new($surface)
$tabMarker=[Drawing.SolidBrush]::new($accent)
$tabs.Add_DrawItem({
    param($sender,$eventArgs)
    $rect=$sender.GetTabRect($eventArgs.Index)
    $selected=$eventArgs.Index -eq $sender.SelectedIndex
    $eventArgs.Graphics.FillRectangle($(if ($selected) {$tabSelected} else {$tabBackground}),$rect)
    [Windows.Forms.TextRenderer]::DrawText($eventArgs.Graphics,$sender.TabPages[$eventArgs.Index].Text,
        $(if ($sender.Tag) {$sender.Tag} else {$font}),$rect,$(if ($selected) {$accent} else {$subtle}),
        [Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, NoPrefix')
    if ($selected) { $eventArgs.Graphics.FillRectangle($tabMarker,$rect.Left+8,$rect.Bottom-3,$rect.Width-16,3) }
})
$strategies=[Windows.Forms.TabPage]::new('操作比较'); $evidence=[Windows.Forms.TabPage]::new('线索与估值')
$statistics=[Windows.Forms.TabPage]::new('对局统计'); $diagnostics=[Windows.Forms.TabPage]::new('识别诊断')
$about=[Windows.Forms.TabPage]::new('关于')
foreach ($tab in @($strategies,$evidence,$statistics,$diagnostics,$about)) {
    $tab.BackColor=$surface; $tab.Padding=[Windows.Forms.Padding]::new(8)
    [void]$tabs.TabPages.Add($tab)
}
$layout.Controls.Add($tabs,0,4)

$planLayout=[Windows.Forms.TableLayoutPanel]::new()
$planLayout.Dock='Fill'; $planLayout.ColumnCount=1; $planLayout.RowCount=2
[void]$planLayout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
[void]$planLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',63))
[void]$planLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',37))
$strategies.Controls.Add($planLayout)
$table=New-AdvisorGrid
foreach ($heading in '操作','目标金额','获拍概率','净赚概率','亏损概率','期望净收益','推荐指数','线索价值') { [void]$table.Columns.Add($heading,$heading) }
foreach ($column in 6,7) { $table.Columns[$column].Visible=$false }
$table.Columns[0].MinimumWidth=110
$table.Columns[0].Frozen=$true
$operationWeights=230,113,93,93,93,124,98,103
foreach ($column in 0..7) {
    $table.Columns[$column].SortMode='NotSortable'
    $table.Columns[$column].FillWeight=$operationWeights[$column]
}
foreach ($column in 1..7) {
    $table.Columns[$column].MinimumWidth=66
    $table.Columns[$column].DefaultCellStyle.Alignment='TopRight'
    $table.Columns[$column].DefaultCellStyle.WrapMode='False'
    $table.Columns[$column].HeaderCell.Style.Alignment='MiddleRight'
}
$table.Columns[1].MinimumWidth=101; $table.Columns[5].MinimumWidth=96; $table.Columns[7].MinimumWidth=78
$table.Columns[1].DefaultCellStyle.Font=$strong

$table.Add_Resize({ Set-AdvisorTableWidths $table -WrapActions })
$planLayout.Controls.Add($table,0,0)
$planDetails=New-DisplayText
$planSection=New-AdvisorTextSection '操作依据' $planDetails
$planSection.BackColor=$stripe; $planDetails.BackColor=$stripe
$planSection.GetControlFromPosition(0,0).Dispose()
$planLink=[Windows.Forms.LinkLabel]::new()
$planLink.Text='查看完整操作依据'; $planLink.Font=$strong; $planLink.LinkColor=$accent
$planLink.LinkBehavior='HoverUnderline'; $planLink.AutoSize=$true
$planLink.Margin=[Windows.Forms.Padding]::new(0,4,0,5)
$planSection.Controls.Add($planLink,0,0)
$planLayout.Controls.Add($planSection,0,1)
$readEvidence=New-DisplayText; $evidence.Controls.Add((New-AdvisorTextSection '本局线索与估值' $readEvidence))
$readDiagnostics=New-DisplayText; $diagnostics.Controls.Add((New-AdvisorTextSection '识别字段与原文' $readDiagnostics))
$statsLayout=[Windows.Forms.TableLayoutPanel]::new()
$statsLayout.Dock='Fill'; $statsLayout.ColumnCount=2; $statsLayout.RowCount=3
[void]$statsLayout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',100))
[void]$statsLayout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute',110))
[void]$statsLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute',38))
[void]$statsLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',62))
[void]$statsLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',38))
$statistics.Controls.Add($statsLayout)
$statsTotals=New-DisplayLabel '等待本次运行的第一局结算' $strong
$statsTotals.TextAlign='MiddleLeft'; $statsTotals.AutoEllipsis=$true
$resetStats=New-AdvisorButton '重置统计'
$statsLayout.Controls.Add($statsTotals,0,0); $statsLayout.Controls.Add($resetStats,1,0)
$statsTable=New-AdvisorGrid
foreach ($label in '局次','场次','结果','计入花费','净收益','收益率','实际箱值','估值区间') { [void]$statsTable.Columns.Add($label,$label) }
foreach ($column in $statsTable.Columns) { $column.SortMode='NotSortable' }
$statsTable.Columns[0].FillWeight=50
foreach ($column in 3..7) {
    $statsTable.Columns[$column].DefaultCellStyle.Alignment='TopRight'
    $statsTable.Columns[$column].DefaultCellStyle.WrapMode='False'
    $statsTable.Columns[$column].HeaderCell.Style.Alignment='MiddleRight'
}
$statsTable.Add_Resize({ Set-AdvisorTableWidths $statsTable })
$statsLayout.Controls.Add($statsTable,0,1); $statsLayout.SetColumnSpan($statsTable,2)
$statsDetails=New-DisplayText
$statsFoot=New-AdvisorTextSection '估值复盘与场次汇总' $statsDetails
$statsFoot.BackColor=$stripe; $statsDetails.BackColor=$stripe
$statsLayout.Controls.Add($statsFoot,0,2); $statsLayout.SetColumnSpan($statsFoot,2)

$aboutLayout=[Windows.Forms.TableLayoutPanel]::new()
$aboutLayout.Dock='Fill'; $aboutLayout.Padding=[Windows.Forms.Padding]::new(14,8,14,8)
$aboutLayout.ColumnCount=1; $aboutLayout.RowCount=3
[void]$aboutLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
[void]$aboutLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
[void]$aboutLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
$about.Controls.Add($aboutLayout)

if ($developerGitHub) {
    $credit=[Windows.Forms.FlowLayoutPanel]::new()
    $credit.Dock='Fill'; $credit.AutoSize=$true; $credit.AutoSizeMode='GrowAndShrink'
    $credit.Margin=[Windows.Forms.Padding]::new(0)
    $developerLabel=New-DisplayLabel '开发者' $strong
    $developerLabel.Dock='None'; $developerLabel.AutoSize=$true
    $developerLabel.Margin=[Windows.Forms.Padding]::new(0,0,9,0)
    $profileLink=[Windows.Forms.LinkLabel]::new()
    $profileLink.Text=($developerGitHub -replace '^https://',''); $profileLink.LinkColor=$accent
    $profileLink.VisitedLinkColor=$accent; $profileLink.Font=$font; $profileLink.AutoSize=$true
    $profileLink.Margin=[Windows.Forms.Padding]::new(0)
    $profileLink.Add_LinkClicked({ Start-Process -FilePath $developerGitHub })
    $credit.Controls.Add($developerLabel); $credit.Controls.Add($profileLink)
    $aboutLayout.Controls.Add($credit,0,0)
}

$manualHeading=New-DisplayLabel '使用说明与许可证' $strong $accent
$manualHeading.AutoSize=$true; $manualHeading.Margin=[Windows.Forms.Padding]::new(0,9,0,6)
$aboutLayout.Controls.Add($manualHeading,0,1)
$manualReader=New-DisplayText
$manualReader.AccessibleName='使用说明与许可证'; $manualReader.WordWrap=$true
$manualReader.BackColor=$stripe
$manualPath=Join-Path $PSScriptRoot '使用说明.txt'
$manualText=if (Test-Path -LiteralPath $manualPath -PathType Leaf) {
    [IO.File]::ReadAllText($manualPath,[Text.Encoding]::UTF8)
} else { '找不到内置使用说明。请重新获取程序。' }
$notices=foreach ($notice in 'LICENSE','THIRD_PARTY_NOTICES.md') {
    $path=Join-Path $PSScriptRoot $notice
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        $path=Join-Path (Split-Path -Parent $PSScriptRoot) $notice
    }
    if (Test-Path -LiteralPath $path -PathType Leaf) { [IO.File]::ReadAllText($path,[Text.Encoding]::UTF8).TrimEnd() }
}
$manualReader.Text=(@($manualText.TrimEnd()) + @($notices)) -join ([Environment]::NewLine + [Environment]::NewLine)
$aboutLayout.Controls.Add($manualReader,0,2)

$phases=@{
    selection='选择代理人'; 'agent-selection'='选择代理人'; lobby='拍卖大厅'; room='选择场次'
    purchase='购买个人线索'; public='公共线索'; rare='珍贵线索拍卖'; early='提前竞拍'
    final='最终拍卖'; auction='最终拍卖'; settled='结算'; evidence='已有线索'; 'clue-panel'='已有线索'
    clues='收集线索'; 'clue-pending'='阶段待确认'; transition='回合切换中'; unknown='等待拍卖画面'
}
$captureMessages=@{
    'game-not-found'='等待绝区零窗口，启动游戏后会自动连接'
    minimized='游戏窗口已最小化，恢复后会自动继续'
    covered='投影画面被遮挡，切回游戏后会自动继续'
    'unsupported-layout'='已连接游戏，等待可识别的拍卖界面'
    'capture-failed'='暂时无法读取游戏画面，正在重试'
}
$ui=@{Paused=$false;Reviewing=$false;Mode='full';Actions=@();Notes=@();Metrics=@();ActionOrder='';StatsSignature=''; ResetStatistics=$false;RenderingActions=$false
    Snapshot=$null;CaptureGeneration=0;AdviceDeadline=0L;FullLocation=$form.Location;FullSize=$form.ClientSize;GameBounds=[Drawing.Rectangle]::Empty}

function Render-AuctionStats {
    param($Stats)
    if ($null -eq $Stats) { return }
    $rows = @($Stats.Records | Where-Object { $_ })
    $fingerprint = $rows | ConvertTo-Json -Compress -Depth 4
    if ($ui.StatsSignature -eq "$($Stats.Matches)|$fingerprint") { return }
    $ui.StatsSignature="$($Stats.Matches)|$fingerprint"
    $statsTotals.Text=if ($Stats.Matches -eq 0) { '等待本次运行的第一局结算' } else {
        '已结算 {0} 局 · 净收益 {1} · 汇总收益率 {2} · 收益待确认 {3} 局' -f
            $Stats.Matches,(Format-AdvisorNumber $Stats.Net -Signed),(Format-AdvisorProbability $Stats.Rate),$Stats.UnknownCount
    }
    $helpTip.SetToolTip($statsTotals,$statsTotals.Text)
    $firstRow=$statsTable.FirstDisplayedScrollingRowIndex; $horizontal=$statsTable.HorizontalScrollingOffset
    $selected=$statsTable.CurrentRow.Tag
    $ui.RenderingStats=$true
    try {
        $statsTable.Rows.Clear()
        $selectedIndex=-1
        for ($index=0; $index -lt $rows.Count; $index++) {
            $record=$rows[$index]
            $result=if ($record.IsWinner -eq $true) {'获拍'} elseif ($record.IsWinner -eq $false) {'未获拍'} else {'待确认'}
            $rate=if ($record.Cost -gt 0 -and $null -ne $record.Net) { [decimal]$record.Net / $record.Cost }
            $coverage=if ($null -eq $record.ForecastCovered) { '—' } elseif ($record.ForecastCovered) { '覆盖实值' } else { '超出区间' }
            $row=$statsTable.Rows.Add([object[]]@(($index+1),$record.Room,$result,(Format-AdvisorNumber $record.Cost),
                (Format-AdvisorNumber $record.Net -Signed),(Format-AdvisorProbability $rate),(Format-AdvisorNumber $record.LotValue),$coverage))
            $statsTable.Rows[$row].Tag=$record
            foreach ($cell in $statsTable.Rows[$row].Cells) { $cell.ToolTipText=[string]$cell.Value }
            if ($record.Net -gt 0) { $statsTable.Rows[$row].Cells[4].Style.ForeColor=$positive }
            elseif ($null -ne $record.Net -and $record.Net -lt 0) { $statsTable.Rows[$row].Cells[4].Style.ForeColor=$negative }
            if ($null -ne $record.ForecastCovered) { $statsTable.Rows[$row].Cells[7].Style.ForeColor=if ($record.ForecastCovered) { $positive } else { $negative } }
            if ($selected -and $selected.MatchId -eq $record.MatchId) { $selectedIndex=$row }
        }
        if ($rows.Count -gt 0) {
            if ($selectedIndex -lt 0) { $selectedIndex=$rows.Count-1 }
            $statsTable.CurrentCell=$statsTable.Rows[$selectedIndex].Cells[0]
        }
    } finally { $ui.RenderingStats=$false }
    $ui.StatsTotals=$Stats
    Set-AdvisorTableWidths $statsTable
    if ($firstRow -ge 0 -and $firstRow -lt $statsTable.RowCount -and $statsTable.DisplayedRowCount($true) -gt 0) {
        $statsTable.FirstDisplayedScrollingRowIndex=$firstRow
    }
    $statsTable.HorizontalScrollingOffset=$horizontal
    Show-AdvisorStatsDetail
    Update-AdvisorTextLayout
}

function Format-AdvisorForecastSummary {
    param($Stats)
    if ($Stats.ForecastMatches -le 0) { return '暂无可比估值' }
    '实值落在区间内 {0}/{1} 局 · 相对误差中位数 {2}' -f
        $Stats.ForecastHits,$Stats.ForecastMatches,(Format-AdvisorProbability $Stats.ForecastMedianRelativeError)
}

function Show-AdvisorStatsDetail {
    if ($ui.RenderingStats -or -not $ui.StatsTotals) { return }
    $record=$statsTable.CurrentRow.Tag
    $detail=@(
        if ($record) {
            if ($record.Forecast) {
                '第 {0} 局 · 赛前估值中位 {1} · 区间 {2}–{3}' -f
                    ($statsTable.CurrentRow.Index+1),(Format-AdvisorNumber $record.Forecast.Median),
                    (Format-AdvisorNumber $record.Forecast.Low),(Format-AdvisorNumber $record.Forecast.High)
                '实际箱值 {0} · 绝对误差 {1} · 相对误差 {2}' -f (Format-AdvisorNumber $record.LotValue),
                    (Format-AdvisorNumber $record.ForecastError),(Format-AdvisorProbability $record.ForecastRelativeError)
            } else { "第 $($statsTable.CurrentRow.Index+1) 局 · 未记录可用的终拍估值" }
        }
        "全场次 · $(Format-AdvisorForecastSummary $ui.StatsTotals)"
    )
    $groups=foreach ($entry in $ui.StatsTotals.Rooms.GetEnumerator()) {
        $room=$entry.Value
        if ($room.Matches -gt 0) {
            '{0} · {1} 局 · 净收益 {2} · 收益率 {3} · {4}' -f $entry.Key,$room.Matches,(Format-AdvisorNumber $room.Net -Signed),
                (Format-AdvisorProbability $room.Rate),(Format-AdvisorForecastSummary $room)
        }
    }
    Set-AdvisorReadout $statsDetails (($detail + @($groups)) -join [Environment]::NewLine)
}
$statsTable.Add_CurrentCellChanged({ Show-AdvisorStatsDetail })
$resetStats.Add_Click({ $ui.ResetStatistics=$true; $resetStats.Enabled=$false })

function Show-AdvisorHeadline {
    param($Action,[string]$Phase,[string]$Fallback='继续观察当前画面')
    $headline=if ($Action) { $Action.Name } else { $Fallback }
    $hasTarget=$Action -and $Action.Available -ne $false -and $Action.TargetBid -gt 0
    $number=if ($hasTarget) { Format-AdvisorNumber $Action.TargetBid } else { '' }
    $caption='目标出价'
    if ($Action.Id -match '^clue:(?<slot>\d+)$') {
        $slot=$Matches.slot
        $headline=if ($Phase -eq 'rare') { "竞价线索 $slot" } else { "购买线索 $slot" }
        $caption=if ($Phase -eq 'rare') { '线索报价' } else { '线索费用' }
    } elseif ($Action.Id -eq 'hold') { $caption='当前领先价' }
    elseif ($Action.Id -eq 'minimum') { $headline='按最低档出价' }
    elseif ($Action.Id -match '^jump(?<levels>\d+)$') { $headline="加价 $($Matches.levels) 档" }
    $amount.Text=$number
    $amountCaption.Text=if ($hasTarget -and $ui.Mode -ne 'hud') { $caption } else { '' }
    $decision.Text=if ($ui.Mode -eq 'hud' -and $hasTarget) {
        switch -Regex ($Action.Id) {
            '^minimum$' { '最低档出价'; break }
            '^hold$' { '保持领先'; break }
            '^jump' { '加价至'; break }
            default { $headline }
        }
    } else { $headline }
    $decision.Tag=(@($headline,$(if ($hasTarget) { "$caption $number" }) | Where-Object { $_ }) -join ' · ')
    Set-AdvisorControlTip $amount (@($caption,$number | Where-Object { $hasTarget -and $_ }) -join ' ')
}

function Clear-AdvisorAdvice {
    param([string]$Headline,[string]$StatusText)
    $status.Text=$StatusText
    $status.ForeColor=$subtle
    $ui.AdviceCurrent=$false
    $ui.AdviceDeadline=0L
    $ui.HudStatus=$Headline
    if ($ui.Mode -eq 'hud') { $title.Text=$ui.HudStatus; $title.ForeColor=$subtle }
    Show-AdvisorHeadline -Fallback $Headline
    $interval.Text=''; $next.Text=''; $next.Tag=''; $ui.ShortHint=''
    $ui.Actions=@(); $ui.Notes=@(); $ui.Metrics=@(); $ui.MetricsText=''; $ui.CompactMetrics=''; $ui.EstimateText=''; $ui.ActionOrder=''
    if ($table.RowCount -gt 0) {
        $ui.RenderingActions=$true
        try { $table.Rows.Clear() } finally { $ui.RenderingActions=$false }
    }
    if ($planDetails.TextLength) { $planDetails.Clear() }
    if ($planReadout.TextLength) { $planReadout.Clear() }
    $planReadoutLayout.Visible=$false; $planLayout.Visible=$true
    Update-AdvisorTextLayout
}

function Clear-ExpiredAdvisorAdvice {
    if ($ui.AdviceDeadline -eq 0 -or [Diagnostics.Stopwatch]::GetTimestamp() -lt $ui.AdviceDeadline) { return $false }
    Clear-AdvisorAdvice '等待新画面' '上一帧的终拍倒计时已到，等待游戏画面更新…'
    $true
}

function Get-AdvisorMetrics {
    param($Snapshot)
    $frame=$Snapshot.Frame
    if ($frame.Phase -in 'transition','clue-pending','unknown') { return }
    $fields=$frame.Fields
    $labels=switch ($frame.Stage) {
        'auction' { [ordered]@{ CurrentBid='当前最高价'; NextBid='最低报价'; Attempts='剩余出价'; Cost='已付费用' } }
        'clues'   { [ordered]@{ Attempts='剩余出价'; Cost='已付费用' } }
        'settled' { [ordered]@{ LotValue='实际盲盒价值'; WinnerCost='获拍者花费' } }
    }
    foreach ($key in $labels.Keys) {
        $number=0L
        $reading=if ($key -eq 'NextBid') { $Snapshot.Plan.MinimumBid } else { $fields[$key] }
        $known=[long]::TryParse([string]$reading,[ref]$number) -and $number -ge 0
        if ($frame.Stage -eq 'clues' -and -not $known) { continue }
        $value=if (-not $known) { '待确认' }
            elseif ($key -eq 'CurrentBid' -and $number -eq 0) { '尚无出价' }
            elseif ($key -eq 'Attempts') { "$number 次" }
            else { Format-AdvisorNumber $number }
        [pscustomobject]@{ Caption=$labels[$key]; Value=$value; Known=$known }
    }
    if ($frame.Stage -eq 'clues') {
        [pscustomobject]@{ Caption='已确认线索'; Value="$(@($Snapshot.Facts | Where-Object { $_ }).Count) 条"; Known=$true }
        [pscustomobject]@{ Caption='已识别轮廓'; Value="$(@($Snapshot.Board | Where-Object { $_ }).Count) 件"; Known=$true }
    }
}

function Update-AdvisorMetricsLayout {
    param([int]$Width,[int]$HeightBudget)
    $count=$ui.Metrics.Count
    $minWidth=0
    $height=0
    if ($ui.MetricsApplied -cne $ui.MetricsText) {
        for ($index=0; $index -lt $metricCards.Count; $index++) {
            $card=$metricCards[$index]
            $card.Panel.Visible=$index -lt $count
            $metrics.ColumnStyles[$index].Width=if ($index -lt $count) { 100/$count } else { 0 }
            if ($index -ge $count) { continue }
            $item=$ui.Metrics[$index]
            $card.Caption.Text=$item.Caption
            $card.Value.Text=$item.Value
            $card.Value.ForeColor=if ($item.Known) { $ink } else { $subtle }
        }
        $ui.MetricsApplied=$ui.MetricsText
    }
    for ($index=0; $index -lt $count; $index++) {
        $card=$metricCards[$index]
        $minWidth=[math]::Max($minWidth,[math]::Max($card.Caption.PreferredWidth,$card.Value.PreferredWidth)+$card.Panel.Padding.Horizontal+8)
        $height=[math]::Max($height,$card.Caption.PreferredHeight+$card.Value.PreferredHeight+$card.Panel.Padding.Vertical+$metrics.Margin.Vertical+3)
    }
    $metrics.Visible=$count -gt 0 -and $Width -ge $minWidth*$count -and $HeightBudget -ge $height
    $layout.RowStyles[3].Height=if ($metrics.Visible) { $height } else { 0 }
}

function Get-AdvisorLabelHeight {
    param([Windows.Forms.Label]$Label,[int]$Width,[int]$Lines=1)
    if ($Lines -eq 1) { return $Label.PreferredHeight }
    $height=$Label.GetPreferredSize([Drawing.Size]::new([math]::Max(1,$Width),0)).Height
    [math]::Max($Label.PreferredHeight,[math]::Min($height,$Label.PreferredHeight*$Lines))
}

function Set-AdvisorControlTip {
    param([Windows.Forms.Control]$Label,[string]$Text)
    if ($helpTip.GetToolTip($Label) -cne $Text) { $helpTip.SetToolTip($Label,$Text) }
}

function Get-AdvisorGridHeight {
    param([Windows.Forms.DataGridView]$Grid,[int]$Limit)
    $height=$Grid.ColumnHeadersHeight+2
    if ($Grid.Columns.GetColumnsWidth('Visible') -gt $Grid.ClientSize.Width) {
        $height+=[Windows.Forms.SystemInformation]::HorizontalScrollBarHeight
    }
    foreach ($row in $Grid.Rows) {
        $height+=$row.Height
        if ($height -ge $Limit) { return $Limit }
    }
    $height
}

function Update-AdvisorTextLayout {
    if ($form.WindowState -eq 'Minimized') { return }
    # WinForms can raise Resize with an empty client area during a window state or border change.
    $clientSize=$form.ClientSize
    $contentWidth=$clientSize.Width-$layout.Padding.Horizontal
    $contentHeight=$clientSize.Height-$layout.Padding.Vertical
    if ($contentWidth -le 12 -or $contentHeight -le 0) { return }

    $hud=$ui.Mode -eq 'hud'
    $full=$ui.Mode -eq 'full'
    $summaryWidth=$contentWidth-$summary.Padding.Horizontal
    $short=$clientSize.Height -lt 558
    $tight=$short -or $decisionFont.Height -gt 44
    $layout.SuspendLayout()
    $summary.SuspendLayout()
    try {
        $readingDetails=$tabs.SelectedTab -eq $strategies -and $planReadoutLayout.Visible
        $showAdvice=-not $full -or ($tabs.SelectedTab -eq $strategies -and -not $readingDetails)
        $summary.Visible=$showAdvice
        $right=0
        if ($amount.Text) {
            $quoteFont=if ($hud) { $hudFont } else { $amountFont }
            if (-not $hud) {
                $measured=[Windows.Forms.TextRenderer]::MeasureText($amount.Text,$quoteFont)
                if ($measured.Width -gt $summaryWidth*0.54 -or ($tight -and $measured.Height -gt 45)) {
                    $quoteFont=$decisionFont
                    $measured=[Windows.Forms.TextRenderer]::MeasureText($amount.Text,$quoteFont)
                    if ($measured.Width -gt $summaryWidth*0.54 -or ($tight -and $measured.Height -gt 47)) { $quoteFont=$strong }
                }
            }
            if ($amount.Font -ne $quoteFont) { $amount.Font=$quoteFont }
            $right=[math]::Max($amount.PreferredWidth,$amountCaption.PreferredWidth)+10
        }
        $summary.ColumnStyles[1].Width=$right
        if (-not $hud) {
            $title.Font=if ($short -and $titleFont.Height -gt 43) { $strong } else { $titleFont }
            $decision.Font=if ($tight -and $decisionFont.Height -gt 43) { $strong } else { $decisionFont }
            $buttonText=[Windows.Forms.TextRenderer]::MeasureText('继续识别',$pause.Font)
            $toolbar.ColumnStyles[1].Width=[math]::Max(108,$buttonText.Width+20)
            $toolbar.ColumnStyles[2].Width=[math]::Max(92,[math]::Ceiling($buttonText.Width/2)+20)
            $layout.RowStyles[0].Height=[math]::Max($(if ($short) { 44 } else { 58 }),[math]::Max($title.PreferredHeight,$buttonText.Height)+14)
            $statusHeight=(Get-AdvisorLabelHeight $status $contentWidth $(if ($tight) { 1 } else { 2 }))+6
            $layout.RowStyles[1].Height=[math]::Max($(if ($short) { 26 } else { 36 }),$statusHeight)
            $lines=if ($tight) { 1 } else { 2 }
            $summary.RowStyles[0].Height=[math]::Max((Get-AdvisorLabelHeight $decision ($summaryWidth-$right) $lines),$amount.PreferredHeight)+4
            $summary.RowStyles[1].Height=[math]::Max((Get-AdvisorLabelHeight $interval ($summaryWidth-$right) $lines),$amountCaption.PreferredHeight)+4
            $nextHeight=(Get-AdvisorLabelHeight $next $summaryWidth $(if ($tight) { 1 } else { 3 }))+3
            $baseHeight=$summary.RowStyles[0].Height+$summary.RowStyles[1].Height+$summary.Padding.Vertical+$summary.Margin.Vertical
            $remaining=$contentHeight-$layout.RowStyles[0].Height-$layout.RowStyles[1].Height
            if ($full) {
                $tabText=[Windows.Forms.TextRenderer]::MeasureText('识别诊断',$strong)
                $tabFont=$strong
                if (($tabText.Width+14)*$tabs.TabCount -gt $contentWidth-8) {
                    $tabFont=$small
                    $tabText=[Windows.Forms.TextRenderer]::MeasureText('识别诊断',$small)
                }
                $tabWidth=[math]::Max(1,[math]::Floor(($contentWidth-12)/$tabs.TabCount))
                if ($tabText.Width+14 -gt $tabWidth) {
                    $tabPixels=[int][math]::Max(12,[math]::Floor(($tabWidth-14)/4))
                    if (-not $ui.AdaptedTabFont -or $ui.AdaptedTabFont.Size -ne $tabPixels) {
                        if ($ui.AdaptedTabFont) { $ui.AdaptedTabFont.Dispose() }
                        $ui.AdaptedTabFont=[Drawing.Font]::new($strong.FontFamily,$tabPixels,$strong.Style,[Drawing.GraphicsUnit]::Pixel)
                    }
                    $tabFont=$ui.AdaptedTabFont
                    $tabText=[Windows.Forms.TextRenderer]::MeasureText('识别诊断',$tabFont)
                }
                $tabSize=[Drawing.Size]::new([math]::Min($tabWidth,[math]::Max(96,$tabText.Width+14)),[math]::Max(34,$tabText.Height+10))
                $tabFontChanged=-not [object]::ReferenceEquals($tabs.Tag,$tabFont)
                if ($tabFontChanged) { $tabs.Tag=$tabFont }
                if ($tabs.ItemSize -ne $tabSize) { $tabs.ItemSize=$tabSize }
                elseif ($tabFontChanged) { $tabs.Invalidate() }
                $tableAndDetails=$tabSize.Height+114+$planDetails.Font.Height
                $next.Visible=-not $short -or $remaining-$baseHeight-$tableAndDetails -ge $next.PreferredHeight
                $cardHeight=$baseHeight + $(if ($next.Visible) { $nextHeight } else { 0 })
                $layout.RowStyles[2].Height=if ($showAdvice) { [math]::Max($(if ($short) { $baseHeight } else { 140 }),$cardHeight) } else { 0 }
                if ($showAdvice) {
                    $heightBudget=$remaining-$layout.RowStyles[2].Height-$tableAndDetails-38
                    Update-AdvisorMetricsLayout $contentWidth $heightBudget
                }
                $minimumGridHeight=$table.ColumnHeadersHeight+[math]::Max(25,$font.Height)+[Windows.Forms.SystemInformation]::HorizontalScrollBarHeight
                $availablePlanHeight=$remaining-$layout.RowStyles[2].Height-$layout.RowStyles[3].Height-$tabSize.Height-24
                $planLink.Font=$strong
                $detailHeader=$planLink.PreferredHeight+$planLink.Margin.Vertical+$planSection.Padding.Vertical
                if ($short) {
                    $planLayout.RowStyles[0].SizeType='Percent'; $planLayout.RowStyles[0].Height=100
                    $planLayout.RowStyles[1].SizeType='Absolute'
                    $planLayout.RowStyles[1].Height=[math]::Min([math]::Max(69,$planDetails.Font.Height*2+22),
                        [math]::Max($detailHeader,$availablePlanHeight-$minimumGridHeight))
                } else {
                    $planLayout.RowStyles[0].SizeType='Absolute'
                    $planLayout.RowStyles[0].Height=Get-AdvisorGridHeight $table ([math]::Max($minimumGridHeight,$availablePlanHeight*0.67))
                    $planLayout.RowStyles[1].SizeType='Percent'; $planLayout.RowStyles[1].Height=100
                }
                $planDetails.Visible=-not $short -or $planLayout.RowStyles[1].Height-$detailHeader -ge $planDetails.Font.Height
                $resetWidth=[math]::Max(110,[Windows.Forms.TextRenderer]::MeasureText($resetStats.Text,$resetStats.Font).Width+20)
                $statsLayout.ColumnStyles[1].Width=$resetWidth
                $statsLayout.RowStyles[0].Height=[math]::Max(38,(Get-AdvisorLabelHeight $statsTotals ($contentWidth-$resetWidth-24) 2)+10)
                $statsLayout.RowStyles[1].SizeType='Absolute'
                $statsRoom=$remaining-$tabSize.Height-$statsLayout.RowStyles[0].Height-24
                $statsLayout.RowStyles[1].Height=Get-AdvisorGridHeight $statsTable ([math]::Max(50,$statsRoom*0.62))
                $statsLayout.RowStyles[2].Height=100
            } else {
                $next.Visible=$remaining-$baseHeight -ge $next.PreferredHeight
                $layout.RowStyles[2].Height=[math]::Min($baseHeight+$nextHeight,[math]::Max(0,$remaining))
            }
        }
        if (-not $full -or -not $showAdvice) {
            $metrics.Visible=$false; $layout.RowStyles[3].Height=0
        }
    } finally {
        $summary.ResumeLayout()
        $layout.ResumeLayout()
    }
    $details=if ($full) { @($decision.Tag,$ui.MetricsText,$next.Tag) } else {
        @($decision.Tag,$status.Text,$ui.EstimateText,$ui.MetricsText,$next.Tag)
    }
    Set-AdvisorControlTip $decision (($details | Where-Object { $_ }) -join [Environment]::NewLine)
    Set-AdvisorControlTip $title $(if ($hud) { $status.Text } else { $title.Text })
    Set-AdvisorControlTip $status $status.Text
    Set-AdvisorControlTip $interval $ui.EstimateText
    Set-AdvisorControlTip $next ([string]$next.Tag)
    Set-AdvisorControlTip $pause $(if ($ui.Paused) { '继续识别' } else { '暂停识别' })
    Set-AdvisorControlTip $compact $(if ($full) { '切换到小窗' } else { '展开主窗口' })
}
$form.Add_Resize({ Update-AdvisorTextLayout })
if ($form.PSObject.Methods['Add_DpiChanged']) { $form.Add_DpiChanged({ Update-AdvisorTextLayout }) }
$tabs.Add_SelectedIndexChanged({ Update-AdvisorTextLayout })

function Set-AdvisorHudBounds {
    param([Drawing.Rectangle]$GameBounds,[Drawing.Rectangle]$SafeBounds)
    $ui.GameBounds=$GameBounds
    $ui.SafeBounds=$SafeBounds
    $ui.HudCandidate=$null
    $size=[Drawing.Size]::new([math]::Min(385,$SafeBounds.Width),[math]::Min(78,$SafeBounds.Height))
    $layout.RowStyles[2].Height=$size.Height-$layout.RowStyles[0].Height-$layout.Padding.Vertical
    $next.Visible=$layout.RowStyles[2].Height-$summary.RowStyles[0].Height -ge $next.PreferredHeight
    if ($form.Location -ne $SafeBounds.Location) { $form.Location=$SafeBounds.Location }
    if ($form.ClientSize -ne $size) { $form.ClientSize=$size }
}

function Save-AdvisorFullBounds {
    if ($ui.Mode -ne 'full' -or $form.WindowState -eq 'Minimized' -or $form.ClientSize.IsEmpty) { return }
    $ui.FullLocation=$form.Location
    $ui.FullSize=$form.ClientSize
}

function Wait-AdvisorHudPlacement {
    if ($ui.AwaitingPlacement) { return }
    Save-AdvisorFullBounds
    $ui.HudCandidate=$null
    $ui.AwaitingPlacement=$true
    $form.WindowState='Minimized'
}

function Set-AdvisorWindowMode {
    param([ValidateSet('full','compact','hud')][string]$Mode,[Drawing.Rectangle]$GameBounds,[Drawing.Rectangle]$SafeBounds,[switch]$KeepFullBounds)
    if ($Mode -eq 'hud' -and ($SafeBounds.Width -lt 145 -or $SafeBounds.Height -lt 48)) { return }
    if ($Mode -eq 'hud' -and $ui.Mode -eq 'hud') {
        Set-AdvisorHudBounds $GameBounds $SafeBounds
        Update-AdvisorTextLayout
        return
    }
    if ($Mode -ne 'full' -and -not $KeepFullBounds) { Save-AdvisorFullBounds }
    $ui.Mode=$Mode
    $tabs.Visible=$Mode -eq 'full'
    $summary.Visible=$Mode -ne 'full' -or $tabs.SelectedTab -eq $strategies
    $compact.Text=if ($Mode -eq 'full') {'小窗'} else {'展开'}
    $interval.Visible=$Mode -ne 'hud'
    $next.Visible=$true
    $layout.Padding=if ($Mode -eq 'hud') { [Windows.Forms.Padding]::new(3,2,3,2) } else { [Windows.Forms.Padding]::new(18,11,18,16) }
    $summary.Padding=if ($Mode -eq 'hud') { [Windows.Forms.Padding]::new(6,2,6,0) } else { [Windows.Forms.Padding]::new(17,10,17,6) }
    $summary.Margin=if ($Mode -eq 'hud') { [Windows.Forms.Padding]::new(0) } else { [Windows.Forms.Padding]::new(0,0,0,10) }
    $layout.RowStyles[0].Height=if ($Mode -eq 'hud') { 29 } else { 49 }
    $layout.RowStyles[1].Height=if ($Mode -eq 'hud') { 20 } else { 28 }
    $layout.RowStyles[2].Height=if ($Mode -eq 'hud') { 48 } else { 128 }
    $summary.RowStyles[0].Height=if ($Mode -eq 'hud') { 20 } else { 43 }
    $summary.RowStyles[1].Height=if ($Mode -eq 'hud') { 0 } else { 31 }
    $toolbar.ColumnStyles[0].SizeType='Percent'; $toolbar.ColumnStyles[0].Width=100
    $toolbar.ColumnStyles[1].Width=if ($Mode -eq 'hud') { 48 } else { 108 }
    $toolbar.ColumnStyles[2].Width=if ($Mode -eq 'hud') { 48 } else { 92 }
    $title.Text=if ($Mode -eq 'hud') { [string]$ui.HudStatus } else {'拍卖大亨决策助手'}
    $title.ForeColor=if ($Mode -eq 'hud') { $status.ForeColor } else { $ink }
    $pause.Text=if ($Mode -eq 'hud') {
        if ($ui.Paused) { '继续' } else { '暂停' }
    } elseif ($ui.Paused) { '继续识别' } else { '暂停识别' }
    $title.Font=if ($Mode -eq 'hud') {$hudFont} else {$titleFont}
    $status.Font=if ($Mode -eq 'hud') {$hudFont} else {$strong}
    $decision.Font=if ($Mode -eq 'hud') {$hudFont} else {$decisionFont}
    $next.Font=if ($Mode -eq 'hud') {$hudFont} else {$font}
    $next.Text=if ($Mode -eq 'hud') { [string]$ui.ShortHint } else { [string]$next.Tag }
    $interval.Text=if ($Mode -eq 'compact' -and $ui.CompactMetrics) { $ui.CompactMetrics } else { $ui.EstimateText }
    if ($Mode -eq 'hud') { $amountCaption.Text='' }
    foreach ($button in $pause,$compact) {
        $button.Margin=if ($Mode -eq 'hud') { [Windows.Forms.Padding]::new(2,1,0,1) } else { [Windows.Forms.Padding]::new(6,5,0,5) }
        $button.Font=if ($Mode -eq 'hud') {$hudFont} else {$strong}
    }
    if ($Mode -eq 'hud') {
        $form.MinimumSize=[Drawing.Size]::new(0,0)
        $form.FormBorderStyle='None'
        $layout.RowStyles[0].Height=23
        $layout.RowStyles[1].Height=0
        $summary.RowStyles[0].Height=21
        $summary.Padding=[Windows.Forms.Padding]::new(5,0,5,0)
        Set-AdvisorHudBounds $GameBounds $SafeBounds
    } elseif ($Mode -eq 'compact') {
        $form.FormBorderStyle='Sizable'
        $form.MinimumSize=[Drawing.Size]::new(585,245)
        $compactHeight=[math]::Max(238,$title.PreferredHeight+$status.PreferredHeight*2+$decision.PreferredHeight+$interval.PreferredHeight*2+$next.PreferredHeight+54)
        $form.ClientSize=[Drawing.Size]::new(625,$compactHeight)
    } else {
        $form.FormBorderStyle='Sizable'
        $form.MinimumSize=[Drawing.Size]::new(625,460)
        $form.ClientSize=$ui.FullSize
        $form.Location=$ui.FullLocation
    }
    if (-not $ui.Paused -and $ui.AdviceCurrent -and -not $ui.AwaitingPlacement) {
        Show-AdvisorHeadline $ui.Snapshot.Plan.Recommended $ui.Snapshot.Frame.Phase
    }
    Update-AdvisorTextLayout
}

function Update-AdvisorPlanReadout {
    $lines=@(foreach ($line in $status.Text,$decision.Tag,$ui.EstimateText,$ui.MetricsText,$next.Tag) {
        if ($line) { $line }
    })
    Set-AdvisorReadout $planReadout (($lines + @('', $planDetails.Text)) -join [Environment]::NewLine)
}

function Show-ActionDetail {
    if ($ui.RenderingActions) { return }
    $detail=@()
    $selectedId=$null
    if ($table.CurrentRow -and $table.CurrentRow.Index -lt $ui.Actions.Count) {
        $action=$ui.Actions[$table.CurrentRow.Index]
        $selectedId=$action.Id
        $detail += @($action.Name) + @($action.Conditions)
        if ($null -ne $action.RecommendationIndex) { $detail += "推荐指数 $($action.RecommendationIndex)/100 · $($action.IndexBasis)" }
        if ($null -ne $action.InformationValue) { $detail += ('获线索后的模型信息价值 {0}' -f (Format-AdvisorNumber $action.InformationValue)) }
        $estimate=$action.InformationEstimate
        if ($estimate.Method -eq 'held-out-scenarios') {
            $prices=($estimate.Thresholds | ForEach-Object { Format-AdvisorNumber $_.Price }) -join '、'
            $detail += ('假设盲盒成交价 {0} · 对应信息价值波动 {1}–{2} · 有效样本 {3:N1}' -f
                $prices,(Format-AdvisorNumber $estimate.Low),(Format-AdvisorNumber $estimate.High),$estimate.EffectiveSamples)
        } elseif ($estimate.Reason -and $null -eq $action.InformationValue) { $detail += $estimate.Reason }
        if ($null -ne $action.CluePriceCeiling) { $detail += ('保守线索付费上限 {0}' -f (Format-AdvisorNumber $action.CluePriceCeiling)) }
        if ($null -ne $action.EarlyOpeningCeiling) { $detail += ('抢拍保守起拍上限 {0}' -f (Format-AdvisorNumber $action.EarlyOpeningCeiling)) }
        if ($null -ne $action.ProbeRebateGain) {
            $detail += ('试探性加价 · 估计分成变化 {0} · 我方获拍概率 {1}' -f
                (Format-AdvisorNumber $action.ProbeRebateGain -Signed),(Format-AdvisorProbability $action.AccidentalWinProbability))
        }
        if ($null -ne $action.AccidentalWinLossProbability) {
            $detail += ('我方获拍且亏损的概率 {0} · 获拍时最差模拟收益 {1}' -f
                (Format-AdvisorProbability $action.AccidentalWinLossProbability),(Format-AdvisorNumber $action.WorstNetIfWin -Signed))
        }
        foreach ($branch in $action.Outcomes) {
            $line=[string]$branch.Name
            if ($null -ne $branch.Probability) { $line += ' ' + (Format-AdvisorProbability $branch.Probability) }
            if ($null -ne $branch.Net) { $line += ' · 平均净收益 ' + (Format-AdvisorNumber $branch.Net -Signed) }
            elseif ($null -ne $branch.Marginal) { $line += ' · 条件收益 ' + (Format-AdvisorNumber $branch.Marginal -Signed) }
            if ($branch.Rebate -gt 0) { $line += ' · 预计分成 ' + (Format-AdvisorNumber $branch.Rebate) }
            $detail += $line
        }
        if ($null -ne $action.ExpectedMarginal) { $detail += ('从现在起的期望收益 {0}' -f (Format-AdvisorNumber $action.ExpectedMarginal -Signed)) }
        if ($null -ne $action.NetGainVsPass) { $detail += ('较放弃跟价的期望增益 {0}' -f (Format-AdvisorNumber $action.NetGainVsPass -Signed)) }
        if ($null -ne $action.Downside) { $detail += ('不利情景 {0}' -f (Format-AdvisorNumber $action.Downside -Signed)) }
    }
    $detail += @($ui.Notes)
    $description=($detail | Where-Object { $_ } | Select-Object -Unique) -join [Environment]::NewLine
    if ($ui.DetailId -ne $selectedId) {
        $ui.DetailId=$selectedId
        $planDetails.Text=$description
        $planDetails.Select(0,0)
        $planDetails.ScrollToCaret()
    } else { Set-AdvisorReadout $planDetails $description }
    if ($planReadoutLayout.Visible) { Update-AdvisorPlanReadout }
}
$table.Add_CurrentCellChanged({ Show-ActionDetail })

$planReadoutLayout=[Windows.Forms.TableLayoutPanel]::new()
$planReadoutLayout.Dock='Fill'; $planReadoutLayout.Padding=[Windows.Forms.Padding]::new(14,7,12,9)
$planReadoutLayout.ColumnCount=1; $planReadoutLayout.RowCount=2
[void]$planReadoutLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('AutoSize'))
[void]$planReadoutLayout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',100))
$returnToPlan=[Windows.Forms.LinkLabel]::new()
$returnToPlan.Text='返回操作比较'; $returnToPlan.Font=$strong; $returnToPlan.LinkColor=$accent
$returnToPlan.AutoSize=$true; $returnToPlan.Margin=[Windows.Forms.Padding]::new(0,0,0,8)
$planReadout=New-DisplayText
$planReadout.AccessibleName='完整操作依据'
$planReadoutLayout.Controls.Add($returnToPlan,0,0)
$planReadoutLayout.Controls.Add($planReadout,0,1)
$planReadoutLayout.Visible=$false
$strategies.Controls.Add($planReadoutLayout)
$returnToPlan.Add_LinkClicked({
    $planReadoutLayout.Visible=$false
    $planLayout.Visible=$true
    Update-AdvisorTextLayout
    [void]$planLink.Focus()
})
$planLink.Add_LinkClicked({
    $planReadout.Clear()
    Update-AdvisorPlanReadout
    $planLayout.Visible=$false
    $planReadoutLayout.Visible=$true
    Update-AdvisorTextLayout
    [void]$planReadout.Focus()
})

function Update-AdvisorActionTable {
    param([object[]]$Actions,$Recommended,$Preferred,[string]$Stage,[bool]$IsClue)
    $useMarginal = @($Actions | Where-Object { $null -ne $_.ExpectedNet }).Count -eq 0 -and
        @($Actions | Where-Object { $null -ne $_.ExpectedMarginal }).Count -gt 0
    $headers=@{
        2=$(if ($Stage -eq 'clues') { '获得概率' } else { '获拍概率' })
        5=$(if ($Stage -eq 'settled') { '本局净收益' }
            elseif ($IsClue) { '期望信息增益' } elseif ($useMarginal) { '期望增量收益' } else { '期望净收益' })
    }
    $order=$Actions.Id -join [Environment]::NewLine
    $structureChanged=$order -cne $ui.ActionOrder
    $sizeColumns=$structureChanged
    $selectedId=$table.CurrentRow.Tag
    $selectedColumn=$table.CurrentCell.ColumnIndex
    $firstIndex=$table.FirstDisplayedScrollingRowIndex
    $firstId=if ($firstIndex -ge 0) { $table.Rows[$firstIndex].Tag }
    $horizontal=$table.HorizontalScrollingOffset
    $ui.Actions=$Actions
    $ui.RenderingActions=$true
    $table.SuspendLayout()
    try {
        if ($table.Columns[6].Visible -ne $IsClue) {
            foreach ($column in 3,4) { $table.Columns[$column].Visible=-not $IsClue }
            foreach ($column in 6,7) { $table.Columns[$column].Visible=$IsClue }
            $sizeColumns=$true
        }
        foreach ($column in $headers.Keys) {
            if ($table.Columns[$column].HeaderText -cne $headers[$column]) {
                $table.Columns[$column].HeaderText=$headers[$column]
                $sizeColumns=$true
            }
        }
        if ($structureChanged) {
            $wanted=@{}
            foreach ($action in $Actions) { $wanted[$action.Id]=$true }
            for ($index=$table.RowCount-1; $index -ge 0; $index--) {
                if (-not $wanted.ContainsKey($table.Rows[$index].Tag)) { $table.Rows.RemoveAt($index) }
            }
        }
        $bestIndex=-1; $selectedIndex=-1; $restoredFirstIndex=-1
        for ($index=0; $index -lt $Actions.Count; $index++) {
            $action=$Actions[$index]
            if ($index -ge $table.RowCount -or $table.Rows[$index].Tag -cne $action.Id) {
                $row=$null
                for ($priorIndex=$index+1; $priorIndex -lt $table.RowCount; $priorIndex++) {
                    if ($table.Rows[$priorIndex].Tag -cne $action.Id) { continue }
                    $row=$table.Rows[$priorIndex]
                    $table.Rows.RemoveAt($priorIndex)
                    break
                }
                if ($row) { $table.Rows.Insert($index,$row) }
                else {
                    $table.Rows.Insert($index,1)
                    $table.Rows[$index].Tag=$action.Id
                }
            }
            $row=$table.Rows[$index]
            $expected=if ($useMarginal) { $action.ExpectedMarginal } else { $action.ExpectedNet }
            $name=if ($action.Available -eq $false -and $action.TargetBid -gt 0) { "$($action.Name)（待核对）" } else { $action.Name }
            $values=@($name,(Format-AdvisorNumber $action.TargetBid),(Format-AdvisorProbability $action.WinProbability),
                (Format-AdvisorProbability $action.ProfitProbability),(Format-AdvisorProbability $action.LossProbability),
                (Format-AdvisorNumber $expected -Signed),$(if ($null -ne $action.RecommendationIndex) {"$($action.RecommendationIndex)/100"} else {'—'}),
                (Format-AdvisorNumber $action.InformationValue))
            foreach ($cell in $row.Cells) {
                $value=$values[$cell.ColumnIndex]
                if ($cell.Value -ceq $value) { continue }
                $cell.Value=$value
                $cell.ToolTipText=$value
                if ($cell.Visible -and $cell.ColumnIndex -ne 0) { $sizeColumns=$true }
            }
            $recommendedRow=$Recommended -and $Recommended.Id -eq $action.Id
            $preferredRow=-not $recommendedRow -and $IsClue -and $Preferred -and $Preferred.Id -eq $action.Id
            $background=if ($recommendedRow) { $tint } else { [Drawing.Color]::Empty }
            $nameFont=if ($recommendedRow) { $strong }
            $indexFont=if ($preferredRow) { $strong }
            $indexColor=if ($preferredRow) { $accent } else { [Drawing.Color]::Empty }
            $expectedColor=if ($expected -gt 0) { $positive }
                elseif ($null -ne $expected -and $expected -lt 0) { $negative } else { [Drawing.Color]::Empty }
            if ($row.DefaultCellStyle.BackColor -ne $background) { $row.DefaultCellStyle.BackColor=$background }
            if ($row.Cells[0].Style.Font -ne $nameFont) { $row.Cells[0].Style.Font=$nameFont }
            if ($row.Cells[6].Style.Font -ne $indexFont) { $row.Cells[6].Style.Font=$indexFont; $sizeColumns=$true }
            if ($row.Cells[6].Style.ForeColor -ne $indexColor) { $row.Cells[6].Style.ForeColor=$indexColor }
            if ($row.Cells[5].Style.ForeColor -ne $expectedColor) { $row.Cells[5].Style.ForeColor=$expectedColor }
            if ($recommendedRow) { $bestIndex=$index }
            if ($selectedId -eq $action.Id) { $selectedIndex=$index }
            if ($firstId -eq $action.Id) { $restoredFirstIndex=$index }
        }
        if ($sizeColumns) { Set-AdvisorTableWidths $table -WrapActions }
        if ($structureChanged) {
            $focusIndex=if ($selectedIndex -ge 0) { $selectedIndex } else { $bestIndex }
            if ($focusIndex -ge 0 -and $table.CurrentRow.Index -ne $focusIndex) {
                $column=if ($null -ne $selectedColumn -and $table.Columns[$selectedColumn].Visible) { $selectedColumn } else { 0 }
                $table.CurrentCell=$table.Rows[$focusIndex].Cells[$column]
            }
        }
        if ($restoredFirstIndex -ge 0 -and $restoredFirstIndex -ne $table.FirstDisplayedScrollingRowIndex -and $table.DisplayedRowCount($true) -gt 0) {
            $table.FirstDisplayedScrollingRowIndex=$restoredFirstIndex
        }
        if ($table.HorizontalScrollingOffset -ne $horizontal) { $table.HorizontalScrollingOffset=$horizontal }
        $ui.ActionOrder=$order
    } finally {
        $table.ResumeLayout()
        $ui.RenderingActions=$false
    }
}

function Render-AuctionSnapshot {
    param($Snapshot,[long]$CaptureStartedAt=[Diagnostics.Stopwatch]::GetTimestamp())
    $frame=$Snapshot.Frame
    $ui.Snapshot=$Snapshot
    $ui.AdviceDeadline=0L
    Render-AuctionStats $Snapshot.Stats
    if ($frame.CaptureStatus -ne 'ready') {
        $ui.HudCandidate=$null
        if ($frame.OverlayOccluded -and -not $frame.ClientBounds.IsEmpty) {
            Clear-AdvisorAdvice '重新识别中' '助手窗口遮住游戏，正在恢复识别…'
            if ($frame.HudBounds.Width -ge 145 -and $frame.HudBounds.Height -ge 48 -and
                ($ui.Mode -ne 'hud' -or $form.Location -ne $frame.HudBounds.Location -or $ui.SafeBounds -ne $frame.HudBounds)) {
                Set-AdvisorWindowMode -Mode hud -GameBounds $frame.ClientBounds -SafeBounds $frame.HudBounds
                $ui.HudWindowToken=$frame.WindowToken
            } else { Wait-AdvisorHudPlacement }
        } else {
            $message=$captureMessages[$frame.CaptureStatus]
            if (-not $message) { $message='正在等待游戏画面…' }
            if ($ui.AwaitingPlacement -and $frame.CaptureStatus -eq 'game-not-found') {
                $ui.AwaitingPlacement=$false
                $form.WindowState='Normal'
                Set-AdvisorWindowMode -Mode full
            }
            Clear-AdvisorAdvice '等待识别' $message
        }
        Set-AdvisorReadout $readDiagnostics (([string]$frame.RawText).Trim())
        return
    }
    if ($ui.AwaitingPlacement -or ($ui.Mode -eq 'hud' -and -not $frame.ClientBounds.IsEmpty -and
        ($ui.GameBounds -ne $frame.ClientBounds -or $ui.SafeBounds -ne $frame.HudBounds))) {
        if ($frame.HudBounds.Width -ge 145 -and $frame.HudBounds.Height -ge 48) {
            # OCR can briefly classify the same game window as a different stage.
            if ($ui.AwaitingPlacement -or $ui.GameBounds -ne $frame.ClientBounds -or
                $ui.HudWindowToken -ne $frame.WindowToken -or $ui.HudCandidate -eq $frame.HudBounds) {
                $restoring=$ui.AwaitingPlacement -eq $true
                if ($restoring) {
                    $form.WindowState='Normal'
                    $ui.AwaitingPlacement=$false
                }
                Set-AdvisorWindowMode -Mode hud -GameBounds $frame.ClientBounds -SafeBounds $frame.HudBounds -KeepFullBounds:$restoring
                $ui.HudWindowToken=$frame.WindowToken
            } else { $ui.HudCandidate=$frame.HudBounds }
        } else { Wait-AdvisorHudPlacement }
    } else { $ui.HudCandidate=$null }
    $phase=$phases[[string]$frame.Phase]
    if (-not $phase) { $phase=$phases[[string]$frame.Stage] }
    if (-not $phase) { $phase='拍卖画面' }
    $identity=if ($frame.Agent.Name) { $frame.Agent.Name } else { '代理人待识别' }
    $panelStatus=if ($frame.EvidencePanel -eq 'table') { '已打开线索表格' }
        elseif ($frame.EvidencePanel) {'已打开线索记录'} else {''}
    $seconds=if ([string]$frame.Fields.Countdown -match '^\d{1,2}$') { [int]$frame.Fields.Countdown }
    if ($frame.Stage -in 'auction','final' -and $seconds -gt 0) {
        $ui.AdviceDeadline=$CaptureStartedAt + $seconds * [Diagnostics.Stopwatch]::Frequency
        if (Clear-ExpiredAdvisorAdvice) { return }
    }
    $time=if ($null -ne $seconds) { "$seconds 秒" }
    $status.Text=(@($phase,$frame.Round,$time,$frame.Room,$identity,$panelStatus | Where-Object { $_ }) -join '  ·  ')
    $status.ForeColor=if ($seconds -in 1..5) { $negative } else { $subtle }
    $hudPhase=switch ($frame.Phase) { 'final' {'终拍'} 'auction' {'终拍'} 'purchase' {'买线索'} 'rare' {'竞线索'} default {$phase} }
    $ui.HudStatus=(@($(if ($time) {$time -replace ' ',''}),$hudPhase  | Where-Object { $_ }) -join ' ')
    if ($ui.Mode -eq 'hud') { $title.Text=$ui.HudStatus; $title.ForeColor=$status.ForeColor }
    $ui.Metrics=@(Get-AdvisorMetrics $Snapshot)
    $ui.MetricsText=($ui.Metrics | ForEach-Object { "$($_.Caption) $($_.Value)" }) -join ' · '
    $ui.CompactMetrics=if ($frame.Stage -eq 'auction') {
        ($ui.Metrics | Select-Object -First 3 | ForEach-Object { "$($_.Caption) $($_.Value)" }) -join ' · '
    } else { '' }
    $plan=$Snapshot.Plan
    $recommend=$plan.Recommended
    $ui.AdviceCurrent=$true
    Show-AdvisorHeadline $recommend $frame.Phase
    $ui.EstimateText=if ($frame.Stage -eq 'settled') {
        '查看对局统计可核对本局收益与估值'
    } elseif ($Snapshot.AwaitingFloor) {
        '估值和出价建议将在确认读数后更新'
    } elseif ($null -ne $Snapshot.BoundLow -and $Snapshot.BoundLow -eq $Snapshot.BoundHigh) {
        '按当前线索推得箱值 {0}' -f (Format-AdvisorNumber $Snapshot.BoundLow)
    } elseif ($Snapshot.Estimate) {
        '模型中位 {0}   ·   中间 80% 情景 {1}–{2}' -f (Format-AdvisorNumber $Snapshot.Estimate.Median),
            (Format-AdvisorNumber $Snapshot.Estimate.Low),(Format-AdvisorNumber $Snapshot.Estimate.High)
    } elseif ($null -ne $Snapshot.BoundLow -and $null -ne $Snapshot.BoundHigh) {
        '线索约束 {0}–{1}' -f (Format-AdvisorNumber $Snapshot.BoundLow),(Format-AdvisorNumber $Snapshot.BoundHigh)
    } elseif ($null -ne $Snapshot.BoundLow) {
        '已确认估值下限 {0}' -f (Format-AdvisorNumber $Snapshot.BoundLow)
    } else { '等待可用的估值线索' }
    $interval.Text=if ($ui.Mode -eq 'compact' -and $ui.CompactMetrics) { $ui.CompactMetrics } else { $ui.EstimateText }
    $hint = if ($frame.Stage -eq 'settled' -and $null -ne $recommend.ExpectedNet) {
        '本局净收益 {0}' -f (Format-AdvisorNumber $recommend.ExpectedNet -Signed)
    } elseif ($frame.Stage -eq 'auction' -and $null -ne $recommend.ExpectedNet) {
        '期望净收益 {0} · 亏损概率 {1}' -f (Format-AdvisorNumber $recommend.ExpectedNet -Signed),(Format-AdvisorProbability $recommend.LossProbability)
    } elseif ($recommend -and $null -ne $recommend.ExpectedMarginal) {
        '从现在起的期望收益 {0}' -f (Format-AdvisorNumber $recommend.ExpectedMarginal -Signed)
    } elseif ($recommend) { @($recommend.Conditions | Select-Object -First 1) -join '' } else { '' }
    $preferred=$plan.PreferredClue
    $clueHint=if ($preferred -and $null -ne $preferred.RecommendationIndex) {
        $basis=if ($preferred.IndexMethod -eq 'heuristic') { '线索优先级' } else { '线索估值排序' }
        '{0} {1} · {2}/100' -f $basis,($preferred.Id -replace '^clue:',''),$preferred.RecommendationIndex
    } else { '' }
    $comparison=if ($frame.Stage -eq 'auction' -and $amount.Text -and $recommend.Id -ne 'hold' -and $null -ne $recommend.NetGainVsPass) {
        '较停止跟价 {0}' -f (Format-AdvisorNumber $recommend.NetGainVsPass -Signed)
    }
    $minimumIssue=if ($frame.Stage -eq 'auction' -and $recommend.Id -in 'wait','pass') { $plan.MinimumIssue }
    $hints=@(foreach ($line in $Snapshot.Reminder,$comparison,$minimumIssue,$clueHint,$hint) {
        if ($line) { $line }
    })
    $ui.ShortHint=if ($hints.Count) { $hints[0] } else { $plan.Confidence }
    if ($plan.Confidence -and $plan.Confidence -notin $hints) { $hints+= $plan.Confidence }
    $next.Tag=$hints -join ' · '
    $next.Text=if ($ui.Mode -eq 'hud') { $ui.ShortHint } else { $next.Tag }
    $actions=@($plan.Actions | Where-Object { $_ })
    $ui.Notes=@($Snapshot.Reminder) + @($plan.Confidence) + @($plan.Notes)
    if ($frame.Agent.Passive) { $ui.Notes+= "$($frame.Agent.Name) · $($frame.Agent.Passive)" }
    Update-AdvisorActionTable $actions $recommend $preferred $frame.Stage ($frame.Phase -in 'purchase','rare')
    Show-ActionDetail
    $text=Format-AdvisorEvidence $Snapshot
    Set-AdvisorReadout $readEvidence $text
    $observed= if ($frame.Fields) { @($frame.Fields.GetEnumerator() | Sort-Object Key | ForEach-Object { "$($_.Key) $($_.Value)" }) } else { @() }
    Set-AdvisorReadout $readDiagnostics ((@("本帧截图与识别 $($frame.ElapsedMs) ms · 联合样本 $($Snapshot.NumCompatible) / $($Snapshot.NumSamples)","$($Snapshot.Method)") +
        $observed + @($frame.RawText) | Where-Object { $_ }) -join [Environment]::NewLine)
    Update-AdvisorTextLayout
}

$pause.Add_Click({
    $ui.Paused=-not $ui.Paused
    $ui.CaptureGeneration++
    $pause.Text=if ($ui.Mode -eq 'hud') {
        if ($ui.Paused) { '继续' } else { '暂停' }
    } elseif ($ui.Paused) { '继续识别' } else { '暂停识别' }
    if ($ui.Paused) {
        Clear-AdvisorAdvice '识别已暂停' '识别已暂停，点击继续识别恢复'
    } else {
        Clear-AdvisorAdvice '重新识别中' '已恢复自动识别，等待当前画面…'
        if ($ui.Reviewing) {
            $ui.Reviewing=$false
            $frame=$ui.Snapshot.Frame
            if ($frame.ClientBounds -and $form.Bounds.IntersectsWith($frame.ClientBounds)) {
                if ($frame.HudBounds.Width -ge 145 -and $frame.HudBounds.Height -ge 48) {
                    Set-AdvisorWindowMode -Mode hud -GameBounds $frame.ClientBounds -SafeBounds $frame.HudBounds
                    $ui.HudWindowToken=$frame.WindowToken
                } else { Wait-AdvisorHudPlacement }
            }
        }
    }
})
$compact.Add_Click({
    $bounds=$ui.Snapshot.Frame.ClientBounds
    if ($ui.Mode -eq 'full') {
        $wasReviewing=$ui.Reviewing
        $ui.Reviewing=$false
        $safe=$ui.Snapshot.Frame.HudBounds
        if ($safe.Width -ge 145 -and $safe.Height -ge 48 -and $bounds -and $form.Bounds.IntersectsWith($bounds)) {
            Set-AdvisorWindowMode -Mode hud -GameBounds $bounds -SafeBounds $safe
            $ui.HudWindowToken=$ui.Snapshot.Frame.WindowToken
        } else { Set-AdvisorWindowMode -Mode compact }
        if ($wasReviewing -and -not $ui.Paused) { Clear-AdvisorAdvice '重新识别中' '等待当前游戏画面…' }
    } else {
        $fromHud=$ui.Mode -eq 'hud'
        Set-AdvisorWindowMode -Mode full
        $ui.Reviewing=$fromHud -and $bounds -and $form.Bounds.IntersectsWith($bounds)
        if ($ui.Reviewing) {
            $ui.CaptureGeneration++
            $ui.AdviceDeadline=0L
            $ui.AdviceCurrent=$false
            $status.Text='回看已冻结 · 点击小窗恢复实时识别'; $status.ForeColor=$subtle
            Show-AdvisorHeadline -Fallback '查看上一帧'
            Update-AdvisorTextLayout
        }
    }
})

$runspace=[RunspaceFactory]::CreateRunspace()
$runspace.ApartmentState='STA'; $runspace.ThreadOptions='ReuseThread'; $runspace.Open()
$runner=[PowerShell]::Create(); $runner.Runspace=$runspace
$working=$null
$initialized=$false
$workKind=''
$snapshotGeneration=0
$snapshotStartedAt=0L
$clock=[Windows.Forms.Timer]::new(); $clock.Interval=330
$form.Add_Shown({
    Update-AdvisorTextLayout
    [void]$runner.AddScript($bootstrap.ToString()).AddArgument($PSScriptRoot)
    $script:working=$runner.BeginInvoke()
    $clock.Start()
})
$clock.Add_Tick({
    try {
        if ($null -ne $script:working) {
            if (-not $script:working.IsCompleted) { [void](Clear-ExpiredAdvisorAdvice); return }
            try { $output=@($runner.EndInvoke($script:working)) }
            finally { $script:working=$null; $runner.Commands.Clear() }
            if (-not $script:initialized) { $script:initialized=$true }
            elseif ($script:workKind -eq 'stats') {
                if ($output.Count -gt 0) { Render-AuctionStats $output[-1] }
                $resetStats.Enabled=$true
            }
            elseif ($script:snapshotGeneration -eq $ui.CaptureGeneration -and -not $ui.Paused -and -not $ui.Reviewing -and $output.Count -gt 0) {
                Render-AuctionSnapshot $output[-1] -CaptureStartedAt $script:snapshotStartedAt
            }
        }
        [void](Clear-ExpiredAdvisorAdvice)
        if ($script:initialized -and $ui.ResetStatistics) {
            $ui.ResetStatistics=$false
            $script:workKind='stats'
            [void]$runner.AddCommand('Reset-AuctionAdvisorStatistics')
            $script:working=$runner.BeginInvoke()
            return
        }
        if ($ui.Paused -or $ui.Reviewing -or -not $script:initialized) { return }
        $runner.Streams.Error.Clear()
        $script:workKind='snapshot'
        $script:snapshotGeneration=$ui.CaptureGeneration
        $script:snapshotStartedAt=[Diagnostics.Stopwatch]::GetTimestamp()
        [void]$runner.AddCommand('Read-AuctionAdvisorSnapshot').AddParameter('OverlayWindow',$form.Handle).AddParameter('ReplayFile',$ReplayFile)
        $script:working=$runner.BeginInvoke()
    } catch {
        if ($script:workKind -eq 'snapshot' -and $script:snapshotGeneration -ne $ui.CaptureGeneration) { return }
        if ($script:workKind -eq 'stats') { $resetStats.Enabled=$true }
        Clear-AdvisorAdvice '等待下一帧' '识别暂时失败，正在重试'
        Set-AdvisorReadout $readDiagnostics ($_.Exception.Message + [Environment]::NewLine + $_.ScriptStackTrace)
        if (-not $script:initialized) { $clock.Stop(); $status.Text='初始化失败，详情见识别诊断' }
        Update-AdvisorTextLayout
    }
})
$form.Add_FormClosing({ $clock.Stop() })
try { [void]$form.ShowDialog() }
finally {
    $clock.Dispose()
    if ($null -ne $script:working -and -not $script:working.IsCompleted) { $runner.Stop() }
    $runner.Dispose(); $runspace.Dispose(); $helpTip.Dispose(); $form.Dispose()
    if ($windowIcon) { $windowIcon.Dispose() }
    if ($ui.AdaptedTabFont) { $ui.AdaptedTabFont.Dispose() }
    foreach ($resource in @($font,$small,$strong,$titleFont,$decisionFont,$amountFont,$metricFont,$hudFont,$tabBackground,$tabSelected,$tabMarker)) { $resource.Dispose() }
}
