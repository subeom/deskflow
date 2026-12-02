/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

#include "FileStartupRegistration.h"

#include <QCoreApplication>
#include <QDir>

namespace deskflow::gui::startup {

std::shared_ptr<StartupRegistration> createStartupRegistration()
{
  return createFileStartupRegistration(
      FileStartupKind::LinuxDesktop, QDir::homePath(), qEnvironmentVariable("XDG_CONFIG_HOME"),
      QCoreApplication::applicationFilePath()
  );
}

} // namespace deskflow::gui::startup
