///|
pub fn local_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "This computer"
    Spanish => "Este equipo"
    SimplifiedChinese => "此电脑"
    TraditionalChinese => "此電腦"
    Japanese => "このコンピュータ"
  }
}

///|
pub fn cloud_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "Cloud"
    Spanish => "Nube"
    SimplifiedChinese => "云端"
    TraditionalChinese => "雲端"
    Japanese => "クラウド"
  }
}

///|
pub fn device_label(
  locale : @i18n.Locale,
  label : String,
  available : Bool,
) -> String {
  if available {
    return label
  }
  match locale {
    English => "\{label} (Offline)"
    Spanish => "\{label} (Sin conexión)"
    SimplifiedChinese => "\{label}（离线）"
    TraditionalChinese => "\{label}（離線）"
    Japanese => "\{label}（オフライン）"
  }
}
