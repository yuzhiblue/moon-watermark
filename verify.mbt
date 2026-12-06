///|
/// 水印验证与溯源 API：在既有 embed/extract 之上提供统一入口族。

///|
/// 自标定 null seed 基值：与候选 seed 派生链（GOLDEN 倍数异或）独立，
/// 8 个 null seed = BASE + j*7919，任意候选 seed 与之重合的概率可忽略，
/// 实现中仍做显式跳过防护。
const NULL_SEED_BASE : Int64 = 0x243F_6A88_85A3_08D3L

///|
/// 点阵通道的**局部暗信号**默认门限（单位：亮度 0~255，见 `dot_signal_contrast`）。
///
/// v0.1.23 引入。二值命中率判据（`dot_contrast`）只有约
/// `density × (1/cell_ratio)²` ≈ 8 个采样点，单点取值非 0 即 1，方差极大
/// （p≈0.5 时命中率 sd≈0.18）——干净的结构图（渐变 / 棋盘 / UI 色块）实测
/// 有 ≈2.8%（1800 样本扫描 51 例）能凭运气越过 0.4 阈值，即验收指出的
/// 「无水印图片被判为通过」。局部暗信号要求点位呈现「中心明显暗于紧邻
/// 环带」的**孤立暗斑结构**（正是 `embed_dots` 的落笔形状），渐变/缓变
/// 光照在对称邻域上内外均值相等 → 天然为 0，与二值判据的错误模式互不
/// 相关。两者取合取后同批扫描虚警降为 0/1800。
const DOT_SIGNAL_MIN : Double = 25.0

///|
/// 二值 contrast 自标定余量（v0.1.18 引入 0.15，v0.1.23 收紧为 0.05）。
///
/// 余量是为未见过的内容类型留的 cushion，不是越大越安全：暗信号判据 +
/// null 点集剔除真实落点（`filter_pts`）已把本底估准，1800 张干净结构图
/// 实测余量 0 与 0.15 的虚警同为 0，但真阳性从 52/72 掉到 46/72（无损
/// PNG、opacity=1）。0.05 是实测拐点：虚警仍 0/1800，真阳性回到 52/72。
const DOT_BIN_MARGIN : Double = 0.05

///|
/// 局部暗信号自标定余量（亮度单位，v0.1.23，取值理由同
/// [`DOT_BIN_MARGIN`]）。
const DOT_SIGNAL_MARGIN : Double = 6.0

