///|
test "verify dots true after embed" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let cfg = DotConfig::default()
  let _ = img.embed_dots(cfg)
  assert_true(verify_dots(img, cfg))
}

///|
test "verify dots false on clean image" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let cfg = DotConfig::default()
  assert_true(!verify_dots(img, cfg))
}

///|
test "verify invisible true after embed" {
  let img = RgbaImage::new(32, 32, 0xFFFF_FFFF)
  let _ = img.embed_invisible(Bytes::from_array([b'I', b'D']), key=7L)
  assert_true(verify_invisible(img, key=7L))
  assert_true(!verify_invisible(img, key=8L))
}

///|
test "trace dots finds matching seed" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let target = DotConfig::default() // seed = 42
  let _ = img.embed_dots(target)
  let cfg1 : DotConfig = {
    density: 0.05,
    dot_size: 1,
    seed: 1L,
    opacity: 1.0,
    grid_offset_x: 0,
    grid_offset_y: 0,
  }
  let cfg2 : DotConfig = {
    density: 0.05,
    dot_size: 1,
    seed: 2L,
    opacity: 1.0,
    grid_offset_x: 0,
    grid_offset_y: 0,
  }
  let idx = trace_dots(img, [cfg1, cfg2, target])
  assert_eq(idx, 2)
}

///|
test "trace dots returns -1 when no match" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let cfg1 : DotConfig = {
    density: 0.05,
    dot_size: 1,
    seed: 1L,
    opacity: 1.0,
    grid_offset_x: 0,
    grid_offset_y: 0,
  }
  assert_eq(trace_dots(img, [cfg1]), -1)
  assert_eq(trace_dots(img, []), -1)
}

///|
test "dark original image is not false positive (v0.1.15)" {
  // 回归：绝对命中率在暗色原图上天然≈1（假阳性）。
  // 成对对照（目标命中率−对照命中率）应自动扣除原图暗区干扰。
  let black = RgbaImage::new(64, 64, 0xFF00_0000)
  let cfg = DotConfig::default()
  assert_true(!verify_dots(black, cfg))
  // 亮暗混合纹理（20 暗 / 150 亮）同样不应误报
  let tex = RgbaImage::new(64, 64, 0xFF40_4040)
  let mut st = 42L
  for i in 0..<4096 {
    st = st * 6364136223846793005L + 1442695040888963407L
    let v = if ((st >> 33) & 1) == 1 { 20 } else { 150 }
    tex.set_pixel(i % 64, i / 64, (0xFF << 24) | (v << 16) | (v << 8) | v)
  }
  assert_true(!verify_dots(tex, cfg))
  // 暗纹理原图 trace 应返回 -1（未嵌入），此前会误锁某个候选
  let c1 : DotConfig = {
    density: 0.05,
    dot_size: 3,
    seed: 41L,
    opacity: 1.0,
    grid_offset_x: 0,
    grid_offset_y: 0,
  }
  let c2 : DotConfig = {
    density: 0.05,
    dot_size: 3,
    seed: 42L,
    opacity: 1.0,
    grid_offset_x: 0,
    grid_offset_y: 0,
  }
  assert_eq(trace_dots(tex, [c1, c2]), -1)
}

///|
test "embed produces positive contrast and unique trace (v0.1.15)" {
  // 亮底图嵌入后：目标点位命中率显著高于对照点位 → contrast 接近 1
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let _ = img.embed_dots(cfg)
  let contrast = dot_contrast(img, cfg)
  assert_true(contrast >= 0.5)
  assert_true(verify_dots(img, cfg))
  // 错误 seed 的 contrast 应显著更低（候选歧义被 contrast 区分）
  let wrong = DotConfig::new(0.05, 3, 43L, 1.0, 0, 0)
  assert_true(dot_contrast(img, wrong) < 0.3)
}

///|
test "trace dots reports ambiguity via -2 (v0.1.15)" {
  // 两候选信号相同（不可区分）→ 最高−次高 < margin → 返回 -2 而非误锁
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let _ = img.embed_dots(cfg)
  assert_eq(trace_dots(img, [cfg, cfg]), -2)
}

