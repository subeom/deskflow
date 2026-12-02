/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "StartupRegistration.h"

#include "FileStartupRegistration.h"

#import <ServiceManagement/ServiceManagement.h>
#if __has_include(<ServiceManagement/SMAppService.h>)
#import <ServiceManagement/SMAppService.h>
#define DESKFLOW_HAS_SM_APP_SERVICE 1
#endif

#include <QCoreApplication>
#include <QDir>

namespace deskflow::gui::startup {

#if DESKFLOW_HAS_SM_APP_SERVICE

namespace {

StartupRegistrationStatus unsupported()
{
  return {StartupRegistrationState::Unsupported, loginItemUnsupportedMessage()};
}

StartupRegistrationStatus failedWithException(NSException *exception)
{
  auto reason = exception.reason ? QString::fromUtf8(exception.reason.UTF8String) : QString();
  if (reason.isEmpty())
    reason = loginItemUnknownErrorMessage();
  return {StartupRegistrationState::Failed, loginItemChangeError(reason)};
}

StartupRegistrationStatus failedWithError(NSError *error)
{
  auto reason = error.localizedDescription ? QString::fromUtf8(error.localizedDescription.UTF8String) : QString();
  if (reason.isEmpty())
    reason = loginItemUnknownErrorMessage();
  return {StartupRegistrationState::Failed, loginItemChangeError(reason)};
}

StartupRegistrationStatus fromNativeStatus(SMAppServiceStatus status)
{
  switch (status) {
  case SMAppServiceStatusNotRegistered:
    return {StartupRegistrationState::Disabled, {}};
  case SMAppServiceStatusEnabled:
    return {StartupRegistrationState::Enabled, {}};
  case SMAppServiceStatusRequiresApproval:
    return {StartupRegistrationState::RequiresApproval, loginItemApprovalMessage()};
  case SMAppServiceStatusNotFound:
    return unsupported();
  }
  return unsupported();
}

class MacStartupRegistration final : public StartupRegistration
{
public:
  explicit MacStartupRegistration(std::shared_ptr<FileStartupRegistration> legacy) : m_legacy(std::move(legacy))
  {
  }

  StartupRegistrationStatus status() const override
  {
    return combineMacStartupStatuses(nativeStatus(), m_legacy->status());
  }

  StartupRegistrationStatus setEnabled(bool enabled) override
  {
    const auto previousNative = nativeStatus();
    const auto previousLegacy = m_legacy->status();
    const auto previous = combineMacStartupStatuses(previousNative, previousLegacy);
    if (enabled && previous.enabledForUi())
      return previous;
    if (!enabled && previous.state == StartupRegistrationState::Disabled)
      return previous;
    if (enabled && previous.state == StartupRegistrationState::Failed)
      return previous;

    if (!enabled) {
      const auto legacyResult = m_legacy->setEnabled(false);
      if (legacyResult.state == StartupRegistrationState::Failed)
        return legacyResult;
      if (previousNative.state == StartupRegistrationState::Enabled ||
          previousNative.state == StartupRegistrationState::RequiresApproval) {
        const auto nativeResult = setNativeEnabled(false);
        if (nativeResult.state == StartupRegistrationState::Failed)
          return nativeResult;
      }
      return {StartupRegistrationState::Disabled, {}};
    }

    const auto legacyResult = m_legacy->setEnabled(false);
    if (legacyResult.state == StartupRegistrationState::Failed)
      return legacyResult;
    const auto nativeResult = setNativeEnabled(true);
    if (!nativeResult.successful())
      return nativeResult;
    return combineMacStartupStatuses(nativeResult, m_legacy->status());
  }

  bool openSystemSettings() override
  {
    @try {
      [SMAppService openSystemSettingsLoginItems];
      return true;
    } @catch (NSException *) {
      return false;
    }
  }

private:
  StartupRegistrationStatus nativeStatus() const
  {
    @try {
      @autoreleasepool {
        return fromNativeStatus(SMAppService.mainAppService.status);
      }
    } @catch (NSException *exception) {
      return failedWithException(exception);
    }
  }

  StartupRegistrationStatus setNativeEnabled(bool enabled) const
  {
    const auto previous = nativeStatus();
    if (enabled && previous.enabledForUi())
      return previous;
    if (!enabled && previous.state == StartupRegistrationState::Disabled)
      return previous;
    if (previous.state == StartupRegistrationState::Unsupported || previous.state == StartupRegistrationState::Failed)
      return previous;

    @try {
      @autoreleasepool {
        NSError *error = nil;
        const bool changed = enabled ? [SMAppService.mainAppService registerAndReturnError:&error]
                                     : [SMAppService.mainAppService unregisterAndReturnError:&error];
        if (!changed) {
          const auto actual = nativeStatus();
          if ((enabled && actual.enabledForUi()) || (!enabled && actual.state == StartupRegistrationState::Disabled))
            return actual;
          return failedWithError(error);
        }
        return nativeStatus();
      }
    } @catch (NSException *exception) {
      return failedWithException(exception);
    }
  }

  std::shared_ptr<FileStartupRegistration> m_legacy;
};

} // namespace

#endif

std::shared_ptr<StartupRegistration> createStartupRegistration()
{
  auto legacy = createFileStartupRegistration(
      FileStartupKind::LaunchAgent, QDir::homePath(), {}, QCoreApplication::applicationFilePath()
  );
#if DESKFLOW_HAS_SM_APP_SERVICE
  if (@available(macOS 13.0, *))
    return std::make_shared<MacStartupRegistration>(legacy);
#endif
  return legacy;
}

} // namespace deskflow::gui::startup