///|
/// 验证点阵水印是否存在：**三条独立判据全部达标**才返回 `true`。
///
/// 1. 二值成对信号 `dot_contrast ≥ threshold`（默认 0.4）：目标点位深色命中率
///    高出同图 k=8 组对照点位的中位数命中率；
/// 2. 局部暗信号 `dot_signal_contrast ≥ signal_threshold`（默认 25.0 亮度）：
///    点位处呈现「中心暗于紧邻环带」的孤立暗斑结构，而非几个散点恰好
///    落在原图暗区（v0.1.23，堵住结构图上的方差型假阳性）；
/// 3. `calibrated`（**默认 `true`**）图像自标定显著性检验：两个统计量还须
///    分别超过本图自身本底——用 8 个独立 null seed 在同一图上重算的最大值
///    再加各自余量（`significance_margin` 默认 0.05、`signal_margin` 默认 6.0）。
///    null seed 的点集**剔除候选水印的真实落点**（`filter_pts`），使零假设只
///    统计背景格，避免 null 样本偶然压中真水印而虚抬本底、误杀真阳性。
///
/// 与旧版"绝对命中率 ≥ 0.9"的区别：contrast 扣除同图对照点位的基线，暗色调
/// 原图（直播暗场/夜景）与空间结构图型的背景偏差不再产生假阳性
/// （1800 样本扫描：绝对命中率 ≈19% 虚警 → 单判据 2.8% → 合取 + 自标定 0%）。
///
/// **默认策略变更（v0.1.23）**：`verify_dots` 的 `calibrated` 缺省值由 `false`
/// 改为 `true`，与 `trace_dots` 一致——此前两者默认不一致，默认调用
/// `verify_dots` 会跳过自标定显著性检验，正是验收复现的误判路径之一。
///
/// 适用边界：原图背景暗像素占比不宜过高（如 >60%），且高频二值纹理
/// （噪声图、密集文字截图）会让深色命中统计饱和——两类画面均属点阵
/// 通道拒绝域，应改走 DCT/LSB 通道溯源（见 `dct.mbt`）。
pub fn verify_dots(
  img : RgbaImage,
  cfg : DotConfig,
  threshold? : Double,
  controls? : Int32,
  calibrated? : Bool,
  significance_margin? : Double,
  signal_threshold? : Double,
  signal_margin? : Double,
) -> Bool {
  let t = match threshold {
    Some(v) => v
    None => 0.4
  }
  let k = clamp_controls(controls)
  let st = match signal_threshold {
    Some(v) => v
    None => DOT_SIGNAL_MIN
  }
  let c = dot_contrast(img, cfg, controls=k)
  if c < t {
    return false
  }
  let s = dot_signal_contrast(img, cfg, controls=k)
  if s < st {
    return false
  }
  match calibrated {
    Some(false) => true
    _ => {
      let gm = match significance_margin {
        Some(v) => v
        None => DOT_BIN_MARGIN
      }
      let sm = match signal_margin {
        Some(v) => v
        None => DOT_SIGNAL_MARGIN
      }
      // 零假设样本需排除候选水印的真实落点，只统计背景格
      let mask = dot_points(cfg, img.width, img.height)
      c >= binary_null_max(img, cfg, mask, k, t) + gm &&
      s >= signal_null_max(img, cfg, mask, k, st) + sm
    }
  }
}

///|
/// 验证 LSB 不可见水印是否存在：能通过 magic 校验（含正确 key）即存在。
pub fn verify_invisible(img : RgbaImage, key? : Int64) -> Bool {
  match key {
    Some(k) => extract_invisible(img, key=k) is Some(_)
    None => extract_invisible(img) is Some(_)
  }
}

