///|
/// 组合嵌入：一次调用按 `EmbedOptions` 依次叠加可见水印（文本/点阵）与
/// 不可见水印（LSB 或 DCT）。把 CLI 的组合逻辑库化，供逐帧应用（如直播
/// 贴片）复用——构造一次 `EmbedOptions`，对每帧调用 `embed_all`。
///
/// 组合顺序与约束：
/// 1. **可见水印全部先嵌**（文本 → 平铺 → 点阵），不可见水印最后（避免可见
///    通道覆盖 LSB 头部区或抹淡 DCT 块）。早期 CLI 自行拼接调用顺序，
///    平铺画在 LSB 之后，导致「报告成功但载荷已丢」——现统一到此一序；
///    点阵排在所有可见通道**之后**，因为密铺/不透明平铺同样会把已画的
///    点阵整幅刷掉，而点阵正是携带来源 seed 的可溯源通道；
/// 2. **LSB 与 DCT 互斥**——DCT 重写亮度分量会破坏 LSB，同时指定返回
///    `Err`（库 API 不静默降级）；
/// 3. 任一子嵌入失败（如 payload 超容量）立即返回 Err，不产生半成品；
/// 4. **写后回读自检**：返回 `Ok` 前从最终图像回读各不可见通道载荷，并
///    校验已启用的点阵通道仍然成对可辨，取不回或不一致则返回 `Err`。
///    因此 `Ok` 的含义是「声称写入的水印确实可取回/可溯源」，
///    而非「写入函数没报错」；
/// 5. **校验优先于像素写入、且全程在副本上操作**——任何报错都不会改写入参
///    原图（`FixedArray` 为引用类型，`let img = self` 仅共享缓冲，原地嵌入
///    会污染入参，v0.1.19 修复"组合嵌入报错仍修改原图"）。

///|
/// 一次组合嵌入的完整配置。未启用的通道置 `None`：
///
/// ```mbt nocheck
/// let opts = {
///   text_cfg: Some(tcfg),
///   lsb_payload: Some(payload),
///   lsb_key: Some(7L),
///   dot_cfg: None,
///   tiled_cfg: None,
///   dct_payload: None,
///   dct_delta: 24,
/// }
/// ```
pub(all) struct EmbedOptions {
  text_cfg : TextConfig?
  dot_cfg : DotConfig?
  tiled_cfg : TiledConfig?
  lsb_payload : Bytes?
  lsb_key : Int64? // None = 明文帧（无混淆，detect_lsb 可直接检出）
  dct_payload : Bytes?
  dct_delta : Int32
}

///|
/// 全通道关闭的默认配置（各字段含义见 [`EmbedOptions`]）。
pub fn EmbedOptions::default() -> EmbedOptions {
  {
    text_cfg: None,
    dot_cfg: None,
    tiled_cfg: None,
    lsb_payload: None,
    lsb_key: None,
    dct_payload: None,
    dct_delta: 24,
  }
}

///|
/// 按配置组合嵌入水印并返回新图像（原图不变）。
pub fn RgbaImage::embed_all(
  self : RgbaImage,
  opts : EmbedOptions,
) -> Result[RgbaImage, String] {
  // 1. 参数校验优先于任何像素写入：LSB 与 DCT 互斥，库 API 明确报错而非静默降级
  if opts.lsb_payload is Some(_) && opts.dct_payload is Some(_) {
    return Err(
      "lsb and dct cannot be embedded together (dct rewrites luma, destroying lsb)",
    )
  }
  // 2. 在副本上叠加：任一子嵌入失败（如 payload 超容量）都不会改写原始 `self`
  let mut img = self.clone()
  match opts.text_cfg {
    Some(c) =>
      match img.embed_text(c) {
        Ok(m) => img = m
        Err(e) => return Err(e)
      }
    None => ()
  }
  // 平铺也是可见通道，必须在不可见水印之前（否则覆盖 LSB 头部区）
  match opts.tiled_cfg {
    Some(c) =>
      match img.embed_tiled(c) {
        Ok(m) => img = m
        Err(e) => return Err(e)
      }
    None => ()
  }
  // 点阵是最后一个可见通道：它携带来源 seed，画在文本/平铺之后才不会
  // 被密铺不透明贴片整幅刷掉（v0.1.23，与缺陷二同类的静默丢失路径）
  match opts.dot_cfg {
    Some(c) =>
      match img.embed_dots(c) {
        Ok(m) => img = m
        Err(e) => return Err(e)
      }
    None => ()
  }
  match opts.lsb_payload {
    Some(p) => {
      let r = match opts.lsb_key {
        Some(k) => img.embed_invisible(p, key=k)
        None => img.embed_invisible(p)
      }
      match r {
        Ok(m) => img = m
        Err(e) => return Err(e)
      }
    }
    None => ()
  }
  match opts.dct_payload {
    Some(p) =>
      match img.embed_dct(p, delta=opts.dct_delta) {
        Ok(m) => img = m
        Err(e) => return Err(e)
      }
    None => ()
  }
  // 写后回读自检：只有载荷真的能从最终图像取回，才承诺 Ok
  match check_payloads(img, opts) {
    Some(msg) => Err(msg)
    None => Ok(img)
  }
}

///|
/// 写后回读自检：返回 `Some(错误描述)` 表示声称的水印在叠加全部通道后
/// 已不可取回 / 不完整 / 不可辨，`None` 表示全部校验通过。
///
/// 必要性：逐通道 `embed_*` 的 `Ok` 只说明"本次写入没越容量"，后续（或
/// 更早的）其他通道完全可能把载荷踩掉；仅当从**最终图像**回读一致时，
/// 才能对外报告成功。
fn check_payloads(img : RgbaImage, opts : EmbedOptions) -> String? {
  match opts.dot_cfg {
    Some(c) =>
      // opacity=0 是「故意不画点」，不构成可溯源通道，不参与自检
      if clamp_opacity(c.opacity) != 0 && !verify_dots(img, c, calibrated=false) {
        return Some(
          "dot channel not verifiable on readback after all channels applied",
        )
      }
    None => ()
  }
  match opts.lsb_payload {
    Some(p) => {
      let got = match opts.lsb_key {
        Some(k) => extract_invisible(img, key=k)
        None => extract_invisible(img)
      }
      match got {
        Some(b) =>
          if b != p {
            return Some(
              "lsb payload mismatch on readback after all channels applied",
            )
          }
        None =>
          return Some(
            "lsb payload unreadable on readback after all channels applied",
          )
      }
    }
    None => ()
  }
  match opts.dct_payload {
    Some(p) =>
      match extract_dct(img, delta=opts.dct_delta) {
        Some(b) =>
          if b != p {
            return Some(
              "dct payload mismatch on readback after all channels applied",
            )
          }
        None =>
          return Some(
            "dct payload unreadable on readback after all channels applied",
          )
      }
    None => ()
  }
  None
}
