# moon-watermark

MoonBit 图像水印算法库：**可见水印**（文本 / 随机点阵 / Logo / 平铺）+ **不可见溯源水印**（LSB / DCT 域），提供 embed / extract / verify / trace API 与配置 JSON 序列化。内置中文点阵字形（Cjk16）与可扩展的 `GlyphProvider` 字形接口。定位为**通用图像水印基础库**——电商防搬运、素材预览防盗、图片版权确权、内部泄密溯源、API 图片追踪、直播防去重等场景开箱即用。

## 功能矩阵

### 可见水印（已实现）

| 类型 | API | 说明 |
| --- | --- | --- |
| 文本水印 | `RgbaImage::embed_text` + `TextConfig` | 内置 5×7 点阵字体（A-Z / 0-9 / 常用符号）+ **16×16 中文点阵（Cjk16，GB2312 一级字 3755 个 + ASCII/符号 96 个，v0.1.10）**；`TextConfig.font` 切换，支持缩放、透明度、定位、**角度旋转**（`angle`，45° 斜向防盗播水印）。Cjk16 含汉字+ASCII：**混合文本**（中文标语+英文标识+数字/时间戳）一条水印完整渲染；生僻字/自定义品牌字形用 `BitmapFont::with_cjk16(extra)` 补充。**越界防护（v0.1.11）**：水平文本超宽/超高默认报错，`auto_shrink=true` 自动缩小适配 |
| 随机点阵水印 | `RgbaImage::embed_dots` + `DotConfig` | 确定性 PRNG（xorshift64）按网格落点；**同一 seed 完全可复现 → 可提取、可溯源** |
| Logo 水印 | `RgbaImage::embed_logo` | 任意 RGBA 图叠加，支持透明 PNG |
| 平铺水印 | `RgbaImage::embed_tiled` + `TiledConfig` | 全幅网格平铺，防截屏/盗摄 |

### 不可见水印（已实现）

| API | 说明 |
| --- | --- |
| `RgbaImage::embed_invisible` + `extract_invisible` | LSB 逐位嵌入（**仅写入 RGB 三通道 LSB**，位移 24/16/8，绝不触碰 Alpha 通道；v0.1.19 修复旧版末组位误落 Alpha 的缺陷）；key 派生 keystream 整体混淆，错误 key 在 magic 校验处被拒绝；容量 = `宽×高×3/8` 字节 |
| `RgbaImage::embed_dct` + `extract_dct` | **DCT 域**：亮度域（BT.601 Y）8×8 分块 DCT-II，中频系数 (4,1) QIM 嵌入（与 JPEG 亮度分量一致，抗色度量化）；`delta` 默认 24，**JPEG 重压可提取**（自然纹理 q85 默认通过；强压缩 q60 建议 `delta=48`）；容量 = 完整 8×8 块数/8 字节 |

### 提取、验证与溯源（已实现）

| API | 说明 |
| --- | --- |
| `extract_dots` | 用同一 `DotConfig` 复现点位置，统计深色命中率（0.0~1.0）；**注意这是绝对命中率**，暗色调原图天然偏高，严谨判别请用 `dot_contrast` / `verify_dots` |
| `dot_contrast` | **多对照成对信号（v0.1.18）**：目标点位命中率 − median(k 组对照点位命中率)，`controls` 默认 k=8（设 1 则与单对照完全一致）。对照组由 seed 确定性派生（同密度、未画点处），同一张图上两侧用同一亮度阈值统计 → 原图暗区/纹理的系统性偏差被自动扣除。未嵌入图 contrast≈0（暗图不再假阳性）；已嵌入图 contrast 显著 >0。**标定数据**：单对照在渐变/棋盘等结构图型上存在 0.9% 虚警（1024 样本实测 9 例），多对照压至 0.4%（4 例），自标定后 0 例——见 `cmd/calibrate` 实验一/二/三 |
| `dot_signal_contrast` | **连续局部暗信号（v0.1.23）**：在每个点位的 5×5 核心窗取**最暗 `dot_size` 个像素**均值，减去紧邻环带（第 2~3 圈）均值，±1 像素对齐取最强；再与 k=8 组对照点位的同统计量取中位数作差。二值命中率只有 ≈8 个采样点、非 0 即 1（p≈0.5 时 sd≈0.18），干净结构图能凭运气越过阈值；本判据是**局部自归一的连续量**，渐变/缓变光照在对称邻域上内外均值相等 → 天然为 0，与二值判据的错误模式互不相关 |
| `verify_dots` | **三条独立判据全部达标才判存在（v0.1.23）**：① 多对照二值 `dot_contrast ≥ threshold`（默认 0.4）；② 连续局部暗信号 `dot_signal_contrast ≥ signal_threshold`（默认 25 亮度）；③ 图像自标定显著性检验——两个统计量还须分别超过本图自身本底（8 个独立 null seed **剔除真实落点**后的最大值 + 余量，默认 0.05 / 6.0）。`calibrated` **默认由 `false` 改为 `true`**（与 `trace_dots` 一致；此前默认不一致正是验收复现的误判路径）。**实测（`cmd/calibrate` 可复现）**：1024 张干净结构图虚警 **0 例**（实验三）；已嵌入图真阳性（实验五，4 平滑图型 × 4 seed = 16 样本 × 5 种退化）无损 **16/16**、JPEG q85 **16/16**、缩放一半 **15/16**，旋转 5°/裁上半幅 **0/16**（属已文档化拒绝域） |
| `verify_invisible` | LSB 水印 magic 校验 |
| `trace_dots` | 对候选 `DotConfig` 数组逐一算多对照 `dot_contrast`，返回信号最强且与次强差距 ≥ margin（默认 0.15）的候选索引；**-1=无候选达标（v0.1.23 含「二值达标但点位无孤立暗斑结构」），-2=候选歧义/未显著超过本图本底不误锁**，≥0=唯一强指向候选。**`calibrated` 默认 `true`（v0.1.19 起）**：默认启用图像自标定显著性检验，v0.1.23 起**二值与局部暗信号两个统计量都要**显著高于本图本底（8 个独立 null seed 剔除真实落点后的最大值 + margin）才指认，否则返回 -2——兑现「点阵通道拒绝域：只报无法确定、不输出错误指认」。传 `calibrated=false` 可回退为仅按 margin 判定。**输出语义是统计证据而非最终裁决**：最终归属判定应结合分发台账交叉核验。分发场景为每个接收者分配独立 seed（v0.1.15 引入，v0.1.18 升级为多对照+默认自标定） |
| `extract_dct` | DCT 水印 magic "MD" + 长度校验；JPEG/PNG 往返均可提取；`delta` 可选参数须与嵌入侧一致 |
| `detect_lsb` / `detect_dct` | **盲检测**：不依赖 key/delta，仅读帧头 magic + 长度合理性判断"是否被标记"——溯源第一问（拿到疑似泄漏帧先判断，再决定深入提取）；注意带 key 混淆的 LSB 帧无 key 检不出（文档化语义） |
| `RgbaImage::lsb_capacity` / `dct_capacity` | 查询各通道可用 payload 容量（字节，扣除帧头），嵌入前规划"这条 payload 走 LSB 还是 DCT" |
| `RgbaImage::embed_all` + `EmbedOptions` | **组合嵌入的唯一入口**：一次调用按配置叠加文本/点阵/平铺/LSB/DCT（可选通道），面向逐帧应用（直播贴片）复用。固定顺序**可见全部先嵌（文本→点阵→平铺）→ 不可见最后**；LSB 与 DCT 互斥返回 `Err`，不静默降级。**v0.1.23 写后回读自检**：返回 `Ok` 前从最终图像回读各不可见通道载荷，取不回或不一致即 `Err` —— 因此 `Ok` 的含义是「载荷确实可取回」，而非「写入函数没报错」 |

