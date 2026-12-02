# Deskflow Startup Options Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add per-user login startup registration and a default-on option that resumes the previously running Server or Client mode through the existing startup path.

**Architecture:** A `StartupRegistration` interface owns structured native state and is injected into a General settings `Startup` card. Pure artifact builders and a temporary-file registration backend make macOS LaunchAgent, XDG desktop, and Windows command semantics testable without touching the host login configuration. `MainWindow::open()` calls one pure policy before the unchanged `startCore()` path.

**Tech Stack:** C++20, Qt 6.12 Core/Widgets/Test, Objective-C++ `SMAppService`, QSettings native registry access, QSaveFile, QXmlStreamReader/Writer, CMake/Ninja, CTest, clang-format.

---

## Working rules

- Work only on `subeomlee-microsoft-startup-login-resume` from
  `6755739860769c57861d2ac964dff03d340056d4`.
- Use the existing Release Qt 6.12 build at
  `/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.32-build`.
  Its source directory is this worktree, its build type is Release, its
  architecture is arm64, and its compile commands include `-Werror`.
- In command examples, use:

```bash
ROOT=/Users/subeomlee/.copilot/repos/deskflow/.worktrees/subeomlee-microsoft-scaling-parakeet
B=/Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/release-v2.0.32-build
cd "$ROOT"
```

- RED commands are expected to fail. Record the exact missing declaration,
  missing control, or incorrect state assertion, then implement the smallest
  matching production change.
- No test calls `createStartupRegistration()` unless it is explicitly testing a
  temporary-path file backend. Production platform selection is constructed
  only by `MainWindow`.
- Do not run `launchctl`, `reg`, `sc`, `osascript`, or a shell from tests.
- Do not push, tag, release, install, or enable a real login item.
- Build-generated translation drift is retained only in `deskflow_ko.ts`.
  Restore every other `.ts` file before a commit.

## File map

Create:

- `src/lib/gui/startup/StartupRegistration.h`
- `src/lib/gui/startup/StartupRegistration.cpp`
- `src/lib/gui/startup/StartupRegistrationArtifacts.h`
- `src/lib/gui/startup/StartupRegistrationArtifacts.cpp`
- `src/lib/gui/startup/FileStartupRegistration.h`
- `src/lib/gui/startup/FileStartupRegistration.cpp`
- `src/lib/gui/startup/MacStartupRegistration.mm`
- `src/lib/gui/startup/WindowsStartupRegistration.cpp`
- `src/lib/gui/startup/LinuxStartupRegistration.cpp`
- `src/lib/gui/settings/StartupCard.h`
- `src/lib/gui/settings/StartupCard.cpp`
- `src/unittests/gui/settings/StartupPolicyTests.h`
- `src/unittests/gui/settings/StartupPolicyTests.cpp`
- `src/unittests/gui/settings/StartupRegistrationTests.h`
- `src/unittests/gui/settings/StartupRegistrationTests.cpp`

Modify:

- `src/lib/common/Settings.h`
- `src/lib/gui/MainWindow.cpp`
- `src/lib/gui/CMakeLists.txt`
- `src/lib/gui/settings/SettingEffects.cpp`
- `src/lib/gui/settings/SettingsPages.h`
- `src/lib/gui/settings/SettingsPages.cpp`
- `src/unittests/common/SettingsTests.h`
- `src/unittests/common/SettingsTests.cpp`
- `src/unittests/gui/settings/CMakeLists.txt`
- `src/unittests/gui/settings/SettingsPagesTests.h`
- `src/unittests/gui/settings/SettingsPagesTests.cpp`
- `docs/Configuration.md`
- `translations/deskflow_ko.ts`

## Public types kept consistent across tasks

All startup code uses the namespace
`deskflow::gui::startup`. These declarations are final for the plan:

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
bool shouldResumeSharingAtStartup(bool previousCoreRan, bool resumeEnabled);
```

The Startup page receives:

```cpp
struct StartupCardDependencies
{
  std::shared_ptr<deskflow::gui::startup::StartupRegistration> registration;
  std::function<bool(const deskflow::gui::startup::StartupRegistrationStatus &)> warning;
};
```

The warning callback returns true only for a test or production approval
prompt in which the user selected the Open Settings action.

---

### Task 0: Commit this plan

**Files:**
- Modify: `docs/superpowers/plans/2026-12-02-startup-login-resume.md`

- [ ] **Step 1: Check the plan for placeholders and formatting**

Run:

```bash
cd "$ROOT"
rg -n 'T[B]D|T[O]DO|F[I]XME|f[i]ll in|implement l[a]ter|appropriate error h[a]ndling' \
  docs/superpowers/plans/2026-12-02-startup-login-resume.md
rg -n -P '\x{2014}' docs/superpowers/plans/2026-12-02-startup-login-resume.md
git diff --check
```

Expected: no matches and no whitespace errors.

- [ ] **Step 2: Commit the plan without generated translation changes**

```bash
git add docs/superpowers/plans/2026-12-02-startup-login-resume.md
git commit -m "docs: plan Deskflow startup options" \
  -m "Break startup registration, resume policy, UI rollback, and validation into TDD tasks." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
git status --short --branch
```

Expected: only the feature branch is ahead of `fork/master`; the worktree is
clean.

---

### Task 1: RED for the default-on resume setting and startup policy

**Files:**
- Modify: `src/unittests/common/SettingsTests.h`
- Modify: `src/unittests/common/SettingsTests.cpp`
- Create: `src/unittests/gui/settings/StartupPolicyTests.h`
- Create: `src/unittests/gui/settings/StartupPolicyTests.cpp`
- Modify: `src/unittests/gui/settings/CMakeLists.txt`

- [ ] **Step 1: Declare the Settings test**

Add this private slot in `SettingsTests.h` after the appearance test:

```cpp
void resumeSharingAtStartup_isOnByDefaultAndRoundTrips();
```

- [ ] **Step 2: Write the failing Settings test**

Add to `SettingsTests.cpp`:

```cpp
void SettingsTests::resumeSharingAtStartup_isOnByDefaultAndRoundTrips()
{
  const auto key = Settings::Gui::ResumeSharingAtStartup;
  QCOMPARE(key, QStringLiteral("gui/resumeSharingAtStartup"));
  QVERIFY(Settings::validKeys().contains(key));

  Settings::setValue(key);
  QCOMPARE(Settings::defaultValue(key), QVariant(true));
  QCOMPARE(Settings::value(key), QVariant(true));

  Settings::setValue(key, false);
  QCOMPARE(Settings::value(key), QVariant(false));
  Settings::setValue(key, true);
  QCOMPARE(Settings::value(key), QVariant(true));
  Settings::setValue(key);
  QCOMPARE(Settings::value(key), QVariant(true));
}
```

- [ ] **Step 3: Write the pure policy test before its implementation**

Create `StartupPolicyTests.h` with this private slot list:

```cpp
#include <QTest>

