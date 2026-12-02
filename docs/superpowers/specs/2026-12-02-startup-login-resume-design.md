# Deskflow Startup Options

**Date:** 2026-12-02
**Status:** Approved for implementation
**Revision base:** `6755739860769c57861d2ac964dff03d340056d4`

## Goal

Add two related startup choices to General settings:

1. `Start Deskflow at login` registers or removes Deskflow in the current user's
   native login-startup mechanism.
2. `Resume previous Server or Client mode when Deskflow starts` controls whether
   an application start resumes the last running sharing mode.

The feature must preserve Deskflow's existing authority for the mode and
connection details. It must not create a second saved mode, host, or server
configuration.

## Existing contracts

- `Settings::Gui::AutoStartCore` (`gui/startCoreWithGui`) records whether the
  core was started or running when Deskflow shut down.
- `Settings::Core::CoreMode` records the selected Server or Client mode.
- `MainWindow::startCore()` already validates and starts that selected mode,
  using `Settings::Client::RemoteHost`, tunnel settings, and the saved server
  configuration.
- `MainWindow::open()` currently starts the core whenever `AutoStartCore` is
  true.
- Update relaunch, application close, and explicit quit flows already maintain
  `AutoStartCore`. Those flows stay unchanged.
- No login-item implementation or login-item UI exists today.
- A test or development build must not mutate the real login item.

## Alternatives considered

### Direct platform calls from `SettingsPages`

The page could write a LaunchAgent, registry value, or XDG desktop file
directly. This is the smallest source diff, but it couples widgets to native
storage, makes rollback hard to test, and allows accidental real login-item
changes in GUI tests. Rejected.

### Injected registration facade with native adapters

A small `StartupRegistration` interface returns the actual platform state and
performs one idempotent operation. The GUI receives an interface instance; the
production factory selects the native adapter, while tests supply a fake. Pure
format builders keep platform path, quoting, and document rules testable on
every host. Selected because it is small, explicit, and testable.

### A long-lived startup manager or daemon

A service could own registration and state changes for all processes. This adds
IPC, installation, permissions, and lifecycle work without improving the two
simple per-user operations. Rejected.

## Scope

In scope:

- a General `Startup` card with two switches;
- a default-true resume setting;
- a pure startup resume policy used by `MainWindow::open()`;
- per-user native login registration on macOS, Windows, and Linux;
- macOS LaunchAgent fallback for macOS 12 and an Intel build where
  `SMAppService` is unavailable;
- structured status, rollback, and localized failure/approval UI;
- source, Korean translations, and focused documentation;
- temporary-directory and fake-adapter tests.

Out of scope:

- background service or administrator/system login items;
- a separate saved previous mode, address, or server configuration;
- launching a second Deskflow instance when the option is enabled;
- changing close, quit, update relaunch, or `AutoStartCore` maintenance;
- changing the current login item of this development machine;
- pushing, tagging, releasing, or installing this feature in this assignment.

## Registration interface

Add a GUI-independent interface under `src/lib/gui/startup/`:

```cpp
enum class StartupRegistrationState
{
  Disabled,
  Enabled,
  RequiresApproval,
  Unsupported,
  Failed
};

struct StartupRegistrationStatus
{
  StartupRegistrationState state = StartupRegistrationState::Disabled;
  QString message;

  bool enabledForUi() const;
  bool successful() const;
};

class StartupRegistration
{
public:
  virtual ~StartupRegistration() = default;
  virtual StartupRegistrationStatus status() const = 0;
  virtual StartupRegistrationStatus setEnabled(bool enabled) = 0;
  virtual bool openSystemSettings() = 0;
};

std::shared_ptr<StartupRegistration> createStartupRegistration();
```

State meaning:

| State | Meaning | Switch |
|---|---|---|
| `Disabled` | Registration is absent or points to no current Deskflow executable | Off |
| `Enabled` | Registration is active for the current executable | On |
| `RequiresApproval` | macOS accepted the registration but the user must approve it | On |
| `Unsupported` | This platform/build cannot register at login | Off and disabled |
| `Failed` | Status or the requested operation could not be completed | Previous checked state |

`status()` reads the platform source of truth. `setEnabled()` is idempotent.
After a successful operation, the page reads `status()` again instead of
trusting only the operation's return value. A `RequiresApproval` result is a
successful enable operation, not a silent `Enabled` result.

The production factory owns platform selection. It is not called in a test
unless the test deliberately constructs the platform object with temporary
paths. The Settings page accepts an injected shared `StartupRegistration`.

## Platform behavior

### macOS

On macOS 13 or newer, use `SMAppService.mainAppService`:

- map `SMAppServiceStatusEnabled` to `Enabled`;
- map `SMAppServiceStatusNotRegistered` to `Disabled`;
- map `SMAppServiceStatusRequiresApproval` to `RequiresApproval`;
- map `SMAppServiceStatusNotFound`, SDK/runtime absence, or registration errors
  to a clear `Unsupported` or `Failed` message;
