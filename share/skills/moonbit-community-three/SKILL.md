---
name: three
description: Build browser 3D games, WebGPU/WebGL scenes, TSL shaders and GPU compute simulations, glTF/HDR asset viewers, and self-contained interactive 3D HTML deliverables in MoonBit with moonbit-community/three (three.mbt). Use when creating or modifying a 3D web game, interactive 3D scene, shader/post-processing pipeline, or single-file 3D HTML artifact in MoonBit.
---

# Build 3D Games and Scenes with three.mbt (`moonbit-community/three`)

`moonbit-community/three` is a pure MoonBit rewrite of three.js (r187) targeting MoonBit's JavaScript backend (`--target js`). `moon build --target js` compiles both engine and application logic into a standalone `.js` bundle requiring zero external npm packages or CDN scripts.

## 1. Choose the Renderer Track First

Pick one of two import tracks based on delivery target and rendering features:

| Track | Packages to Import | Bundle Size | When to Use |
| --- | --- | --- | --- |
| **Classic WebGL 2** | `three/core`, `three/math`, `three/geometries`, `three/renderers/webgl` (+ add-ons) | ~2.6 MiB | **Single-file inline HTML artifacts (`<= 8 MiB` iframe cap, e.g. MoonBit 365 `artifact`)**, arcade/voxel/low-poly 3D games, synchronous startup. |
| **WebGPU + TSL Facade** | `three/webgpu` as `@three` (+ add-ons) | ~12 MiB | **Workspace HTML apps** (`index.html` + external `.js` opened via `preview_open` or HTTP server), `NodeMaterial` / TSL shaders, GPU compute kernels, TSL post-processing (`bloom`, `fxaa`, `gtao`, `ssr`, `dof`). Automatically falls back to WebGL 2 when `navigator.gpu` is unavailable. |

## 2. Scaffold the Module and Package

1. Create `moon.mod` and install `moonbit-community/three` (the registry module name is `moonbit-community/three`, never `three.mbt`):

   ```sh
   moon new my_game
   cd my_game
   moon add moonbit-community/three
   ```

   Set `preferred_target = "js"` in `moon.mod`.

2. Configure `moon.pkg` for your entry point:
   - **Self-booting app or single-file HTML artifact** (`fn main` creates/queries `<canvas>` and starts the loop):
     ```moonbit
     supported_targets = "js"
     pkgtype(kind: "executable")
     ```
   - **ESM module driven by page JavaScript** (`import { start, resize } from './main.js'`):
     ```moonbit
     supported_targets = "js"
     pkgtype(kind: "foreign_library")

     options(
       link: {
         "js": {
           "format": "esm",
         },
       },
     )
     ```
     Annotate each exported `pub fn` with `#export_name("start")` (`#export_name` functions must use fixed positional parameters without optional defaults or type parameters).

3. **Build with debug mode (`moon build --target js`)**: omit `--release` on `WebGPURenderer` / `nodes` targets, where release constant hoisting can hit an initialization cycle at module load.

4. **Query exact signatures before coding**:
   ```sh
   moon ide doc "@three.PerspectiveCamera*"
   moon ide doc "@webgl.WebGLRenderer*"
   moon ide doc "@controls.OrbitControls*"
   ```
   Subpackages available under `moonbit-community/three`:
   - Core layers: `math`, `core`, `geometries`, `extras`, `animation`, `audio`, `helpers`, `loaders`, `nodes`, `renderers/webgl`, `renderers/webgpu`, `webgpu` (unified WebGPU + TSL + core facade).
   - Add-ons: `addons/controls` (`OrbitControls`, `PointerLockControls`, `FlyControls`, `FirstPersonControls`, `TrackballControls`, `ArcballControls`, `DragControls`, `TransformControls`), `addons/loaders` (`GLTFLoader`, `DRACOLoader`, `KTX2Loader`, `HDRLoader`, `EXRLoader`, `RGBELoader`, `UltraHDRLoader`), `addons/tsl` (post-processing display nodes), `addons/objects` (`SkyMesh`, `WaterMesh`, `Reflector`, `Lensflare`, `MarchingCubes`), `addons/environments` (`RoomEnvironment`), `addons/utils` (`BufferGeometryUtils`, `SkeletonUtils`), `addons/math` (`SimplexNoise`).