class StartupPolicyTests : public QObject
{
  Q_OBJECT
private Q_SLOTS:
  void policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled_data();
  void policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled();
  void policy_doesNotWriteModeOrClientConfiguration();
};
```

Create `StartupPolicyTests.cpp`:

```cpp
#include "StartupPolicyTests.h"

#include "common/Settings.h"
#include "gui/startup/StartupRegistration.h"

#include <QTemporaryDir>

using deskflow::gui::startup::shouldResumeSharingAtStartup;

void StartupPolicyTests::policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled_data()
{
  QTest::addColumn<bool>("previousCoreRan");
  QTest::addColumn<bool>("resumeEnabled");
  QTest::addColumn<bool>("expected");

  QTest::newRow("both off") << false << false << false;
  QTest::newRow("resume off") << true << false << false;
  QTest::newRow("no previous run") << false << true << false;
  QTest::newRow("both on") << true << true << true;
}

void StartupPolicyTests::policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled()
{
  QFETCH(bool, previousCoreRan);
  QFETCH(bool, resumeEnabled);
  QFETCH(bool, expected);
  QCOMPARE(shouldResumeSharingAtStartup(previousCoreRan, resumeEnabled), expected);
}

void StartupPolicyTests::policy_doesNotWriteModeOrClientConfiguration()
{
  QTemporaryDir dir;
  QVERIFY(dir.isValid());
  Settings::setSettingsFile(dir.filePath(QStringLiteral("Deskflow.conf")));
  Settings::setStateFile(dir.filePath(QStringLiteral("Deskflow.state")));

  Settings::setValue(Settings::Client::RemoteHost, QStringLiteral("server.example.test"));
  for (const auto mode : {Settings::CoreMode::Server, Settings::CoreMode::Client}) {
    Settings::setValue(Settings::Core::CoreMode, mode);
    QVERIFY(shouldResumeSharingAtStartup(true, true));
    QCOMPARE(
        Settings::value(Settings::Core::CoreMode).value<Settings::CoreMode>(),
        mode
    );
    QCOMPARE(
        Settings::textValue(Settings::Client::RemoteHost),
        QStringLiteral("server.example.test")
    );
  }
}

QTEST_MAIN(StartupPolicyTests)
```

Add the target:

```cmake
create_test(
  NAME StartupPolicyTests
  DEPENDS gui
  LIBS server ${gui_server_libs}
  SOURCE StartupPolicyTests.cpp
  WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
)
target_include_directories(StartupPolicyTests PRIVATE "${CMAKE_SOURCE_DIR}/src/lib/gui")
```

- [ ] **Step 4: Run the RED targets**

Run:

```bash
mkdir -p /Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/startup-red
set -o pipefail
cmake --build "$B" --target SettingsTests StartupPolicyTests --parallel 4 \
  2>&1 | tee \
  /Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/startup-red/settings-policy.log
test ${PIPESTATUS[0]} -ne 0
```

Expected: fail because
`Settings::Gui::ResumeSharingAtStartup` and
`gui/startup/StartupRegistration.h` do not exist.

- [ ] **Step 5: Preserve the RED evidence**

Save only the useful tail outside the repository:

```bash
rg -n 'ResumeSharingAtStartup|StartupRegistration.h|error:' \
  /Users/subeomlee/.copilot/session-state/2d642c69-799f-4b94-8684-812747f7510e/files/startup-red/settings-policy.log
```

The log must contain the missing key and missing header errors. Do not change
the failing source merely to hide the RED result.

---

### Task 2: Implement the setting and resume policy

**Files:**
- Modify: `src/lib/common/Settings.h`
- Create: `src/lib/gui/startup/StartupRegistration.h`
- Create: `src/lib/gui/startup/StartupRegistration.cpp`
- Modify: `src/lib/gui/CMakeLists.txt`
- Modify: `src/lib/gui/settings/SettingEffects.cpp`
- Modify: `src/lib/gui/MainWindow.cpp`

- [ ] **Step 1: Add the default-on setting**

In `Settings::Gui` add:

```cpp
inline static const auto ResumeSharingAtStartup =
    QStringLiteral("gui/resumeSharingAtStartup");
```

Add `Gui::ResumeSharingAtStartup` to `m_validKeys` and to
`m_defaultTrueValues`. Do not add it to `m_defaultFalseValues`.

- [ ] **Step 2: Add the stable public startup declarations**

Create `StartupRegistration.h` with the public types from the plan, plus:

```cpp
#pragma once

#include <QString>

#include <memory>

namespace deskflow::gui::startup {
// enum, struct, class, factory, and policy declared exactly as in "Public types"
} // namespace deskflow::gui::startup
```

The header must not include any platform API header.

- [ ] **Step 3: Implement status helpers and the pure policy**

Create `StartupRegistration.cpp`:

```cpp
#include "StartupRegistration.h"

namespace deskflow::gui::startup {

bool StartupRegistrationStatus::enabledForUi() const
{
  return state == StartupRegistrationState::Enabled ||
         state == StartupRegistrationState::RequiresApproval;
}

bool StartupRegistrationStatus::successful() const
{
  return state == StartupRegistrationState::Enabled ||
         state == StartupRegistrationState::Disabled ||
         state == StartupRegistrationState::RequiresApproval;
}

bool shouldResumeSharingAtStartup(bool previousCoreRan, bool resumeEnabled)
{
  return previousCoreRan && resumeEnabled;
}

} // namespace deskflow::gui::startup
```

- [ ] **Step 4: Add the source files to `gui`**

Add:

```cmake
startup/StartupRegistration.cpp
startup/StartupRegistration.h
```

to the `gui` static library list.

- [ ] **Step 5: Mark the setting Live**

In `SettingEffects.cpp`, next to `AutoUpdateCheck`:

```cpp
live(S::Gui::ResumeSharingAtStartup);
```

- [ ] **Step 6: Gate the existing startup call**

In `MainWindow.cpp`, include `gui/startup/StartupRegistration.h` and replace:

```cpp
if (Settings::value(Settings::Gui::AutoStartCore).toBool()) {
  startCore();
}
```

with:

```cpp
if (deskflow::gui::startup::shouldResumeSharingAtStartup(
        Settings::value(Settings::Gui::AutoStartCore).toBool(),
        Settings::value(Settings::Gui::ResumeSharingAtStartup).toBool()
    )) {
  startCore();
}
```

Do not write `CoreMode`, RemoteHost, recent hosts, or server settings.

- [ ] **Step 7: Run focused GREEN tests**

Run:

```bash
cmake --build "$B" --target SettingsTests StartupPolicyTests --parallel 4
QT_QPA_PLATFORM=offscreen "$B/src/unittests/common/SettingsTests"
QT_QPA_PLATFORM=offscreen "$B/src/unittests/gui/settings/StartupPolicyTests"
```

Expected: all test cases pass, including the four-row policy truth table.

- [ ] **Step 8: Commit the resume policy**

```bash
git add \
  src/lib/common/Settings.h \
  src/lib/gui/startup/StartupRegistration.h \
  src/lib/gui/startup/StartupRegistration.cpp \
  src/lib/gui/CMakeLists.txt \
  src/lib/gui/settings/SettingEffects.cpp \
  src/lib/gui/MainWindow.cpp \
  src/unittests/common/SettingsTests.h \
  src/unittests/common/SettingsTests.cpp \
  src/unittests/gui/settings/StartupPolicyTests.h \
  src/unittests/gui/settings/StartupPolicyTests.cpp \
  src/unittests/gui/settings/CMakeLists.txt