- call `registerAndReturnError:` or `unregisterAndReturnError:` for one request;
- expose `openSystemSettingsLoginItems` so the approval message can open Login
  Items settings.

Objective-C exceptions and `NSError` values become structured failures. They
must never terminate the app. A signed release can complete registration. An
unsigned or incorrectly located development build surfaces a clear failure
instead of being treated as enabled.

If `SMAppService` is not available, including a macOS 12 build, use:

`~/Library/LaunchAgents/org.deskflow.deskflow.plist`

The plist contains:

- `Label`: `org.deskflow.deskflow`;
- `ProgramArguments`: the exact current application executable as one argument;
- `RunAtLoad`: true;
- `LimitLoadToSessionType`: `Aqua`.

Status is enabled only when the file is readable, has the correct label, and
has the exact current executable in `ProgramArguments[0]`. A stale path is
disabled. Enable writes a complete plist with `QSaveFile` in the same
directory and commits atomically. Disable removes only that exact file.
Missing parent directories are created. No shell and no `launchctl` command
are used. Enabling the item does not run Deskflow immediately.

### Windows

Read and write the current user's registry key:

`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`

The value name is `Deskflow`. The value is the exact executable wrapped in
Windows command-line quotes. A path containing a quote, NUL, carriage return,
or newline is rejected rather than escaped into a different executable.

Use Qt's native-format `QSettings` for `HKCU` and call `sync()`. A missing
value is disabled. The item is enabled only when the stored command exactly
matches the command for the current executable. Enable sets only the one
value; disable removes only that one value. Both operations are idempotent and
need no elevation or registry CLI process.

### Linux

Use:

`$XDG_CONFIG_HOME/autostart/org.deskflow.deskflow.desktop`

when `XDG_CONFIG_HOME` is an absolute path. Otherwise use:

`~/.config/autostart/org.deskflow.deskflow.desktop`

The desktop file contains a standard application entry with:

- `Type=Application`;
- `Name=Deskflow`;
- `Exec` set to the exact current executable as one safely quoted argument;
- `Terminal=false`;
- `X-GNOME-Autostart-enabled=true`.

Path and special characters are escaped according to the desktop entry string
and `Exec` rules. The implementation does not invoke a shell. Enable atomically
commits a new complete file with `QSaveFile`; disable atomically removes only
this file. A missing file is disabled. A malformed file or a different `Exec`
is not enabled.

## GUI

Add a `Startup` card to the General settings page before the `Window` card. It
has exactly two setting rows:

1. `Start Deskflow at login`
2. `Resume previous Server or Client mode when Deskflow starts`

Use normal `ToggleSwitch` and `SettingRow` controls. The initial page state:

- the first switch reads `StartupRegistration::status()`;
- the second switch binds to
  `Settings::Gui::ResumeSharingAtStartup` through `SettingsBinder`;
- every `SettingsPage::shown()` refreshes actual login registration again.

The login switch has no persisted Deskflow setting. The OS registration is its
source of truth.

When toggled:

1. Save the previously displayed checked state.
2. Ask the injected registration object to enable or disable.
3. Read status again.
4. On `Enabled` or `Disabled`, show that actual state.
5. On `RequiresApproval`, keep the requested enabled state, show a concise
   localized warning, and offer to open Login Items settings.
6. On `Unsupported` or `Failed`, restore the previous checked state, show a
   localized warning, and re-read after the operation. The page must not claim
   silent success.

The operation is synchronous, so the switch is temporarily disabled while the
platform call runs. No duplicate application is launched by enabling the
switch.

Warnings are presented by an injected callback in tests and by a message box
parented to the settings page window in production. A test never opens the real
system settings panel. The approval box has an explicit Open Settings action
and a normal dismissal action.

Add object names for focused tests and accessibility:

- card: `cardStartup`;
- login switch: `cbStartAtLogin`;
- resume switch: `cbResumeSharingAtStartup`.

## Resume setting and startup policy

Add:

- key: `Settings::Gui::ResumeSharingAtStartup`;
- value: `gui/resumeSharingAtStartup`;
- default: true;
- `m_validKeys`: include it;
- `m_defaultTrueValues`: include it;
- setting effect: `Live`, because it takes effect on the next application
  start and requires no current core restart.

Add a pure policy:

```cpp
bool shouldResumeSharingAtStartup(bool previousCoreRan, bool resumeEnabled);
```

It returns true only when both inputs are true.

Replace the decision in `MainWindow::open()` with:

```cpp
if (startup::shouldResumeSharingAtStartup(
        Settings::value(Settings::Gui::AutoStartCore).toBool(),
        Settings::value(Settings::Gui::ResumeSharingAtStartup).toBool())) {
  startCore();
}
```

