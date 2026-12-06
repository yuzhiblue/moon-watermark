# moon-watermark 项目申报书

## 基本信息

- **项目名称**：moon-watermark
- **参赛者**：yuzhiblue
- **联系方式**：13588235094
- **GitHub 仓库链接**：https://github.com/yuzhiblue/moon-watermark
- **项目方向**：MoonBit 图像处理基础生态库 / 通用图像水印与溯源
- **是否为移植项目**：否（原创）

## 项目简介

moon-watermark 是 MoonBit 生态的**通用图像水印基础库**，打通"嵌入身份标识 → 提取验证 → 溯源到人"完整链路：**可见水印**（文本 / 点阵 / Logo / 平铺）做威慑，**不可见水印**（LSB / DCT 域）做取证，**溯源 API**（`trace_dots` / 盲检测）定位泄漏源。直播搬运、电商盗图、内部泄密溯源是普遍痛点，而 mooncakes 现有图像包均无此能力——**图像水印在 MoonBit 生态是空白**，本库补齐，下游直播贴片工坊、电商防盗图工具等直接复用。技术上以亮度域 DCT 嵌入保证抗 JPEG 重压（真实照片 q85/q60 往返实测可提取）。

## 核心功能范围

- **可见水印四通道**：文本（内置 5×7 拉丁字 + **Cjk16 中文点阵：GB2312 一级字 3755 个 + ASCII/符号 96 个**，混合文本一条渲染）、点阵（确定性 PRNG，同 seed 可溯源）、Logo、平铺；支持缩放、透明度、任意角度旋转（45° 斜向防盗播）。
- **不可见水印（LSB）**：RGB 逐位嵌入 + key 混淆，错误 key 在 magic 校验处被拒；容量 = 宽×高×3/8 字节；PSNR 76.98dB。
- **不可见水印（DCT 域）**：8×8 分块 DCT-II + 中频系数 QIM 量化，亮度域与 JPEG 编码一致，JPEG 重压可提取（q85 默认 `delta=24`、q60 用 `delta=48`）；PSNR 50.9dB。
- **验证与溯源**：`verify_dots` / `verify_invisible` / `extract_dct` + `trace_dots`（候选 seed 定位泄漏源）+ 盲检测 `detect_lsb/detect_dct`（先判"是否被标记"再深入提取）。
- **组合嵌入与工程化**：`embed_all` 一次叠加多通道（LSB/DCT 互斥返回 Err）；容量规划 API；配置 JSON 序列化；越界防护 `auto_shrink`（v0.1.11）；文件 CLI + 性能基准 `cmd/bench` + 真实场景 E2E `cmd/e2e`（模拟直播画面 → 嵌入 → JPEG 转码 → 溯源锁定）。
- **质量与边界**：102 测试全过（边界矩阵、盲检测、组合、旋转、越界/自动缩放、JPEG 往返）、CI 绿、`--deny-warn` 零警告；诚实声明：不可见水印非强加密、不抗几何攻击（坐标依赖），密钥由持有方管理。

## 预期验收产物

- **mooncakes 发布**：`yuzhiblue/moon-watermark` v0.1.12，`moon add` 即用全部 API；
- **可复现**：README（目标/安装/用法/示例/鲁棒性矩阵/性能基准）+ 可运行示例（CLI / bench / e2e 一键 `moon run`）+ E2E 产物入库；
- **持续集成**：GitHub Actions 覆盖 check（零警告门禁）/ build / test，主分支全绿；
- **开源许可**：Apache-2.0（OSI 认可），原创实现，依赖社区包许可兼容。

## 参考或依赖说明

原创实现，不移植开源项目；依赖 MoonBit 社区基础包 `mizchi/image`（PNG/JPEG IO）与 `moonbitlang/x/fs`（CLI），与 Apache-2.0 兼容。Cjk16 字形数据派生自 Noto Sans CJK（Copyright 2014-2021 Adobe，SIL OFL 1.1）：仓库已附 `fonts/OFL-1.1.txt` 许可全文与 `THIRD_PARTY_NOTICES.md` 归属声明（未分发字体文件本身、未使用 Reserved Font Name），生成脚本入库可复现，库本身无运行时外部资源依赖。

## 附记：正式验收反馈的修复（v0.1.23）

以上正文为十一月提交时的快照。正式验收指出两个缺陷，已在 **v0.1.23** 修复并入库（详见 README「状态」与「溯源判定」章节）：

- **缺陷一（无水印图被误判为通过）**：`verify_dots` 从单一二值命中率判据升级为**三条独立判据合取**——新增 `dot_signal_contrast`（连续局部暗信号：点位暗斑形状判据，局部自归一）、`calibrated` 默认由 `false` 改为 `true`（与 `trace_dots` 对齐）、自标定的零假设点集新增 `filter_pts` 剔除候选水印真实落点。实测（`cmd/calibrate` 可复现）：1024 张干净结构图上旧规则虚警 9 例 → 多对照 4 例 → 三判据合取 **0 例**；已嵌入图真阳性 47/80（非几何退化 47/48）。复现入口：`moon run cmd/review`（案例 F）、`moon run cmd/calibrate`（实验三 / 实验五）。
- **缺陷二（两种嵌入方式同时用却报告成功、载荷已丢）**：`embed_all` 固定通道一序（可见全部先嵌 → 不可见最后）、新增 `tiled_cfg` 通道、LSB/DCT 互斥返回 `Err`，并在返回 `Ok` 前**从最终图像回读校验载荷**（`check_payloads`）——`Ok` 现在等价于「载荷确实可取回」。CLI `cmd_embed` 不再自行拼接顺序，报错即不写文件。复现入口：`moon run cmd/main -- embed a.png b.png --lsb UID-001 --dct UID-002`（报错且不产出文件）。
- **复查发现的三条同类问题（同样已修 + 固定回归）**：局部暗信号的对齐半径实际是 ±2 而非文档承诺的 ±1（四角对齐下两窗不同心）；`dot_size` 无上限，极端值会让 `embed_dots` 分配 ≈ 8 GiB 并整数溢出（实测挂死测试套件），现限定 `[1,64]`、嵌入侧 `Err`、验证侧退化为空点集拒判；可见通道之间也会互相覆盖——密铺不透明平铺会把携带来源 seed 的点阵整幅刷白而 `embed_all` 仍报 `Ok`，现固定为**文本 → 平铺 → 点阵 → 不可见**并让 `check_payloads` 也自检点阵通道。复现入口：`moon run cmd/review`、`cmd/calibrate`（实验五）与 `dots_wbtest.mbt` / `embed_all_wbtest.mbt` 的 v0.1.23 测试组。
- **当前质量门禁**：142 项测试全过（新增 19 项 v0.1.23 回归测试）、`moon info` 无公开接口变化、`moon check --target all --deny-warn` 零警告、`dots.mbt`/`verify.mbt`/`embed_all.mbt` 无未覆盖行、CI 绿。
