///|
/// Anchor source for positioning a `Menu`: either a DOM element id (for
/// button-triggered dropdowns) or viewport client coordinates (for pointer /
/// context-menu triggers).
#derive(Eq, Debug)
pub(all) enum Anchor {
  Element(String)
  Point(Int32, Int32)
}

///|
/// Preferred side relative to an `Element` anchor.
#derive(Eq, Debug)
pub(all) enum Side {
  Top
  Right
  Bottom
  Left
}

///|
/// Cross-axis alignment relative to an `Element` anchor.
#derive(Eq, Debug)
pub(all) enum Align {
  Start
  Center
  End
}

///|
#derive(Eq)
priv struct Placement {
  side : Side
  align : Align
  side_offset : Int32
  align_offset : Int32
  margin : Int32
}

///|
fn default_placement(
  side~ : Side = Bottom,
  align~ : Align = Start,
  side_offset~ : Int32 = 4,
  align_offset~ : Int32 = 0,
  margin~ : Int32 = 8,
) -> Placement {
  { side, align, side_offset, align_offset, margin, }
}

///|
priv struct Rect {
  left : Double
  top : Double
  width : Double
  height : Double
}

///|
fn Rect::right(self : Rect) -> Double {
  self.left + self.width
}

///|
fn Rect::bottom(self : Rect) -> Double {
  self.top + self.height
}

///|
priv struct Position {
  left : Int32
  top : Int32
  side : Side
  align : Align
}

///|
fn clamp_coord(value : Double, min_val : Double, max_val : Double) -> Double {
  if max_val <= min_val {
    min_val
  } else {
    value.max(min_val).min(max_val)
  }
}

///|
fn compute_point_position(
  x~ : Int32,
  y~ : Int32,
  menu_width~ : Double,
  menu_height~ : Double,
  viewport~ : Rect,
  margin~ : Int32 = 8,
) -> Position {
  let pad = margin.to_double().max(0.0)
  let clip_left = viewport.left + pad
  let clip_top = viewport.top + pad
  let clip_right = viewport.right() - pad
  let clip_bottom = viewport.bottom() - pad
  let px = x.to_double()
  let py = y.to_double()

  let raw_left = if px + menu_width <= clip_right {
    px
  } else if px - menu_width >= clip_left {
    px - menu_width
  } else {
    px
  }
  let raw_top = if py + menu_height <= clip_bottom {
    py
  } else if py - menu_height >= clip_top {
    py - menu_height
  } else {
    py
  }

  let left = clamp_coord(raw_left, clip_left, clip_right - menu_width)
  let top = clamp_coord(raw_top, clip_top, clip_bottom - menu_height)
  let resolved_side : Side = if top < py && py - menu_height >= clip_top {
    Top
  } else {
    Bottom
  }
  let resolved_align : Align = if left < px && px - menu_width >= clip_left {
    End
  } else {
    Start
  }
  {
    left: left.round().to_int(),
    top: top.round().to_int(),
    side: resolved_side,
    align: resolved_align,
  }
}

///|
fn assert_pos(
  pos : Position,
  left~ : Int32,
  top~ : Int32,
  side~ : Side,
  align~ : Align,
) -> Unit raise {
  @debug.assert_eq(pos.left, left)
  @debug.assert_eq(pos.top, top)
  @debug.assert_eq(pos.side, side)
  @debug.assert_eq(pos.align, align)
}

///|
test "compute_point_position places menu at pointer when within viewport" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 1000.0, height: 800.0, }
  let pos = compute_point_position(
    x=120,
    y=200,
    menu_width=180.0,
    menu_height=160.0,
    viewport~,
  )
  assert_pos(pos, left=120, top=200, side=Bottom, align=Start)
}

///|
test "compute_point_position flips left and up near bottom-right corner" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 800.0, height: 600.0, }
  let pos = compute_point_position(
    x=760,
    y=540,
    menu_width=180.0,
    menu_height=160.0,
    viewport~,
  )
  assert_pos(pos, left=580, top=380, side=Top, align=End)
}

///|
test "compute_point_position clamps oversized menu and respects visualViewport offset" {
  let viewport : Rect = { left: 20.0, top: 40.0, width: 200.0, height: 150.0, }
  let pos = compute_point_position(
    x=10,
    y=10,
    menu_width=240.0,
    menu_height=180.0,
    viewport~,
    margin=8,
  )
  assert_pos(pos, left=28, top=48, side=Bottom, align=Start)
}

///|
fn opposite_side(side : Side) -> Side {
  match side {
    Top => Bottom
    Bottom => Top
    Left => Right
    Right => Left
  }
}

///|
fn raw_side_coord(
  anchor : Rect,
  menu_width : Double,
  menu_height : Double,
  side : Side,
  side_offset : Double,
) -> Double {
  match side {
    Bottom => anchor.bottom() + side_offset
    Top => anchor.top - side_offset - menu_height
    Right => anchor.right() + side_offset
    Left => anchor.left - side_offset - menu_width
  }
}

///|
fn aligned_cross_coord(
  anchor_start : Double,
  anchor_size : Double,
  menu_size : Double,
  align : Align,
  align_offset : Double,
) -> Double {
  let base = match align {
    Start => anchor_start
    Center => anchor_start + (anchor_size - menu_size) / 2.0
    End => anchor_start + anchor_size - menu_size
  }
  base + align_offset
}

