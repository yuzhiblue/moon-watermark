///|
/// 随机点阵水印：按 `DotConfig` 的归一化网格 + PRNG 布局，在全图散布深色点。
///
/// - 落点网格使用**归一化坐标**（单元边长 = 图宽 8%），点位置按比例跟随
///   图像尺寸——因此缩放（resize）后提取仍能命中，鲁棒性矩阵实测通过。
/// - 每个单元由 `seed` 驱动的确定性 PRNG 决定是否落点（`density` 为落点
///   单元概率）及点在单元内的偏移比例（叠加 `grid_offset_x / grid_offset_y`
///   像素偏移，非零偏移在缩放场景会有轻微漂移，建议默认 0）。
/// - 点颜色固定为深色（`0x0000_00FF`），半透明时由 `opacity` 控制；
///   同一配置（尤其同一 `seed`）嵌入结果完全一致，可被 `extract_dots` 复现。
pub fn RgbaImage::embed_dots(
  self : RgbaImage,
  cfg : DotConfig,
) -> Result[RgbaImage, String] {
  // v0.1.23：点尺寸先校验——超大的 dot_size 会把逐点窗口扫描/分配规模
  // 推到 size² 量级（事实上的挂死/OOM），属于调用错误而不是弱水印
  if !dot_size_ok(cfg.dot_size) {
    return Err("dot_size must be in 1..=\{DOT_SIZE_MAX}, got \{cfg.dot_size}")
  }
  let alpha = clamp_opacity(cfg.opacity)
  if alpha == 0 {
    return Ok(self)
  }
  for (px, py) in dot_points(cfg, self.width, self.height) {
    for dy in 0..<cfg.dot_size {
      for dx in 0..<cfg.dot_size {
        let x = px + dx
        let y = py + dy
        if x >= 0 && y >= 0 && x < self.width && y < self.height {
          let dst = self.get_pixel(x, y)
          self.set_pixel(x, y, blend_pixel(dst, 0x0000_00FF, alpha))
        }
      }
    }
  }
  Ok(self)
}

///|
/// 提取点阵水印：用同一 `cfg` 复现点位置，统计深色命中率（0.0~1.0）。
///
/// 命中判定：像素亮度（RGB 均值）低于 `brightness_threshold` 视为命中。
/// **注意**：这是绝对命中率，不含基线对照——暗色调原图本身可能天然
/// 高命中（假阳性）。需要严谨判别的场景请用 `verify_dots` / `dot_contrast`
/// （成对对照，自动扣除原图暗区干扰）。
pub fn extract_dots(
  img : RgbaImage,
  cfg : DotConfig,
  brightness_threshold? : Int32,
) -> Double {
  let thr = match brightness_threshold {
    Some(v) => v
    None => 128
  }
  let (hits, total) = count_hits(
    img,
    dot_points(cfg, img.width, img.height),
    cfg.dot_size,
    thr,
  )
  if total == 0 {
    0.0
  } else {
    hits.to_double() / total.to_double()
  }
}

///|
/// 深色命中判定的默认亮度阈值（逐像素 RGB 均值，0~255）。
/// embed 与 extract/contrast 共用同一默认值，避免两侧漂移。
const DOT_BRIGHTNESS_THR : Int32 = 128

///|
/// 单个点尺寸的合法上限（像素边长）。`dot_points` 的网格单元边长仅约图宽
/// 8%，超过 64 像素已不是「散布小点」；更关键的是逐点窗口扫描与分配规模随
/// size² 增长（169 格 × size² 像素），`dot_size=Int32::max` 会让嵌入与验证
/// 一起退化为挂死/OOM（v0.1.23 实测）。嵌入侧对此返回 `Err`，验证侧退化为
/// 「无落点、无信号」→ 拒判，与「宁缺毋滥」的判定取舍一致。
const DOT_SIZE_MAX : Int32 = 64

///|
/// 点尺寸是否落在合法区间 [1, DOT_SIZE_MAX]。
fn dot_size_ok(size : Int32) -> Bool {
  size >= 1 && size <= DOT_SIZE_MAX
}

