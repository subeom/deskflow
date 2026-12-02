/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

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

} // namespace deskflow::gui::startup
