/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include <QObject>
#include <QTemporaryDir>

class MSWindowsProcessEnvironmentTests : public QObject
{
  Q_OBJECT

private Q_SLOTS:
  void overridesChildEnvironmentWithoutChangingParent();

private:
  QTemporaryDir m_dir;
};
