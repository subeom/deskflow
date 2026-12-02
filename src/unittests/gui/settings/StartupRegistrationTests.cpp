#include "StartupRegistrationTests.h"

#include "gui/startup/FileStartupRegistration.h"
#include "gui/startup/StartupRegistration.h"
#include "gui/startup/StartupRegistrationArtifacts.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTemporaryDir>

using namespace deskflow::gui::startup;

Q_DECLARE_METATYPE(FileStartupKind)

namespace {

bool writeFile(const QString &path, const QByteArray &contents)
{
  QDir().mkpath(QFileInfo(path).absolutePath());
  QFile file(path);
  return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

void verifyFileRegistrationCycle(
    const std::shared_ptr<FileStartupRegistration> &registration, const QString &expectedPath
)
{
  QCOMPARE(registration->path(), expectedPath);
  QCOMPARE(registration->status().state, StartupRegistrationState::Disabled);

  QCOMPARE(registration->setEnabled(true).state, StartupRegistrationState::Enabled);
  QVERIFY(QFileInfo::exists(expectedPath));
  QVERIFY(registration->fileMatchesCurrentExecutable());

  const auto enabledAgain = registration->setEnabled(true);
  QVERIFY(enabledAgain.successful());
  QCOMPARE(enabledAgain.state, StartupRegistrationState::Enabled);

  QCOMPARE(registration->setEnabled(false).state, StartupRegistrationState::Disabled);
  QVERIFY(!QFileInfo::exists(expectedPath));
  QVERIFY(registration->setEnabled(false).successful());
}

} // namespace

void StartupRegistrationTests::status_helpersPresentApprovalAsEnabled()
{
  using State = StartupRegistrationState;
  const StartupRegistrationStatus enabled{State::Enabled, {}};
  const StartupRegistrationStatus approval{State::RequiresApproval, {}};
  const StartupRegistrationStatus disabled{State::Disabled, {}};
  const StartupRegistrationStatus failure{State::Failed, {}};
  QCOMPARE(enabled.enabledForUi(), true);
  QCOMPARE(approval.enabledForUi(), true);
  QCOMPARE(disabled.enabledForUi(), false);
  QCOMPARE(approval.successful(), true);
  QCOMPARE(failure.successful(), false);
}

void StartupRegistrationTests::macStatusCombinesNativeAndLegacyRegistration()
{
  using State = StartupRegistrationState;
  const auto legacyEnabled = combineMacStartupStatuses(
      StartupRegistrationStatus{State::Disabled, {}}, StartupRegistrationStatus{State::Enabled, {}}
  );
  QCOMPARE(legacyEnabled.state, State::Enabled);
  const auto nativeApproval = combineMacStartupStatuses(
      StartupRegistrationStatus{State::RequiresApproval, QStringLiteral("approve")},
      StartupRegistrationStatus{State::Disabled, {}}
  );
  QCOMPARE(nativeApproval.state, State::RequiresApproval);
  const auto legacyFailure = combineMacStartupStatuses(
      StartupRegistrationStatus{State::Disabled, {}}, StartupRegistrationStatus{State::Failed, QStringLiteral("read")}
  );
  QCOMPARE(legacyFailure.state, State::Failed);
  const auto unsupported = combineMacStartupStatuses(
      StartupRegistrationStatus{State::Unsupported, QStringLiteral("native")},
      StartupRegistrationStatus{State::Disabled, {}}
  );
  QCOMPARE(unsupported.state, State::Unsupported);
}

void StartupRegistrationTests::macPathsAndPlistUseTheExactApplication()
{
  const auto home = QStringLiteral("/Users/example");
  const auto executable = QStringLiteral("/Applications/Deskflow 2/Deskflow.app/Contents/MacOS/Deskflow");
  QCOMPARE(macLaunchAgentPath(home), QStringLiteral("/Users/example/Library/LaunchAgents/org.deskflow.deskflow.plist"));

  const auto plist = makeMacLaunchAgentPlist(executable);
  QVERIFY(macLaunchAgentPlistMatches(plist, executable));
  QVERIFY(!macLaunchAgentPlistMatches(plist, executable + QStringLiteral(".old")));
  QVERIFY(plist.contains("<key>RunAtLoad</key>"));
  QVERIFY(plist.contains("<true/>"));
  QVERIFY(plist.contains("<key>LimitLoadToSessionType</key>"));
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
  QCOMPARE(*command, QStringLiteral("\"/opt/Deskflow \\$2/Deskflow\\\"bin\""));

  const auto desktop = makeLinuxAutostartDesktop(executable);
  QVERIFY(linuxAutostartDesktopMatches(desktop, executable));
  QVERIFY(!desktopExecCommand(QStringLiteral("bad\npath")).has_value());
}

void StartupRegistrationTests::desktopStatusHonorsHiddenAndDesktopConstraints()
{
  const auto executable = QStringLiteral("/opt/Deskflow/bin/Deskflow");
  const auto active = makeLinuxAutostartDesktop(executable);
  QVERIFY(linuxAutostartDesktopMatches(active, executable, QStringLiteral("GNOME")));
  QVERIFY(!linuxAutostartDesktopMatches(active + "Hidden=true\n", executable, QStringLiteral("GNOME")));
  QVERIFY(!linuxAutostartDesktopMatches(active + "NotShowIn=GNOME;\n", executable, QStringLiteral("GNOME")));
  QVERIFY(!linuxAutostartDesktopMatches(active + "OnlyShowIn=KDE;\n", executable, QStringLiteral("GNOME")));
  QVERIFY(linuxAutostartDesktopMatches(
      active + "OnlyShowIn=GNOME;KDE;\n", executable, QStringLiteral("GNOME:GNOME-Classic")
  ));
}

void StartupRegistrationTests::windowsRunCommandQuotesOneSafeArgument()
{
  const auto executable = QStringLiteral(R"(C:\Program Files\Deskflow\Deskflow.exe)");
  const auto command = windowsRunCommand(executable);
  QVERIFY(command.has_value());
  QCOMPARE(*command, QStringLiteral(R"("C:\Program Files\Deskflow\Deskflow.exe")"));
  QVERIFY(!windowsRunCommand(QStringLiteral("Deskflow\"other.exe")).has_value());
  QVERIFY(!windowsRunCommand(QStringLiteral("bad\npath")).has_value());
  QCOMPARE(windowsRunValueName(), QStringLiteral("Deskflow"));
  QCOMPARE(windowsRunKeyPath(), QStringLiteral(R"(HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run)"));
}

void StartupRegistrationTests::fileRegistrationCreatesUpdatesAndDeletesLaunchAgent()
{
  QTemporaryDir dir;
  QVERIFY(dir.isValid());
  const auto executable = QStringLiteral("/Applications/Deskflow.app/Contents/MacOS/Deskflow");
  auto registration = createFileStartupRegistration(FileStartupKind::LaunchAgent, dir.path(), {}, executable);
  verifyFileRegistrationCycle(registration, macLaunchAgentPath(dir.path()));
}

void StartupRegistrationTests::fileRegistrationCreatesUpdatesAndDeletesLinuxDesktop()
{
  QTemporaryDir dir;
  QVERIFY(dir.isValid());
  const auto executable = QStringLiteral("/opt/Deskflow/bin/Deskflow");
  const auto xdg = dir.filePath(QStringLiteral("config"));
  auto registration = createFileStartupRegistration(FileStartupKind::LinuxDesktop, dir.path(), xdg, executable);
  verifyFileRegistrationCycle(registration, linuxAutostartPath(dir.path(), xdg));
}

void StartupRegistrationTests::fileRegistrationTreatsMalformedOrStaleFilesAsDisabled_data()
{
  QTest::addColumn<FileStartupKind>("kind");
  QTest::addColumn<QByteArray>("contents");

  QTest::newRow("malformed LaunchAgent") << FileStartupKind::LaunchAgent << QByteArray("<plist>");
  QTest::newRow("stale LaunchAgent") << FileStartupKind::LaunchAgent
                                     << makeMacLaunchAgentPlist(QStringLiteral("/old/Deskflow"));
  QTest::newRow("malformed desktop") << FileStartupKind::LinuxDesktop << QByteArray("[Desktop Entry\n");
  QTest::newRow("stale desktop") << FileStartupKind::LinuxDesktop
                                 << makeLinuxAutostartDesktop(QStringLiteral("/old/Deskflow"));
}

void StartupRegistrationTests::fileRegistrationTreatsMalformedOrStaleFilesAsDisabled()
{
  QFETCH(FileStartupKind, kind);
  QFETCH(QByteArray, contents);

  QTemporaryDir dir;
  QVERIFY(dir.isValid());
  const auto executable = QStringLiteral("/current/Deskflow");
  const auto xdg = dir.filePath(QStringLiteral("config"));
  auto registration = createFileStartupRegistration(kind, dir.path(), xdg, executable);
  QVERIFY(writeFile(registration->path(), contents));
  QCOMPARE(registration->status().state, StartupRegistrationState::Disabled);

  QCOMPARE(registration->setEnabled(true).state, StartupRegistrationState::Enabled);
  QVERIFY(registration->fileMatchesCurrentExecutable());
}

QTEST_MAIN(StartupRegistrationTests)