### 图像 IO（基于 `mizchi/image`）

`decode_png` / `encode_png` / `decode_jpeg` / `encode_jpeg` / `resize` / `crop` / `rotate`（任意角度，逆映射最近邻；90/180/270 精确搬运）

### 不可见性度量（已实现）

| API | 说明 |
| --- | --- |
| `psnr(orig, marked)` | 峰值信噪比（dB），量化嵌入前后可感知差异；尺寸不一致返回 `None` |

实测（128×128 纹理测试图）：**LSB 不可见水印 PSNR 76.98dB**（>40dB，肉眼不可察）· **DCT 域水印 PSNR 50.9dB（`delta=24`）/ 45.3dB（`delta=48`）**（亮度域嵌入，均 >40dB 肉眼不可察）· **点阵可见水印 25.07dB**（明显可见，起威慑作用）。

### 配置持久化（已实现）

`text_config_to_json/from_json`、`dot_config_to_json/from_json`、`tiled_config_to_json/from_json`（core `@json`，seed 以 Number 表示）

### 典型应用场景

四种能力可按需组合，覆盖图片保护的常见诉求：

| 场景 | 推荐能力 | 机制 |
| --- | --- | --- |
| 电商主图 / 详情页防同行盗图 | 可见（Logo / 文本） | 店铺名 + 商品信息角落或平铺，搬运必留痕 |
| 素材 / 图库预览防盗 | 可见 + 不可见 | 预览图盖半透明水印；样图嵌客户 ID |
| 内部设计稿 / 文档截图泄密溯源 | `trace_dots` | 每个员工 / 供应商独立 seed，外泄即定位 |
| 图片版权确权（摄影 / 插画 / 设计） | LSB / DCT 不可见 | 创作时嵌入作者 ID + 时间，维权时提取作证；经压缩分发时选 DCT |
| API 图片 / 头像接口追踪 | LSB / DCT 不可见 | 按调用方嵌入 ID，识别爬虫、盗链、二次分发；CDN 压缩链路选 DCT |
| 广告 / 营销素材渠道追踪 | `trace_dots` | 不同投放渠道不同 seed，泄漏渠道一测便知 |
| 社交 / UGC 平台防二创搬运 | 平铺 | 全幅网格水印，截图翻拍仍可见 |
| 直播 / 视频切片防搬运 | 可见 + 点阵（动态） | 平台名 + 时间戳 + 观众 ID，配合 OBS 浏览器源落地 |
| 报告 / 报表 / 合同截图防外泄 | 平铺 + 文本 | 公司名 + 部门，截屏即留痕 |
| 取证存证 | 文本 + LSB | 时间 + 拍摄者身份，形成证据链 |

选型速记：**要看得见震慑 → 可见水印**；**要看不见取证 → LSB**；**图片要过 JPEG/压缩链 → DCT**；**要出事能定位人 → 按接收者分发 seed 走 `trace_dots`**。

## 安装

```bash
moon add yuzhiblue/moon-watermark
```

## Quick Start

完整可运行示例见 `cmd/main/main.mbt`（`moon run cmd/main`）。库外使用时需引入依赖与模块：

```moonbit
// 依赖：moon add yuzhiblue/moon-watermark
// import：
//   import "yuzhiblue/moon-watermark" @lib
//   import "moonbitlang/core/encoding/utf8" @utf8   // 中文 payload 转 UTF-8 字节
//   import "moonbitlang/core/bytes" @bytes           // Bytes 切片（decode_png 结果）
//
// 注意：String::to_bytes 在 MoonBit 中返回 UTF-16，不可直接作 payload，
// 必须经 @utf8.encode 转码（含 ASCII：@utf8.encode("UID-001")）。

// 1. 生成测试图（或 decode_png 解码真实图片）
let img = @lib.RgbaImage::new(320, 240, 0xFFFF_FFFF)

// 2. 组合嵌入：文本（右下角 45° 斜向）+ 点阵（seed=接收者 ID）+ LSB（观众 ID）
//    embed_all 返回 Result（任一通道失败即 Err，不产生半成品）
//    v0.1.12 起 with_font 可直接设 angle（45° 斜向防盗播水印）
let tcfg = @lib.TextConfig::with_font("LIVE", 8, 200, 2, 0.6, 0xFF00_00FF, "ascii5x7", angle=45.0)
let dcfg = @lib.DotConfig::default()
let opts : @lib.EmbedOptions = {
  text_cfg: Some(tcfg),
  dot_cfg: Some(dcfg),
  tiled_cfg: None,                          // v0.1.23：平铺也走统一顺序
  lsb_payload: Some(@utf8.encode("UID-001")),
  lsb_key: Some(42L),
  dct_payload: None,
  dct_delta: 24,
}
let marked = match img.embed_all(opts) {
  Ok(m) => m
  Err(e) => { println("embed failed: \{e}"); abort() }
}

// 3. 盲检测 → 提取验证（溯源链路：先 detect 再 extract）
if @lib.detect_lsb(marked) { println("marked ✓") }
let back = @lib.decode_png(marked.encode_png().unwrap_or(Bytes::new())).unwrap_or(img)
let contrast = @lib.dot_contrast(back, dcfg)          // 二值成对信号
let signal = @lib.dot_signal_contrast(back, dcfg)     // v0.1.23 连续局部暗信号
let ok = @lib.verify_dots(back, dcfg)                 // 三判据合取，默认自标定
```

## 命令行工具（文件模式 CLI）

`cmd/main` 提供文件 IO 的 CLI（v0.1.7 起，基于 `moonbitlang/x/fs` 社区包）：

```bash
# 嵌入：文本 + 点阵 + LSB 不可见水印，输出 PNG/JPEG（按扩展名）
moon run cmd/main -- embed in.png out.png --text "LIVE 2026-10-03" --font cjk16 --lsb "UID-001" --key 42

# 只嵌 DCT 域水印（抗 JPEG），delta 加大可抗更强压缩
moon run cmd/main -- embed in.jpg out.jpg --dct "UID-001" --delta 48

# 验证
moon run cmd/main -- verify-dots out.png            # 点阵成对对照信号 + 判定（contrast / verify）
moon run cmd/main -- verify-lsb out.png --key 42    # LSB 提取（key 必须与嵌入一致）
moon run cmd/main -- verify-dct out.png --delta 48  # DCT 提取（delta 必须与嵌入一致）

# 无参数 = 内存演示（原 Quick Start 示例）
moon run cmd/main
```

要点：

