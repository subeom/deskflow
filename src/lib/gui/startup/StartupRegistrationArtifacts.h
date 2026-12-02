/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QByteArray>
#include <QString>

#include <optional>

namespace deskflow::gui::startup {

enum class FileStartupKind
{
  LaunchAgent,
  LinuxDesktop
};

QString macLaunchAgentPath(const QString &home);
QString linuxAutostartPath(const QString &home, const QString &xdgConfigHome);
QString windowsRunValueName();
QString windowsRunKeyPath();

std::optional<QString> desktopExecCommand(const QString &executable);
std::optional<QString> windowsRunCommand(const QString &executable);

QByteArray makeMacLaunchAgentPlist(const QString &executable);
QByteArray makeLinuxAutostartDesktop(const QString &executable);

bool macLaunchAgentPlistMatches(const QByteArray &contents, const QString &executable);
bool linuxAutostartDesktopMatches(
    const QByteArray &contents, const QString &executable, const QString &currentDesktop = {}
);

} // namespace deskflow::gui::startup
