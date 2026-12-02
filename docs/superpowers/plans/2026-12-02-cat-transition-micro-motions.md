# Cat Transition Micro-Motions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add nine smooth, bounded Cat sub-motions to the first 75% of the released 320 ms pose transition, while keeping the endpoint/75-100% geometry exact and the outer silhouette fully opaque and endpoint-equivalent at every frame.

**Architecture:** `InputIndicatorGeometry.*` will derive one pure micro-motion frame from elapsed transition progress, with three regional pulse channels in each of the first three quarters and a captured carry frame for reversal continuity. `MacInputIndicatorPanel.mm` will apply bounded source-coordinate offsets through the existing facing/visual-lean transform, feed the same completed frame to Far/Near paths and glyph/bridge placement, and stroke the combined morph silhouette at full endpoint strength before covering internal overlap edges with the union fills.

**Tech Stack:** C++20, Objective-C++, AppKit `NSBezierPath`/`NSBitmapImageRep`, Qt 6.12 QTest, CMake/Ninja/CTest.

---

## File map

- `src/lib/gui/input/InputIndicatorGeometry.h`
  - Defines the completed `InputIndicatorCatPoseTransitionMicroFrame`, one frame member, the pure micro-frame API, and the regional point-offset API.
- `src/lib/gui/input/InputIndicatorGeometry.cpp`
  - Derives micro phase from elapsed transition progress, captures carry on reversal, creates the three quarter-local pulses, and computes bounded paw/haunch/upper-head source offsets.
- `src/lib/gui/input/MacInputIndicatorPanel.mm`
  - Copies the completed micro frame into the NSView, applies the same micro offset to endpoint paths and glyph centers, preserves outline opacity, and resets frame values.
- `src/unittests/gui/input/InputIndicatorGeometryTests.h`
  - Declares pure micro-motion and regional-deformation tests.
- `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
  - Adds outline metrics, 14-point timeline/raster/glyph/anchor coverage, and temporary preview rendering.
- `docs/superpowers/specs/2026-12-02-cat-transition-micro-motions-design.md`
  - Approved behavior and invariant source of truth.

The work starts from:

```bash
git rev-parse HEAD
# 659f46017c51e478c6f5fe531959d6b758bbe186 plus the two committed spec commits

git branch --show-current
# subeomlee-microsoft-cat-transition-micro-motions
```

Use this build environment in every verification step:

```bash
Q=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build/qt/6.12.0/macos
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.30-build
S=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.30-scratch
```

The 14 exact review progress values are:

```cpp
constexpr double kTransitionSamples[] = {
    0.0,
    0.0625,
    0.125,
    0.1875,
    0.25,
    0.3125,
    0.375,
    0.4375,
    0.5,
    0.5625,
    0.625,
    0.6875,
    0.75,
    1.0,
};
```

At sample `i`, the timeline time is
`kInputIndicatorCatPoseTransitionDurationMilliseconds * sample`, so the
times are exactly 0, 20, 40, 60, 80, 100, 120, 140, 160, 180, 200, 220,
240, and 320 ms.

---

### Task 1: Add the outline regression test

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the outline slot**

Add this private slot next to the existing transition raster slot:

```cpp
void catPoseTransitionKeepsStrongOutlineAtEveryFrame();
```

- [ ] **Step 2: Add outline metrics helpers**

Add these helpers beside `bitmapChangedPixels`:

```cpp
struct CatOutlineMetrics
{
  double p10Alpha = 0;
  double thicknessRatio = 0;
  int connectedComponents = 0;
};

int bitmapBoundaryPixels(NSBitmapImageRep *bitmap)
{
  int count = 0;
  for (NSInteger y = 1; y < bitmap.pixelsHigh - 1; ++y) {
    for (NSInteger x = 1; x < bitmap.pixelsWide - 1; ++x) {
      if ([bitmap colorAtX:x y:y].alphaComponent <= 0.02) {
        continue;
      }
      for (NSInteger dy = -1; dy <= 1; ++dy) {
        for (NSInteger dx = -1; dx <= 1; ++dx) {
          if ([bitmap colorAtX:x + dx y:y + dy].alphaComponent <= 0.02) {
            ++count;
            dy = 2;
            break;
          }
        }
      }
    }
  }
  return count;
}

int bitmapConnectedComponents(NSBitmapImageRep *bitmap)
{
  std::vector<unsigned char> visited(
      static_cast<size_t>(bitmap.pixelsWide * bitmap.pixelsHigh)
  );
  int components = 0;
  const auto offset = [bitmap](NSInteger x, NSInteger y) {
    return static_cast<size_t>(y * bitmap.pixelsWide + x);
  };
  for (NSInteger y = 0; y < bitmap.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < bitmap.pixelsWide; ++x) {
      if (visited[offset(x, y)] ||
          [bitmap colorAtX:x y:y].alphaComponent <= 0.02) {
        continue;
      }
      ++components;
      std::vector<InputIndicatorPoint> pending{{static_cast<double>(x), static_cast<double>(y)}};
      visited[offset(x, y)] = 1;
      while (!pending.empty()) {
        const auto point = pending.back();
        pending.pop_back();
        const NSInteger px = static_cast<NSInteger>(point.x);
        const NSInteger py = static_cast<NSInteger>(point.y);
        for (const NSInteger dy : {-1, 0, 1}) {
          for (const NSInteger dx : {-1, 0, 1}) {
            const NSInteger nx = px + dx;
            const NSInteger ny = py + dy;
            if (nx < 0 || ny < 0 || nx >= bitmap.pixelsWide || ny >= bitmap.pixelsHigh ||
                visited[offset(nx, ny)] ||
                [bitmap colorAtX:nx y:ny].alphaComponent <= 0.02) {
              continue;
            }
            visited[offset(nx, ny)] = 1;
            pending.push_back({static_cast<double>(nx), static_cast<double>(ny)});
          }
        }
      }
    }
  }
  return components;
}

