/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2025 Chris Rizzitello <sithlord48@gmail.com>
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "common/Settings.h"

#include <QTest>

class SettingsTests : public QObject
{
  Q_OBJECT
private Q_SLOTS:
  void initTestCase();
  // Test are run in order top to bottom
  void setSettingsFile();
  void setStateFile();
  void settingsFile();
  void settingsPath();
  void tlsDir();
  void tlsTrustedServersDb();
  void tlsTrustedClientsDb();
  void checkValidSettings();
  void clipboardTextOnly_isOffByDefaultAndRoundTrips();
  void appearance_defaultsToTheNewLookAndRoundTrips();
  void resumeSharingAtStartup_isOnByDefaultAndRoundTrips();
  void experimentalMultiMonitor_isOffByDefaultAndRoundTrips();
  void macAwdlOff_isOffByDefault_isKept_andItsGroupIsNotTakenAway();
  void macHoldPointer_isOffByDefault_canBeTurnedOn_andIsAKnownKey();
  void monitorLayout_isEmptyByDefaultAndRoundTrips();
  void connectTimeout_defaultsToTwoSecondsAndRoundTrips();
  void checkCleanComputerName();
  void checkCleanComputerName_LongName();
  void checkClearState();
  void nativeWindowFrame_isTheFrameOfTheSystemOnLinuxOnlyByDefault();
  void portableMode_keepsTheStateKeysWhenTheSettingsAreReadAgain();
  void keys_aChoiceOfTheNewLookIsKeptWhenTheProgramIsStartedAgain_data();
  void keys_aChoiceOfTheNewLookIsKeptWhenTheProgramIsStartedAgain();
  void keys_everyKeyThatIsDeclaredIsEitherKeptOrAStateKey();
  void keys_theListsOfDefaultsHaveNoKeyThatTheProgramDoesNotKnow();

private:
  inline static const QString m_settingsPathTemp = QStringLiteral("tmp/test");
  inline static const QString m_settingsFile = QStringLiteral("%1/Deskflow.conf").arg(m_settingsPathTemp);
  inline static const QString m_stateFile = QStringLiteral("%1/Deskflow.state").arg(m_settingsPathTemp);

// Gotcha: On Windows non-portable mode, additional config files such as TLS config are saved
// in 'Program Data' and are not stored in the same place as the settings file.
#ifdef Q_OS_WIN
  inline static const QString m_settingsPath = Settings::SystemDir;
#else
  inline static const QString m_settingsPath = m_settingsPathTemp;
#endif

  inline static const QString m_expectedTlsDir = QStringLiteral("%1/tls").arg(m_settingsPath);
  inline static const QString m_expectedTlsServerDB = QStringLiteral("%1/trusted-servers").arg(m_expectedTlsDir);
  inline static const QString m_expectedTlsClientDB = QStringLiteral("%1/trusted-clients").arg(m_expectedTlsDir);
};
