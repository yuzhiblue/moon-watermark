///|
/// 组合嵌入 embed_all 的测试：多通道叠加、互斥报错、空配置。

///|
test "embed_all combines text and lsb" {
  // 约束：可见文本需避开不可见水印左上角头部区（LSB 前 32 bit），
  // 此处放右下角（与 CLI 默认位置一致）
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let tcfg = {
    text: "WM",
    x: 30,
    y: 50,
    font_size: 1,
    opacity: 1.0,
    angle: 45.0,
    color: 0xFFFF_0000,
    font: "ascii5x7",
    auto_shrink: false,
  }
  let payload = Bytes::from_array([b'a', b'b', b'c', b'd'])
  let opts = {
    text_cfg: Some(tcfg),
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(payload),
    lsb_key: Some(7L),
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(marked) => {
      // 两个通道全部生效：LSB 带 key 提取到原 payload、画布出现文本像素。
      // 注意：带 key 混淆的帧头部被 XOR，无 key 的 detect_lsb 检不出（文档化语义）
      assert_true(!detect_lsb(marked))
      let mut text_hit = false
      for y in 0..<64 {
        for x in 0..<64 {
          if marked.get_pixel(x, y) != 0xFF80_8080 {
            text_hit = true
          }
        }
      }
      assert_true(text_hit)
      match extract_invisible(marked, key=7L) {
        Some(b) => assert_eq(b, payload)
        None => assert_true(false)
      }
    }
    Err(_) => assert_true(false)
  }
}

///|
test "embed_all supports dots channel alone" {
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let dcfg = DotConfig::default()
  let opts = {
    text_cfg: None,
    dot_cfg: Some(dcfg),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(marked) => assert_true(extract_dots(marked, dcfg) >= 0.9)
    Err(_) => assert_true(false)
  }
}

///|
test "embed_all dct channel" {
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let payload = Bytes::from_array([b'z', b'9'])
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: Some(payload),
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(marked) => {
      assert_true(detect_dct(marked, delta=24))
      match extract_dct(marked, delta=24) {
        Some(b) => assert_eq(b, payload)
        None => assert_true(false)
      }
    }
    Err(_) => assert_true(false)
  }
}

///|
test "embed_all rejects lsb and dct together" {
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(Bytes::from_array([b'x'])),
    lsb_key: None,
    dct_payload: Some(Bytes::from_array([b'y'])),
    dct_delta: 24,
  }
  assert_true(img.embed_all(opts) is Err(_))
}

///|
test "embed_all does not mutate original on error (v0.1.19)" {
  // 组合嵌入报错（LSB/DCT 互斥）时，调用方持有的原图必须保持像素级不变
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let snapshot = img.clone()
  let opts = {
    text_cfg: Some({
      text: "WM",
      x: 2,
      y: 2,
      font_size: 1,
      opacity: 1.0,
      angle: 0.0,
      color: 0xFFFF_0000,
      font: "ascii5x7",
      auto_shrink: false,
    }),
    dot_cfg: Some(DotConfig::default()),
    tiled_cfg: None,
    lsb_payload: Some(Bytes::from_array([b'x'])),
    lsb_key: None,
    dct_payload: Some(Bytes::from_array([b'y'])),
    dct_delta: 24,
  }
  assert_true(img.embed_all(opts) is Err(_))
  // 原图逐像素应与调用前完全一致（此前文本/点阵已在报错前写入共享缓冲）
  for y in 0..<64 {
    for x in 0..<64 {
      assert_eq(img.get_pixel(x, y), snapshot.get_pixel(x, y))
    }
  }
}

///|
test "embed_all empty config returns same content" {
  let img = RgbaImage::new(16, 16, 0xFF80_8080)
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(m) => assert_eq(m.get_pixel(5, 5), 0xFF80_8080)
    Err(_) => assert_true(false)
  }
}