This keeps every mode-specific validation and startup action in the existing
`startCore()`. It does not set `CoreMode`, `RemoteHost`, recent hosts, tunnel
settings, interface, port, or server configuration.

Missing `ResumeSharingAtStartup` on an existing installation reads the
default true. That preserves the old app-open behavior until the user disables
the new option.

## Errors and messages

Platform errors must be visible and actionable. Messages are produced from the
platform adapter and may include:

- native API error text;
- the exact destination file or registry value when relevant;
- a short reason that a development build cannot register;
- a macOS approval instruction.

Never log secrets. Never use a broad catch that hides failure. The message
state is explicit in `StartupRegistrationStatus`.

Use English source strings through Qt translation and add Korean translations.
Strings use noun or command style. No em dash is used.

## TDD and verification

### RED phase

1. Add a Settings test that expects `ResumeSharingAtStartup` to be a known
   key, default true when missing, and round-trip false/true.
2. Add startup policy tests for all four combinations of previous-ran and
   resume-enabled.
3. Add `SettingsPagesTests` cases for:
   - the Startup card and both controls;
   - default-on resume switch and normal binder writes;
   - actual status read on construction and each page show;
   - successful enable and disable;
   - failure rollback and one warning;
   - `RequiresApproval` retaining the on state and offering system settings;
   - unsupported state disabling the login control.
4. Add startup artifact/adapter tests for:
   - exact LaunchAgent label, path, RunAtLoad, session type, and one
     `ProgramArguments` executable;
   - atomic LaunchAgent create/update/delete under temporary directories;
   - exact Windows Run value name and safely quoted command;
   - exact XDG config fallback and `Exec` quoting;
   - atomic Linux desktop create/update/delete under temporary directories;
   - malformed, stale, and current registration status.

These tests must fail to compile or assert before implementation. No test may
construct a production registration factory that can touch a real login item.

### GREEN phase

1. Implement the pure policy and default-true setting.
2. Implement status formatting, artifact builders, atomic filesystem helpers,
   and platform adapters.
3. Implement the Startup card with the injected fake and rollback flow.
4. Run focused startup, settings, and policy tests.
5. Add source and Korean translations and update `docs/Configuration.md`.
6. Build the Release Qt 6.12 configuration with warnings as errors.
7. Run safe CTest, excluding only `OSXClipboardTests` and `OSXKeyStateTests`
   if the established headless Mac gate requires it.
8. Review the complete diff and source status.
9. Commit spec/plan and implementation with the required Co-authored-by trailer.

## File map

Expected production files:

| File | Responsibility |
|---|---|
| `src/lib/common/Settings.h` | new default-true setting declaration |
| `src/lib/gui/startup/StartupRegistration.h/.cpp` | status, interface, factory, policy |
| `src/lib/gui/startup/MacStartupRegistration.mm` | `SMAppService` and LaunchAgent adapter |
| `src/lib/gui/startup/WindowsStartupRegistration.cpp` | HKCU Run adapter |
| `src/lib/gui/startup/LinuxStartupRegistration.cpp` | XDG desktop adapter |
| `src/lib/gui/startup/StartupRegistrationArtifacts.cpp/.h` | pure paths, quoting, plist/desktop parsing and generation |
| `src/lib/gui/startup/StartupFileStore.cpp/.h` | atomic same-directory writes and deletes |
| `src/lib/gui/settings/StartupCard.h/.cpp` | Startup card and injected warning behavior |
| `src/lib/gui/settings/SettingsPages.*` | page construction and injected registration |
| `src/lib/gui/settings/SettingEffects.cpp` | Live effect |
| `src/lib/gui/MainWindow.cpp` | gated resume of existing `startCore()` |
| `src/lib/gui/CMakeLists.txt` | platform source and ServiceManagement linkage |
| `docs/Configuration.md` | startup setting behavior |
| `translations/deskflow_ko.ts` | Korean source translations |

Expected focused tests:

- `src/unittests/common/SettingsTests.*`;
- `src/unittests/gui/settings/StartupRegistrationTests.*`;
- `src/unittests/gui/settings/StartupPolicyTests.*`;
- `src/unittests/gui/settings/SettingsPagesTests.*`.

The final implementation may combine small helper files when that improves
clarity, but it must preserve these boundaries and test coverage.

## Safety and acceptance

The implementation is complete only when:

- all RED cases were observed before the matching implementation;
- the two switches appear in General under Startup;
- existing installs with no new key preserve old open-time resume behavior;
- login enable/disable is per-user and idempotent;
- failures restore the switch, report the reason, and never report false
  success;
- macOS approval remains visible and can open Login Items settings;
- Server and Client still resume exclusively through existing `startCore()`;
- no test mutates a real login item;
- the live Deskflow login configuration is unchanged during this assignment;
- focused tests, Release Werror build, and safe CTest pass;
- the branch and final source commit are clean;
- no push, tag, release, or install occurs.
