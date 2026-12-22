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

## 从画面到出价

1. 记录、表格和已揭晓的卡片按范围和指标合并。两帧读数相同后才入账。固定词条纠错保留原始数字和单位，件均价与格均价分别存储。
2. `BoardPacking` 按末格位置核对连续占格，输出每个候选总格数的件数和价格边界。布局求解达到预算时保留已证明的限制。完整搜索可为抽样提供最多 96 个不同布局。
3. `DiscretePrice` 以件数和格数为状态，同时保存价格上下限和价格差的最大公约数。在同一组总价上应用两种均价，再对较窄的价格区间搜索实际图鉴组合。搜索未完成时只删除已证伪的金额。
4. `BoxConstraints` 分别在品类、品质和单件尺寸内传播全箱约束。每个分区与全箱按件数、占格以及占格减件数核对，避免跨分区重复计价。小规模问题还会联合枚举。唯一确定的数值同步到线索推荐。
5. `ScenarioSearch` 在已求得的布局和新生成的布局上尝试放置物品。候选必须重新通过每组的数量和价格检查才能用于线索信息价值。缺少样本时，从剩余的离散金额生成估值情景，保留估计性质的标识。
