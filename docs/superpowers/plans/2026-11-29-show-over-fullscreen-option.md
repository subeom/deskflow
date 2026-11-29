# Show Over Full Screen Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a live, default-on macOS input-indicator option that controls whether the existing single `NSPanel` joins all Spaces and assists full-screen applications, enforce even-macOS/odd-Windows release discovery, then release and install Deskflow v2.0.18. Reserve v2.0.17 for Windows on the other PC. Follow-up: v2.0.18 missed cross-application membership; v2.0.20 added that bit but retained `Transient`; v2.0.22 uses `Stationary` and reattaches after the app becomes Accessory; v2.0.24 keeps the owner process Accessory whenever the overlay is configured and avoids app-wide hide.

**Architecture:** `gui/inputIndicatorShowOverFullScreen` flows from Settings through the existing controller live-setter pattern into `MacInputIndicatorPanelOptions` and one panel setter. The panel changes `NSWindow.collectionBehavior` on its owned `NSPanel`; on macOS 13+ true uses `CanJoinAllApplications | CanJoinAllSpaces | FullScreenAuxiliary | Stationary`, while false leaves `Transient` only. `prefersAccessoryPolicy()` keeps the owner process Accessory before panel creation and at all live settings/show/hide transitions while the overlay is configured. Hiding the main window un-hides the application without activation, then reattaches the same visible panel. Live changes use the same reattachment path. No duplicate panel or follower-state reset is introduced.
The overlay opts out of application-wide Hide with `canHide=NO` and remains independent of app deactivation with `hidesOnDeactivate=NO`.
The owner process uses Accessory whenever `prefersAccessoryPolicy(indicatorEnabled, showOverFullScreen)` is
true. Startup, live settings changes, showing the main window, and hiding it all preserve that policy.
The overlay hide branch calls `unhideWithoutActivation` and `deactivate`; the legacy branch calls `NSApp hide:`
only when the process-level overlay policy is off.

**Tech Stack:** C++20, Objective-C++, Qt 6.12/QSettings/QTest, AppKit `NSPanel`/`NSWindowCollectionBehavior`, CMake/Ninja/CTest, `gh` and the established dedicated-Qt macOS signing/packaging scripts.

---

## File map

- `src/lib/common/Settings.h` / `.cpp`: declare, allow, and default `gui/inputIndicatorShowOverFullScreen` to `true`.
- `src/lib/gui/settings/SettingEffects.cpp`: mark the option live.
- `src/lib/gui/settings/SettingsPages.cpp`: add the macOS-only `Show over full screen` checkbox beside the other input-indicator controls.
- `translations/deskflow_ko.ts`: Korean label and any concise note text.
- `src/lib/gui/input/MacInputIndicatorController.h` / `.mm`: store the bool, pass it in panel options, and forward live settings changes without reconfiguration.
- `src/lib/gui/input/MacInputIndicatorPanel.h` / `.mm`: add the option and live setter; map it to exact collection-behavior bits.
- `src/unittests/gui/settings/InputIndicatorSettingsTests.*`, `SettingsPagesTests.cpp`: settings/default/UI/effect/binder coverage.
- `src/unittests/gui/input/InputIndicatorPolicyTests.*`: controller option and live setter behavior.
- `src/unittests/gui/input/InputIndicatorGeometryTests.*`: AppKit collection bits and same-panel identity across Cat/Dog/Turtle/source/space changes.
- Release artifacts stay outside the repository under the session artifact directory.

## Safety and invariants

- Missing setting is `true`; v2.0.16 behavior is preserved.
- False removes `CanJoinAllApplications`, `CanJoinAllSpaces`, `FullScreenAuxiliary`, and `Stationary`. `Transient` remains.
- Do not change panel level, `ignoresMouseEvents`, `sharingType`, `hasShadow`, collection state, content view, timer cadence, position, scale, opacity, or animation.
- Do not access the installed Deskflow during Phase 1. No push/tag/release/install before the source commit and source gates pass.
- No upstream push, PR, force, tag overwrite, or Windows artifact reuse/renaming.

## Environment