CatOutlineMetrics catOutlineMetrics(
    NSBitmapImageRep *filled,
    NSBitmapImageRep *stroked
)
{
  std::vector<double> outlineAlpha;
  for (NSInteger y = 0; y < filled.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < filled.pixelsWide; ++x) {
      const NSColor *before = [filled colorAtX:x y:y];
      const NSColor *after = [stroked colorAtX:x y:y];
      const double colorDelta =
          std::abs(before.redComponent * before.alphaComponent -
                   after.redComponent * after.alphaComponent) +
          std::abs(before.greenComponent * before.alphaComponent -
                   after.greenComponent * after.alphaComponent) +
          std::abs(before.blueComponent * before.alphaComponent -
                   after.blueComponent * after.alphaComponent);
      if (colorDelta > 0.02 || std::abs(before.alphaComponent - after.alphaComponent) > 0.02) {
        outlineAlpha.push_back(after.alphaComponent);
      }
    }
  }
  std::sort(outlineAlpha.begin(), outlineAlpha.end());
  const int boundary = bitmapBoundaryPixels(filled);
  return {
      .p10Alpha = outlineAlpha.empty()
          ? 0
          : outlineAlpha[static_cast<size_t>(outlineAlpha.size() * 0.10)],
      .thicknessRatio = boundary > 0
          ? static_cast<double>(outlineAlpha.size()) / boundary
          : 0,
      .connectedComponents = bitmapConnectedComponents(filled),
  };
}
```

- [ ] **Step 3: Add the failing 14-point outline matrix**

Add a helper at test scope:

```cpp
InputIndicatorCatPoseTransitionStep transitionStepAtSample(
    double progress,
    bool movingToIdle,
    InputIndicatorMotionState movingState =
        InputIndicatorMotionState::Walk,
    double movingPhase = 0.25
)
{
  const auto initial =
      inputIndicatorCatPoseTransitionAdvance(
          inputIndicatorCatPoseTransitionInitialState(),
          movingToIdle
              ? movingState
              : InputIndicatorMotionState::Idle,
          movingToIdle ? movingPhase : 0,
          0,
          false
      );
  const auto started =
      inputIndicatorCatPoseTransitionAdvance(
          initial.state,
          movingToIdle
              ? InputIndicatorMotionState::Idle
              : movingState,
          movingToIdle ? 0 : movingPhase,
          0,
          false
      );
  return inputIndicatorCatPoseTransitionAdvance(
      started.state,
      movingToIdle
          ? InputIndicatorMotionState::Idle
          : movingState,
      movingToIdle ? 0 : movingPhase,
      progress *
          kInputIndicatorCatPoseTransitionDurationMilliseconds,
      false
  );
}
```

The implementation of the slot must:

1. render the exact moving and rear endpoint body colors with `catBodyBitmap`;
2. for each `scale` in `{1, 5}`, direction, and 14 sample, render one
   `includeStroke=false` bitmap and one `includeStroke=true` bitmap;
3. compute `metrics`;
4. compare against the minimum 0%/100% endpoint metrics:
   `p10Alpha >= minimumEndpointP10 - 0.02`,
   `thicknessRatio >= minimumEndpointThickness * 0.90`;
5. require `thicknessRatio <= maximumEndpointThickness * 1.35`;
6. require `connectedComponents == 1`;
7. release every bitmap and count `2 * 2 * 14 = 56` cases.

At progress 0 and 1, the active frame can use the existing endpoint rendering.
At intermediate values, `includeStroke=true` must currently produce no outline
at all because the transition branch only fills the union.

- [ ] **Step 4: Run the outline test to verify RED**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catPoseTransitionKeepsStrongOutlineAtEveryFrame -o -,txt
```

Expected: FAIL in an intermediate case with `p10Alpha` or
`thicknessRatio` below the endpoint reference.

- [ ] **Step 5: Implement the combined outline pass**

In `drawCat`, after the existing `silhouette` path is assembled and inside the
active transparency layer, add the transition outline before the separate
union fills:

```cpp
if (poseTransitionFrame.active &&
    !movingEndpoint &&
    !idleEndpoint) {
  [opaqueEdge setStroke];
  [silhouette setLineWidth:0.55];
  [silhouette setLineJoinStyle:NSLineJoinStyleRound];
  [silhouette stroke];
  [silhouette stroke];
  [silhouette stroke];
  [farFill setFill];
  [movingFar fill];
  [idleFar fill];
  [opaqueFill setFill];
  [movingNear fill];
  [idleNear fill];
  [transitionBridge fill];
}
```

Keep the endpoint branch on `fillSilhouette`.

Apply the same algorithm in `catBodyBitmap`:

```cpp
if (transitionFrame.active && !movingEndpoint && !idleEndpoint && includeStroke) {
  NSBezierPath *outline = [NSBezierPath bezierPath];
  [outline appendBezierPath:far];
  [outline appendBezierPath:near];
  [[NSColor blackColor] setStroke];
  [outline setLineWidth:0.55];
  [outline setLineJoinStyle:NSLineJoinStyleRound];
  [outline stroke];
  [outline stroke];
  [outline stroke];
}
```

Then paint the union fills exactly once.

- [ ] **Step 6: Verify outline GREEN**

Run the same two commands from Step 4.

Expected: 3 passed, 0 failed, including the new slot, and the result includes
all 56 direction/scale/sample cases.

- [ ] **Step 7: Commit the outline regression fix**

```bash
git add \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "fix(input): preserve cat transition outline"
```

---

### Task 2: Add the pure micro-motion frame contract

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the pure slot**

Add:

```cpp
void catPoseTransitionMicroMotionsCoverEveryQuarter();
```

- [ ] **Step 2: Add the failing timeline test**

Add this function near the existing transition tests:

```cpp
void InputIndicatorGeometryTests::catPoseTransitionMicroMotionsCoverEveryQuarter()
{
  constexpr double samples[] = {
      0.0, 0.0625, 0.125, 0.1875, 0.25,
      0.3125, 0.375, 0.4375, 0.5,
      0.5625, 0.625, 0.6875, 0.75, 1.0,
  };
  auto state = inputIndicatorCatPoseTransitionInitialState();
  auto moving = inputIndicatorCatPoseTransitionAdvance(
      state, InputIndicatorMotionState::Walk, 0.25, 0, false
  );
  auto transition = inputIndicatorCatPoseTransitionAdvance(
      moving.state, InputIndicatorMotionState::Idle, 0, 0, false
  );
  const double duration = kInputIndicatorCatPoseTransitionDurationMilliseconds;
  std::set<unsigned int> phaseIds;

  for (const double sample : samples) {
    const auto step = inputIndicatorCatPoseTransitionAdvance(
        transition.state,
        InputIndicatorMotionState::Idle,
        0,
        sample * duration,
        false
    );
    const auto &micro = step.frame.micro;
    QVERIFY(std::isfinite(micro.canonicalProgress));
    QVERIFY(std::isfinite(micro.localProgress));
    QVERIFY(std::isfinite(micro.pawHaunch));
    QVERIFY(std::isfinite(micro.upperTurn));
    QVERIFY(std::isfinite(micro.headAlign));
    QVERIFY(
        std::abs(
            micro.canonicalProgress -
            sample
        ) < 1e-9
    );

    const bool peakSample =
        sample > 0 &&
        sample < 0.75 &&
        sample != 0.25 &&
        sample != 0.5;
    if (peakSample) {
      QVERIFY(micro.active);
      QVERIFY(micro.subphase >= 1);
      phaseIds.insert(
          static_cast<unsigned int>(micro.quarter * 3 + micro.subphase)
      );
    } else {
      QVERIFY(!micro.active);
    }
    if (sample == 0 || sample == 0.25 || sample == 0.5 ||
        sample >= 0.75) {
      QCOMPARE(micro.pawHaunch, 0.0);
      QCOMPARE(micro.upperTurn, 0.0);
      QCOMPARE(micro.headAlign, 0.0);
    }
  }
  QCOMPARE(phaseIds.size(), 9U);
}
```

Extend the same test to inspect the three peak channels:

