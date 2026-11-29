/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2015 Synergy App Ltd
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#import "OSXHelpers.h"

#import <Cocoa/Cocoa.h>
#import <CoreData/CoreData.h>
#import <Foundation/Foundation.h>
#import <UserNotifications/UNNotification.h>
#import <UserNotifications/UNNotificationContent.h>
#import <UserNotifications/UNNotificationTrigger.h>
#import <UserNotifications/UNUserNotificationCenter.h>
#import <objc/message.h>
#import <objc/runtime.h>

#import <QMenu>
#import <QtGlobal>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

namespace {
std::function<bool(bool)> s_shouldQuit;
std::function<void()> s_nativeQuitRequestFinished;
IMP s_originalShouldTerminate = nullptr;
BOOL s_isSystemShuttingDown = NO;
} // namespace

void requestOSXNotificationPermission()
{
#if OSX_DEPLOYMENT_TARGET >= 1014
  if (isOSXDevelopmentBuild()) {
    qWarning("Not requesting notification permission in dev build");
    return;
  }

  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert + UNAuthorizationOptionSound)
                        completionHandler:^(BOOL granted, NSError *_Nullable error) {
                          if (error != nil) {
                            qWarning(
                                "Notification permission request error: %s",
                                [[NSString stringWithFormat:@"%@", error] UTF8String]
                            );
                          }
                        }];
#endif
}

bool isOSXDevelopmentBuild()
{
  std::string bundleURL = [[[NSBundle mainBundle] bundleURL].absoluteString UTF8String];
  return (bundleURL.find("Applications/Deskflow.app") == std::string::npos);
}

bool showOSXNotification(const QString &title, const QString &body)
{
#if OSX_DEPLOYMENT_TARGET >= 1014
  // accessing notification center on unsigned build causes an immidiate
  // application shutodown (in this case, server) and cannot be caught
  // to avoid issues with it need to first check if this is a dev build
  if (isOSXDevelopmentBuild()) {
    qWarning("Not showing notification in dev build");
    return false;
  }

  requestOSXNotificationPermission();

  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

  UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
  content.title = title.toNSString();
  content.body = body.toNSString();

  // Create the request object.
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"SecureInput"
                                                                        content:content
                                                                        trigger:nil];

  [center
      addNotificationRequest:request
       withCompletionHandler:^(NSError *_Nullable error) {
         if (error != nil) {
           qWarning("Notification display request error: %s", [[NSString stringWithFormat:@"%@", error] UTF8String]);
         }
       }];
#else
  NSUserNotification *notification = [[NSUserNotification alloc] init];
  notification.title = title.toNSString();
  notification.informativeText = body.toNSString();
  notification.soundName = NSUserNotificationDefaultSoundName; // Will play a default sound
  [[NSUserNotificationCenter defaultUserNotificationCenter] deliverNotification:notification];
  [notification autorelease];
#endif
  return true;
}

bool isOSXInterfaceStyleDark()
{
  // Implementation from http://stackoverflow.com/a/26472651
  NSDictionary *dict = [[NSUserDefaults standardUserDefaults] persistentDomainForName:NSGlobalDomain];
  id style = [dict objectForKey:@"AppleInterfaceStyle"];
  return (style && [style isKindOfClass:[NSString class]] && NSOrderedSame == [style caseInsensitiveCompare:@"dark"]);
}

bool isOSXReduceTransparency()
{
  return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

bool isOSXReduceMotion()
{
  return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
}

bool isOSXIncreaseContrast()
{
  return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldIncreaseContrast];
}

const char *macOSActivationPolicyText(
    NSApplicationActivationPolicy policy
)
{
  switch (policy) {
  case NSApplicationActivationPolicyRegular:
    return "regular";
  case NSApplicationActivationPolicyAccessory:
    return "accessory";
  case NSApplicationActivationPolicyProhibited:
    return "prohibited";
  }
  return "unknown";
}