- **`--lsb` 与 `--dct` 互斥（v0.1.23 起直接报错）**：DCT 重写亮度分量会破坏 LSB。旧版只打 warning、跳过 DCT 却仍写出文件并打印 `saved:`——用户以为两个载荷都在图里，实际已丢一个。现在两个 flag 同时给出时打印 `error:` 行并中止嵌入、**不写任何文件**（库层 `embed_all` 同样返回 `Err`；沿用 CLI 既有约定，错误只以 `error:` 行报告，进程本身不返回非零码）。
- **`--tiled` 不再盖掉不可见水印（v0.1.23）**：旧版 CLI 把平铺画在 LSB 之后，全幅半透明平铺盖过 LSB 帧头区，载荷已丢却仍打印 `saved:`。现在 CLI 把所有通道交给 `embed_all` 统一编排：可见通道（文本→平铺→点阵，点阵最后落笔）一律先嵌、不可见通道最后，且**写后回读自检**——只有载荷真能从最终图像取回才写文件。
- **嵌入与提取的 `--delta` 必须一致**：DCT 提取按同一量化网格判定奇偶，两侧不一致会全部错位。
- **`--opacity` 同时作用于文本与点阵水印**；文本默认放在**右下角**（避开不可见水印的左上角头部区），默认文本为 `LIVE`。
- **`--auto-shrink`**：文本超出画布时自动缩小字号适配（对应库 `TextConfig.auto_shrink`）；不传则报错、不写出半成品。
- **payload 按 UTF-8 编码**：`String::to_bytes` 在 MoonBit 中返回 UTF-16，CLI 已用 `@encoding/utf8` 统一转码（含中文 payload）。
- 水印组合顺序：**库层与 CLI 共用 `embed_all` 一序**（v0.1.23）——可见水印（文本/平铺/点阵/Logo）全部先嵌、不可见水印最后，避免可见通道覆盖 LSB 头部区或抹淡 DCT 块；点阵排在全部可见通道**最后**（v0.1.23），否则密铺的不透明平铺会把携带来源 seed 的点阵整幅刷掉、`embed_all` 仍返回 `Ok` 而溯源线索已丢失。**`embed_all` 中 LSB 与 DCT 互斥返回 Err**（不静默降级），并在返回 Ok 前从最终图像回读校验载荷；CLI 沿用同一策略（报错即不写文件）。

## 演示

嵌入前后对比（2×2：**左上原图 → 右上 LSB 不可见水印 → 左下可见水印 → 右下差异标记**，红色点为 LSB 实际改动位置——512×288 图仅 28 px，占比 0.02%，肉眼不可察）：

![嵌入前后对比](docs/demo/compare.png)

溯源演示（三位接收者持不同 seed，泄漏帧经 `trace_dots` 锁定接收者 C）：

![溯源演示](docs/demo/trace.png)

鲁棒性矩阵可视化（数据来自 `robustness_wbtest.mbt` 实测）：

![鲁棒性矩阵](docs/demo/matrix.png)

## 真实场景链路演示（E2E）

以一张模拟直播画面（`assets/live_frame.png`）跑通**贴片嵌入 → JPEG 转码 → 溯源验证**全链路，覆盖"直播去重 + 防盗播溯源"真实用法：

```bash
moon run cmd/e2e                 # 默认用 assets/live_frame.png
moon run cmd/e2e -- your.png     # 任意图片跑同一链路
```

链路与实测输出（`moon run cmd/e2e`，v0.1.23）：

1. **贴片三件套嵌入**：可见文本 `直播 UID-00421`（中下部字幕条上方，防盗播震慑；**cjk16 混合文本**——中文+英文+数字一条水印完整渲染，v0.1.10；v0.1.11 起 48px 字号完整落在画布内）+ 点阵 `seed=421`（观众 ID，溯源用）+ 平铺 `LIVE`（v0.1.23 起走 `EmbedOptions.tiled_cfg`，由 `embed_all` 统一排序）+ DCT `UID-00421`（抗平台转码的取证载体）；
2. **模拟平台转码**：`encode_jpeg(85)`（平台切片/分发必经的 JPEG 重压链路）→ 读回；
3. **溯源验证**（v0.1.23 起为二值 + 局部暗信号 + 自标定三判据）：
   - `dot_contrast` `0.658` + `verify_dots` → PASS（JPEG q85 后水印信号仍高于同图对照点位，且点位呈孤立暗斑结构）；
   - `extract_dct` 提取 UID `UID-00421` → 定位观众 421（DCT 域水印在亮度域嵌入，与 JPEG 量化域一致，转码后仍可提取）；
   - `trace_dots` 对候选 [seed 1, 2, 421] 溯源 → 唯一命中索引 2 → **锁定观众 C**（信号最高且与次高差距 ≥ margin，无歧义不误锁）。

![原图 → 水印图（E2E 产物）](assets/live_frame.png) → ![贴片水印后](docs/demo/e2e_watermarked.png)

转码产物 `docs/demo/e2e_jpeg.jpg` 即为"泄漏帧"，可直接对其重复上述验证。

## 溯源判定：输入输出案例集

点阵水印来源指认的判定规则，用六个可复现案例说明：**如何区分原图干扰、候选歧义与真实分发来源**，结构图型虚警如何被三级机制抑制，以及盲检测在溯源链路中的角色。以下输出由 `moon run cmd/review` 一键复现（判据实现见 `dots.mbt::dot_contrast` / `dots.mbt::dot_signal_contrast` 与 `verify.mbt::trace_dots`，误报率与锁定质量实测见 `cmd/calibrate`，回归测试见 `verify_wbtest.mbt` 与 `calibration_wbtest.mbt`）。

### 判定规则总览

| 判定问题 | 区分机制 | 判定出口 | 案例 |
| --- | --- | --- | --- |
| 原图干扰 | **多对照成对信号** `dot_contrast` = 目标点位命中率 − median(k=8 组对照命中率)。对照组由 seed 确定性派生（同密度、未画点处），同一张图上两侧用同一亮度阈值统计 → 原图暗区/纹理的系统性偏差在差值中自动扣除 | `verify_dots=false`、`trace_dots=-1`（无候选达标） | A |
| 候选歧义 | `trace_dots` 要求最高信号与次高信号差距 ≥ `margin`（默认 0.15）才锁定；不足即拒绝 | 返回 `-2`：候选歧义，**不误锁**，转人工复核 | B |
| 真实分发来源 | 分发时为每个接收者分配独立 seed；泄漏帧上只有真实来源候选的 contrast 显著 > 0（错误 seed ≈ 0 甚至为负），且与次强候选拉开 ≥ margin | `trace_dots` 返回唯一索引（≥ 0） | C |
| 盲检测（溯源第一问） | `detect_lsb`/`detect_dct` 不依赖 key/delta，仅读帧头 magic + 长度合理性，回答「是否被标记」，再决定是否深入提取 | 未标记 → 溯源终止；已标记 → 进入提取（需正确 key/delta） | D |
| 结构图型虚警 | 单对照在渐变/棋盘等图型上有残余虚警（目标点位子集偏斜）：第一级**多对照 k=8** 压制对照侧噪声；第二级 `calibrated=true` **自标定显著性检验**——候选须高于本图 null 本底 + margin 才输出 | 两级修复后 verify=false / trace=-2（不输出指认） | E |
| 采样方差型虚警（v0.1.23） | 二值命中率只有 ≈8 个采样点、非 0 即 1，干净结构图能凭运气越过 0.4（修复过程中的一次 1800 样本扫描实测 51 例，UI 色块图族 19%；该一次性工具未入库，可复现数据见下表）。第三级判据**连续局部暗信号** `dot_signal_contrast`：点位须呈「中心暗于紧邻环带」的孤立暗斑形状（`embed_dots` 的落笔形状），缓变结构天然为 0 | 三判据合取后 verify=false / trace=-1，`cmd/calibrate` 实验三 1024 样本虚警 **0 例** | F |