///|
/// 成对对照判定（多对照组）：`目标点位命中率 − median(k 组对照点位命中率)`。
///
/// - **目标点位**：`cfg.seed` 派生的落点（即嵌入者实际画点处）；
/// - **对照点位**：由 `cfg.seed` 确定性派生的 k 组同密度随机落点
///   （第 j 组参照 seed = `seed ^ (GOLDEN * j)`，j=1..k；k=1 时与单对照
///   完全一致）。
///
/// 两者在同一张图上用同一亮度阈值统计，原图的暗区/纹理等系统性偏差
/// 同时作用于两侧，差值即"水印带来的真实信号"：
///
/// - 未嵌入图（含暗色原图）：目标命中率 ≈ 对照命中率 → contrast ≈ 0；
/// - 已嵌入图：目标点位与真水印重合（全暗）→ contrast 显著 > 0。
///
/// **为什么默认 k=8**：单对照组在空间结构图型（渐变、棋盘、色块）上存在
/// 残余方差——目标点位子集与个别对照子集的网格分布差异可造成 ≥0.4 的
/// 虚警（标定实验实测 17/1024 ≈ 1.7% 误报）。取 k 组对照的中位数可压制
/// 对照侧噪声，实测将误报降至 5/1024 ≈ 0.5%（见 `cmd/calibrate`）。
/// 注意：偏差也可能来自目标点位自身（如渐变图上目标子集偏于一侧），
/// 此时多对照无法完全消除——此类图型建议配合 `verify_dots` 的
/// `calibrated` 自标定模式，或列为点阵通道拒绝域。
///
/// v0.1.23：**对照组不再覆盖目标水印落点**——已嵌入图上，随机对照点集会
/// 以 `density` 的概率压中真水印点，抬高对照基线、系统性低估信号；
/// 剔除后真阳性显著回升，而干净图上剔除仅减少 ≈`density` 比例样本，不影响基线。
pub fn dot_contrast(
  img : RgbaImage,
  cfg : DotConfig,
  controls? : Int32,
  brightness_threshold? : Int32,
) -> Double {
  let thr = match brightness_threshold {
    Some(v) => v
    None => DOT_BRIGHTNESS_THR
  }
  let pts = dot_points(cfg, img.width, img.height)
  paired_binary(img, cfg, pts, pts, clamp_controls(controls), thr)
}

///|
/// 对照组数限流：clamp 到 [1,64]，缺省 8。
///
/// v0.1.20：此前超大 controls（如 Int32::max）使 k+1 溢出为负 → 对照循环
/// 不执行 → median 取空数组默认值 0 → 多对照扣基线被绕过，暗色原图会被
/// 误判为已嵌入。上限 64 远超默认 8，不影响正常判据。
fn clamp_controls(controls : Int32?) -> Int32 {
  match controls {
    Some(v) => if v < 1 { 1 } else if v > 64 { 64 } else { v }
    None => 8
  }
}

///|
/// k 组对照信号的中位数（k 已由 `clamp_controls` 保证 ≥1）。
fn median_of(rates : Array[Double], k : Int32) -> Double {
  rates.sort()
  if k % 2 == 1 {
    rates[k / 2]
  } else {
    (rates[k / 2 - 1] + rates[k / 2]) / 2.0
  }
}

///|
/// 剔除与 `mask` 中任一落点 footprint 重叠的格（±(dot_size+1) 容差）。
fn filter_pts(
  pts : Array[(Int32, Int32)],
  mask : Array[(Int32, Int32)],
  size : Int32,
) -> Array[(Int32, Int32)] {
  if mask.length() == 0 || pts.length() == 0 {
    return pts
  }
  let lim = size + 1
  let keep = Array::make(0, (0, 0))
  for (px, py) in pts {
    let mut covered = false
    for (mx, my) in mask {
      let dx = px - mx
      let dy = py - my
      if (dx <= lim && dx >= -lim) && dy <= lim && dy >= -lim {
        covered = true
        break
      }
    }
    if !covered {
      keep.push((px, py))
    }
  }
  // 过度过滤保护：目标点占比很高（如 density→1）时对照几乎全被剔除，
  // 分母塌缩反而使信号虚高——退回不过滤，保持与无掩码行为一致
  if keep.length() * 4 < pts.length() {
    pts
  } else {
    keep
  }
}