```bash
REPO="$PWD"
BUILD="/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/show-fullscreen-build"
SCRATCH="/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/show-fullscreen-scratch"
mkdir -p "$SCRATCH/home" "$SCRATCH/cache" "$SCRATCH/config" "$SCRATCH/tmp"
cmake -S . -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH=/opt/homebrew \
  -DCMAKE_COMPILE_WARNING_AS_ERROR=ON \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14 \
  -DBUILD_TESTS=ON \
  -DSKIP_BUILD_TESTS=ON \
  -DBUILD_INSTALLER=OFF \
  -DBUILD_DEV_DOCS=OFF
```

---

### Task 1: Establish RED settings and UI contracts

**Files:**
- Modify: `src/unittests/gui/settings/InputIndicatorSettingsTests.cpp`
- Modify: `src/unittests/gui/settings/InputIndicatorSettingsTests.h`
- Modify: `src/unittests/gui/settings/SettingsPagesTests.cpp`

- [ ] **Step 1: Reset the new key in settings cleanup**

Add:

```cpp
Settings::setValue(
    Settings::Gui::InputIndicatorShowOverFullScreen
);
```

to `clearIndicatorSettings()` and `forgetAll()`.

- [ ] **Step 2: Assert default, UI, live binding, and effect**

In both default/dependency tests, find:

```cpp
auto *showOverFullScreen =
    must<ToggleSwitch>(
        pages, "cbInputIndicatorShowOverFullScreen"
    );
```

Require it checked by default, disabled with the indicator disabled, enabled with it, and marked live:

```cpp
QVERIFY(showOverFullScreen->isChecked());
QCOMPARE(
    Settings::defaultValue(
        Settings::Gui::InputIndicatorShowOverFullScreen
    ).toBool(),
    true
);
QVERIFY(Settings::validKeys().contains(
    Settings::Gui::InputIndicatorShowOverFullScreen
));
QCOMPARE(
    effectOf(
        Settings::Gui::InputIndicatorShowOverFullScreen
    ),
    std::optional<Effect>(Effect::Live)
);
```

After enabling the parent, assert a toggle round-trip:

```cpp
showOverFullScreen->setChecked(false);
QCOMPARE(
    Settings::value(
        Settings::Gui::InputIndicatorShowOverFullScreen
    ).toBool(),
    false
);
```

- [ ] **Step 3: Build tests to verify RED**

Run:

```bash
cmake --build "$BUILD" --config Release --parallel 8 \
  --target InputIndicatorSettingsTests SettingsPagesTests
```

Expected: fail to compile because `InputIndicatorShowOverFullScreen` and `cbInputIndicatorShowOverFullScreen` do not exist.

### Task 2: Add the Settings/UI surface

**Files:**
- Modify: `src/lib/common/Settings.h`
- Modify: `src/lib/common/Settings.cpp`
- Modify: `src/lib/gui/settings/SettingEffects.cpp`
- Modify: `src/lib/gui/settings/SettingsPages.cpp`
- Modify: `translations/deskflow_ko.ts`

- [ ] **Step 1: Declare and default the key**

In `Settings::Gui`:

```cpp
inline static const auto InputIndicatorShowOverFullScreen =
    QStringLiteral("gui/inputIndicatorShowOverFullScreen");
```

Add it to `m_validKeys` and `m_defaultTrueValues`:

```cpp
, Gui::InputIndicatorShowOverFullScreen
```

- [ ] **Step 2: Mark it live and bind a Mac-only switch**

In `SettingEffects.cpp`:

```cpp
live(S::Gui::InputIndicatorShowOverFullScreen);
```

In the existing macOS input-indicator card, after the idle-growth maximum row:

```cpp
auto *indicatorShowOverFullScreen =
    addSwitch(
        page,
        m_binder,
        inputIndicator,
        Settings::Gui::InputIndicatorShowOverFullScreen,
        tx(QT_TRANSLATE_NOOP(
            "SettingsPages",
            "Show over full screen"
        ))
    );
indicatorShowOverFullScreen->setObjectName(
    QStringLiteral(
        "cbInputIndicatorShowOverFullScreen"
    )
);
```

Add it to the enable-dependency callback and translate:

```xml
<message>
  <source>Show over full screen</source>
  <translation>전체 화면 위에 표시</translation>
</message>
```

- [ ] **Step 3: Run settings tests green**

```bash
cmake --build "$BUILD" --config Release --parallel 8 \
  --target InputIndicatorSettingsTests SettingsPagesTests
env QT_QPA_PLATFORM=offscreen HOME="$SCRATCH/home" \
  XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config" \
  TMPDIR="$SCRATCH/tmp" \
  ctest --test-dir "$BUILD/src/unittests" \
  -R '^(InputIndicatorSettingsTests|SettingsPagesTests)$' \
  --output-on-failure
```

