# AI-Driver · AI 驾驶

A modular AI racing driver designed to learn from human-accessible sensory inputs and driving experience, without relying on privileged simulator data. It explores grip limits, learns vehicle dynamics, and develops its own racing strategies.

**Development status** · The current offline prototype still uses simulator telemetry for navigation and safety checks. Training and racing with only information available to human drivers remains a research goal.

0.5.2 已完成两组游戏内短测。[第 026 期](reports/026-自主试探与快速学习.md)记录自主学习的局限和下一步。高速转向阻尼、制动反馈、同段失误处理和补油复用详见[第 025 期](reports/025-高速制动与重复失误.md)。80 个合成计时圈有效，尚未证明普遍提速。

0.5.1 离线单车开发包已完成本地打包。新增分车走线评价、局部横移试验、收车与回归控制。合成测试中新版训练快于冻结，仍慢于 0.5.0 训练。实测见[第 024 期](reports/024-赞德沃特制动与版本回归.md)。见[第 023 期开发日志](reports/023-分车走线与安全回归.md)和[0.5.1 验收清单](docs/0.5.1-车辆能力与走线.md)。

0.5.0 离线单车工程测试包已完成本地打包，新增分车区间试探与重复失误修正。[第 021 期](reports/021-分车试探与重复失误.md)列出使用方式、合成环道结果和待测项目。[第 022 期](reports/022-换车长测与走线对照.md)记录游戏内测试与局限，尚未验证等预算提速。仓库不含本机游戏资源、日志或更新所需的历史 ZIP。

0.4.5 已完成[法拉利赞德沃特 50 圈实测](reports/019-法拉利复盘与立项.md)。按[0.5.0 工作计划](docs/0.5.0-主动驾驶策略学习.md)推进。见[第 017 期后台标定](reports/017-后台标定与驾驶诊断.md)、[第 016 期选挡复盘](reports/016-选挡与走线复盘.md)、[第 015 期响应式面板](reports/015-响应式面板.md)与[第 014 期自主标定](reports/014-自主标定与离线验证.md)。见[工作台账](工作台账.md)、[学习边界与版本计划](docs/学习边界与版本计划.md)和[第 013 期实测](reports/013-赞德沃特实测与训练起步.md)。本文的竞技模式与面板的 A/B 踏板方案分属不同维度。

独立电竞车手项目，首个验证平台为 Assetto Corsa。以 B 模式研发驾驶能力，以 C 模式评估人机公平对抗，A 模式用于公开遥测条件下的对照。

- [M0 项目立项书](docs/项目立项书.md) 记录项目范围、开发顺序和验收要求。
- [三种竞技模式](docs/竞技模式.md) 定义比赛时允许的输入、输出和比较条件。
- [0.4 系列开发规划](docs/0.4-抓地力反馈与逐弯试探.md) 确定先标定车辆、再逐弯试探的顺序，以及两套控制方案的离线对照方法。
- [独立建库记录](reports/2026-12-19-独立建库.md) 记录来源、测试与限制。
- [M1 感知初测](reports/2026-12-19-M1.md) 与 [第 003 期开发日志](reports/003-长期记忆与安全收车.md) 记录 0.2.2 实机结果、0.2.3 代表圈选择和收车流程。
- [第 004 期实测复盘与开发计划](reports/004-赛车控制与接管复盘.md) 记录 0.2.4 的动力限制、逐圈降速、再次出车和接管选项。
- [第 005 期赛车控制离线回归](reports/005-赛车控制离线回归.md) 记录 0.2.5 的控制改动、对照数据和实机验收项目。
- [第 006 期自主赛车线与训练判定](reports/006-自主赛车线与训练判定.md) 记录 0.3.0 的规划接口、试车工况、异常样本和更新验证。
- [第 007 期手动挡、再次出房与车手对照](reports/007-再次出房与手动挡.md) 记录 0.3.1 离线结果和首次熟悉赞德沃特的两圈人工遥测。
- [第 008 期抓地观测与制动预测](reports/008-抓地观测与制动预测.md) 记录 0.4.0 开发包边界、逐帧回归和实机验收方法。
- [AC 原型](ai-driver/README.md) 和 [原型技术路线](ai-driver/技术路线.md) 保留已有成果。0.2.2 使用额外物理数据，仅供离线研发，尚未实现 A、B、C 的权限隔离。

后续开发在本仓库进行。WHU-AC 保留旧版历史及原始实机证据。M1 正在验证 B 模式必需的信息。0.3.0 仍为离线物理教师，记忆文件不得用作 B、C 的比赛输入，后续须独立验收权限边界。