void setMacOSActivationPolicy(bool accessory, const QString &reason)
{
  NSApplication *const application =
      [NSApplication sharedApplication];
  const auto before = application.activationPolicy;
  const bool hiddenBefore = static_cast<bool>(application.hidden);
  const auto requested =
      accessory
          ? NSApplicationActivationPolicyAccessory
          : NSApplicationActivationPolicyRegular;
  const bool applied =
      before == requested ||
      [application setActivationPolicy:requested];
  qInfo(
      "macOS application policy: reason=%s requested=%s before=%s after=%s hidden_before=%s hidden_after=%s applied=%s",
      qPrintable(reason),
      macOSActivationPolicyText(requested),
      macOSActivationPolicyText(before),
      macOSActivationPolicyText(application.activationPolicy),
      hiddenBefore ? "true" : "false",
      application.hidden ? "true" : "false",
      applied ? "true" : "false"
  );
}

void forceAppActive(bool accessory)
{
  setMacOSActivationPolicy(
      accessory, QStringLiteral("show-main-window")
  );
  [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
}

void macOSNativeHide(bool accessory)
{
  setMacOSActivationPolicy(
      accessory, QStringLiteral("hide-main-window")
  );
  NSApplication *const application =
      [NSApplication sharedApplication];
  if (accessory) {
    [application unhideWithoutActivation];
    [application deactivate];
  } else {
    [application hide:nil];
  }
  qInfo(
      "macOS application hide: mode=%s hidden=%s active=%s",
      accessory ? "overlay-unhide" : "legacy-hide",
      application.hidden ? "true" : "false",
      application.active ? "true" : "false"
  );
}

static NSApplicationTerminateReply deskflow_applicationShouldTerminate(id self, SEL _cmd, NSApplication *sender)
{
  const bool systemShuttingDown = s_isSystemShuttingDown;
  // Mark system shutdown too, but let only an ordinary user Quit be canceled by the application.
  const bool canceled =
      s_shouldQuit && !s_shouldQuit(systemShuttingDown) && !systemShuttingDown;

  NSApplicationTerminateReply reply = NSTerminateCancel;
  if (!canceled && s_originalShouldTerminate) {
    using ShouldTerminateFn = NSApplicationTerminateReply (*)(id, SEL, NSApplication *);
    reply = reinterpret_cast<ShouldTerminateFn>(s_originalShouldTerminate)(self, _cmd, sender);
  } else if (!canceled) {
    reply = NSTerminateNow;
  }
  if (s_nativeQuitRequestFinished)
    s_nativeQuitRequestFinished();

  return reply;
}

void installQuitHandler(
    std::function<bool(bool)> shouldQuit, std::function<void()> nativeQuitRequestFinished
)
{
  s_shouldQuit = std::move(shouldQuit);
  s_nativeQuitRequestFinished = std::move(nativeQuitRequestFinished);

  Class cls = [[NSApp delegate] class];
  SEL selector = @selector(applicationShouldTerminate:);

  Method method = class_getInstanceMethod(cls, selector);
  if (method) {
    s_originalShouldTerminate = method_getImplementation(method);
    method_setImplementation(method, (IMP)deskflow_applicationShouldTerminate);
  } else {
    class_addMethod(cls, selector, (IMP)deskflow_applicationShouldTerminate, "l@:@");
  }

  // shutdown is also triggered for logout/restart
  [[[NSWorkspace sharedWorkspace] notificationCenter] addObserverForName:NSWorkspaceWillPowerOffNotification
                                                                  object:nil
                                                                   queue:[NSOperationQueue mainQueue]
                                                              usingBlock:^(NSNotification *note) {
                                                                Q_UNUSED(note)
                                                                s_isSystemShuttingDown = YES;
                                                              }];
}

void showOSXMenuImages(QMenu *menu)
{
  if (menu == nullptr)
    return;
  NSMenu *nsMenu = menu->toNSMenu();
  if (nsMenu == nil)
    return;

  // NSMenuItem.preferredImageVisibility is new in macOS 27: it is asked for by name, so that a build with an older SDK
  // compiles, and so that the OS that does not have it is left alone. 1 is NSMenuItemImageVisibilityVisible.
  const SEL setter = NSSelectorFromString(@"setPreferredImageVisibility:");
  for (NSMenuItem *item in nsMenu.itemArray) {
    if ([item respondsToSelector:setter])
      reinterpret_cast<void (*)(id, SEL, NSInteger)>(objc_msgSend)(item, setter, 1);
  }
}