///|
/// 缺陷二回归（平铺盖掉 LSB）：早期 CLI 自行拼接调用顺序，把平铺画在
/// LSB 之后，全幅半透明平铺盖过 LSB 帧头区——载荷已丢但仍打印 `saved:`。
/// 现在可见通道（文本/点阵/平铺）一律先于不可见通道，本例必须 `Ok` 且
/// 载荷可取回（旧顺序会被回读自检拒为 `Err`，同样不得静默成功）。
test "embed_all keeps lsb payload under the visible tiled channel (v0.1.23)" {
  let img = RgbaImage::new(160, 120, 0xFFE0_E0E0)
  let payload = Bytes::from_array([b'U', b'I', b'D', b'-', b'0', b'0', b'1'])
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: Some(TiledConfig::new("LIVE", 1, 24, 24, 0.5, 0xFF00_00FF)),
    lsb_payload: Some(payload),
    lsb_key: Some(42L),
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(marked) =>
      match extract_invisible(marked, key=42L) {
        Some(b) => assert_eq(b, payload)
        None => assert_true(false)
      }
    Err(_) => assert_true(false)
  }
}

///|
/// 缺陷二回归（点阵 + 文本 + LSB 全通道）：三个可见通道同时叠加时，
/// 不可见载荷仍必须从最终图像取回。
test "embed_all keeps lsb payload under all visible channels (v0.1.23)" {
  let img = RgbaImage::new(200, 160, 0xFFE0_E0E0)
  let payload = Bytes::from_array([b'A', b'B', b'C', b'D', b'E', b'F'])
  let opts = {
    text_cfg: Some({
      text: "WM",
      x: 150,
      y: 140,
      font_size: 1,
      opacity: 1.0,
      angle: 0.0,
      color: 0xFFFF_0000,
      font: "ascii5x7",
      auto_shrink: false,
    }),
    dot_cfg: Some(DotConfig::default()),
    tiled_cfg: Some(TiledConfig::new("LIVE", 1, 32, 32, 0.4, 0xFF00_00FF)),
    lsb_payload: Some(payload),
    lsb_key: Some(7L),
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(marked) =>
      match extract_invisible(marked, key=7L) {
        Some(b) => assert_eq(b, payload)
        None => assert_true(false)
      }
    Err(_) => assert_true(false)
  }
}

///|
/// 回读自检本体：`check_payloads` 必须能认出「写入函数没报错、但载荷
/// 已从最终图像取不回」——这是 `Ok` 能等同于「载荷可取回」的依据。
test "check_payloads catches a destroyed lsb frame (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let payload = Bytes::from_array([b'a', b'b', b'c', b'd'])
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(payload),
    lsb_key: Some(7L),
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_invisible(payload, key=7L) {
    Ok(marked) => {
      // 刚写完：回读一致
      assert_true(check_payloads(marked, opts) is None)
      // 帧头 4 字节 = 32 位，按行主序落在前 11 个像素；抹平头部区 →
      // magic 失效，载荷不可取回
      for i in 0..<16 {
        marked.set_pixel(i % 64, i / 64, 0xFF80_8080)
      }
      assert_true(check_payloads(marked, opts) is Some(_))
    }
    Err(_) => assert_true(false)
  }
}

///|
/// 缺陷二回归（Ok 语义）：`Ok` 就必然能从返回图像取回载荷；反之取不
/// 回时必为 `Err`。这里验证「取不回 → Err」方向的 DCT 通道。
test "check_payloads catches a destroyed dct frame (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFF90_9090)
  let payload = Bytes::from_array([b'z', b'9'])
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: Some(payload),
    dct_delta: 24,
  }
  match img.embed_dct(payload, delta=24) {
    Ok(marked) => {
      assert_true(check_payloads(marked, opts) is None)
      // DCT 载荷按 8×8 块行主序铺开：整图刷平 → 亮度结构消失，帧头不可读
      for y in 0..<64 {
        for x in 0..<64 {
          marked.set_pixel(x, y, 0xFF90_9090)
        }
      }
      assert_true(check_payloads(marked, opts) is Some(_))
    }
    Err(_) => assert_true(false)
  }
}

