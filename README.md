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
| Tap | A clear radial pulse (a refraction ring racing outward), a push, a pair of opposite vortices and a lens bump in the water, a surface splash and a ring under the finger; fish right next to it startle, the rest come to look. Quick taps are "harder" (bigger, louder) |
| Tap a fish | It flinches, flicks its tail, sparkles and turns to look at your finger. Repeated gentle touches make it familiar: smaller flinch, then it comes back to the finger |
| Press and hold | A soft glow under the finger; fish gather slowly, follow it (also during a slow drag) and nibble at it |
| Double tap | Drops a pinch of food: pellets plink and bounce on the surface, float, then sink and hop on the floor. Fish race for them (faster with rivals), a fish that misses turns round, fed fish do a happy wiggle. A "Double-tap to feed" hint pulses until the first feed |
| Drag (anywhere) | Stirs the water volume itself: the view warps like a swirled gel with wispy streaks sliding along the currents, and fish (tumbling, fins trailing), petals and bubbles (spiralling round the vortices), food and motes are carried by the flow. The path is laid in every frame, so fast swipes leave a continuous ribbon. Lift the finger and the flow coasts on for a moment, then settles. Near the top it also ripples the surface |
| Several fingers | Each finger stirs on its own (two fingers circling make two swirls) |
| Three-finger tap | Shows / hides a small FPS readout (top left) |
| Gear (top right) | Animated panel: add/remove fish (1-8), water colour (Lavender, Sky, Mint, Peach, Night), sakura petals, Sound, Music, Haptics, Quality (Auto / High / Low), FPS, Volume |

Idle life: yawns (the mouth really opens), pectoral fins flutter harder while
hovering, lazy glides (tail stops, the fish coasts), trips to the surface to sip
air (ripple, slurp, bubbles), and a look-ahead swerve so fish avoid each other.
Haptics (`Input.vibrate_handheld`, toggle in settings): tapping a fish, feeding,
a faint buzz on nibbles. A no-op where unsupported.

## Sound

All original, synthesised offline with numpy by `tools/gen_audio.py` into `audio/`
(no samples): a 24 s seamless water bed (circular-FFT shaped noise, whole-cycle
swells, distant bubble trickles), a 32 s pentatonic pad, a koto / music-box chime
(Karplus-Strong + bell partials) that `scripts/sound.gd` plays as sparse wandering
D-pentatonic notes, and one-shots: tap plips, food plinks, gulp pops, bubble pops,
petal ticks, startle swirl, air sip, nibble, UI clicks, plus a drag swish loop.

The buses live in `default_bus_layout.tres` (loaded by the engine at startup):
Ambience, Music, SFX, **Deep** (lowpass + short reverb, for events deep in the tank)
and Swish (its lowpass and volume follow drag speed, easing out), with a hard limiter
at -1.5 dBFS on Master. Events use a 12-voice `AudioStreamPlayer2D` pool placed at the
event's screen x (panning), random variant / pitch / volume, and per-kind voice caps and
minimum gaps. Sound and Music default to on, volume 80 %.

**Web audio.** Browsers unlock audio only after a touch, so the web build shows a small
"tap for sound" cue until the first tap; the beds start on the press and are re-kicked
on the release (the release is what counts as a user gesture on Android Chrome).
Godot 4.3 plays every sound on the web through the browser's own sample playback,
which mirrors the engine's bus list in JavaScript. **Do not create buses with
`AudioServer.add_bus()` at runtime:** in 4.3 the web mirror inserts such a bus at the
wrong index, so Master ends up routed into a loop that never reaches the speakers (this
was the "no sound" bug). Sample playback ignores bus effects, so on the web the
reverb / filters are switched off (they would only cost CPU). `tools/audio_check.gd`
sends a touch in headless mode and prints the buses and players.

`tools/render_mix.py out.wav` renders the same mix offline
with a scripted 20 s of play and prints peak/RMS (currently about -3.2 dBFS peak,
-22 dBFS RMS, no clipping).

Settings persist in `user://settings.cfg`.