### 机制承诺边界（实测标定，`cmd/calibrate` 可复现）

| 指标 | 单对照（v0.1.17） | 多对照 k=8（v0.1.18） | + 自标定（v0.1.19） | + 暗信号三判据（v0.1.23 现行默认） |
| --- | --- | --- | --- | --- |
| 未嵌入图误报率（64 seed × 16 图型 = 1024 样本，阈值 0.4） | 9/1024 ≈ **0.9%** | 4/1024 ≈ **0.4%** | **0/1024** | **0/1024** |
| 最大虚警 contrast | 0.5 | 0.492 | — | — |

上表与下表都是 `cmd/calibrate` 一键可复现的实测输出（v0.1.23 起将真阳性矩阵固定为**实验五**，不再依赖一次性扫描脚本）。修复过程中曾跑过一批独立的大规模扫描（9 族程序化结构图 × 200 变体 = 1800 样本）作为定位依据：**旧默认（仅二值命中、`calibrated` 缺省 `false`）虚警 51 例（2.8%，UI 色块图族高达 19%）**；该一次性工具未入库，因此上面的 1024 样本与下面的 80 样本才是可复核口径。其中 180 样本（5 图型 × 3 变体 × 12 seed）已作为回归测试固定下来（`verify_wbtest.mbt`）。

| 已嵌入图真阳性（实验五：16 样本 × 5 种退化） | 无损 | JPEG q85 | 缩放一半 | 旋转 5° | 裁上半幅 | 合计 |
| --- | --- | --- | --- | --- | --- | --- |
| v0.1.23 默认（三判据合取） | 16/16 | 16/16 | 15/16 | 0/16 | 0/16 | **47/80** |
| 仅二值判据（旧上限） | 16/16 | 16/16 | 16/16 | 1/16 | 0/16 | 49/80 |
| 自标定宽余量 0.15/12.0 | 16/16 | 16/16 | 15/16 | 0/16 | 0/16 | 47/80 |

要点：**非几何退化上三判据合取几乎不掉真阳性（47/48）**——多出的两道判据不是拿召回换精确率；旋转/裁切属于点阵通道已文档化的拒绝域（几何变换改变归一化网格的参考尺寸），本表如实报数、不作为通道能力宣传。宽余量对照档说明：在本样本集上把自标定余量抬到 0.15/12.0 **并不改变真阳性**，即默认余量 0.05/6.0 的保守取值不是召回损失的原因。

**语义声明**：`trace_dots` 的 `≥0` 输出是「唯一强指向候选」，属**可复核的统计证据**，不构成"算法单独定案"；最终归属判定 = 库输出证据 × 持有方分发台账交叉核验。**点阵通道拒绝域**（只报"无法确定"，不输出指认）：v0.1.19 起 `trace_dots` 默认开启自标定显著性检验（`calibrated` 默认 `true`），v0.1.23 起 `verify_dots` 默认与之对齐（同样默认 `true`）**且两者都额外要求局部暗信号达标**——统计量须显著高于本图 null 本底才输出判定，否则返回 -1/-2；此外，原图背景暗像素占比 >60%、高频二值纹理（噪声图 / 密集文字截图）、强几何变换（裁剪 / 旋转 / 缩放）——此类场景请改走 DCT/LSB 通道并以上层台账兜底。

### 实际运行输出（`moon run cmd/review`）

```text
================================================================
moon-watermark 溯源判定案例集（多对照信号 + 暗信号 + 自标定，v0.1.23）
点阵溯源的判定情形：原图干扰 / 候选歧义 / 真实分发来源 / 结构图型虚警
================================================================

--------------------------------------------------------------
案例 A：原图干扰（未嵌入水印的暗色原图 → 必须拒判）
--------------------------------------------------------------
A1 输入：64×64 纯暗图（未嵌入任何水印），候选 seed=42
    绝对命中率（旧判据）= 1   ← 旧判据在此假阳性 verify=true
    dot_contrast（新判据）= 0   verify_dots = false
    trace_dots = -1  → -1 = 无候选达标，不误锁（正确）
A2 输入：64×64 暗纹理图（亮度 20/150 伪随机，未嵌入），候选 seed=42
    绝对命中率（旧判据）= 1   ← 暗纹理系统抬高命中率
    dot_contrast（新判据）= 0   verify_dots = false
    trace_dots = -1  → 原图干扰被对照项扣除，正确拒判
结论：原图干扰由成对对照机制自动扣除——未嵌入图 contrast ≈ 0，
      verify_dots=false、trace_dots=-1；假阳性在回归测试中固化。

--------------------------------------------------------------
案例 B：候选歧义（信号不可区分 → -2 拒绝误锁；可区分 → 唯一命中）
--------------------------------------------------------------
B1 输入：嵌入 seed=42 的图，候选 = [cfg42, cfg42]（信号并列）
  候选[0] seed=42  dot_contrast=1  达标（阈值 0.4）
  候选[1] seed=42  dot_contrast=1  达标（阈值 0.4）
    最高 − 次高 = 0 < margin(0.15)  →  trace_dots = -2
    → -2 = 候选歧义，无法唯一确定来源，转人工复核（不误锁）
B2 输入：同一张图，候选 = [cfg46(错误seed), cfg42(正确seed)]
  候选[0] seed=46  dot_contrast=0  未达标（阈值 0.4）
  候选[1] seed=42  dot_contrast=1  达标（阈值 0.4）
    →  trace_dots = 1  → 唯一命中索引 1（正确 seed）
结论：能区分时差距 > margin 即锁定；不能区分时返回 -2——
      「歧义」与「命中」由同一阈值体系统一判定，无中间模糊态。

--------------------------------------------------------------
案例 C：真实分发来源（分发独立 seed → 泄漏帧唯一锁定）
--------------------------------------------------------------
C 输入：嵌入 seed=421（观众C）的图 → JPEG q85 转码 → 读回
        候选 = [seed=1(观众A), seed=2(观众B), seed=421(观众C)]
  候选[0] seed=1  dot_contrast=0  未达标（阈值 0.4）
  候选[1] seed=2  dot_contrast=0  未达标（阈值 0.4）
  候选[2] seed=421  dot_contrast=1  达标（阈值 0.4）
    verify_dots = true（JPEG q85 后仍通过）
    trace_dots = 2（0=观众A 1=观众B 2=观众C）→ 锁定观众 C（seed 421）——泄漏来源唯一确定
结论：分发时为每个接收者分配独立 seed，泄漏帧的 contrast 只在
      真实来源候选上显著 >0 → trace_dots 返回其索引，溯源到人。

--------------------------------------------------------------
案例 D：盲检测（溯源第一问：先判「是否被标记」再提取）
--------------------------------------------------------------
D1 输入：未嵌入的原图
    detect_lsb=false  detect_dct=false  → 未标记，溯源终止
D2 输入：嵌入 DCT 水印（UID-00421, delta=24）的图
    detect_dct=true  detect_lsb=false  → 已标记（DCT）→ extract_dct = UID-00421
D3 输入：嵌入 LSB 水印（UID-001, key=42）的图
    detect_lsb(无key)=false  ← 带 key 混淆的帧头不可见（已文档化语义）
    extract_invisible(错误key=43) None（magic 校验拒绝，错误 key 提取失败）；extract_invisible(正确key=42) = UID-001
结论：盲检测回答「是否被标记」（第一问，无需参数）；提取回答
      「标记内容是什么」（需正确 key/delta）。带 key 的 LSB 帧
      以持有方嵌入记录为溯源入口，边界已在 README 安全边界声明。

--------------------------------------------------------------
案例 E：结构图型虚警（渐变原图 → 多对照 + 自标定两级拒判）
--------------------------------------------------------------
输入：128×128 水平渐变图（0→255，未嵌入）
E1 单对照虚警 seed=57：单对照=0.5（≥0.4）→ 多对照(k=8)=0.20714285714285718 已被压制 → verify_dots=false（一级修复）
    verify_dots(无 calibrated)=false
E2 残余虚警 seed=55：多对照(k=8)=0.4073593073593073 仍 ≥0.4（目标点位自身偏斜，多对照无法消除）
    calibrated=true 自标定：0.4073593073593073 未显著高于本图 null 本底 + 0.05 → verify_dots=false（二级修复）
    verify_dots(calibrated=true)=false
结论：单对照在结构图型上存在 ~0.9% 虚警（1024 样本实测 9 例）；
      多对照压至 0.4%，自标定与暗信号三判据合取后压至 0。残余虚警由显著性检验兜底——
      机制的承诺边界以 cmd/calibrate 标定数据为准，不做绝对化表述。

--------------------------------------------------------------
案例 F：无水印结构图的方差型虚警（二值判据 → 暗信号判据，v0.1.23）
--------------------------------------------------------------
输入：200×150 UI 色块图（未嵌入任何水印）
F1 二值 contrast seed=16：0.538888888888889 ≥ 0.4 → 旧判定（仅此一项 + 未自标定）判 PASS（缺陷复现）
F2 局部暗信号 contrast=5.816666666666666 < 25（色块边界是缓变台阶，非孤立暗斑）→ 暗信号判据拒判
F3 verify_dots(calibrated=false)=false  verify_dots(默认)=false
F4 trace_dots 同图候选=-1（-1 = 无候选达标，不误指来源）
结论：虚警率与真阳性率以 cmd/calibrate 的可复现实验为准——
      实验三（16 图型 × 64 seed = 1024 干净样本）：单对照 9 例 →
      多对照 4 例 → 自标定 0 例 → v0.1.23 默认（二值 + 暗信号 + 自标定）0 例；
      实验五（4 平滑图型 × 4 seed × 5 种退化 = 80 已嵌入样本）：
      无损 16/16、JPEG q85 16/16、缩放一半 15/16；旋转/裁切 0/16、0/16——
      几何变换改变归一化网格参考尺寸，属点阵通道已文档化的拒绝域。
================================================================
判定规则速查（trace_dots 返回值语义）：
  >= 0  唯一命中 → 锁定该候选对应的分发来源（输入索引）
  = -1  无候选达标 → 原图未嵌入或候选均不匹配（原图干扰已扣除）
  = -2  候选歧义（最高 − 次高 < margin 0.15）→ 不误锁，转人工复核
================================================================
```

