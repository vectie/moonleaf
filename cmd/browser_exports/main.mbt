///|
fn main {
  let api = @js.Object::new()
  api["export_json"] = @exports.export_json
  @js.globalThis.set_with_string("MoonLeafBrowserExports", api.to_value())
}
