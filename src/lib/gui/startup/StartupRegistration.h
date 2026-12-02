/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QString>

#include <memory>

namespace deskflow::gui::startup {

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
StartupRegistrationStatus
combineMacStartupStatuses(const StartupRegistrationStatus &native, const StartupRegistrationStatus &legacy);
QString loginItemApprovalMessage();
QString loginItemUnsupportedMessage();
QString loginItemChangeError(const QString &reason = {});
QString loginItemUnknownErrorMessage();

} // namespace deskflow::gui::startup