git diff --cached --check
git commit -m "feat(startup): gate sharing mode resume" \
  -m "Add a default-on resume setting and a pure policy around the existing core startup path." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

Expected: clean feature worktree.

---

### Task 3: RED for registration formats and atomic files

**Files:**
- Create: `src/unittests/gui/settings/StartupRegistrationTests.h`
- Create: `src/unittests/gui/settings/StartupRegistrationTests.cpp`
- Modify: `src/unittests/gui/settings/CMakeLists.txt`

- [ ] **Step 1: Declare the test slots**

Create `StartupRegistrationTests.h`:

```cpp
#include <QTest>

class StartupRegistrationTests : public QObject
{
  Q_OBJECT
private Q_SLOTS:
  void status_helpersPresentApprovalAsEnabled();
  void macPathsAndPlistUseTheExactApplication();
  void linuxPathsRespectOnlyAbsoluteXdgConfigHome();
  void desktopExecQuotesOneSafeArgument();
  void windowsRunCommandQuotesOneSafeArgument();
  void fileRegistrationCreatesUpdatesAndDeletesLaunchAgent();
  void fileRegistrationCreatesUpdatesAndDeletesLinuxDesktop();
  void fileRegistrationTreatsMalformedOrStaleFilesAsDisabled_data();
  void fileRegistrationTreatsMalformedOrStaleFilesAsDisabled();
};
```

- [ ] **Step 2: Write artifact and state tests**

Include:

```cpp
#include "StartupRegistrationTests.h"

#include "gui/startup/FileStartupRegistration.h"
#include "gui/startup/StartupRegistration.h"
#include "gui/startup/StartupRegistrationArtifacts.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
```

Declare the enum for QTest data columns:

```cpp
Q_DECLARE_METATYPE(deskflow::gui::startup::FileStartupKind)
```

Use these exact expectations:

```cpp
void StartupRegistrationTests::status_helpersPresentApprovalAsEnabled()
{
  using State = StartupRegistrationState;
  QCOMPARE(StartupRegistrationStatus{State::Enabled, {}}.enabledForUi(), true);
  QCOMPARE(StartupRegistrationStatus{State::RequiresApproval, {}}.enabledForUi(), true);
  QCOMPARE(StartupRegistrationStatus{State::Disabled, {}}.enabledForUi(), false);
  QCOMPARE(StartupRegistrationStatus{State::RequiresApproval, {}}.successful(), true);
  QCOMPARE(StartupRegistrationStatus{State::Failed, {}}.successful(), false);
}

void StartupRegistrationTests::macPathsAndPlistUseTheExactApplication()
{
  const auto home = QStringLiteral("/Users/example");
  const auto executable =
      QStringLiteral("/Applications/Deskflow 2/Deskflow.app/Contents/MacOS/Deskflow");
  QCOMPARE(
      macLaunchAgentPath(home),
      QStringLiteral(
          "/Users/example/Library/LaunchAgents/org.deskflow.deskflow.plist"
      )
  );
  const auto plist = makeMacLaunchAgentPlist(executable);
  QVERIFY(macLaunchAgentPlistMatches(plist, executable));
  QVERIFY(!macLaunchAgentPlistMatches(plist, executable + QStringLiteral(".old")));
  QVERIFY(plist.contains("<key>RunAtLoad</key>"));
  QVERIFY(plist.contains("<true/>"));
  QVERIFY(plist.contains("<string>Aqua</string>"));
}

void StartupRegistrationTests::linuxPathsRespectOnlyAbsoluteXdgConfigHome()
{
  const auto home = QStringLiteral("/home/example");
  QCOMPARE(
      linuxAutostartPath(home, QStringLiteral("/custom/config")),
      QStringLiteral("/custom/config/autostart/org.deskflow.deskflow.desktop")
  );
  QCOMPARE(
      linuxAutostartPath(home, QStringLiteral("relative/config")),
      QStringLiteral("/home/example/.config/autostart/org.deskflow.deskflow.desktop")
  );
}

void StartupRegistrationTests::desktopExecQuotesOneSafeArgument()
{
  const auto executable = QStringLiteral("/opt/Deskflow $2/Deskflow\"bin");
  const auto command = desktopExecCommand(executable);
  QVERIFY(command.has_value());
  QCOMPARE(
      *command,
      QStringLiteral("\"/opt/Deskflow \\$2/Deskflow\\\"bin\"")
  );
  const auto desktop = makeLinuxAutostartDesktop(executable);
  QVERIFY(linuxAutostartDesktopMatches(desktop, executable));
  QVERIFY(!desktopExecCommand(QStringLiteral("bad\npath")).has_value());
}

void StartupRegistrationTests::windowsRunCommandQuotesOneSafeArgument()
{
  const auto executable =
      QStringLiteral(R"(C:\Program Files\Deskflow\Deskflow.exe)");
  const auto command = windowsRunCommand(executable);
  QVERIFY(command.has_value());
  QCOMPARE(
      *command,
      QStringLiteral(R"("C:\Program Files\Deskflow\Deskflow.exe")")
  );
  QVERIFY(!windowsRunCommand(QStringLiteral("Deskflow\"other.exe")).has_value());
  QVERIFY(!windowsRunCommand(QStringLiteral("bad\npath")).has_value());
  QCOMPARE(windowsRunValueName(), QStringLiteral("Deskflow"));
  QCOMPARE(
      windowsRunKeyPath(),
      QStringLiteral(
          R"(HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run)"
      )
  );
}
```

- [ ] **Step 3: Write temporary-file registration tests**

Use helper code:

```cpp
QByteArray readFile(const QString &path)
{
  QFile file(path);
  if (!file.open(QIODevice::ReadOnly))
    return {};
  return file.readAll();
}
```

For both file kinds, use:

```cpp
QTemporaryDir dir;
auto registration = createFileStartupRegistration(
    FileStartupKind::LaunchAgent, dir.path(), {}, executable
);
QCOMPARE(registration->status().state, StartupRegistrationState::Disabled);
QCOMPARE(registration->setEnabled(true).state, StartupRegistrationState::Enabled);
QVERIFY(registration->setEnabled(true).successful());
QVERIFY(QFileInfo::exists(registration->path()));
QVERIFY(registration->fileMatchesCurrentExecutable());
QCOMPARE(registration->setEnabled(false).state, StartupRegistrationState::Disabled);
QVERIFY(!QFileInfo::exists(registration->path()));
QVERIFY(registration->setEnabled(false).successful());
```