```cpp
auto frameAt = [&](double sample) {
  return inputIndicatorCatPoseTransitionAdvance(
      transition.state,
      InputIndicatorMotionState::Idle,
      0,
      sample * duration,
      false
  ).frame;
};
for (const double quarterStart : {0.0, 0.25, 0.5}) {
  const auto paw = frameAt(quarterStart + 0.0625).micro;
  const auto turn = frameAt(quarterStart + 0.125).micro;
  const auto head = frameAt(quarterStart + 0.1875).micro;
  QVERIFY(std::abs(paw.pawHaunch) > 0.20);
  QCOMPARE(paw.upperTurn, 0.0);
  QCOMPARE(paw.headAlign, 0.0);
  QCOMPARE(turn.pawHaunch, 0.0);
  QVERIFY(std::abs(turn.upperTurn) > 0.20);
  QCOMPARE(turn.headAlign, 0.0);
  QCOMPARE(head.pawHaunch, 0.0);
  QCOMPARE(head.upperTurn, 0.0);
  QVERIFY(std::abs(head.headAlign) > 0.20);
}
```

Add reversal equality:

```cpp
const auto forward = frameAt(0.375);
const auto reverse = inputIndicatorCatPoseTransitionAdvance(
    inputIndicatorCatPoseTransitionAdvance(
        moving.state,
        InputIndicatorMotionState::Idle,
        0,
        0.375 * duration,
        false
    ).state,
    InputIndicatorMotionState::Walk,
    0.25,
    0.375 * duration,
    false
).frame;
QCOMPARE(reverse.idleWeight, forward.idleWeight);
QCOMPARE(reverse.micro.canonicalProgress, forward.micro.canonicalProgress);
QCOMPARE(reverse.micro.pawHaunch, forward.micro.pawHaunch);
QCOMPARE(reverse.micro.upperTurn, forward.micro.upperTurn);
QCOMPARE(reverse.micro.headAlign, forward.micro.headAlign);
```

Add finite-invalid and quarter-derivative coverage:

```cpp
for (const double weight : {
         std::numeric_limits<double>::quiet_NaN(),
         std::numeric_limits<double>::infinity(),
         -0.5,
         1.5,
     }) {
  const auto micro =
      inputIndicatorCatPoseTransitionMicroFrameForWeight(
          weight, true
      );
  QVERIFY(std::isfinite(micro.canonicalProgress));
  QVERIFY(std::isfinite(micro.localProgress));
  QVERIFY(std::isfinite(micro.pawHaunch));
  QVERIFY(std::isfinite(micro.upperTurn));
  QVERIFY(std::isfinite(micro.headAlign));
  QVERIFY(!micro.active);
}

constexpr double epsilon = 1e-5;
const auto smooth = [](double value) {
  const double clamped = std::clamp(value, 0.0, 1.0);
  return clamped * clamped * (3.0 - 2.0 * clamped);
};
for (const double boundary : {0.25, 0.5, 0.75}) {
  const auto before = inputIndicatorCatPoseTransitionMicroFrameForWeight(
      smooth(boundary - epsilon), true
  );
  const auto at = inputIndicatorCatPoseTransitionMicroFrameForWeight(
      smooth(boundary), true
  );
  const auto after = inputIndicatorCatPoseTransitionMicroFrameForWeight(
      smooth(boundary + epsilon), true
  );
  for (const double left : {
           before.pawHaunch / epsilon,
           before.upperTurn / epsilon,
           before.headAlign / epsilon,
       }) {
    QVERIFY(std::abs(left) < 0.01);
  }
  for (const double right : {
           after.pawHaunch / epsilon,
           after.upperTurn / epsilon,
           after.headAlign / epsilon,
       }) {
    QVERIFY(std::abs(right) < 0.01);
  }
  QCOMPARE(at.pawHaunch, 0.0);
  QCOMPARE(at.upperTurn, 0.0);
  QCOMPARE(at.headAlign, 0.0);
}
```

- [ ] **Step 3: Run RED**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests
```

Expected: compile failure because
`InputIndicatorCatPoseTransitionFrame::micro` and the micro frame type do not
exist.

---

### Task 3: Implement the pure micro-motion frame

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.h`
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`

- [ ] **Step 1: Add the completed micro-frame contract**

In `InputIndicatorGeometry.h`, insert:

```cpp
struct InputIndicatorCatPoseTransitionMicroFrame
{
  double canonicalProgress = 0;
  double localProgress = 0;
  double pawHaunch = 0;
  double upperTurn = 0;
  double headAlign = 0;
  unsigned char quarter = 0;
  unsigned char subphase = 0;
  bool active = false;
};
```

Add `.micro` to the existing frame:

```cpp
InputIndicatorCatPoseTransitionMicroFrame micro;
```

Add the carry frame to
`InputIndicatorCatPoseTransitionState`:

```cpp
InputIndicatorCatPoseTransitionMicroFrame startedMicro;
```

Declare the weight helper for exact inactive endpoints and the progress helper
for active transitions:

```cpp
InputIndicatorCatPoseTransitionMicroFrame
inputIndicatorCatPoseTransitionMicroFrameForWeight(
    double idleWeight,
    bool transitionActive
);

InputIndicatorCatPoseTransitionMicroFrame
inputIndicatorCatPoseTransitionMicroFrameForProgress(
    double transitionProgress,
    bool transitionActive,
    const InputIndicatorCatPoseTransitionMicroFrame &startedMicro
);
```

- [ ] **Step 2: Implement progress pulses and reversal carry**

In `InputIndicatorGeometry.cpp`, before
`inputIndicatorCatPoseTransitionAdvance`, add:

```cpp
constexpr double kInputIndicatorCatPoseMicroEnd = 0.75;
constexpr double kInputIndicatorCatPoseMicroCarryEnd = 0.0625;

double inputIndicatorCatPoseTransitionCanonicalProgress(double idleWeight)
{
  if (!std::isfinite(idleWeight)) {
    return 0;
  }
  const double value = std::clamp(idleWeight, 0.0, 1.0);
  if (value <= 0) {
    return 0;
  }
  if (value >= 1) {
    return 1;
  }
  return 0.5 -
      std::sin(std::asin(1.0 - 2.0 * value) / 3.0);
}

