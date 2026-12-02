/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

#include "StartupRegistrationArtifacts.h"

#include <QCoreApplication>
#include <QSettings>

namespace deskflow::gui::startup {

namespace {

StartupRegistrationStatus failed(const QString &message)
{
  return {StartupRegistrationState::Failed, message};
}

StartupRegistrationStatus settingsError(QSettings &settings)
{
  return failed(
      QCoreApplication::translate("StartupRegistration", "Deskflow could not access its login item: %1")
          .arg(
              settings.status() == QSettings::FormatError
                  ? QCoreApplication::translate("StartupRegistration", "registry format error")
                  : QCoreApplication::translate("StartupRegistration", "registry access error")
          )
  );
}

class WindowsStartupRegistration final : public StartupRegistration
{
public:
  StartupRegistrationStatus status() const override
  {
    const auto command = windowsRunCommand(QCoreApplication::applicationFilePath());
    if (!command)
      return failed(
          QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.")
      );

    QSettings settings(windowsRunKeyPath(), QSettings::NativeFormat);
    settings.sync();
    if (settings.status() != QSettings::NoError)
      return settingsError(settings);
    if (!settings.contains(windowsRunValueName()))
      return {StartupRegistrationState::Disabled, {}};
    if (settings.value(windowsRunValueName()).toString() == *command)
      return {StartupRegistrationState::Enabled, {}};
    return {StartupRegistrationState::Disabled, {}};
  }

  StartupRegistrationStatus setEnabled(bool enabled) override
  {
    QSettings settings(windowsRunKeyPath(), QSettings::NativeFormat);
    if (enabled) {
      const auto command = windowsRunCommand(QCoreApplication::applicationFilePath());
      if (!command)
        return failed(
            QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.")
        );
      settings.setValue(windowsRunValueName(), *command);
    } else {
      settings.remove(windowsRunValueName());
    }
    settings.sync();
    if (settings.status() != QSettings::NoError)
      return settingsError(settings);
    return status();
  }

  bool openSystemSettings() override
  {
    return false;
  }
};

} // namespace

std::shared_ptr<StartupRegistration> createStartupRegistration()
{
  return std::make_shared<WindowsStartupRegistration>();
}

} // namespace deskflow::gui::startup
