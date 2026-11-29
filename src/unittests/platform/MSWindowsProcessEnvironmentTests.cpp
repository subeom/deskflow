/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "MSWindowsProcessEnvironmentTests.h"

#include "platform/MSWindowsProcess.h"

#include <QDir>
#include <QFile>
#include <QProcessEnvironment>
#include <QTest>

#include <string>

void MSWindowsProcessEnvironmentTests::overridesChildEnvironmentWithoutChangingParent()
{
  QVERIFY(m_dir.isValid());
  const auto output = m_dir.filePath(QStringLiteral("environment.txt"));
  const auto variable = QStringLiteral("DESKFLOW_TEST_CHILD_ENVIRONMENT");
  const auto expected = QStringLiteral("indicator-capability");
  QVERIFY(!QProcessEnvironment::systemEnvironment().contains(variable));

  const auto nativeOutput = QDir::toNativeSeparators(output);
  QVERIFY(!nativeOutput.contains(QLatin1Char(' ')));
  const auto command = QStringLiteral("cmd.exe /d /s /c \"echo %") + variable + QStringLiteral("%>") + nativeOutput +
                       QStringLiteral("\"");
  deskflow::platform::MSWindowsProcess process(
      command.toStdWString(), nullptr, nullptr, {{variable.toStdWString(), expected.toStdWString()}}
  );
  QVERIFY(process.startInForeground());
  const auto processInfo = process.info();
  QCOMPARE(WaitForSingleObject(processInfo.hProcess, 10000), WAIT_OBJECT_0);
  DWORD exitCode = 1;
  QVERIFY(GetExitCodeProcess(processInfo.hProcess, &exitCode));
  QCOMPARE(exitCode, DWORD{0});

  QFile file(output);
  QVERIFY(file.open(QIODevice::ReadOnly | QIODevice::Text));
  QCOMPARE(QString::fromUtf8(file.readAll()).trimmed(), expected);
  QVERIFY(!QProcessEnvironment::systemEnvironment().contains(variable));
}

QTEST_MAIN(MSWindowsProcessEnvironmentTests)