///|
/// 溯源：对候选 `DotConfig` 逐一计算多对照成对信号（`dot_contrast`），
/// 返回信号最强且与次强之间有明确差距的候选索引。
///
/// - 返回 `-1`：无候选的信号达到 `threshold`（默认 0.4），或最强候选缺少
///   局部暗斑结构（`dot_signal_contrast < signal_threshold`）——原图未嵌入
///   或候选均不匹配（含暗色原图干扰已被 contrast 扣除的情形）；
/// - 返回 `-2`：存在 ≥ threshold 的候选，但最高与次高信号差距
///   < `margin`（默认 0.15）——候选歧义，无法唯一确定来源，需人工复核；
///   或最高信号未显著超过本图本底（默认开启自标定显著性检验）；
/// - 返回 `>= 0`：唯一命中候选索引（真实分发来源）。
///
/// **纹理拒绝域（默认开启）**：`calibrated` 缺省为 `true`，即默认启用
/// **图像自标定显著性检验**——最强候选的二值 contrast 与局部暗信号还须
/// 分别超过该图自身本底（8 个独立 null seed 剔除真实落点后的最大值 + 余量）
/// 才输出指认，否则返回 -2。该机制压制渐变/棋盘等目标点位自身偏斜、以及
/// 相邻种子相关性导致的误锁，兑现「只报无法确定、不输出错误指认」的拒绝域
/// 承诺；传入 `calibrated=false` 可回退为仅按 margin 判定（不推荐用于真实溯源）。
///
/// 输出语义：`>=0` 表示「唯一强指向候选」，是**统计证据**而非最终裁决；
/// 最终归属判定应结合持有方分发台账交叉核验。直播溯源场景：每个接收者
/// 持有不同 seed 的配置，泄漏视频命中哪个 seed 即指向对应接收者；
/// 歧义时宁可报告"无法确定"也不误锁。
pub fn trace_dots(
  img : RgbaImage,
  candidates : Array[DotConfig],
  threshold? : Double,
  margin? : Double,
  controls? : Int32,
  calibrated? : Bool,
  signal_threshold? : Double,
  signal_margin? : Double,
) -> Int32 {
  let t = match threshold {
    Some(v) => v
    None => 0.4
  }
  let m = match margin {
    Some(v) => v
    None => 0.15
  }
  let k = clamp_controls(controls)
  let st = match signal_threshold {
    Some(v) => v
    None => DOT_SIGNAL_MIN
  }
  let sm = match signal_margin {
    Some(v) => v
    None => DOT_SIGNAL_MARGIN
  }
  // 默认开启纹理拒绝域：相邻种子相关性等残余风险下，宁拒判不误锁
  let calibrated_on = match calibrated {
    Some(v) => v
    None => true
  }
  let mut best = -1
  let mut best_rate = 0.0
  let mut second_rate = 0.0
  for i in 0..<candidates.length() {
    let rate = dot_contrast(img, candidates[i], controls=k)
    if rate > best_rate {
      second_rate = best_rate
      best_rate = rate
      best = i
    } else if rate > second_rate {
      second_rate = rate
    }
  }
  if best < 0 || best_rate < t {
    return -1
  }
  let cand = candidates[best]
  // 二值命中达标还须有局部暗斑结构，否则只是散点落在原图暗区
  let s = dot_signal_contrast(img, cand, controls=k)
  if s < st {
    return -1
  }
  if best_rate - second_rate < m {
    return -2
  }
  if calibrated_on {
    let mask = dot_points(cand, img.width, img.height)
    if best_rate >= binary_null_max(img, cand, mask, k, t) + m &&
      s >= signal_null_max(img, cand, mask, k, st) + sm {
      best
    } else {
      -2
    }
  } else {
    best
  }
}

///|
/// 图像自标定本底（二值命中率）：以 `tmpl` 为模板（density/dot_size/offset
/// 与候选一致，仅替换 seed），用 8 个独立 null seed 在当前图上计算
/// contrast 的最大值，且两侧点集都剔除 `mask`（候选水印真实落点）。
/// 用于显著性检验——候选信号必须显著高于本图"未嵌入时的噪声地板"。
fn binary_null_max(
  img : RgbaImage,
  tmpl : DotConfig,
  mask : Array[(Int32, Int32)],
  k : Int32,
  floor : Double,
) -> Double {
  let mut mx = floor
  let w = img.width
  let h = img.height
  for j in 1..<9 {
    let s = NULL_SEED_BASE + j.to_int64() * 7919L
    if s == tmpl.seed {
      continue
    }
    let tpts = filter_pts(
      dot_points_with_seed(tmpl, w, h, s),
      mask,
      tmpl.dot_size,
    )
    let c = paired_binary(img, tmpl, tpts, mask, k, DOT_BRIGHTNESS_THR)
    if c > mx {
      mx = c
    }
  }
  mx
}

///|
/// 图像自标定本底（局部暗信号）：与 `binary_null_max` 同构，统计量换成
/// `paired_signal`。返回单位为亮度 0~255。
fn signal_null_max(
  img : RgbaImage,
  tmpl : DotConfig,
  mask : Array[(Int32, Int32)],
  k : Int32,
  floor : Double,
) -> Double {
  let mut mx = floor
  let w = img.width
  let h = img.height
  for j in 1..<9 {
    let s = NULL_SEED_BASE + j.to_int64() * 7919L
    if s == tmpl.seed {
      continue
    }
    let tpts = filter_pts(
      dot_points_with_seed(tmpl, w, h, s),
      mask,
      tmpl.dot_size,
    )
    let c = paired_signal(img, tmpl, tpts, mask, k)
    if c > mx {
      mx = c
    }
  }
  mx
}