## Project layout

```
main.tscn                 root Node3D → scripts/main.gd
scripts/main.gd           camera, lights, tank, water, petals, bubbles, food, input, settings UI
scripts/fish.gd           procedural ArrayMesh fish + steering AI
scripts/water_sim.gd      GPU surface heightfield (ripples, caustics)
scripts/fluid_sim.gd      GPU screen-space stable fluids (the touchable volume), sleeps when calm
scripts/cpu_fluid.gd      coarse CPU mirror of the fluid (20x34) that everything that drifts feels
scripts/sound.gd          buses, voice pool, ambience, music, drag swish
audio/                    generated sounds (tools/gen_audio.py), tools/render_mix.py checks the mix
shaders/fluid_*.gdshader  fluid passes (advect, jacobi, project, dye, out) and the post warp (wisps, tap pulses)
shaders/fish_body.gdshader  pearl fresnel, iridescence, procedural overlapping scales, rim, caustics, swim wave
shaders/fish_fin.gdshader   translucent fins, procedural forked rays, feathered edge, flutter, cull_disabled
shaders/water_surface.gdshader  swell + 8 expanding touch/bubble ripples
shaders/background.gdshader     screen-space lavender gradient, light shafts, caustics, vignette
shaders/petal.gdshader          procedural sakura petal / five-petal flower
shaders/bubble.gdshader, ring.gdshader, glass.gdshader
tools/capture.gd          screenshot helper (excluded from exports)
tools/shoot.sh, tools/fluid_round.sh, tools/sheet.py   screenshot runs and contact sheets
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

## The water

Two GPU simulations, both plain `canvas_item` shaders on `ColorRect`s inside
small `SubViewport`s, with 16-bit fixed point packed into RGBA8 (two bytes per
value), so they need no float render targets and run on GL Compatibility / WebGL2.

### Surface (`water_sim.gd`)

A 128×96 wave-equation heightfield over the water surface, ping-ponged one step
per frame. A decode pass turns it into slope, height and a caustic focus term
(the Jacobian of refracted rays). It drives the surface mesh and its optics, the
caustics on the fish and back wall, the light shafts and floating petals.
Splashes come from taps and drags near the top, landing petals and food, bubbles
popping and fish gulping at the surface.

### The volume you can touch (`fluid_sim.gd`, `cpu_fluid.gd`)

A 96×160 portrait **screen-space stable-fluids** sim on the GPU draws the volume
you can touch. Each step is a chain of passes; every pass is a SubViewport nested
inside the next, so Godot renders the innermost first. A pass that reads a *later*
pass sees that pass's previous step, which gives the ping-pong:

1. **advect**: semi-Lagrangian self-advection of velocity (manual bilinear on the packed data),
   light viscosity (kills grid noise), **vorticity confinement** on a two-cell curl (keeps
   the swirls curling without grid noise), splats, damping (swirls linger ~3 s), no-flow walls.
2. **6 Jacobi** pressure iterations (the divergence is recomputed in each pass, and the first
   warm-starts from the previous step's pressure).
3. **project**: subtract grad p. This is the velocity state.
4. **dye** advect + splat + fade, ping-ponged between two targets (no copy pass).
5. **out**: filterable RGBA8 with RG velocity, B curl, A dye.

That is 10 small passes per step while the water moves (was 16 plus a readback).
When it calms down the chain runs three clearing steps and is switched to
`UPDATE_DISABLED`: **zero passes at rest**, and the post pass is hidden, so the calm
view is the untouched 3D frame with zero warp.

**No readback.** Everything that drifts feels a coarse **CPU mirror** (`cpu_fluid.gd`,
20×34 stable fluids: advect, vorticity confinement, 5 warm-started Jacobi
iterations, projection) fed by exactly the same splats and stepped at 30 Hz
(20 Hz on Low) only while the water moves. It replaces the old 24×40 `glReadPixels`
every other frame, which stalled the GPU pipeline (worst on mobile / WebGL).

Splats are queued in screen pixels (max 32 per step, merged beyond that):

- **Drag** (every finger): each frame the path since the last frame is laid in as a chain
  of overlapping splats with a smoothed finger velocity (no gaps on fast swipes, no lag);
  a lifted finger keeps coasting along its last direction for ~0.5 s, slowing down.
- **Tap**: a radial push, a vortex pair, a dye "bump" and a radial pulse in the post pass.
- **Fish**: a weak wake at the tail, every frame (ignored while the tank sleeps).

**Visuals** (`fluid_post.gdshader`): a full-screen `CanvasLayer` pass under the UI reads
`hint_screen_texture`, so it refracts the *finished* frame, including fish, fins, petals,
motes, shafts and caustics. The dye is treated as lens thickness: its smooth
gradient bends the view, and velocity smears and curl twists it. **Wisps:** a fine
noise normal map is advected by the flow with a two-phase flow map (two copies
pushed along the velocity for half a cycle each, cross-faded), adding streaks and
filaments that slide along the currents. **Tap pulses:** up to four expanding
refraction rings. Where the bend is strongest the R/G/B channels split slightly, and
steep edges facing the light get a thin specular rim (cool moonlight in Night).

**Coupling** (`main.gd` `flow_at()` / `fluid_sample()`): a world point is
projected to the screen, the CPU mirror is sampled bilinearly, and cells/s are
converted to world units at that depth. That flow, plus a slow curl-noise current,
carries petals (including floating ones), sinking and floating food, bubbles and
motes; petals and bubbles follow it closely enough to spiral round a vortex. Fish
get shoved with a little inertia, swung nose-downstream and tumbled (pitched and
rolled) by the curl, then their own steering recovers. Fins and tails trail in the
flow through the fin shader's `flow` uniform.

## Performance

Target: a steady 60 fps on a Pixel 6, web and APK.

- **Quality** (Settings): *Auto* (default) starts on High and watches the median frame
  time from 2 s in; if it is slower than ~48 fps it drops to Low once. *High* / *Low* force it.
  - High: 3D render scale 0.8 on phones (1.0 on desktop), bilinear upscale, MSAA 2×,
    110 motes, caustic web redrawn every 2nd frame, fluid every frame.
  - Low: render scale 0.6 (0.7 desktop), no MSAA, 44 motes moved at half rate, half the
    sinking petals, caustics every 4th frame, GPU fluid at half rate, CPU mirror at 20 Hz.
- Phones also get lighter fish meshes (about half the vertices; the swim runs per vertex).
- The caustic web renders at 160² (was 256², every frame).
- Shadows are off; the only screen-texture readers are the water surface and glass
  (one shared copy in the 3D pass) and the fluid post pass (only while disturbed).
- **FPS readout**: three-finger tap or Settings → FPS. It shows fps, mean / worst frame
  time, the tier, the 3D scale and whether the fluid is running or asleep.
- `tools/perf.sh [dir] stir|idle [high|low]` times a fixed workload under xvfb (software GL,
  so only relative numbers mean anything) and prints frame time, process time, offscreen
  passes per frame and draw calls.

## Run locally

Open the folder in Godot 4.3 and press Play. To grab a screenshot headlessly:

```sh
xvfb-run -a -s "-screen 0 1200x2000x24" godot --path . --rendering-driver opengl3 \
  --resolution 540x960 --script res://tools/capture.gd -- \
  --out=/tmp/shot.png --wait=3 --scenario=default
# scenarios: default feed ripple settings night many closeup_white closeup_black closeup_calico
#            swirl night_swirl swirl_tap (scripted mid-screen drag loop from t=2.0 to 3.1 s)
#            poke (gentle touches on a fish) hold (press and hold from t=0.8 s) frenzy (3 feeds)
#            swipe (fast swipe at t=2.0-2.18 s) stir (3 loops t=1.5-3.5 s) two_finger (t=1.8-3.2 s)
# Add --fixed-fps 30 so scripted timings are in game time on slow software GL;
# tools/fluid_round.sh <prefix> 1|2|3|sheet does this for the fluid set.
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