double inputIndicatorCatPoseTransitionMicroPulse(
    double localProgress,
    double start
)
{
  if (localProgress < start ||
      localProgress > start + 0.5) {
    return 0;
  }
  const double phase =
      (localProgress - start) / 0.5;
  const double sine = std::sin(kPi * phase);
  return sine * sine;
}
```

Use exactly these quarter amplitudes:

```cpp
constexpr double kPawAmplitude[] = {0.78, -0.50, 0.30};
constexpr double kTurnAmplitude[] = {0.38, -0.62, 0.52};
constexpr double kHeadAmplitude[] = {0.36, 0.48, -0.78};
```

The frame helper is:

```cpp
InputIndicatorCatPoseTransitionMicroFrame
inputIndicatorCatPoseTransitionMicroFrameForWeight(
    double idleWeight,
    bool transitionActive
)
{
  InputIndicatorCatPoseTransitionMicroFrame frame;
  frame.canonicalProgress =
      inputIndicatorCatPoseTransitionCanonicalProgress(
          idleWeight
      );
  if (!transitionActive ||
      !std::isfinite(idleWeight) ||
      frame.canonicalProgress <= 0 ||
      frame.canonicalProgress >=
          kInputIndicatorCatPoseMicroEnd) {
    return frame;
  }

  frame.quarter =
      static_cast<unsigned char>(
          std::min<int>(
              2,
              static_cast<int>(
                  frame.canonicalProgress * 4.0
              )
          )
      );
  frame.localProgress =
      frame.canonicalProgress * 4.0 -
      frame.quarter;
  frame.subphase =
      static_cast<unsigned char>(
          std::min<int>(
              3,
              static_cast<int>(
                  frame.localProgress * 4.0 +
                  1e-9
              )
          )
      );
  frame.pawHaunch =
      kPawAmplitude[frame.quarter] *
      inputIndicatorCatPoseTransitionMicroPulse(
          frame.localProgress, 0.0
      );
  frame.upperTurn =
      kTurnAmplitude[frame.quarter] *
      inputIndicatorCatPoseTransitionMicroPulse(
          frame.localProgress, 0.25
      );
  frame.headAlign =
      kHeadAmplitude[frame.quarter] *
      inputIndicatorCatPoseTransitionMicroPulse(
          frame.localProgress, 0.5
      );
  frame.active =
      std::abs(frame.pawHaunch) > 1e-9 ||
      std::abs(frame.upperTurn) > 1e-9 ||
      std::abs(frame.headAlign) > 1e-9;
  return frame;
}

InputIndicatorCatPoseTransitionMicroFrame
inputIndicatorCatPoseTransitionMicroFrameForProgress(
    double transitionProgress,
    bool transitionActive,
    const InputIndicatorCatPoseTransitionMicroFrame &startedMicro
)
{
  if (!transitionActive ||
      !std::isfinite(transitionProgress)) {
    return {};
  }
  const double progress =
      std::clamp(
          transitionProgress,
          0.0,
          1.0
      );
  auto scheduled =
      inputIndicatorCatPoseTransitionMicroFrameForWeight(
          smoothstep01(progress),
          true
      );
  const double carryWeight =
      1.0 -
      smoothstep01(
          progress /
          kInputIndicatorCatPoseMicroCarryEnd
      );
  if (carryWeight <= 0) {
    return scheduled;
  }
  const double scheduledWeight =
      1.0 - carryWeight;
  scheduled.canonicalProgress =
      scheduled.canonicalProgress * scheduledWeight +
      startedMicro.canonicalProgress * carryWeight;
  scheduled.localProgress =
      scheduled.localProgress * scheduledWeight +
      startedMicro.localProgress * carryWeight;
  scheduled.pawHaunch = std::clamp(
      scheduled.pawHaunch * scheduledWeight +
          startedMicro.pawHaunch * carryWeight,
      -1.0,
      1.0
  );
  scheduled.upperTurn = std::clamp(
      scheduled.upperTurn * scheduledWeight +
          startedMicro.upperTurn * carryWeight,
      -1.0,
      1.0
  );
  scheduled.headAlign = std::clamp(
      scheduled.headAlign * scheduledWeight +
          startedMicro.headAlign * carryWeight,
      -1.0,
      1.0
  );
  if (carryWeight >= scheduledWeight) {
    scheduled.quarter = startedMicro.quarter;
    scheduled.subphase = startedMicro.subphase;
  }
  scheduled.active =
      std::abs(scheduled.pawHaunch) > 1e-9 ||
      std::abs(scheduled.upperTurn) > 1e-9 ||
      std::abs(scheduled.headAlign) > 1e-9;
  return scheduled;
}
```

- [ ] **Step 3: Capture reversal carry and populate the frame**

Before changing `targetIdle`, compute:

```cpp
const double progressAtNow =
    result.state.active
        ? std::clamp(
              (now - result.state.startedMilliseconds) /
                  kInputIndicatorCatPoseTransitionDurationMilliseconds,
              0.0,
              1.0
          )
        : 1.0;
const auto currentMicro =
    inputIndicatorCatPoseTransitionMicroFrameForProgress(
        progressAtNow,
        result.state.active,
        result.state.startedMicro
    );
```

On a target change, set:

```cpp
result.state.startedMicro = currentMicro;
```

Clear `startedMicro` on Reduced Motion. After the existing frame initializer:

```cpp
result.frame.micro =
    result.state.active
        ? inputIndicatorCatPoseTransitionMicroFrameForProgress(
              result.frame.progress,
              true,
              result.state.startedMicro
          )
        : inputIndicatorCatPoseTransitionMicroFrameForWeight(
              result.frame.idleWeight,
              false
          );
```

If an inactive frame completed from a different start weight, set
`result.frame.micro.canonicalProgress = 1.0` while retaining zero channels.

- [ ] **Step 4: Run the pure test and existing state tests**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catPoseTransitionMicroMotionsCoverEveryQuarter \
  catPoseTransitionReachesBothEndpoints \
  catPoseTransitionReversesWithoutJump \
  catPoseTransitionReducedAndIdleMotionReset -o -,txt
```

Expected: 6 passed, 0 failed.

- [ ] **Step 5: Commit the pure model**

```bash
git add \
  src/lib/gui/input/InputIndicatorGeometry.h \
  src/lib/gui/input/InputIndicatorGeometry.cpp \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "feat(input): add cat transition micro-motion frame"
```

---

### Task 4: Add bounded regional deformation

**Files:**
- Modify: `src/lib/gui/input/InputIndicatorGeometry.h`
- Modify: `src/lib/gui/input/InputIndicatorGeometry.cpp`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Declare the regional-deformation slot**

Add:

```cpp
void catPoseTransitionMicroMotionsWarpApprovedRegionsOnly();
```

- [ ] **Step 2: Add the RED point test**

The test uses `inputIndicatorCatPose` and
`inputIndicatorCatPoseTransitionMicroFrameForWeight`:

```cpp
void InputIndicatorGeometryTests::catPoseTransitionMicroMotionsWarpApprovedRegionsOnly()
{
  const auto movingPose =
      inputIndicatorCatPose(InputIndicatorMotionState::Walk, 0.25, false);
  const auto idlePose =
      inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const InputIndicatorPoint frontPaw{.x = 19.0, .y = 4.0};
  const InputIndicatorPoint upperBody{.x = 15.0, .y = 11.0};
  const InputIndicatorPoint head{.x = 18.5, .y = 17.5};

  const auto microAtProgress = [](double progress) {
    return transitionStepAtSample(
        progress,
        true,
        InputIndicatorMotionState::Walk,
        0.25
    ).frame.micro;
  };

  for (const auto *pose : {&movingPose, &idlePose}) {
    const bool idle = pose == &idlePose;
    const auto pawMicro = microAtProgress(0.0625);
    const auto turnMicro = microAtProgress(0.125);
    const auto headMicro = microAtProgress(0.1875);
    const auto pawOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, frontPaw, pawMicro, idle
    );
    const auto upperOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, upperBody, turnMicro, idle
    );
    const auto headOffset = inputIndicatorCatPoseTransitionMicroOffset(
        *pose, head, headMicro, idle
    );
    QVERIFY(std::hypot(pawOffset.x, pawOffset.y) > 0.10);
    QVERIFY(std::hypot(upperOffset.x, upperOffset.y) > 0.10);
    QVERIFY(std::hypot(headOffset.x, headOffset.y) > 0.08);
    QVERIFY(std::abs(pawOffset.x) <= 0.70);
    QVERIFY(std::abs(pawOffset.y) <= 0.70);
    QVERIFY(std::abs(upperOffset.x) <= 0.55);
    QVERIFY(std::abs(upperOffset.y) <= 0.55);
    QVERIFY(std::abs(headOffset.x) <= 0.45);
    QVERIFY(std::abs(headOffset.y) <= 0.45);
  }

  for (const double progress : {0.0, 0.25, 0.5, 0.75, 1.0}) {
    const auto frame = microAtProgress(progress);
    for (const auto &pose : {movingPose, idlePose}) {
      for (const auto &point : {frontPaw, upperBody, head}) {
        const auto offset = inputIndicatorCatPoseTransitionMicroOffset(
            pose, point, frame, false
        );
        QCOMPARE(offset.x, 0.0);
        QCOMPARE(offset.y, 0.0);
      }
    }
  }
}
```

- [ ] **Step 3: Run RED**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests
```

Expected: compile failure because
`inputIndicatorCatPoseTransitionMicroOffset` does not exist.

- [ ] **Step 4: Add the regional API**

Declare:

```cpp
InputIndicatorPoint inputIndicatorCatPoseTransitionMicroOffset(
    const InputIndicatorCatPose &pose,
    InputIndicatorPoint sourcePoint,
    const InputIndicatorCatPoseTransitionMicroFrame &microFrame,
    bool idleEndpoint
);
```

- [ ] **Step 5: Implement conservative weighted offsets**

In `InputIndicatorGeometry.cpp`, add finite rectangle-weight helpers:

```cpp
double softRectWeight(InputIndicatorPoint point, const InputIndicatorRect &rect, double feather)
{
  if (!finitePoint(point)) {
    return 0;
  }
  const double left = smoothstep01((point.x - (rect.x - feather)) / feather);
  const double right = smoothstep01(((rect.x + rect.width + feather) - point.x) / feather);
  const double bottom = smoothstep01((point.y - (rect.y - feather)) / feather);
  const double top = smoothstep01(((rect.y + rect.height + feather) - point.y) / feather);
  return std::clamp(left * right * bottom * top, 0.0, 1.0);
}
```

Compute:

```cpp
const double frontPawWeight =
    softRectWeight(sourcePoint, pose.frontPawBounds, 0.55);
const double rearPawWeight =
    softRectWeight(sourcePoint, pose.rearPawBounds, 0.55);
const double pawWeight = std::max(frontPawWeight, rearPawWeight);
const double torsoWeight =
    softRectWeight(sourcePoint, pose.torsoBounds, 0.75);
const double headWeight =
    softRectWeight(sourcePoint, pose.headBounds, 0.50);
const double centerX =
    pose.innerLanguageBounds.x + pose.innerLanguageBounds.width / 2.0;
const double lowerBodyWeight =
    torsoWeight *
    (1.0 - smoothstep01((sourcePoint.y - 5.0) / 7.0));
const double upperBodyWeight =
    torsoWeight * smoothstep01((sourcePoint.y - 8.0) / 7.0);
const double side =
    sourcePoint.x < centerX ? -1.0 : 1.0;
const double pawDirection =
    idleEndpoint ? side : -side;
```

For the `pawHaunch` channel:

```cpp
offset.x += pawWeight * 0.45 * microFrame.pawHaunch * pawDirection;
offset.y += pawWeight * 0.55 * std::abs(microFrame.pawHaunch);
offset.y -= lowerBodyWeight * 0.35 * std::abs(microFrame.pawHaunch);
```

For upper turn:

```cpp
offset.x += upperBodyWeight * 0.45 * microFrame.upperTurn;
offset.y += upperBodyWeight * 0.25 * microFrame.upperTurn * side;
```

For head alignment:

```cpp
offset.x += headWeight * 0.40 * microFrame.headAlign;
offset.y -= headWeight * 0.18 * microFrame.headAlign;
```

Far and Near paths intentionally use the same offsets. The bounds naturally
return zero for tail-only support points. The moving endpoint reverses the
paw/haunch side sign while the body and head signs remain canonical, so the
gait endpoint steps naturally into or out of the rear pose. Clamp each result
component to `[-1, 1]`.

- [ ] **Step 6: Verify regional GREEN**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catPoseTransitionMicroMotionsWarpApprovedRegionsOnly \
  catPoseTransitionMicroMotionsCoverEveryQuarter -o -,txt
```

Expected: 4 passed, 0 failed.

---

### Task 5: Wire the completed micro frame into Cat painting

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Add the shared artwork-point helper in the panel**

In `MacInputIndicatorPanel.mm`, replace the transition portion of
`catArtworkPath`'s lambda with one shared helper:

```cpp
InputIndicatorPoint catPoseTransitionArtworkPoint(
    const InputIndicatorCatPose &pose,
    InputIndicatorPoint sourcePoint,
    const InputIndicatorCatIdleTailFrame &idleTailFrame,
    const InputIndicatorCatStartleFrame &startleFrame,
    InputIndicatorCatArtworkPart part,
    bool facesRight,
    double facingScaleX,
    double bodyHeadingRadians,
    const InputIndicatorCatIdleLookBackFrame &lookBackFrame,
    const InputIndicatorCatPoseTransitionFrame &transitionFrame,
    bool idleEndpoint
)
{
  const auto artworkPoint = inputIndicatorCatArtworkPoint(
      pose,
      sourcePoint,
      idleTailFrame,
      startleFrame,
      part,
      facesRight,
      facingScaleX,
      bodyHeadingRadians,
      lookBackFrame
  );
  const auto endpointPoint =
      inputIndicatorCatPoseTransitionPoint(
          artworkPoint,
          transitionFrame,
          idleEndpoint
      );
  const auto sourceOffset =
      inputIndicatorCatPoseTransitionMicroOffset(
          pose,
          sourcePoint,
          transitionFrame.micro,
          idleEndpoint
      );
  if (std::abs(sourceOffset.x) <= 1e-9 &&
      std::abs(sourceOffset.y) <= 1e-9) {
    return endpointPoint;
  }
  const auto transformedBase =
      inputIndicatorCatBodyPoint(
          sourcePoint,
          facesRight,
          facingScaleX,
          bodyHeadingRadians
      );
  const auto transformedOffset =
      inputIndicatorCatBodyPoint(
          {
              .x = sourcePoint.x + sourceOffset.x,
              .y = sourcePoint.y + sourceOffset.y,
          },
          facesRight,
          facingScaleX,
          bodyHeadingRadians
      );
  return {
      .x = endpointPoint.x +
          transformedOffset.x - transformedBase.x,
      .y = endpointPoint.y +
          transformedOffset.y - transformedBase.y,
  };
}
```

