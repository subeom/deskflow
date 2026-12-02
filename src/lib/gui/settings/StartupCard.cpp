/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupCard.h"

#include "SettingsBinder.h"
#include "SettingsPage.h"
#include "common/Settings.h"
#include "gui/widgets/SettingCard.h"
#include "gui/widgets/SettingRow.h"
#include "gui/widgets/ToggleSwitch.h"

#include <QCoreApplication>
#include <QMessageBox>
#include <QPushButton>
#include <QSignalBlocker>

namespace deskflow::gui::settings {

using deskflow::gui::startup::StartupRegistrationStatus;

namespace {

QString defaultLoginDescription()
{
  return QCoreApplication::translate("StartupCard", "Opens Deskflow automatically when you sign in.");
}

StartupRegistrationStatus unsupportedStatus()
{
  return {
      deskflow::gui::startup::StartupRegistrationState::Unsupported,
      QCoreApplication::translate("StartupCard", "This build does not expose a login item adapter.")
  };
}

QString warningMessage(const StartupRegistrationStatus &status)
{
  if (!status.message.isEmpty())
    return status.message;
  if (status.state == deskflow::gui::startup::StartupRegistrationState::RequiresApproval)
    return deskflow::gui::startup::loginItemApprovalMessage();
  if (status.state == deskflow::gui::startup::StartupRegistrationState::Unsupported)
    return deskflow::gui::startup::loginItemUnsupportedMessage();
  return deskflow::gui::startup::loginItemChangeError();
}

} // namespace

StartupCard::StartupCard(SettingsPage *page, SettingsBinder *binder, StartupCardDependencies dependencies)
    : QObject(page),
      m_page(page),
      m_registration(std::move(dependencies.registration)),
      m_warning(std::move(dependencies.warning))
{
  m_card = page->addCard([] { return QCoreApplication::translate("StartupCard", "Startup"); });
  m_card->setObjectName(QStringLiteral("cardStartup"));

  m_loginRow = page->addRow(
      m_card, [] { return QCoreApplication::translate("StartupCard", "Start Deskflow at login"); },
      [] { return defaultLoginDescription(); }
  );
  m_login = new ToggleSwitch;
  m_login->setObjectName(QStringLiteral("cbStartAtLogin"));
  m_loginRow->addControl(m_login);

  auto *resumeRow = page->addRow(
      m_card,
      [] {
        return QCoreApplication::translate("StartupCard", "Resume previous Server or Client mode when Deskflow starts");
      },
      [] {
        return QCoreApplication::translate(
            "StartupCard", "Uses the last Server or Client mode and its saved settings."
        );
      }
  );
  auto *resume = new ToggleSwitch;
  resume->setObjectName(QStringLiteral("cbResumeSharingAtStartup"));
  resumeRow->addControl(resume);
  binder->bindSwitch(Settings::Gui::ResumeSharingAtStartup, resume);

  connect(m_login, &QAbstractButton::toggled, this, &StartupCard::changeLoginItem);
  connect(page, &SettingsPage::shown, this, &StartupCard::refresh);
  page->follow([this] { updateDescription(); });
  refresh();
}

void StartupCard::refresh()
{
  if (m_registration)
    applyStatus(m_registration->status());
  else
    applyStatus(unsupportedStatus());
}

void StartupCard::changeLoginItem(bool enabled)
{
  if (!m_registration || m_busy)
    return;

  const bool previous = m_displayedLoginState;
  m_busy = true;
  {
    QSignalBlocker blocker(m_login);
    m_login->setChecked(previous);
  }
  m_login->setEnabled(false);

  const auto operation = m_registration->setEnabled(enabled);
  const auto actual = m_registration->status();
  const bool actualAccepted =
      actual.successful() ||
      (!enabled && actual.state == deskflow::gui::startup::StartupRegistrationState::Unsupported);
  if (!operation.successful() || !actualAccepted) {
    const auto &problem = operation.successful() ? actual : operation;
    applyStatus(problem, previous);
    showWarning(problem);
  } else {
    const auto effective = operation.state == deskflow::gui::startup::StartupRegistrationState::RequiresApproval &&
                                   actual.state == deskflow::gui::startup::StartupRegistrationState::Disabled
                               ? operation
                               : actual;
    applyStatus(effective);
    if (effective.state == deskflow::gui::startup::StartupRegistrationState::RequiresApproval &&
        showWarning(effective) && !m_registration->openSystemSettings()) {
      showWarning(
          {deskflow::gui::startup::StartupRegistrationState::Failed,
           QCoreApplication::translate("StartupCard", "Login Items settings could not be opened.")}
      );
    }
  }

  m_busy = false;
  m_login->setEnabled(
      m_registration && m_status.state != deskflow::gui::startup::StartupRegistrationState::Unsupported
  );
}

void StartupCard::applyStatus(
    const deskflow::gui::startup::StartupRegistrationStatus &status, std::optional<bool> checkedOverride
)
{
  const bool checked = checkedOverride.value_or(
      status.state == deskflow::gui::startup::StartupRegistrationState::Failed ? m_displayedLoginState
                                                                               : status.enabledForUi()
  );
  m_status = status;
  {
    QSignalBlocker blocker(m_login);
    m_login->setChecked(checked);
  }
  m_displayedLoginState = checked;
  m_login->setEnabled(
      !m_busy && m_registration && status.state != deskflow::gui::startup::StartupRegistrationState::Unsupported
  );
  updateDescription();
}

void StartupCard::updateDescription()
{
  auto description = defaultLoginDescription();
  if (m_status.state == deskflow::gui::startup::StartupRegistrationState::RequiresApproval ||
      m_status.state == deskflow::gui::startup::StartupRegistrationState::Unsupported ||
      m_status.state == deskflow::gui::startup::StartupRegistrationState::Failed) {
    description = warningMessage(m_status);
  }
  m_loginRow->setDescription(description);
}

bool StartupCard::showWarning(const deskflow::gui::startup::StartupRegistrationStatus &status)
{
  if (m_warning)
    return m_warning(status);
  if (!m_page)
    return false;

  QMessageBox box(
      QMessageBox::Warning, QCoreApplication::translate("StartupCard", "Startup setting"), warningMessage(status),
      QMessageBox::Ok, m_page->window()
  );
  QPushButton *open = nullptr;
  if (status.state == deskflow::gui::startup::StartupRegistrationState::RequiresApproval) {
    open =
        box.addButton(QCoreApplication::translate("StartupCard", "Open Login Items settings"), QMessageBox::AcceptRole);
    open->setObjectName(QStringLiteral("btnOpenLoginItemsSettings"));
  }
  box.exec();
  return open != nullptr && box.clickedButton() == open;
}

} // namespace deskflow::gui::settings