Expected: 2/2 CTests pass.

### Task 3: Add RED controller propagation tests

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorPolicyTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorPolicyTests.cpp`

- [ ] **Step 1: Extend the controller harness**

Add:

```cpp
std::vector<bool> showOverFullScreenUpdates;
```

and:

```cpp
result.panelSetShowOverFullScreen =
    [this](bool enabled) {
      showOverFullScreenUpdates.push_back(enabled);
    };
```

- [ ] **Step 2: Test option and live update without reconfiguration**

Create `persistentShowOverFullScreenUpdatesWithoutReconfigure()`:

```cpp
Settings::setValue(
    Settings::Gui::InputIndicatorShowOverFullScreen,
    true
);
PersistentControllerHarness harness;
MacInputIndicatorController controller(
    nullptr, harness.dependencies()
);
MacInputIndicatorControllerTestAccess::arm(controller);
QVERIFY(
    harness.presentations.back()
        .showOverFullScreen
);

const auto presentations =
    harness.presentations.size();
const auto hides = harness.hides;
const auto moves = harness.moves;
Settings::setValue(
    Settings::Gui::InputIndicatorShowOverFullScreen,
    false
);
QCOMPARE(
    harness.showOverFullScreenUpdates.back(),
    false
);
QCOMPARE(
    harness.presentations.size(),
    presentations
);
QCOMPARE(harness.hides, hides);
QCOMPARE(harness.moves, moves + 1);
```

- [ ] **Step 3: Build to verify RED**

```bash
cmake --build "$BUILD" --config Release --parallel 8 \
  --target InputIndicatorPolicyTests
```

Expected: missing `MacInputIndicatorPanelOptions::showOverFullScreen` and `panelSetShowOverFullScreen`.

### Task 4: Add RED AppKit panel contracts

**Files:**
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.h`
- Modify: `src/unittests/gui/input/InputIndicatorGeometryTests.mm`

- [ ] **Step 1: Add collection-behavior helpers**

Define in the test namespace:

```cpp
NSWindowCollectionBehavior
allSpaceBehavior()
{
  auto behavior =
      NSWindowCollectionBehaviorStationary |
      NSWindowCollectionBehaviorCanJoinAllSpaces |
      NSWindowCollectionBehaviorFullScreenAuxiliary;
  if (@available(macOS 13.0, *)) {
    behavior |= NSWindowCollectionBehaviorCanJoinAllApplications;
  }
  return behavior;
}

NSWindowCollectionBehavior
singleSpaceBehavior()
{
  return NSWindowCollectionBehaviorTransient;
}
```

- [ ] **Step 2: Test default, live toggle, and identity**

For Cat, Dog, and Turtle:

```cpp
MacInputIndicatorPanelOptions options{
    .source = Source::LatinABC,
    .companion = companion,
};
MacInputIndicatorPanel panel(...);
QVERIFY(panel.show(options));
NSView *view = catPanelView();
NSWindow *window = view.window;
QCOMPARE(window.collectionBehavior, allSpaceBehavior());

panel.setShowOverFullScreen(false);
QCOMPARE(window.collectionBehavior, singleSpaceBehavior());
QCOMPARE(catPanelView(), view);
QCOMPARE(view.window, window);
QCOMPARE(catPanelCount(), 1);

panel.setShowOverFullScreen(true);
QCOMPARE(window.collectionBehavior, allSpaceBehavior());
QCOMPARE(catPanelView(), view);
```

Repeat a source change and a synthetic active-space notification in the same loop; require the same `window` and `view`, one panel, and unchanged collection bits.

- [ ] **Step 3: Build to verify RED**

```bash
cmake --build "$BUILD" --config Release --parallel 8 \
  --target InputIndicatorGeometryTests
```

Expected: `MacInputIndicatorPanel::setShowOverFullScreen` and the option are missing.

### Task 5: Implement the panel and controller wiring