///|
fn compute_element_position(
  anchor~ : Rect,
  menu_width~ : Double,
  menu_height~ : Double,
  viewport~ : Rect,
  placement~ : Placement = default_placement(),
) -> Position {
  let pad = placement.margin.to_double().max(0.0)
  let clip_left = viewport.left + pad
  let clip_top = viewport.top + pad
  let clip_right = viewport.right() - pad
  let clip_bottom = viewport.bottom() - pad
  let side_offset = placement.side_offset.to_double()
  let align_offset = placement.align_offset.to_double()

  let chosen_side = match placement.side {
    Bottom => {
      let below = raw_side_coord(
        anchor,
        menu_width,
        menu_height,
        Bottom,
        side_offset,
      )
      let space_below = clip_bottom - (anchor.bottom() + side_offset)
      let space_above = anchor.top - side_offset - clip_top
      if below + menu_height > clip_bottom && space_above > space_below {
        opposite_side(Bottom)
      } else {
        Bottom
      }
    }
    Top => {
      let above = raw_side_coord(
        anchor,
        menu_width,
        menu_height,
        Top,
        side_offset,
      )
      let space_above = anchor.top - side_offset - clip_top
      let space_below = clip_bottom - (anchor.bottom() + side_offset)
      if above < clip_top && space_below > space_above {
        opposite_side(Top)
      } else {
        Top
      }
    }
    Right => {
      let right = raw_side_coord(
        anchor,
        menu_width,
        menu_height,
        Right,
        side_offset,
      )
      let space_right = clip_right - (anchor.right() + side_offset)
      let space_left = anchor.left - side_offset - clip_left
      if right + menu_width > clip_right && space_left > space_right {
        opposite_side(Right)
      } else {
        Right
      }
    }
    Left => {
      let left = raw_side_coord(
        anchor,
        menu_width,
        menu_height,
        Left,
        side_offset,
      )
      let space_left = anchor.left - side_offset - clip_left
      let space_right = clip_right - (anchor.right() + side_offset)
      if left < clip_left && space_right > space_left {
        opposite_side(Left)
      } else {
        Left
      }
    }
  }

  let (raw_left, raw_top) = match chosen_side {
    Top | Bottom => {
      let top = raw_side_coord(
        anchor, menu_width, menu_height, chosen_side, side_offset,
      )
      let left = aligned_cross_coord(
        anchor.left,
        anchor.width,
        menu_width,
        placement.align,
        align_offset,
      )
      (left, top)
    }
    Left | Right => {
      let left = raw_side_coord(
        anchor, menu_width, menu_height, chosen_side, side_offset,
      )
      let top = aligned_cross_coord(
        anchor.top,
        anchor.height,
        menu_height,
        placement.align,
        align_offset,
      )
      (left, top)
    }
  }

  let left = clamp_coord(raw_left, clip_left, clip_right - menu_width)
  let top = clamp_coord(raw_top, clip_top, clip_bottom - menu_height)
  {
    left: left.round().to_int(),
    top: top.round().to_int(),
    side: chosen_side,
    align: placement.align,
  }
}

///|
test "compute_element_position aligns Start, Center, and End with offsets" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 1000.0, height: 800.0, }
  let anchor : Rect = { left: 300.0, top: 100.0, width: 80.0, height: 32.0, }
  let start_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Start, side_offset=4),
  )
  assert_pos(start_pos, left=300, top=136, side=Bottom, align=Start)

  let center_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Center, side_offset=6),
  )
  assert_pos(center_pos, left=260, top=138, side=Bottom, align=Center)

  let end_pos = compute_element_position(
    anchor~,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(
      side=Bottom,
      align=End,
      side_offset=4,
      align_offset=-2,
    ),
  )
  assert_pos(end_pos, left=218, top=136, side=Bottom, align=End)
}

///|
test "compute_element_position flips vertically and horizontally on overflow" {
  let viewport : Rect = { left: 0.0, top: 0.0, width: 800.0, height: 600.0, }
  let bottom_anchor : Rect = {
    left: 100.0,
    top: 520.0,
    width: 40.0,
    height: 30.0,
  }
  let flipped_up = compute_element_position(
    anchor=bottom_anchor,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Bottom, align=Start, side_offset=4),
  )
  assert_pos(flipped_up, left=100, top=396, side=Top, align=Start)

  let right_anchor : Rect = {
    left: 720.0,
    top: 200.0,
    width: 40.0,
    height: 30.0,
  }
  let flipped_left = compute_element_position(
    anchor=right_anchor,
    menu_width=160.0,
    menu_height=120.0,
    viewport~,
    placement=default_placement(side=Right, align=Start, side_offset=6),
  )
  assert_pos(flipped_left, left=554, top=200, side=Left, align=Start)
}

///|
fn next_enabled_index(
  current : Int32?,
  count : Int32,
  step : Int32,
  wrap~ : Bool = true,
) -> Int32? {
  if count <= 0 {
    return None
  }
  match current {
    None => Some(if step >= 0 { 0 } else { count - 1 })
    Some(idx) if !wrap && (idx + step < 0 || idx + step >= count) => None
    Some(idx) => {
      let shifted = (idx + step) % count
      Some(if shifted < 0 { shifted + count } else { shifted })
    }
  }
}

///|
test "next_enabled_index handles wrapping, initial focus, and empty lists" {
  @debug.assert_eq(next_enabled_index(None, 0, 1), None)
  @debug.assert_eq(next_enabled_index(None, 3, 1), Some(0))
  @debug.assert_eq(next_enabled_index(None, 3, -1), Some(2))
  @debug.assert_eq(next_enabled_index(Some(0), 3, 1), Some(1))
  @debug.assert_eq(next_enabled_index(Some(2), 3, 1), Some(0))
  @debug.assert_eq(next_enabled_index(Some(0), 3, -1), Some(2))
  @debug.assert_eq(next_enabled_index(Some(0), 1, 1), Some(0))
  @debug.assert_eq(next_enabled_index(Some(0), 1, -1), Some(0))
}
