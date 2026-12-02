/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

#include <QCoreApplication>

namespace deskflow::gui::startup {

bool StartupRegistrationStatus::enabledForUi() const
{
  return state == StartupRegistrationState::Enabled || state == StartupRegistrationState::RequiresApproval;
}

bool StartupRegistrationStatus::successful() const
{
  return state == StartupRegistrationState::Disabled || state == StartupRegistrationState::Enabled ||
         state == StartupRegistrationState::RequiresApproval;
}

bool shouldResumeSharingAtStartup(bool previousCoreRan, bool resumeEnabled)
{
  return previousCoreRan && resumeEnabled;
}

StartupRegistrationStatus
combineMacStartupStatuses(const StartupRegistrationStatus &native, const StartupRegistrationStatus &legacy)
{
  if (legacy.state == StartupRegistrationState::Enabled || legacy.state == StartupRegistrationState::RequiresApproval)
    return {StartupRegistrationState::Enabled, {}};
  if (native.state == StartupRegistrationState::Enabled || native.state == StartupRegistrationState::RequiresApproval)
    return native;
  if (native.state == StartupRegistrationState::Failed)
    return native;
  if (legacy.state == StartupRegistrationState::Failed)
    return legacy;
  if (native.state == StartupRegistrationState::Unsupported)
    return native;
  return {StartupRegistrationState::Disabled, {}};
}

QString loginItemApprovalMessage()
{
  return QCoreApplication::translate(
      "StartupRegistration", "Approve Deskflow in System Settings > General > Login Items & Extensions."
  );
}

QString loginItemUnsupportedMessage()
{
  return QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.");
}

QString loginItemChangeError(const QString &reason)
{
  if (reason.isEmpty())
    return QCoreApplication::translate("StartupRegistration", "Deskflow could not change its login item.");
  return QCoreApplication::translate("StartupRegistration", "Deskflow could not change its login item: %1").arg(reason);
}

QString loginItemUnknownErrorMessage()
{
  return QCoreApplication::translate("StartupRegistration", "unknown macOS error");
}

} // namespace deskflow::gui::startup