**Files:**
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.h`
- Modify: `src/lib/gui/input/MacInputIndicatorPanel.mm`
- Modify: `src/lib/gui/input/MacInputIndicatorController.h`
- Modify: `src/lib/gui/input/MacInputIndicatorController.mm`

- [ ] **Step 1: Add the bool option and exact behavior helper**

In `MacInputIndicatorPanelOptions`:

```cpp
bool showOverFullScreen = true;
```

In the Objective-C++ file:

```cpp
NSWindowCollectionBehavior
macInputIndicatorCollectionBehavior(
    bool showOverFullScreen
)
{
  auto behavior =
      showOverFullScreen
          ? NSWindowCollectionBehaviorStationary
          : NSWindowCollectionBehaviorTransient;
  if (showOverFullScreen) {
    behavior |= NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary;
    if (@available(macOS 13.0, *)) {
      behavior |= NSWindowCollectionBehaviorCanJoinAllApplications;
    }
  }
  return behavior;
}
```

Apply in the constructor and `show()`:

```cpp
[panel setCollectionBehavior:
    macInputIndicatorCollectionBehavior(
        showOverFullScreen
    )];
```

- [ ] **Step 2: Add non-resetting live setters**

Panel:

```cpp
void MacInputIndicatorPanel::setShowOverFullScreen(
    bool enabled
)
{
  const auto behavior =
      macInputIndicatorCollectionBehavior(enabled);
  if (m_impl->panel.collectionBehavior == behavior) {
    return;
  }
  m_impl->showOverFullScreen = enabled;
  m_impl->reattach(
      static_cast<bool>(m_impl->panel.visible)
  );
  if (m_impl->presentationInvalidated) {
    m_impl->presentationInvalidated();
  }
}
```

`Impl::reattach(shouldPresent)` orders a visible panel out, applies the saved behavior, and schedules
`orderFrontRegardless` on the next event-loop turn. A generation invalidated by `hide()` prevents a queued
reattach from resurrecting a deliberately hidden panel. The setter does not reset follower/pursuit state,
resize, redraw, recreate the view, or set `m_panelConfigured=false`.

Controller dependencies:

```cpp
std::function<void(bool)>
    panelSetShowOverFullScreen;
```

State:

```cpp
bool m_showOverFullScreen = true;
```

Initialize from `Settings`, pass in options, and in `settingsChanged` forward to the panel plus the existing
`movePointerBadge()` wake-up. Add `applicationBecameAccessory()` with a `panelReattach` dependency; invoke it
exactly once from `MainWindow::hide()` after `macOSNativeHide()` when the panel is logically visible. Do not
set `m_panelConfigured=false` and do not call `hide()/show()` from the Accessory callback.

Add process-policy wiring:

```cpp
constexpr bool prefersAccessoryPolicy(
    bool indicatorEnabled, bool showOverFullScreen
)
{
  return indicatorEnabled && showOverFullScreen;
}
```

Before the controller is constructed, and on either relevant settings key, call
`setMacOSActivationPolicy(accessory, reason)`. `showAndActivate()` passes the same policy to
`forceAppActive()`. `hide()` passes it to `macOSNativeHide()`:

- accessory: apply `Accessory`, call `unhideWithoutActivation`, call `deactivate`, then
  `applicationBecameAccessory()`;
- regular: apply `Regular`, then call `hide:`.

- [ ] **Step 3: Run the native and controller tests**

```bash
cmake --build "$BUILD" --config Release --parallel 8 \
  --target InputIndicatorPolicyTests InputIndicatorGeometryTests
env QT_QPA_PLATFORM=offscreen HOME="$SCRATCH/home" \
  XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config" \
  TMPDIR="$SCRATCH/tmp" \
  ctest --test-dir "$BUILD/src/unittests" \
  -R '^(InputIndicatorPolicyTests|InputIndicatorGeometryTests)$' \
  --output-on-failure
```

Expected: 2/2 CTests pass.

### Task 6: Run the complete source gate

**Files:**
- Review only; no unrelated edits.

- [ ] **Step 1: Run the focused settings/translation tests**

```bash
cmake --build "$BUILD" --config Release --parallel 8 --target \
  InputIndicatorSettingsTests SettingsPagesTests \
  InputIndicatorPolicyTests InputIndicatorGeometryTests \
  TranslationFileTests
env QT_QPA_PLATFORM=offscreen HOME="$SCRATCH/home" \
  XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config" \
  TMPDIR="$SCRATCH/tmp" \
  ctest --test-dir "$BUILD/src/unittests" \
  -R '^(InputIndicatorSettingsTests|SettingsPagesTests|InputIndicatorPolicyTests|InputIndicatorGeometryTests|TranslationFileTests)$' \
  --output-on-failure