///|
fn clamp_gray(v : Int32) -> Int32 {
  if v < 0 {
    0
  } else if v > 255 {
    255
  } else {
    v
  }
}

///|
fn put_gray(img : RgbaImage, x : Int32, y : Int32, v : Int32) -> Unit {
  let g = clamp_gray(v)
  img.set_pixel(x, y, (0xFF << 24) | (g << 16) | (g << 8) | g)
}

///|
/// 结构图型生成器：0=双线性渐变 1=棋盘 2=竖条纹 3=UI 色块 4=粗粒度网格渐变。
/// 验收缺陷一的复现图型——旧默认判定（仅二值命中率、未自标定）在这些
/// 无水印图上会判 PASS。
fn struct_family(kind : Int32, salt : Int32, w : Int32, h : Int32) -> RgbaImage {
  let img = RgbaImage::new(w, h, 0xFF00_0000)
  let a = salt * 37 % 200 + 20
  let b = salt * 61 % 200 + 20
  match kind {
    0 =>
      for y in 0..<h {
        for x in 0..<w {
          let t = (x * 255 / w + y * 255 / h) / 2
          put_gray(img, x, y, a + (b - a) * t / 255)
        }
      }
    1 =>
      for y in 0..<h {
        for x in 0..<w {
          put_gray(img, x, y, if (x + y) / 11 % 2 == 0 { a } else { b })
        }
      }
    2 =>
      for y in 0..<h {
        for x in 0..<w {
          let per = salt % 20 + 2
          put_gray(img, x, y, if x % per < per / 2 { a } else { b })
        }
      }
    3 =>
      for y in 0..<h {
        for x in 0..<w {
          let n = salt % 5 + 2
          let idx = ((x / 30 + y / 30) * 7 + salt) % n
          put_gray(img, x, y, 20 + idx * 200 / n)
        }
      }
    _ =>
      for y in 0..<h {
        for x in 0..<w {
          put_gray(img, x, y, (x + y) * 255 / (w + h) + salt * 7)
        }
      }
  }
  img
}

///|
/// 缺陷一回归：无水印的结构图不得被默认判定放行。
/// 覆盖 5 个图型 × 3 个变体 × 12 个 seed（共 180 例），全部必须 FAIL。
test "clean structural images never pass default verify_dots (v0.1.23)" {
  let w = 200
  let h = 150
  for kind in 0..<5 {
    for salt in 1..<4 {
      let img = struct_family(kind, salt, w, h)
      for s in 1..<13 {
        let cfg = DotConfig::new(0.05, 3, s.to_int64(), 1.0, 0, 0)
        assert_false(verify_dots(img, cfg))
      }
    }
  }
}

///|
/// 把 `cfg` 的每个真实落点盖一块 13×13 暗斑：暗斑同时大于点位核心窗
/// （5×5）与紧邻环带（覆盖到 ±5 偏移）→ 二值命中率满分，但「中心明显
/// 暗于环带」的孤立暗斑结构为零。旧 `verify_dots` 只看二值命中率，这类
/// 画面必误判通过；新增的局部暗信号判据专门拒绝它。
/// 画幅取 256（格宽 ≈19px）以保证暗斑不侵入对照格的命中邻域。
fn dark_blob_grid(w : Int32, h : Int32, cfg : DotConfig) -> RgbaImage {
  let img = RgbaImage::new(w, h, 0xFFE6_E6E6)
  for (px, py) in dot_points(cfg, w, h) {
    for dy in 0..<13 {
      for dx in 0..<13 {
        let x = px + dx - 6
        let y = py + dy - 6
        if x >= 0 && y >= 0 && x < w && y < h {
          img.set_pixel(x, y, 0xFF10_1010)
        }
      }
    }
  }
  img
}