`catArtworkPath` uses this helper only when `transitionFrame` is non-null and
returns the existing `inputIndicatorCatArtworkPoint` otherwise.

- [ ] **Step 2: Update the glyph-center helper**

In `catPoseTransitionGlyphCenter`, replace direct endpoint transformation with
`catPoseTransitionArtworkPoint` for the raw language center. This gives the
glyph center the same bounded upper-body micro offset as the surrounding
silhouette.

- [ ] **Step 3: Add NSView frame properties**

Add:

```objc
@property(nonatomic) BOOL catPoseTransitionMicroActive;
@property(nonatomic) double catPoseTransitionMicroCanonicalProgress;
@property(nonatomic) double catPoseTransitionMicroLocalProgress;
@property(nonatomic) double catPoseTransitionMicroPawHaunch;
@property(nonatomic) double catPoseTransitionMicroUpperTurn;
@property(nonatomic) double catPoseTransitionMicroHeadAlign;
@property(nonatomic) NSInteger catPoseTransitionMicroQuarter;
@property(nonatomic) NSInteger catPoseTransitionMicroSubphase;
```

In `drawRect:`, set the `.micro` initializer:

```cpp
.micro = {
    .canonicalProgress = self.catPoseTransitionMicroCanonicalProgress,
    .localProgress = self.catPoseTransitionMicroLocalProgress,
    .pawHaunch = self.catPoseTransitionMicroPawHaunch,
    .upperTurn = self.catPoseTransitionMicroUpperTurn,
    .headAlign = self.catPoseTransitionMicroHeadAlign,
    .quarter = static_cast<unsigned char>(self.catPoseTransitionMicroQuarter),
    .subphase = static_cast<unsigned char>(self.catPoseTransitionMicroSubphase),
    .active = static_cast<bool>(self.catPoseTransitionMicroActive),
},
```

- [ ] **Step 4: Add redraw/copy/reset wiring**

In `viewNeedsDisplay`, compare every micro scalar and micro integer to the
corresponding `poseTransitionFrame.micro` field.

In the update section, copy every field.

In `show` and `hide`, reset every micro scalar/integer to zero and
`catPoseTransitionMicroActive` to `NO`.

- [ ] **Step 5: Add a panel no-jump assertion**

Extend `catPanelPoseTransitionReversesAtSameAnchor` to capture
micro canonical/subphase/channels immediately before a target reversal. On the
first post-reversal frame, assert:

```cpp
QCOMPARE(reversedCanonicalProgress, previousCanonicalProgress);
QCOMPARE(reversedPawHaunch, previousPawHaunch);
QCOMPARE(reversedUpperTurn, previousUpperTurn);
QCOMPARE(reversedHeadAlign, previousHeadAlign);
```

Keep the existing origin, panel identity, 49 pt bounds, 8 ms transition,
75 ms settled, idle-tail, and startle assertions.

- [ ] **Step 6: Mirror the helper in the test raster renderer**

Update `artworkPath` and `catPoseTransitionGlyphCenter` inside
`InputIndicatorGeometryTests.mm` to use the same
`catPoseTransitionArtworkPoint` logic. Do not copy a second offset formula;
the source offset always comes from
`inputIndicatorCatPoseTransitionMicroOffset`.

- [ ] **Step 7: Verify panel wiring**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catPoseTransitionKeepsStrongOutlineAtEveryFrame \
  catPoseTransitionMicroMotionsCoverEveryQuarter \
  catPoseTransitionMicroMotionsWarpApprovedRegionsOnly \
  catPoseTransitionKeepsGlyphInsideAndPanelAnchored \
  catPanelPoseTransitionReversesAtSameAnchor -o -,txt
```

Expected: 7 passed, 0 failed.

- [ ] **Step 8: Commit the painter integration**

```bash
git add \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm
git commit -m "feat(input): render cat transition micro-motions"
```

---

### Task 6: Expand the 14-point raster and containment matrix

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Reuse the 14-point transition helper in the existing matrices**

For each sample in the matrix, construct:

```cpp
const auto step =
    transitionStepAtSample(
        sample,
        movingToIdle,
        movingState,
        movingPhase
    );
```

Use `kTransitionSamples` in:

- `catPoseTransitionHasDistinctIntermediateFrames`;
- `catPoseTransitionKeepsStrongOutlineAtEveryFrame`;
- `catPoseTransitionKeepsGlyphInsideAndPanelAnchored`.

- [ ] **Step 2: Assert all nine new frame identities are pixel-distinct**

For every moving pose, scale, and direction:

```cpp
for (size_t index = 1; index < frames.size(); ++index) {
  QVERIFY(bitmapChangedPixels(frames[index - 1], frames[index]) > 0);
}
for (size_t index = 1; index < frames.size() - 1; ++index) {
  QVERIFY(bitmapChangedPixels(frames[index], frames.front()) > 0);
  QVERIFY(bitmapChangedPixels(frames[index], frames.back()) > 0);
}
```

Use region-difference masks to assert the three subphases:

- sample 1/5/9 changes lower/paw pixels;
- sample 2/6/10 changes upper-body pixels;
- sample 3/7/11 changes head-region pixels.

The three region bounds come from the moving/rear pose bounds and use the same
5x bitmap coordinate transforms already used by the test helpers.

- [ ] **Step 3: Expand glyph containment**

Update the glyph matrix to 14 samples. The expected case count is:

```cpp
QCOMPARE(cases, 896);
```

This is 14 samples x 2 directions x 2 sources x 2 facings x 8 headings.

For every glyph pixel above 0.02 alpha, assert the body pixel is above 0.02
alpha. Also compare body alpha bounds to the 49 pt canvas.

- [ ] **Step 4: Enforce endpoint and 75-100 equality**

For the first and last samples, compare production-style active-endpoint
bitmaps and exact inactive endpoint bitmaps with
`bitmapPremultipliedColorDifferencePixels(...) == 0`.

For the 75% and 100% samples, compare the same frames rendered with the
micro fields force-zeroed and with the regular computed micro frame. The two
images must be pixel-identical because 75-100% no longer has micro offsets.

- [ ] **Step 5: Run the expanded matrix**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  catPoseTransitionMicroMotionsCoverEveryQuarter \
  catPoseTransitionMicroMotionsWarpApprovedRegionsOnly \
  catPoseTransitionKeepsStrongOutlineAtEveryFrame \
  catPoseTransitionHasDistinctIntermediateFrames \
  catPoseTransitionKeepsGlyphInsideAndPanelAnchored \
  catPanelPoseTransitionReversesAtSameAnchor -o -,txt
```

Expected: the complete focused matrix passes, including 896 glyph cases.