### 关键数值解读

- **案例 A（原图干扰）**：纯暗图 / 暗纹理图未嵌入时，旧判据「绝对命中率 ≥ 0.9」= 1 → **必然假阳性**（v0.1.14 及以前的已知缺陷）；成对对照 `contrast = 0` → 正确拒判。修复已在 `verify_wbtest.mbt` 的暗图假阳性测试组中固化（纯黑图、20/150 暗纹理图均 verify=false、trace=-1）。
- **案例 B（候选歧义）**：两个相同候选 contrast 并列 = 1，最高 − 次高 = 0 < margin(0.15) → `-2`；对照组中错误 seed contrast = 0 vs 正确 seed = 1，差距 > margin → 唯一命中。**「歧义」与「命中」由同一阈值体系统一判定**，不存在"大致锁定"的中间态。
- **案例 C（真实分发来源）**：JPEG q85 平台转码后，错误候选 contrast = 0（多对照中位数下，错误 seed 的目标命中率与对照命中率持平；单对照下甚至出现 −0.11 的负值——对照点位比目标点位更暗），真实来源 contrast = 1 → `trace_dots = 2`，指向观众 C。判据依赖"信号强度排序 + 差距"双条件，而非简单比零。
- **案例 D（盲检测）**：未嵌入图全部无参检出为 false；DCT 帧可无参检出并提取内容；带 key 的 LSB 帧无 key 检不出（帧头被 keystream 混淆掩盖，**已文档化语义**，非缺陷）——此类帧以持有方嵌入记录为溯源入口，边界见「设计说明·安全边界」。
- **案例 E（结构图型虚警）**：渐变图上 seed=57/55 单对照 contrast = 0.5 / ≥0.4（虚警）——原图未嵌入却被判"存在水印"，这是单对照机制的实测弱点。多对照（k=8）把 seed=57 修到 0.207；seed=55 因偏差出在目标点位自身仍 0.407，由 `calibrated=true` 自标定兜底拒判。**这是"用数据校准承诺"的直接体现**：机制能做什么、不能做什么，以 `cmd/calibrate` 的实测数据为准。
- **案例 F（采样方差型虚警 · 验收缺陷一）**：二值命中率在 `density=0.05` 下只有 ≈8 个采样点，每点非 0 即 1（p≈0.5 时命中率 sd≈0.18）——**无水印的结构图能凭运气越过 0.4**（UI 色块图族实测 19%）；叠加旧版 `verify_dots` 默认 `calibrated=false`（与 `trace_dots` 默认不一致），就产生了验收报告的「无水印图片被判通过」。v0.1.23 的修复：**新增连续局部暗信号判据**（要求点位呈 `embed_dots` 的落笔形状：孤立暗斑，缓变结构天然为 0）+ **`verify_dots` 默认开自标定** + **null 点集剔除真实落点**（避免 null 样本压中真水印而虚抬本底）。已嵌入图的真阳性以 `cmd/calibrate` 实验五为准（可复现）：非几何退化 **47/48**、合计 47/80（旋转/裁切属已文档化拒绝域）。回归测试：`verify_wbtest.mbt` 的 5 个 + `dots_wbtest.mbt` 的 4 个 v0.1.23 测试组。

## 性能基准（实测）

`cmd/bench` 可执行基准（core `@bench.single_bench`，10 样本自适应批量，中位数）：

```bash
moon run cmd/bench            # 320×240 … 1920×1080 四档
moon run cmd/bench -- 640 360 # 指定尺寸
```

实测（v0.1.10，MoonBit 0.10.14 native，渐变纹理测试图，payload 8 字节）：

