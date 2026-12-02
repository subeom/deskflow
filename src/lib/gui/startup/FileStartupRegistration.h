/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "StartupRegistration.h"
#include "StartupRegistrationArtifacts.h"

namespace deskflow::gui::startup {

class FileStartupRegistration final : public StartupRegistration
{
public:
  FileStartupRegistration(FileStartupKind kind, QString home, QString xdgConfigHome, QString executable);

  StartupRegistrationStatus status() const override;
  StartupRegistrationStatus setEnabled(bool enabled) override;
  bool openSystemSettings() override;

  QString path() const;
  bool fileMatchesCurrentExecutable() const;

private:
  QByteArray expectedContents() const;
  bool contentsMatch(const QByteArray &contents) const;
  StartupRegistrationStatus writeRegistration() const;

  FileStartupKind m_kind;
  QString m_home;
  QString m_xdgConfigHome;
  QString m_executable;
};

std::shared_ptr<FileStartupRegistration>
createFileStartupRegistration(FileStartupKind kind, QString home, QString xdgConfigHome, QString executable);

} // namespace deskflow::gui::startup
