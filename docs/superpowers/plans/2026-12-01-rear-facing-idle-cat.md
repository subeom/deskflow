# Rear-Facing Idle Cat Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the seated Cat's pointed side profile with an Idle-only rear view that has a compact rounded body/head, two visible ears, and no muzzle or nose projection, while preserving Walk/Run exactly.

**Architecture:** The three Idle frames will return dedicated rear-view near/far Bézier artwork and rear-specific silhouette/language bounds from `MacInputIndicatorCatArtwork.h`. The production deformation seam will treat those Idle frames as final rear-view points and skip the old Idle muzzle warp; shared tail, torso, startle, facing, lean, glyph, panel, and canvas logic stay unchanged. Walk/Run continue through the existing paths and their current exact-equivalence guards.

**Tech Stack:** C++20, Objective-C++, AppKit `NSBezierPath`/`NSBitmapImageRep`, Qt 6.12 QTest, CMake/Ninja/CTest.

---

## File map

- `src/lib/gui/input/MacInputIndicatorCatArtwork.h`: owns the three Idle rear silhouettes, Far support/tail paths, silhouette bounds, and glyph region.
- `src/lib/gui/input/InputIndicatorGeometry.cpp`: classifies the Idle rear artwork and bypasses the obsolete Idle side-face warp without changing moving poses.
- `src/unittests/gui/input/InputIndicatorGeometryTests.h`: declares focused rear-view and visual-regression tests.
- `src/unittests/gui/input/InputIndicatorGeometryTests.mm`: supplies RED point/raster/glyph tests and temporary PNG generation used for parent review.

### Task 1: Add failing rear-view contract tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the focused test**

```cpp
void catIdleRearViewRemovesSideProfile();
```

- [ ] **Step 2: Add the point/raster contract**

Loop `IdleRise`, `IdleNeutral`, and `IdleFall`. For the production `Near` command transform:

```cpp
constexpr double kReleasedFrontalExtent = 23.51;
constexpr double kPreviousEarTop = 16.92;
QVERIFY(releasedFrontalExtent - transformedMaximumX >= 1.20);
QVERIFY(kPreviousEarTop - transformedMaximumY >= 0.70);
```

Also verify:

1. At 5x, no foreground head pixel appears more than 6 physical pixels past the new frontal boundary.
2. The upper Near contour contains two separated top lobes, each at least 0.6 logical points wide, representing ears rather than one pointed vertex.
3. The cheek/control polygon has at least three cubic commands and its sampled muzzle support is wider than the prior 0.94 logical-point proxy.
4. The existing glyph stays inside the new Near raster for both sources, both facings, and 8 headings.

- [ ] **Step 3: Run the new test and capture RED**

Run:

```bash
Q=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build/qt/6.12.0/macos
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-build
S=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.26-scratch
PATH="$Q/bin:$PATH" cmake --build "$B" --config Release --parallel 8 --target InputIndicatorGeometryTests
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catIdleRearViewRemovesSideProfile -o -,txt
```

Expected: FAIL on the released frontal extent, ear top, or no-snout raster gate.

