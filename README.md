# Ryukin: a goldfish aquarium toy (Godot 4.3)

A calm, portrait-first aquarium: photoreal-ish ryukin goldfish drifting through
a lavender tank with sakura petals, bubbles and a rippling surface. Everything
(fish meshes, water, petals, UI) is generated in code. There are no texture or
model assets.

**Renderer:** GL Compatibility (WebGL2 / GLES3), so it runs on web and low-end Android.
**Layout:** 1080×1920 portrait, `canvas_items` stretch with `expand` aspect.

## Play

| Gesture | What happens |
|---|---|
| Tap | Every fish swims toward your finger for a few seconds |
| Double tap | Drops a pinch of food; pellets sink and the fish chase and eat them |
| Drag | Ripples on the surface plus touch rings; petals get pushed around |
| Gear (top right) | Add/remove fish (1-8), water colour (Lavender, Sky, Mint, Peach, Night), sakura petals on/off |

Settings persist in `user://settings.cfg`.

## Project layout

```
main.tscn                 root Node3D → scripts/main.gd
scripts/main.gd           camera, lights, tank, water, petals, bubbles, food, input, settings UI
scripts/fish.gd           procedural ArrayMesh fish + steering AI
shaders/fish_body.gdshader  pearl fresnel, iridescence, procedural overlapping scales, rim, caustics, swim wave
shaders/fish_fin.gdshader   translucent fins, procedural forked rays, feathered edge, flutter, cull_disabled
shaders/water_surface.gdshader  swell + 8 expanding touch/bubble ripples
shaders/background.gdshader     screen-space lavender gradient, light shafts, caustics, vignette
shaders/petal.gdshader          procedural sakura petal / five-petal flower
shaders/bubble.gdshader, ring.gdshader, glass.gdshader
tools/capture.gd          screenshot helper (excluded from exports)
export_presets.cfg        "Web" (no threads) and "Android" (debug-signed APK, no gradle)
.github/workflows/build.yml  CI: Web → GitHub Pages, APK → artifact + release "latest"
```

### The fish

`fish.gd` builds one `ArrayMesh` per variant (cached) with three surfaces:

0. **Body:** lofted along X from cross-section profiles (deep, humped back, rounded belly).
   The black variant adds telescope eye stalks.
1. **Fins:** a broad double tail (two splayed fans, each notched into upper and lower lobes),
   a tall swept dorsal sail, anal, pelvic and pectoral pairs. UV2 carries
   (distance from base, phase) for flutter.
2. **Eyes and mouth:** vertex-coloured spheres with pupil and gold iris.

Variants: **white**, **black telescope**, **calico** (fbm orange and black patches), **orange**, **gold**.

Motion: wander, food and finger steering with real 3D yaw/pitch turns, banking
(roll) into turns, a body-bending "turn" uniform, look-ahead wall avoidance,
separation from other fish, and a hard clamp to the tank bounds. Tail-beat
frequency and amplitude follow speed.

## Run locally

Open the folder in Godot 4.3 and press Play. To grab a screenshot headlessly:

```sh
xvfb-run -a -s "-screen 0 1200x2000x24" godot --path . --rendering-driver opengl3 \
  --resolution 540x960 --script res://tools/capture.gd -- \
  --out=/tmp/shot.png --wait=3 --scenario=default
# scenarios: default feed ripple settings night many closeup_white closeup_black closeup_calico
```

## CI / deployment

On every push to `main`, `.github/workflows/build.yml` runs in `barichello/godot-ci:4.3`:

1. Generates a debug keystore with `keytool` and writes the Android SDK, Java and keystore paths
   into `editor_settings-4.3.tres` (the keystore is also passed via `GODOT_ANDROID_KEYSTORE_DEBUG_*`).
2. Exports **Web** to `build/web/index.html` and **Android** to `build/android/ryukin.apk`.
3. Uploads the APK as an artifact and to the `latest` release (softprops/action-gh-release).
4. Deploys `build/web` to GitHub Pages (upload-pages-artifact + deploy-pages).

Set up once in the repo: **Settings → Pages → Source: GitHub Actions**.
The Web build uses `thread_support=false`, so it needs no COOP/COEP headers and works on Pages as is.
