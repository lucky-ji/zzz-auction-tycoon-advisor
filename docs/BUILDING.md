# Windows 构建指南

## 环境

- Windows 10 或 11 桌面版。
- 系统自带的 Windows PowerShell 5.1、.NET Framework 4.8 或更新的系统版本，以及其 `csc.exe` 编译器。
- 运行或执行带 OCR 的自检需要简体中文 Windows OCR。仅执行构建时，可以直接编译。

Git 用于获取源码。构建脚本会在 `.NET Framework` 的系统目录中定位编译器，并使用仓库内的脚本、C# 源码、图鉴、图标和说明。

## 编译单文件

在 Windows PowerShell 中运行以下命令。

```powershell
git clone https://github.com/lucky-ji/zzz-auction-tycoon-advisor.git
Set-Location zzz-auction-tycoon-advisor
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Portable.ps1
```

默认产物在 `dist\AuctionTycoonAdvisor.exe`。构建脚本会输出完整路径、字节数和 SHA-256。可通过 `-OutputPath` 另选路径。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Portable.ps1 -OutputPath .\out\AuctionTycoonAdvisor.exe
```

正常运行时，Windows 启动器把内置资源释放到用户临时目录，启动助手窗口，退出后清理运行文件。可把 EXE 单独拷贝到其他目录或电脑使用。

## 本机运行与检查

可以先运行以下回归测试。测试使用仓库内的图鉴和模拟读数，无需打开游戏或安装 OCR 语言包。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Layout.Tests.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Valuation.Tests.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Ocr.Tests.ps1
```

从源码运行时，可在仓库根目录双击 `Start-Advisor.cmd`。首次需要补装系统 OCR，可运行根目录的 `Deploy-Advisor.cmd`。安装步骤说明见 [使用指南](使用指南.md)。

构建后可用单文件版本运行自检。已安装简体中文 OCR 时执行下列命令，成功时退出码为 `0`，日志显示 `automatic smoke test passed`。

```powershell
$program = (Resolve-Path .\dist\AuctionTycoonAdvisor.exe).Path
$log = Join-Path $env:TEMP 'auction-advisor-smoke.log'
$run = Start-Process -FilePath $program -ArgumentList ('-SmokeTest -LogFile "{0}"' -f $log) -PassThru -Wait
Get-Content -LiteralPath $log
if ($run.ExitCode -ne 0) { throw "自检失败，退出码 $($run.ExitCode)" }
```

自检支持 `-ReplayFile <路径>`。若同时传入一张本地实战截图，日志还会显示识别阶段及截图状态。

## 版本发布

Windows 工作流会编译主分支和拉取请求，在 Actions 中归档单文件产物。正式发布时，从对应提交构建并验证 EXE，创建版本标签，再将同一份 `AuctionTycoonAdvisor.exe` 附到 GitHub Release。源码压缩包由 GitHub 从标签生成。