```

Expected: 5/5 CTests pass with exact QTest totals recorded.

- [ ] **Step 2: Build all targets and run safe CTest**

```bash
cmake --build "$BUILD" --config Release --parallel 8
env QT_QPA_PLATFORM=offscreen HOME="$SCRATCH/home" \
  XDG_CACHE_HOME="$SCRATCH/cache" XDG_CONFIG_HOME="$SCRATCH/config" \
  TMPDIR="$SCRATCH/tmp" \
  ctest --test-dir "$BUILD/src/unittests" \
  -E '^(OSXClipboardTests|OSXKeyStateTests)$' \
  --output-on-failure
```

Expected: Release warnings-as-errors build passes, 159 registered, 157/157 safe CTests if inventory is unchanged; record any exact delta.

- [ ] **Step 3: Review and commit the source**

```bash
git --no-pager diff --check
git --no-pager status --short
git --no-pager diff --stat
git add \
  src/lib/common/Settings.h \
  src/lib/common/Settings.cpp \
  src/lib/gui/settings/SettingEffects.cpp \
  src/lib/gui/settings/SettingsPages.cpp \
  src/lib/gui/input/MacInputIndicatorPanel.h \
  src/lib/gui/input/MacInputIndicatorPanel.mm \
  src/lib/gui/input/MacInputIndicatorController.h \
  src/lib/gui/input/MacInputIndicatorController.mm \
  src/unittests/gui/settings/InputIndicatorSettingsTests.cpp \
  src/unittests/gui/settings/InputIndicatorSettingsTests.h \
  src/unittests/gui/settings/SettingsPagesTests.cpp \
  src/unittests/gui/input/InputIndicatorPolicyTests.cpp \
  src/unittests/gui/input/InputIndicatorPolicyTests.h \
  src/unittests/gui/input/InputIndicatorGeometryTests.mm \
  src/unittests/gui/input/InputIndicatorGeometryTests.h \
  translations/deskflow_ko.ts
git commit -m "feat(input): configure full-screen indicator visibility" \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

### Task 7: Package Deskflow v2.0.18

**Files:**
- No source files unless a build failure requires a focused correction.
- Create release artifacts outside the repository:
  `files/release-v2.0.18/deskflow-2.0.18-macos-arm64.dmg`
  and `SHA256SUMS.txt`.

- [ ] **Step 1: Confirm release absence and create the local release ref/tag**

```bash
git fetch fork
test "$(git rev-parse fork/master)" = \
  2ca7d1728fc1ce2aa521d4a61ebc5bf23135cd48
test -z "$(git ls-remote --tags fork \
  refs/tags/v2.0.17 refs/tags/v2.0.18 refs/tags/v2.0.18^{})"
git branch release/v2.0.18 HEAD
git tag -a v2.0.18 -m "Deskflow v2.0.18" HEAD
test "$(git rev-parse v2.0.18^{commit})" = \
  "$(git rev-parse HEAD)"
```

If master advanced, merge it normally into the feature first and rerun the source gate. Do not move an existing tag.

- [ ] **Step 2: Build the dedicated-Qt package**

Use the same dedicated Qt 6.12 kit, CPack pre-build signing hook, and project config as the v2.0.16 release. Require:

```text
CMAKE_BUILD_TYPE=Release
CMAKE_COMPILE_WARNING_AS_ERROR=ON
arm64
macOS 14
SKIP_BUILD_TESTS=ON
PACKAGE_VERSION_LABEL=2.0.18
CPack DragNDrop
stable leaf 39b1c21df0ba75cdde058fcbb09a1ad38aef8055
```

`PACKAGE_VERSION_LABEL` must remain 2.0.18 through configure and package.

- [ ] **Step 3: Verify DMG and app**

Require:

```bash
hdiutil verify deskflow-2.0.18-macos-arm64.dmg
lipo -archs Deskflow.app/Contents/MacOS/Deskflow
lipo -archs Deskflow.app/Contents/MacOS/deskflow-core
codesign --verify --deep --strict Deskflow.app
codesign --verify --strict \
  --test-requirement='=identifier "org.deskflow.deskflow" and certificate leaf = H"39b1c21df0ba75cdde058fcbb09a1ad38aef8055"' \
  Deskflow.app
```