---

### Task 7: Generate and inspect the 14-point preview

**Files:**
- Temporary modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Temporary modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`
- Output: session files only

- [ ] **Step 1: Add a temporary preview slot**

Add:

```cpp
void renderCatPoseTransitionMicroMotionPreviews();
```

Implement it using the existing test raster helper. It must:

1. read `DESKFLOW_CAT_MICRO_PREVIEW_DIR`;
2. create the directory;
3. render the 14 `kTransitionSamples` for Walk-to-Idle at 5x;
4. save individual PNGs named:
   `walk-to-rear-00.png`,
   `walk-to-rear-06.25.png`,
   through `walk-to-rear-100.png`;
5. compose one horizontal/row-wrapped sheet with labels:
   `0% / 0 ms`, `6.25% / 20 ms`, and so on;
6. compose a close-up containing only 0-75% with nine microstate callouts;
7. optionally render the inverse direction after the primary sheet passes.

- [ ] **Step 2: Run the renderer**

```bash
OUT=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.30-micro-motion-previews
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests

DESKFLOW_CAT_MICRO_PREVIEW_DIR="$OUT" \
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" \
  renderCatPoseTransitionMicroMotionPreviews -o -,txt
```

- [ ] **Step 3: Inspect the required images**

View:

```text
cat-transition-micro-motion-14-frame-sheet.png
cat-transition-micro-motion-00-to-75-closeup.png
```

Reject the preview if any frame:

- loses the outer outline;
- creates a transparent joint;
- moves the whole panel;
- clips the glyph;
- has an indistinguishable adjacent microstate;
- changes 75-100% relative to the released renderer.

- [ ] **Step 4: Publish the approved previews**

Publish the sheet and close-up through `publish_chat_update`. Do not put PNGs
under the repository.

- [ ] **Step 5: Remove all temporary preview code**

Delete the temporary slot declaration and implementation. Verify:

```bash
git diff --check
git status --short
rg "renderCatPoseTransitionMicroMotionPreviews|DESKFLOW_CAT_MICRO_PREVIEW_DIR" \
  src/unittests/gui/input
```

Expected: no matches and no preview-generated repository files.

---

### Task 8: Run the final source gate and commit

**Files:**
- All production/test files changed by Tasks 1-7
- No release/package/install files

- [ ] **Step 1: Run full focused Cat and Policy suites**

```bash
PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorGeometryTests" -o -,txt

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  "$B/src/unittests/gui/input/InputIndicatorPolicyTests" -o -,txt
```

Expected: zero failed; report the exact Geometry QTest total (it will be 2
slots higher than the released 130) and Policy 66/66.

- [ ] **Step 2: Run final Release Werror and safe CTest**

```bash
PATH="$Q/bin:$PATH" HOME="$S/home" XDG_CACHE_HOME="$S/cache" \
  XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  cmake --build "$B" --config Release --parallel 8

PATH="$Q/bin:$PATH" QT_QPA_PLATFORM=offscreen HOME="$S/home" \
  XDG_CACHE_HOME="$S/cache" XDG_CONFIG_HOME="$S/config" TMPDIR="$S/tmp" \
  ctest --test-dir "$B/src/unittests" -C Release \
    --output-on-failure \
    -E 'OSXClipboardTests|OSXKeyStateTests'
```

Expected: Release build succeeds with `-Werror`; 158/158 CTest passes because
the registered executables do not change.

- [ ] **Step 3: Review the complete source diff**

Run the repository's `code-review` agent against the complete unstaged/staged
source diff. Require it to review:

- the outline union/stroke/fill order;
- micro-frame derivation and inverse-smoothstep reversal;
- regional source-coordinate deformation and facing transform;
- 14-point raster/glyph/panel tests;
- preview-only code removal;
- reset/Reduced Motion behavior;
- any unrelated churn.

Fix every high-confidence correctness bug it reports and rerun the affected
focused/full gates. Do not proceed with a known blocking finding.

- [ ] **Step 4: Clean generated translation churn only**

The Release build regenerates translation files. Remove only those generated
diffs:

```bash
TRANSLATIONS=$(
  git status --short |
  awk '$2 ~ /^translations\// {print $2}'
)
if [ -n "$TRANSLATIONS" ]; then
  git diff -- $TRANSLATIONS | git apply --reverse
fi
```

Verify:

```bash
git diff --check
git status --short
```

- [ ] **Step 5: Review staged scope and commit the final source**

Confirm that staged files are only:

```text
docs/superpowers/specs/2026-12-02-cat-transition-micro-motions-design.md
docs/superpowers/plans/2026-12-02-cat-transition-micro-motions.md
src/lib/gui/input/InputIndicatorGeometry.h
src/lib/gui/input/InputIndicatorGeometry.cpp
src/lib/gui/input/MacInputIndicatorPanel.mm
src/unittests/gui/input/InputIndicatorGeometryTests.h
src/unittests/gui/input/InputIndicatorGeometryTests.mm
```

Stage and commit:

```bash
git add \
  docs/superpowers/specs/2026-12-02-cat-transition-micro-motions-design.md \
  docs/superpowers/plans/2026-12-02-cat-transition-micro-motions.md \
  src/lib/gui/input/InputIndicatorGeometry.h \
  src/lib/gui/input/InputIndicatorGeometry.cpp \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm

git diff --cached --check
git commit -m "feat(input): densify cat pose transitions" \
  -m "Add nine reversal-safe Cat micro-motions before 75% and keep the morph silhouette fully outlined at every frame." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

Then:

```bash
git status --short
git log -1 --oneline
```

Expected: clean worktree and a commit on
`subeomlee-microsoft-cat-transition-micro-motions`. Do not continue unless the
source review, preview review, focused suites, Release build, and safe CTest all
pass. The user has separately authorized Task 9 after those gates; it is not
part of the renderer implementation.

---

### Task 9: Push, publish, and install the verified Mac release

**Gate:** Execute Task 9 only after the final source commit is clean, reviewed,
and contains both requirements: nine micro-motions in the first 75% and a
full-strength outer contour at every transition frame.

**Files/outputs:**
- Modify: Git tag and `fork/master` only after fast-forward verification
- Output: one Mac ARM64 DMG, one `SHA256SUMS.txt`, one GitHub release
- Output: one rollback backup and one postinstall snapshot

- [ ] **Step 1: Reconfirm authorization, scope, and source identity**

```bash
test -z "$(git status --short)"
git rev-parse HEAD
git log -1 --format='%H%n%s%n%B'
```

Record the exact source commit. Confirm no PR, upstream remote, issue, or
comment operation is performed.

- [ ] **Step 2: Select the next safe even Mac tag dynamically**

Fetch all current public release tags and Git tags. The next tag must be:

1. the smallest unused even patch version after the highest currently
   published Deskflow Mac version;
2. three components (`vMAJOR.MINOR.EVEN_PATCH`);
3. absent from local Git tags, remote Git tags, and GitHub releases;
4. not an odd Windows slot.

