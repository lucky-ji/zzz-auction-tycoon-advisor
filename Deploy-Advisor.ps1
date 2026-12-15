param([switch]$CheckOnly, [switch]$InstallMissing)

$ErrorActionPreference = 'Stop'

try {
    if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion -lt [version]'5.1') {
        throw '需要 Windows 10 或 11 桌面版自带的 Windows PowerShell 5.1。请双击 Deploy-Advisor.cmd。'
    }
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms, System.Runtime.WindowsRuntime
    $ocr = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]
    $language = [Windows.Globalization.Language, Windows.Globalization, ContentType=WindowsRuntime]
    $hasChinese = $ocr::IsLanguageSupported($language::new('zh-Hans-CN'))
    $hasEnglish = 'en-US' -in $ocr::AvailableRecognizerLanguages.LanguageTag
    $components = @(
        if (-not $hasChinese) { @{Tag='zh-CN'; Required=$true} }
        if (-not $hasEnglish) { @{Tag='en-US'; Required=$false} }
    )

    if ($InstallMissing) {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        try {
            $principal = [Security.Principal.WindowsPrincipal]::new($identity)
            if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
                throw '安装 Windows OCR 组件需要管理员权限。'
            }
        } finally { $identity.Dispose() }
        $restartNeeded = $false
        $englishFailed = $false
        foreach ($component in $components) {
            try {
                foreach ($feature in 'Basic','OCR') {
                    $name = 'Language.{0}~~~{1}~0.0.1.0' -f $feature,$component.Tag
                    $installed = Get-WindowsCapability -Online -Name $name
                    if ($installed.State -eq 'Installed') { continue }
                    if ($installed.State -eq 'InstallPending') {
                        $restartNeeded = $true
                        break
                    }
                    $result = Add-WindowsCapability -Online -Name $name
                    if ($result.RestartNeeded) {
                        $restartNeeded = $true
                        break
                    }
                }
            } catch {
                if ($component.Required) { throw }
                $englishFailed = $true
            }
        }
        if ($restartNeeded) { exit 10 }
        if ($englishFailed) { exit 11 }
        exit 0
    }

    Write-Host '拍卖大亨决策助手 · 检查运行环境'
    Write-Host ('Windows PowerShell {0}，桌面组件可用。' -f $PSVersionTable.PSVersion)
    Write-Host ('简体中文 OCR {0}，英语 OCR {1}。' -f $(if ($hasChinese) {'可用'} else {'缺少'}),
        $(if ($hasEnglish) {'可用'} else {'缺少'}))

    $powershell = Join-Path $PSHOME 'powershell.exe'
    if ($CheckOnly) {
        if (-not $hasChinese) { throw '简体中文 OCR 缺失。请在联网时双击 Deploy-Advisor.cmd 安装。' }
        if (-not $hasEnglish) { Write-Warning '英语 OCR 缺失。助手可以运行，数字识别可通过部署脚本补强。' }
    } elseif ($components.Count -gt 0) {
        Write-Host 'Windows 将请求管理员权限，通过 Windows Update 安装缺失的 OCR 组件。下载可能需要几分钟。'
        $arguments = @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $PSCommandPath),'-InstallMissing')
        try {
            $installer = Start-Process -FilePath $powershell -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        } catch {
            if (-not $hasChinese) { throw '需要管理员确认才能补齐简体中文 OCR。也可按使用说明在 Windows 设置中安装。' }
            Write-Warning '英语 OCR 未安装。已有简体中文 OCR，可以继续使用。'
        }
        if ($installer) {
            if ($installer.ExitCode -eq 10) {
                Write-Warning 'Windows 要求重启以完成组件安装。请重启电脑后重新运行部署脚本。'
                exit 10
            }
            if ($installer.ExitCode -eq 11) {
                Write-Warning '英语 OCR 安装失败。将继续检查简体中文 OCR 和程序启动。'
            } elseif ($installer.ExitCode -ne 0) {
                throw 'Windows OCR 安装失败。请检查 Windows Update 和组织策略，或按使用说明在设置中安装。'
            }
        }
    }

    $entry = Join-Path $PSScriptRoot 'app\AuctionTycoonAdvisor.ps1'
    & $powershell -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File $entry -SmokeTest
    if ($LASTEXITCODE -ne 0) {
        throw '程序自检未通过。请查看上方错误，或重启后再次运行部署脚本。'
    }
    Write-Host '自检通过。双击 Start-Advisor.cmd 启动助手。'
    exit 0
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