## 3. Port Conventions That Differ from JavaScript three.js

- **Mechanical `snake_case` & `Double` scalars**: upstream `camelCase` maps to `snake_case` with dimension digits attached (`apply_matrix4`, `set_from_quaternion`, `look_at_xyz`). Coordinates, angles, aspect ratios, intensities, and timestamps are `Double`; hex colors stay `Int` (`Color::from_hex(0x38bdf8)` or `@three.color(0x38bdf8)`). Alias `"moonbitlang/core/math" @cmath` whenever `"moonbit-community/three/math"` occupies `@math`.
- **Single base structs instead of subclass inheritance**:
  - `Scene::new()`, `Group::new()`, `Mesh::new(...)`, `PerspectiveCamera::new(...)`, `DirectionalLight::new(...)`, and `SkyMesh::new()` all return `Object3D`. Downcast for subclass fields with `camera.as_perspective_camera()`, `scene.as_scene()`, `light.as_light()`, or `SkyMesh::of(sky).unwrap()`.
  - Material constructors take **zero arguments** (`MeshStandardMaterial::new()`, `MeshStandardNodeMaterial::new()`) and return `Material`. Mutate fields afterward (`mat.roughness = Some(0.25)`, `mat.metalness = Some(0.6)`, `mat.color.unwrap().set_hex(0x38bdf8) |> ignore`). Pass materials to meshes wrapped in `MaterialSlot`: `Mesh::new(geometry~, material=Single(mat))`.
  - Chained mutators (`position.set(...)`, `rotation.set(...)`, `scene.add(...)`, `controls.update()`) return the receiver or a `Bool`; pipe unused results to `|> ignore` so `moon check --target js --deny-warn` stays warning-free.
- **Async `WebGPURenderer` initialization**: `WebGLRenderer` renders immediately, whereas `WebGPURenderer` **must** finish `renderer.init(on_done=fn(err) { ... })` before starting `renderer.set_animation_loop(...)` or calling `renderer.render(scene, camera)`.
- **TSL (Three Shading Language) syntax**:
  - Single-argument constructors use `vec3(x)`; multi-component forms use `vec3_of([x, y, z])` (`vec2_of`, `vec4_of`).
  - Swizzles are method calls: `uv().x()`, `pos.xyz()`.
  - MoonBit keywords take a trailing underscore: `fn_`, `if_`, `else_`, `loop_`, `switch_`, `var_`, `const_`. Invoke a `ShaderFn` with `my_fn.call([a, b])`.
  - Update a uniform node per frame via `@nodes.InputNode::set_value(time_u, Number(t))` (or `@three.InputNode::set_value`).
  - Load TSL display add-on modules once before constructing their post-processing node (e.g. `@tsl.load_display_bloom_node()` before `@tsl.bloom(scene_color, ...)`).

## 4. Verified Minimal Templates

### Track A: Classic WebGL 2 (~2.6 MiB — fits inline `< 8 MiB` HTML artifacts)

`moon.pkg`:
```moonbit
import {
  "moonbit-community/three/core",
  "moonbit-community/three/math",
  "moonbit-community/three/geometries",
  "moonbit-community/three/renderers/webgl",
  "moonbit-community/three/addons/controls",
  "moonbitlang/core/math" @cmath,
}

supported_targets = "js"
pkgtype(kind: "executable")
```