///|
/// 缺陷二回归（LSB/DCT 互斥）：库层 `Err` 后不得修改入参原图，也不得
/// 只在 CLI 里打个 warning 就继续写文件。
test "embed_all lsb+dct error reports the mutual-exclusion reason (v0.1.23)" {
  let img = RgbaImage::new(64, 64, 0xFF80_8080)
  let opts = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(Bytes::from_array([b'x'])),
    lsb_key: None,
    dct_payload: Some(Bytes::from_array([b'y'])),
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(_) => assert_true(false)
    Err(e) => {
      assert_true(e.contains("lsb"))
      assert_true(e.contains("dct"))
    }
  }
}

///|
/// v0.1.23 错误传播与回读一致性：任一子通道报错都必须 `Err` 且不改写入参
/// 原图；回读自检区分「取不回」与「取回但不一致」两种失败；无 key 的
/// 明文 LSB 也走同一校验。
test "embed_all error propagation and readback mismatch (v0.1.23)" {
  let _d = EmbedOptions::default()
  // 文本越界（未开 auto_shrink）→ 整体 Err，且入参原图不被改写
  let small = RgbaImage::new(32, 32, 0xFF80_8080)
  let topts = {
    text_cfg: Some(TextConfig::new("TOO WIDE TEXT", 20, 2, 8, 1.0, 0xFF00_00FF)),
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(small.embed_all(topts) is Err(_))
  assert_eq(small.get_pixel(0, 0), 0xFF80_8080)
  // 文本超过 512 字符上限 → Err（长度校验先于渲染，避免旋转时的巨大位图）
  let bopts : EmbedOptions = {
    text_cfg: Some(
      TextConfig::new(String::make(600, 'b'), 20, 2, 8, 1.0, 0xFF00_00FF),
    ),
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(RgbaImage::new(64, 64, 0xFF80_8080).embed_all(bopts) is Err(_))
  // 平铺文本超长 → Err，且入参原图不被改写（可见通道的报错同样必须传播）
  let wide = RgbaImage::new(64, 64, 0xFF80_8080)
  let tlopts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: Some(
      TiledConfig::new(String::make(600, 'a'), 1, 24, 24, 0.5, 0xFF00_00FF),
    ),
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(wide.embed_all(tlopts) is Err(_))
  assert_eq(wide.get_pixel(0, 0), 0xFF80_8080)
  // LSB 超容量 → Err
  let lopts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(Bytes::from_array(Array::make(1000, b'z'))),
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(RgbaImage::new(8, 8, 0xFF80_8080).embed_all(lopts) is Err(_))
  // DCT 超容量 → Err
  let copts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: Some(Bytes::from_array([b'q', b'q'])),
    dct_delta: 24,
  }
  assert_true(RgbaImage::new(16, 16, 0xFF80_8080).embed_all(copts) is Err(_))
  // 明文 LSB（无 key）：嵌入与回读自检都走无 key 分支
  let pp = Bytes::from_array([b'p', b'q'])
  let nopts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(pp),
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  let plain = RgbaImage::new(64, 64, 0xFFE0_E0E0)
  let marked = match plain.embed_all(nopts) {
    Ok(m) => m
    Err(_) => {
      assert_true(false)
      plain
    }
  }
  assert_true(check_payloads(marked, nopts) is None)
  // 取回了帧但载荷不一致 → 必须报错（而不是「能取回就算成功」）
  let lwrong : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: Some(Bytes::from_array([b'z', b'z'])),
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(check_payloads(marked, lwrong) is Some(_))
  // 「根本取不回」分支：图上没有帧时同样不得沉默通过
  assert_true(
    check_payloads(RgbaImage::new(64, 64, 0xFFE0_E0E0), nopts) is Some(_),
  )
  // DCT 同理：帧可读，但与声称的载荷不同
  let dp = Bytes::from_array([b'a', b'b'])
  let dopts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: Some(dp),
    dct_delta: 24,
  }
  let src = RgbaImage::new(64, 64, 0xFF90_9090)
  let dmarked = match src.embed_all(dopts) {
    Ok(m) => m
    Err(_) => {
      assert_true(false)
      src
    }
  }
  let dwrong : EmbedOptions = {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: Some(Bytes::from_array([b'9', b'9'])),
    dct_delta: 24,
  }
  assert_true(check_payloads(dmarked, dwrong) is Some(_))
  assert_true(
    check_payloads(RgbaImage::new(64, 64, 0xFF90_9090), dopts) is Some(_),
  )
}