For XDG, use `FileStartupKind::LinuxDesktop` and a custom
`xdgConfigHome = dir.filePath("xdg")`.

Test stale and malformed status with the same data rows:

```cpp
void StartupRegistrationTests::fileRegistrationTreatsMalformedOrStaleFilesAsDisabled_data()
{
  QTest::addColumn<FileStartupKind>("kind");
  QTest::addColumn<QByteArray>("contents");
  QTest::newRow("malformed LaunchAgent")
      << FileStartupKind::LaunchAgent << QByteArray("<plist>");
  QTest::newRow("stale LaunchAgent")
      << FileStartupKind::LaunchAgent
      << makeMacLaunchAgentPlist(QStringLiteral("/old/Deskflow"));
  QTest::newRow("malformed desktop")
      << FileStartupKind::LinuxDesktop << QByteArray("[Desktop Entry\n");
  QTest::newRow("stale desktop")
      << FileStartupKind::LinuxDesktop
      << makeLinuxAutostartDesktop(QStringLiteral("/old/Deskflow"));
}
```

In the test, write the bytes to the registration's `path()`, assert `Disabled`,
enable, and assert the rewritten file matches the current executable.
Finish the file with:

```cpp
QTEST_MAIN(StartupRegistrationTests)
```

- [ ] **Step 4: Register the CTest target**

```cmake
create_test(
  NAME StartupRegistrationTests
  DEPENDS gui
  LIBS server ${gui_server_libs}
  SOURCE StartupRegistrationTests.cpp
  WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
)
target_include_directories(
  StartupRegistrationTests PRIVATE "${CMAKE_SOURCE_DIR}/src/lib/gui"
)
```

- [ ] **Step 5: Run RED**

```bash
cmake --build "$B" --target StartupRegistrationTests --parallel 4
```

Expected: fail on the missing artifact and file-registration headers.

---

### Task 4: Implement pure registration formats and atomic file registration

**Files:**
- Create: `src/lib/gui/startup/StartupRegistrationArtifacts.h`
- Create: `src/lib/gui/startup/StartupRegistrationArtifacts.cpp`
- Create: `src/lib/gui/startup/FileStartupRegistration.h`
- Create: `src/lib/gui/startup/FileStartupRegistration.cpp`
- Modify: `src/lib/gui/CMakeLists.txt`

- [ ] **Step 1: Implement pure artifact declarations**

Create `StartupRegistrationArtifacts.h` with:

```cpp
enum class FileStartupKind
{
  LaunchAgent,
  LinuxDesktop
};

QString macLaunchAgentPath(const QString &home);
QString linuxAutostartPath(const QString &home, const QString &xdgConfigHome);
QString windowsRunValueName();
QString windowsRunKeyPath();

std::optional<QString> desktopExecCommand(const QString &executable);
std::optional<QString> windowsRunCommand(const QString &executable);

QByteArray makeMacLaunchAgentPlist(const QString &executable);
QByteArray makeLinuxAutostartDesktop(const QString &executable);

bool macLaunchAgentPlistMatches(
    const QByteArray &contents, const QString &executable
);
bool linuxAutostartDesktopMatches(
    const QByteArray &contents, const QString &executable
);
```

- [ ] **Step 2: Implement safe quoting**

Reject NUL, carriage return, and newline in both helpers. Also reject a
double quote in `windowsRunCommand`.

```cpp
std::optional<QString> desktopExecCommand(const QString &executable)
{
  if (executable.isEmpty() || executable.contains(QChar(0)) ||
      executable.contains(QLatin1Char('\r')) ||
      executable.contains(QLatin1Char('\n')))
    return std::nullopt;
  auto escaped = executable;
  escaped.replace(QStringLiteral("\\"), QStringLiteral("\\\\"));
  escaped.replace(QStringLiteral("\""), QStringLiteral("\\\""));
  escaped.replace(QStringLiteral("$"), QStringLiteral("\\$"));
  escaped.replace(QStringLiteral("`"), QStringLiteral("\\`"));
  return QStringLiteral("\"%1\"").arg(escaped);
}
```

The Windows helper returns
`QStringLiteral("\"%1\"").arg(executable)` only for a clean, nonempty path.

- [ ] **Step 3: Generate and parse the LaunchAgent plist**

Use `QXmlStreamWriter` to write a deterministic plist with one
`ProgramArguments` string. Match it with `QXmlStreamReader`. The parser must
require:

- `Label == org.deskflow.deskflow`;
- `ProgramArguments.size() == 1`;
- the one argument equals `executable`;
- `RunAtLoad == true`;
- `LimitLoadToSessionType == Aqua`.

No DTD network fetch is performed by this reader; it only parses the in-memory
byte array.

- [ ] **Step 4: Generate and parse the desktop file**

Write:

```ini
[Desktop Entry]
Type=Application
Version=1.0
Name=Deskflow
Exec=<quoted executable>
Terminal=false
X-GNOME-Autostart-enabled=true
```

The match parser accepts only `[Desktop Entry]`, exact `Type`, exact `Name`,
exact generated `Exec`, `Terminal=false`, and
`X-GNOME-Autostart-enabled=true`. Unknown additional keys do not invalidate a
file.

- [ ] **Step 5: Implement `FileStartupRegistration`**

Create `FileStartupRegistration.h`:

```cpp
class FileStartupRegistration final : public StartupRegistration
{
public:
  FileStartupRegistration(
      FileStartupKind kind,
      QString home,
      QString xdgConfigHome,
      QString executable
  );

  StartupRegistrationStatus status() const override;
  StartupRegistrationStatus setEnabled(bool enabled) override;
  bool openSystemSettings() override;

  QString path() const;
  bool fileMatchesCurrentExecutable() const;

private:
  QByteArray expectedContents() const;
  bool contentsMatch(const QByteArray &contents) const;
  StartupRegistrationStatus writeRegistration() const;
  FileStartupKind m_kind;
  QString m_home;
  QString m_xdgConfigHome;
  QString m_executable;
};

std::shared_ptr<FileStartupRegistration> createFileStartupRegistration(
    FileStartupKind kind,
    QString home,
    QString xdgConfigHome,
    QString executable
);
```

`status()` is:

1. `Disabled` if the file does not exist;
2. `Failed` if the file cannot be opened or the generated artifact is invalid;
3. `Enabled` if `contentsMatch` is true;
4. `Disabled` for malformed or stale content.

`setEnabled(true)` creates the parent directory, writes with `QSaveFile` in the
same directory, and calls `commit()`. `setEnabled(false)` is a successful
`Disabled` result when the file is already absent. On write/remove failure,
return `Failed` with `QFileDevice::errorString()` or the commit error.

- [ ] **Step 6: Add common registration sources to CMake**

Add:

```cmake
startup/StartupRegistrationArtifacts.cpp
startup/StartupRegistrationArtifacts.h
startup/FileStartupRegistration.cpp
startup/FileStartupRegistration.h
```

to `gui`.

- [ ] **Step 7: Run registration GREEN tests**

```bash
cmake --build "$B" --target StartupRegistrationTests --parallel 4
QT_QPA_PLATFORM=offscreen "$B/src/unittests/gui/settings/StartupRegistrationTests"
```

Expected: all status, quoting, LaunchAgent, Linux, and temporary-file cases
pass.

- [ ] **Step 8: Commit common registration behavior**

```bash
git add \
  src/lib/gui/startup/StartupRegistrationArtifacts.h \
  src/lib/gui/startup/StartupRegistrationArtifacts.cpp \
  src/lib/gui/startup/FileStartupRegistration.h \
  src/lib/gui/startup/FileStartupRegistration.cpp \
  src/lib/gui/CMakeLists.txt \
  src/unittests/gui/settings/StartupRegistrationTests.h \
  src/unittests/gui/settings/StartupRegistrationTests.cpp \
  src/unittests/gui/settings/CMakeLists.txt
git diff --cached --check
git commit -m "feat(startup): add login registration formats" \
  -m "Add tested LaunchAgent, XDG desktop, and Windows command artifacts with atomic per-user file storage." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

---

### Task 5: Implement native platform registration adapters

**Files:**
- Create: `src/lib/gui/startup/MacStartupRegistration.mm`
- Create: `src/lib/gui/startup/WindowsStartupRegistration.cpp`
- Create: `src/lib/gui/startup/LinuxStartupRegistration.cpp`
- Modify: `src/lib/gui/CMakeLists.txt`

- [ ] **Step 1: Implement macOS `SMAppService` adapter**

In `MacStartupRegistration.mm`, guard the optional API header and import the
base framework:

```objc
#import <ServiceManagement/ServiceManagement.h>
#if __has_include(<ServiceManagement/SMAppService.h>)
#import <ServiceManagement/SMAppService.h>
#define DESKFLOW_HAS_SM_APP_SERVICE 1
#endif
```

Inside one anonymous-namespace adapter, use:

```objc
SMAppService *service = [SMAppService mainAppService];
SMAppServiceStatus native = service.status;
```

Map the four status values:

```cpp
NotRegistered -> Disabled
Enabled       -> Enabled
RequiresApproval -> RequiresApproval
NotFound      -> Unsupported
```

Implement set:

```objc
NSError *error = nil;
BOOL ok = enabled
              ? [service registerAndReturnError:&error]
              : [service unregisterAndReturnError:&error];
if (!ok) {
  return StartupRegistrationStatus{
      StartupRegistrationState::Failed,
      QCoreApplication::translate(
          "StartupRegistration",
          "Deskflow could not change its login item: %1"
      ).arg(error.localizedDescription.UTF8String
                 ? QString::fromNSString(error.localizedDescription)
                 : QStringLiteral("unknown macOS error"))
  };
}
return macStatus(service.status);
```

Do not report `Enabled` for `RequiresApproval`. Wrap native calls in
`@try/@catch (NSException *)` and turn the exception reason into `Failed`.

- [ ] **Step 2: Implement macOS 12 fallback selection**

In `createStartupRegistration()` for Apple:

```cpp
#if DESKFLOW_HAS_SM_APP_SERVICE
if (@available(macOS 13.0, *))
  return std::make_shared<MacStartupRegistration>();
#endif
return createFileStartupRegistration(
    FileStartupKind::LaunchAgent,
    QDir::homePath(),
    {},
    QCoreApplication::applicationFilePath()
);
```

`MacStartupRegistration::openSystemSettings()` calls
`[SMAppService openSystemSettingsLoginItems]` only under the availability
guard and returns true. A failure before native registration remains
`Failed` or `Unsupported`.

- [ ] **Step 3: Implement Windows HKCU registration**

In `WindowsStartupRegistration.cpp`, add a backend that:

1. obtains
   `std::optional<QString> command = windowsRunCommand(QCoreApplication::applicationFilePath())`;
2. opens
   `QSettings(windowsRunKeyPath(), QSettings::NativeFormat)`;
3. treats a missing value as `Disabled`;
4. compares exactly with `*command`;
5. calls `setValue()` or `remove()` once;
6. calls `sync()` and returns `Failed` on `QSettings::AccessError` or
   `QSettings::FormatError`;
7. returns false from `openSystemSettings()`.

`setEnabled(true)` returns `Failed` without touching the registry if the path
cannot be safely quoted.

- [ ] **Step 4: Implement Linux XDG registration**

In `LinuxStartupRegistration.cpp`, define:

```cpp
std::shared_ptr<StartupRegistration> createStartupRegistration()
{
  return createFileStartupRegistration(
      FileStartupKind::LinuxDesktop,
      QDir::homePath(),
      qEnvironmentVariable("XDG_CONFIG_HOME"),
      QCoreApplication::applicationFilePath()
  );
}
```

- [ ] **Step 5: Link only the selected platform source and framework**

In `src/lib/gui/CMakeLists.txt`, add before or after the existing Apple
source block:

```cmake
if(APPLE)
  target_sources(gui PRIVATE startup/MacStartupRegistration.mm)
  find_library(lib_ServiceManagement ServiceManagement REQUIRED)
  target_link_libraries(gui PUBLIC ${lib_ServiceManagement})
elseif(WIN32)
  target_sources(gui PRIVATE startup/WindowsStartupRegistration.cpp)
elseif(UNIX)
  target_sources(gui PRIVATE startup/LinuxStartupRegistration.cpp)
endif()
```

Verify that no `createStartupRegistration` definition exists in common
`StartupRegistration.cpp`.

- [ ] **Step 6: Build the native and pure tests**

Run:

```bash
cmake --build "$B" --target StartupRegistrationTests gui --parallel 4
QT_QPA_PLATFORM=offscreen "$B/src/unittests/gui/settings/StartupRegistrationTests"
```

Expected: macOS Objective-C++ compiles with the SDK's availability checks, the
pure tests remain green, and no native login item is queried or changed by the
test executable.

- [ ] **Step 7: Commit native adapters**

```bash
git add \
  src/lib/gui/startup/MacStartupRegistration.mm \
  src/lib/gui/startup/WindowsStartupRegistration.cpp \
  src/lib/gui/startup/LinuxStartupRegistration.cpp \
  src/lib/gui/CMakeLists.txt
git diff --cached --check
git commit -m "feat(startup): add platform login registration" \
  -m "Use SMAppService, HKCU Run, and XDG autostart with a macOS 12 LaunchAgent fallback." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

---

### Task 6: RED for the General Startup card

**Files:**
- Modify: `src/unittests/gui/settings/SettingsPagesTests.h`
- Modify: `src/unittests/gui/settings/SettingsPagesTests.cpp`

- [ ] **Step 1: Declare focused UI slots**