| 操作 | 320×240 | 640×360 | 1280×720 | 1920×1080 |
| --- | --- | --- | --- | --- |
| `embed_text`（cjk16 右下角） | 85 µs | 85 µs | 85 µs | 110 µs |
| `embed_dots`（128 点） | 5.5 µs | 5.6 µs | 5.6 µs | 5.6 µs |
| `embed_invisible`（LSB） | 3.5 µs | 3.5 µs | 3.5 µs | 3.5 µs |
| `embed_dct`（delta=24） | 111 ms | 112 ms | 110 ms | 110 ms |
| `embed_all`（文本+点阵+LSB） | 95 µs | 98 µs | 94 µs | 118 µs |
| `encode_png` | 22 ms | 60 ms | 230 ms | 514 ms |

要点（与设计目标一致）：

- **嵌入成本与画面尺寸基本无关、与 payload 长度线性**：DCT/LSB 只改写 payload 所需区域（**12 字节帧 = 4B 头 + 8B payload = 96 bit**：DCT 96 个 8×8 块 / LSB 32 像素），文本只渲染文本区域——贴片工坊逐帧调用 `embed_all` 的成本稳定在 ~100 µs 级，不随分辨率放大；
- **DCT 是最重路径**（~110 ms，全 DCT-II 逐块变换，wasm 解释模式）；逐帧实时流建议走 LSB/点阵组合，DCT 用于关键帧取证；
- **编码 IO 随尺寸线性**（PNG 1080p ~0.5 s），生产链路建议编码走并行或选择 JPEG（`encode_jpeg(85)` 远快于 PNG，且 DCT 水印本就抗 JPEG）。

## 鲁棒性测试矩阵（实测）

`moon test` 的 `robustness_wbtest.mbt` 实测数据（128×128 测试图，`DotConfig::default()`，density=0.05）：

> 符号含义：**✅ 通过/可提取** · **❌ 该攻击下提取失败**（水印特性，见说明列）· **⚠️ 已知边界**（点阵在纯裁剪下失效）。❌ 不是功能缺失——每种水印各有适用链路，表格与说明列给出替代方案。

| 攻击 | 点阵水印命中率 | LSB 不可见水印 | DCT 域水印 | 说明 |
| --- | --- | --- | --- | --- |
| PNG 无损往返 | 1.0 ✅ | 可提取 ✅ | 可提取 ✅ | PNG 是 LSB 的可靠载体，DCT 亮度域无损往返亦稳定 |
| JPEG q60 重压 | 1.0 ✅ | 提取失败 ❌ | 可提取 ✅（`delta=48`） | 深色点高对比经 JPEG 保留；LSB 被量化破坏；DCT 在亮度域嵌入、与 JPEG 量化域一致（delta 越大越抗压，默认 24 适合 PNG 工作流与自然纹理 q85，重压缩建议 `--delta 48`） |
| 缩放至 1/2（Nearest） | 1.0 ✅ | 提取失败 ❌ | 提取失败 ❌ | 点阵：归一化网格 + 偶数对齐 + 邻域容差（v0.1.2 起）。LSB/DCT：像素坐标随缩放错位 → 失败；需抗几何攻击的不可见水印属后续规划 |
| 裁剪半幅 | 0.0 ⚠️ | 可提取 ✅ | 提取失败 ❌ | 点阵：归一化网格按新尺寸采样、而裁剪内容是原坐标像素 → 错位（已知边界）。LSB：裁剪保留原坐标像素 → 可提取。DCT：分块按原坐标对齐，裁剪错位。**纯裁剪攻击建议配合 LSB** |

## 设计说明

- **颜色打包**：`0xRRGGBBAA`。MoonBit `Int` 为 32 位有符号，`0xFFFF_FFFF` 等高位字面量会表示为负数——位运算完全等价，无需担心；推荐用 `(r << 16) | (g << 8) | b | (a << 24)` 构造颜色。
- **确定性**：点阵水印完全由 `DotConfig`（含 seed）决定，这是提取与溯源的基础。
- **多对照判定与自标定（v0.1.18）**：v0.1.15 的单对照在结构图型上存在残余虚警（渐变/棋盘/色块等 1024 样本实测 9 例，max 0.5）。`dot_contrast` 升级为**多对照**：目标命中率 − median(k=8 组对照命中率)，`controls` 参数可回退 k=1（与旧实现逐位一致）。`verify_dots` / `trace_dots` 新增 `calibrated` 自标定模式——候选信号须显著高于本图 null 本底（8 个独立 seed 的 contrast 最大值 + margin）才输出判定。标定数据：单对照 0.9% → 多对照 0.4% → 自标定 0（详见「溯源判定」章节与 `cmd/calibrate`）。
- **三判据合取与默认策略对齐（v0.1.23）**：针对验收报告的「无水印图被判通过」，`verify_dots` 从单一二值命中率判据升级为**三条独立判据合取**：二值成对对照 `dot_contrast` + **连续局部暗信号 `dot_signal_contrast`**（`dots.mbt::point_signal`：5×5 核心窗最暗 `dot_size` 个像素均值 减 紧邻环带均值，±1 对齐取最强）+ 图像自标定显著性检验（`verify.mbt::binary_null_max` / `signal_null_max`，null seed 的点集经 `filter_pts` 剔除候选水印真实落点）。两个默认值同时修正：`calibrated` 缺省 `true`（与 `trace_dots` 对齐）、自标定余量由 0.15/12.0 收紧为 0.05/6.0（实测拐点：余量 0 与 0.15 在本底已估准的前提下虚警同为 0，取小余量可多拿 6/72 真阳性，保留 0.05 作为未见内容类型的 cushion）。
- **组合嵌入的 `Ok` 语义（v0.1.23）**：针对验收报告的「两种嵌入方式同时用时报告成功却丢载荷」，`embed_all` 不再只是「按序调几个 `embed_*`」：① 固定一序（可见全部先嵌 → 不可见最后），② LSB/DCT 互斥直接 `Err`，③ **返回 `Ok` 前从最终图像回读校验载荷**（`embed_all.mbt::check_payloads`）。逐通道 `embed_*` 的 `Ok` 只说明"本次写入没越容量"，后续通道完全可能把载荷踩掉——因此只有回读一致才能对外报告成功。CLI `cmd_embed` 不再自行拼接调用顺序，一律走 `embed_all`，报错即不写文件。
- **点阵适用边界（如实说明）**：点阵是**亮度对比**通道——两类画面属**拒绝域**：① 原图背景暗像素占比过高（约 >60%，如整图纯暗），深色点与背景对比不足、contrast 偏低；② 高频二值纹理（噪声图、密集文字截图），3×3 邻域命中统计被纹理饱和，信号淹没在本底中。拒绝域内 `trace_dots` 只报"无法确定"，不输出指认——请改走 DCT/LSB 通道（DCT 抗 JPEG，e2e 正是一起嵌入、互为兜底）。
- **归一化网格**：点阵落点按比例坐标（单元 = 图宽 8%），点坐标对齐偶数像素，因此缩放后仍可提取；代价是纯裁剪会因参考尺寸改变而错位（见鲁棒性矩阵）。
- **PNG 无损往返**：PNG 编码/解码不损失 LSB 信息，是不可见水印的可靠载体（见鲁棒性矩阵）。
- **DCT 域设计**：**亮度域（BT.601 Y=0.299R+0.587G+0.114B）** 8×8 分块 DCT-II + 中频系数 (4,1) QIM 量化嵌入，`delta` 默认 24（越大越抗 JPEG、可见性略升）。亮度域与 JPEG 编码的 Y 分量一致，DCT 系数才能经受色度量化往返（在 G 通道嵌入会被 YCbCr 色度量化破坏——v0.1.7 起改为亮度域）。注意：**纯白/纯黑等饱和区域**的正扰动会被像素 clamp 截断（系数跌到 Δ/2 边界），鲁棒性弱——真实图像纹理区不受影响；若已知图片大面积饱和，调大 `delta` 或改用 LSB。
- **安全边界**：LSB 与 DCT 水印提供**隐蔽性与 JPEG 鲁棒性**，不提供强加密/抗伪造——嵌入格式（magic、布局、系数位置）为公开知识，知道算法者可提取或覆盖水印；需要鉴权/防伪时，依赖持有方按 secret 管理嵌入参数（LSB 的 `key`、DCT 的 `delta`），并在上层做密钥分发与吊销。
- **embed_\* 统一返回 `Result[RgbaImage, String]`**（v0.1.9 起）：文本水印超长（>512 字符）/ 超画布（未开启 auto_shrink）返回 Err，点阵/Logo/平铺一般 Ok（平铺超长文本同样返回 Err），不可见水印容量超限返回 Err；调用方统一一种错误处理模式。`extract_*` 返回 `Bytes?`（提取失败 None），`extract_dots` 返回命中率（0.0~1.0）。
- **旋转实现**：逆映射最近邻 + 像素中心坐标（`round` 定位源像素），90/180/270 为精确像素搬运；源范围外像素透明。`embed_text` 对 >512 字符返回 Err——超长文本旋转会分配 GB 级中间位图（资源保护，见「非目标」）。
- **GlyphProvider 字形接口**：`trait GlyphProvider { cell_width / cell_height / glyph }`，内置 `Ascii5x7`（拉丁，A-Z/0-9/常用符号）与 `Cjk16`（16×16 中文点阵，**GB2312 一级字 3755 个 + ASCII/符号 96 个**，Noto CJK 生成；未收录的字形返回 `None` → 渲染为空白）。**混合文本**（如 `直播 LIVE 2026-10-04 UID-00421`）单条水印完整渲染——直播贴片“中文平台名+英文标识+时间戳/观众 ID”不再需要拆两条文本。自定义字形：实现 trait 后走 `render_text_with`，或用 `BitmapFont::new(w, h, pairs)` 一行构造自带字表、`BitmapFont::with_cjk16(extra)` 在汉字+ASCII 基础上补充生僻字/品牌字形（v0.1.10 起含 ASCII 段）；亦可经 `TextConfig.font`（JSON 兼容）切换内置字体。