///|
test "flat dark patches fail the local dark-signal gate (v0.1.23)" {
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let img = dark_blob_grid(256, 256, cfg)
  // 弱点证据：仅靠二值命中率判据会认为「水印存在」
  assert_true(dot_contrast(img, cfg) >= 0.4)
  // 新判据：点位处没有孤立暗斑结构 → 连续暗信号对比接近零
  assert_true(dot_signal_contrast(img, cfg) < DOT_SIGNAL_MIN)
  // 无论是否开启自标定，默认判定都必须拒绝
  assert_true(!verify_dots(img, cfg))
  assert_true(!verify_dots(img, cfg, calibrated=false))
}

///|
test "true dot watermark still passes with the local dark-signal gate (v0.1.23)" {
  // 反向对照：`embed_dots` 画的是实心暗点，局部暗信号判据必须放行
  let img = RgbaImage::new(128, 128, 0xFFE6_E6E6)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let _ = img.embed_dots(cfg)
  assert_true(dot_signal_contrast(img, cfg) >= DOT_SIGNAL_MIN)
  assert_true(verify_dots(img, cfg))
  assert_true(verify_dots(img, cfg, calibrated=false))
}

///|
/// v0.1.23 `trace_dots` 的三个出口与可选参数显式路径：
/// 二值达标但无暗斑结构 → -1；未显著超过本底 → -2；关闭自标定 → 直接指认。
test "trace_dots exits and explicit params (v0.1.23)" {
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  // -1：平铺暗斑图二值满分，但点位没有孤立暗斑结构 → 不得指认来源
  let flat = dark_blob_grid(256, 256, cfg)
  assert_eq(trace_dots(flat, [cfg]), -1)
  assert_eq(trace_dots(flat, [cfg], calibrated=false), -1)
  // ≥ 0：真水印 + 关闭自标定 → 唯一命中索引 0
  let img = RgbaImage::new(128, 128, 0xFFE6_E6E6)
  let _ = img.embed_dots(cfg)
  assert_eq(
    trace_dots(
      img,
      [cfg],
      threshold=0.4,
      margin=0.15,
      controls=8,
      calibrated=false,
      signal_threshold=25.0,
    ),
    0,
  )
  // -2：信号达标，但被要求「显著超过本底 + 1000」→ 视为不显著，拒绝误锁
  assert_eq(trace_dots(img, [cfg], signal_margin=1000.0), -2)
  // 显式传入 verify_dots 的全部可选参数，结果与默认一致
  assert_eq(
    verify_dots(
      img,
      cfg,
      threshold=0.4,
      controls=8,
      calibrated=true,
      significance_margin=0.05,
      signal_threshold=25.0,
      signal_margin=6.0,
    ),
    verify_dots(img, cfg),
  )
  // verify_invisible 不带 key 的分支（图上没有 LSB 帧）
  assert_false(verify_invisible(img))
}

///|
/// 自标定本底内部的两个防护分支：候选 seed 与某个 null seed 重合时显式
/// 跳过，以及本底最大值确实由 null 样本抬升（而不是停在 floor）。
/// 用极小的 threshold/signal_threshold 让判定一路走到自标定阶段。
test "self-calibrated baseline covers seed-skip and max-update (v0.1.23)" {
  let img = struct_family(3, 1, 200, 150)
  let collide = DotConfig::new(0.05, 3, NULL_SEED_BASE + 3L * 7919L, 1.0, 0, 0)
  // 荒谬的显著性余量 → 一定判不存在，但本底计算已完整走过两条分支
  assert_false(
    verify_dots(
      img,
      collide,
      threshold=0.0,
      signal_threshold=0.0,
      significance_margin=100.0,
      signal_margin=10000.0,
    ),
  )
  // 直接调用两个本底函数：floor 取极小值 → 最大值必由 null 样本抬升；
  // collide 的 seed 与第 3 个 null seed 重合 → 该轮显式跳过
  let mask = dot_points(collide, img.width, img.height)
  let _b = binary_null_max(img, collide, mask, 8, -1_000_000.0)
  let _s = signal_null_max(img, collide, mask, 8, -1_000_000.0)
}