Add these private slots:

```cpp
void pages_startupCardHasBothChoicesAndResumeDefaultsOn();
void pages_startupCardReadsActualRegistrationOnShowAndAfterChanges();
void pages_startupCardRollsBackFailureAndShowsWarning();
void pages_startupCardKeepsApprovalPendingAndCanOpenSettings();
void pages_startupCardDisablesUnsupportedRegistration();
```

- [ ] **Step 2: Add a fake registration at test scope**

In the anonymous namespace add:

```cpp
class FakeStartupRegistration final : public StartupRegistration
{
public:
  StartupRegistrationStatus current{
      StartupRegistrationState::Disabled, {}
  };
  std::optional<StartupRegistrationStatus> nextResult;
  QList<bool> requests;
  mutable int statusCalls = 0;
  bool systemSettingsOpened = false;

  StartupRegistrationStatus status() const override
  {
    ++statusCalls;
    return current;
  }

  StartupRegistrationStatus setEnabled(bool enabled) override
  {
    requests.append(enabled);
    if (nextResult) {
      const auto result = *nextResult;
      if (result.successful())
        current = result;
      return result;
    }
    current = {
        enabled ? StartupRegistrationState::Enabled
                : StartupRegistrationState::Disabled,
        {}
    };
    return current;
  }

  bool openSystemSettings() override
  {
    systemSettingsOpened = true;
    return true;
  }
};

StartupCardDependencies startupDependencies(
    const std::shared_ptr<FakeStartupRegistration> &registration
)
{
  StartupCardDependencies dependencies;
  dependencies.registration = registration;
  return dependencies;
}
```

Include `gui/settings/StartupCard.h`,
`gui/startup/StartupRegistration.h`, `<optional>`, and `<memory>`.

- [ ] **Step 3: Test card and default setting**

```cpp
void SettingsPagesTests::pages_startupCardHasBothChoicesAndResumeDefaultsOn()
{
  auto fake = std::make_shared<FakeStartupRegistration>();
  SettingsPages pages(nullptr, {}, startupDependencies(fake));
  auto *general = pages.page(SettingsPages::generalId());
  auto *card = general->findChild<SettingCard *>(QStringLiteral("cardStartup"));
  QVERIFY(card);
  QVERIFY(general->cards().contains(card));

  auto *login = must<ToggleSwitch>(pages, "cbStartAtLogin");
  auto *resume = must<ToggleSwitch>(pages, "cbResumeSharingAtStartup");
  QVERIFY(!login->isChecked());
  QVERIFY(resume->isChecked());
  QCOMPARE(Settings::value(Settings::Gui::ResumeSharingAtStartup).toBool(), true);

  resume->setChecked(false);
  QCOMPARE(Settings::value(Settings::Gui::ResumeSharingAtStartup).toBool(), false);
  QVERIFY(pages.binder()->keys().contains(Settings::Gui::ResumeSharingAtStartup));
  QCOMPARE(
      effectOf(Settings::Gui::ResumeSharingAtStartup),
      std::optional<Effect>(Effect::Live)
  );
}
```

Reset the resume setting in `cleanup()`:

```cpp
Settings::setValue(Settings::Gui::ResumeSharingAtStartup);
```

- [ ] **Step 4: Test actual status on show and operation success**

```cpp
void SettingsPagesTests::pages_startupCardReadsActualRegistrationOnShowAndAfterChanges()
{
  auto fake = std::make_shared<FakeStartupRegistration>();
  SettingsPages pages(nullptr, {}, startupDependencies(fake));
  auto *login = must<ToggleSwitch>(pages, "cbStartAtLogin");
  const auto callsAfterBuild = fake->statusCalls;

  fake->current.state = StartupRegistrationState::Enabled;
  pages.page(SettingsPages::generalId())->show();
  QCoreApplication::processEvents();
  QVERIFY(login->isChecked());
  QVERIFY(fake->statusCalls > callsAfterBuild);

  fake->current = {StartupRegistrationState::Enabled, {}};
  login->setChecked(false);
  QCOMPARE(fake->requests.constLast(), false);
  QVERIFY(!login->isChecked());
  login->setChecked(true);
  QCOMPARE(fake->requests.constLast(), true);
  QVERIFY(login->isChecked());
}
```

- [ ] **Step 5: Test failure rollback and warning**

```cpp
void SettingsPagesTests::pages_startupCardRollsBackFailureAndShowsWarning()
{
  auto fake = std::make_shared<FakeStartupRegistration>();
  fake->current = {StartupRegistrationState::Disabled, {}};
  auto dependencies = startupDependencies(fake);
  QString warning;
  dependencies.warning = [&warning](const StartupRegistrationStatus &status) {
    warning = status.message;
    return false;
  };
  SettingsPages pages(nullptr, {}, dependencies);
  auto *login = must<ToggleSwitch>(pages, "cbStartAtLogin");

  fake->nextResult = StartupRegistrationStatus{
      StartupRegistrationState::Failed,
      QStringLiteral("Could not write the login item.")
  };
  login->setChecked(true);

  QVERIFY(!login->isChecked());
  QCOMPARE(warning, QStringLiteral("Could not write the login item."));
}
```

- [ ] **Step 6: Test approval and unsupported states**

Approval:

```cpp
fake->current = {Enabled, {}};
fake->nextResult = {RequiresApproval, "Approve Deskflow in Login Items."};
bool warned = false;
dependencies.warning = [&](const StartupRegistrationStatus &status) {
  QCOMPARE(status.state, RequiresApproval);
  warned = true;
  return true;
};
login->setChecked(true);
QVERIFY(login->isChecked());
QVERIFY(warned);
QVERIFY(fake->systemSettingsOpened);
```

Unsupported:

```cpp
fake->current = {Unsupported, "No login registration is available."};
SettingsPages pages(nullptr, {}, startupDependencies(fake));
QVERIFY(!login->isChecked());
QVERIFY(!login->isEnabled());
```

- [ ] **Step 7: Run RED**

```bash
cmake --build "$B" --target SettingsPagesTests --parallel 4
```

Expected: fail because `StartupCard.h` and
`StartupCardDependencies` do not exist.

---

### Task 7: Implement the Startup card and failure rollback

**Files:**
- Create: `src/lib/gui/settings/StartupCard.h`
- Create: `src/lib/gui/settings/StartupCard.cpp`
- Modify: `src/lib/gui/settings/SettingsPages.h`
- Modify: `src/lib/gui/settings/SettingsPages.cpp`
- Modify: `src/lib/gui/MainWindow.cpp`
- Modify: `src/lib/gui/CMakeLists.txt`

- [ ] **Step 1: Add `StartupCardDependencies` and the card declaration**

Create `StartupCard.h`:

```cpp
struct StartupCardDependencies
{
  std::shared_ptr<deskflow::gui::startup::StartupRegistration> registration;
  std::function<bool(
      const deskflow::gui::startup::StartupRegistrationStatus &
  )> warning;
};

class StartupCard : public QObject
{
  Q_OBJECT
public:
  StartupCard(
      SettingsPage *page,
      SettingsBinder *binder,
      StartupCardDependencies dependencies = {}
  );
private:
  void refresh();
  void changeLoginItem(bool enabled);
  void applyStatus(
      const deskflow::gui::startup::StartupRegistrationStatus &status,
      bool preserveOnFailure = false
  );
  bool showWarning(
      const deskflow::gui::startup::StartupRegistrationStatus &status
  );

  QPointer<SettingsPage> m_page;
  SettingCard *m_card = nullptr;
  SettingRow *m_loginRow = nullptr;
  ToggleSwitch *m_login = nullptr;
  std::shared_ptr<deskflow::gui::startup::StartupRegistration> m_registration;
  std::function<bool(
      const deskflow::gui::startup::StartupRegistrationStatus &
  )> m_warning;
  bool m_busy = false;
  bool m_displayedLoginState = false;
};
```

No registration means the test-safe unsupported adapter. The card never calls
`createStartupRegistration()` when dependencies are empty.

- [ ] **Step 2: Build the two rows**

In `StartupCard.cpp`, add the card before Window:

```cpp
m_card = page->addCard([] {
  return QCoreApplication::translate("StartupCard", "Startup");
});
m_card->setObjectName(QStringLiteral("cardStartup"));

m_loginRow = page->addRow(
    m_card,
    [] {
      return QCoreApplication::translate(
          "StartupCard", "Start Deskflow at login"
      );
    },
    [] {
      return QCoreApplication::translate(
          "StartupCard",
          "Opens Deskflow automatically when you sign in."
      );
    }
);
m_login = new ToggleSwitch;
m_login->setObjectName(QStringLiteral("cbStartAtLogin"));
m_loginRow->addControl(m_login);

auto *resumeRow = page->addRow(
    m_card,
    [] {
      return QCoreApplication::translate(
          "StartupCard",
          "Resume previous Server or Client mode when Deskflow starts"
      );
    },
    [] {
      return QCoreApplication::translate(
          "StartupCard",
          "Uses the last Server or Client mode and its saved settings."
      );
    }
);
auto *resume = new ToggleSwitch;
resume->setObjectName(QStringLiteral("cbResumeSharingAtStartup"));
resumeRow->addControl(resume);
binder->bindSwitch(Settings::Gui::ResumeSharingAtStartup, resume);
```

- [ ] **Step 3: Implement status refresh and rollback**

Connect:

```cpp
connect(m_login, &QAbstractButton::toggled, this, &StartupCard::changeLoginItem);
connect(page, &SettingsPage::shown, this, &StartupCard::refresh);
```

`refresh()` reads status once and calls `applyStatus(status)`. The test-safe
empty adapter returns:

```cpp
{Unsupported, tr("This build does not expose a login item adapter.")}
```

`applyStatus()` always updates the checked widget while signals are blocked and
then copies that checked value into `m_displayedLoginState`.

`changeLoginItem()`:

```cpp
if (m_busy || !m_registration)
  return;
const bool previous = m_displayedLoginState;
m_busy = true;
m_login->setEnabled(false);
const auto operation = m_registration->setEnabled(enabled);
const auto actual = m_registration->status();
if (!operation.successful() || !actual.successful()) {
  {
    QSignalBlocker blocker(m_login);
    m_login->setChecked(previous);
  }
  m_displayedLoginState = previous;
  const auto &failure = operation.successful() ? actual : operation;
  showWarning(failure);
} else {
  applyStatus(actual);
  if (actual.state == RequiresApproval && showWarning(actual) &&
      !m_registration->openSystemSettings()) {
    showWarning({
        Failed,
        QCoreApplication::translate(
            "StartupCard",
            "Login Items settings could not be opened."
        )
    });
  }
}
m_busy = false;
m_login->setEnabled(actual.state != Unsupported);
```

Keep the exact previous state on failure. In the implementation use a captured
`previous` before calling `setEnabled`, not an expression that depends on the
outgoing toggle value.

- [ ] **Step 4: Present localized warnings**

If the injected warning exists, call it and return its Boolean. Otherwise,
build a `QMessageBox` parented to `m_page->window()`. Use warning style. For
`RequiresApproval`, add a button whose English source is
`Open Login Items settings`; the return value is true only when that button
was selected. For `Failed` or `Unsupported`, show only an OK button and
return false.

On the offscreen platform a real box is not constructed by a test because
normal tests either inject a callback or receive the safe unsupported adapter
with the control disabled. Production can show it.

- [ ] **Step 5: Inject the real adapter only from `MainWindow`**

Change the `SettingsPages` constructor to:

```cpp
explicit SettingsPages(
    QObject *parent = nullptr,
    TunnelSettingsDependencies tunnel = {},
    StartupCardDependencies startup = {}
);
```

Store or move `startup` long enough to pass it to `buildGeneral()`.

Construct the Startup card at the start of `buildGeneral()`, before the Window
card.

In `MainWindow::setupControls()`, construct:

```cpp
deskflow::gui::settings::StartupCardDependencies startup;
startup.registration = deskflow::gui::startup::createStartupRegistration();
m_settingsPages =
    new deskflow::gui::settings::SettingsPages(this, {}, std::move(startup));
```

This is the only production location that calls the native factory.

- [ ] **Step 6: Add the card sources to CMake**

Add `settings/StartupCard.cpp` and `.h`.

- [ ] **Step 7: Run UI GREEN tests**

```bash
cmake --build "$B" --target SettingsPagesTests --parallel 4
QT_QPA_PLATFORM=offscreen "$B/src/unittests/gui/settings/SettingsPagesTests"
```

Expected: the five startup cases pass, normal existing SettingsPages cases
still pass, and no real login item backend was constructed in the test.

- [ ] **Step 8: Commit the Startup card**

```bash
git add \
  src/lib/gui/settings/StartupCard.h \
  src/lib/gui/settings/StartupCard.cpp \
  src/lib/gui/settings/SettingsPages.h \
  src/lib/gui/settings/SettingsPages.cpp \
  src/lib/gui/MainWindow.cpp \
  src/lib/gui/CMakeLists.txt \
  src/unittests/gui/settings/SettingsPagesTests.h \
  src/unittests/gui/settings/SettingsPagesTests.cpp
git diff --cached --check
git commit -m "feat(settings): add startup options" \
  -m "Add login startup registration and resume-sharing switches with status refresh, rollback, approval, and warning behavior." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

---

### Task 8: Add Korean translations and user documentation

**Files:**
- Modify: `docs/Configuration.md`
- Modify: `translations/deskflow_ko.ts`

- [ ] **Step 1: Add the configuration section**

In `docs/Configuration.md`, add a Startup section under the GUI/application
settings:

```markdown
## Startup

Deskflow has two independent startup choices in **General > Startup**:

- **Start Deskflow at login** registers the current user account's executable
  with the native login mechanism. It does not start a duplicate process now.
  macOS 13 and newer uses `SMAppService`; macOS 12 uses a per-user LaunchAgent.
  Windows uses `HKCU\...\Run`; Linux uses the XDG autostart desktop file.
- **Resume previous Server or Client mode when Deskflow starts** uses the
  existing `startCoreWithGui`, `coreMode`, saved client host, tunnel, and server
  configuration. It does not save a second mode or address. It is on by default
  for compatibility.

On macOS, a login item can remain pending approval. Approve Deskflow in
**System Settings > General > Login Items & Extensions** before expecting the
next login to launch it.
```

- [ ] **Step 2: Add Korean source translations**

Add `StartupCard` context translations:

| English | Korean |
|---|---|
| Startup | 시작 |
| Start Deskflow at login | 로그인할 때 Deskflow 시작 |
| Resume previous Server or Client mode when Deskflow starts | Deskflow 시작 시 이전 Server 또는 Client 모드 재개 |
| Opens Deskflow automatically when you sign in. | 로그인할 때 Deskflow를 자동으로 엽니다. |
| Uses the last Server or Client mode and its saved settings. | 마지막 Server 또는 Client 모드와 저장된 설정을 사용합니다. |
| Open Login Items settings | 로그인 항목 설정 열기 |
| Login Items settings could not be opened. | 로그인 항목 설정을 열 수 없습니다. |

Add `StartupRegistration` translations for:

```text
Deskflow could not change its login item: %1
Deskflow could not read its login item: %1
This build cannot register Deskflow as a login item.
```

Korean:

```text
Deskflow 로그인 항목을 변경할 수 없습니다: %1
Deskflow 로그인 항목을 읽을 수 없습니다: %1
이 빌드에서는 Deskflow를 로그인 항목으로 등록할 수 없습니다.
```

No generated translation file except `deskflow_ko.ts` may remain modified.

- [ ] **Step 3: Let lupdate/lrelease validate XML**

```bash
cmake --build "$B" --target app_translations --parallel 4
git restore \
  translations/deskflow_en.ts \
  translations/deskflow_es.ts \
  translations/deskflow_it.ts \
  translations/deskflow_ja.ts \
  translations/deskflow_ru.ts \
  translations/deskflow_zh_CN.ts
xmllint --noout translations/deskflow_ko.ts
git status --short
```

Expected: only intended source, docs, and Korean translation changes remain.

- [ ] **Step 4: Run focused UI and translation checks**

```bash
cmake --build "$B" --target SettingsPagesTests --parallel 4
QT_QPA_PLATFORM=offscreen "$B/src/unittests/gui/settings/SettingsPagesTests"
```

Expected: all SettingsPages tests pass and the Startup control titles are
available through the translation catalog.

- [ ] **Step 5: Commit docs and Korean strings**

```bash
git add docs/Configuration.md translations/deskflow_ko.ts
git diff --cached --check
git commit -m "docs: describe Deskflow startup options" \
  -m "Document login registration and previous-mode resume, including Korean startup labels." \
  -m "Co-authored-by: Copilot App <223556219+Copilot@users.noreply.github.com>"
```

---

### Task 9: Format, run all focused gates, review, and finalize

**Files:**
- Review: all files changed since `fork/master`

- [ ] **Step 1: Format only changed C++ and Objective-C++ files**

Run:

```bash
FILES=$(git diff --name-only fork/master -- '*.h' '*.cpp' '*.mm')
clang-format -i $FILES
git diff --check
```

Use clang-format 20.1.0 or the repository's selected version. If formatting
changes a file, rerun its focused test.

- [ ] **Step 2: Run all focused startup tests together**

```bash
cmake --build "$B" \
  --target SettingsTests StartupPolicyTests StartupRegistrationTests SettingsPagesTests \
  --parallel 4
ctest --test-dir "$B/src/unittests" \
  --output-on-failure \
  -R '^(SettingsTests|StartupPolicyTests|StartupRegistrationTests|SettingsPagesTests)$'
```

Record the number of CTest tests passed and the QTest assertion totals from
each executable.

- [ ] **Step 3: Run Release Werror build**

Verify one compile rule contains `-Werror`, then build:

```bash
rg -m 1 -- '-Werror' "$B/build.ninja"
cmake --build "$B" --parallel 4
```

Expected: all Release arm64 targets build successfully with Qt 6.12 and
warnings as errors.

- [ ] **Step 4: Restore generated translations after the full build**

```bash
git restore \
  translations/deskflow_en.ts \
  translations/deskflow_es.ts \
  translations/deskflow_it.ts \
  translations/deskflow_ja.ts \
  translations/deskflow_ru.ts \
  translations/deskflow_zh_CN.ts
git diff --check
```

Verify the remaining Korean translation diff contains exactly the new startup
strings and no unrelated generated churn.

- [ ] **Step 5: Run safe full CTest**

```bash
ctest --test-dir "$B/src/unittests" \
  --output-on-failure \
  -E '^(OSXClipboardTests|OSXKeyStateTests)$'
```

Expected: every test passes. Record the exact passed/total count. The count is
the established 158 plus the two new CTest executables, so the expected result
is 160/160 unless an existing platform condition changes registration.

- [ ] **Step 6: Review the final source diff**

Run:

```bash
git --no-pager diff --stat fork/master..HEAD
git --no-pager diff --check fork/master..HEAD
git --no-pager diff --name-status fork/master..HEAD
git --no-pager diff fork/master..HEAD -- \
  src/lib/common/Settings.h \
  src/lib/gui/MainWindow.cpp \
  src/lib/gui/startup \
  src/lib/gui/settings/StartupCard.cpp \
  src/lib/gui/settings/StartupCard.h \
  src/lib/gui/settings/SettingsPages.cpp \
  src/lib/gui/settings/SettingsPages.h
```

Review for:

1. no `CoreMode`, host, tunnel, or server config writes;
2. no shell command or process launch for registration;
3. no production factory call from unit tests;
4. no live login-item creation/deletion during any test;
5. `RequiresApproval` is not converted into `Enabled`;
6. `Failed` and `Unsupported` do not silently leave the switch on;
7. source and Korean translations have no em dash.

- [ ] **Step 7: Verify source and branch state**

```bash
git --no-pager log --oneline --decorate fork/master..HEAD
git --no-pager status --short --branch
git --no-pager rev-parse HEAD
```

Expected: clean branch, exact HEAD recorded, all commits have the required
Co-authored-by trailer, and the branch remains local.

- [ ] **Step 8: Record the final report**

Report:

- branch and exact HEAD;
- every changed production/test/doc/translation file;
- RED failures and matching GREEN focused counts;
- Release build command/result;
- safe CTest passed/total;
- macOS, Windows, Linux login behavior;
- live GUI/core remain unchanged;
- live login item was not mutated;
- no push, tag, release, or install occurred.

The task is complete only when the branch is clean and no further source
change is required.