## 非目标（明确边界）

- **不提供强加密/防伪认证**：LSB/DCT 提供隐蔽性与 JPEG 鲁棒性；鉴权、防伪、密钥分发与吊销由上层负责（见「设计说明·安全边界」）。
- **不可见水印不抗几何攻击**（缩放/裁剪后提取失败是水印原理边界，非 bug）：可见点阵水印抗缩放、LSB 抗裁剪已覆盖主流链路（见鲁棒性矩阵）。
- **不做视频/流式封装**：逐帧应用（如直播贴片）在上层组合本库能力——`embed_all` 即面向逐帧复用设计。
- **载体格式仅 PNG/JPEG**：GIF/WebP/AVIF/BMP 不在计划内；多格式需求请在调用方转码后嵌入。
- **不做超长文本水印**：`embed_text` 对 >512 字符返回 Err（旋转中间位图可至 GB 级内存，边界测试固化）。

## 状态

- **当前（v0.1.23 / MoonBit 1.0）**：修复正式验收指出的两个缺陷，并修掉复查中自验确认的三条同类问题。
  - **缺陷一（无水印图被误判为通过）**：`verify_dots` 升级为**三判据合取**——新增 `dot_signal_contrast`（连续局部暗信号：核心窗最暗 `dot_size` 个像素均值 vs 紧邻环带均值，局部自归一、±1 对齐），`calibrated` 默认由 `false` 改为 `true`（与 `trace_dots` 一致），自标定的 null 点集新增 `filter_pts` 剔除候选水印真实落点，余量收紧为 0.05/6.0。实测（`cmd/calibrate` 可复现）：1024 张干净结构图上旧规则虚警 9 例 → 多对照 4 例 → 三判据合取 **0 例**；已嵌入图真阳性 47/80（非几何退化 **47/48**，见实验五）。修复过程中的一次性 1800 样本扫描（工具未入库）上旧默认虚警 **51 例（2.8%，UI 色块图族 19%）→ 新默认 0 例**。`trace_dots` 同步受暗信号门控（不达标返回 -1）。
  - **缺陷二（两种嵌入方式同时用却报告成功、载荷已丢）**：`embed_all` 新增 `tiled_cfg` 通道并固定一序（可见全部先嵌 → 不可见最后）、LSB/DCT 互斥 `Err`、**写后回读自检 `check_payloads`**——`Ok` 现在等价于「载荷能从最终图像取回」。CLI `cmd_embed` 不再自行拼接调用顺序（旧版 `--tiled` 画在 LSB 之后会静默盖掉帧头、`--lsb --dct` 同时给仅警告仍写文件），全部改走 `embed_all`，`--lsb`/`--dct` 同时给出时打印 `error:` 行并中止嵌入、不写文件（沿用 CLI 既有约定：错误只以 `error:` 行报告，进程本身不返回非零码）；实测 `--lsb --tiled` 组合回读可得原 payload（`85,73,68,45,48,48,49` = `UID-001`）。
  - **复查发现的三条同类问题（逐条读源码 + 实测确认后修复）**：
    1. **局部暗信号的对齐半径实际是 ±2，不是文档承诺的 ±1**：`point_signal` 里采样窗已随 `(sx, sy)` 平移（`x = px + sx + dx - 3`），核心窗却又减一次 `sx`（`rx = dx - 3 - sx`）→ 代入得 `rx = x - px - 2*sx`，核心窗平移 ±2 而采样窗只平移 ±1，四个角上的对齐量下两窗不再同心、采到的邻域与本点位无关。现统一为 `rx = dx - 3` / `ry = dy - 3`；`dots_wbtest.mbt` 用「位移 2 仍等分、位移 3 才衰减」的判据固定住半径，再退回去就会红。
    2. **`dot_size` 无上限，极端值可把进程卡死**：旧版 `embed_dots` 把 `dot_size` 直通 `Array::make(size * size, ..)` 与全图扫描，`dot_size = Int32::max` 时要分配 ≈ 8 GiB 且 `size + 6` 整数溢出（加入该测试后 `moon test` 从 ~10 秒变为挂死 3 分钟以上，属真实可触发的资源型缺陷；CLI `--dot-size` 同样直通）。现新增 `DOT_SIZE_MAX = 64` 与 `dot_size_ok`：嵌入侧提前返回 `Err`，验证侧 `dot_points_with_seed` 退化为空点集（自然拒判，不会反过来说“水印存在”）。
    3. **可见通道之间也会互相覆盖，且回读自检不查点阵**：旧顺序把点阵画在平铺之前，密铺不透明平铺（如 `TiledConfig::new("H", 1, -4, -6, 1.0, 0xFFFF_FFFF)`，步进 1×1）会把携带来源 seed 的点阵整幅刷白；无不可见载荷时 `check_payloads` 直接通过 → `Ok` 但溯源线索已丢（与验收缺陷二同类）。现固定为**文本 → 平铺 → 点阵 → 不可见**（点阵最后落笔），`check_payloads` 开头新增点阵通道自检（`opacity=0` 是「故意不画点」，豁免）。
  - 新增 19 项回归测试（缺陷一 7 项：`verify_wbtest.mbt` 5 + `dots_wbtest.mbt` 2；缺陷二 6 项：`embed_all_wbtest.mbt`；上述复查 6 项：`dots_wbtest.mbt` 2 + `embed_all_wbtest.mbt` 4；**142 项全过**），`cmd/review` 案例 F（缺陷一键复现），`cmd/calibrate` 实验三新增 shipped 默认 FPR 测量、新增**实验五**（5 种退化下的真阳性矩阵 + 宽余量对照档）——案例 F 旧版结论里的真阳性数字出自已删除的一次性工具，现改为可复现口径。补测后 `dots.mbt`、`verify.mbt`、`embed_all.mbt` **已无未覆盖行**（库层其余文件共 56 行未覆盖，主要是 `image.mbt` 的 19 行编解码/边界分支与 `config_json.mbt` 的 16 行配置解析分支）。**破坏性变更**：`EmbedOptions` 新增 `tiled_cfg` 字段（`pub(all)` 记录字面量需补上）、`verify_dots` 默认 `calibrated=true` 与新增暗信号门控（检出更严，拒判更多）、`trace_dots` 新增 -1 出口、`embed_dots` 新增 `dot_size ∉ [1,64]` 的 `Err` 出口。`moon info`（无公开接口变化）、`moon fmt --check`、`moon check --target all --deny-warn`、`moon test`（142 项）、`moon run cmd/main` / `cmd/e2e` / `cmd/review` / `cmd/calibrate` 均通过。