///|
/// 二值命中成对信号的内部实现（`dot_contrast` 的实体）。
///
/// - `tpts`：目标侧点集（由调用方给定，主判据传候选 seed 的落点，
///   自标定时传 null seed 的落点并先行剔除 `mask`）；
/// - `mask`：需从**各对照组**剔除的点（= 真实/候选水印落点）；
/// - 对照 seed 始终由 `cfg.seed` 派生，使主判据与 null 分布共享同一基线
///   估计，只差「目标点集选的是谁」——显著性检验因此可直接比较。
fn paired_binary(
  img : RgbaImage,
  cfg : DotConfig,
  tpts : Array[(Int32, Int32)],
  mask : Array[(Int32, Int32)],
  controls : Int32,
  thr : Int32,
) -> Double {
  let k = clamp_controls(Some(controls))
  let w = img.width
  let h = img.height
  let (th, tt) = count_hits(img, tpts, cfg.dot_size, thr)
  let target = if tt == 0 { 0.0 } else { th.to_double() / tt.to_double() }
  let rates : Array[Double] = []
  for j in 1..<(k + 1) {
    let (rh, rt) = count_hits(
      img,
      filter_pts(
        dot_points_with_seed(cfg, w, h, ref_seed_n(cfg.seed, j)),
        mask,
        cfg.dot_size,
      ),
      cfg.dot_size,
      thr,
    )
    rates.push(if rt == 0 { 0.0 } else { rh.to_double() / rt.to_double() })
  }
  target - median_of(rates, k)
}

///|
/// 统计一组点位的深色命中（embed 与 extract/contrast 共用，两侧公式一致）。
///
/// 邻域容差兜住 2 倍缩放错位（dot_size=3 时 4×4）；与 embed 对齐：
/// embed 对完全越界的格不画点，提取时也跳过（避免分母虚增）；
/// 部分越界的格 embed 已画界内部分，提取用邻域"任一像素在界内"即计入，两侧一致。
fn count_hits(
  img : RgbaImage,
  pts : Array[(Int32, Int32)],
  dot_size : Int32,
  thr : Int32,
) -> (Int32, Int32) {
  let mut hits = 0
  let mut total = 0
  for (px, py) in pts {
    let size = dot_size + 1
    let mut any = false
    let mut checked = false
    for dy in 0..<size {
      for dx in 0..<size {
        let x = px + dx
        let y = py + dy
        if x >= 0 && y >= 0 && x < img.width && y < img.height {
          checked = true
          let p = img.get_pixel(x, y)
          let r2 = (p >> 24) & 0xFF
          let g2 = (p >> 16) & 0xFF
          let b2 = (p >> 8) & 0xFF
          if (r2 + g2 + b2) / 3 < thr {
            any = true
          }
        }
      }
    }
    if checked {
      total += 1
      if any {
        hits += 1
      }
    }
  }
  (hits, total)
}

///|
/// 对照 seed：由目标 seed 确定性派生（黄金比例常数异或），保证同密度、
/// 同规模、位置与目标点位不相干；embed 不会使用此 seed，因此对照点位
/// 恒为"未画点处"。

///|
/// 多对照组参照 seed：第 j 组 = `seed ^ (GOLDEN * j)`。
/// j=1 时与单对照 `ref_seed`（旧实现）完全一致，保证 `controls=1` 的向后兼容。
fn ref_seed_n(seed : Int64, j : Int32) -> Int64 {
  seed ^ (0x9E37_79B9_7F4A_7C15L * j.to_int64())
}

///|
/// 按 `cfg` 计算全部落点坐标（embed 与 extract 共用，保证两侧公式一致）。
///
/// - 归一化网格 + PRNG 序列在此统一推进；任何一侧改动落点公式，另一侧
///   自动跟随，避免"改一处漏一处"导致的提取失配。
/// - 坐标已做偶数像素对齐（2 的幂次缩放下奇偶网格重合）；`grid_offset`
///   叠加在最终坐标上（可为负，越界点由调用侧按边界裁剪）。
fn dot_points(cfg : DotConfig, w : Int32, h : Int32) -> Array[(Int32, Int32)] {
  dot_points_with_seed(cfg, w, h, cfg.seed)
}

