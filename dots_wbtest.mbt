///|
test "xorshift64 deterministic" {
  assert_eq(xorshift64_next(42UL), xorshift64_next(42UL))
  // 不同状态（大概率）产生不同输出
  assert_true(xorshift64_next(42UL) != xorshift64_next(43UL))
  // 零状态不死循环
  let z = xorshift64_next(0UL)
  assert_true(z != 0UL)
}

///|
test "embed_dots deterministic per seed" {
  // 同一配置、同一底图应产生逐像素一致的输出（用两张独立底图验证）
  let a = must(
    RgbaImage::new(64, 64, 0xFFFF_FFFF).embed_dots(DotConfig::default()),
  )
  let b = must(
    RgbaImage::new(64, 64, 0xFFFF_FFFF).embed_dots(DotConfig::default()),
  )
  for y in 0..<64 {
    for x in 0..<64 {
      assert_eq(a.get_pixel(x, y), b.get_pixel(x, y))
    }
  }
}

///|
test "embed_dots paints dark dots" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let _ = img.embed_dots(DotConfig::default())
  let mut dark = 0
  for y in 0..<64 {
    for x in 0..<64 {
      let p = img.get_pixel(x, y)
      // 深色判定按 RGB 亮度（alpha 恒 255，不计入）
      if ((p >> 24) & 0xFF) < 128 &&
        ((p >> 16) & 0xFF) < 128 &&
        ((p >> 8) & 0xFF) < 128 {
        dark += 1
      }
    }
  }
  assert_true(dark > 0)
}

///|
test "embed_dots different seeds differ" {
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
  let a = must(RgbaImage::new(64, 64, 0xFFFF_FFFF).embed_dots(cfg1))
  let b = must(RgbaImage::new(64, 64, 0xFFFF_FFFF).embed_dots(cfg2))
  let mut diff = 0
  for y in 0..<64 {
    for x in 0..<64 {
      if a.get_pixel(x, y) != b.get_pixel(x, y) {
        diff += 1
      }
    }
  }
  assert_true(diff > 0)
}

///|
test "extract_dots high hit rate after embed" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let cfg = DotConfig::default()
  let _ = img.embed_dots(cfg)
  let rate = extract_dots(img, cfg)
  assert_true(rate >= 0.9)
}

///|
test "extract_dots low hit rate on clean image" {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  let cfg = DotConfig::default()
  let rate = extract_dots(img, cfg)
  assert_true(rate < 0.05)
}

///|
test "negative grid offset does not panic (embed + extract)" {
  let img = RgbaImage::new(64, 64, 0xFFFFFFFF)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, -3, -2)
  let _ = img.embed_dots(cfg)
  let rate = extract_dots(img, cfg)
  // 负偏移点大部分落在图外，但提取不应崩溃且命中率合理
  assert_true(rate >= 0.0)
}

///|
/// v0.1.23 判据辅助函数的边界分支：对照点集剔除、无合法窗口、空点集。
test "signal helper boundary branches (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFFE0_E0E0)
  let pts = [(4, 4), (30, 30), (56, 56)]
  // 空掩码 → 原样返回
  assert_eq(filter_pts(pts, [], 3).length(), 3)
  // 掩码盖住全部点 → 过度过滤保护退回原点集（否则分母塌缩使信号虚高）
  assert_eq(filter_pts(pts, pts, 3).length(), 3)
  // 只盖住一个点 → 正常剔除
  assert_eq(filter_pts(pts, [(4, 4)], 3).length(), 2)
  // size <= 0 没有核心窗 → None
  assert_true(point_signal(img, 8, 8, 0) is None)
  // 空点集：均值无定义 → (0.0, 0)，成对信号按最坏值 -255 处理
  let (m, n) = mean_signal(img, [], 3)
  assert_eq(n, 0)
  assert_eq(m, 0.0)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  assert_eq(paired_signal(img, cfg, [], [], 8), -255.0)
}

///|
/// 可选参数与退化配置的显式路径。
test "explicit optional params and degenerate configs (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFFE0_E0E0)
  let cfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  // 显式传阈值 / 对照组数，与缺省值一致
  assert_eq(
    extract_dots(img, cfg, brightness_threshold=128),
    extract_dots(img, cfg),
  )
  assert_eq(
    dot_contrast(img, cfg, controls=8, brightness_threshold=200),
    dot_contrast(img, cfg),
  )
  // density=0 → 无落点 → extract_dots 返回 0.0（而非除零）
  let none = DotConfig::new(0.0, 3, 42L, 1.0, 0, 0)
  assert_eq(extract_dots(img, none), 0.0)
  // density 越界 → clamp 到 [0,1]（负值无点、超 1 全格候选）
  let neg = DotConfig::new(-0.5, 3, 42L, 1.0, 0, 0)
  assert_eq(extract_dots(img, neg), 0.0)
  let over = DotConfig::new(1.5, 3, 42L, 1.0, 0, 0)
  assert_eq(extract_dots(img, over), 0.0)
  // opacity=0 → 直接返回原图，不写任何像素
  let clear = DotConfig::new(0.05, 3, 42L, 0.0, 0, 0)
  let out = img.embed_dots(clear).unwrap()
  assert_eq(extract_dots(out, cfg), extract_dots(img, cfg))
}

///|
/// 局部信号窗的对齐半径必须是 ±1（文档承诺）：核心窗含 1 像素外 halo，
/// 因此落笔方块平移 0/1/2 像素都应被 9 种对齐完全包含（信号相等），
/// 平移 3 像素则超出 ±1 对齐能力（信号必须下降）。若把对齐量重复计入
/// （窗平移 ±2），3 像素平移会被误当作完全命中。
fn shifted_signal(shift : Int32) -> Int32 {
  let img = RgbaImage::new(64, 64, 0xFFFF_FFFF)
  for dy in 0..<3 {
    for dx in 0..<3 {
      img.set_pixel(20 + shift + dx, 20 + dy, 0xFF00_00FF)
    }
  }
  match point_signal(img, 20, 20, 3) {
    Some(v) => v
    None => -1
  }
}

///|
test "point_signal alignment radius is exactly +-1 (v0.1.23)" {
  let s0 = shifted_signal(0)
  let s2 = shifted_signal(2)
  let s3 = shifted_signal(3)
  assert_true(s0 > 100)
  // ±1 对齐 + 1 像素 halo → 平移 2 像素仍能完整命中
  assert_eq(s2, s0)
  // 平移 3 像素超出对齐范围 → 核心窗混入白像素，信号必须降低
  assert_true(s3 < s0)
}

///|
/// 点尺寸上限：`dot_points` 网格单元边长仅约图宽 8%，超大的 `dot_size`
/// 既不是「散布小点」也会让逐点窗口扫描/分配规模随 size² 爆炸。
/// 嵌入侧明确报错，验证侧退化为无信号（拒判）而不是卡死或崩溃。
test "oversized and non-positive dot_size is refused (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFFE0_E0E0)
  let huge = DotConfig::new(1.0, 2147483647, 42L, 1.0, 0, 0)
  let zero = DotConfig::new(0.05, 0, 42L, 1.0, 0, 0)
  assert_true(img.embed_dots(huge) is Err(_))
  assert_true(img.embed_dots(zero) is Err(_))
  assert_eq(extract_dots(img, huge), 0.0)
  assert_eq(dot_contrast(img, huge), 0.0)
  assert_true(dot_signal_contrast(img, huge) < 0.0)
  assert_false(verify_dots(img, huge))
  assert_eq(trace_dots(img, [huge]), -1)
  assert_true(point_signal(img, 8, 8, 2147483647) is None)
}
