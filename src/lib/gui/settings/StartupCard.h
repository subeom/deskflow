/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#pragma once

#include "gui/startup/StartupRegistration.h"

#include <QObject>
#include <QPointer>

#include <functional>
#include <memory>
#include <optional>

class SettingCard;
class SettingRow;
class ToggleSwitch;

namespace deskflow::gui::settings {

class SettingsBinder;
class SettingsPage;

struct StartupCardDependencies
{
  std::shared_ptr<deskflow::gui::startup::StartupRegistration> registration;
  std::function<bool(const deskflow::gui::startup::StartupRegistrationStatus &)> warning;
};

class StartupCard : public QObject
{
  Q_OBJECT

public:
  StartupCard(SettingsPage *page, SettingsBinder *binder, StartupCardDependencies dependencies = {});

private:
  void refresh();
  void changeLoginItem(bool enabled);
  void applyStatus(
      const deskflow::gui::startup::StartupRegistrationStatus &status,
      std::optional<bool> checkedOverride = std::nullopt
  );
  void updateDescription();
  bool showWarning(const deskflow::gui::startup::StartupRegistrationStatus &status);

  QPointer<SettingsPage> m_page;
  SettingCard *m_card = nullptr;
  SettingRow *m_loginRow = nullptr;
  ToggleSwitch *m_login = nullptr;
  std::shared_ptr<deskflow::gui::startup::StartupRegistration> m_registration;
  std::function<bool(const deskflow::gui::startup::StartupRegistrationStatus &)> m_warning;
  deskflow::gui::startup::StartupRegistrationStatus m_status;
  bool m_busy = false;
  bool m_displayedLoginState = false;
};

} // namespace deskflow::gui::settings