- **v0.1.22**：适配 1.0 release candidate 工具链（`moonc v1.0.0-rc1`），依赖升级至 `moonbitlang/x@0.5.9`、`moonbitlang/async@0.22.10`（`mizchi/image@0.5.0` 已是最新版）；**修复 CLI `--auto-shrink` 失效**（`TextConfig::with_font` 新增可选 `auto_shrink` 参数）与 **`--tiled` 错误静默忽略**（失败不再写出半成品），并修正内存演示图颜色通道打包（原 R 恒为 0 落入暗图拒绝域，现按 `0xRRGGBBAA` 输出）。
- **v0.1.21**：依赖与 CI 修复（`mizchi/image` 升级 0.5.0，工具链 latest 兼容）。
- **v0.1.20**：边界安全加固（整数溢出 / 判据绕过 / 除零 OOM / CLI 吞错）。
- **v0.1.19**：判定机制升级（`trace_dots` 默认启用自标定）+ 修复 LSB 末组位误落 Alpha 通道。
- **v0.1.18**（mooncakes，https://mooncakes.io/docs/yuzhiblue/moon-watermark）：**判定机制标定升级**——针对标定实验发现的单对照残余虚警（结构图型 1024 样本实测 13 例，max 0.667），`dot_contrast` 升级为多对照组（k=8 median，`controls` 可回退 k=1 向后兼容），`verify_dots` / `trace_dots` 新增 `calibrated` 自标定显著性检验（候选须显著高于本图 null 本底）；误报率实测 1.3% → 0.5%（多对照）→ 0.1%（自标定）（数值为当时 seed 映射下的实测；v0.1.23 重跑 `cmd/calibrate` 为 9/4/0，见上表）。新增 `cmd/calibrate` 标定实验（误报率 / 锁定质量可复现测量）与案例 E（结构图型虚警两级修复）；溯源输出语义明确为「唯一强指向候选 / 无法确定」两种统计证据出口，最终归属判定结合分发台账交叉核验。114 测试全过（含 5 个标定回归测试），README 如实记录机制承诺边界与拒绝域。
- **v0.1.17**：README 文案中性化与版本状态修正（章节更名「溯源判定：输入输出案例集」，版本状态与 mooncakes / GitHub Release 三方对齐）。
- **v0.1.16**：moon.mod 版本号补位至 0.1.16 并发布 mooncakes（发布内容与 0.1.15 代码一致，解决 0.1.15 提交时 moon.mod 未同步的问题）。
- **v0.1.15**：点阵判定从"绝对命中率"升级为**成对对照信号**（`dot_contrast` = 目标点位命中率 − 对照点位命中率）——对照点位由 seed 确定性派生（同密度、未画点处），同一图上同阈值统计，原图暗区/纹理干扰被自动扣除。**修复暗色原图假阳性**（纯黑/深纹理未嵌入图此前 verify=true、trace 误锁，现 contrast=0、verify=false）；`trace_dots` 新增歧义防护（信号最高但与次高差距 < margin 返回 `-2`，不误锁）；`verify_dots` 默认阈值 0.4、`trace_dots` 新增 margin 参数。同步升级 e2e/gen_demo/CLI 输出与回归测试（109 测试全过），并如实文档化点阵适用边界（整图过暗时点阵信号不可分辨，暗色画面走 DCT/LSB 通道兜底）。
- **v0.1.14**：全项目代码审查修复——**修复 Cjk16 中文渲染错位**（渲染循环按每行字节数通用化，此前 16×16 中文/宽字形左半恒空、右半错位，"啊/防"等汉字首次正确显示）；旋转方向文档统一为顺时针（与实现一致）；DCT `delta<=0` 拒绝（此前静默产生无法提取的水印并改坏像素）；LSB/DCT payload >65535 拒绝（2 字节长度字段防静默截断）；点阵 `density` clamp 到 [0,1]；DCT 余弦表预计算（消除每块上万次 `math.cos` 调用）。106 测试全过，`moon check --deny-warn` 零警告。
- **v0.1.13**：工具链兼容与依赖修复——适配新版 moonc（`Int` → `Int32`、`moon fmt` 规范）；移除多余依赖 `mizchi/json`；显式声明 `moonbitlang/async@0.22.4`，覆盖传递依赖的旧格式 `async@0.16.6`，使新版工具链下 CI 恢复全绿。
- **v0.1.12**：代码审查修复轮——`embed_text` 除零防护（`font_size=0` + 超宽 + auto_shrink 不再崩溃）、CLI 文本水印失败显式警告、`TextConfig::with_font` 新增可选 `angle`（库外可设 45° 斜向水印）、LSB/DCT 重复逻辑合并（`lsb_shift` / `default_delta` / `block_origin` / `map_from_pairs`）、`RgbaImage::new` 字节填充提速；附带 Noto CJK（SIL OFL 1.1）许可全文与归属声明。

## License

moon-watermark 主体代码以 **Apache-2.0** 发布（见根目录 `LICENSE`）。

Cjk16 字形数据派生自 [Noto Sans CJK](https://github.com/notofonts/noto-cjk)（Copyright 2014-2021 Adobe，SIL OFL 1.1）：仓库**未分发字体文件本身**，仅分发由其渲染生成的 16×16 点阵数据（命名为 `Cjk16`，未使用 Reserved Font Name）；许可全文见 [`fonts/OFL-1.1.txt`](fonts/OFL-1.1.txt)，第三方归属声明见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
