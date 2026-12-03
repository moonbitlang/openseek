///|
/// The branch review swarm template (`/ultrareview [focus]`).
pub let ultrareview : String = ultrareview_prompt().trim_end().to_owned()

///|
/// The simplification sweep template (`/simplify [width] [options] [-- focus]`).
pub let simplify : String = simplify_prompt().trim_end().to_owned()

///|
/// The public-API shrink template (`/shrink [focus]`).
pub let shrink : String = shrink_prompt().trim_end().to_owned()

///|
/// The project-memory consolidation template (`/dream [focus]`).
pub let dream : String = dream_prompt().trim_end().to_owned()