Record GUI/core version, CDHash, 20 signed code objects, 19 Mach-O files/0 dependency violations, 124-path set or exact explained delta, and final DMG SHA.

- [ ] **Step 4: Generate the checksum manifest**

```bash
cd "$ARTIFACTS"
shasum -a 256 deskflow-2.0.18-macos-arm64.dmg \
  > SHA256SUMS.txt
test "$(stat -f %z SHA256SUMS.txt)" = 98
shasum -a 256 -c SHA256SUMS.txt
```

Do not modify either file after hashing.

### Task 8: Publish Deskflow v2.0.18

**Files:**
- Create: session artifact release notes and API snapshot outside repository.

- [ ] **Step 1: Publish with explicit @subeom helper**

```bash
export GH_HOST=github.com
export GH_TOKEN="$COPILOT_GH_ACCOUNT_github_2E_com_subeom"
export GIT_TERMINAL_PROMPT=0
git -c credential.helper= \
  -c 'credential.helper=!gh auth git-credential' \
  push fork HEAD:refs/heads/master
git -c credential.helper= \
  -c 'credential.helper=!gh auth git-credential' \
  push fork \
  refs/tags/v2.0.18:refs/tags/v2.0.18
```

No `--force`; no upstream/SSH fallback.

- [ ] **Step 2: Create the Latest release**

```bash
gh release create v2.0.18 \
  --repo subeom/deskflow \
  --target master \
  --verify-tag \
  --latest \
  --title 'Deskflow 2.0.18' \
  --notes-file "$ARTIFACTS/release-notes.md" \
  "$ARTIFACTS/deskflow-2.0.18-macos-arm64.dmg" \
  "$ARTIFACTS/SHA256SUMS.txt"
```

Notes must say Apple silicon macOS only and no Windows build/claim. Mention the Show-over-full-screen default/behavior and retained indicator fixes accurately.

- [ ] **Step 3: API and byte-equal redownload verification**

Require Latest=v2.0.18, draft/prerelease false, two assets, exact names/sizes/digests, and `cmp` equality between preupload and downloaded DMG/manifest.

### Task 9: Install v2.0.18 with rollback

**Files:**
- No repository changes.
- Create: `~/Deskflow-backups/<timestamp>-v2.0.18-preinstall`.

- [ ] **Step 1: Snapshot live v2.0.16 pre-state accurately**

Record installed v2.0.16 app/core version and CDHashes, GUI/core literal PIDs, 24800 listener and established clients, DR, closeToTray, lastVersion, update state, config/TLS/state/plist/cache hashes, active crash reports, and display state. The actual version at install time is expected to be 2.0.16, not a hard-coded PID.

- [ ] **Step 2: Back up and verify rollback material**

Copy `/Applications/Deskflow.app`, `~/Library/Deskflow`, update cache, state file, and app plist with `ditto`/`cp -p`; verify signature, CDHashes, file hashes, and config byte equality.

- [ ] **Step 3: Mount, verify, atomically swap, and relaunch**

Verify the published DMG SHA after download and while mounted. Stage on the `/Applications` volume, stop literal GUI/core PIDs, rename the old app into a hidden rollback path, rename the staged v2.0.18 app to `/Applications/Deskflow.app`, verify, then `open -g`.

- [ ] **Step 4: Health check and rollback on any failure**

Require:

- v2.0.16 -> v2.0.18.0 app version.
- new GUI/core PIDs and parentage.
- one listener on 24800 and client count compared to preinstall.
- stable app/core CDHashes and same DR/TCC identity.
- `closeToTray=true`, `enableUpdateCheck=true`, `lastVersion=2.0.18.0`.
- if `gui/inputIndicatorShowOverFullScreen` is absent, it resolves as true and is not forced into the config just by reading.
- TLS preserved byte-for-byte; expected only lastVersion/runtime fields change.
- updater snapshot/tag v2.0.18, no failed/rate-limit loop.
- zero new active crash reports for 90 seconds.
- no TCC reset.

If any gate fails, stop new PIDs, move the failed app into backup, restore the old app/config, relaunch v2.0.16, and verify recovery. Report the published release as intact and the exact failed install gate.

## Stopping conditions

- Stop before implementation if the latest base changed incompatibly and cannot be merged normally.
- Stop before publish for any failed source/package/signature/hash test.
- Stop before install for any API/redownload mismatch.
- Stop after one rollback if a live health gate fails.
- Never touch the Followmeow install/release.
