param(
    [string]$OutputPath = (Join-Path $PSScriptRoot 'dist\AuctionTycoonAdvisor.exe')
)

$ErrorActionPreference = 'Stop'
$appDirectory = Join-Path $PSScriptRoot 'app'
$iconFile = 'auction-advisor.ico'
$payloadFiles = @(
    'AdvisorSession.ps1'
    $iconFile
    'auction-catalog.csv'
    'AuctionStats.ps1'
    'AuctionTycoonAdvisor.ps1'
    'AutoGameCapture.ps1'
    'BoardPacking.cs'
    'Capture.ps1'
    'ClueCapture.ps1'
    'ClueEvidence.ps1'
    'DiscretePrice.cs'
    'EvidenceReminder.ps1'
    'Fusion.ps1'
    'LiveClues.ps1'
    'Model.ps1'
    'OutcomeModel.ps1'
    'Scenarios.ps1'
    'ScenarioSearch.cs'
    '使用说明.txt'
)
$noticeFiles = @('LICENSE', 'THIRD_PARTY_NOTICES.md')

if ($PSVersionTable.PSEdition -eq 'Desktop') { Add-Type -AssemblyName System.IO.Compression }
$compiler = @(
    Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $compiler) { throw '没有找到 Windows .NET Framework 自带的 C# 编译器。' }

$resolvedOutput = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ([IO.Path]::GetExtension($resolvedOutput) -ne '.exe') { throw '输出文件应使用 .exe 扩展名。' }
$outputDirectory = Split-Path -Parent $resolvedOutput
[void][IO.Directory]::CreateDirectory($outputDirectory)

$tag = [guid]::NewGuid().ToString('N')
$work = Join-Path ([IO.Path]::GetTempPath()) ('auction-advisor-build-' + $tag)
[void][IO.Directory]::CreateDirectory($work)
$archivePath = Join-Path $work 'Payload.zip'
$compiledPath = Join-Path $work 'PortableLauncher.exe'
$pendingOutput = Join-Path $outputDirectory ('.auction-advisor-' + $tag + '.exe')
$launcher = Join-Path $PSScriptRoot 'platform\windows\PortableLauncher.cs'

try {
    $zipStream = [IO.File]::Open($archivePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $archive = [IO.Compression.ZipArchive]::new($zipStream,[IO.Compression.ZipArchiveMode]::Create,$true)
        try {
            foreach ($file in ($payloadFiles + $noticeFiles)) {
                $directory = if ($file -in $noticeFiles) { $PSScriptRoot } else { $appDirectory }
                $source = Join-Path $directory $file
                if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "缺少打包文件 $file" }
                $entry = $archive.CreateEntry($file,[IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime = [DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
                $sourceStream = [IO.File]::OpenRead($source)
                try {
                    $entryStream = $entry.Open()
                    try { $sourceStream.CopyTo($entryStream) }
                    finally { $entryStream.Dispose() }
                } finally { $sourceStream.Dispose() }
            }
        } finally { $archive.Dispose() }
    } finally { $zipStream.Dispose() }

    $arguments = @(
        '/nologo'
        '/target:winexe'
        '/platform:anycpu'
        '/optimize+'
        '/codepage:65001'
        ('/win32icon:' + (Join-Path $appDirectory $iconFile))
        '/reference:System.Windows.Forms.dll'
        ('/reference:' + (Join-Path (Split-Path -Parent $compiler) 'System.IO.Compression.dll'))
        ('/resource:' + $archivePath + ',AuctionTycoonAdvisor.Payload.zip')
        ('/out:' + $compiledPath)
        $launcher
    )
    & $compiler @arguments
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $compiledPath -PathType Leaf)) {
        throw '单文件 EXE 编译失败。'
    }

    [IO.File]::Copy($compiledPath,$pendingOutput)
    if ([IO.File]::Exists($resolvedOutput)) { [IO.File]::Replace($pendingOutput,$resolvedOutput,[NullString]::Value) }
    else { [IO.File]::Move($pendingOutput,$resolvedOutput) }
    $item = Get-Item -LiteralPath $resolvedOutput
    [pscustomobject]@{
        Path=$item.FullName
        Bytes=$item.Length
        SHA256=(Get-FileHash -LiteralPath $resolvedOutput -Algorithm SHA256).Hash
    }
} finally {
    foreach ($path in $archivePath,$compiledPath,$pendingOutput) {
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    [IO.Directory]::Delete($work,$false)
}
