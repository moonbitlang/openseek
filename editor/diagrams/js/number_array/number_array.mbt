///|
/// A JavaScript `number[]` value passed across the WasmGC boundary.
#external
pub type NumberArray

///|
/// Reads the element at `index` from a JS number array.
#alias("_[_]")
pub fn NumberArray::get(self : NumberArray, index : Int32) -> Double = "js_number_array" "get"
