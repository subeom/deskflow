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
  return {
      StartupRegistrationState::Unsupported,
      QCoreApplication::translate("StartupRegistration", "This build cannot register Deskflow as a login item.")
  };
}

StartupRegistrationStatus failedWithException(NSException *exception)
{
  auto reason = exception.reason ? QString::fromUtf8(exception.reason.UTF8String) : QString();
  if (reason.isEmpty())
    reason = QCoreApplication::translate("StartupRegistration", "unknown macOS error");
  return {
      StartupRegistrationState::Failed,
      QCoreApplication::translate("StartupRegistration", "Deskflow could not change its login item: %1").arg(reason)
  };
}

StartupRegistrationStatus failedWithError(NSError *error)
{
  auto reason = error.localizedDescription ? QString::fromUtf8(error.localizedDescription.UTF8String) : QString();
  if (reason.isEmpty())
    reason = QCoreApplication::translate("StartupRegistration", "unknown macOS error");
  return {
      StartupRegistrationState::Failed,
      QCoreApplication::translate("StartupRegistration", "Deskflow could not change its login item: %1").arg(reason)
  };
}

StartupRegistrationStatus fromNativeStatus(SMAppServiceStatus status)
{
  switch (status) {
  case SMAppServiceStatusNotRegistered:
    return {StartupRegistrationState::Disabled, {}};
  case SMAppServiceStatusEnabled:
    return {StartupRegistrationState::Enabled, {}};
  case SMAppServiceStatusRequiresApproval:
    return {
        StartupRegistrationState::RequiresApproval,
        QCoreApplication::translate(
            "StartupRegistration", "Approve Deskflow in System Settings > General > Login Items & Extensions."
        )
    };
  case SMAppServiceStatusNotFound:
    return unsupported();
  }
  return unsupported();
}

class MacStartupRegistration final : public StartupRegistration
{
public:
  StartupRegistrationStatus status() const override
  {
    @try {
      @autoreleasepool {
        return fromNativeStatus(SMAppService.mainAppService.status);
      }
    } @catch (NSException *exception) {
      return failedWithException(exception);
    }
  }

  StartupRegistrationStatus setEnabled(bool enabled) override
  {
    const auto previous = status();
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
          const auto actual = status();
          if ((enabled && actual.enabledForUi()) || (!enabled && actual.state == StartupRegistrationState::Disabled))
            return actual;
          return failedWithError(error);
        }
        return status();
      }
    } @catch (NSException *exception) {
      return failedWithException(exception);
    }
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
};

} // namespace

#endif

std::shared_ptr<StartupRegistration> createStartupRegistration()
{
#if DESKFLOW_HAS_SM_APP_SERVICE
  if (@available(macOS 13.0, *))
    return std::make_shared<MacStartupRegistration>();
#endif
  return createFileStartupRegistration(
      FileStartupKind::LaunchAgent, QDir::homePath(), {}, QCoreApplication::applicationFilePath()
  );
}

} // namespace deskflow::gui::startup