### Task 2: Add dedicated Idle rear artwork

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorCatArtwork.h`

- [ ] **Step 1: Replace the three Idle Near/Far arrays**

Each Idle frame will use only rounded cubic contours around a back-facing body:

```cpp
inline constexpr std::array<MacInputIndicatorCatPathCommand, 32>
kCatIdleRearNeutralNearCommands{{
  {Move,  9.2f, 5.2f, 0, 0, 0, 0},
  {Cubic, 7.2f, 4.4f, 4.3f, 4.6f, 3.4f, 6.5f},
  {Cubic, 2.9f, 7.5f, 3.4f, 8.1f, 4.0f, 7.7f},
  {Cubic, 4.6f, 7.1f, 4.2f, 6.3f, 5.6f, 5.8f},
  {Cubic, 6.7f, 5.3f, 7.9f, 5.1f, 9.2f, 5.2f},
  {Close, 0, 0, 0, 0, 0, 0},
  {Move,  9.6f, 5.2f, 0, 0, 0, 0},
  {Cubic, 8.7f, 5.5f, 8.3f, 6.5f, 8.6f, 7.5f},
  {Cubic, 7.9f, 9.3f, 8.4f, 11.5f, 10.1f, 13.1f},
  {Cubic, 9.4f, 14.1f, 9.6f, 15.2f, 10.8f, 15.8f},
  {Cubic, 10.3f, 15.8f, 10.8f, 15.9f, 11.6f, 15.8f},
  {Cubic, 12.4f, 15.9f, 13.0f, 15.5f, 13.7f, 15.2f},
  {Cubic, 14.6f, 14.9f, 15.6f, 14.9f, 16.4f, 15.2f},
  {Cubic, 17.1f, 15.5f, 17.8f, 15.8f, 18.5f, 15.9f},
  {Cubic, 19.3f, 16.0f, 19.8f, 15.9f, 19.3f, 15.7f},
  {Cubic, 20.8f, 15.2f, 21.2f, 13.9f, 20.9f, 12.9f},
  {Cubic, 21.7f, 11.2f, 21.7f, 8.7f, 20.5f, 6.9f},
  {Cubic, 20.0f, 6.1f, 20.3f, 5.5f, 21.0f, 5.0f},
  {Cubic, 21.5f, 4.4f, 20.6f, 4.1f, 19.9f, 4.5f},
  {Cubic, 19.2f, 4.8f, 18.3f, 5.0f, 17.7f, 5.2f},
  {Cubic, 16.9f, 4.5f, 15.1f, 4.5f, 14.2f, 5.2f},
  {Cubic, 13.0f, 4.7f, 12.0f, 4.5f, 11.4f, 5.0f},
  {Cubic, 10.7f, 4.8f, 10.2f, 5.0f, 9.6f, 5.2f},
  {Close, 0, 0, 0, 0, 0, 0},
  {Move, 10.8f, 5.1f, 0, 0, 0, 0},
  {Cubic, 10.2f, 4.4f, 10.8f, 4.0f, 11.7f, 4.1f},
  {Cubic, 12.7f, 4.2f, 13.0f, 4.7f, 12.2f, 5.2f},
  {Close, 0, 0, 0, 0, 0, 0},
  {Move, 17.4f, 5.1f, 0, 0, 0, 0},
  {Cubic, 16.8f, 4.4f, 17.4f, 4.0f, 18.3f, 4.1f},
  {Cubic, 19.3f, 4.2f, 19.6f, 4.7f, 18.8f, 5.2f},
  {Close, 0, 0, 0, 0, 0, 0},
}};
```

The Rise and Fall variants may differ from Neutral only in the lower haunch/tail y values by at most 0.2 logical point. The path must contain two separated upper ear lobes, have its head/front extent at or below the tested boundary, and expose no single nose vertex.

- [ ] **Step 2: Add the Idle Far support path**

Keep the tail on the left and rear paws as a separate dark part:

```cpp
inline constexpr std::array<MacInputIndicatorCatPathCommand, 8>
kCatIdleRearNeutralFarCommands{{
  {Move,  10.0f, 6.0f, 0, 0, 0, 0},
  {Cubic, 8.9f, 5.0f, 8.7f, 4.3f, 10.0f, 4.1f},
  {Cubic, 11.5f, 3.9f, 12.5f, 4.5f, 12.1f, 5.4f},
  {Close, 0, 0, 0, 0, 0, 0},
  {Move, 18.0f, 6.0f, 0, 0, 0, 0},
  {Cubic, 19.1f, 5.0f, 19.3f, 4.3f, 18.0f, 4.1f},
  {Cubic, 16.5f, 3.9f, 15.5f, 4.5f, 15.9f, 5.4f},
  {Close, 0, 0, 0, 0, 0, 0},
}};
```

Far geometry must stay below the language region and must not create a head/muzzle silhouette.

- [ ] **Step 3: Center the rear glyph bounds**

For each Idle artwork return:

```cpp
.languageBounds = {
    .x = 10.7, .y = 6.0, .width = 9.0, .height = 8.0
},
```

Update the silhouette bounds to the actual rear path extents while preserving the existing 49pt canvas.

### Task 3: Bypass the obsolete Idle side-face warp

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`

- [ ] **Step 1: Detect the rear Idle artwork**

