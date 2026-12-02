/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

#include "FileStartupRegistration.h"
#include "common/PlatformInfo.h"

#include <QCoreApplication>
#include <QDir>

namespace deskflow::gui::startup {

namespace {

class SandboxedStartupRegistration final : public StartupRegistration
{
public:
  StartupRegistrationStatus status() const override
  {
    return {StartupRegistrationState::Unsupported, loginItemUnsupportedMessage()};
  }

  StartupRegistrationStatus setEnabled(bool) override
  {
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
  if (deskflow::platform::isSandboxed())
    return std::make_shared<SandboxedStartupRegistration>();
  return createFileStartupRegistration(
      FileStartupKind::LinuxDesktop, QDir::homePath(), qEnvironmentVariable("XDG_CONFIG_HOME"),
      QCoreApplication::applicationFilePath()
  );
}

} // namespace deskflow::gui::startup