Use this shape:

```bash
gh api repos/subeom/deskflow/releases --paginate \
  --jq '.[].tag_name' | sort -V

git tag --list 'v[0-9]*.[0-9]*.[0-9]*' | sort -V
```

For each candidate, require:

```bash
test -z "$(git rev-parse -q --verify "refs/tags/$VERSION" || true)"
test -z "$(git ls-remote fork "refs/tags/$VERSION" "refs/tags/$VERSION^{}")"
! gh release view "$VERSION" --repo subeom/deskflow >/dev/null 2>&1
```

If the highest published Mac version remains v2.0.30, the expected candidate
is v2.0.32. If v2.0.32 already exists, continue to v2.0.34; never reuse an
existing tag or release.

- [ ] **Step 3: Configure and build the fresh Mac package**

Use the established Qt 6.12 ARM64 Release tree recipe:

```bash
Q=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build/qt/6.12.0/macos
RB=/Users/subeomlee/.copilot/session-state/86886aba-406b-4ad8-b821-40729a6c8539/files/release-build
TOOLS="$RB/signing-tools"
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-${VERSION}-build
S=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-${VERSION}-scratch
```

Create the annotated local tag at the exact final source commit, reconfigure
for `${VERSION#v}`, and require all of:

```bash
-DCMAKE_BUILD_TYPE=Release
-DCMAKE_COMPILE_WARNING_AS_ERROR=ON
-DSKIP_BUILD_TESTS=ON
-DBUILD_OSX_BUNDLE=ON
-DCMAKE_OSX_ARCHITECTURES=arm64
-DCMAKE_OSX_DEPLOYMENT_TARGET=14
-DPACKAGE_VERSION_LABEL=${VERSION#v}
-DCPACK_PRE_BUILD_SCRIPTS=$TOOLS/cpack-hook-signed.cmake
-DCPACK_PROJECT_CONFIG_FILE=$RB/cpack-project-config.cmake
```

Require `CMAKE_PROJECT_VERSION` and `CPACK_PACKAGE_VERSION` to be exactly
`${VERSION#v}.0`, not merely the DMG filename.

- [ ] **Step 4: Package with the stable signing identity**

Run `$TOOLS/keychain-ready.sh` without exposing the password. Package with the
fail-safe `osascript` stub and the pinned `39b1c21df0ba75cdde058fcbb09a1ad38aef8055`
identity. Require one first-success package attempt and zero new
`SecurityAgent` prompt processes.

Create only:

```text
deskflow-${VERSION#v}-macos-arm64.dmg
SHA256SUMS.txt
```

- [ ] **Step 5: Verify the package and parity**

Require:

- `hdiutil verify` success;
- GUI `CFBundleShortVersionString` and `CFBundleVersion` exactly
  `${VERSION#v}.0`;
- `deskflow-core --version` starts with the same version;
- thin ARM64 GUI/core;
- all 19 Mach-O files include the same architecture set and identical
  dependency records to the prior Mac release;
- 124-path parity or an explicitly reviewed, explained delta;
- strict deep `codesign` verification;
- pinned identity leaf `39b1c21df0ba75cdde058fcbb09a1ad38aef8055`;
- the same identity-based Designated Requirement for app and core;
- zero Windows/MSI/ZIP payloads.

Record the exact app/core CDHashes and DMG SHA-256.

- [ ] **Step 6: Fast-forward and push without force**

Require `fork/master` to be an ancestor of HEAD. Push the exact commit and tag
with the explicit @subeom helper:

```bash
GH_HOST=github.com \
GH_TOKEN="$COPILOT_GH_ACCOUNT_github_2E_com_subeom" \
GIT_TERMINAL_PROMPT=0 \
git -c credential.helper= \
    -c 'credential.helper=!gh auth git-credential' \
    push fork \
      <exact-commit>:refs/heads/master \
      refs/tags/${VERSION}:refs/tags/${VERSION}
```

No force flags, no upstream push, and no odd Windows tag/release operation.

- [ ] **Step 7: Publish one Mac-only Latest release**

Use the exact package files only. Publish a non-draft, non-prerelease release
at the selected even tag with release notes that describe:

- the nine new 0-75% micro-motions;
- the unchanged 320 ms duration and 75-100% settlement;
- the full-strength outer silhouette at intermediate frames;
- Reduced Motion/interruption preservation;
- exact test/build/package checks;
- self-signed, not notarized;
- no Windows build or claim.

Require the release API to return exactly two assets with the expected names,
sizes, and digest.

- [ ] **Step 8: Redownload and verify**

Download the two release assets into a fresh directory. Require:

```bash
shasum -a 256 -c SHA256SUMS.txt
cmp -s release-copy.dmg build-copy.dmg
cmp -s release-copy.SHA256SUMS build-copy.SHA256SUMS
hdiutil verify release-copy.dmg
```

Stop if the release gains any extra asset or if the DMG/checksum bytes differ.

- [ ] **Step 9: Backup and atomically install**

Snapshot the live app immediately before install, including:

- GUI/core PIDs and listener/client state;
- app/core versions and CDHashes/DR;
- `Deskflow.conf`;
- `deskflow-server.conf`;
- TLS certificate/trusted clients;
- `Deskflow.state` and preferences;
- updater cache;
- current and retired crash lists.

Back up to:

```text
~/Deskflow-backups/<timestamp>-${VERSION}-preinstall
```

Stage the validated redownload app on the same `/Applications` volume. Stop
the exact GUI/core PIDs or use the native Deskflow Stop control, require the
24800 listener to disappear, atomically move the old app into the backup, move
the staged app into `/Applications`, verify signature/hash/version, and launch
through the unlocked native UI context.

- [ ] **Step 10: Verify live health or roll back**

Require:

- GUI and core 90-second stability;
- GUI/core report the selected new version;
- 24800 listener plus equivalent cloudflared/Deskflow client connection;
- TLS status preserved;
- app/core CDHashes equal the audited package;
- pinned DR unchanged;
- config/TLS/server layout preserved, excluding documented runtime-only
  normalization;
- `closeToTray`, update check, and
  `inputIndicatorShowOverFullScreen=true` preserved;
- updater snapshot is the selected version, has exactly the two Mac assets,
  and has no retry/future error;
- no new Deskflow crash report.

If any gate fails, stop the exact failed PIDs, move the failed app/state aside,
restore the backup atomically, launch the prior app through the native UI, and
verify the prior listener/client health. Report rollback success or failure;
do not continue publishing shaped fallbacks.

- [ ] **Step 11: Clean and report**

Detach verification/install mounts, remove staging directories, stop bounded
helpers/watchers, verify source clean, and report:

- final commit and tag;
- release URL;
- exact focused/Geometry/Policy/Werror/CTest results;
- DMG SHA and app/core CDHashes;
- backup path;
- installed GUI/core PIDs;
- 24800/client and TLS state;
- config/layout preservation;
- updater assets/version/retry state;
- crash delta and rollback status.

Do not claim physical animation appearance; cite source/raster/UI evidence
only.
