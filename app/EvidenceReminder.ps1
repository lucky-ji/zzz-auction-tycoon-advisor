function Get-AuctionReminderValue {
    param($InputObject, [string]$Name)

    if ($null -eq $InputObject) { return }
    if ($InputObject -is [System.Collections.IDictionary]) { return $InputObject[$Name] }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
}

function Get-AuctionEvidenceReminder {
    param(
        [Parameter(Mandatory)][hashtable]$State,
        [Parameter(Mandatory)]$Frame,
        [datetime]$Now = [datetime]::UtcNow
    )

    $status = Get-AuctionReminderValue $Frame 'CaptureStatus'
    if ($status -and $status -ne 'ready') { $State.Remove('ActiveNotice'); return }
    $phase = [string](Get-AuctionReminderValue $Frame 'Phase')
    $stage = [string](Get-AuctionReminderValue $Frame 'Stage')
    $panel = [string](Get-AuctionReminderValue $Frame 'EvidencePanel')
    $round = [string](Get-AuctionReminderValue $Frame 'Round')
    $round = $round -replace '^第','' -replace '(?:回合|轮|輪)$',''
    $roundDigits = @{ 一='1'; 二='2'; 三='3'; 四='4' }
    if ($roundDigits.ContainsKey($round)) { $round = $roundDigits[$round] }
    if ($round -and $round -ne $State.Round) {
        $State.Round = $round
        $State.Purchased = $null
    }

    $reason = ''
    if ($phase -eq 'public' -and $State.LastPhase -ne 'public') {
        $reason = '公共线索已发放'
    } elseif ($phase -eq 'purchase' -and $State.LastPhase -eq 'rare') {
        $reason = '上一轮线索竞拍已结束'
    }
    if ($phase -in 'purchase','public','rare','early','auction','settled') {
        $State.LastPhase = $phase
    }

    $purchased = Get-AuctionReminderValue $Frame 'Purchased'
    if ($phase -eq 'purchase' -and [string]$purchased -match '^[0-2]$') {
        $olderCount = if ($null -eq $State.Purchased) { 0 } else { [int]$State.Purchased }
        if ([int]$purchased -gt $olderCount) { $reason = '刚获得个人线索' }
        $State.Purchased = [Math]::Max([int]$purchased, $olderCount)
    }
    if ($reason) {
        $State.PendingReason = $reason
        $State.PendingAt = $Now
        $State.EventNumber = 1 + [int]$State.EventNumber
    }

    if ($panel -eq 'table') {
        $State.Remove('ActiveNotice')
        $facts = @(Get-AuctionReminderValue $Frame 'Facts' | Where-Object { $null -ne $_ })
        if ($facts.Count -gt 0) {
            $State.TableRefreshedAt = $Now
            $State.PendingReason = ''
        }
        return
    }
    $fields = Get-AuctionReminderValue $Frame 'Fields'
    $countdown = [string](Get-AuctionReminderValue $fields 'Countdown')
    $safePhase = $stage -eq 'clues' -and ($phase -in 'purchase','public','rare' -or
        ($panel -eq 'record' -and $phase -in 'clue-panel','clue-pending'))
    $low = Get-AuctionReminderValue $Frame 'EstimateLow'
    $high = Get-AuctionReminderValue $Frame 'EstimateHigh'
    $tightEstimate = $null -ne $low -and $null -ne $high -and [decimal]$low -gt 0 -and
        [decimal]$high -ge [decimal]$low -and ([decimal]$high - [decimal]$low) -le [decimal]$low * 0.12
    if (-not $safePhase -or $panel -notin '','record' -or $countdown -notmatch '^\d{1,2}$' -or [int]$countdown -lt 8 -or
        $tightEstimate -or (Get-AuctionReminderValue $Frame 'EvidenceSufficient') -eq $true) {
        $State.Remove('ActiveNotice')
        return
    }

    $notice = $State.ActiveNotice
    if ($notice) {
        if ($Now -lt $notice.Until -and $panel -eq $notice.Panel -and $State.Round -eq $notice.Round) { return $notice.Text }
        $State.Remove('ActiveNotice')
    }

    $pending = [string]$State.PendingReason
    if ($pending -and ($Now - [datetime]$State.PendingAt).TotalSeconds -gt 45) {
        $State.PendingReason = ''
        $pending = ''
    }
    if ($panel -eq 'record') {
        $stale = $null -eq $State.TableRefreshedAt -or ($Now - [datetime]$State.TableRefreshedAt).TotalSeconds -ge 40
        if (-not $pending -and -not $stale) { return }
        if ($null -ne $State.LastSwitchReminderAt -and ($Now - [datetime]$State.LastSwitchReminderAt).TotalSeconds -lt 24) { return }
        $refreshVersion = if ($null -eq $State.TableRefreshedAt) { '' } else { ([datetime]$State.TableRefreshedAt).Ticks }
        $version = '{0}/{1}/{2}' -f $State.Round,$State.EventNumber,$refreshVersion
        if ($version -eq $State.LastSwitchVersion) { return }
        $State.LastSwitchReminderAt = $Now
        $State.LastSwitchVersion = $version
        $text = '「已有线索」已打开。切到「表格」刷新件数、均价和占格。'
        $State.ActiveNotice = @{ Text=$text; Until=$Now.AddSeconds(5.5); Panel='record'; Round=$State.Round }
        return $text
    }

    if (-not $pending -or $State.LastOpenEvent -eq $State.EventNumber) { return }
    if ($null -ne $State.LastOpenReminderAt -and ($Now - [datetime]$State.LastOpenReminderAt).TotalSeconds -lt 18) { return }
    $State.LastOpenReminderAt = $Now
    $State.LastOpenEvent = $State.EventNumber
    $text = "$pending。点「已有线索」，切到「表格」刷新。"
    $State.ActiveNotice = @{ Text=$text; Until=$Now.AddSeconds(5.5); Panel=''; Round=$State.Round }
    return $text
}
