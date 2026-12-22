# 《绝区零》拍卖大亨决策助手

<img src="app/auction-advisor.ico" width="72" alt="拍卖大亨决策助手图标" />

为《绝区零》Windows 客户端的「拍卖大亨」提供整窗识别、盲盒估值和竞拍决策参考。程序从可见游戏画面读取信息，由玩家在游戏中操作。

[下载与发布](https://github.com/lucky-ji/zzz-auction-tycoon-advisor/releases) · [使用指南](docs/使用指南.md) · [构建指南](docs/BUILDING.md) · [项目架构](docs/ARCHITECTURE.md) · [更新日志](docs/CHANGELOG.md) · [MIT 许可证](LICENSE)

## 快速开始

1. 从 Releases 下载 `AuctionTycoonAdvisor.exe`，双击运行。
2. 打开《绝区零》Windows 客户端，在简体中文环境下进入「迷宫诡域：拍卖大亨」。窗口化或无边框模式便于识别。
3. 在「操作比较」查看建议和目标金额。「线索与估值」保留本局确认的证据。「关于」可在应用内滚动阅读说明。

单文件版适用于 Windows 10 和 11，使用系统自带的 Windows PowerShell 5.1 与 .NET Framework。缺少简体中文 OCR 时，启动器会询问是否通过 Windows Update 补装。该步骤需要联网和管理员确认。

## 功能

- 自动识别选角、线索收集、抢拍、最终拍卖和结算，汇总已有线索、实线轮廓与虚线锚点。
- 从最后一个已知占格推算全箱最少格数，结合图鉴离散标价、每件均价和每格均价，显示全箱与六个品类的候选件数、占格和估值上下限。
- 用已揭晓的线索卡、记录、表格和棋盘共同约束出价情景，并比较线索费用、竞拍概率、期望收益和风险。
- 计算运行期间已确认的每局净收益和收益率，并按场次汇总终拍估值的误差与区间覆盖。

场次先验、概率和信息价值是基于模型的估计。线索较少时区间会更宽。规则、图鉴来源和回放记录见 [调研与策略](docs/调研与策略.md)。

## 工程结构

```text
app/                     WinForms 界面、OCR、线索与决策模型、图鉴和内置说明
platform/windows/        Windows 单文件启动器
docs/                    使用、构建、架构和版本说明
tests/                   棋盘、离散估值与固定词条识别回归测试
.github/workflows/       Windows 构建检查与产物归档
Build-Portable.ps1       从源码构建单文件 EXE
```

从仓库根目录执行下列命令即可构建。完整命令和独立 EXE 验证方式见 [构建指南](docs/BUILDING.md)。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Portable.ps1
```

## 许可证

项目原创代码、文档和图标采用 **MIT 许可证**。第三方资料以其权利人的授权为准。单文件版可在「关于」页查看随附的许可和第三方资料说明。[许可证全文](LICENSE) · [第三方资料说明](THIRD_PARTY_NOTICES.md)

开发者 [lucky-ji](https://github.com/lucky-ji)