///|
/// 按指定 `seed` 计算全部落点坐标（embed/extract 用 `cfg.seed`，
/// 对照判定用 `ref_seed(cfg.seed)`——两侧共用同一落点公式，保证点
/// 规模/密度一致，仅位置由 seed 决定）。
fn dot_points_with_seed(
  cfg : DotConfig,
  w : Int32,
  h : Int32,
  seed : Int64,
) -> Array[(Int32, Int32)] {
  let cell_ratio = 0.08 // 单元边长占图宽的比例（≈ 原 8px @100px 的观感）
  // 非法点尺寸：不给落点 → 命中统计分母为 0、信号无样本，判定侧自然拒判
  // （防止验证入口被超大 dot_size 拖入 size² 量级的扫描/分配）
  if !dot_size_ok(cfg.dot_size) {
    return Array::make(0, (0, 0))
  }
  // density clamp 到 [0,1]：<0 无点、>1 全图点；embed/extract 共用本函数故两侧一致
  let mut threshold = (cfg.density * 1000.0).to_int()
  if threshold < 0 {
    threshold = 0
  } else if threshold > 1000 {
    threshold = 1000
  }
  let cols = (1.0 / cell_ratio).ceil().to_int()
  let mut st = seed_to_state(seed)
  let pts = Array::make(0, (0, 0))
  for cy in 0..<cols {
    for cx in 0..<cols {
      st = xorshift64_next(st)
      let r = (st % 1000UL).to_int()
      if r < threshold {
        st = xorshift64_next(st)
        let oxr = (st % 800UL).to_double() / 800.0
        st = xorshift64_next(st)
        let oyr = (st % 800UL).to_double() / 800.0
        let ux = cell_ratio * (cx.to_double() + oxr)
        let uy = cell_ratio * (cy.to_double() + oyr)
        // 点坐标对齐偶数像素：2 的幂次缩放（Nearest）下奇偶网格重合，点不被采样丢弃
        let px = ((ux * w.to_double()).to_int() & -2) + cfg.grid_offset_x
        let py = ((uy * h.to_double()).to_int() & -2) + cfg.grid_offset_y
        pts.push((px, py))
      }
    }
  }
  pts
}

///|
/// 单个点位的**连续局部暗信号**（单位：亮度 0~255，可为负）。
///
/// 判据：`环带均值 − 核心窗内最暗 size 个像素的均值`，其中
/// - **核心窗** = 点位处 `(size+2)×(size+2)` 区域（落笔方块 + 1 像素晕圈）；
/// - **最暗 k 个**（k = `size`）而不是整块均值：`embed_dots` 落笔是
///   `size×size` 实心暗块，图像缩小后实际只剩 1~2 像素宽，用固定
///   `size×size` 均值会随缩放被稀释（实测 resize-half 下均值版信号
///   从 0.9 塌到 0.1）；取最暗 k 个后，只要水印像素仍在窗内就能
///   读到完整对比度，对缩放/旋转采样不敏感；
/// - **环带** = 再外扩第 2~3 圈（跳过紧邻 1 像素），避开 JPEG 块效应
///   把点「抹」到邻像素造成的自我抵消；
/// - 在 ±1 像素的 9 种对齐中取最强差值，兜住重采样漂移。
///
/// 与「任一像素是否低于绝对阈值」的二值判据相比，本信号有两个关键性质：
/// 1. **连续量**：单个点位的取值不再只有 0/1，约 8 个采样点的均值方差
///    大幅下降，假阳性所需的「运气」提高；二值判据只有 ≈8 个采样点，
///    p≈0.5 时命中率 sd≈0.18，结构图上实测 2.8% 能凭运气越过 0.4；
/// 2. **局部自归一**：只比较点位近邻的内外亮度差，对整图明暗基线、
///    线性渐变、缓变光照**天然免疫**（渐变在对称邻域上的内外均值相等）——
///    正是二值判据在渐变/色块图上误判的根因。
/// 未嵌入图：点位随机，内外差只有局部结构噪声（典型 ≈±10）；
/// 已嵌入图：目标点位被涂暗，信号 ≈ `opacity × 局部背景亮度`（数十至上百）。
/// 无任何合法像素（点位完全越界）时返回 `None`，不计入均值。
fn point_signal(
  img : RgbaImage,
  px : Int32,
  py : Int32,
  size : Int32,
) -> Int32? {
  if !dot_size_ok(size) {
    return None
  }
  let k = size
  let mut best = 0
  let mut found = false
  for oy in 0..<3 {
    for ox in 0..<3 {
      let sy = oy - 1
      let sx = ox - 1
      // 升序保留核心窗内最暗的 k 个亮度，256 为哨兵（比任何像素都亮）
      let mins = Array::make(k, 256)
      let mut n = 0
      let mut ring_sum = 0
      let mut ring_n = 0
      for dy in 0..<(size + 6) {
        for dx in 0..<(size + 6) {
          let x = px + sx + dx - 3
          let y = py + sy + dy - 3
          if x >= 0 && y >= 0 && x < img.width && y < img.height {
            let p = img.get_pixel(x, y)
            let v = (
                ((p >> 24) & 0xFF) + ((p >> 16) & 0xFF) + ((p >> 8) & 0xFF)
              ) /
              3
            // 相对落笔方块左上角的偏移：核心窗 [-1,size]，环带取再外侧。
            // 注意 x/y 已经含 sx/sy 平移，此处不能再减一次 sx/sy，否则
            // 核心窗实际平移 ±2 而采样窗只平移 ±1，内外带不再同步。
            let rx = dx - 3
            let ry = dy - 3
            if rx >= -1 && ry >= -1 && rx <= size && ry <= size {
              n = n + 1
              if v < mins[k - 1] {
                let mut i = k - 1
                while i > 0 && v < mins[i - 1] {
                  mins[i] = mins[i - 1]
                  i = i - 1
                }
                mins[i] = v
              }
            } else {
              ring_sum = ring_sum + v
              ring_n = ring_n + 1
            }
          }
        }
      }
      let kk = if n < k { n } else { k }
      if kk > 0 && ring_n > 0 {
        let mut core_sum = 0
        for i in 0..<kk {
          core_sum = core_sum + mins[i]
        }
        let sig = ring_sum / ring_n - core_sum / kk
        if !found || sig > best {
          best = sig
          found = true
        }
      }
    }
  }
  if found {
    Some(best)
  } else {
    None
  }
}