`main.mbt`:
```moonbit
///|
extern "js" fn ensure_canvas() -> @webgl.HTMLCanvasElement =
  #|() => {
  #|  let c = document.querySelector("canvas");
  #|  if (!c) {
  #|    c = document.createElement("canvas");
  #|    c.style.cssText = "display:block;width:100%;height:520px";
  #|    document.body.appendChild(c);
  #|  }
  #|  return c;
  #|}

///|
extern "js" fn canvas_js(c : @webgl.HTMLCanvasElement) -> @core.JsValue = "(c) => c"

///|
extern "js" fn canvas_width(c : @webgl.HTMLCanvasElement) -> Double = "(c) => c.clientWidth || window.innerWidth || 800"

///|
extern "js" fn canvas_height(c : @webgl.HTMLCanvasElement) -> Double = "(c) => c.clientHeight || window.innerHeight || 520"

///|
extern "js" fn pixel_ratio() -> Double = "() => Math.min(window.devicePixelRatio || 1, 2)"

///|
extern "js" fn on_resize(c : @webgl.HTMLCanvasElement, cb : (Double, Double) -> Unit) -> Unit =
  #|(c, cb) => window.addEventListener("resize", () => cb(c.clientWidth || 800, c.clientHeight || 520))

///|
fn main {
  let canvas = ensure_canvas()
  let (w, h) = (canvas_width(canvas), canvas_height(canvas))
  let renderer = @webgl.WebGLRenderer::new(canvas~, antialias=true)
  renderer.set_pixel_ratio(pixel_ratio())
  renderer.set_size(w, h, update_style=false)

  let scene = @core.Scene::new()
  scene.as_scene().background = Some(Color(@math.Color::from_hex(0x111827)))
  let camera = @core.PerspectiveCamera::new(fov=55.0, aspect=w / h, near=0.1, far=200.0)
  camera.position.set(0.0, 2.5, 6.0) |> ignore

  let controls = @controls.OrbitControls::new(camera, dom_element=canvas_js(canvas))
  controls.enable_damping = true

  scene.add(
    @core.HemisphereLight::new(
      sky_color=@math.Color::from_hex(0xdbeafe),
      ground_color=@math.Color::from_hex(0x1f2937),
      intensity=1.2,
    ),
  )
  |> ignore
  let sun = @core.DirectionalLight::new(color=@math.Color::from_hex(0xffffff), intensity=2.4)
  sun.position.set(4.0, 8.0, 5.0) |> ignore
  scene.add(sun) |> ignore

  let mat = @core.MeshStandardMaterial::new()
  mat.color.unwrap().set_hex(0x38bdf8) |> ignore
  mat.roughness = Some(0.25)
  mat.metalness = Some(0.6)
  let box = @core.Mesh::new(
    geometry=@geometries.BoxGeometry::new(width=1.4, height=1.4, depth=1.4),
    material=Single(mat),
  )
  scene.add(box) |> ignore

  on_resize(canvas, fn(nw, nh) {
    renderer.set_size(nw, nh, update_style=false)
    camera.as_perspective_camera().aspect = nw / nh
    camera.update_projection_matrix()
  })

  renderer.set_animation_loop(
    Some(fn(ms, _) {
      let t = ms * 0.001
      box.rotation.set(t * 0.7, t * 1.1, 0.0) |> ignore
      box.position.y = @cmath.sin(t * 2.0) * 0.35
      controls.update() |> ignore
      renderer.render(scene, camera)
    }),
  )
}
```

### Track B: WebGPU + TSL Node Material (`@three` facade)

Import `"moonbit-community/three/webgpu" @three` in `moon.pkg`, construct `@three.WebGPURenderer::new(canvas~, antialias=true)`, attach TSL nodes via `@three.NodeMaterial::of(mat).unwrap().color_node = Some(...)`, and start rendering inside `renderer.init(on_done=fn(err) { ... })`.

## 5. Deliver and Verify

1. Run `moon check --target js --deny-warn` and `moon build --target js`. Confirm the artifact path printed under `Artifacts:` (e.g. `_build/js/debug/build/<project>.js`).
2. Package according to the host environment:
   - **Workspace HTML project**: reference `<script type="module" src="./_build/js/debug/build/<project>.js"></script>` from `index.html`. When `preview_open` is available (MoonBit 365 workspace), open `index.html` in the preview panel.
   - **Sandboxed single-file HTML artifact (strict CSP `default-src 'none'; script-src 'unsafe-inline'; connect-src 'none'`)**:
     - Use **Track A (Classic WebGL 2)** so the self-contained HTML stays ~2.6 MiB (well below the 8 MiB inline iframe limit).
     - Build in scratch space, generate geometries/textures/audio procedurally (or via `DataTexture` / `data:` URIs — never `fetch` external `.glb`, image, or CDN URLs), escape any literal `</script` sequence as `<\/script` in the compiled JS, inline it inside `<script type="module">...</script>` in one complete HTML document, and publish via `artifact(action="publish", from_path=...)`.
