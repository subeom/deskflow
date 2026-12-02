/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "FileStartupRegistration.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSaveFile>

namespace deskflow::gui::startup {

namespace {

StartupRegistrationStatus failed(const QString &message)
{
  return {StartupRegistrationState::Failed, message};
}

QString writeError(const QString &path, const QString &reason)
{
  return QCoreApplication::translate("StartupRegistration", "Deskflow could not change its login item at %1: %2")
      .arg(path, reason);
}

} // namespace

FileStartupRegistration::FileStartupRegistration(
    FileStartupKind kind, QString home, QString xdgConfigHome, QString executable
)
    : m_kind(kind),
      m_home(std::move(home)),
      m_xdgConfigHome(std::move(xdgConfigHome)),
      m_executable(std::move(executable))
{
}

StartupRegistrationStatus FileStartupRegistration::status() const
{
  const auto destination = path();
  if (!QFileInfo::exists(destination))
    return {StartupRegistrationState::Disabled, {}};

  const auto expected = expectedContents();
  if (expected.isEmpty())
    return failed(
        QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.")
    );

  QFile file(destination);
  if (!file.open(QIODevice::ReadOnly)) {
    return failed(
        QCoreApplication::translate("StartupRegistration", "Deskflow could not read its login item: %1")
            .arg(file.errorString())
    );
  }
  if (contentsMatch(file.readAll()))
    return {StartupRegistrationState::Enabled, {}};
  return {StartupRegistrationState::Disabled, {}};
}

StartupRegistrationStatus FileStartupRegistration::setEnabled(bool enabled)
{
  if (!enabled) {
    const auto destination = path();
    if (!QFileInfo::exists(destination))
      return {StartupRegistrationState::Disabled, {}};

    QFile file(destination);
    if (!file.remove())
      return failed(writeError(destination, file.errorString()));
    return {StartupRegistrationState::Disabled, {}};
  }

  const auto current = status();
  if (current.state == StartupRegistrationState::Enabled)
    return current;
  return writeRegistration();
}

bool FileStartupRegistration::openSystemSettings()
{
  return false;
}

QString FileStartupRegistration::path() const
{
  if (m_kind == FileStartupKind::LaunchAgent)
    return macLaunchAgentPath(m_home);
  return linuxAutostartPath(m_home, m_xdgConfigHome);
}

bool FileStartupRegistration::fileMatchesCurrentExecutable() const
{
  return status().state == StartupRegistrationState::Enabled;
}

QByteArray FileStartupRegistration::expectedContents() const
{
  if (m_kind == FileStartupKind::LaunchAgent)
    return makeMacLaunchAgentPlist(m_executable);
  return makeLinuxAutostartDesktop(m_executable);
}

bool FileStartupRegistration::contentsMatch(const QByteArray &contents) const
{
  if (m_kind == FileStartupKind::LaunchAgent)
    return macLaunchAgentPlistMatches(contents, m_executable);
  return linuxAutostartDesktopMatches(contents, m_executable);
}

StartupRegistrationStatus FileStartupRegistration::writeRegistration() const
{
  const auto destination = path();
  const auto contents = expectedContents();
  if (contents.isEmpty())
    return failed(
        QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.")
    );

  const auto directory = QFileInfo(destination).absolutePath();
  if (!QDir().mkpath(directory)) {
    return failed(
        QCoreApplication::translate("StartupRegistration", "Deskflow could not create the login item folder: %1")
            .arg(directory)
    );
  }

  QSaveFile file(destination);
  if (!file.open(QIODevice::WriteOnly)) {
    return failed(writeError(destination, file.errorString()));
  }
  if (file.write(contents) != contents.size()) {
    file.cancelWriting();
    return failed(writeError(destination, file.errorString()));
  }
  if (!file.commit())
    return failed(writeError(destination, file.errorString()));
  return {StartupRegistrationState::Enabled, {}};
}

std::shared_ptr<FileStartupRegistration>
createFileStartupRegistration(FileStartupKind kind, QString home, QString xdgConfigHome, QString executable)
{
  return std::make_shared<FileStartupRegistration>(
      kind, std::move(home), std::move(xdgConfigHome), std::move(executable)
  );
}

} // namespace deskflow::gui::startup