///|
/// 一组点位的平均局部信号与有效点位数（0~255 亮度单位）。
fn mean_signal(
  img : RgbaImage,
  pts : Array[(Int32, Int32)],
  size : Int32,
) -> (Double, Int32) {
  let mut sum = 0
  let mut n = 0
  for (px, py) in pts {
    match point_signal(img, px, py, size) {
      Some(v) => {
        sum = sum + v
        n = n + 1
      }
      None => ()
    }
  }
  if n == 0 {
    (0.0, 0)
  } else {
    (sum.to_double() / n.to_double(), n)
  }
}

///|
/// 连续局部信号成对对照的内部实现（`dot_contrast` 的同构体，逐点统计量
/// 换成 `point_signal`）。`tpts` / `mask` 含义与 [`paired_binary`] 一致。
fn paired_signal(
  img : RgbaImage,
  cfg : DotConfig,
  tpts : Array[(Int32, Int32)],
  mask : Array[(Int32, Int32)],
  controls : Int32,
) -> Double {
  let k = clamp_controls(Some(controls))
  let w = img.width
  let h = img.height
  let (target, tn) = mean_signal(img, tpts, cfg.dot_size)
  if tn == 0 {
    return -255.0
  }
  let rates : Array[Double] = []
  for j in 1..<(k + 1) {
    let (r, _) = mean_signal(
      img,
      filter_pts(
        dot_points_with_seed(cfg, w, h, ref_seed_n(cfg.seed, j)),
        mask,
        cfg.dot_size,
      ),
      cfg.dot_size,
    )
    rates.push(r)
  }
  target - median_of(rates, k)
}

///|
/// 连续局部信号成对对照：`目标点位平均暗信号 − median(k 组对照平均暗信号)`。
///
/// 结构与 `dot_contrast` 完全同构（同一落点公式、同一对照 seed 派生），
/// 差别只在逐点统计量由「二值命中」换成 `point_signal`（见上）。返回值
/// 单位是**亮度差（0~255）**，不是 0~1 比例；目标点位全部越界时返回 -255。
///
/// 用途：与 `dot_contrast` 联合作判据，压制二值命中率在小样本量下的
/// 方差型假阳性（渐变 / 棋盘 / UI 色块图）——`verify_dots` / `trace_dots`
/// 同时要求两者达标（v0.1.23）。
pub fn dot_signal_contrast(
  img : RgbaImage,
  cfg : DotConfig,
  controls? : Int32,
) -> Double {
  let pts = dot_points(cfg, img.width, img.height)
  paired_signal(img, cfg, pts, pts, clamp_controls(controls))
}
