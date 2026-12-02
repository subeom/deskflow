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
  qputenv("XDG_CONFIG_HOME", dir.path().toUtf8());
  Settings::setSettingsFile(dir.filePath(QStringLiteral("Deskflow.conf")));
  Settings::setStateFile(dir.filePath(QStringLiteral("Deskflow.state")));

  Settings::setValue(Settings::Client::RemoteHost, QStringLiteral("server.example.test"));
  for (const auto mode : {Settings::CoreMode::Server, Settings::CoreMode::Client}) {
    Settings::setValue(Settings::Core::CoreMode, mode);
    QVERIFY(shouldResumeSharingAtStartup(true, true));
    QCOMPARE(Settings::value(Settings::Core::CoreMode).value<Settings::CoreMode>(), mode);
    QCOMPARE(Settings::textValue(Settings::Client::RemoteHost), QStringLiteral("server.example.test"));
  }
}

QTEST_MAIN(StartupPolicyTests)
