# 项目架构

`platform/windows/PortableLauncher.cs` 是单文件 EXE 的入口。它检查简体中文 Windows OCR，展开编译时内嵌的资源，并在后台启动 Windows PowerShell 5.1 的 WinForms 主程序。

| 源码 | 职责 |
| --- | --- |
| `app/AuctionTycoonAdvisor.ps1` | 界面、状态更新、内置使用说明和开发者链接 |
| `app/Capture.ps1`、`AutoGameCapture.ps1`、`LiveClues.ps1`、`ClueCapture.ps1` | 截取游戏窗口并识别阶段、角色、线索、棋盘和报价 |
| `app/AdvisorSession.ps1`、`ClueEvidence.ps1`、`Fusion.ps1` | 保留本局已确认的信息并构建估值约束 |
| `app/BoardPacking.cs`、`DiscretePrice.cs`、`ScenarioSearch.cs`、`Scenarios.ps1` | 布局、离散价格和价值情景计算 |
| `app/OutcomeModel.ps1` | 估算线索信息价值并比较出价方案 |
| `app/AuctionStats.ps1`、`EvidenceReminder.ps1` | 结算统计和刷新线索提示 |

`Build-Portable.ps1` 通过固定文件清单创建内置资源包，将同一个 ICO 用作 EXE 文件图标和应用窗口图标。启动器与 GUI 之间通过正常进程启动传递参数。识别和估值在后台运行空间执行，界面定期读取结果。

藏品图鉴和模型依赖游戏版本及简中界面布局。相关证据和验证回放见 [调研与策略](调研与策略.md)。