///|
/// 缺陷二同类回归（平铺不得擦掉点阵）：可见通道之间也会互相覆盖。
/// 旧顺序把点阵画在平铺之前，密铺不透明平铺会把点阵整幅刷白——
/// 无不可见载荷时回读自检直接通过，`Ok` 但携带来源 seed 的点阵已不可溯源。
/// 现在点阵是最后一个可见通道，且回读自检覆盖点阵通道。
test "embed_all keeps dot channel under an opaque dense tiled overlay (v0.1.23)" {
  let img = RgbaImage::new(128, 128, 0xFFE6_E6E6)
  let dcfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let opts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(dcfg),
    tiled_cfg: Some(TiledConfig::new("H", 1, -4, -6, 1.0, 0xFFFF_FFFF)),
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(m) => assert_true(verify_dots(m, dcfg))
    Err(_) => assert_true(false)
  }
}

///|
/// 点阵通道的回读自检：图上实际没有点阵（被其他通道踩掉、或原图落在
/// 点阵拒绝域）时，`check_payloads` 必须报回，不得仅凭载荷可取回就报成功。
test "check_payloads reports a lost dot channel (v0.1.23)" {
  let dcfg = DotConfig::new(0.05, 3, 42L, 1.0, 0, 0)
  let opts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(dcfg),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  // 空白图（未嵌入）→ 点阵通道不可取回
  assert_true(
    check_payloads(RgbaImage::new(128, 128, 0xFFE6_E6E6), opts) is Some(_),
  )
  // 正常嵌入后的图上→ 自检必须通过
  let marked = RgbaImage::new(128, 128, 0xFFE6_E6E6).embed_dots(dcfg).unwrap()
  assert_true(check_payloads(marked, opts) is None)
  // opacity=0 是「故意不画点」，不参与自检
  let quiet : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(DotConfig::new(0.05, 3, 42L, 0.0, 0, 0)),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(check_payloads(marked, quiet) is None)
}

///|
/// `dot_size` 越界必须经由 `embed_all` 一并报错（v0.1.23）：旧版
/// `embed_dots` 没有任何尺寸校验，`dot_size` 直通 `Array::make(size*size, ..)`，
/// 极端值会分配 GB 级内存并卡死整个进程（实测会挂住 `moon test`）。
/// 现在嵌入侧提前 Err，这里验证 `embed_all` 不吞掉这个错误。
test "embed_all surfaces the dot_size bound error (v0.1.23)" {
  let img = RgbaImage::new(128, 128, 0xFFE6_E6E6)
  let opts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(DotConfig::new(0.05, 0, 42L, 1.0, 0, 0)),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(opts) {
    Ok(_) => assert_true(false)
    Err(msg) => assert_true(msg.contains("dot_size"))
  }
  // 上限之外同样拒绝（不会因 clamp 而静默退化）
  let big : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(DotConfig::new(0.05, 2147483647, 42L, 1.0, 0, 0)),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  match img.embed_all(big) {
    Ok(_) => assert_true(false)
    Err(msg) => assert_true(msg.contains("dot_size"))
  }
}

///|
/// Ok 承诺的边界（v0.1.23）：点阵真的画上了但弱到无法回读，
/// `embed_all` 必须 Err而不是报成功——否则用户以为拿到了可溯源副本。
/// 这条路径同时固定住回读自检的兜底出口 `Some(msg) => Err(msg)`。
test "embed_all refuses a dot channel too faint to verify (v0.1.23)" {
  let img = RgbaImage::new(128, 128, 0xFFE6_E6E6)
  // opacity=0.02 → 仅 5/255 的亮度阶，点了像素但三判据不可能达标
  let opts : EmbedOptions = {
    text_cfg: None,
    dot_cfg: Some(DotConfig::new(0.05, 3, 42L, 0.02, 0, 0)),
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
  assert_true(clamp_opacity(0.02) == 5)
  match img.embed_all(opts) {
    Ok(_) => assert_true(false)
    Err(msg) => assert_true(msg.contains("dot channel"))
  }
}