```cpp
static bool inputIndicatorCatArtworkFrameUsesRearView(
    InputIndicatorCatArtworkFrame frame
)
{
  return inputIndicatorCatArtworkFrameIsIdle(frame);
}
```

- [ ] **Step 2: Preserve rear points**

In the pose-aware rounded-face overload, return the input point unchanged for all three rear Idle frames:

```cpp
if (inputIndicatorCatArtworkFrameUsesRearView(pose.artworkFrame)) {
  return point;
}
```

Keep the exact existing moving-face overload and moving `Walk`/`Run` transformation order unchanged.

- [ ] **Step 3: Run focused tests**

```bash
PATH="$Q/bin:$PATH" cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catIdleRearViewRemovesSideProfile \
  catIdleRearSupportPreservesTangents \
  catMovingFacePathsStayPointEquivalent \
  catIdleRearFarSupportStaysPointEquivalent \
  catLabelLayoutFitsEveryArtworkPoseAndSource \
  coreTextCatGlyphPixelsStayInsideSilhouette \
  allCompanionCanvasContainsEightHeadings -o -,txt
```

Expected: PASS. Replace obsolete side-face threshold assertions with rear-view no-snout invariants rather than weakening them.

### Task 4: Render and inspect before/after images

**Files:**
- Temporary modification only: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Temporary modification only: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
- Output: session `files/cat-idle-rear-diagnostics/*.png`

- [ ] **Step 1: Reuse the production-equivalent test renderer**

Create a temporary environment-gated slot that writes:

```text
idle-cat-side-before-1x.png
idle-cat-side-before-5x.png
idle-cat-rear-after-1x.png
idle-cat-rear-after-5x.png
idle-cat-rear-face-crop.png
idle-cat-rear-diagnostic-sheet.png
```

The “before” image must use the committed v2.0.26 side path captured by test-side legacy commands, not an illustrated mockup.

- [ ] **Step 2: Inspect the actual raster**

Confirm visually:

1. No forward muzzle, cheek, or nose tip exists in the after image.
2. The head is centered behind the body with two readable rounded ears.
3. The glyph stays inside the body.
4. Tail, paws, and canvas remain contained at 5x.

- [ ] **Step 3: Restore temporary test instrumentation**

Save the real test diff before adding temporary render code, then reapply that
exact patch after the images are generated:

```bash
git diff -- \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm \
  > /tmp/rear-cat-test-implementation.patch
# add temporary renderer, build/run it
git restore --worktree -- \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git apply /tmp/rear-cat-test-implementation.patch
git status --short
```

Expected: the production/test implementation is restored exactly, and the PNGs remain in session files.

### Task 5: Run final gates and commit

**Files:**
- Modify: the four production/test files above

- [ ] **Step 1: Run the complete focused selector set**

```bash
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catFaceRoundingPreservesIdleRearAndSoftensMovingPoses \
  catIdleRearViewRemovesSideProfile \
  catMovingFacePathsStayPointEquivalent \
  catIdleRearFarSupportStaysPointEquivalent \
  catArtworkMetricsMatchApprovedSource \
  catLabelLayoutFitsEveryArtworkPoseAndSource \
  coreTextCatGlyphPixelsStayInsideSilhouette \
  catStartleRenderKeepsLabelAndCanvasStable \
  catIdleTailMotionChangesOnlyTailPixels \
  allCompanionCanvasContainsEightHeadings -o -,txt
```

- [ ] **Step 2: Run the full Release/Werror gate**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  ctest --test-dir "$B/src/unittests" -C Release --output-on-failure \
    -E 'OSXClipboardTests|OSXKeyStateTests'
```

Expected: full build passes and 158/158 safe CTests pass.

- [ ] **Step 3: Commit the source-only result**

```bash
git diff --check
git add src/lib/gui/input/MacInputIndicatorCatArtwork.h \
  src/lib/gui/input/InputIndicatorGeometry.cpp \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "fix(input): face seated cat away" \
  -m "Use a compact rear-facing Idle silhouette with rounded ears and no side muzzle, while preserving the moving side-profile poses and shared indicator behavior." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

Do not push, tag, release, package, or install.
