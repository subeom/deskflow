/*
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "InputIndicatorGeometryTests.h"

#include "common/Settings.h"
#include "gui/MainWindow.h"
#include "gui/input/InputIndicatorGeometry.h"
#include "gui/input/MacInputIndicatorCatArtwork.h"
#include "gui/input/MacInputIndicatorCompanionArtwork.h"
#include "gui/input/MacInputIndicatorPanel.h"

#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>

#include <QScopeGuard>
#include <QTemporaryDir>
#include <QTest>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <limits>
#include <set>

using namespace deskflow::gui::input;

struct MainWindowTestAccess
{
  static void showAndActivate(MainWindow &window)
  {
    window.showAndActivate();
  }

  static void hide(MainWindow &window)
  {
    window.hide();
  }
  static bool closeAsTheOsDoes(MainWindow &window)
  {
    return window.maybeHideToTray();
  }
  static void setTrayAvailable(MainWindow &window, bool available)
  {
    window.m_trayAvailable = [available] { return available; };
  }
};

namespace {

static int sNativeHideCalls = 0;
static int sNativeUnhideWithoutActivationCalls = 0;
static int sNativeDeactivateCalls = 0;

void recordNativeHide(id, SEL, id)
{
  ++sNativeHideCalls;
}

void recordNativeUnhideWithoutActivation(id, SEL)
{
  ++sNativeUnhideWithoutActivationCalls;
}

void recordNativeDeactivate(id, SEL)
{
  ++sNativeDeactivateCalls;
}

class NativeApplicationHideSpy
{
public:
  NativeApplicationHideSpy()
      : m_hideMethod(class_getInstanceMethod(
            [NSApplication class], @selector(hide:)
        )),
        m_unhideMethod(class_getInstanceMethod(
            [NSApplication class], @selector(unhideWithoutActivation)
        )),
        m_deactivateMethod(class_getInstanceMethod(
            [NSApplication class], @selector(deactivate)
        ))
  {
    sNativeHideCalls = 0;
    sNativeUnhideWithoutActivationCalls = 0;
    sNativeDeactivateCalls = 0;
    m_originalHide = method_setImplementation(
        m_hideMethod, reinterpret_cast<IMP>(recordNativeHide)
    );
    m_originalUnhide = method_setImplementation(
        m_unhideMethod,
        reinterpret_cast<IMP>(recordNativeUnhideWithoutActivation)
    );
    m_originalDeactivate = method_setImplementation(
        m_deactivateMethod,
        reinterpret_cast<IMP>(recordNativeDeactivate)
    );
  }

  ~NativeApplicationHideSpy()
  {
    method_setImplementation(m_hideMethod, m_originalHide);
    method_setImplementation(m_unhideMethod, m_originalUnhide);
    method_setImplementation(m_deactivateMethod, m_originalDeactivate);
  }

private:
  Method m_hideMethod = nullptr;
  Method m_unhideMethod = nullptr;
  Method m_deactivateMethod = nullptr;
  IMP m_originalHide = nullptr;
  IMP m_originalUnhide = nullptr;
  IMP m_originalDeactivate = nullptr;
};

bool isolateMainWindowPolicyTestState()
{
  static QTemporaryDir directory;
  static bool initialized = false;
  if (!directory.isValid()) {
    return false;
  }
  if (initialized) {
    return true;
  }
  const auto config = directory.filePath(QStringLiteral("config"));
  const auto state = directory.filePath(QStringLiteral("state"));
  const auto temp = directory.filePath(QStringLiteral("tmp"));
  if (!QDir().mkpath(config) || !QDir().mkpath(state) ||
      !QDir().mkpath(temp)) {
    return false;
  }
  qputenv("XDG_CONFIG_HOME", config.toUtf8());
  qputenv("XDG_STATE_HOME", state.toUtf8());
  qputenv("TMPDIR", temp.toUtf8());
  Settings::setSettingsFile(
      QDir(config).filePath(QStringLiteral("Deskflow.conf"))
  );
  Settings::setStateFile(
      QDir(state).filePath(QStringLiteral("Deskflow.state"))
  );
  initialized = true;
  return true;
}

constexpr double kHaloHueRatioTolerance = 0.06;

std::vector<InputIndicatorRect> oneScreen(double width = 1920, double height = 1080)
{
  return {{.x = 0, .y = 0, .width = width, .height = height}};
}

double linearChannel(double channel)
{
  return channel <= 0.04045
      ? channel / 12.92
      : std::pow((channel + 0.055) / 1.055, 2.4);
}

double relativeLuminance(MacInputIndicatorRgb color)
{
  return 0.2126 * linearChannel(color.red) +
      0.7152 * linearChannel(color.green) +
      0.0722 * linearChannel(color.blue);
}

double contrastRatio(
    MacInputIndicatorRgb foreground,
    MacInputIndicatorRgb background
)
{
  const auto foregroundLuminance =
      relativeLuminance(foreground);
  const auto backgroundLuminance =
      relativeLuminance(background);
  return (
      std::max(foregroundLuminance, backgroundLuminance) +
      0.05
  ) / (
      std::min(foregroundLuminance, backgroundLuminance) +
      0.05
  );
}

InputIndicatorPoint catPoseTransitionArtworkPoint(
    const InputIndicatorCatPose &pose, InputIndicatorPoint sourcePoint, const InputIndicatorCatIdleTailFrame &tailFrame,
    const InputIndicatorCatStartleFrame &startleFrame, InputIndicatorCatArtworkPart part, bool facesRight,
    double facingScaleX, double bodyHeadingRadians, const InputIndicatorCatIdleLookBackFrame &lookBackFrame,
    const InputIndicatorCatPoseTransitionFrame &transitionFrame, bool idleEndpoint
)
{
  const auto artworkPoint = inputIndicatorCatArtworkPoint(
      pose, sourcePoint, tailFrame, startleFrame, part, facesRight, facingScaleX, bodyHeadingRadians, lookBackFrame
  );
  const auto endpointPoint = inputIndicatorCatPoseTransitionPoint(artworkPoint, transitionFrame, idleEndpoint);
  const auto sourceOffset =
      inputIndicatorCatPoseTransitionMicroOffset(pose, sourcePoint, transitionFrame.micro, idleEndpoint);
  if (std::abs(sourceOffset.x) <= 1e-9 && std::abs(sourceOffset.y) <= 1e-9) {
    return endpointPoint;
  }
  const auto transformedBase = inputIndicatorCatBodyPoint(sourcePoint, facesRight, facingScaleX, bodyHeadingRadians);
  const auto transformedOffset = inputIndicatorCatBodyPoint(
      {
          .x = sourcePoint.x + sourceOffset.x,
          .y = sourcePoint.y + sourceOffset.y,
      },
      facesRight, facingScaleX, bodyHeadingRadians
  );
  return {
      .x = endpointPoint.x + transformedOffset.x - transformedBase.x,
      .y = endpointPoint.y + transformedOffset.y - transformedBase.y,
  };
}

NSBezierPath *artworkPath(
    std::span<const MacInputIndicatorCatPathCommand> commands,
    const InputIndicatorCatStartleFrame &startleFrame = {},
    bool facesRight = true,
    double facingScaleX = 1,
    double bodyHeadingRadians = 0
)
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  const auto deformed =
      [&startleFrame, facesRight, facingScaleX,
       bodyHeadingRadians](double x, double y) {
        const auto startlePoint =
            inputIndicatorCatStartlePoint(
                {.x = x, .y = y},
                startleFrame,
                false
            );
        return inputIndicatorCatBodyPoint(
            startlePoint,
            facesRight,
            facingScaleX,
            bodyHeadingRadians
        );
      };
  for (const auto &command : commands) {
    switch (command.type) {
    case MacInputIndicatorCatPathCommandType::Move: {
      const auto point =
          deformed(command.x1, command.y1);
      [path moveToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Line: {
      const auto point =
          deformed(command.x1, command.y1);
      [path lineToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Cubic: {
      const auto control1 =
          deformed(command.x1, command.y1);
      const auto control2 =
          deformed(command.x2, command.y2);
      const auto point =
          deformed(command.x3, command.y3);
      [path curveToPoint:NSMakePoint(point.x, point.y)
          controlPoint1:NSMakePoint(control1.x, control1.y)
          controlPoint2:NSMakePoint(control2.x, control2.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Close:
      [path closePath];
      break;
    }
  }
  return path;
}

NSBezierPath *artworkPath(
    const InputIndicatorCatPose &pose, std::span<const MacInputIndicatorCatPathCommand> commands,
    const InputIndicatorCatIdleTailFrame &tailFrame, const InputIndicatorCatStartleFrame &startleFrame = {},
    InputIndicatorCatArtworkPart part = InputIndicatorCatArtworkPart::Near, bool facesRight = true,
    double facingScaleX = 1, double bodyHeadingRadians = 0,
    const InputIndicatorCatIdleLookBackFrame &lookBackFrame = {},
    const InputIndicatorCatPoseTransitionFrame *transitionFrame = nullptr, bool idleEndpoint = false
)
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  const auto deformed = [&pose, &tailFrame, &startleFrame, &lookBackFrame, part, facesRight, facingScaleX,
                         bodyHeadingRadians, transitionFrame, idleEndpoint](double x, double y) {
    const InputIndicatorPoint sourcePoint{
        .x = x,
        .y = y,
    };
    return transitionFrame ? catPoseTransitionArtworkPoint(
                                 pose, sourcePoint, tailFrame, startleFrame, part, facesRight, facingScaleX,
                                 bodyHeadingRadians, lookBackFrame, *transitionFrame, idleEndpoint
                             )
                           : inputIndicatorCatArtworkPoint(
                                 pose, sourcePoint, tailFrame, startleFrame, part, facesRight, facingScaleX,
                                 bodyHeadingRadians, lookBackFrame
                             );
  };
  for (const auto &command : commands) {
    switch (command.type) {
    case MacInputIndicatorCatPathCommandType::Move: {
      const auto point =
          deformed(command.x1, command.y1);
      [path moveToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Line: {
      const auto point =
          deformed(command.x1, command.y1);
      [path lineToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Cubic: {
      const auto control1 =
          deformed(command.x1, command.y1);
      const auto control2 =
          deformed(command.x2, command.y2);
      const auto point =
          deformed(command.x3, command.y3);
      [path curveToPoint:NSMakePoint(point.x, point.y)
          controlPoint1:NSMakePoint(control1.x, control1.y)
          controlPoint2:NSMakePoint(control2.x, control2.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Close:
      [path closePath];
      break;
    }
  }
  return path;
}

InputIndicatorPoint catPoseTransitionGlyphCenter(
    const InputIndicatorCatPose &movingPose, const InputIndicatorCatPose &idlePose,
    const InputIndicatorCatIdleTailFrame &idleTailFrame, const InputIndicatorCatStartleFrame &startleFrame,
    bool facesRight, double facingScaleX, double bodyHeadingRadians,
    const InputIndicatorCatPoseTransitionFrame &transitionFrame
)
{
  const InputIndicatorCatIdleLookBackFrame lookBack;
  const auto transformedCenter = [&](const InputIndicatorCatPose &pose, bool idleEndpoint) {
    const InputIndicatorPoint center{
        .x = pose.innerLanguageBounds.x + pose.innerLanguageBounds.width / 2.0,
        .y = pose.innerLanguageBounds.y + pose.innerLanguageBounds.height / 2.0,
    };
    return catPoseTransitionArtworkPoint(
        pose, center, idleTailFrame, startleFrame, InputIndicatorCatArtworkPart::Near, facesRight, facingScaleX,
        bodyHeadingRadians, lookBack, transitionFrame, idleEndpoint
    );
  };
  const auto movingCenter = transformedCenter(movingPose, false);
  const auto idleCenter = transformedCenter(idlePose, true);
  return {
      .x = movingCenter.x + (idleCenter.x - movingCenter.x) * transitionFrame.idleWeight,
      .y = movingCenter.y + (idleCenter.y - movingCenter.y) * transitionFrame.idleWeight,
  };
}

NSBezierPath *catPoseTransitionBridge(
    const InputIndicatorCatPose &movingPose, const InputIndicatorCatPose &idlePose,
    const InputIndicatorCatIdleTailFrame &idleTailFrame, const InputIndicatorCatStartleFrame &startleFrame,
    bool facesRight, double facingScaleX, double bodyHeadingRadians,
    const InputIndicatorCatPoseTransitionFrame &transitionFrame
)
{
  const auto center = catPoseTransitionGlyphCenter(
      movingPose, idlePose, idleTailFrame, startleFrame, facesRight, facingScaleX, bodyHeadingRadians, transitionFrame
  );
  return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(center.x - 5.5, center.y - 5.0, 11.0, 10.0)
                                         xRadius:3.0
                                         yRadius:3.0];
}

InputIndicatorPoint legacyCatArtworkPoint(
    const InputIndicatorCatPose &pose,
    InputIndicatorPoint point,
    const InputIndicatorCatIdleTailFrame &tailFrame,
    bool nearPart,
    const InputIndicatorCatStartleFrame &startleFrame = {},
    bool facesRight = true,
    double facingScaleX = 1,
    double bodyHeadingRadians = 0
)
{
  if (!nearPart) {
    return inputIndicatorCatBodyPoint(
        inputIndicatorCatStartlePoint(
            point, startleFrame, false
        ),
        facesRight, facingScaleX, bodyHeadingRadians
    );
  }
  const bool rearView =
      pose.artworkFrame ==
          InputIndicatorCatArtworkFrame::IdleRise ||
      pose.artworkFrame ==
          InputIndicatorCatArtworkFrame::IdleNeutral ||
      pose.artworkFrame ==
          InputIndicatorCatArtworkFrame::IdleFall;
  const auto facePoint =
      rearView
          ? point
          : inputIndicatorCatRoundedFacePoint(
                point,
                pose.headBounds,
                pose.innerLanguageBounds
            );
  const auto torsoPoint =
      inputIndicatorCatTorsoPoint(pose, facePoint);
  const auto tailPoint =
      inputIndicatorCatIdleTailPoint(
          torsoPoint, tailFrame
      );
  return inputIndicatorCatBodyPoint(
      inputIndicatorCatStartlePoint(
          tailPoint, startleFrame, true
      ),
      facesRight, facingScaleX, bodyHeadingRadians
  );
}

NSBezierPath *companionArtworkPath(
    InputIndicatorCompanion companion,
    std::span<const MacInputIndicatorCatPathCommand> commands,
    InputIndicatorMotionState motionState,
    double motionPhase,
    const InputIndicatorCompanionIdleFrame &idleFrame,
    const InputIndicatorCompanionStartleFrame &startleFrame,
    bool facesRight = true,
    double facingScaleX = 1,
    double bodyHeadingRadians = 0
)
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  const auto deformed =
      [companion, motionState, motionPhase,
       &idleFrame, &startleFrame,
       facesRight, facingScaleX,
       bodyHeadingRadians](
          double x, double y
      ) {
        const auto animated =
            inputIndicatorCompanionArtworkPoint(
                companion,
                {.x = x, .y = y},
                motionState,
                motionPhase,
                idleFrame,
                startleFrame
            );
        return inputIndicatorCompanionBodyPoint(
            companion,
            animated,
            facesRight,
            facingScaleX,
            bodyHeadingRadians
        );
      };
  for (const auto &command : commands) {
    switch (command.type) {
    case MacInputIndicatorCatPathCommandType::Move: {
      const auto point =
          deformed(command.x1, command.y1);
      [path moveToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Line: {
      const auto point =
          deformed(command.x1, command.y1);
      [path lineToPoint:NSMakePoint(point.x, point.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Cubic: {
      const auto control1 =
          deformed(command.x1, command.y1);
      const auto control2 =
          deformed(command.x2, command.y2);
      const auto point =
          deformed(command.x3, command.y3);
      [path curveToPoint:NSMakePoint(point.x, point.y)
          controlPoint1:NSMakePoint(control1.x, control1.y)
          controlPoint2:NSMakePoint(control2.x, control2.y)];
      break;
    }
    case MacInputIndicatorCatPathCommandType::Close:
      [path closePath];
      break;
    }
  }
  return path;
}

NSBitmapImageRep *pixelBitmap(
    int scale,
    int paddingPoints
)
{
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  return [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:nil
                    pixelsWide:
                        static_cast<NSInteger>(
                            std::lround(
                                style.width +
                                paddingPoints * 2.0
                            )
                        ) * scale
                    pixelsHigh:
                        static_cast<NSInteger>(
                            std::lround(
                                style.height +
                                paddingPoints * 2.0
                            )
                        ) * scale
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
}

NSBitmapImageRep *canvasPixelBitmap(
    int scale,
    int paddingPoints
)
{
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  return [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:nil
                    pixelsWide:
                        static_cast<NSInteger>(
                            std::lround(
                                style.canvasWidth +
                                paddingPoints * 2.0
                            )
                        ) * scale
                    pixelsHigh:
                        static_cast<NSInteger>(
                            std::lround(
                                style.canvasHeight +
                                paddingPoints * 2.0
                            )
                        ) * scale
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
}

NSBitmapImageRep *catBodyBitmap(
    const InputIndicatorCatPose &pose, const MacInputIndicatorCatArtwork &artwork,
    const InputIndicatorCatIdleTailFrame &tailFrame, bool facesRight, int scale, int paddingPoints, bool includeStroke,
    const InputIndicatorCatStartleFrame &startleFrame = {},
    double bodyHeadingRadians = std::numeric_limits<double>::quiet_NaN(), bool canvas = false, double facingScaleX = 1,
    bool includeGlow = false,
    deskflow::input::InputIndicatorSource glowSource = deskflow::input::InputIndicatorSource::LatinABC,
    std::optional<MacInputIndicatorRgb> bodyColor = std::nullopt, double bodyAlpha = 1.0,
    const InputIndicatorCatIdleLookBackFrame &lookBackFrame = {},
    const InputIndicatorCatPoseTransitionFrame transitionFrame = {}
)
{
  const double effectiveHeading =
      std::isfinite(bodyHeadingRadians)
          ? bodyHeadingRadians
          : facesRight ? 0 : M_PI;
  NSBitmapImageRep *bitmap =
      canvas
          ? canvasPixelBitmap(scale, paddingPoints)
          : pixelBitmap(scale, paddingPoints);
  if (!bitmap) {
    return nil;
  }
  NSGraphicsContext *graphics =
      [NSGraphicsContext
          graphicsContextWithBitmapImageRep:bitmap];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:graphics];
  CGContextRef context = [graphics CGContext];
  CGContextSaveGState(context);
  CGContextScaleCTM(context, scale, scale);
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  CGContextTranslateCTM(
      context,
      paddingPoints +
          (canvas ? style.canvasOffsetX : 0),
      paddingPoints +
          (canvas ? style.canvasOffsetY : 0)
  );
  const auto displayOrigin =
      macInputIndicatorDisplayPoint({});
  CGContextTranslateCTM(
      context, displayOrigin.x, displayOrigin.y
  );
  CGContextScaleCTM(
      context,
      macInputIndicatorPanelStyle().visualScale,
      macInputIndicatorPanelStyle().visualScale
  );
  NSBezierPath *far = [NSBezierPath bezierPath];
  NSBezierPath *near = [NSBezierPath bezierPath];
  NSBezierPath *movingFar = nil;
  NSBezierPath *idleFar = nil;
  NSBezierPath *movingNear = nil;
  NSBezierPath *idleNear = nil;
  NSBezierPath *transitionBridge = nil;
  bool movingEndpoint = false;
  bool idleEndpoint = false;
  if (transitionFrame.active) {
    movingEndpoint = transitionFrame.idleWeight <= 1e-9;
    idleEndpoint = transitionFrame.idleWeight >= 1.0 - 1e-9;
    const auto movingPose = inputIndicatorCatPose(transitionFrame.movingState, transitionFrame.movingPhase, false);
    const auto movingArtwork = macInputIndicatorCatArtwork(movingPose.artworkFrame);
    const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
    const auto idleArtwork = macInputIndicatorCatArtwork(idlePose.artworkFrame);
    const InputIndicatorCatIdleTailFrame transitionTail;
    movingFar = artworkPath(
        movingPose, movingArtwork.far, transitionTail, startleFrame, InputIndicatorCatArtworkPart::Far, facesRight,
        facingScaleX, effectiveHeading, {}, &transitionFrame, false
    );
    idleFar = artworkPath(
        idlePose, idleArtwork.far, transitionTail, startleFrame, InputIndicatorCatArtworkPart::Far, facesRight,
        facingScaleX, effectiveHeading, {}, &transitionFrame, true
    );
    movingNear = artworkPath(
        movingPose, movingArtwork.near, transitionTail, startleFrame, InputIndicatorCatArtworkPart::Near, facesRight,
        facingScaleX, effectiveHeading, {}, &transitionFrame, false
    );
    idleNear = artworkPath(
        idlePose, idleArtwork.near, transitionTail, startleFrame, InputIndicatorCatArtworkPart::Near, facesRight,
        facingScaleX, effectiveHeading, {}, &transitionFrame, true
    );
    if (!idleEndpoint) {
      [far appendBezierPath:movingFar];
      [near appendBezierPath:movingNear];
    }
    if (!movingEndpoint) {
      [far appendBezierPath:idleFar];
      [near appendBezierPath:idleNear];
    }
    if (!movingEndpoint && !idleEndpoint) {
      transitionBridge = catPoseTransitionBridge(
          movingPose, idlePose, transitionTail, startleFrame, facesRight, facingScaleX, effectiveHeading,
          transitionFrame
      );
      [near appendBezierPath:transitionBridge];
    }
  } else {
    far = artworkPath(
        pose, artwork.far, tailFrame, startleFrame, InputIndicatorCatArtworkPart::Far, facesRight, facingScaleX,
        effectiveHeading, lookBackFrame
    );
    near = artworkPath(
        pose, artwork.near, tailFrame, startleFrame, InputIndicatorCatArtworkPart::Near, facesRight, facingScaleX,
        effectiveHeading, lookBackFrame
    );
  }
  if (includeGlow &&
      startleFrame.active &&
      startleFrame.haloAlpha > 0) {
    NSBezierPath *halo =
        [NSBezierPath bezierPath];
    [halo appendBezierPath:far];
    [halo appendBezierPath:near];
    NSAffineTransform *haloTransform =
        [NSAffineTransform transform];
    [haloTransform translateXBy:15 yBy:14];
    [haloTransform scaleXBy:startleFrame.haloScale
                        yBy:startleFrame.haloScale];
    [haloTransform translateXBy:-15 yBy:-14];
    [halo transformUsingAffineTransform:haloTransform];
    const auto color =
        macInputIndicatorGlyphColor(
            glowSource,
            InputIndicatorTone::Automatic
        );
    NSColor *haloColor =
        [NSColor colorWithSRGBRed:color.red
                             green:color.green
                              blue:color.blue
                             alpha:startleFrame.haloAlpha];
    NSShadow *haloShadow =
        [[NSShadow alloc] init];
    haloShadow.shadowOffset = NSMakeSize(0, 0);
    haloShadow.shadowBlurRadius = 2.2;
    haloShadow.shadowColor = haloColor;
    [NSGraphicsContext saveGraphicsState];
    [haloShadow set];
    [haloColor setFill];
    [halo fill];
    [NSGraphicsContext restoreGraphicsState];
    [haloShadow release];
  }
  NSColor *bodyFill =
      bodyColor
          ? [NSColor
                colorWithSRGBRed:bodyColor->red
                           green:bodyColor->green
                            blue:bodyColor->blue
                           alpha:bodyAlpha]
          : [NSColor blackColor];
  [bodyFill setFill];
  if (includeStroke && transitionFrame.active && !movingEndpoint && !idleEndpoint) {
    NSBezierPath *outline = [NSBezierPath bezierPath];
    [outline appendBezierPath:far];
    [outline appendBezierPath:near];
    [[NSColor blackColor] setStroke];
    [outline setLineWidth:0.55];
    [outline setLineJoinStyle:NSLineJoinStyleRound];
    [outline stroke];
    [outline stroke];
    [outline stroke];
  } else if (includeStroke && (!transitionFrame.active || movingEndpoint || idleEndpoint)) {
    [[NSColor blackColor] setStroke];
    [near setLineWidth:0.55];
    [far setLineWidth:0.55];
    [near setLineJoinStyle:NSLineJoinStyleRound];
    [far setLineJoinStyle:NSLineJoinStyleRound];
    [near stroke];
    [far stroke];
  }
  if (transitionFrame.active && !movingEndpoint && !idleEndpoint) {
    [movingNear fill];
    [idleNear fill];
    [movingFar fill];
    [idleFar fill];
    [transitionBridge fill];
  } else {
    [near fill];
    [far fill];
  }
  CGContextRestoreGState(context);
  [NSGraphicsContext restoreGraphicsState];
  return bitmap;
}

NSBitmapImageRep *catGlyphBitmap(
    const InputIndicatorCatPose &pose, InputIndicatorMotionState state, bool facesRight, int scale, int paddingPoints,
    deskflow::input::InputIndicatorSource source = deskflow::input::InputIndicatorSource::LatinABC,
    double bodyHeadingRadians = std::numeric_limits<double>::quiet_NaN(), bool canvas = false, double facingScaleX = 1,
    const InputIndicatorCatPoseTransitionFrame transitionFrame = {}
)
{
  const double effectiveHeading =
      std::isfinite(bodyHeadingRadians)
          ? bodyHeadingRadians
          : facesRight ? 0 : M_PI;
  NSString *label =
      source ==
              deskflow::input::InputIndicatorSource::Korean2Set
          ? @"한"
          : @"A";
  const InputIndicatorCatIdleTailFrame tail;
  const InputIndicatorCatStartleFrame startle;
  InputIndicatorRect logicalTarget = pose.innerLanguageBounds;
  InputIndicatorPoint center;
  if (transitionFrame.active) {
    const auto movingPose = inputIndicatorCatPose(transitionFrame.movingState, transitionFrame.movingPhase, false);
    const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
    center = catPoseTransitionGlyphCenter(
        movingPose, idlePose, tail, startle, facesRight, facingScaleX, effectiveHeading, transitionFrame
    );
    const double glyphScale = 1.0 - 0.10 * std::sin(M_PI * std::clamp(transitionFrame.idleWeight, 0.0, 1.0));
    const double glyphWidth = logicalTarget.width * glyphScale;
    const double glyphHeight = logicalTarget.height * glyphScale;
    logicalTarget = {
        .x = center.x - glyphWidth / 2.0,
        .y = center.y - glyphHeight / 2.0,
        .width = glyphWidth,
        .height = glyphHeight,
    };
  } else {
    center = inputIndicatorCatBodyPoint(
        {
            .x = pose.innerLanguageBounds.x + pose.innerLanguageBounds.width / 2.0,
            .y = pose.innerLanguageBounds.y + pose.innerLanguageBounds.height / 2.0,
        },
        facesRight, facingScaleX, effectiveHeading
    );
  }
  auto target = macInputIndicatorDisplayRect(logicalTarget);
  const auto displayCenter =
      macInputIndicatorDisplayPoint(center);
  target.x = displayCenter.x - target.width / 2.0;
  target.y = displayCenter.y - target.height / 2.0;
  if (canvas) {
    const auto style =
        macInputIndicatorPanelStyle(
            InputIndicatorCompanion::Cat
        );
    target.x += style.canvasOffsetX;
    target.y += style.canvasOffsetY;
  }
  target.x += paddingPoints;
  target.y += paddingPoints;
  const auto preference = [&]() {
    if (!transitionFrame.active) {
      return macInputIndicatorDisplayLabelPreference(source, state);
    }
    const auto logical = macInputIndicatorCatPoseTransitionLabelPreference(source, transitionFrame);
    const double visualScale = macInputIndicatorPanelStyle().visualScale;
    return MacInputIndicatorLabelPreference{
        .pointSize = logical.pointSize * visualScale,
        .minimumPointSize = logical.minimumPointSize * visualScale,
    };
  }();
  double pointSize = preference.pointSize;
  std::optional<MacInputIndicatorLabelLayout> layout;
  NSFont *font = nil;
  for (int attempt = 0; attempt < 5; ++attempt) {
    font =
        [NSFont systemFontOfSize:pointSize
                          weight:NSFontWeightSemibold];
    const auto measured =
        macInputIndicatorCoreTextLabelMeasurement(
            label, font
        );
    if (!measured) {
      return nil;
    }
    layout = macInputIndicatorFitLabelInkLayout(
        pointSize,
        preference.minimumPointSize,
        target,
        measured->ink
    );
    if (!layout) {
      return nil;
    }
    if (std::abs(
            layout->fontSize - pointSize
        ) < 0.01) {
      font =
          [NSFont systemFontOfSize:layout->fontSize
                            weight:NSFontWeightSemibold];
      break;
    }
    pointSize = layout->fontSize;
  }
  if (!layout || !font) {
    return nil;
  }

  NSBitmapImageRep *bitmap =
      canvas
          ? canvasPixelBitmap(scale, paddingPoints)
          : pixelBitmap(scale, paddingPoints);
  if (!bitmap) {
    return nil;
  }
  NSGraphicsContext *graphics =
      [NSGraphicsContext
          graphicsContextWithBitmapImageRep:bitmap];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:graphics];
  CGContextRef context = [graphics CGContext];
  CGContextSaveGState(context);
  CGContextScaleCTM(context, scale, scale);
  macInputIndicatorDrawCoreTextLabel(
      context,
      label,
      font,
      [NSColor blackColor],
      *layout
  );
  CGContextRestoreGState(context);
  [NSGraphicsContext restoreGraphicsState];
  return bitmap;
}

NSBitmapImageRep *companionBodyBitmap(
    InputIndicatorCompanion companion,
    InputIndicatorMotionState motionState,
    double motionPhase,
    const InputIndicatorCompanionIdleFrame &idleFrame,
    const InputIndicatorCompanionStartleFrame &startleFrame,
    bool facesRight,
    int scale,
    int paddingPoints,
    bool includeStroke,
    double bodyHeadingRadians = 0,
    double facingScaleX = 1,
    bool includeGlow = false,
    deskflow::input::InputIndicatorSource glowSource =
        deskflow::input::InputIndicatorSource::LatinABC,
    std::optional<MacInputIndicatorRgb> bodyColor =
        std::nullopt,
    double bodyAlpha = 1.0
)
{
  NSBitmapImageRep *bitmap =
      canvasPixelBitmap(scale, paddingPoints);
  if (!bitmap) {
    return nil;
  }
  NSGraphicsContext *graphics =
      [NSGraphicsContext
          graphicsContextWithBitmapImageRep:bitmap];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:graphics];
  CGContextRef context = [graphics CGContext];
  CGContextSaveGState(context);
  CGContextScaleCTM(context, scale, scale);
  const auto style =
      macInputIndicatorPanelStyle(companion);
  CGContextTranslateCTM(
      context,
      paddingPoints + style.canvasOffsetX,
      paddingPoints + style.canvasOffsetY
  );
  const auto displayOrigin =
      macInputIndicatorDisplayPoint({});
  CGContextTranslateCTM(
      context, displayOrigin.x, displayOrigin.y
  );
  CGContextScaleCTM(
      context,
      style.visualScale,
      style.visualScale
  );
  const auto artwork =
      companion ==
              InputIndicatorCompanion::Dog
          ? macInputIndicatorDogArtwork()
          : macInputIndicatorTurtleArtwork();
  NSBezierPath *silhouette =
      companionArtworkPath(
          companion,
          artwork.silhouette,
          motionState,
          motionPhase,
          idleFrame,
          startleFrame,
          facesRight,
          facingScaleX,
          bodyHeadingRadians
      );
  if (includeGlow &&
      startleFrame.active &&
      startleFrame.haloAlpha > 0) {
    NSBezierPath *halo =
        [silhouette copy];
    NSAffineTransform *haloTransform =
        [NSAffineTransform transform];
    [haloTransform translateXBy:15 yBy:14];
    [haloTransform scaleXBy:startleFrame.haloScale
                        yBy:startleFrame.haloScale];
    [haloTransform translateXBy:-15 yBy:-14];
    [halo transformUsingAffineTransform:haloTransform];
    const auto color =
        macInputIndicatorGlyphColor(
            glowSource,
            InputIndicatorTone::Automatic
        );
    NSColor *haloColor =
        [NSColor colorWithSRGBRed:color.red
                             green:color.green
                              blue:color.blue
                             alpha:startleFrame.haloAlpha];
    NSShadow *haloShadow =
        [[NSShadow alloc] init];
    haloShadow.shadowOffset = NSMakeSize(0, 0);
    haloShadow.shadowBlurRadius = 2.2;
    haloShadow.shadowColor = haloColor;
    [NSGraphicsContext saveGraphicsState];
    [haloShadow set];
    [haloColor setFill];
    [halo fill];
    [NSGraphicsContext restoreGraphicsState];
    [haloShadow release];
    [halo release];
  }
  NSColor *bodyFill =
      bodyColor
          ? [NSColor
                colorWithSRGBRed:bodyColor->red
                           green:bodyColor->green
                            blue:bodyColor->blue
                           alpha:bodyAlpha]
          : [NSColor blackColor];
  [bodyFill setFill];
  if (includeStroke) {
    [[NSColor blackColor] setStroke];
    [silhouette setLineWidth:0.55];
    [silhouette setLineJoinStyle:NSLineJoinStyleRound];
    [silhouette stroke];
  }
  [silhouette fill];
  CGContextRestoreGState(context);
  [NSGraphicsContext restoreGraphicsState];
  return bitmap;
}

NSBitmapImageRep *companionGlyphBitmap(
    InputIndicatorCompanion companion,
    InputIndicatorMotionState state,
    deskflow::input::InputIndicatorSource source,
    bool facesRight,
    int scale,
    int paddingPoints,
    double bodyHeadingRadians = 0,
    double facingScaleX = 1
)
{
  NSString *label =
      source ==
              deskflow::input::InputIndicatorSource::Korean2Set
          ? @"한"
          : @"A";
  const auto artwork =
      companion ==
              InputIndicatorCompanion::Dog
          ? macInputIndicatorDogArtwork()
          : macInputIndicatorTurtleArtwork();
  const auto innerBounds =
      artwork.innerLanguageBounds;
  const auto center =
      inputIndicatorCompanionBodyPoint(
          companion,
          {
              .x = innerBounds.x +
                  innerBounds.width / 2.0,
              .y = innerBounds.y +
                  innerBounds.height / 2.0,
          },
          facesRight,
          facingScaleX,
          bodyHeadingRadians
      );
  auto target =
      macInputIndicatorDisplayRect(innerBounds);
  const auto displayCenter =
      macInputIndicatorDisplayPoint(center);
  target.x =
      displayCenter.x - target.width / 2.0;
  target.y =
      displayCenter.y - target.height / 2.0;
  const auto style =
      macInputIndicatorPanelStyle(companion);
  target.x +=
      style.canvasOffsetX + paddingPoints;
  target.y +=
      style.canvasOffsetY + paddingPoints;
  const auto preference =
      macInputIndicatorDisplayLabelPreference(
          source, state
      );
  double pointSize = preference.pointSize;
  std::optional<MacInputIndicatorLabelLayout> layout;
  NSFont *font = nil;
  for (int attempt = 0;
       attempt < 5;
       ++attempt) {
    font =
        [NSFont systemFontOfSize:pointSize
                          weight:NSFontWeightSemibold];
    const auto measured =
        macInputIndicatorCoreTextLabelMeasurement(
            label, font
        );
    if (!measured) {
      return nil;
    }
    layout =
        macInputIndicatorFitLabelInkLayout(
            pointSize,
            preference.minimumPointSize,
            target,
            measured->ink
        );
    if (!layout) {
      return nil;
    }
    if (std::abs(
            layout->fontSize - pointSize
        ) < 0.01) {
      font =
          [NSFont systemFontOfSize:layout->fontSize
                            weight:NSFontWeightSemibold];
      break;
    }
    pointSize = layout->fontSize;
  }
  if (!layout || !font) {
    return nil;
  }
  NSBitmapImageRep *bitmap =
      canvasPixelBitmap(scale, paddingPoints);
  if (!bitmap) {
    return nil;
  }
  NSGraphicsContext *graphics =
      [NSGraphicsContext
          graphicsContextWithBitmapImageRep:bitmap];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:graphics];
  CGContextRef context = [graphics CGContext];
  CGContextSaveGState(context);
  CGContextScaleCTM(context, scale, scale);
  macInputIndicatorDrawCoreTextLabel(
      context,
      label,
      font,
      [NSColor blackColor],
      *layout
  );
  CGContextRestoreGState(context);
  [NSGraphicsContext restoreGraphicsState];
  return bitmap;
}

NSBitmapImageRep *clippedGlyphBitmap(
    NSBitmapImageRep *glyph,
    NSBitmapImageRep *body
)
{
  if (!glyph || !body ||
      glyph.pixelsWide != body.pixelsWide ||
      glyph.pixelsHigh != body.pixelsHigh) {
    return nil;
  }
  NSBitmapImageRep *clipped =
      [glyph copy];
  if (!clipped) {
    return nil;
  }
  for (NSInteger y = 0;
       y < glyph.pixelsHigh;
       ++y) {
    for (NSInteger x = 0;
         x < glyph.pixelsWide;
         ++x) {
      const NSColor *glyphColor =
          [glyph colorAtX:x y:y];
      const double clipAlpha =
          [body colorAtX:x y:y]
              .alphaComponent;
      [clipped
          setColor:[glyphColor
              colorWithAlphaComponent:
                  glyphColor.alphaComponent *
                  clipAlpha]
              atX:x
                y:y];
    }
  }
  return clipped;
}

struct CatPixelDifference
{
  int tail = 0;
  int nonTail = 0;
};

CatPixelDifference catPixelDifference(
    NSBitmapImageRep *from,
    NSBitmapImageRep *to,
    NSInteger tailBoundaryX
)
{
  CatPixelDifference difference;
  for (NSInteger y = 0; y < from.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < from.pixelsWide; ++x) {
      const double fromAlpha =
          [from colorAtX:x y:y].alphaComponent;
      const double toAlpha =
          [to colorAtX:x y:y].alphaComponent;
      if (std::abs(fromAlpha - toAlpha) <= 0.02) {
        continue;
      }
      if (x < tailBoundaryX) {
        ++difference.tail;
      } else {
        ++difference.nonTail;
      }
    }
  }
  return difference;
}

CatPixelDifference catTailSwayPixelDifference(
    NSBitmapImageRep *from,
    NSBitmapImageRep *to,
    NSInteger tailBoundaryY
)
{
  CatPixelDifference difference;
  for (NSInteger y = 0;
       y < from.pixelsHigh;
       ++y) {
    for (NSInteger x = 0;
         x < from.pixelsWide;
         ++x) {
      const double fromAlpha =
          [from colorAtX:x y:y].alphaComponent;
      const double toAlpha =
          [to colorAtX:x y:y].alphaComponent;
      if (std::abs(
              fromAlpha - toAlpha
          ) <= 0.02) {
        continue;
      }
      if (y >= tailBoundaryY) {
        ++difference.tail;
      } else {
        ++difference.nonTail;
      }
    }
  }
  return difference;
}

int bitmapChangedPixels(
    NSBitmapImageRep *from,
    NSBitmapImageRep *to
)
{
  int changed = 0;
  for (NSInteger y = 0; y < from.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < from.pixelsWide; ++x) {
      const double fromAlpha =
          [from colorAtX:x y:y].alphaComponent;
      const double toAlpha =
          [to colorAtX:x y:y].alphaComponent;
      if (std::abs(fromAlpha - toAlpha) > 0.02) {
        ++changed;
      }
    }
  }
  return changed;
}

int bitmapChangedPixelsInRect(
    NSBitmapImageRep *from, NSBitmapImageRep *to, const InputIndicatorRect &canvasRect, int scale, int paddingPoints
)
{
  const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
  const NSInteger left =
      static_cast<NSInteger>(std::floor((paddingPoints + style.canvasOffsetX + canvasRect.x) * scale));
  const NSInteger logicalBottom =
      static_cast<NSInteger>(std::floor((paddingPoints + style.canvasOffsetY + canvasRect.y) * scale));
  const NSInteger right =
      static_cast<NSInteger>(std::ceil((paddingPoints + style.canvasOffsetX + canvasRect.x + canvasRect.width) * scale)
      );
  const NSInteger logicalTop =
      static_cast<NSInteger>(std::ceil((paddingPoints + style.canvasOffsetY + canvasRect.y + canvasRect.height) * scale)
      );
  const NSInteger bottom = from.pixelsHigh - logicalTop;
  const NSInteger top = from.pixelsHigh - logicalBottom;
  int changed = 0;
  for (NSInteger y = std::max<NSInteger>(bottom, 0); y < std::min<NSInteger>(top, from.pixelsHigh); ++y) {
    for (NSInteger x = std::max<NSInteger>(left, 0); x < std::min<NSInteger>(right, from.pixelsWide); ++x) {
      const double alphaDifference =
          std::abs([from colorAtX:x y:y].alphaComponent - [to colorAtX:x y:y].alphaComponent);
      if (alphaDifference > 0.02) {
        ++changed;
      }
    }
  }
  return changed;
}

struct CatOutlineMetrics
{
  double p10Alpha = 0;
  double thicknessRatio = 0;
  int connectedComponents = 0;
};

int bitmapBoundaryPixels(NSBitmapImageRep *bitmap)
{
  int count = 0;
  for (NSInteger y = 1; y < bitmap.pixelsHigh - 1; ++y) {
    for (NSInteger x = 1; x < bitmap.pixelsWide - 1; ++x) {
      if ([bitmap colorAtX:x y:y].alphaComponent <= 0.02) {
        continue;
      }
      bool boundary = false;
      for (NSInteger dy = -1; dy <= 1 && !boundary; ++dy) {
        for (NSInteger dx = -1; dx <= 1; ++dx) {
          if ([bitmap colorAtX:x + dx y:y + dy].alphaComponent <= 0.02) {
            boundary = true;
            break;
          }
        }
      }
      if (boundary) {
        ++count;
      }
    }
  }
  return count;
}

int bitmapConnectedComponents(NSBitmapImageRep *bitmap)
{
  std::vector<unsigned char> visited(static_cast<size_t>(bitmap.pixelsWide * bitmap.pixelsHigh));
  int components = 0;
  const auto offset = [bitmap](NSInteger x, NSInteger y) { return static_cast<size_t>(y * bitmap.pixelsWide + x); };
  for (NSInteger y = 0; y < bitmap.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < bitmap.pixelsWide; ++x) {
      if (visited[offset(x, y)] || [bitmap colorAtX:x y:y].alphaComponent <= 0.02) {
        continue;
      }
      ++components;
      std::vector<InputIndicatorPoint> pending{{
          static_cast<double>(x),
          static_cast<double>(y),
      }};
      visited[offset(x, y)] = 1;
      while (!pending.empty()) {
        const auto point = pending.back();
        pending.pop_back();
        const NSInteger px = static_cast<NSInteger>(point.x);
        const NSInteger py = static_cast<NSInteger>(point.y);
        for (NSInteger dy = -1; dy <= 1; ++dy) {
          for (NSInteger dx = -1; dx <= 1; ++dx) {
            const NSInteger nx = px + dx;
            const NSInteger ny = py + dy;
            if (nx < 0 || ny < 0 || nx >= bitmap.pixelsWide || ny >= bitmap.pixelsHigh || visited[offset(nx, ny)] ||
                [bitmap colorAtX:nx y:ny].alphaComponent <= 0.02) {
              continue;
            }
            visited[offset(nx, ny)] = 1;
            pending.push_back({
                static_cast<double>(nx),
                static_cast<double>(ny),
            });
          }
        }
      }
    }
  }
  return components;
}

CatOutlineMetrics catOutlineMetrics(NSBitmapImageRep *filled, NSBitmapImageRep *stroked)
{
  if (!filled || !stroked || filled.pixelsWide != stroked.pixelsWide || filled.pixelsHigh != stroked.pixelsHigh) {
    qFatal("outline comparison requires equal bitmaps");
  }
  std::vector<double> outlineAlpha;
  for (NSInteger y = 0; y < filled.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < filled.pixelsWide; ++x) {
      const NSColor *before = [filled colorAtX:x y:y];
      const NSColor *after = [stroked colorAtX:x y:y];
      const double colorDelta =
          std::abs(before.redComponent * before.alphaComponent - after.redComponent * after.alphaComponent) +
          std::abs(before.greenComponent * before.alphaComponent - after.greenComponent * after.alphaComponent) +
          std::abs(before.blueComponent * before.alphaComponent - after.blueComponent * after.alphaComponent);
      if (colorDelta > 0.02 || std::abs(before.alphaComponent - after.alphaComponent) > 0.02) {
        outlineAlpha.push_back(after.alphaComponent);
      }
    }
  }
  std::sort(outlineAlpha.begin(), outlineAlpha.end());
  const int boundary = bitmapBoundaryPixels(filled);
  return {
      .p10Alpha = outlineAlpha.empty() ? 0 : outlineAlpha[static_cast<size_t>(outlineAlpha.size() * 0.10)],
      .thicknessRatio = boundary > 0 ? static_cast<double>(outlineAlpha.size()) / boundary : 0,
      .connectedComponents = bitmapConnectedComponents(filled),
  };
}

constexpr std::array<double, 14> kCatTransitionReviewSamples{
    0.0, 0.0625, 0.125, 0.1875, 0.25, 0.3125, 0.375, 0.4375, 0.5, 0.5625, 0.625, 0.6875, 0.75, 1.0,
};

InputIndicatorCatPoseTransitionStep transitionStepAtSample(
    double progress, bool movingToIdle, InputIndicatorMotionState movingState = InputIndicatorMotionState::Walk,
    double movingPhase = 0.25
)
{
  const auto initial = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), movingToIdle ? movingState : InputIndicatorMotionState::Idle,
      movingToIdle ? movingPhase : 0, 0, false
  );
  const auto started = inputIndicatorCatPoseTransitionAdvance(
      initial.state, movingToIdle ? InputIndicatorMotionState::Idle : movingState, movingToIdle ? 0 : movingPhase, 0,
      false
  );
  return inputIndicatorCatPoseTransitionAdvance(
      started.state, movingToIdle ? InputIndicatorMotionState::Idle : movingState, movingToIdle ? 0 : movingPhase,
      progress * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
  );
}

int bitmapPremultipliedColorDifferencePixels(
    NSBitmapImageRep *from,
    NSBitmapImageRep *to
)
{
  if (!from || !to ||
      from.pixelsWide != to.pixelsWide ||
      from.pixelsHigh != to.pixelsHigh) {
    qFatal("raster color comparison requires equal bitmaps");
  }
  int changed = 0;
  for (NSInteger y = 0;
       y < from.pixelsHigh;
       ++y) {
    for (NSInteger x = 0;
         x < from.pixelsWide;
         ++x) {
      const NSColor *left =
          [from colorAtX:x y:y];
      const NSColor *right =
          [to colorAtX:x y:y];
      const double difference =
          std::abs(
              left.redComponent *
                  left.alphaComponent -
              right.redComponent *
                  right.alphaComponent
          ) +
          std::abs(
              left.greenComponent *
                  left.alphaComponent -
              right.greenComponent *
                  right.alphaComponent
          ) +
          std::abs(
              left.blueComponent *
                  left.alphaComponent -
              right.blueComponent *
                  right.alphaComponent
          );
      if (difference > 0.01) {
        ++changed;
      }
    }
  }
  return changed;
}

bool pixelMatchesBodyColor(
    const NSColor *pixel,
    MacInputIndicatorRgb expected,
    double alpha
)
{
  if (!pixel) {
    return false;
  }
  constexpr double channelTolerance =
      2.0 / 255.0;
  return
      std::abs(
          pixel.redComponent - expected.red
      ) <= channelTolerance &&
      std::abs(
          pixel.greenComponent - expected.green
      ) <= channelTolerance &&
      std::abs(
          pixel.blueComponent - expected.blue
      ) <= channelTolerance &&
      std::abs(
          pixel.alphaComponent - alpha
      ) <= 0.01;
}

InputIndicatorRect bitmapAlphaBounds(
    NSBitmapImageRep *bitmap
)
{
  NSInteger left = bitmap.pixelsWide;
  NSInteger right = -1;
  NSInteger bottom = bitmap.pixelsHigh;
  NSInteger top = -1;
  for (NSInteger y = 0; y < bitmap.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < bitmap.pixelsWide; ++x) {
      if ([bitmap colorAtX:x y:y].alphaComponent <=
          0.02) {
        continue;
      }
      left = std::min(left, x);
      right = std::max(right, x);
      bottom = std::min(bottom, y);
      top = std::max(top, y);
    }
  }
  if (right < left || top < bottom) {
    return {};
  }
  return {
      .x = static_cast<double>(left),
      .y = static_cast<double>(bottom),
      .width =
          static_cast<double>(right - left + 1),
      .height =
          static_cast<double>(top - bottom + 1),
  };
}

InputIndicatorRect bitmapAlphaBoundsOnFacingHalf(
    NSBitmapImageRep *bitmap,
    const InputIndicatorRect &fullBounds,
    bool facesRight
)
{
  const NSInteger divider =
      static_cast<NSInteger>(std::lround(
          fullBounds.x + fullBounds.width / 2.0
      ));
  const NSInteger start =
      facesRight ? divider : 0;
  const NSInteger end =
      facesRight ? bitmap.pixelsWide : divider + 1;
  NSInteger left = bitmap.pixelsWide;
  NSInteger right = -1;
  NSInteger bottom = bitmap.pixelsHigh;
  NSInteger top = -1;
  for (NSInteger y = 0; y < bitmap.pixelsHigh; ++y) {
    for (NSInteger x = start; x < end; ++x) {
      if ([bitmap colorAtX:x y:y].alphaComponent <=
          0.02) {
        continue;
      }
      left = std::min(left, x);
      right = std::max(right, x);
      bottom = std::min(bottom, y);
      top = std::max(top, y);
    }
  }
  if (right < left || top < bottom) {
    return {};
  }
  return {
      .x = static_cast<double>(left),
      .y = static_cast<double>(bottom),
      .width =
          static_cast<double>(right - left + 1),
      .height =
          static_cast<double>(top - bottom + 1),
  };
}

NSView *catPanelView()
{
  Class panelClass =
      NSClassFromString(@"DeskflowInputIndicatorPanel");
  if (!panelClass) {
    return nil;
  }
  for (NSWindow *candidate in NSApp.windows) {
    if ([candidate isKindOfClass:panelClass] &&
        candidate.visible) {
      return candidate.contentView;
    }
  }
  return nil;
}

NSInteger catPanelCount()
{
  Class panelClass = NSClassFromString(@"DeskflowInputIndicatorPanel");
  if (!panelClass) {
    return 0;
  }
  NSInteger count = 0;
  for (NSWindow *candidate in NSApp.windows) {
    if ([candidate isKindOfClass:panelClass]) {
      ++count;
    }
  }
  return count;
}

NSBitmapImageRep *catPartMask(
    const InputIndicatorCatPose &pose, const InputIndicatorCatIdleTailFrame &tailFrame, int pixelScale,
    double idleScale, bool nearPart, bool facesRight = true, double bodyHeadingRadians = 0,
    bool legacyFar = false, bool legacyNear = false
)
{
  const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
  const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, idleScale);
  NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:nil
                    pixelsWide:static_cast<NSInteger>(std::lround(style.canvasWidth)) * pixelScale
                    pixelsHigh:static_cast<NSInteger>(std::lround(style.canvasHeight)) * pixelScale
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
  if (!bitmap) {
    return nil;
  }
  NSGraphicsContext *graphics = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:graphics];
  CGContextRef context = [graphics CGContext];
  CGContextSaveGState(context);
  CGContextScaleCTM(context, pixelScale, pixelScale);
  const auto displayOrigin = macInputIndicatorDisplayPoint({}, idleScale);
  CGContextTranslateCTM(context, displayOrigin.x + style.canvasOffsetX, displayOrigin.y + style.canvasOffsetY);
  CGContextScaleCTM(context, style.visualScale, style.visualScale);
  NSBezierPath *part = nil;
  if (nearPart) {
    std::span<const MacInputIndicatorCatPathCommand>
        legacyNearCommands = kCatIdleNeutralNearCommands;
    if (pose.artworkFrame ==
        InputIndicatorCatArtworkFrame::IdleRise) {
      legacyNearCommands = kCatIdleRiseNearCommands;
    } else if (
        pose.artworkFrame ==
        InputIndicatorCatArtworkFrame::IdleFall) {
      legacyNearCommands = kCatIdleFallNearCommands;
    }
    part = legacyNear
        ? artworkPath(
              legacyNearCommands,
              {},
              facesRight,
              1,
              bodyHeadingRadians
          )
        : artworkPath(
              pose,
              artwork.near,
              tailFrame,
              {},
              InputIndicatorCatArtworkPart::Near,
              facesRight,
              1,
              bodyHeadingRadians
          );
  } else if (legacyFar) {
    part = artworkPath(
        artwork.far,
        {},
        facesRight,
        1,
        bodyHeadingRadians
    );
  } else {
    part = artworkPath(
        pose,
        artwork.far,
        tailFrame,
        {},
        InputIndicatorCatArtworkPart::Far,
        facesRight,
        1,
        bodyHeadingRadians
    );
  }
  [[NSColor blackColor] setFill];
  [part fill];
  CGContextRestoreGState(context);
  [NSGraphicsContext restoreGraphicsState];
  return bitmap;
}

std::optional<InputIndicatorPoint> catFarNearOverlapPixel(
    const InputIndicatorCatPose &pose, const InputIndicatorCatIdleTailFrame &tailFrame, int pixelScale, double idleScale
)
{
  NSBitmapImageRep *far = catPartMask(pose, tailFrame, pixelScale, idleScale, false);
  NSBitmapImageRep *near = catPartMask(pose, tailFrame, pixelScale, idleScale, true);
  if (!far || !near) {
    [far release];
    [near release];
    return std::nullopt;
  }
  const auto labelBounds =
      macInputIndicatorCanvasRect(
          pose.innerLanguageBounds,
          InputIndicatorCompanion::Cat,
          idleScale
      );
  std::optional<InputIndicatorPoint> result;
  double bestInteriorScore = 0;
  for (NSInteger y = 0; y < far.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < far.pixelsWide; ++x) {
      const double overlapAlpha = std::min([far colorAtX:x y:y].alphaComponent, [near colorAtX:x y:y].alphaComponent);
      double interiorScore = 0;
      for (NSInteger dy = -1;
           dy <= 1;
           ++dy) {
        for (NSInteger dx = -1;
             dx <= 1;
             ++dx) {
          const NSInteger sampleX = x + dx;
          const NSInteger sampleY = y + dy;
          if (sampleX < 0 ||
              sampleX >= far.pixelsWide ||
              sampleY < 0 ||
              sampleY >= far.pixelsHigh) {
            continue;
          }
          interiorScore +=
              std::min(
                  [far colorAtX:sampleX y:sampleY]
                      .alphaComponent,
                  [near colorAtX:sampleX y:sampleY]
                      .alphaComponent
              );
        }
      }
      if (overlapAlpha <= 0.02 ||
          interiorScore <= 0.02) {
        continue;
      }
      const bool insideLabel =
          x >= labelBounds.x * pixelScale &&
          x <=
              (labelBounds.x +
               labelBounds.width) *
                  pixelScale &&
          y >= labelBounds.y * pixelScale &&
          y <=
              (labelBounds.y +
               labelBounds.height) *
                  pixelScale;
      if (insideLabel) {
        continue;
      }
      if (interiorScore >
          bestInteriorScore) {
        bestInteriorScore = interiorScore;
        result = InputIndicatorPoint{
            .x = static_cast<double>(x),
            .y = static_cast<double>(y),
        };
      }
    }
  }
  [far release];
  [near release];
  return bestInteriorScore > 0.5
      ? result
      : std::nullopt;
}

// The panel tests never read the live pointer. Deskflow parks the local pointer on the very edge of a screen while another computer is in
// use, and NSPointInRect is half open, so such a pointer is inside no screen. A fractional pointer also makes the whole point window origin
// that AppKit gives the panel differ from the exact target by up to a point. A fixed whole point position inside the first screen keeps the
// tests deterministic and independent of where the real pointer is.
NSPoint fixedPanelTestPointer()
{
  NSScreen *screen = NSScreen.screens.firstObject;
  const NSRect frame =
      screen ? screen.frame : NSMakeRect(0, 0, 1280, 800);
  return NSMakePoint(
      std::floor(NSMidX(frame)), std::floor(NSMidY(frame))
  );
}

} // namespace

void InputIndicatorGeometryTests::bottomRightOffsetsCursor()
{
  const auto result = positionInputIndicator(
      {.x = 400, .y = 500}, {.width = 40, .height = 28}, oneScreen(),
      InputIndicatorPosition::CursorBottomRight, 8, 8
  );

  QVERIFY(result.has_value());
  QCOMPARE(result->x, 408.0);
  QCOMPARE(result->y, 464.0);
}

void InputIndicatorGeometryTests::positionsFlipInsideScreen()
{
  const InputIndicatorSize badge{.width = 40, .height = 28};
  const auto bottom = positionInputIndicator(
      {.x = 1918, .y = 2}, badge, oneScreen(), InputIndicatorPosition::CursorBottomRight, 8, 8
  );
  QVERIFY(bottom.has_value());
  QCOMPARE(bottom->x, 1872.0);
  QCOMPARE(bottom->y, 8.0);

  const auto topLeft = positionInputIndicator(
      {.x = 2, .y = 1078}, badge, oneScreen(), InputIndicatorPosition::CursorTopLeft, 8, 8
  );
  QVERIFY(topLeft.has_value());
  QCOMPARE(topLeft->x, 8.0);
  QCOMPARE(topLeft->y, 1044.0);
}

void InputIndicatorGeometryTests::choosesScreenContainingCursor()
{
  const std::vector<InputIndicatorRect> screens{
      {.x = -1280, .y = 0, .width = 1280, .height = 800},
      {.x = 0, .y = 0, .width = 1920, .height = 1080},
  };
  const auto result = positionInputIndicator(
      {.x = -100, .y = 200}, {.width = 40, .height = 28}, screens,
      InputIndicatorPosition::CursorBottomRight, 8, 8
  );

  QVERIFY(result.has_value());
  QCOMPARE(result->x, -92.0);
  QCOMPARE(result->y, 164.0);
}

void InputIndicatorGeometryTests::everyPositionIsPointerRelative_data()
{
  QTest::addColumn<int>("position");
  QTest::addColumn<double>("x");
  QTest::addColumn<double>("y");

  QTest::newRow("bottom-right")
      << static_cast<int>(InputIndicatorPosition::CursorBottomRight)
      << 408.0 << 464.0;
  QTest::newRow("top-right")
      << static_cast<int>(InputIndicatorPosition::CursorTopRight)
      << 408.0 << 508.0;
  QTest::newRow("bottom-left")
      << static_cast<int>(InputIndicatorPosition::CursorBottomLeft)
      << 352.0 << 464.0;
  QTest::newRow("top-left")
      << static_cast<int>(InputIndicatorPosition::CursorTopLeft)
      << 352.0 << 508.0;
}

void InputIndicatorGeometryTests::everyPositionIsPointerRelative()
{
  QFETCH(int, position);
  QFETCH(double, x);
  QFETCH(double, y);

  const auto result = positionInputIndicator(
      {.x = 400, .y = 500},
      {.width = 40, .height = 28},
      oneScreen(),
      static_cast<InputIndicatorPosition>(position),
      8,
      8
  );

  QVERIFY(result.has_value());
  QCOMPARE(result->x, x);
  QCOMPARE(result->y, y);
}

void InputIndicatorGeometryTests::followApproachUsesExactRectangleSupportAtEightHeadings()
{
  const InputIndicatorPoint cursor{
      .x = 500,
      .y = 500,
  };
  const InputIndicatorSize badge{
      .width = 33,
      .height = 31,
  };
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  for (const double heading : headings) {
    const auto result =
        positionInputIndicator(
            cursor,
            badge,
            oneScreen(),
            InputIndicatorPosition::
                CursorFollowApproach,
            7,
            7,
            heading
        );
    QVERIFY(result);
    const InputIndicatorPoint direction{
        .x = std::cos(heading),
        .y = std::sin(heading),
    };
    const InputIndicatorPoint center{
        .x = result->x + badge.width / 2.0,
        .y = result->y + badge.height / 2.0,
    };
    const double support =
        std::abs(direction.x) *
            badge.width / 2.0 +
        std::abs(direction.y) *
            badge.height / 2.0;
    const InputIndicatorPoint supportPoint{
        .x = center.x +
            direction.x * support,
        .y = center.y +
            direction.y * support,
    };
    const double gap =
        std::hypot(
            cursor.x - supportPoint.x,
            cursor.y - supportPoint.y
        );
    QVERIFY(std::abs(gap - 7.0) < 1e-9);
    QVERIFY(
        (center.x - cursor.x) *
                direction.x +
            (center.y - cursor.y) *
                direction.y <
        0
    );
  }
}

void InputIndicatorGeometryTests::followApproachFallbackAndFixedModesStayCompatible()
{
  const InputIndicatorPoint cursor{
      .x = 400,
      .y = 500,
  };
  const InputIndicatorSize badge{
      .width = 33,
      .height = 31,
  };
  const InputIndicatorPosition fixedModes[] = {
      InputIndicatorPosition::CursorBottomRight,
      InputIndicatorPosition::CursorTopRight,
      InputIndicatorPosition::CursorBottomLeft,
      InputIndicatorPosition::CursorTopLeft,
  };
  for (const auto mode : fixedModes) {
    const auto original =
        positionInputIndicator(
            cursor, badge, oneScreen(),
            mode, 7, 7
        );
    const auto withHeading =
        positionInputIndicator(
            cursor, badge, oneScreen(),
            mode, 7, 7, 0.37
        );
    QVERIFY(original);
    QVERIFY(withHeading);
    QCOMPARE(original->x, withHeading->x);
    QCOMPARE(original->y, withHeading->y);
  }

  const auto bottomRight =
      positionInputIndicator(
          cursor,
          badge,
          oneScreen(),
          InputIndicatorPosition::
              CursorBottomRight,
          7,
          7
      );
  QVERIFY(bottomRight);
  const std::optional<double> invalidHeadings[] = {
      std::nullopt,
      std::numeric_limits<double>::quiet_NaN(),
      std::numeric_limits<double>::infinity(),
  };
  for (const auto heading : invalidHeadings) {
    const auto fallback =
        positionInputIndicator(
            cursor,
            badge,
            oneScreen(),
            InputIndicatorPosition::
                CursorFollowApproach,
            7,
            7,
            heading
        );
    QVERIFY(fallback);
    QCOMPARE(fallback->x, bottomRight->x);
    QCOMPARE(fallback->y, bottomRight->y);
  }
}

void InputIndicatorGeometryTests::followApproachClampsEveryScreenEdgeAndCorner()
{
  const InputIndicatorSize badge{
      .width = 33,
      .height = 31,
  };
  const std::vector<InputIndicatorRect> screens{{
      .x = 0,
      .y = 0,
      .width = 100,
      .height = 100,
  }};
  const struct
  {
    InputIndicatorPoint cursor;
    double heading;
    double x;
    double y;
  } cases[] = {
      {{.x = 7, .y = 50}, 0, 7, 34.5},
      {{.x = 93, .y = 50},
       M_PI, 60, 34.5},
      {{.x = 50, .y = 7},
       M_PI / 2, 33.5, 7},
      {{.x = 50, .y = 93},
       3 * M_PI / 2, 33.5, 62},
      {{.x = 7, .y = 7},
       M_PI / 4, 7, 7},
      {{.x = 93, .y = 7},
       3 * M_PI / 4, 60, 7},
      {{.x = 93, .y = 93},
       5 * M_PI / 4, 60, 62},
      {{.x = 7, .y = 93},
       7 * M_PI / 4, 7, 62},
  };
  for (const auto &testCase : cases) {
    const auto result =
        positionInputIndicator(
            testCase.cursor,
            badge,
            screens,
            InputIndicatorPosition::
                CursorFollowApproach,
            7,
            7,
            testCase.heading
        );
    QVERIFY(result);
    QCOMPARE(
        result->x,
        testCase.x
    );
    QCOMPARE(
        result->y,
        testCase.y
    );
  }

  const std::vector<InputIndicatorRect> splitScreens{
      {.x = -1280,
       .y = 0,
       .width = 1280,
       .height = 800},
      {.x = 0,
       .y = 0,
       .width = 1920,
       .height = 1080},
  };
  const auto leftScreen =
      positionInputIndicator(
          {.x = -5, .y = 400},
          badge,
          splitScreens,
          InputIndicatorPosition::
              CursorFollowApproach,
          7,
          7,
          0
      );
  QVERIFY(leftScreen);
  QVERIFY(leftScreen->x < 0);
  const auto oppositeSide =
      positionInputIndicator(
          {.x = -5, .y = 400},
          badge,
          splitScreens,
          InputIndicatorPosition::
              CursorFollowApproach,
          7,
          7,
          M_PI
      );
  QVERIFY(oppositeSide);
  QVERIFY(oppositeSide->x + badge.width <= 0);
  QVERIFY(!positionInputIndicator(
      {.x = -1281, .y = 400},
      badge,
      splitScreens,
      InputIndicatorPosition::
          CursorFollowApproach,
      7,
      7,
      0
  ));
}

void InputIndicatorGeometryTests::followApproachUsesLastHeadingWhileIdle()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const std::vector<InputIndicatorRect> screens{{
      .x = containingScreen.origin.x,
      .y = containingScreen.origin.y,
      .width = containingScreen.size.width,
      .height = containingScreen.size.height,
  }};
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    InputIndicatorTarget target{
        .point = {
            .x = fixedCursor.x,
            .y = fixedCursor.y,
        },
        .kind =
            InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
        .position =
            InputIndicatorPosition::
                CursorFollowApproach,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x =
                  origin.x +
                  style.canvasOffsetX,
              .y =
                  origin.y +
                  style.canvasOffsetY,
          };
        };
    target.point.x +=
        target.point.x < 1000 ? 300 : -300;
    const double commandedHeading =
        target.point.x > fixedCursor.x
            ? 0.0
            : M_PI;
    bool reached = false;
    for (int tick = 0; tick < 400; ++tick) {
      QTest::qWait(8);
      const auto step =
          panel.move(options.position);
      QVERIFY(step.visible);
      const auto current = visibleOrigin();
      const auto expected =
          positionInputIndicator(
              target.point,
              {
                  .width = style.width,
                  .height = style.height,
              },
              screens,
              options.position,
              style.cursorGap,
              style.screenMargin,
              commandedHeading
          );
      QVERIFY(expected);
      if (std::abs(current.x - expected->x) <
              1.0 &&
          std::abs(current.y - expected->y) <
              1.0) {
        reached = true;
        break;
      }
    }
    QVERIFY(reached);
    bool idle = false;
    for (int tick = 0; tick < 10; ++tick) {
      QTest::qWait(100);
      const auto step =
          panel.move(options.position);
      QVERIFY(step.visible);
      if (step.frameIntervalMilliseconds == 75) {
        idle = true;
        break;
      }
    }
    QVERIFY(idle);
    const auto beforeIdle = visibleOrigin();
    QVERIFY([[view valueForKey:@"catIdleTailActive"]
        boolValue]);
    const double idleProgressBefore =
        [[view valueForKey:@"catIdleTailProgress"]
            doubleValue];
    const NSInteger idleMotionBefore =
        [[view valueForKey:@"catIdleTailMotion"]
            integerValue];
    const double beforeIdleHeading =
        [[view valueForKey:
              @"catBodyHeadingRadians"]
            doubleValue];
    for (int tick = 0; tick < 5; ++tick) {
      QTest::qWait(75);
      QVERIFY(panel.move(options.position).visible);
      const auto idle = visibleOrigin();
      QCOMPARE(idle.x, beforeIdle.x);
      QCOMPARE(idle.y, beforeIdle.y);
      QCOMPARE(
          [[view valueForKey:
                @"catBodyHeadingRadians"]
              doubleValue],
          beforeIdleHeading
      );
    }
    const double idleProgressAfter =
        [[view valueForKey:@"catIdleTailProgress"]
            doubleValue];
    const NSInteger idleMotionAfter =
        [[view valueForKey:@"catIdleTailMotion"]
            integerValue];
    QVERIFY(
        idleMotionAfter != idleMotionBefore ||
        std::abs(
            idleProgressAfter -
            idleProgressBefore
        ) > 1e-9
    );
    panel.hide();
  }
}

void InputIndicatorGeometryTests::followApproachHeadingChangeTraversesIntermediatePositions()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const std::vector<InputIndicatorRect> screens{{
      .x = containingScreen.origin.x,
      .y = containingScreen.origin.y,
      .width = containingScreen.size.width,
      .height = containingScreen.size.height,
  }};
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    const InputIndicatorPoint initial{
        .x = fixedCursor.x,
        .y = fixedCursor.y,
    };
    InputIndicatorTarget target{
        .point = initial,
        .kind =
            InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    const MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
        .position =
            InputIndicatorPosition::
                CursorFollowApproach,
        .followSpeedPercent = 50,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x =
                  origin.x +
                  style.canvasOffsetX,
              .y =
                  origin.y +
                  style.canvasOffsetY,
          };
        };
    target.point.x =
        initial.x < 1000
            ? initial.x + 300
            : initial.x - 300;
    for (int tick = 0; tick < 12; ++tick) {
      QTest::qWait(8);
      QVERIFY(panel.move(options.position).visible);
    }
    target.point.x =
        initial.x < 1000
            ? initial.x - 300
            : initial.x + 300;
    const double commandedHeading =
        initial.x < 1000
            ? M_PI
            : 0.0;
    std::vector<InputIndicatorPoint> positions{
        visibleOrigin()
    };
    bool reached = false;
    for (int tick = 0; tick < 700; ++tick) {
      QTest::qWait(8);
      const auto step =
          panel.move(options.position);
      QVERIFY(step.visible);
      const auto current = visibleOrigin();
      const auto previous = positions.back();
      const double movement =
          std::hypot(
              current.x - previous.x,
              current.y - previous.y
          );
      QVERIFY(
          movement <=
          2.88 + std::sqrt(2.0)
      );
      positions.push_back(current);
      const auto expected =
          positionInputIndicator(
              target.point,
              {
                  .width = style.width,
                  .height = style.height,
              },
              screens,
              options.position,
              style.cursorGap,
              style.screenMargin,
              commandedHeading
          );
      QVERIFY(expected);
      if (std::abs(current.x - expected->x) <
              1.0 &&
          std::abs(current.y - expected->y) <
              1.0) {
        reached = true;
        break;
      }
    }
    QVERIFY(reached);
    QVERIFY(positions.size() > 20);
    panel.hide();
  }
}

void InputIndicatorGeometryTests::followApproachFirstShowUsesBottomRight()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  NSRect screenFrame =
      NSScreen.screens.firstObject.frame;
  const std::vector<InputIndicatorRect> screens{{
      .x = screenFrame.origin.x,
      .y = screenFrame.origin.y,
      .width = screenFrame.size.width,
      .height = screenFrame.size.height,
  }};
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    MacInputIndicatorPanel panel(
        {},
        [fixedCursor] {
          return InputIndicatorTarget{
              .point = {
                  .x = fixedCursor.x,
                  .y = fixedCursor.y,
              },
              .kind =
                  InputIndicatorTargetKind::Pointer,
          };
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
        .position =
            InputIndicatorPosition::
                CursorFollowApproach,
    };
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto expected =
        positionInputIndicator(
            {
                .x = fixedCursor.x,
                .y = fixedCursor.y,
            },
            {
                .width = style.width,
                .height = style.height,
            },
            screens,
            InputIndicatorPosition::
                CursorBottomRight,
            style.cursorGap,
            style.screenMargin
        );
    QVERIFY(expected);
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto origin =
        view.window.frame.origin;
    QVERIFY(std::abs(
        origin.x + style.canvasOffsetX -
        expected->x
    ) < 1.0);
    QVERIFY(std::abs(
        origin.y + style.canvasOffsetY -
        expected->y
    ) < 1.0);
    panel.hide();
  }
}

void InputIndicatorGeometryTests::followApproachSettlesOppositeCommandedTravel()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint initial{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const struct
  {
    InputIndicatorPoint direction;
    double heading;
  } directions[] = {
      {{.x = 1, .y = 0}, 0},
      {{.x = -1, .y = 0}, M_PI},
      {{.x = 0, .y = 1}, M_PI / 2},
      {{.x = 0, .y = -1}, -M_PI / 2},
      {
          {.x = 1.0 / std::sqrt(2.0),
           .y = 1.0 / std::sqrt(2.0)},
          M_PI / 4,
      },
      {
          {.x = 1.0 / std::sqrt(2.0),
           .y = -1.0 / std::sqrt(2.0)},
          -M_PI / 4,
      },
  };
  for (const auto companion : companions) {
    for (const auto travel : directions) {
      InputIndicatorTarget target{
          .point = initial,
          .kind =
              InputIndicatorTargetKind::Pointer,
      };
      MacInputIndicatorPanel panel(
          {},
          [&target] {
            return target;
          }
      );
      const MacInputIndicatorPanelOptions options{
          .source = Source::LatinABC,
          .companion = companion,
          .position =
              InputIndicatorPosition::
                  CursorFollowApproach,
          .followSpeedPercent = 200,
      };
      QVERIFY(panel.show(options));
      NSView *view = catPanelView();
      QVERIFY(view);
      const auto style =
          macInputIndicatorPanelStyle(companion);
      const auto visibleCenter =
          [view, style] {
            const auto origin =
                view.window.frame.origin;
            return InputIndicatorPoint{
                .x =
                    origin.x +
                    style.canvasOffsetX +
                    style.width / 2.0,
                .y =
                    origin.y +
                    style.canvasOffsetY +
                    style.height / 2.0,
            };
          };
      target.point = {
          .x = initial.x +
              travel.direction.x * 300,
          .y = initial.y +
              travel.direction.y * 300,
      };
      bool idle = false;
      for (int tick = 0;
           tick < 700;
           ++tick) {
        const double previousHeading =
            [[view valueForKey:
                  @"catBodyHeadingRadians"]
                doubleValue];
        QTest::qWait(8);
        const auto step =
            panel.move(options.position);
        QVERIFY(step.visible);
        if (tick == 0) {
          const double currentHeading =
              [[view valueForKey:
                    @"catBodyHeadingRadians"]
                  doubleValue];
          QVERIFY(std::abs(
              inputIndicatorNormalizedAngle(
                  currentHeading -
                  previousHeading
              )
          ) <= 10.0 * 8.0 / 1000.0 + 1e-6);
        }
        if (step.frameIntervalMilliseconds ==
            75) {
          idle = true;
          break;
        }
      }
      QVERIFY(idle);
      const auto center =
          visibleCenter();
      const double crossAxis =
          (center.x - target.point.x) *
              -travel.direction.y +
          (center.y - target.point.y) *
              travel.direction.x;
      const double behindDistance =
          -((center.x - target.point.x) *
                travel.direction.x +
            (center.y - target.point.y) *
                travel.direction.y);
      const double support =
          std::abs(travel.direction.x) *
              style.width / 2.0 +
          std::abs(travel.direction.y) *
              style.height / 2.0;
      const double heading =
          [[view valueForKey:
                @"catBodyHeadingRadians"]
              doubleValue];
      qInfo() << "follow-approach-command"
              << static_cast<int>(companion)
              << travel.direction.x
              << travel.direction.y
              << heading
              << "centerOffset"
              << center.x - target.point.x
              << center.y - target.point.y
              << "cross" << crossAxis
              << "behind" << behindDistance;
      if (travel.direction.x > 0 &&
          travel.direction.y < 0) {
        QVERIFY(center.x < target.point.x);
        QVERIFY(center.y > target.point.y);
        QVERIFY(
            [[view valueForKey:
                  @"motionState"]
                integerValue] ==
            static_cast<NSInteger>(
                InputIndicatorMotionState::Idle
            )
        );
        QVERIFY(
            [[view valueForKey:
                  @"catIdleTailActive"]
                boolValue]
        );
      }
      QVERIFY(behindDistance > 0);
      QVERIFY(std::abs(crossAxis) <= 3.0);
      QVERIFY(std::abs(
          behindDistance -
          (support + style.cursorGap)
      ) <= 3.0);
      panel.hide();
    }
  }
}

void InputIndicatorGeometryTests::followApproachPreservesStateAcrossLiveChanges()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    InputIndicatorTarget target{
        .point = {
            .x = fixedCursor.x,
            .y = fixedCursor.y,
        },
        .kind =
            InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
        .position =
            InputIndicatorPosition::
                CursorFollowApproach,
        .followSpeedPercent = 200,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x =
                  origin.x +
                  style.canvasOffsetX,
              .y =
                  origin.y +
                  style.canvasOffsetY,
          };
        };
    target.point.x += 300;
    bool idle = false;
    for (int tick = 0; tick < 400; ++tick) {
      QTest::qWait(8);
      const auto step =
          panel.move(options.position);
      QVERIFY(step.visible);
      if (step.frameIntervalMilliseconds ==
          75) {
        idle = true;
        break;
      }
    }
    QVERIFY(idle);
    const auto before = visibleOrigin();
    const double heading =
        [[view valueForKey:
              @"catBodyHeadingRadians"]
            doubleValue];

    panel.setFollowSpeedPercent(50);
    // show() reapplies the follow speed from options.
    options.followSpeedPercent = 50;
    const auto afterSpeed =
        visibleOrigin();
    QCOMPARE(afterSpeed.x, before.x);
    QCOMPARE(afterSpeed.y, before.y);
    QCOMPARE(
        [[view valueForKey:
              @"catBodyHeadingRadians"]
            doubleValue],
        heading
    );

    options.source = Source::Korean2Set;
    QVERIFY(panel.show(options));
    const auto afterSource =
        visibleOrigin();
    QCOMPARE(afterSource.x, before.x);
    QCOMPARE(afterSource.y, before.y);
    QCOMPARE(
        [[view valueForKey:
              @"catBodyHeadingRadians"]
            doubleValue],
        heading
    );

    [[NSWorkspace sharedWorkspace].notificationCenter
        postNotificationName:
            NSWorkspaceActiveSpaceDidChangeNotification
                  object:nil];
    QCoreApplication::processEvents();
    QVERIFY(panel.move(options.position).visible);
    const auto afterSpace =
        visibleOrigin();
    QCOMPARE(afterSpace.x, before.x);
    QCOMPARE(afterSpace.y, before.y);

    const auto fixedStep =
        panel.move(
            InputIndicatorPosition::
                CursorBottomRight
        );
    QVERIFY(fixedStep.visible);
    const auto afterFixed =
        visibleOrigin();
    const double fixedMovement =
        std::hypot(
            afterFixed.x - before.x,
            afterFixed.y - before.y
        );
    QVERIFY(
        fixedMovement <=
        2.88 + std::sqrt(2.0)
    );
    const auto followStep =
        panel.move(options.position);
    QVERIFY(followStep.visible);
    const auto afterFollow =
        visibleOrigin();
    const double followMovement =
        std::hypot(
            afterFollow.x - afterFixed.x,
            afterFollow.y - afterFixed.y
        );
    QVERIFY(
        followMovement <=
        2.88 + std::sqrt(2.0)
    );
    panel.hide();
  }
}

void InputIndicatorGeometryTests::followApproachCompanionSpeedRasterMatrix()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const struct
  {
    int percent;
    double movementCap;
  } speeds[] = {
      {.percent = 50, .movementCap = 2.88},
      {.percent = 100, .movementCap = 5.76},
      {.percent = 200, .movementCap = 11.52},
  };
  int rasterCases = 0;
  int outsidePixels = 0;
  int exactBodyPixels = 0;
  for (const auto companion : companions) {
    for (const auto speed : speeds) {
      InputIndicatorTarget target{
          .point = {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
          .kind =
              InputIndicatorTargetKind::Pointer,
      };
      MacInputIndicatorPanel panel(
          {},
          [&target] {
            return target;
          }
      );
      MacInputIndicatorPanelOptions options{
          .source = Source::LatinABC,
          .companion = companion,
          .position =
              InputIndicatorPosition::
                  CursorFollowApproach,
          .followSpeedPercent = speed.percent,
      };
      QVERIFY(panel.show(options));
      NSView *view = catPanelView();
      QVERIFY(view);
      const auto style =
          macInputIndicatorPanelStyle(companion);
      NSRect containingScreen;
      bool foundScreen = false;
      for (NSScreen *screen in
           NSScreen.screens) {
        if (NSPointInRect(
                fixedCursor,
                screen.frame
            )) {
          containingScreen = screen.frame;
          foundScreen = true;
          break;
        }
      }
      QVERIFY(foundScreen);
      const std::vector<InputIndicatorRect> screens{{
          .x = containingScreen.origin.x,
          .y = containingScreen.origin.y,
          .width = containingScreen.size.width,
          .height = containingScreen.size.height,
      }};
      const auto visibleOrigin =
          [view, style] {
            const auto origin =
                view.window.frame.origin;
            return InputIndicatorPoint{
                .x =
                    origin.x +
                    style.canvasOffsetX,
                .y =
                    origin.y +
                    style.canvasOffsetY,
            };
          };
      struct RasterResult
      {
        int outside = 0;
        int exactBodyPixels = 0;
      };
      const auto rasterOutside =
          [companion, view](
              int scale
          ) -> RasterResult {
            constexpr int paddingPoints = 4;
            const auto expectedBodyColor =
                macInputIndicatorBodyColor(
                    Source::LatinABC,
                    InputIndicatorTone::Automatic
                );
            const auto expectedBodyAlpha =
                macInputIndicatorRenderAlpha(65).body;
            const auto motionState =
                static_cast<InputIndicatorMotionState>(
                    [[view valueForKey:
                          @"motionState"]
                        integerValue]
                );
            const double motionPhase =
                [[view valueForKey:
                      @"motionPhase"]
                    doubleValue];
            const bool facesRight =
                [[view valueForKey:@"facesRight"]
                    boolValue];
            const double facingScale =
                [[view valueForKey:
                      @"facingScaleX"]
                    doubleValue];
            const double heading =
                [[view valueForKey:
                      @"catBodyHeadingRadians"]
                    doubleValue];
            const InputIndicatorCompanionIdleFrame idle{
                .motion =
                    static_cast<InputIndicatorCompanionIdleMotion>(
                        [[view valueForKey:
                              @"catIdleTailMotion"]
                            integerValue]
                    ),
                .progress =
                    [[view valueForKey:
                          @"catIdleTailProgress"]
                        doubleValue],
                .active =
                    [[view valueForKey:
                          @"catIdleTailActive"]
                        boolValue],
            };
            const InputIndicatorCompanionStartleFrame
                startle{
                    .active =
                        [[view valueForKey:
                              @"catStartleActive"]
                            boolValue],
                    .progress =
                        [[view valueForKey:
                              @"catStartleProgress"]
                            doubleValue],
                    .recoilOffsetX =
                        [[view valueForKey:
                              @"catStartleRecoilOffsetX"]
                            doubleValue],
                    .horizontalScale =
                        [[view valueForKey:
                              @"catStartleHorizontalScale"]
                            doubleValue],
                    .dorsalLift =
                        [[view valueForKey:
                              @"catStartleDorsalLift"]
                            doubleValue],
                    .haloScale =
                        [[view valueForKey:
                              @"catStartleHaloScale"]
                            doubleValue],
                    .haloAlpha =
                        [[view valueForKey:
                              @"catStartleHaloAlpha"]
                            doubleValue],
                };
            NSBitmapImageRep *body = nil;
            NSBitmapImageRep *glyph = nil;
            if (companion ==
                InputIndicatorCompanion::Cat) {
              const auto pose =
                  inputIndicatorCatPose(
                      motionState,
                      motionPhase,
                      false
                  );
              const auto artwork =
                  macInputIndicatorCatArtwork(
                      pose.artworkFrame
                  );
              body = catBodyBitmap(
                  pose,
                  artwork,
                  idle,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  startle,
                  heading,
                  true,
                  facingScale,
                  false,
                  Source::LatinABC,
                  expectedBodyColor,
                  expectedBodyAlpha
              );
              glyph = catGlyphBitmap(
                  pose,
                  motionState,
                  facesRight,
                  scale,
                  paddingPoints,
                  Source::LatinABC,
                  heading,
                  true,
                  facingScale
              );
            } else {
              body = companionBodyBitmap(
                  companion,
                  motionState,
                  motionPhase,
                  idle,
                  startle,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  heading,
                  facingScale,
                  false,
                  Source::LatinABC,
                  expectedBodyColor,
                  expectedBodyAlpha
              );
              glyph = companionGlyphBitmap(
                  companion,
                  motionState,
                  Source::LatinABC,
                  facesRight,
                  scale,
                  paddingPoints,
                  heading,
                  facingScale
              );
            }
            if (!body || !glyph) {
              if (body) {
                [body release];
              }
              if (glyph) {
                [glyph release];
              }
              return {
                  .outside = -1,
                  .exactBodyPixels = 0,
              };
            }
            NSBitmapImageRep *paintedGlyph =
                clippedGlyphBitmap(
                    glyph, body
                );
            if (!paintedGlyph) {
              [body release];
              [glyph release];
              return {
                  .outside = -1,
                  .exactBodyPixels = 0,
              };
            }
            const auto rasterStyle =
                macInputIndicatorPanelStyle(
                    companion
                );
            const NSInteger left =
                paddingPoints * scale;
            const NSInteger bottom =
                paddingPoints * scale;
            const NSInteger right =
                left +
                static_cast<NSInteger>(
                    rasterStyle.canvasWidth
                ) *
                    scale;
            const NSInteger top =
                bottom +
                static_cast<NSInteger>(
                    rasterStyle.canvasHeight
                ) *
                    scale;
            int outside = 0;
            int bodyOutside = 0;
            int glyphOutside = 0;
            int matchedBodyPixels = 0;
            for (NSInteger y = 0;
                 y < body.pixelsHigh;
                 ++y) {
              for (NSInteger x = 0;
                   x < body.pixelsWide;
                   ++x) {
                const NSColor *bodyPixel =
                    [body colorAtX:x y:y];
                const double bodyAlpha =
                    bodyPixel.alphaComponent;
                const double glyphAlpha =
                    [paintedGlyph
                        colorAtX:x y:y]
                        .alphaComponent;
                if (pixelMatchesBodyColor(
                        bodyPixel,
                        expectedBodyColor,
                        expectedBodyAlpha
                    )) {
                  ++matchedBodyPixels;
                }
                if (bodyAlpha > 0.02 &&
                    (x < left ||
                     x >= right ||
                     y < bottom ||
                     y >= top)) {
                  ++outside;
                  ++bodyOutside;
                }
                if (glyphAlpha > 0.02 &&
                    bodyAlpha <= 0.02) {
                  ++outside;
                  ++glyphOutside;
                }
              }
            }
            if (outside > 0) {
              qInfo() << "follow-approach-raster-spill"
                      << "companion"
                      << static_cast<int>(companion)
                      << "scale" << scale
                      << "heading" << heading
                      << "bodyOutside" << bodyOutside
                      << "glyphOutside"
                      << glyphOutside;
            }
            [body release];
            [glyph release];
            [paintedGlyph release];
            return {
                .outside = outside,
                .exactBodyPixels = matchedBodyPixels,
            };
          };

      target.point.x +=
          target.point.x < 1000
              ? 500
              : -500;
      bool reached = false;
      std::vector<InputIndicatorPoint> positions{
          visibleOrigin()
      };
      for (int tick = 0;
           tick < 700;
           ++tick) {
        QTest::qWait(8);
        const auto step =
            panel.move(options.position);
        QVERIFY(step.visible);
        QVERIFY(!step.reducedMotion);
        const auto current = visibleOrigin();
        const double movement =
            std::hypot(
                current.x -
                    positions.back().x,
                current.y -
                    positions.back().y
            );
        QVERIFY(
            movement <=
            speed.movementCap +
                std::sqrt(2.0)
        );
        positions.push_back(current);
        if (tick == 1 || tick == 10) {
          for (const int scale : {1, 2}) {
            const auto raster =
                rasterOutside(scale);
            QVERIFY(raster.outside >= 0);
            QVERIFY(
                raster.exactBodyPixels >= 10
            );
            if (raster.outside > 0) {
              qInfo() << "follow-approach-spill"
                      << static_cast<int>(
                             companion
                         )
                      << speed.percent
                      << tick
                      << scale
                      << [[view valueForKey:
                            @"catBodyHeadingRadians"]
                              doubleValue];
            }
            outsidePixels += raster.outside;
            exactBodyPixels +=
                raster.exactBodyPixels;
            ++rasterCases;
          }
        }
        const double heading =
            [[view valueForKey:
                  @"catBodyHeadingRadians"]
                doubleValue];
        const auto expected =
            positionInputIndicator(
                target.point,
                {
                    .width = style.width,
                    .height = style.height,
                },
                screens,
                options.position,
                style.cursorGap,
                style.screenMargin,
                heading
            );
        QVERIFY(expected);
        if (std::abs(current.x -
                     expected->x) < 1.0 &&
            std::abs(current.y -
                     expected->y) < 1.0) {
          reached = true;
          for (const int scale : {1, 2}) {
            const auto raster =
                rasterOutside(scale);
            QVERIFY(raster.outside >= 0);
            QVERIFY(
                raster.exactBodyPixels >= 10
            );
            if (raster.outside > 0) {
              qInfo() << "follow-approach-spill-final"
                      << static_cast<int>(
                             companion
                         )
                      << speed.percent
                      << scale
                      << heading;
            }
            outsidePixels += raster.outside;
            exactBodyPixels +=
                raster.exactBodyPixels;
            ++rasterCases;
          }
          break;
        }
      }
      QVERIFY(reached);
      QVERIFY(positions.size() > 10);
      panel.hide();
    }
  }
  qInfo() << "follow-approach-raster"
          << "cases" << rasterCases
          << "exactBodyPixels"
          << exactBodyPixels
          << "outsidePixels" << outsidePixels;
  QCOMPARE(rasterCases, 54);
  QCOMPARE(outsidePixels, 0);
  QVERIFY(exactBodyPixels >= 10 * rasterCases);
}

void InputIndicatorGeometryTests::unknownOrInvalidGeometryHides_data()
{
  QTest::addColumn<int>("condition");

  QTest::newRow("no screens") << 0;
  QTest::newRow("cursor outside") << 1;
  QTest::newRow("zero width") << 2;
  QTest::newRow("zero badge height") << 3;
  QTest::newRow("invalid screen") << 4;
}

void InputIndicatorGeometryTests::unknownOrInvalidGeometryHides()
{
  QFETCH(int, condition);
  InputIndicatorPoint cursor{.x = 100, .y = 100};
  InputIndicatorSize badge{.width = 40, .height = 28};
  auto screens = oneScreen();

  switch (condition) {
  case 0:
    screens.clear();
    break;
  case 1:
    cursor = {.x = 3000, .y = 3000};
    break;
  case 2:
    badge.width = 0;
    break;
  case 3:
    badge.height = 0;
    break;
  case 4:
    screens.front().height = 0;
    break;
  default:
    QFAIL("unknown test row");
  }

  QVERIFY(!positionInputIndicator(
               cursor, badge, screens, InputIndicatorPosition::CursorBottomRight, 8, 8
  ).has_value());
}

void InputIndicatorGeometryTests::compactPanelStyleUsesApprovedMetrics()
{
  const auto cat =
      macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
  const auto dog =
      macInputIndicatorPanelStyle(InputIndicatorCompanion::Dog);
  const auto turtle =
      macInputIndicatorPanelStyle(InputIndicatorCompanion::Turtle);

  QCOMPARE(cat.width, 33.0);
  QCOMPARE(cat.height, 31.0);
  QCOMPARE(cat.canvasWidth, 49.0);
  QCOMPARE(cat.canvasHeight, 49.0);
  QCOMPARE(cat.canvasOffsetX, 8.0);
  QCOMPARE(cat.canvasOffsetY, 9.0);
  QCOMPARE(dog.width, 33.0);
  QCOMPARE(dog.height, 31.0);
  QCOMPARE(dog.canvasWidth, 49.0);
  QCOMPARE(dog.canvasHeight, 49.0);
  QCOMPARE(dog.canvasOffsetX, 8.0);
  QCOMPARE(dog.canvasOffsetY, 9.0);
  QCOMPARE(turtle.width, 33.0);
  QCOMPARE(turtle.height, 31.0);
  QCOMPARE(turtle.canvasWidth, 49.0);
  QCOMPARE(turtle.canvasHeight, 49.0);
  QCOMPARE(turtle.canvasOffsetX, 8.0);
  QCOMPARE(turtle.canvasOffsetY, 9.0);
  QCOMPARE(cat.visualScale, 1.1);
  QCOMPARE(cat.logicalWidth, 30.0);
  QCOMPARE(cat.logicalHeight, 28.0);
  QCOMPARE(cat.cursorGap, 7.0);
  QCOMPARE(cat.screenMargin, 7.0);
  QCOMPARE(cat.labelSize, 8.0);
  QCOMPARE(cat.maximumLag, 9.0);
  QCOMPARE(cat.maximumMotion, 9.0);
  QCOMPARE(cat.transitionMilliseconds, 200.0);
  QCOMPARE(cat.opacityPercent, 65);

  const MacInputIndicatorPanelOptions options;
  QCOMPARE(options.opacityPercent, 65);
  QCOMPARE(options.companion, InputIndicatorCompanion::Cat);
}

void InputIndicatorGeometryTests::catIdleGrowthWaitsThenEasesAndCapsAtFive()
{
  InputIndicatorIdleGrowthState state;
  double previousScale = 1.0;
  for (int timeMilliseconds = 0; timeMilliseconds <= 60000; timeMilliseconds += 1000) {
    const auto step = inputIndicatorIdleGrowthAdvance(
        state, InputIndicatorCompanion::Cat, timeMilliseconds, timeMilliseconds, false, false
    );
    QVERIFY(step.scale >= 1.0 && step.scale <= 5.0);
    QVERIFY(step.scale + 1e-9 >= previousScale);
    if (timeMilliseconds < 5000) {
      QCOMPARE(step.scale, 1.0);
    } else if (timeMilliseconds == 20000) {
      QCOMPARE(step.scale, 3.0);
    } else if (timeMilliseconds >= 35000) {
      QCOMPARE(step.scale, 5.0);
    }
    previousScale = step.scale;
    state = step.state;
  }
  const auto capped =
      inputIndicatorIdleGrowthAdvance(state, InputIndicatorCompanion::Cat, 1000000000.0, 1000000000.0, false, false);
  QCOMPARE(capped.scale, 5.0);
  QVERIFY(capped.scale <= 5.0);
}

void InputIndicatorGeometryTests::catIdleGrowthHonorsConfiguredMaximum()
{
  const auto one = inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 35000, 35000, false, false, 1.0);
  QCOMPARE(one.scale, 1.0);
  QVERIFY(!one.animating);

  const auto halfway =
      inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 20000, 20000, false, false, 1.5);
  QCOMPARE(halfway.scale, 1.25);
  const auto onePointFive =
      inputIndicatorIdleGrowthAdvance(halfway.state, InputIndicatorCompanion::Cat, 35000, 35000, false, false, 1.5);
  QCOMPARE(onePointFive.scale, 1.5);

  const auto below = inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 35000, 35000, false, false, 0.1);
  QCOMPARE(below.scale, 1.0);
  const auto above = inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 35000, 35000, false, false, 9.9);
  QCOMPARE(above.scale, 5.0);
  const auto invalid = inputIndicatorIdleGrowthAdvance(
      {}, InputIndicatorCompanion::Cat, 35000, 35000, false, false, std::numeric_limits<double>::quiet_NaN()
  );
  QCOMPARE(invalid.scale, 5.0);
}

void InputIndicatorGeometryTests::catIdleGrowthReturnsSmoothlyAfterPointerMovement()
{
  const auto grown = inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 35000.0, 35000.0, false, false);
  QCOMPARE(grown.scale, 5.0);

  const auto started =
      inputIndicatorIdleGrowthAdvance(grown.state, InputIndicatorCompanion::Cat, 0.0, 35000.0, true, false);
  QCOMPARE(started.scale, 5.0);
  QVERIFY(started.animating);

  const auto middle =
      inputIndicatorIdleGrowthAdvance(started.state, InputIndicatorCompanion::Cat, 150.0, 35150.0, true, false);
  QVERIFY(middle.scale > 1.0);
  QVERIFY(middle.scale < started.scale);
  QVERIFY(middle.animating);

  const auto late =
      inputIndicatorIdleGrowthAdvance(middle.state, InputIndicatorCompanion::Cat, 250.0, 35250.0, true, false);
  QVERIFY(late.scale > 1.0);
  QVERIFY(late.scale < middle.scale);

  const auto finished =
      inputIndicatorIdleGrowthAdvance(late.state, InputIndicatorCompanion::Cat, 300.0, 35300.0, true, false);
  QCOMPARE(finished.scale, 1.0);
  QVERIFY(!finished.animating);
}

void InputIndicatorGeometryTests::catIdleGrowthIsCatOnlyAndRespectsReducedMotion()
{
  const auto grown = inputIndicatorIdleGrowthAdvance({}, InputIndicatorCompanion::Cat, 35000.0, 35000.0, false, false);
  QCOMPARE(grown.scale, 5.0);
  for (const auto companion : {InputIndicatorCompanion::Dog, InputIndicatorCompanion::Turtle}) {
    const auto step = inputIndicatorIdleGrowthAdvance(grown.state, companion, 35000.0, 35000.0, false, false);
    QCOMPARE(step.scale, 1.0);
    QVERIFY(!step.animating);
  }
  const auto reduced =
      inputIndicatorIdleGrowthAdvance(grown.state, InputIndicatorCompanion::Cat, 35000.0, 35000.0, false, true);
  QCOMPARE(reduced.scale, 1.0);
  QVERIFY(!reduced.animating);
}

void InputIndicatorGeometryTests::companionPanelScalePreservesGapAndBounds()
{
  const InputIndicatorPoint cursor{
      .x = 500,
      .y = 500,
  };
  const std::vector<InputIndicatorRect> screens{{
      .x = 0,
      .y = 0,
      .width = 1000,
      .height = 1000,
  }};
  for (const double scale : {1.0, 1.75, 5.0}) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, scale);
    const auto normal = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
    QCOMPARE(style.cursorGap, 7.0);
    QCOMPARE(style.screenMargin, 7.0);
    QCOMPARE(style.canvasWidth, normal.canvasWidth * scale);
    QCOMPARE(style.canvasHeight, normal.canvasHeight * scale);
    QCOMPARE(style.visualScale, normal.visualScale * scale);
    const auto positioned = positionInputIndicator(
        cursor,
        {
            .width = style.width,
            .height = style.height,
        },
        screens, InputIndicatorPosition::CursorBottomRight, style.cursorGap, style.screenMargin
    );
    QVERIFY(positioned);
    QCOMPARE(positioned->x - cursor.x, 7.0);
    QCOMPARE(cursor.y - (positioned->y + style.height), 7.0);
    for (const auto &edgeCursor : {
             InputIndicatorPoint{.x = 0, .y = 0},
             InputIndicatorPoint{.x = 1000, .y = 0},
             InputIndicatorPoint{.x = 0, .y = 1000},
             InputIndicatorPoint{.x = 1000, .y = 1000},
         }) {
      const auto clamped = positionInputIndicator(
          edgeCursor,
          {
              .width = style.width,
              .height = style.height,
          },
          screens, InputIndicatorPosition::CursorFollowApproach, style.cursorGap, style.screenMargin, M_PI / 4.0
      );
      QVERIFY(clamped);
      QVERIFY(clamped->x >= style.screenMargin);
      QVERIFY(clamped->y >= style.screenMargin);
      QVERIFY(clamped->x + style.width <= 1000.0 - style.screenMargin);
      QVERIFY(clamped->y + style.height <= 1000.0 - style.screenMargin);
    }
  }
}

void InputIndicatorGeometryTests::companionDisplayModelScalesAllLogicalGeometry()
{
  const auto point =
      macInputIndicatorDisplayPoint(
          {.x = 15, .y = 14}
      );
  QVERIFY(std::abs(point.x - 16.5) < 1e-9);
  QVERIFY(std::abs(point.y - 15.5) < 1e-9);

  const auto rect =
      macInputIndicatorDisplayRect(
          {.x = 1, .y = 2, .width = 28, .height = 26}
      );
  QVERIFY(std::abs(rect.x - 1.1) < 1e-9);
  QVERIFY(std::abs(rect.y - 2.3) < 1e-9);
  QVERIFY(std::abs(rect.width - 30.8) < 1e-9);
  QVERIFY(std::abs(rect.height - 28.6) < 1e-9);

  const auto preference =
      macInputIndicatorDisplayLabelPreference(
          deskflow::input::InputIndicatorSource::Korean2Set,
          InputIndicatorMotionState::Run
      );
  QVERIFY(std::abs(preference.pointSize - 6.71) < 1e-9);
  QVERIFY(std::abs(
      preference.minimumPointSize - 6.38
  ) < 1e-9);
}

void InputIndicatorGeometryTests::companionFacingTurnCompressesAndSwitchesOnce()
{
  const auto start =
      macInputIndicatorFacingPose(
          true, false, 0, false
      );
  QVERIFY(start.facesRight);
  QVERIFY(start.turning);
  QCOMPARE(start.horizontalScale, 1.0);

  const auto middle =
      macInputIndicatorFacingPose(
          true, false, 140, false
      );
  QVERIFY(!middle.facesRight);
  QVERIFY(middle.turning);
  QCOMPARE(middle.horizontalScale, 0.8);

  const auto end =
      macInputIndicatorFacingPose(
          true, false, 280, false
      );
  QVERIFY(!end.facesRight);
  QVERIFY(!end.turning);
  QCOMPARE(end.horizontalScale, 1.0);

  const auto reduced =
      macInputIndicatorFacingPose(
          true, false, 140, true
      );
  QVERIFY(!reduced.facesRight);
  QVERIFY(!reduced.turning);
  QCOMPARE(reduced.horizontalScale, 1.0);

  QVERIFY(macInputIndicatorFacingTurnStarts(
      true, false, false
  ));
  QVERIFY(!macInputIndicatorFacingTurnStarts(
      true, true, false
  ));
  QVERIFY(!macInputIndicatorFacingTurnStarts(
      true, false, true
  ));
}

void InputIndicatorGeometryTests::companionVisualLeanStaysUprightAtEightHeadings()
{
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  const bool facings[] = {true, false};
  const InputIndicatorPoint sourceCenter{
      .x = 15,
      .y = 14,
  };
  const InputIndicatorPoint sourceTop{
      .x = 15,
      .y = 24,
  };
  const InputIndicatorPoint sourceBottom{
      .x = 15,
      .y = 4,
  };
  for (const auto companion : companions) {
    const double maximum = companion == InputIndicatorCompanion::Cat      ? 20.0 * M_PI / 180.0
                           : companion == InputIndicatorCompanion::Turtle ? 8.0 * M_PI / 180.0
                                                                          : 12.0 * M_PI / 180.0;
    for (const bool facesRight : facings) {
      for (const double heading : headings) {
        const double lean =
            inputIndicatorCompanionVisualLeanRadians(
                companion,
                heading,
                facesRight
            );
        QVERIFY(
            std::abs(lean) <=
            maximum + 1e-9
        );
        const auto center =
            inputIndicatorCompanionBodyPoint(
                companion,
                sourceCenter,
                facesRight,
                1,
                heading
            );
        const auto top =
            inputIndicatorCompanionBodyPoint(
                companion,
                sourceTop,
                facesRight,
                1,
                heading
            );
        const auto bottom =
            inputIndicatorCompanionBodyPoint(
                companion,
                sourceBottom,
                facesRight,
                1,
                heading
            );
        QVERIFY(top.y > center.y);
        QVERIFY(bottom.y < center.y);
      }
    }
  }
}

void InputIndicatorGeometryTests::catCursorLeanUsesActualVectorAtEightHeadings()
{
  const InputIndicatorPoint center{
      .x = 100,
      .y = 100,
  };
  const double headings[] = {
      0, M_PI / 4, M_PI / 2, 3 * M_PI / 4, M_PI, 5 * M_PI / 4, 3 * M_PI / 2, 7 * M_PI / 4,
  };
  constexpr double kMaximumTurn = 10.0 * 8.0 / 1000.0;
  const InputIndicatorPoint top{
      .x = 15,
      .y = 24,
  };
  const InputIndicatorPoint bottom{
      .x = 15,
      .y = 4,
  };
  for (const double requested : headings) {
    const InputIndicatorPoint cursor{
        .x = center.x + std::cos(requested) * 200,
        .y = center.y + std::sin(requested) * 200,
    };
    const double heading =
        inputIndicatorCatCursorLeanHeading(0, center, cursor, 8, true, false, std::cos(requested) >= 0);
    const double expected = std::clamp(inputIndicatorNormalizedAngle(requested), -kMaximumTurn, kMaximumTurn);
    QVERIFY(std::abs(heading - expected) < 1e-9);

    const bool facesRight = std::cos(requested) >= 0;
    const double lean = inputIndicatorCompanionVisualLeanRadians(InputIndicatorCompanion::Cat, requested, facesRight);
    QVERIFY(std::abs(lean) <= 20.0 * M_PI / 180.0 + 1e-9);
    const auto renderedTop = inputIndicatorCatBodyPoint(top, facesRight, 1, requested);
    const auto renderedBottom = inputIndicatorCatBodyPoint(bottom, facesRight, 1, requested);
    QVERIFY(renderedTop.y > 14.0);
    QVERIFY(renderedBottom.y < 14.0);
  }

  const double maximumLean = inputIndicatorCompanionVisualLeanRadians(InputIndicatorCompanion::Cat, M_PI / 2, true);
  QVERIFY(std::abs(maximumLean) > 12.0 * M_PI / 180.0);
  QVERIFY(std::abs(maximumLean) <= 20.0 * M_PI / 180.0 + 1e-9);

  const double idle =
      inputIndicatorCatCursorLeanHeading(20.0 * M_PI / 180.0, center, {.x = 400, .y = 100}, 8, false, false, true);
  QCOMPARE(idle, 20.0 * M_PI / 180.0 - kMaximumTurn);
  const double reduced =
      inputIndicatorCatCursorLeanHeading(20.0 * M_PI / 180.0, center, {.x = 400, .y = 100}, 8, true, true, true);
  QCOMPARE(reduced, 0.0);
}

void InputIndicatorGeometryTests::companionRasterStaysUprightAtEightHeadings()
{
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  const bool facings[] = {true, false};
  constexpr int paddingPoints = 4;
  const InputIndicatorCatIdleTailFrame idle;
  const InputIndicatorCatStartleFrame startle;
  const auto sampleAlpha =
      [](NSBitmapImageRep *bitmap,
         InputIndicatorCompanion companion,
         InputIndicatorPoint artPoint,
         int scale,
         int padding) {
        const auto display =
            macInputIndicatorCanvasPoint(
                artPoint, companion
            );
        const NSInteger centerX =
            std::lround(
                (display.x + padding) *
                scale
            );
        const NSInteger centerY =
            std::lround(
                (display.y + padding) *
                scale
            );
        const NSInteger radius =
            2 * scale;
        double alpha = 0;
        for (NSInteger y =
                 centerY - radius;
             y <= centerY + radius;
             ++y) {
          for (NSInteger x =
                   centerX - radius;
               x <= centerX + radius;
               ++x) {
            if (x < 0 ||
                x >= bitmap.pixelsWide ||
                y < 0 ||
                y >= bitmap.pixelsHigh) {
              continue;
            }
            alpha =
                std::max(
                    alpha,
                    [bitmap colorAtX:x y:y]
                        .alphaComponent
                );
          }
        }
        return alpha;
      };

  for (const auto companion : companions) {
    const InputIndicatorPoint topSource =
        companion == InputIndicatorCompanion::Dog      ? InputIndicatorPoint{.x = 19, .y = 17}
        : companion == InputIndicatorCompanion::Turtle ? InputIndicatorPoint{.x = 15, .y = 17}
                                                       : InputIndicatorPoint{.x = 15, .y = 17};
    const InputIndicatorPoint bottomSource =
        companion == InputIndicatorCompanion::Dog      ? InputIndicatorPoint{.x = 14, .y = 9}
        : companion == InputIndicatorCompanion::Turtle ? InputIndicatorPoint{.x = 15, .y = 10}
                                                       : InputIndicatorPoint{.x = 15, .y = 11};
    for (const bool facesRight : facings) {
      for (const int scale : {1, 2}) {
        for (const double heading : headings) {
          NSBitmapImageRep *body = nil;
          NSBitmapImageRep *glyph = nil;
          if (companion ==
              InputIndicatorCompanion::Cat) {
            const auto pose =
                inputIndicatorCatPose(
                    InputIndicatorMotionState::Idle,
                    0,
                    false
                );
            const auto artwork =
                macInputIndicatorCatArtwork(
                    pose.artworkFrame
                );
            body =
                catBodyBitmap(
                    pose,
                    artwork,
                    idle,
                    facesRight,
                    scale,
                    paddingPoints,
                    true,
                    startle,
                    heading,
                    true
                );
            glyph =
                catGlyphBitmap(
                    pose,
                    InputIndicatorMotionState::Idle,
                    facesRight,
                    scale,
                    paddingPoints,
                    deskflow::input::
                        InputIndicatorSource::
                            LatinABC,
                    heading,
                    true
                );
          } else {
            body =
                companionBodyBitmap(
                    companion,
                    InputIndicatorMotionState::Idle,
                    0,
                    idle,
                    startle,
                    facesRight,
                    scale,
                    paddingPoints,
                    true,
                    heading
                );
            glyph =
                companionGlyphBitmap(
                    companion,
                    InputIndicatorMotionState::Idle,
                    deskflow::input::
                        InputIndicatorSource::
                            LatinABC,
                    facesRight,
                    scale,
                    paddingPoints,
                    heading
                );
          }
          QVERIFY(body);
          QVERIFY(glyph);
          auto topArtPoint = topSource;
          auto bottomArtPoint =
              bottomSource;
          if (companion ==
              InputIndicatorCompanion::Cat) {
            const auto pose =
                inputIndicatorCatPose(
                    InputIndicatorMotionState::Idle,
                    0,
                    false
                );
            topArtPoint =
                inputIndicatorCatTorsoPoint(
                    pose, topSource
                );
            bottomArtPoint =
                inputIndicatorCatTorsoPoint(
                    pose, bottomSource
                );
          }
          const auto top =
              inputIndicatorCompanionBodyPoint(
                  companion,
                  topArtPoint,
                  facesRight,
                  1,
                  heading
              );
          const auto bottom =
              inputIndicatorCompanionBodyPoint(
                  companion,
                  bottomArtPoint,
                  facesRight,
                  1,
                  heading
              );
          const auto center =
              inputIndicatorCompanionBodyPoint(
                  companion,
                  {.x = 15, .y = 14},
                  facesRight,
                  1,
                  heading
              );
          QVERIFY(top.y > center.y);
          QVERIFY(bottom.y < center.y);
          const double topAlpha =
              sampleAlpha(
                  body,
                  companion,
                  top,
                  scale,
                  paddingPoints
              );
          const double bottomAlpha =
              sampleAlpha(
                  body,
                  companion,
                  bottom,
                  scale,
                  paddingPoints
              );
          if (topAlpha <= 0.02 ||
              bottomAlpha <= 0.02) {
            qInfo() << "upright-raster-sample"
                    << static_cast<int>(companion)
                    << facesRight
                    << scale
                    << heading
                    << topAlpha
                    << bottomAlpha;
          }
          QVERIFY(topAlpha > 0.02);
          QVERIFY(bottomAlpha > 0.02);
          const auto glyphBounds =
              bitmapAlphaBounds(glyph);
          QVERIFY(glyphBounds.width > 0);
          QVERIFY(glyphBounds.height > 0);
          for (NSInteger y = 0;
               y < glyph.pixelsHigh;
               ++y) {
            for (NSInteger x = 0;
                 x < glyph.pixelsWide;
                 ++x) {
              const double glyphAlpha =
                  [glyph colorAtX:x y:y]
                      .alphaComponent;
              const double bodyAlpha =
                  [body colorAtX:x y:y]
                      .alphaComponent;
              if (glyphAlpha > 0.02) {
                QVERIFY(bodyAlpha > 0.02);
              }
            }
          }
          [body release];
          [glyph release];
        }
      }
    }
  }
}

void InputIndicatorGeometryTests::companionRenderModelUsesUnifiedSilhouetteAndInternalLabel()
{
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };

  for (const auto companion : companions) {
    const auto model = macInputIndicatorRenderModel(companion);
    QVERIFY(!model.usesEyePrimitives);
    QVERIFY(!model.languageMirrorsWithSilhouette);
    QVERIFY(model.usesSideProfile);
    QVERIFY(model.mirrorsWithMotion);
    QVERIFY(model.sourceFacesRight);
    QCOMPARE(
        model.silhouettePrimitive,
        InputIndicatorRenderPrimitive::SilhouetteUnion
    );
    QCOMPARE(
        model.languagePrimitive,
        InputIndicatorRenderPrimitive::LanguageGlyph
    );
    QVERIFY(model.totalWidth <= 30.0);
    QVERIFY(model.totalHeight <= 28.0);
    QVERIFY(model.languageBounds.x >= model.silhouetteBounds.x);
    QVERIFY(model.languageBounds.y >= model.silhouetteBounds.y);
    QVERIFY(
        model.languageBounds.x + model.languageBounds.width <=
        model.silhouetteBounds.x + model.silhouetteBounds.width
    );
    QVERIFY(
        model.languageBounds.y + model.languageBounds.height <=
        model.silhouetteBounds.y + model.silhouetteBounds.height
    );
  }
}

void InputIndicatorGeometryTests::catRenderModelUsesSideProfileAndPersistentFacing()
{
  const auto model =
      macInputIndicatorRenderModel(InputIndicatorCompanion::Cat);
  QVERIFY(model.usesSideProfile);
  QVERIFY(model.mirrorsWithMotion);
  QVERIFY(model.sourceFacesRight);
  QVERIFY(!model.usesTorsoPad);
  QVERIFY(model.headBounds.x > model.torsoBounds.x);
  QVERIFY(
      model.tailBounds.x <
      model.torsoBounds.x
  );
  QVERIFY(model.pawBounds.y <= model.torsoBounds.y);
  QVERIFY(
      model.languageBounds.x >= model.torsoBounds.x &&
      model.languageBounds.y >= model.torsoBounds.y &&
      model.languageBounds.x + model.languageBounds.width <=
          model.torsoBounds.x + model.torsoBounds.width &&
      model.languageBounds.y + model.languageBounds.height <=
          model.torsoBounds.y + model.torsoBounds.height
  );

  const auto insideSilhouette =
      [silhouette = model.silhouetteBounds](
          const InputIndicatorRect &bounds
      ) {
        return bounds.x >= silhouette.x &&
               bounds.y >= silhouette.y &&
               bounds.x + bounds.width <=
                   silhouette.x + silhouette.width &&
               bounds.y + bounds.height <=
                   silhouette.y + silhouette.height;
      };
  QVERIFY(insideSilhouette(model.headBounds));
  QVERIFY(insideSilhouette(model.torsoBounds));
  QVERIFY(insideSilhouette(model.pawBounds));
  QVERIFY(insideSilhouette(model.tailBounds));

  QVERIFY(inputIndicatorCompanionFacesRight(false, 1.0));
  QVERIFY(!inputIndicatorCompanionFacesRight(true, -1.0));
  QVERIFY(inputIndicatorCompanionFacesRight(true, 0.0));
  QVERIFY(!inputIndicatorCompanionFacesRight(false, 0.0));
  QVERIFY(!inputIndicatorCompanionFacesRight(
      false, std::numeric_limits<double>::quiet_NaN()
  ));
}

void InputIndicatorGeometryTests::catTorsoContourExpandsWithoutPadPrimitive()
{
  const auto idle = inputIndicatorCatPose(
      InputIndicatorMotionState::Idle, 0.0, false
  );
  const auto walk = inputIndicatorCatPose(
      InputIndicatorMotionState::Walk, 0.34, false
  );
  const auto run = inputIndicatorCatPose(
      InputIndicatorMotionState::Run, 0.34, false
  );
  const double idleCenterX =
      idle.innerLanguageBounds.x +
      idle.innerLanguageBounds.width / 2.0;
  const double idleCenterY =
      idle.innerLanguageBounds.y +
      idle.innerLanguageBounds.height / 2.0;

  const auto idleUpper = inputIndicatorCatTorsoPoint(
      idle, {.x = idleCenterX, .y = idleCenterY + 2.5}
  );
  QCOMPARE(idleUpper.x, idleCenterX);
  QVERIFY(idleUpper.y > idleCenterY + 2.5);
  QVERIFY(idleUpper.y <= idleCenterY + 4.0);

  for (const auto *pose : {&walk, &run}) {
    QVERIFY(pose->torsoBounds.height >= 8.0);
    QCOMPARE(
        pose->innerLanguageBounds.width, 8.0
    );
    QCOMPARE(
        pose->innerLanguageBounds.height, 7.0
    );
    QVERIFY(pose->silhouetteBounds.width <=
        macInputIndicatorCatArtwork(pose->artworkFrame)
            .silhouetteBounds.width +
        1.5);

    const double centerX =
        pose->innerLanguageBounds.x +
        pose->innerLanguageBounds.width / 2.0;
    const double centerY =
        pose->innerLanguageBounds.y +
        pose->innerLanguageBounds.height / 2.0;
    for (const double offset : {-3.5, 3.5}) {
      const auto input =
          InputIndicatorPoint{
              .x = centerX,
              .y = centerY + offset,
          };
      const auto output =
          inputIndicatorCatTorsoPoint(*pose, input);
      QCOMPARE(output.x, input.x);
      QVERIFY(std::abs(output.y - input.y) > 0);
      QVERIFY(std::abs(output.y - input.y) <= 1.5);
    }
    const auto outside =
        inputIndicatorCatTorsoPoint(
            *pose,
            {
                .x = centerX + 9,
                .y = centerY + 4,
            }
        );
    QCOMPARE(outside.x, centerX + 9);
    QCOMPARE(outside.y, centerY + 4);
  }
}

void InputIndicatorGeometryTests::catArtworkFramesFollowApprovedPoseSheet()
{
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0.0, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::IdleNeutral
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0.25, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::IdleRise
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0.75, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::IdleFall
  );

  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Walk, 0.0, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::WalkReach
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Walk, 0.34, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::WalkPass
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Walk, 0.67, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::WalkPush
  );

  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Run, 0.0, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::RunCoil
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Run, 0.34, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::RunAir
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Run, 0.67, false
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::RunLand
  );
  QCOMPARE(
      inputIndicatorCatPose(
          InputIndicatorMotionState::Run, 0.75, true
      ).artworkFrame,
      InputIndicatorCatArtworkFrame::IdleNeutral
  );
}

void InputIndicatorGeometryTests::catIdleLookBackTimelineHoldsTurnsAndReturns()
{
  const auto initial =
      inputIndicatorCatIdleLookBackInitialState();
  auto step =
      inputIndicatorCatIdleLookBackAdvance(
          initial,
          InputIndicatorMotionState::Idle,
          1000,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::RearHold
  );
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.directionRight);
  QVERIFY(!step.frame.active);
  QVERIFY(step.frame.tailActive);
  QVERIFY(step.state.running);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          4999,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::RearHold
  );
  QCOMPARE(step.frame.amount, 0.0);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          5100,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::HeadTiltLeft
  );
  QCOMPARE(step.frame.headTilt, -1.0);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.active);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          5450,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::HeadTiltRight
  );
  QCOMPARE(step.frame.headTilt, 1.0);
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(step.frame.active);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          5975,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::Turning
  );
  QCOMPARE(step.frame.amount, 0.5);
  QVERIFY(step.frame.active);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          6200,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::GlanceHold
  );
  QCOMPARE(step.frame.amount, 1.0);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          6700,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::Returning
  );
  QCOMPARE(step.frame.amount, 1.0);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          6950,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::Returning
  );
  QCOMPARE(step.frame.amount, 0.5);

  step =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          7200,
          false
      );
  QCOMPARE(
      step.frame.phase,
      InputIndicatorCatIdleLookBackPhase::RearHold
  );
  QCOMPARE(step.frame.amount, 0.0);
  QVERIFY(!step.frame.active);
  QVERIFY(!step.frame.directionRight);

  const auto laterHold =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Idle,
          8000,
          false
      );
  QCOMPARE(
      laterHold.frame.phase,
      InputIndicatorCatIdleLookBackPhase::RearHold
  );
  QCOMPARE(laterHold.frame.amount, 0.0);

  const auto cancelled =
      inputIndicatorCatIdleLookBackAdvance(
          step.state,
          InputIndicatorMotionState::Walk,
          6500,
          false
      );
  QVERIFY(!cancelled.state.running);
  QVERIFY(!cancelled.frame.active);
  QCOMPARE(cancelled.frame.amount, 0.0);
  QVERIFY(!cancelled.frame.tailActive);

  const auto reentered =
      inputIndicatorCatIdleLookBackAdvance(
          cancelled.state,
          InputIndicatorMotionState::Idle,
          8000,
          false
      );
  QCOMPARE(
      reentered.frame.phase,
      InputIndicatorCatIdleLookBackPhase::RearHold
  );
  QCOMPARE(reentered.frame.amount, 0.0);
  QCOMPARE(
      reentered.state.startedMilliseconds,
      8000.0
  );
  QVERIFY(reentered.frame.tailActive);
  QCOMPARE(reentered.frame.tailSway, 0.0);

  const auto reduced =
      inputIndicatorCatIdleLookBackAdvance(
          initial,
          InputIndicatorMotionState::Idle,
          10000,
          true
      );
  QVERIFY(!reduced.state.running);
  QVERIFY(!reduced.frame.active);
  QCOMPARE(reduced.frame.amount, 0.0);
  QVERIFY(!reduced.frame.tailActive);
  QCOMPARE(reduced.frame.tailSway, 0.0);

  const auto tailStart =
      inputIndicatorCatIdleLookBackAdvance(
          initial,
          InputIndicatorMotionState::Idle,
          1000,
          false
      );
  const auto quarterTail =
      inputIndicatorCatIdleLookBackAdvance(
          tailStart.state,
          InputIndicatorMotionState::Idle,
          2800,
          false
      );
  const auto oppositeTail =
      inputIndicatorCatIdleLookBackAdvance(
          quarterTail.state,
          InputIndicatorMotionState::Idle,
          6400,
          false
      );
  QVERIFY(
      quarterTail.frame.tailSway > 0.95
  );
  QVERIFY(
      oppositeTail.frame.tailSway < -0.95
  );
}

void InputIndicatorGeometryTests::catIdleLookBackDeformsOnlyUpperHead()
{
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle,
          0,
          false
      );
  const InputIndicatorPoint paw{
      .x = 11.0,
      .y = 4.2,
  };
  const InputIndicatorPoint tail{
      .x = 3.3,
      .y = 6.3,
  };
  const InputIndicatorPoint shoulder{
      .x = 18.5,
      .y = 14.0,
  };
  const InputIndicatorPoint ear{
      .x = 18.0,
      .y = 20.0,
  };
  const InputIndicatorCatIdleLookBackFrame rightPeak{
      .phase =
          InputIndicatorCatIdleLookBackPhase::GlanceHold,
      .progress = 1,
      .amount = 1,
      .directionRight = true,
      .active = true,
  };
  const InputIndicatorCatIdleLookBackFrame leftPeak{
      .phase =
          InputIndicatorCatIdleLookBackPhase::GlanceHold,
      .progress = 1,
      .amount = 1,
      .directionRight = false,
      .active = true,
  };

  const auto restShoulder =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          shoulder,
          {}
      );
  QCOMPARE(restShoulder.x, shoulder.x);
  QCOMPARE(restShoulder.y, shoulder.y);
  const auto rightPaw =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          paw,
          rightPeak
      );
  const auto leftTail =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          tail,
          leftPeak
      );
  QCOMPARE(rightPaw.x, paw.x);
  QCOMPARE(rightPaw.y, paw.y);
  QCOMPARE(leftTail.x, tail.x);
  QCOMPARE(leftTail.y, tail.y);

  InputIndicatorCatIdleLookBackFrame
      tailLeftPeak{
          .tailSway = -1,
          .tailActive = true,
      };
  const auto swayedTail =
      inputIndicatorCatIdleRearTailPoint(
          pose,
          tail,
          tailLeftPeak
      );
  const auto fixedPaw =
      inputIndicatorCatIdleRearTailPoint(
          pose,
          paw,
          tailLeftPeak
      );
  QVERIFY(
      std::hypot(
          swayedTail.x - tail.x,
          swayedTail.y - tail.y
      ) >= 0.65
  );
  QVERIFY(
      std::hypot(
          swayedTail.x - tail.x,
          swayedTail.y - tail.y
      ) <= 1.0
  );
  QCOMPARE(fixedPaw.x, paw.x);
  QCOMPARE(fixedPaw.y, paw.y);

  const auto rightShoulder =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          shoulder,
          rightPeak
      );
  const auto leftShoulder =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          shoulder,
          leftPeak
      );
  const auto rightEar =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          ear,
          rightPeak
      );
  QVERIFY(rightShoulder.x > shoulder.x + 0.6);
  QVERIFY(leftShoulder.x < shoulder.x - 0.6);
  QVERIFY(
      std::hypot(
          rightEar.x - ear.x,
          rightEar.y - ear.y
      ) > 0.8
  );
  QVERIFY(
      std::hypot(
          rightEar.x - ear.x,
          rightEar.y - ear.y
      ) <= 2.8
  );

  InputIndicatorCatIdleLookBackFrame
      leftTick{
          .phase =
              InputIndicatorCatIdleLookBackPhase::HeadTiltLeft,
          .progress = 0.5,
          .headTilt = -1,
          .directionRight = true,
          .active = true,
      };
  InputIndicatorCatIdleLookBackFrame
      rightTick{
          .phase =
              InputIndicatorCatIdleLookBackPhase::HeadTiltRight,
          .progress = 0.5,
          .headTilt = 1,
          .directionRight = true,
          .active = true,
      };
  const auto leftTickEar =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          ear,
          leftTick
      );
  const auto rightTickEar =
      inputIndicatorCatIdleLookBackPoint(
          pose,
          ear,
          rightTick
      );
  QVERIFY(leftTickEar.x < ear.x);
  QVERIFY(rightTickEar.x > ear.x);
  const double leftTickDistance =
      std::hypot(
          leftTickEar.x - ear.x,
          leftTickEar.y - ear.y
      );
  const double rightTickDistance =
      std::hypot(
          rightTickEar.x - ear.x,
          rightTickEar.y - ear.y
      );
  QVERIFY(leftTickDistance > 0.05);
  QVERIFY(rightTickDistance > 0.05);
  QVERIFY(leftTickDistance <= 1.2);
  QVERIFY(rightTickDistance <= 1.2);
}

void InputIndicatorGeometryTests::catIdleRearIsTallAndLookBackStaysContained()
{
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle,
          0,
          false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(
          pose.artworkFrame
      );
  double bodyMinX =
      std::numeric_limits<double>::infinity();
  double bodyMaxX =
      -std::numeric_limits<double>::infinity();
  double bodyMinY =
      std::numeric_limits<double>::infinity();
  double bodyMaxY =
      -std::numeric_limits<double>::infinity();
  double rearHeadMaxX =
      -std::numeric_limits<double>::infinity();
  double peekHeadMaxX =
      -std::numeric_limits<double>::infinity();
  bool leftEar = false;
  bool rightEar = false;
  for (const auto &command : artwork.near) {
    const std::array<InputIndicatorPoint, 3> points{
        InputIndicatorPoint{
            .x = command.x1, .y = command.y1},
        InputIndicatorPoint{
            .x = command.x2, .y = command.y2},
        InputIndicatorPoint{
            .x = command.x3, .y = command.y3},
    };
    const int count =
        command.type ==
                MacInputIndicatorCatPathCommandType::Cubic
            ? 3
            : 1;
    for (int index = 0;
         index < count;
         ++index) {
      const auto point =
          points[static_cast<size_t>(index)];
      if (point.x < 7.5) {
        continue;
      }
      bodyMinX = std::min(bodyMinX, point.x);
      bodyMaxX = std::max(bodyMaxX, point.x);
      bodyMinY = std::min(bodyMinY, point.y);
      bodyMaxY = std::max(bodyMaxY, point.y);
      if (point.y >= 19.0 &&
          point.x <= 14.0) {
        leftEar = true;
      }
      if (point.y >= 19.0 &&
          point.x >= 16.0) {
        rightEar = true;
      }
      if (point.y >= 14.0) {
        rearHeadMaxX =
            std::max(
                rearHeadMaxX,
                point.x
            );
        const auto peekPoint =
            inputIndicatorCatIdleLookBackPoint(
                pose,
                point,
                {
                    .phase =
                        InputIndicatorCatIdleLookBackPhase::GlanceHold,
                    .progress = 1,
                    .amount = 1,
                    .directionRight = true,
                    .active = true,
                }
            );
        peekHeadMaxX =
            std::max(
                peekHeadMaxX,
                peekPoint.x
            );
      }
    }
  }
  QVERIFY(
      bodyMaxY - bodyMinY >= 17.0
  );
  QVERIFY(
      bodyMaxX - bodyMinX <= 15.5
  );
  QVERIFY(leftEar);
  QVERIFY(rightEar);
  QVERIFY(bodyMaxY >= 20.0);
  const double headReveal =
      peekHeadMaxX - rearHeadMaxX;
  QVERIFY(
      headReveal >= 0.8 &&
      headReveal <= 2.4
  );

  const InputIndicatorCatIdleTailFrame tail;
  const InputIndicatorCatIdleLookBackFrame
      rear{};
  const InputIndicatorCatIdleLookBackFrame
      peak{
          .phase =
              InputIndicatorCatIdleLookBackPhase::GlanceHold,
          .progress = 1,
          .amount = 1,
          .directionRight = true,
          .active = true,
      };
  NSBitmapImageRep *rearBody =
      catBodyBitmap(
          pose,
          artwork,
          tail,
          true,
          5,
          4,
          false,
          {},
          0,
          true,
          1,
          false,
          deskflow::input::InputIndicatorSource::LatinABC,
          std::nullopt,
          1,
          rear
      );
  NSBitmapImageRep *peakBody =
      catBodyBitmap(
          pose,
          artwork,
          tail,
          true,
          5,
          4,
          false,
          {},
          0,
          true,
          1,
          false,
          deskflow::input::InputIndicatorSource::LatinABC,
          std::nullopt,
          1,
          peak
      );
  QVERIFY(rearBody);
  QVERIFY(peakBody);
  const auto rearBounds =
      bitmapAlphaBounds(rearBody);
  const auto peakBounds =
      bitmapAlphaBounds(peakBody);
  qInfo()
      << "cat-idle-lookback-raster"
      << rearBounds.x
      << rearBounds.width
      << peakBounds.x
      << peakBounds.width
      << rearBounds.height
      << peakBounds.height
      << headReveal
      << bitmapChangedPixels(
             rearBody,
             peakBody
         );
  QVERIFY(
      peakBounds.x + peakBounds.width <=
      rearBounds.x + rearBounds.width + 14
  );
  QVERIFY(
      bitmapChangedPixels(
          rearBody,
          peakBody
      ) >= 40
  );
  QCOMPARE(
      peakBounds.height >= rearBounds.height - 6,
      true
  );

  const NSInteger anchoredY =
      static_cast<NSInteger>(
          std::ceil(
              (
                  4 +
                  macInputIndicatorDisplayPoint(
                      {.x = 0, .y = 7.5}
                  ).y
              ) *
              5
          )
      );
  for (NSInteger y = 0;
       y < std::min(
               anchoredY,
               rearBody.pixelsHigh
           );
       ++y) {
    for (NSInteger x = 0;
         x < rearBody.pixelsWide;
         ++x) {
      QCOMPARE(
          [rearBody colorAtX:x y:y]
              .alphaComponent,
          [peakBody colorAtX:x y:y]
              .alphaComponent
      );
    }
  }
  [rearBody release];
  [peakBody release];
}

void InputIndicatorGeometryTests::catFaceRoundingPreservesIdleRearAndSoftensMovingPoses()
{
  const struct
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatArtworkFrame frame;
  } poses[] = {
      {InputIndicatorMotionState::Idle, 0.0, InputIndicatorCatArtworkFrame::IdleNeutral},
      {InputIndicatorMotionState::Idle, 0.25, InputIndicatorCatArtworkFrame::IdleRise},
      {InputIndicatorMotionState::Idle, 0.75, InputIndicatorCatArtworkFrame::IdleFall},
      {InputIndicatorMotionState::Walk, 0.0, InputIndicatorCatArtworkFrame::WalkReach},
      {InputIndicatorMotionState::Walk, 0.34, InputIndicatorCatArtworkFrame::WalkPass},
      {InputIndicatorMotionState::Walk, 0.67, InputIndicatorCatArtworkFrame::WalkPush},
      {InputIndicatorMotionState::Run, 0.0, InputIndicatorCatArtworkFrame::RunCoil},
      {InputIndicatorMotionState::Run, 0.34, InputIndicatorCatArtworkFrame::RunAir},
      {InputIndicatorMotionState::Run, 0.67, InputIndicatorCatArtworkFrame::RunLand},
  };
  using Source = deskflow::input::InputIndicatorSource;
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0, M_PI / 4, M_PI / 2, 3 * M_PI / 4, M_PI, 5 * M_PI / 4, 3 * M_PI / 2, 7 * M_PI / 4,
  };
  int rasterCases = 0;
  for (const auto &testPose : poses) {
    const auto pose = inputIndicatorCatPose(testPose.state, testPose.phase, false);
    QCOMPARE(pose.artworkFrame, testPose.frame);
    const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
    double rawMaximumX = -1;
    double roundedMaximumX = -1;
    const auto visit = [&](InputIndicatorPoint point) {
      if (point.x < pose.headBounds.x || point.y < pose.headBounds.y ||
          point.y > pose.headBounds.y + pose.headBounds.height) {
        return;
      }
      rawMaximumX = std::max(rawMaximumX, point.x);
      const auto rounded =
          inputIndicatorCatRoundedFacePoint(point, pose);
      roundedMaximumX = std::max(roundedMaximumX, rounded.x);
      QVERIFY(rounded.x <= point.x + 1e-9);
    };
    for (const auto &command : artwork.near) {
      visit({.x = command.x1, .y = command.y1});
      if (command.type == MacInputIndicatorCatPathCommandType::Cubic) {
        visit({.x = command.x2, .y = command.y2});
        visit({.x = command.x3, .y = command.y3});
      }
    }
    QVERIFY(rawMaximumX > pose.headBounds.x);
    qInfo() << "cat-rounded-face" << static_cast<int>(pose.artworkFrame) << rawMaximumX << roundedMaximumX;
    if (testPose.state ==
        InputIndicatorMotionState::Idle) {
      QVERIFY(
          std::abs(
              rawMaximumX -
              roundedMaximumX
          ) <= 1e-9
      );
    } else {
      QVERIFY(
          rawMaximumX -
              roundedMaximumX >=
          0.25
      );
    }

    const InputIndicatorPoint body{
        .x = pose.torsoBounds.x,
        .y = pose.torsoBounds.y + pose.torsoBounds.height / 2.0,
    };
    const auto roundedBody =
        inputIndicatorCatRoundedFacePoint(body, pose);
    QCOMPARE(roundedBody.x, body.x);
    QCOMPARE(roundedBody.y, body.y);
    const InputIndicatorPoint labelCenter{
        .x = pose.innerLanguageBounds.x + pose.innerLanguageBounds.width / 2.0,
        .y = pose.innerLanguageBounds.y + pose.innerLanguageBounds.height / 2.0,
    };
    const auto roundedLabel =
        inputIndicatorCatRoundedFacePoint(labelCenter, pose);
    QCOMPARE(roundedLabel.x, labelCenter.x);
    QCOMPARE(roundedLabel.y, labelCenter.y);

    constexpr int kRasterScale = 5;
    constexpr int kPaddingPoints = 4;
    const InputIndicatorCatIdleTailFrame tail;
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
    const NSInteger canvasLeft = kPaddingPoints * kRasterScale;
    const NSInteger canvasRight = (kPaddingPoints + style.canvasWidth) * kRasterScale;
    const NSInteger canvasTop = (kPaddingPoints + style.canvasHeight) * kRasterScale;
    for (const bool facesRight : facings) {
      for (const auto source : sources) {
        for (const double heading : headings) {
          const auto bodyColor = macInputIndicatorBodyColor(source, InputIndicatorTone::Automatic);
          NSBitmapImageRep *body = catBodyBitmap(
              pose, artwork, tail, facesRight, kRasterScale, kPaddingPoints, true, {}, heading, true, 1, false, source,
              bodyColor, 0.65
          );
          NSBitmapImageRep *glyph =
              catGlyphBitmap(pose, testPose.state, facesRight, kRasterScale, kPaddingPoints, source, heading, true);
          QVERIFY(body);
          QVERIFY(glyph);
          const auto bodyBounds = bitmapAlphaBounds(body);
          QVERIFY(bodyBounds.width > 0);
          QVERIFY(bodyBounds.x >= canvasLeft);
          QVERIFY(bodyBounds.x + bodyBounds.width <= canvasRight);
          QVERIFY(bodyBounds.y >= canvasLeft);
          QVERIFY(bodyBounds.y + bodyBounds.height <= canvasTop);
          for (NSInteger y = 0; y < glyph.pixelsHigh; ++y) {
            for (NSInteger x = 0; x < glyph.pixelsWide; ++x) {
              if ([glyph colorAtX:x y:y].alphaComponent <= 0.02) {
                continue;
              }
              QVERIFY([body colorAtX:x y:y].alphaComponent > 0.02);
            }
          }
          [body release];
          [glyph release];
          ++rasterCases;
        }
      }
    }
  }
  QCOMPARE(rasterCases, 288);
}

void InputIndicatorGeometryTests::catIdleRearViewRemovesSideProfile()
{
  constexpr double kReleasedFrontalExtent = 23.51;
  constexpr double kSquatRearEarTop = 15.94;
  const InputIndicatorCatArtworkFrame frames[] = {
      InputIndicatorCatArtworkFrame::IdleRise,
      InputIndicatorCatArtworkFrame::IdleNeutral,
      InputIndicatorCatArtworkFrame::IdleFall,
  };
  const InputIndicatorCatIdleTailFrame tail;
  const InputIndicatorCatStartleFrame startle;
  for (const auto frame : frames) {
    const double phase =
        frame == InputIndicatorCatArtworkFrame::IdleRise
            ? 0.25
            : frame == InputIndicatorCatArtworkFrame::IdleFall
                  ? 0.75
                  : 0.0;
    const auto pose =
        inputIndicatorCatPose(
            InputIndicatorMotionState::Idle,
            phase,
            false
        );
    QCOMPARE(pose.artworkFrame, frame);
    const auto artwork =
        macInputIndicatorCatArtwork(frame);
    std::vector<InputIndicatorPoint> samples;
    InputIndicatorPoint current;
    const auto transform =
        [&](InputIndicatorPoint point) {
          return inputIndicatorCatArtworkPoint(
              pose,
              point,
              tail,
              startle,
              InputIndicatorCatArtworkPart::Near,
              true,
              1,
              0
          );
        };
    for (const auto &command : artwork.near) {
      if (command.type ==
          MacInputIndicatorCatPathCommandType::Move) {
        current = transform({
            .x = command.x1,
            .y = command.y1,
        });
        samples.push_back(current);
        continue;
      }
      if (command.type ==
          MacInputIndicatorCatPathCommandType::Line) {
        current = transform({
            .x = command.x1,
            .y = command.y1,
        });
        samples.push_back(current);
        continue;
      }
      if (command.type !=
          MacInputIndicatorCatPathCommandType::Cubic) {
        continue;
      }
      const auto control1 = transform({
          .x = command.x1,
          .y = command.y1,
      });
      const auto control2 = transform({
          .x = command.x2,
          .y = command.y2,
      });
      const auto end = transform({
          .x = command.x3,
          .y = command.y3,
      });
      for (int step = 1; step <= 40; ++step) {
        const double t = step / 40.0;
        const double inverse = 1.0 - t;
        samples.push_back({
            .x =
                inverse * inverse * inverse *
                    current.x +
                3.0 * inverse * inverse * t *
                    control1.x +
                3.0 * inverse * t * t *
                    control2.x +
                t * t * t * end.x,
            .y =
                inverse * inverse * inverse *
                    current.y +
                3.0 * inverse * inverse * t *
                    control1.y +
                3.0 * inverse * t * t *
                    control2.y +
                t * t * t * end.y,
        });
      }
      current = end;
    }

    double headMaximumX = -1;
    double headMaximumY = -1;
    bool hasLeftEar = false;
    bool hasRightEar = false;
    for (const auto &point : samples) {
      if (point.y < 11.5) {
        continue;
      }
      headMaximumX =
          std::max(headMaximumX, point.x);
      headMaximumY =
          std::max(headMaximumY, point.y);
      if (point.y >= 15.8 &&
          point.x <= 14.5) {
        hasLeftEar = true;
      }
      if (point.y >= 15.8 &&
          point.x >= 16.5) {
        hasRightEar = true;
      }
    }
    qInfo()
        << "cat-idle-rear-contract"
        << static_cast<int>(frame)
        << headMaximumX
        << headMaximumY;
    QVERIFY2(
        kReleasedFrontalExtent -
                headMaximumX >=
            1.20,
        qPrintable(
            QStringLiteral(
                "%1: frontal reduction %2"
            )
                .arg(static_cast<int>(frame))
                .arg(
                    kReleasedFrontalExtent -
                    headMaximumX
                )
        )
    );
    QVERIFY2(
        headMaximumY -
                kSquatRearEarTop >=
            4.50,
        qPrintable(
            QStringLiteral(
                "%1: upright ear rise %2"
            )
                .arg(static_cast<int>(frame))
                .arg(
                    headMaximumY -
                    kSquatRearEarTop
                )
        )
    );
    QVERIFY(hasLeftEar);
    QVERIFY(hasRightEar);

    double frontalMinimumY =
        std::numeric_limits<double>::infinity();
    double frontalMaximumY =
        -std::numeric_limits<double>::infinity();
    for (const auto &point : samples) {
      if (point.y < 11.5 ||
          headMaximumX - point.x > 0.50) {
        continue;
      }
      frontalMinimumY =
          std::min(frontalMinimumY, point.y);
      frontalMaximumY =
          std::max(frontalMaximumY, point.y);
    }
    QVERIFY2(
        frontalMaximumY - frontalMinimumY >= 1.0,
        qPrintable(
            QStringLiteral(
                "%1: frontal support %2"
            )
                .arg(static_cast<int>(frame))
                .arg(
                    frontalMaximumY -
                    frontalMinimumY
                )
        )
    );

    NSBitmapImageRep *near =
        catPartMask(
            pose,
            tail,
            5,
            5.0,
            true,
            true,
            0.0
        );
    NSBitmapImageRep *releasedNear =
        catPartMask(
            pose,
            tail,
            5,
            5.0,
            true,
            true,
            0.0,
            false,
            true
        );
    QVERIFY(near);
    QVERIFY(releasedNear);
    const auto nearBounds =
        bitmapAlphaBounds(near);
    const auto releasedBounds =
        bitmapAlphaBounds(releasedNear);
    QVERIFY(nearBounds.width > 0);
    QVERIFY(releasedBounds.width > 0);
    const NSInteger rearTop =
        static_cast<NSInteger>(
            std::lround(
                nearBounds.y
            )
        );
    const NSInteger releasedTop =
        static_cast<NSInteger>(
            std::lround(
                releasedBounds.y
            )
        );
    const NSInteger rearTip =
        static_cast<NSInteger>(
            std::lround(
                nearBounds.x +
                nearBounds.width
            )
        );
    const NSInteger releasedTip =
        static_cast<NSInteger>(
            std::lround(
                releasedBounds.x +
                releasedBounds.width
            )
        );
    qInfo()
        << "cat-idle-rear-raster"
        << static_cast<int>(frame)
        << releasedTip - rearTip
        << releasedTop - rearTop;
    QVERIFY(releasedTip - rearTip >= 30);
    QVERIFY(releasedTop - rearTop >= 15);
    const auto style =
        macInputIndicatorPanelStyle(
            InputIndicatorCompanion::Cat,
            5.0
        );
    const auto frontalBoundary =
        macInputIndicatorDisplayPoint(
            {
                .x = 22.0,
                .y = 0.0,
            },
            5.0
        );
    const NSInteger maximumPixelX =
        static_cast<NSInteger>(
            std::lround(
                (
                    frontalBoundary.x +
                    style.canvasOffsetX
                ) * 5.0
            )
        );
    for (NSInteger y = 0;
         y < near.pixelsHigh;
         ++y) {
      for (NSInteger x = 0;
           x < near.pixelsWide;
           ++x) {
        if ([near colorAtX:x y:y].alphaComponent <=
            0.02) {
          continue;
        }
        QVERIFY2(
            x <= maximumPixelX + 8,
            qPrintable(
                QStringLiteral(
                    "%1: frontal pixel too far right (%2,%3)"
                )
                    .arg(static_cast<int>(frame))
                    .arg(x)
                    .arg(y)
            )
        );
      }
    }
    [releasedNear release];
    [near release];
  }
}

void InputIndicatorGeometryTests::catIdleRearSupportPreservesTangents()
{
  struct TransformedCommand
  {
    MacInputIndicatorCatPathCommandType type;
    InputIndicatorPoint start;
    InputIndicatorPoint control1;
    InputIndicatorPoint control2;
    InputIndicatorPoint end;
  };
  const InputIndicatorCatArtworkFrame frames[] = {
      InputIndicatorCatArtworkFrame::IdleRise,
      InputIndicatorCatArtworkFrame::IdleNeutral,
      InputIndicatorCatArtworkFrame::IdleFall,
  };
  const InputIndicatorCatIdleTailFrame tail;
  const InputIndicatorCatStartleFrame startle;

  for (const auto frame : frames) {
    const auto phase =
        frame == InputIndicatorCatArtworkFrame::IdleRise
            ? 0.25
            : frame == InputIndicatorCatArtworkFrame::IdleFall
                  ? 0.75
                  : 0.0;
    const auto pose = inputIndicatorCatPose(
        InputIndicatorMotionState::Idle, phase, false
    );
    QCOMPARE(pose.artworkFrame, frame);
    const auto artwork = macInputIndicatorCatArtwork(frame);

    double farRawMaximumX = -1;
    double farRoundedMaximumX = -1;
    double farRawMinimumY = std::numeric_limits<double>::infinity();
    double farRoundedMinimumY = std::numeric_limits<double>::infinity();
    InputIndicatorPoint farRawMinimumPoint;
    InputIndicatorPoint farRoundedMinimumPoint;
    double nearEarInset = 0;
    bool nearChanged = false;
    bool farChanged = false;
    const auto checkCommands =
        [&](std::span<const MacInputIndicatorCatPathCommand> commands,
            InputIndicatorCatArtworkPart part) {
          for (const auto &command : commands) {
            if (command.type ==
                MacInputIndicatorCatPathCommandType::Close) {
              continue;
            }
            const std::array<InputIndicatorPoint, 3> points{
                InputIndicatorPoint{.x = command.x1, .y = command.y1},
                InputIndicatorPoint{.x = command.x2, .y = command.y2},
                InputIndicatorPoint{.x = command.x3, .y = command.y3},
            };
            const auto count =
                command.type == MacInputIndicatorCatPathCommandType::Cubic
                    ? 3
                    : 1;
            for (int index = 0; index < count; ++index) {
              const auto point = points[static_cast<size_t>(index)];
              const bool nearPart =
                  part == InputIndicatorCatArtworkPart::Near;
              const auto legacy = legacyCatArtworkPoint(
                  pose, point, tail, nearPart, startle,
                  true, 1, 0
              );
              const auto rounded =
                  inputIndicatorCatArtworkPoint(
                      pose,
                      point,
                      tail,
                      startle,
                      part,
                      true,
                      1,
                      0
                  );
              const bool changed =
                      std::abs(legacy.x - rounded.x) > 1e-9 ||
                      std::abs(legacy.y - rounded.y) > 1e-9;
              const double frontPawTop =
                  pose.frontPawBounds.y +
                  pose.frontPawBounds.height +
                  0.75;
              const double frontPawFaceX =
                  pose.frontPawBounds.x +
                  pose.frontPawBounds.width +
                  1.75;
              const bool inFrontPawTransition =
                  point.y <= frontPawTop &&
                  (nearPart ||
                   point.x <= frontPawFaceX);
              if (inFrontPawTransition) {
                QVERIFY2(
                    !changed,
                    qPrintable(
                        QStringLiteral(
                            "frame=%1 part=%2 paw point=(%3,%4)"
                        )
                            .arg(static_cast<int>(frame))
                            .arg(
                                nearPart
                                    ? QStringLiteral("near")
                                    : QStringLiteral("far")
                            )
                            .arg(point.x)
                            .arg(point.y)
                    )
                );
              }
              if (nearPart) {
                nearChanged |= changed;
                nearEarInset = std::max(
                    nearEarInset,
                    std::abs(rounded.y - legacy.y)
                );
              } else {
                farChanged |= changed;
                farRawMaximumX = std::max(
                    farRawMaximumX, legacy.x
                );
                farRoundedMaximumX = std::max(
                    farRoundedMaximumX, rounded.x
                );
                if (legacy.y < farRawMinimumY) {
                  farRawMinimumY = legacy.y;
                  farRawMinimumPoint = legacy;
                }
                if (rounded.y < farRoundedMinimumY) {
                  farRoundedMinimumY = rounded.y;
                  farRoundedMinimumPoint = rounded;
                }
              }
            }
          }
        };
    const auto transformedCommands =
        [&](std::span<const MacInputIndicatorCatPathCommand> commands,
            InputIndicatorCatArtworkPart part,
            bool current) {
          std::vector<TransformedCommand> result;
          InputIndicatorPoint currentPoint;
          for (const auto &command : commands) {
            if (command.type ==
                MacInputIndicatorCatPathCommandType::Close) {
              continue;
            }
            const bool nearPart =
                part == InputIndicatorCatArtworkPart::Near;
            const auto transform =
                [&](InputIndicatorPoint point) {
                  return current
                      ? inputIndicatorCatArtworkPoint(
                            pose,
                            point,
                            tail,
                            startle,
                            part,
                            true,
                            1,
                            0
                        )
                      : legacyCatArtworkPoint(
                            pose,
                            point,
                            tail,
                            nearPart,
                            startle
                        );
                };
            if (command.type ==
                MacInputIndicatorCatPathCommandType::Move) {
              currentPoint = transform({
                  .x = command.x1,
                  .y = command.y1,
              });
              result.push_back({
                  .type = command.type,
                  .start = currentPoint,
                  .control1 = currentPoint,
                  .control2 = currentPoint,
                  .end = currentPoint,
              });
              continue;
            }
            const auto start = currentPoint;
            const auto control1 = transform({
                .x = command.x1,
                .y = command.y1,
            });
            const auto control2 = transform({
                .x = command.x2,
                .y = command.y2,
            });
            const auto end =
                command.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? transform({
                          .x = command.x3,
                          .y = command.y3,
                      })
                    : control1;
            result.push_back({
                .type = command.type,
                .start = start,
                .control1 = control1,
                .control2 = control2,
                .end = end,
            });
            currentPoint = end;
          }
          return result;
        };
    const auto tangentCosine =
        [](InputIndicatorPoint incoming,
           InputIndicatorPoint outgoing) {
          const auto incomingLength =
              std::hypot(incoming.x, incoming.y);
          const auto outgoingLength =
              std::hypot(outgoing.x, outgoing.y);
          if (incomingLength <= 1e-12 ||
              outgoingLength <= 1e-12) {
            return 1.0;
          }
          return (
              incoming.x * outgoing.x +
              incoming.y * outgoing.y
          ) / (incomingLength * outgoingLength);
        };
    const auto checkTangents =
        [&](std::span<const MacInputIndicatorCatPathCommand> commands,
            InputIndicatorCatArtworkPart part) {
          const auto legacy =
              transformedCommands(commands, part, false);
          const auto current =
              transformedCommands(commands, part, true);
          for (size_t index = 1;
               index < legacy.size();
               ++index) {
            const auto &previousLegacy =
                legacy[index - 1];
            const auto &commandLegacy =
                legacy[index];
            const auto &previousCurrent =
                current[index - 1];
            const auto &commandCurrent =
                current[index];
            if (commandLegacy.type ==
                    MacInputIndicatorCatPathCommandType::Move ||
                previousLegacy.type ==
                    MacInputIndicatorCatPathCommandType::Move) {
              continue;
            }
            const auto incomingLegacy =
                previousLegacy.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? InputIndicatorPoint{
                          .x =
                              previousLegacy.end.x -
                              previousLegacy.control2.x,
                          .y =
                              previousLegacy.end.y -
                              previousLegacy.control2.y,
                      }
                    : InputIndicatorPoint{
                          .x =
                              previousLegacy.end.x -
                              previousLegacy.start.x,
                          .y =
                              previousLegacy.end.y -
                              previousLegacy.start.y,
                      };
            const auto outgoingLegacy =
                commandLegacy.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? InputIndicatorPoint{
                          .x =
                              commandLegacy.control1.x -
                              commandLegacy.start.x,
                          .y =
                              commandLegacy.control1.y -
                              commandLegacy.start.y,
                      }
                    : InputIndicatorPoint{
                          .x =
                              commandLegacy.end.x -
                              commandLegacy.start.x,
                          .y =
                              commandLegacy.end.y -
                              commandLegacy.start.y,
                      };
            const auto incomingCurrent =
                previousCurrent.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? InputIndicatorPoint{
                          .x =
                              previousCurrent.end.x -
                              previousCurrent.control2.x,
                          .y =
                              previousCurrent.end.y -
                              previousCurrent.control2.y,
                      }
                    : InputIndicatorPoint{
                          .x =
                              previousCurrent.end.x -
                              previousCurrent.start.x,
                          .y =
                              previousCurrent.end.y -
                              previousCurrent.start.y,
                      };
            const auto outgoingCurrent =
                commandCurrent.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? InputIndicatorPoint{
                          .x =
                              commandCurrent.control1.x -
                              commandCurrent.start.x,
                          .y =
                              commandCurrent.control1.y -
                              commandCurrent.start.y,
                      }
                    : InputIndicatorPoint{
                          .x =
                              commandCurrent.end.x -
                              commandCurrent.start.x,
                          .y =
                              commandCurrent.end.y -
                              commandCurrent.start.y,
                      };
            const auto legacyCosine =
                tangentCosine(
                    incomingLegacy, outgoingLegacy
                );
            const auto currentCosine =
                tangentCosine(
                    incomingCurrent, outgoingCurrent
                );
            if (legacyCosine >= 0.0) {
              QVERIFY2(
                  currentCosine >= legacyCosine - 0.12,
                  qPrintable(
                      QStringLiteral(
                          "frame=%1 part=%2 join=%3 tangent legacy=%4 current=%5"
                      )
                          .arg(static_cast<int>(frame))
                          .arg(
                              part ==
                                      InputIndicatorCatArtworkPart::Near
                                  ? QStringLiteral("near")
                                  : QStringLiteral("far")
                          )
                          .arg(static_cast<qulonglong>(index))
                          .arg(legacyCosine)
                          .arg(currentCosine)
                  )
              );
            }
          }
        };
    checkCommands(
        artwork.near,
        InputIndicatorCatArtworkPart::Near
    );
    checkCommands(
        artwork.far,
        InputIndicatorCatArtworkPart::Far
    );
    checkTangents(
        artwork.near,
        InputIndicatorCatArtworkPart::Near
    );
    checkTangents(
        artwork.far,
        InputIndicatorCatArtworkPart::Far
    );

    QVERIFY(!nearChanged);
    QVERIFY(!farChanged);
    qInfo()
        << "cat-idle-rear-source-delta"
        << static_cast<int>(frame)
        << nearEarInset;
    QVERIFY(nearEarInset <= 1e-9);
    qInfo()
        << "cat-idle-far-face"
        << static_cast<int>(frame)
        << farRawMaximumX
        << farRoundedMaximumX
        << farRawMinimumPoint.x
        << farRawMinimumPoint.y
        << farRoundedMinimumPoint.x
        << farRoundedMinimumPoint.y;
    QVERIFY2(
        std::abs(
            farRawMaximumX -
            farRoundedMaximumX
        ) <= 1e-9,
        qPrintable(
            QStringLiteral("%1: far x delta %2")
                .arg(static_cast<int>(frame))
                .arg(
                    farRawMaximumX -
                    farRoundedMaximumX
                )
        )
    );
    QVERIFY2(
        std::abs(
            farRoundedMinimumY - farRawMinimumY
        ) <= 1e-9,
        qPrintable(
            QStringLiteral("%1: far paw y delta %2")
                .arg(static_cast<int>(frame))
                .arg(
                    farRoundedMinimumY -
                    farRawMinimumY
                )
        )
    );
    for (const auto &command : artwork.far) {
      const std::array<InputIndicatorPoint, 3> points{
          InputIndicatorPoint{
              .x = command.x1, .y = command.y1},
          InputIndicatorPoint{
              .x = command.x2, .y = command.y2},
          InputIndicatorPoint{
              .x = command.x3, .y = command.y3},
      };
      const int count =
          command.type ==
                  MacInputIndicatorCatPathCommandType::Cubic
              ? 3
              : 1;
      for (int index = 0;
           index < count;
           ++index) {
        QVERIFY2(
            points[static_cast<size_t>(index)].y <=
                pose.innerLanguageBounds.y + 0.1,
            qPrintable(
                QStringLiteral(
                    "%1: rear far support entered head at y=%2"
                )
                    .arg(static_cast<int>(frame))
                    .arg(
                        points[static_cast<size_t>(index)].y
                    )
            )
        );
      }
    }
  }
}

void InputIndicatorGeometryTests::catMovingFacePathsStayPointEquivalent()
{
  const struct
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatArtworkFrame frame;
  } poses[] = {
      {InputIndicatorMotionState::Walk, 0.0, InputIndicatorCatArtworkFrame::WalkReach},
      {InputIndicatorMotionState::Walk, 0.34, InputIndicatorCatArtworkFrame::WalkPass},
      {InputIndicatorMotionState::Walk, 0.67, InputIndicatorCatArtworkFrame::WalkPush},
      {InputIndicatorMotionState::Run, 0.0, InputIndicatorCatArtworkFrame::RunCoil},
      {InputIndicatorMotionState::Run, 0.34, InputIndicatorCatArtworkFrame::RunAir},
      {InputIndicatorMotionState::Run, 0.67, InputIndicatorCatArtworkFrame::RunLand},
  };
  const InputIndicatorCatIdleTailFrame tail{
      .motion = InputIndicatorCatIdleTailMotion::RelaxedSway,
      .progress = 0.6,
      .active = true,
  };
  const InputIndicatorCatStartleFrame startle{
      .active = true,
      .progress = 0.42,
      .recoilOffsetX = -0.2,
      .horizontalScale = 0.96,
      .dorsalLift = 0.7,
      .haloScale = 1.04,
      .haloAlpha = 0.08,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0, M_PI / 4, M_PI / 2, 3 * M_PI / 4,
      M_PI, 5 * M_PI / 4, 3 * M_PI / 2, 7 * M_PI / 4,
  };
  for (const auto &testPose : poses) {
    const auto pose = inputIndicatorCatPose(
        testPose.state, testPose.phase, false
    );
    QCOMPARE(pose.artworkFrame, testPose.frame);
    const auto artwork =
        macInputIndicatorCatArtwork(pose.artworkFrame);
    for (const bool facesRight : facings) {
      for (const auto heading : headings) {
        for (const auto part : {
                 InputIndicatorCatArtworkPart::Near,
                 InputIndicatorCatArtworkPart::Far}) {
          const auto &commands =
              part == InputIndicatorCatArtworkPart::Near
                  ? artwork.near
                  : artwork.far;
          for (const auto &command : commands) {
            if (command.type ==
                MacInputIndicatorCatPathCommandType::Close) {
              continue;
            }
            const std::array<InputIndicatorPoint, 3> points{
                InputIndicatorPoint{
                    .x = command.x1, .y = command.y1},
                InputIndicatorPoint{
                    .x = command.x2, .y = command.y2},
                InputIndicatorPoint{
                    .x = command.x3, .y = command.y3},
            };
            const auto count =
                command.type ==
                        MacInputIndicatorCatPathCommandType::Cubic
                    ? 3
                    : 1;
            for (int index = 0; index < count; ++index) {
              const auto point =
                  points[static_cast<size_t>(index)];
              const bool nearPart =
                  part == InputIndicatorCatArtworkPart::Near;
              const auto legacy = legacyCatArtworkPoint(
                  pose,
                  point,
                  tail,
                  nearPart,
                  startle,
                  facesRight,
                  1,
                  heading
              );
              const auto current =
                  inputIndicatorCatArtworkPoint(
                      pose,
                      point,
                      tail,
                      startle,
                      part,
                      facesRight,
                      1,
                      heading
                  );
              QVERIFY2(
                  std::abs(current.x - legacy.x) <= 1e-12,
                  qPrintable(
                      QStringLiteral(
                          "frame=%1 actual=%2 part=%3 facing=%4 heading=%5 point=(%6,%7) x legacy=%8 current=%9"
                      )
                          .arg(static_cast<int>(testPose.frame))
                          .arg(static_cast<int>(pose.artworkFrame))
                          .arg(
                              part ==
                                      InputIndicatorCatArtworkPart::Near
                                  ? QStringLiteral("near")
                                  : QStringLiteral("far")
                          )
                          .arg(facesRight)
                          .arg(heading)
                          .arg(point.x)
                          .arg(point.y)
                          .arg(legacy.x)
                          .arg(current.x)
                  )
              );
              QVERIFY2(
                  std::abs(current.y - legacy.y) <= 1e-12,
                  qPrintable(
                      QStringLiteral(
                          "frame=%1 actual=%2 part=%3 facing=%4 heading=%5 point=(%6,%7) y legacy=%8 current=%9"
                      )
                          .arg(static_cast<int>(testPose.frame))
                          .arg(static_cast<int>(pose.artworkFrame))
                          .arg(
                              part ==
                                      InputIndicatorCatArtworkPart::Near
                                  ? QStringLiteral("near")
                                  : QStringLiteral("far")
                          )
                          .arg(facesRight)
                          .arg(heading)
                          .arg(point.x)
                          .arg(point.y)
                          .arg(legacy.y)
                          .arg(current.y)
                  )
              );
            }
          }
        }
      }
    }
  }
}

void InputIndicatorGeometryTests::catIdleRearFarSupportStaysPointEquivalent()
{
  const InputIndicatorCatArtworkFrame frames[] = {
      InputIndicatorCatArtworkFrame::IdleRise,
      InputIndicatorCatArtworkFrame::IdleNeutral,
      InputIndicatorCatArtworkFrame::IdleFall,
  };
  const bool facings[] = {true, false};
  const InputIndicatorCatIdleTailFrame tail;
  constexpr int pixelScale = 5;
  constexpr double idleScale = 5.0;
  for (const auto frame : frames) {
    const auto phase =
        frame == InputIndicatorCatArtworkFrame::IdleRise
            ? 0.25
            : frame == InputIndicatorCatArtworkFrame::IdleFall
                  ? 0.75
                  : 0.0;
    const auto pose = inputIndicatorCatPose(
        InputIndicatorMotionState::Idle, phase, false
    );
    for (const auto facesRight : facings) {
      const auto heading = facesRight ? 0.0 : M_PI;
      NSBitmapImageRep *raw = catPartMask(
          pose,
          tail,
          pixelScale,
          idleScale,
          false,
          facesRight,
          heading,
          true
      );
      NSBitmapImageRep *rounded = catPartMask(
          pose,
          tail,
          pixelScale,
          idleScale,
          false,
          facesRight,
          heading,
          false
      );
      QVERIFY(raw);
      QVERIFY(rounded);
      const auto rawBounds = bitmapAlphaBounds(raw);
      const auto roundedBounds =
          bitmapAlphaBounds(rounded);
      QVERIFY(rawBounds.width > 0);
      QVERIFY(roundedBounds.width > 0);
      qInfo()
          << "cat-idle-far-raster"
          << static_cast<int>(frame)
          << facesRight
          << rawBounds.x
          << rawBounds.y
          << rawBounds.width
          << rawBounds.height
          << roundedBounds.x
          << roundedBounds.y
          << roundedBounds.width
          << roundedBounds.height;
      QCOMPARE(roundedBounds.y, rawBounds.y);
      QCOMPARE(roundedBounds.height, rawBounds.height);
      QCOMPARE(roundedBounds.x, rawBounds.x);
      QCOMPARE(roundedBounds.width, rawBounds.width);
      QCOMPARE(
          bitmapPremultipliedColorDifferencePixels(
              raw,
              rounded
          ),
          0
      );
      [raw release];
      [rounded release];
    }
  }
}

void InputIndicatorGeometryTests::catArtworkMetricsMatchApprovedSource()
{
  const auto idle = inputIndicatorCatPose(
      InputIndicatorMotionState::Idle, 0.0, false
  );
  const auto walk = inputIndicatorCatPose(
      InputIndicatorMotionState::Walk, 0.0, false
  );
  const auto run = inputIndicatorCatPose(
      InputIndicatorMotionState::Run, 0.34, false
  );
  const auto model =
      macInputIndicatorRenderModel(InputIndicatorCompanion::Cat);

  QVERIFY(std::abs(
      idle.silhouetteBounds.width - 19.8000
  ) < 0.02);
  QVERIFY(std::abs(
      idle.silhouetteBounds.height - 20.4000
  ) < 0.02);
  QVERIFY(std::abs(
      walk.silhouetteBounds.width - 21.8200
  ) < 0.02);
  QVERIFY(std::abs(
      walk.silhouetteBounds.height - 13.1184
  ) < 0.02);
  QVERIFY(
      walk.silhouetteBounds.height <= 13.1184
  );
  QVERIFY(std::abs(
      run.silhouetteBounds.width - 28.0000
  ) < 0.02);
  QVERIFY(
      run.silhouetteBounds.height >= 12.7445
  );
  QVERIFY(run.silhouetteBounds.height <= 12.745);

  const auto assertGlyph =
      [&model](
          const InputIndicatorCatPose &pose,
          double centerX,
          double centerY
      ) {
        QCOMPARE(pose.languageBounds.width, 9.0);
        QCOMPARE(pose.languageBounds.height, 8.0);
        QVERIFY(std::abs(
            pose.languageBounds.x +
                pose.languageBounds.width / 2.0 -
                centerX
        ) < 0.02);
        QVERIFY(std::abs(
            pose.languageBounds.y +
                pose.languageBounds.height / 2.0 -
                centerY
        ) < 0.02);
        QVERIFY(
            pose.languageBounds.x >= pose.silhouetteBounds.x &&
            pose.languageBounds.y >= pose.silhouetteBounds.y &&
            pose.languageBounds.x + pose.languageBounds.width <=
                pose.silhouetteBounds.x +
                    pose.silhouetteBounds.width &&
            pose.languageBounds.y + pose.languageBounds.height <=
                pose.silhouetteBounds.y +
                    pose.silhouetteBounds.height
        );
        const auto leftBounds =
            inputIndicatorCatLanguageBounds(pose, false);
        const auto mirroredCenterX =
            leftBounds.x + leftBounds.width / 2.0;
        QVERIFY(std::abs(
            mirroredCenterX - (model.totalWidth - centerX)
        ) < 0.02);
      };
  assertGlyph(idle, 15.0000, 11.0000);
  assertGlyph(walk, 16.3336, 10.5258);
  assertGlyph(run, 16.6132, 11.1921);

  const struct
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatArtworkFrame frame;
  } keyframes[] = {
      {.state = InputIndicatorMotionState::Idle,
       .phase = 0.0,
       .frame = InputIndicatorCatArtworkFrame::IdleNeutral},
      {.state = InputIndicatorMotionState::Idle,
       .phase = 0.25,
       .frame = InputIndicatorCatArtworkFrame::IdleRise},
      {.state = InputIndicatorMotionState::Idle,
       .phase = 0.75,
       .frame = InputIndicatorCatArtworkFrame::IdleFall},
      {.state = InputIndicatorMotionState::Walk,
       .phase = 0.0,
       .frame = InputIndicatorCatArtworkFrame::WalkReach},
      {.state = InputIndicatorMotionState::Walk,
       .phase = 0.34,
       .frame = InputIndicatorCatArtworkFrame::WalkPass},
      {.state = InputIndicatorMotionState::Walk,
       .phase = 0.67,
       .frame = InputIndicatorCatArtworkFrame::WalkPush},
      {.state = InputIndicatorMotionState::Run,
       .phase = 0.0,
       .frame = InputIndicatorCatArtworkFrame::RunCoil},
      {.state = InputIndicatorMotionState::Run,
       .phase = 0.34,
       .frame = InputIndicatorCatArtworkFrame::RunAir},
      {.state = InputIndicatorMotionState::Run,
       .phase = 0.67,
       .frame = InputIndicatorCatArtworkFrame::RunLand},
  };
  for (const auto &keyframe : keyframes) {
    const auto pose = inputIndicatorCatPose(
        keyframe.state, keyframe.phase, false
    );
    const auto artwork =
        macInputIndicatorCatArtwork(keyframe.frame);
    QCOMPARE(pose.artworkFrame, keyframe.frame);
    QVERIFY(!artwork.near.empty());
    QVERIFY(!artwork.far.empty());
    QCOMPARE(
        pose.silhouetteBounds.x,
        artwork.silhouetteBounds.x
    );
    QCOMPARE(
        pose.languageBounds.x,
        artwork.languageBounds.x
    );
    assertGlyph(
        pose,
        artwork.languageBounds.x +
            artwork.languageBounds.width / 2.0,
        artwork.languageBounds.y +
            artwork.languageBounds.height / 2.0
    );
  }
}

void InputIndicatorGeometryTests::catLabelLayoutFitsEveryArtworkPoseAndSource()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const struct
  {
    Source source;
    InputIndicatorMotionState state;
    double fontSize;
    double minimumFontSize;
  } preferences[] = {
      {.source = Source::LatinABC,
       .state = InputIndicatorMotionState::Idle,
       .fontSize = 8.0,
       .minimumFontSize = 7.2},
      {.source = Source::LatinABC,
       .state = InputIndicatorMotionState::Walk,
       .fontSize = 8.0,
       .minimumFontSize = 7.2},
      {.source = Source::LatinABC,
       .state = InputIndicatorMotionState::Run,
       .fontSize = 7.6,
       .minimumFontSize = 7.0},
      {.source = Source::Korean2Set,
       .state = InputIndicatorMotionState::Idle,
       .fontSize = 6.8,
       .minimumFontSize = 6.3},
      {.source = Source::Korean2Set,
       .state = InputIndicatorMotionState::Walk,
       .fontSize = 6.4,
       .minimumFontSize = 6.0},
      {.source = Source::Korean2Set,
       .state = InputIndicatorMotionState::Run,
       .fontSize = 6.1,
       .minimumFontSize = 5.8},
  };
  for (const auto &expected : preferences) {
    const auto preference =
        macInputIndicatorLabelPreference(
            expected.source, expected.state
        );
    QCOMPARE(preference.pointSize, expected.fontSize);
    QCOMPARE(
        preference.minimumPointSize,
        expected.minimumFontSize
    );
  }

  const struct
  {
    InputIndicatorMotionState state;
    double phase;
  } poses[] = {
      {.state = InputIndicatorMotionState::Idle, .phase = 0.0},
      {.state = InputIndicatorMotionState::Idle, .phase = 0.25},
      {.state = InputIndicatorMotionState::Idle, .phase = 0.75},
      {.state = InputIndicatorMotionState::Walk, .phase = 0.0},
      {.state = InputIndicatorMotionState::Walk, .phase = 0.34},
      {.state = InputIndicatorMotionState::Walk, .phase = 0.67},
      {.state = InputIndicatorMotionState::Run, .phase = 0.0},
      {.state = InputIndicatorMotionState::Run, .phase = 0.34},
      {.state = InputIndicatorMotionState::Run, .phase = 0.67},
  };
  const Source sources[] = {Source::LatinABC, Source::Korean2Set};
  for (const auto &poseInput : poses) {
    const auto pose = inputIndicatorCatPose(
        poseInput.state, poseInput.phase, false
    );
    for (const auto source : sources) {
      const auto preference =
          macInputIndicatorLabelPreference(
              source, poseInput.state
          );
      const MacInputIndicatorLabelMeasurement measurement{
          .origin = {
              .x = preference.pointSize *
                  (source == Source::Korean2Set ? 0.022 : 0.034),
              .y = source == Source::Korean2Set
                  ? -preference.pointSize * 0.055
                  : 0,
          },
          .size = {
              .width = preference.pointSize *
                  (source == Source::Korean2Set ? 0.831 : 0.643),
              .height = preference.pointSize *
                  (source == Source::Korean2Set ? 0.867 : 0.705),
          },
      };
      const auto layout = macInputIndicatorFitLabelInkLayout(
          preference.pointSize,
          preference.minimumPointSize,
          pose.innerLanguageBounds,
          measurement
      );
      QVERIFY(layout);
      QCOMPARE(layout->fontSize, preference.pointSize);
      QVERIFY(layout->inkBounds.x >= pose.innerLanguageBounds.x);
      QVERIFY(layout->inkBounds.y >= pose.innerLanguageBounds.y);
      QVERIFY(
          layout->inkBounds.x + layout->inkBounds.width <=
          pose.innerLanguageBounds.x +
              pose.innerLanguageBounds.width
      );
      QVERIFY(
          layout->inkBounds.y + layout->inkBounds.height <=
          pose.innerLanguageBounds.y +
              pose.innerLanguageBounds.height
      );
      if (source == Source::Korean2Set) {
        QVERIFY(measurement.origin.y < 0);
      }
      QVERIFY(pose.torsoBounds.height >=
          (poseInput.state == InputIndicatorMotionState::Idle
              ? 7.2
              : 8.0));
      QVERIFY(pose.innerLanguageBounds.width >= 8.0 - 1e-9);
      QVERIFY(pose.innerLanguageBounds.height >= 7.0 - 1e-9);
    }
  }

  const auto container =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Run, 0.34, false
      ).innerLanguageBounds;
  const auto oversized = macInputIndicatorFitLabelInkLayout(
      6.1,
  5.8,
      container,
      {
          .origin = {.x = 0.25, .y = 0},
      .size = {.width = 8.0, .height = 7.2},
      }
  );
  QVERIFY(oversized);
  QVERIFY(oversized->fontSize < 6.1);
  QVERIFY(oversized->fontSize >= 5.8);
  QVERIFY(oversized->inkBounds.x >= container.x);
  QVERIFY(oversized->inkBounds.y >= container.y);
  QVERIFY(
      oversized->inkBounds.x + oversized->inkBounds.width <=
      container.x + container.width
  );
  QVERIFY(
      oversized->inkBounds.y + oversized->inkBounds.height <=
      container.y + container.height
  );

  QVERIFY(!macInputIndicatorFitLabelInkLayout(
      6.8,
      6.3,
      container,
      {
          .origin = {.x = 0, .y = 0},
          .size = {
              .width = std::numeric_limits<double>::quiet_NaN(),
              .height = 1,
          },
      }
  ));
  QVERIFY(!macInputIndicatorFitLabelInkLayout(
      0,
      6.0,
      container,
      {
          .origin = {.x = 0, .y = 0},
          .size = {.width = 1, .height = 1},
      }
  ));
  QVERIFY(!macInputIndicatorFitLabelInkLayout(
      6.1,
      5.8,
      container,
      {
          .origin = {.x = 0, .y = 0},
          .size = {.width = 12.0, .height = 9.0},
      }
  ));
}

void InputIndicatorGeometryTests::coreTextInkBoundsExposeGlyphOrigin()
{
  @autoreleasepool {
    NSFont *hanFont =
        [NSFont systemFontOfSize:6.8
                          weight:NSFontWeightSemibold];
    const auto han =
        macInputIndicatorCoreTextLabelMeasurement(
            @"한", hanFont
        );
    QVERIFY(han);
    QVERIFY(han->ink.origin.y < -0.30);
    QVERIFY(han->typographicBounds.y < han->ink.origin.y);
    QVERIFY(han->ink.size.height < han->typographicBounds.height);

    NSFont *latinFont =
        [NSFont systemFontOfSize:8
                          weight:NSFontWeightSemibold];
    const auto latin =
        macInputIndicatorCoreTextLabelMeasurement(
            @"A", latinFont
        );
    QVERIFY(latin);
    QVERIFY(std::abs(latin->ink.origin.y) < 0.001);
  }
}

void InputIndicatorGeometryTests::coreTextCatGlyphPixelsStayInsideSilhouette()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  struct PaintPose
  {
    InputIndicatorMotionState state;
    double phase;
    InputIndicatorCatIdleTailFrame tail;
  };
  std::vector<PaintPose> poses;
  const double idlePhases[] = {0.0, 0.25, 0.75};
  const InputIndicatorCatIdleTailMotion idleMotions[] = {
      InputIndicatorCatIdleTailMotion::RelaxedSway,
      InputIndicatorCatIdleTailMotion::TipFlick,
      InputIndicatorCatIdleTailMotion::CurlUnfurl,
      InputIndicatorCatIdleTailMotion::LazySweep,
      InputIndicatorCatIdleTailMotion::QuestionLift,
  };
  const double idleProgress[] = {0.2, 0.4, 0.6, 0.8};
  for (const double phase : idlePhases) {
    for (const auto motion : idleMotions) {
      for (const double progress : idleProgress) {
        poses.push_back({
            .state = InputIndicatorMotionState::Idle,
            .phase = phase,
            .tail = {
                .motion = motion,
                .progress = progress,
                .active = true,
            },
        });
      }
    }
  }
  for (const double phase : {0.0, 0.34, 0.67}) {
    poses.push_back({
        .state = InputIndicatorMotionState::Walk,
        .phase = phase,
    });
    poses.push_back({
        .state = InputIndicatorMotionState::Run,
        .phase = phase,
    });
  }

  const Source sources[] = {Source::LatinABC, Source::Korean2Set};
  const bool directions[] = {true, false};
  constexpr NSInteger scale = 4;
  constexpr int paddingPoints = 4;
  const auto panelStyle =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  int cases = 0;
  int outsidePixels = 0;

  for (const auto &poseInput : poses) {
    const auto pose = inputIndicatorCatPose(
        poseInput.state, poseInput.phase, false
    );
    const auto artwork =
        macInputIndicatorCatArtwork(pose.artworkFrame);
    QVERIFY(pose.torsoBounds.height >=
        (poseInput.state == InputIndicatorMotionState::Idle
            ? 7.2
            : 8.0));
    const double unionLeft =
        std::min(
            artwork.silhouetteBounds.x,
            pose.torsoBounds.x
        );
    const double unionRight =
        std::max(
            artwork.silhouetteBounds.x +
                artwork.silhouetteBounds.width,
            pose.torsoBounds.x + pose.torsoBounds.width
        );
    QVERIFY(
        unionRight - unionLeft <=
        artwork.silhouetteBounds.width + 1.5
    );

    for (const auto source : sources) {
      NSString *label =
          source == Source::LatinABC ? @"A" : @"한";
      for (const bool facesRight : directions) {
        int caseOutsidePixels = 0;
        NSBitmapImageRep *bodyMask =
            catBodyBitmap(
                pose,
                artwork,
                poseInput.tail,
                facesRight,
                scale,
                paddingPoints,
                false
            );
        NSBitmapImageRep *panelMask =
            catBodyBitmap(
                pose,
                artwork,
                poseInput.tail,
                facesRight,
                scale,
                paddingPoints,
                true
            );
        NSBitmapImageRep *glyphMask =
            pixelBitmap(scale, paddingPoints);
        QVERIFY(bodyMask);
        QVERIFY(panelMask);
        QVERIFY(glyphMask);

        auto target =
            macInputIndicatorDisplayRect(
                inputIndicatorCatInnerLanguageBounds(
                    pose, facesRight
                )
            );
        target.x += paddingPoints;
        target.y += paddingPoints;
        const auto displayPreference =
            macInputIndicatorDisplayLabelPreference(
                source, poseInput.state
            );
        double pointSize = displayPreference.pointSize;
        std::optional<MacInputIndicatorLabelLayout> layout;
        NSFont *font = nil;
        for (int attempt = 0; attempt < 5; ++attempt) {
          font =
              [NSFont systemFontOfSize:pointSize
                                weight:NSFontWeightSemibold];
          const auto measured =
              macInputIndicatorCoreTextLabelMeasurement(
                  label, font
              );
          QVERIFY(measured);
          layout = macInputIndicatorFitLabelInkLayout(
              pointSize,
              displayPreference.minimumPointSize, target, measured->ink
          );
          QVERIFY(layout);
          if (std::abs(
                  layout->fontSize - pointSize
              ) < 0.01) {
            break;
          }
          pointSize = layout->fontSize;
        }
        QVERIFY(layout);
        QVERIFY(font);

        NSGraphicsContext *glyphContext =
            [NSGraphicsContext
                graphicsContextWithBitmapImageRep:glyphMask];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:glyphContext];
        CGContextRef glyphCG =
            [glyphContext CGContext];
        CGContextSaveGState(glyphCG);
        CGContextScaleCTM(glyphCG, scale, scale);
        macInputIndicatorDrawCoreTextLabel(
            glyphCG,
            label,
            font,
            [NSColor blackColor],
            *layout
        );
        CGContextRestoreGState(glyphCG);
        [NSGraphicsContext restoreGraphicsState];

        const NSInteger panelLeft =
            paddingPoints * scale;
        const NSInteger panelBottom =
            paddingPoints * scale;
        const NSInteger panelRight =
            panelLeft +
            static_cast<NSInteger>(
                std::lround(panelStyle.width)
            ) *
                scale;
        const NSInteger panelTop =
            panelBottom +
            static_cast<NSInteger>(
                std::lround(panelStyle.height)
            ) *
                scale;
        for (NSInteger y = 0;
             y < glyphMask.pixelsHigh;
             ++y) {
          for (NSInteger x = 0;
               x < glyphMask.pixelsWide;
               ++x) {
            const double glyphAlpha =
                [glyphMask colorAtX:x y:y].alphaComponent;
            const double bodyAlpha =
                [bodyMask colorAtX:x y:y].alphaComponent;
            const double panelAlpha =
                [panelMask colorAtX:x y:y].alphaComponent;
            const bool glyphOutsideBody =
                glyphAlpha > 0.02 &&
                bodyAlpha <= 0.02;
            const bool paintOutsidePanel =
                panelAlpha > 0.02 &&
                (x < panelLeft ||
                 x >= panelRight ||
                 y < panelBottom ||
                 y >= panelTop);
            if (glyphOutsideBody ||
                paintOutsidePanel) {
              ++caseOutsidePixels;
            }
          }
        }
        if (caseOutsidePixels > 0) {
          qInfo() << "contour-spill"
                  << static_cast<int>(poseInput.state)
                  << poseInput.phase
                  << static_cast<int>(source)
                  << facesRight
                  << static_cast<int>(
                         poseInput.tail.motion
                     )
                  << poseInput.tail.progress
                  << caseOutsidePixels;
        }
        outsidePixels += caseOutsidePixels;
        [bodyMask release];
        [panelMask release];
        [glyphMask release];
        ++cases;
      }
    }
  }
  qInfo() << "outsidePixels" << outsidePixels
          << "cases" << cases;
  QCOMPARE(
      cases,
      static_cast<int>(
          poses.size() *
          (sizeof(sources) / sizeof(sources[0])) *
          (sizeof(directions) /
           sizeof(directions[0]))
      )
  );
  QCOMPARE(outsidePixels, 0);
}

void InputIndicatorGeometryTests::catStartleRenderKeepsLabelAndCanvasStable()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  const InputIndicatorCatIdleTailFrame restTail;
  const InputIndicatorCatStartleFrame restStartle;
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  constexpr int paddingPoints = 4;
  const double ages[] = {70, 110, 160, 230, 299, 300};
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  int cases = 0;
  int outsidePixels = 0;

  for (const int scale : {1, 2}) {
    const NSInteger panelLeft =
        paddingPoints * scale;
    const NSInteger panelBottom =
        paddingPoints * scale;
    const NSInteger panelRight =
        panelLeft + 33 * scale;
    const NSInteger panelTop =
        panelBottom + 31 * scale;
    const NSInteger dorsalLeft =
        static_cast<NSInteger>(
            std::floor(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 10.0, .y = 0}
                    ).x
                ) *
                scale
            )
        );
    const NSInteger dorsalRight =
        static_cast<NSInteger>(
            std::ceil(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 20.5, .y = 0}
                    ).x
                ) *
                scale
            )
        );
    const NSInteger dorsalBottom =
        static_cast<NSInteger>(
            std::floor(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 0, .y = 12.0}
                    ).y
                ) *
                scale
            )
        );
    const NSInteger dorsalTop =
        static_cast<NSInteger>(
            std::ceil(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 0, .y = 22.5}
                    ).y
                ) *
                scale
            )
        );

    for (const auto source : sources) {
      for (const bool facesRight : facings) {
        NSBitmapImageRep *baseline =
            catBodyBitmap(
                pose,
                artwork,
                restTail,
                facesRight,
                scale,
                paddingPoints,
                false,
                restStartle
            );
        NSBitmapImageRep *glyph =
            catGlyphBitmap(
                pose,
                InputIndicatorMotionState::Idle,
                facesRight,
                scale,
                paddingPoints,
                source
            );
        QVERIFY(baseline);
        QVERIFY(glyph);

        for (const double age : ages) {
          const auto startleStep =
              inputIndicatorCatSourceStartleAdvance(
                  state, age, false
              );
          NSBitmapImageRep *body =
              catBodyBitmap(
                  pose,
                  artwork,
                  restTail,
                  facesRight,
                  scale,
                  paddingPoints,
                  false,
                  startleStep.frame
              );
          NSBitmapImageRep *paint =
              catBodyBitmap(
                  pose,
                  artwork,
                  restTail,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  startleStep.frame
              );
          QVERIFY(body);
          QVERIFY(paint);
          int changedPixels = 0;
          int dorsalPixels = 0;
          int caseOutsidePixels = 0;
          for (NSInteger y = 0;
               y < body.pixelsHigh;
               ++y) {
            for (NSInteger x = 0;
                 x < body.pixelsWide;
                 ++x) {
              const double baselineAlpha =
                  [baseline colorAtX:x y:y]
                      .alphaComponent;
              const double bodyAlpha =
                  [body colorAtX:x y:y]
                      .alphaComponent;
              const double paintAlpha =
                  [paint colorAtX:x y:y]
                      .alphaComponent;
              const double glyphAlpha =
                  [glyph colorAtX:x y:y]
                      .alphaComponent;
              if (std::abs(
                      baselineAlpha - bodyAlpha
                  ) > 0.02) {
                ++changedPixels;
                if (x >= dorsalLeft &&
                    x < dorsalRight &&
                    y >= dorsalBottom &&
                    y < dorsalTop) {
                  ++dorsalPixels;
                }
              }
              const bool glyphOutside =
                  glyphAlpha > 0.02 &&
                  bodyAlpha <= 0.02;
              const bool paintOutside =
                  paintAlpha > 0.02 &&
                  (x < panelLeft ||
                   x >= panelRight ||
                   y < panelBottom ||
                   y >= panelTop);
              if (glyphOutside ||
                  paintOutside) {
                ++caseOutsidePixels;
              }
            }
          }
          if (age == 160) {
            QVERIFY(dorsalPixels > 0);
          }
          if (age == 300) {
            QCOMPARE(changedPixels, 0);
          }
          outsidePixels += caseOutsidePixels;
          QCOMPARE(caseOutsidePixels, 0);
          [body release];
          [paint release];
          ++cases;
        }
        [baseline release];
        [glyph release];
      }
    }
  }
  qInfo() << "startle-outsidePixels"
          << outsidePixels
          << "cases" << cases;
  QCOMPARE(cases, 48);
  QCOMPARE(outsidePixels, 0);
}

void InputIndicatorGeometryTests::catIdleRearTailSwaysWithoutBodyPixels()
{
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  constexpr int paddingPoints = 4;
  for (const int scale : {1, 2}) {
    const NSInteger tailBoundaryY =
        static_cast<NSInteger>(
            std::ceil(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 0, .y = 8.25}
                    ).y
                ) *
                scale
            )
        );
    const InputIndicatorCatIdleLookBackFrame
        leftTail{
            .tailSway = -1,
            .tailActive = true,
        };
    const InputIndicatorCatIdleLookBackFrame
        rightTail{
            .tailSway = 1,
            .tailActive = true,
        };
    const InputIndicatorCatIdleTailFrame tail;
    NSBitmapImageRep *from =
        catBodyBitmap(
            pose,
            artwork,
            tail,
            true,
            scale,
            paddingPoints,
            false,
            {},
            0,
            true,
            1,
            false,
            deskflow::input::
                InputIndicatorSource::LatinABC,
            std::nullopt,
            1,
            leftTail
        );
    NSBitmapImageRep *to =
        catBodyBitmap(
            pose,
            artwork,
            tail,
            true,
            scale,
            paddingPoints,
            false,
            {},
            0,
            true,
            1,
            false,
            deskflow::input::
                InputIndicatorSource::LatinABC,
            std::nullopt,
            1,
            rightTail
        );
    NSBitmapImageRep *fromGlyph =
        catGlyphBitmap(
            pose,
            InputIndicatorMotionState::Idle,
            true,
            scale,
            paddingPoints
        );
    NSBitmapImageRep *toGlyph =
        catGlyphBitmap(
            pose,
            InputIndicatorMotionState::Idle,
            true,
            scale,
            paddingPoints
        );
    QVERIFY(from);
    QVERIFY(to);
    QVERIFY(fromGlyph);
    QVERIFY(toGlyph);
    const auto difference =
        catTailSwayPixelDifference(
            from, to, tailBoundaryY
        );
    const int glyphChanged =
        bitmapChangedPixels(
            fromGlyph, toGlyph
        );
    qInfo() << "idle-rear-tail-pixels"
            << "scale" << scale
            << "tail" << difference.tail
            << "nonTail" << difference.nonTail
            << "glyph" << glyphChanged;
    QVERIFY(
        difference.tail >=
        (scale == 1 ? 3 : 12)
    );
    QCOMPARE(difference.nonTail, 0);
    QCOMPARE(glyphChanged, 0);
    [from release];
    [to release];
    [fromGlyph release];
    [toGlyph release];
  }

  for (const int scale : {1, 2}) {
    int visibleTicks = 0;
    int ticks = 0;
    int maximumTailPixels = 0;
    const NSInteger tailBoundaryY =
        static_cast<NSInteger>(
            std::ceil(
                (
                    paddingPoints +
                    macInputIndicatorDisplayPoint(
                        {.x = 0, .y = 8.25}
                    ).y
                ) *
                scale
            )
        );
    auto state =
        inputIndicatorCatIdleLookBackInitialState();
    for (double milliseconds = 0;
         milliseconds + 75.0 <
             kInputIndicatorCatIdleTailSwayCycleMilliseconds;
         milliseconds += 75.0) {
      const auto fromStep =
          inputIndicatorCatIdleLookBackAdvance(
              state,
              InputIndicatorMotionState::Idle,
              milliseconds,
              false
          );
      const auto toStep =
          inputIndicatorCatIdleLookBackAdvance(
              fromStep.state,
              InputIndicatorMotionState::Idle,
              milliseconds + 75.0,
              false
          );
      state = toStep.state;
      NSBitmapImageRep *from =
          catBodyBitmap(
              pose,
              artwork,
              InputIndicatorCatIdleTailFrame{},
              true,
              scale,
              paddingPoints,
              false,
              {},
              0,
              true,
              1,
              false,
              deskflow::input::
                  InputIndicatorSource::LatinABC,
              std::nullopt,
              1,
              fromStep.frame
          );
      NSBitmapImageRep *to =
          catBodyBitmap(
              pose,
              artwork,
              InputIndicatorCatIdleTailFrame{},
              true,
              scale,
              paddingPoints,
              false,
              {},
              0,
              true,
              1,
              false,
              deskflow::input::
                  InputIndicatorSource::LatinABC,
              std::nullopt,
              1,
              toStep.frame
          );
      QVERIFY(from);
      QVERIFY(to);
      const auto difference =
          catTailSwayPixelDifference(
              from, to, tailBoundaryY
          );
      if (difference.tail > 0) {
        ++visibleTicks;
      }
      maximumTailPixels =
          std::max(
              maximumTailPixels,
              difference.tail
          );
      QCOMPARE(difference.nonTail, 0);
      [from release];
      [to release];
      ++ticks;
    }
    qInfo() << "idle-rear-tail-cadence"
            << "scale" << scale
            << "visibleTicks" << visibleTicks
            << "ticks" << ticks
            << "maxTailPixels"
            << maximumTailPixels;
    QVERIFY(
        visibleTicks >
        ticks * 0.75
    );
  }
}

void InputIndicatorGeometryTests::catPanelIdleTailFrameRepaints()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint fixedPointer{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  MacInputIndicatorPanel panel(
      {},
      [fixedPointer] {
        return InputIndicatorTarget{
            .point = fixedPointer,
            .kind =
                InputIndicatorTargetKind::Pointer,
        };
      }
  );
  const MacInputIndicatorPanelOptions options{
      .source =
          deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));

  NSView *view = catPanelView();
  QVERIFY(view);
  QVERIFY(panel.move(options.position).visible);
  [view displayIfNeeded];
  const double beforeProgress =
      [[view valueForKey:@"catIdleTailProgress"]
          doubleValue];
  const NSInteger beforeMotion =
      [[view valueForKey:@"catIdleTailMotion"]
          integerValue];
  const bool beforeActive =
      [[view valueForKey:@"catIdleTailActive"]
          boolValue];
  QVERIFY(beforeActive);
  NSBitmapImageRep *before =
      [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  QVERIFY(before);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:before];

  QTest::qWait(650);
  const auto result =
      panel.move(options.position);
  qInfo() << "cat-panel-state"
          << "interval"
          << result.frameIntervalMilliseconds
          << "motionState"
          << [[view valueForKey:@"motionState"]
                 integerValue]
          << "motionX"
          << [[view valueForKey:@"motionX"]
                 doubleValue]
          << "motionY"
          << [[view valueForKey:@"motionY"]
                 doubleValue]
          << "facesRight"
          << [[view valueForKey:@"facesRight"]
                 boolValue]
          << "facingScaleX"
          << [[view valueForKey:@"facingScaleX"]
                 doubleValue]
          << "transitionProgress"
          << [[view valueForKey:@"transitionProgress"]
                 doubleValue];
  QVERIFY(result.visible);
  QVERIFY(result.animating);
  QVERIFY(!result.reducedMotion);
  QCOMPARE(result.frameIntervalMilliseconds, 75);
  [view displayIfNeeded];
  const double afterProgress =
      [[view valueForKey:@"catIdleTailProgress"]
          doubleValue];
  const bool afterActive =
      [[view valueForKey:@"catIdleTailActive"]
          boolValue];
  const NSInteger afterMotion =
      [[view valueForKey:@"catIdleTailMotion"]
          integerValue];
  QVERIFY(afterActive);
  QVERIFY(
      afterMotion != beforeMotion ||
      std::abs(afterProgress - beforeProgress) >
          1e-9
  );
  NSBitmapImageRep *after =
      [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  QVERIFY(after);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:after];
  const double backingScale =
      static_cast<double>(after.pixelsWide) /
      view.bounds.size.width;
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  const NSInteger tailBoundaryX =
      static_cast<NSInteger>(
          std::ceil(
              (
                  style.canvasOffsetX +
                  macInputIndicatorDisplayPoint(
                      {.x = 13.2, .y = 0}
                  ).x
              ) *
              backingScale
          )
      );
  const auto difference =
      catPixelDifference(
          before, after, tailBoundaryX
      );
  qInfo() << "cat-panel-repaint"
          << beforeProgress << afterProgress
          << "tail" << difference.tail
          << "nonTail" << difference.nonTail
          << "backingScale" << backingScale;
  QVERIFY(difference.tail > 0);
  QCOMPARE(difference.nonTail, 0);
  panel.hide();
}

void InputIndicatorGeometryTests::catPanelLookBackKeepsFrameAndPawsStable()
{
  using Clock = std::chrono::steady_clock;
  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel(
      {},
      [&target] { return target; },
      [&now] { return now; }
  );
  const MacInputIndicatorPanelOptions options{
      .source =
          deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
      .idleGrowthMaxScale = 1.0,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  NSWindow *window = view.window;
  QVERIFY(window);
  now += std::chrono::milliseconds(500);
  QVERIFY(panel.move(options.position).visible);
  const auto originalOrigin =
      window.frame.origin;
  const auto originalBounds =
      view.bounds.size;
  QVERIFY(
      [[view
          valueForKey:@"catIdleLookBackTailActive"]
          boolValue]
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackAmount"]
          doubleValue],
      0.0
  );

  MacInputIndicatorPanelMoveResult result;
  const double tailSwayAtRear =
      [[view
          valueForKey:@"catIdleLookBackTailSway"]
          doubleValue];
  const auto waitForPhase =
      [&](InputIndicatorCatIdleLookBackPhase phase,
          MacInputIndicatorPanelMoveResult &step) {
        for (int iteration = 0;
             iteration < 120;
             ++iteration) {
          now += std::chrono::milliseconds(75);
          step = panel.move(options.position);
          if (!step.visible) {
            return false;
          }
          const auto current =
              static_cast<
                  InputIndicatorCatIdleLookBackPhase>(
                  [[view
                      valueForKey:@"catIdleLookBackPhase"]
                      integerValue]
              );
          if (current == phase) {
            return true;
          }
        }
        return false;
      };

  QVERIFY(
      waitForPhase(
          InputIndicatorCatIdleLookBackPhase::HeadTiltLeft,
          result
      )
  );
  QCOMPARE(
      result.frameIntervalMilliseconds,
      75
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackPhase"]
          integerValue],
      static_cast<NSInteger>(
          InputIndicatorCatIdleLookBackPhase::HeadTiltLeft
      )
  );
  QVERIFY(
      [[view
          valueForKey:@"catIdleLookBackHeadTilt"]
          doubleValue] < -0.1
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackAmount"]
          doubleValue],
      0.0
  );

  QVERIFY(
      waitForPhase(
          InputIndicatorCatIdleLookBackPhase::HeadTiltRight,
          result
      )
  );
  QCOMPARE(
      result.frameIntervalMilliseconds,
      75
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackPhase"]
          integerValue],
      static_cast<NSInteger>(
          InputIndicatorCatIdleLookBackPhase::HeadTiltRight
      )
  );
  QVERIFY(
      [[view
          valueForKey:@"catIdleLookBackHeadTilt"]
          doubleValue] > 0.1
  );

  QVERIFY(
      waitForPhase(
          InputIndicatorCatIdleLookBackPhase::GlanceHold,
          result
      )
  );
  QCOMPARE(
      result.frameIntervalMilliseconds,
      75
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackPhase"]
          integerValue],
      static_cast<NSInteger>(
          InputIndicatorCatIdleLookBackPhase::GlanceHold
      )
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackAmount"]
          doubleValue],
      1.0
  );
  QVERIFY(
      std::abs(
          [[view
              valueForKey:@"catIdleLookBackTailSway"]
              doubleValue] -
          tailSwayAtRear
      ) > 0.4
  );
  QCOMPARE(window.frame.origin.x, originalOrigin.x);
  QCOMPARE(window.frame.origin.y, originalOrigin.y);
  QCOMPARE(
      view.bounds.size.width,
      originalBounds.width
  );
  QCOMPARE(
      view.bounds.size.height,
      originalBounds.height
  );
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(catPanelView(), view);

  target.point.x += 120;
  now += std::chrono::milliseconds(8);
  const auto moving =
      panel.move(options.position);
  QVERIFY(moving.visible);
  QCOMPARE(
      moving.frameIntervalMilliseconds,
      8
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackAmount"]
          doubleValue],
      0.0
  );
  QCOMPARE(
      [[view
          valueForKey:@"catIdleLookBackHeadTilt"]
          doubleValue],
      0.0
  );
  QVERIFY(
      ![[view
          valueForKey:@"catIdleLookBackTailActive"]
          boolValue]
  );

  bool settled = false;
  for (int step = 0; step < 1200; ++step) {
    now += std::chrono::milliseconds(8);
    const auto result =
        panel.move(options.position);
    QVERIFY(result.visible);
    if (result.frameIntervalMilliseconds ==
        75) {
      settled = true;
      QCOMPARE(
          [[view
              valueForKey:@"catIdleLookBackPhase"]
              integerValue],
          static_cast<NSInteger>(
              InputIndicatorCatIdleLookBackPhase::RearHold
          )
      );
      QCOMPARE(
          [[view
              valueForKey:@"catIdleLookBackAmount"]
              doubleValue],
          0.0
      );
      break;
    }
  }
  QVERIFY(settled);
  QCOMPARE(catPanelView(), view);
  QCOMPARE(catPanelCount(), 1);
  panel.hide();
}

void InputIndicatorGeometryTests::catPoseUsesDistinctSeatedWalkRunGeometry()
{
  const auto model =
      macInputIndicatorRenderModel(InputIndicatorCompanion::Cat);
  const auto idle = inputIndicatorCatPose(
      InputIndicatorMotionState::Idle, 0.0, false
  );
  const auto walk = inputIndicatorCatPose(
      InputIndicatorMotionState::Walk, 0.0, false
  );
  const auto run = inputIndicatorCatPose(
      InputIndicatorMotionState::Run, 0.34, false
  );

  QVERIFY(idle.torsoBounds.height > walk.torsoBounds.height);
  QVERIFY(walk.torsoBounds.width > idle.torsoBounds.width);
  QVERIFY(run.torsoBounds.width > walk.torsoBounds.width);
  QVERIFY(run.torsoBounds.height <= walk.torsoBounds.height);
  QVERIFY(std::abs(idle.bodyAngleDegrees) < 1e-9);
  QVERIFY(std::abs(walk.bodyAngleDegrees) < 1e-9);
  QVERIFY(std::abs(run.bodyAngleDegrees) > 0);
  QVERIFY(std::abs(run.bodyAngleDegrees) <= 8.0);
  QVERIFY(run.frontPawBounds.x > walk.frontPawBounds.x);
  QVERIFY(run.rearPawBounds.x < walk.rearPawBounds.x);
  QVERIFY(walk.tailStraightness > idle.tailStraightness);
  QVERIFY(run.tailStraightness > walk.tailStraightness);

  const auto insideSilhouette =
      [silhouette = model.silhouetteBounds](
          const InputIndicatorRect &bounds
      ) {
        constexpr double tolerance = 0.0001;
        return bounds.x >= silhouette.x - tolerance &&
               bounds.y >= silhouette.y - tolerance &&
               bounds.x + bounds.width <=
                   silhouette.x + silhouette.width + tolerance &&
               bounds.y + bounds.height <=
                   silhouette.y + silhouette.height + tolerance;
      };
  const InputIndicatorCatPose poses[] = {idle, walk, run};
  for (const auto &pose : poses) {
    QVERIFY(insideSilhouette(pose.headBounds));
    QVERIFY(insideSilhouette(pose.torsoBounds));
    QVERIFY(insideSilhouette(pose.frontPawBounds));
    QVERIFY(insideSilhouette(pose.rearPawBounds));
    QVERIFY(
        pose.languageBounds.x >= pose.torsoBounds.x &&
        pose.languageBounds.y >= pose.torsoBounds.y &&
        pose.languageBounds.x + pose.languageBounds.width <=
            pose.torsoBounds.x + pose.torsoBounds.width &&
        pose.languageBounds.y + pose.languageBounds.height <=
            pose.torsoBounds.y + pose.torsoBounds.height
    );
  }

  const auto reduced = inputIndicatorCatPose(
      InputIndicatorMotionState::Run, 0.75, true
  );
  QCOMPARE(reduced.torsoBounds.x, idle.torsoBounds.x);
  QCOMPARE(reduced.torsoBounds.y, idle.torsoBounds.y);
  QCOMPARE(reduced.torsoBounds.width, idle.torsoBounds.width);
  QCOMPARE(reduced.torsoBounds.height, idle.torsoBounds.height);
  QCOMPARE(reduced.frontPawBounds.x, idle.frontPawBounds.x);
  QCOMPARE(reduced.rearPawBounds.x, idle.rearPawBounds.x);
  QCOMPARE(reduced.bodyAngleDegrees, 0.0);
  QCOMPARE(reduced.tailStraightness, idle.tailStraightness);
}

void InputIndicatorGeometryTests::companionPaletteUsesSourceBodiesAndReadableGlyph()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto automatic =
      macInputIndicatorColorModel(InputIndicatorTone::Automatic);
  const auto light =
      macInputIndicatorColorModel(InputIndicatorTone::Light);
  const auto dark =
      macInputIndicatorColorModel(InputIndicatorTone::Dark);

  const MacInputIndicatorColorModel colors[] = {
      automatic, light, dark
  };
  for (const auto &color : colors) {
    QCOMPARE(color.koreanBody.red, 242.0 / 255.0);
    QCOMPARE(color.koreanBody.green, 243.0 / 255.0);
    QCOMPARE(color.koreanBody.blue, 245.0 / 255.0);
    QCOMPARE(color.latinBody.red, 168.0 / 255.0);
    QCOMPARE(color.latinBody.green, 186.0 / 255.0);
    QCOMPARE(color.latinBody.blue, 199.0 / 255.0);
    QVERIFY(
        color.latinBody.blue > color.latinBody.green
    );
    QVERIFY(
        color.latinBody.blue > color.latinBody.red
    );
    QVERIFY(
        color.latinBody.blue -
            color.latinBody.red >=
        31.0 / 255.0 - 1e-12
    );
    QVERIFY(
        color.latinBody.blue -
            color.latinBody.green >=
        13.0 / 255.0 - 1e-12
    );
    QVERIFY(color.latinGlyph.blue > color.latinGlyph.red);
    QVERIFY(color.koreanGlyph.red > color.koreanGlyph.blue);
    QVERIFY(contrastRatio(
        color.latinGlyph, color.latinBody
    ) >= 4.5);
    QVERIFY(contrastRatio(
        color.koreanGlyph, color.koreanBody
    ) >= 4.5);
    QVERIFY(contrastRatio(
        color.edge, color.latinBody
    ) >= 4.0);
    QVERIFY(color.latinGlyph.red < 0.75);
    QVERIFY(color.koreanGlyph.red < 0.75);
  }
  QCOMPARE(
      light.koreanBody.red,
      automatic.koreanBody.red
  );
  QCOMPARE(
      dark.koreanBody.red,
      automatic.koreanBody.red
  );
  QCOMPARE(
      light.latinBody.blue,
      automatic.latinBody.blue
  );
  QCOMPARE(
      dark.latinBody.blue,
      automatic.latinBody.blue
  );
  QCOMPARE(light.edge.green, automatic.edge.green);
  QCOMPARE(dark.edge.green, automatic.edge.green);

  const struct
  {
    InputIndicatorTone tone;
    MacInputIndicatorRgb latinGlyph;
    MacInputIndicatorRgb koreanGlyph;
  } expectations[] = {
      {
          .tone = InputIndicatorTone::Automatic,
          .latinGlyph = {
              .red = 48.0 / 255.0,
              .green = 66.0 / 255.0,
              .blue = 90.0 / 255.0,
          },
          .koreanGlyph = {
              .red = 136.0 / 255.0,
              .green = 78.0 / 255.0,
              .blue = 98.0 / 255.0,
          },
      },
      {
          .tone = InputIndicatorTone::Light,
          .latinGlyph = {
              .red = 51.0 / 255.0,
              .green = 74.0 / 255.0,
              .blue = 100.0 / 255.0,
          },
          .koreanGlyph = {
              .red = 122.0 / 255.0,
              .green = 62.0 / 255.0,
              .blue = 82.0 / 255.0,
          },
      },
      {
          .tone = InputIndicatorTone::Dark,
          .latinGlyph = {
              .red = 40.0 / 255.0,
              .green = 59.0 / 255.0,
              .blue = 82.0 / 255.0,
          },
          .koreanGlyph = {
              .red = 102.0 / 255.0,
              .green = 49.0 / 255.0,
              .blue = 68.0 / 255.0,
          },
      },
  };
  for (const auto &expectation : expectations) {
    const auto palette =
        macInputIndicatorColorModel(
            expectation.tone
        );
    QCOMPARE(
        palette.latinGlyph.red,
        expectation.latinGlyph.red
    );
    QCOMPARE(
        palette.latinGlyph.green,
        expectation.latinGlyph.green
    );
    QCOMPARE(
        palette.latinGlyph.blue,
        expectation.latinGlyph.blue
    );
    QCOMPARE(
        palette.koreanGlyph.red,
        expectation.koreanGlyph.red
    );
    QCOMPARE(
        palette.koreanGlyph.green,
        expectation.koreanGlyph.green
    );
    QCOMPARE(
        palette.koreanGlyph.blue,
        expectation.koreanGlyph.blue
    );
    const auto latinBody =
        macInputIndicatorBodyColor(
            Source::LatinABC, expectation.tone
        );
    const auto koreanBody =
        macInputIndicatorBodyColor(
            Source::Korean2Set, expectation.tone
        );
    QCOMPARE(latinBody.red, palette.latinBody.red);
    QCOMPARE(
        latinBody.green, palette.latinBody.green
    );
    QCOMPARE(latinBody.blue, palette.latinBody.blue);
    QCOMPARE(
        koreanBody.red, palette.koreanBody.red
    );
    QCOMPARE(
        koreanBody.green, palette.koreanBody.green
    );
    QCOMPARE(
        koreanBody.blue, palette.koreanBody.blue
    );
    QVERIFY(contrastRatio(
        palette.latinGlyph, latinBody
    ) >= 4.5);
    QVERIFY(contrastRatio(
        palette.koreanGlyph, koreanBody
    ) >= 4.5);
    const auto unknownBody =
        macInputIndicatorBodyColor(
            Source::Unknown, expectation.tone
        );
    QCOMPARE(unknownBody.red, latinBody.red);
    QCOMPARE(unknownBody.green, latinBody.green);
    QCOMPARE(unknownBody.blue, latinBody.blue);
  }

  const auto latinBody = macInputIndicatorBodyColor(
      Source::LatinABC,
      InputIndicatorTone::Automatic
  );
  const auto koreanBody = macInputIndicatorBodyColor(
      Source::Korean2Set,
      InputIndicatorTone::Automatic
  );
  const double bodyDistance =
      std::hypot(
          std::hypot(
              latinBody.red - koreanBody.red,
              latinBody.green - koreanBody.green
          ),
          latinBody.blue - koreanBody.blue
      );
  QVERIFY(bodyDistance >= 0.35);

  for (const double progress :
       {0.0, 0.25, 0.5, 0.75, 1.0}) {
    const auto blended =
        macInputIndicatorBlendColor(
            koreanBody, latinBody, progress
        );
    QVERIFY(std::isfinite(blended.red));
    QVERIFY(std::isfinite(blended.green));
    QVERIFY(std::isfinite(blended.blue));
    QVERIFY(blended.red >= 0 && blended.red <= 1);
    QVERIFY(blended.green >= 0 && blended.green <= 1);
    QVERIFY(blended.blue >= 0 && blended.blue <= 1);
    if (progress == 0.0) {
      QCOMPARE(blended.red, koreanBody.red);
      QCOMPARE(blended.green, koreanBody.green);
      QCOMPARE(blended.blue, koreanBody.blue);
    }
    if (progress == 1.0) {
      QCOMPARE(blended.red, latinBody.red);
      QCOMPARE(blended.green, latinBody.green);
      QCOMPARE(blended.blue, latinBody.blue);
    }
  }
  QCOMPARE(macInputIndicatorRenderAlpha(60).body, 0.6);
  QCOMPARE(macInputIndicatorRenderAlpha(65).body, 0.65);
  QCOMPARE(
      macInputIndicatorRenderAlpha(100).body,
      1.0
  );
}

void InputIndicatorGeometryTests::companionSourceBodiesRasterDistinctAtOneAndTwoX()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  constexpr int paddingPoints = 4;
  const auto bodyAlpha =
      macInputIndicatorRenderAlpha(65).body;
  const InputIndicatorCompanionIdleFrame idle;
  const InputIndicatorCompanionStartleFrame reaction;
  int cases = 0;
  int matchedBodyPixels = 0;
  int alphaWeightedDifferencePixels = 0;
  int outsidePixels = 0;
  int glyphOutsidePixels = 0;

  for (const auto companion : companions) {
    for (const int scale : {1, 2}) {
      for (const bool facesRight : facings) {
        InputIndicatorRect glyphBounds[2];
        for (int headingIndex = 0;
             headingIndex < 8;
             ++headingIndex) {
          const double heading =
              headings[headingIndex];
          NSBitmapImageRep *bodies[2] = {nil, nil};
          NSBitmapImageRep *glyphs[2] = {nil, nil};
          for (int sourceIndex = 0;
               sourceIndex < 2;
               ++sourceIndex) {
            const auto source =
                sources[sourceIndex];
            const auto bodyColor =
                macInputIndicatorBodyColor(
                    source,
                    InputIndicatorTone::Automatic
                );
            if (companion ==
                InputIndicatorCompanion::Cat) {
              const auto pose =
                  inputIndicatorCatPose(
                      InputIndicatorMotionState::Idle,
                      0,
                      false
                  );
              const auto artwork =
                  macInputIndicatorCatArtwork(
                      pose.artworkFrame
                  );
              bodies[sourceIndex] =
                  catBodyBitmap(
                      pose,
                      artwork,
                      idle,
                      facesRight,
                      scale,
                      paddingPoints,
                      false,
                      reaction,
                      heading,
                      true,
                      1,
                      false,
                      Source::LatinABC,
                      bodyColor,
                      bodyAlpha
                  );
              glyphs[sourceIndex] =
                  catGlyphBitmap(
                      pose,
                      InputIndicatorMotionState::Idle,
                      facesRight,
                      scale,
                      paddingPoints,
                      source,
                      heading,
                      true,
                      1
                  );
            } else {
              bodies[sourceIndex] =
                  companionBodyBitmap(
                      companion,
                      InputIndicatorMotionState::Idle,
                      0,
                      idle,
                      reaction,
                      facesRight,
                      scale,
                      paddingPoints,
                      false,
                      heading,
                      1,
                      false,
                      Source::LatinABC,
                      bodyColor,
                      bodyAlpha
                  );
              glyphs[sourceIndex] =
                  companionGlyphBitmap(
                      companion,
                      InputIndicatorMotionState::Idle,
                      source,
                      facesRight,
                      scale,
                      paddingPoints,
                      heading,
                      1
                  );
            }
            QVERIFY(bodies[sourceIndex]);
            QVERIFY(glyphs[sourceIndex]);
            const auto currentGlyphBounds =
                bitmapAlphaBounds(
                    glyphs[sourceIndex]
                );
            if (headingIndex == 0) {
              glyphBounds[sourceIndex] =
                  currentGlyphBounds;
            } else {
              QVERIFY(std::abs(
                  currentGlyphBounds.width -
                  glyphBounds[sourceIndex].width
              ) <= 1);
              QVERIFY(std::abs(
                  currentGlyphBounds.height -
                  glyphBounds[sourceIndex].height
              ) <= 1);
            }

            int caseBodyPixels = 0;
            int caseOutsidePixels = 0;
            int caseGlyphOutsidePixels = 0;
            const auto style =
                macInputIndicatorPanelStyle(
                    companion
                );
            const NSInteger left =
                paddingPoints * scale;
            const NSInteger bottom =
                paddingPoints * scale;
            const NSInteger right =
                left +
                static_cast<NSInteger>(
                    std::lround(style.canvasWidth)
                ) * scale;
            const NSInteger top =
                bottom +
                static_cast<NSInteger>(
                    std::lround(style.canvasHeight)
                ) * scale;
            for (NSInteger y = 0;
                 y < bodies[sourceIndex].pixelsHigh;
                 ++y) {
              for (NSInteger x = 0;
                   x < bodies[sourceIndex].pixelsWide;
                   ++x) {
                const NSColor *bodyPixel =
                    [bodies[sourceIndex]
                        colorAtX:x
                              y:y];
                const double glyphAlpha =
                    [glyphs[sourceIndex]
                        colorAtX:x
                              y:y]
                        .alphaComponent;
                if (pixelMatchesBodyColor(
                        bodyPixel,
                        bodyColor,
                        bodyAlpha
                    )) {
                  ++caseBodyPixels;
                }
                if (bodyPixel.alphaComponent > 0.02 &&
                    (x < left ||
                     x >= right ||
                     y < bottom ||
                     y >= top)) {
                  ++caseOutsidePixels;
                }
                if (glyphAlpha > 0.02 &&
                    bodyPixel.alphaComponent <= 0.02) {
                  ++caseGlyphOutsidePixels;
                }
              }
            }
            QVERIFY(caseBodyPixels >= 10);
            QCOMPARE(caseOutsidePixels, 0);
            QCOMPARE(caseGlyphOutsidePixels, 0);
            matchedBodyPixels += caseBodyPixels;
            outsidePixels += caseOutsidePixels;
            glyphOutsidePixels +=
                caseGlyphOutsidePixels;
            ++cases;
          }
          const int differencePixels =
              bitmapPremultipliedColorDifferencePixels(
                  bodies[0], bodies[1]
              );
          QVERIFY(differencePixels >= 25);
          alphaWeightedDifferencePixels +=
              differencePixels;
          [bodies[0] release];
          [bodies[1] release];
          [glyphs[0] release];
          [glyphs[1] release];
        }
      }
    }
  }
  qInfo() << "companion-source-body-raster"
          << "cases" << cases
          << "matchedBodyPixels"
          << matchedBodyPixels
          << "alphaWeightedDifferencePixels"
          << alphaWeightedDifferencePixels
          << "outsidePixels" << outsidePixels
          << "glyphOutsidePixels"
          << glyphOutsidePixels;
  QCOMPARE(cases, 192);
  QCOMPARE(outsidePixels, 0);
  QCOMPARE(glyphOutsidePixels, 0);
  QVERIFY(matchedBodyPixels > 0);
  QVERIFY(alphaWeightedDifferencePixels > 0);
}

void InputIndicatorGeometryTests::companionRenderAlphaFollowsSettingAndBoundsDetail()
{
  const auto minimum =
      macInputIndicatorRenderAlpha(59);
  QCOMPARE(minimum.body, 0.6);
  QCOMPARE(minimum.detail, 0.7);

  const auto normal =
      macInputIndicatorRenderAlpha(65);
  QCOMPARE(normal.body, 0.65);
  QCOMPARE(normal.detail, 0.75);

  const auto maximum =
      macInputIndicatorRenderAlpha(101);
  QCOMPARE(maximum.body, 1.0);
  QCOMPARE(maximum.detail, 1.0);

  for (const auto &alpha :
       {minimum, normal, maximum}) {
    QVERIFY(alpha.detail >= alpha.body);
    QVERIFY(alpha.detail - alpha.body <= 0.10000001);
  }
}

void InputIndicatorGeometryTests::catTailUsesContinuousPhaseLaggedCurve()
{
  const InputIndicatorPoint root{.x = 3, .y = 8};
  const auto neutral = inputIndicatorCatTailPose(
      root, 10, 0, 0, 0.15, true
  );
  const auto atZero = inputIndicatorCatTailPose(
      root, 10, 0, 0, 0.15, false
  );
  const auto atQuarter = inputIndicatorCatTailPose(
      root, 10, 0.25, 0, 0.15, false
  );
  const auto positiveVelocity = inputIndicatorCatTailPose(
      root, 10, 0.25, 8, 0.15, false
  );
  const auto negativeVelocity = inputIndicatorCatTailPose(
      root, 10, 0.25, -8, 0.15, false
  );
  const auto reducedFast = inputIndicatorCatTailPose(
      root, 10, 0.25, 8, 0.15, true
  );
  const auto runTail = inputIndicatorCatTailPose(
      root, 10, 0.25, 8, 0.85, false
  );

  QCOMPARE(positiveVelocity.root.x, root.x);
  QCOMPARE(positiveVelocity.root.y, root.y);
  QVERIFY(std::abs(
      (positiveVelocity.middle.x -
       positiveVelocity.middleIncomingControl.x) -
      (positiveVelocity.middleOutgoingControl.x -
       positiveVelocity.middle.x)
  ) < 1e-9);
  QVERIFY(std::abs(
      (positiveVelocity.middle.y -
       positiveVelocity.middleIncomingControl.y) -
      (positiveVelocity.middleOutgoingControl.y -
       positiveVelocity.middle.y)
  ) < 1e-9);

  const auto middleDelta =
      atQuarter.middle.y - atZero.middle.y;
  const auto tipDelta =
      atQuarter.tip.y - atZero.tip.y;
  QVERIFY(tipDelta < middleDelta);
  QVERIFY(positiveVelocity.tip.y < atQuarter.tip.y);
  QVERIFY(negativeVelocity.tip.y > atQuarter.tip.y);

  QVERIFY(std::abs(positiveVelocity.tip.y - root.y) <= 6.0);
  QVERIFY(
      std::abs(runTail.tip.y - runTail.middle.y) <
      std::abs(positiveVelocity.tip.y - positiveVelocity.middle.y)
  );
  QVERIFY(positiveVelocity.tip.x >= root.x);
  QVERIFY(positiveVelocity.tip.x <= root.x + 10.5);
  QCOMPARE(reducedFast.middle.x, neutral.middle.x);
  QCOMPARE(reducedFast.middle.y, neutral.middle.y);
  QCOMPARE(reducedFast.tip.x, neutral.tip.x);
  QCOMPARE(reducedFast.tip.y, neutral.tip.y);
}

void InputIndicatorGeometryTests::catIdleTailMotionsCoverFiveFinitePatterns()
{
  auto state =
      inputIndicatorCatIdleTailMotionInitialState(
          0x13579bdfU
      );
  std::vector<InputIndicatorCatIdleTailMotion> motions;
  double now = 0;
  for (int index = 0; index < 10; ++index) {
    const auto step =
        inputIndicatorCatIdleTailMotionAdvance(
            state,
            InputIndicatorMotionState::Idle,
            now,
            false
        );
    QVERIFY(step.frame.active);
    QVERIFY(std::isfinite(step.frame.progress));
    QVERIFY(step.frame.progress >= 0);
    QVERIFY(step.frame.progress < 1);
    if (!motions.empty()) {
      QVERIFY(motions.back() != step.frame.motion);
    }
    motions.push_back(step.frame.motion);
    state = step.state;
    now =
        state.startedMilliseconds +
        inputIndicatorCatIdleTailMotionDuration(
            step.frame.motion
        );
  }

  const std::set<InputIndicatorCatIdleTailMotion> ids(
      motions.begin(),
      motions.begin() + 5
  );
  QCOMPARE(ids.size(), size_t{5});

  const std::array<InputIndicatorCatIdleTailMotion, 5>
      allMotions{{
          InputIndicatorCatIdleTailMotion::RelaxedSway,
          InputIndicatorCatIdleTailMotion::TipFlick,
          InputIndicatorCatIdleTailMotion::CurlUnfurl,
          InputIndicatorCatIdleTailMotion::LazySweep,
          InputIndicatorCatIdleTailMotion::QuestionLift,
      }};
  std::array<std::vector<InputIndicatorPoint>, 5> samples;
  for (size_t motionIndex = 0;
       motionIndex < allMotions.size();
       ++motionIndex) {
    for (int sample = 0; sample <= 100; ++sample) {
      const double progress = sample / 100.0;
      const auto offset =
          inputIndicatorCatIdleTailOffset(
              allMotions[motionIndex], progress
          );
      QVERIFY(std::isfinite(offset.x));
      QVERIFY(std::isfinite(offset.y));
      QVERIFY(std::abs(offset.x) <= 1.60 + 1e-12);
      QVERIFY(std::abs(offset.y) <= 2.60 + 1e-12);
      if (sample % 20 == 0) {
        samples[motionIndex].push_back(offset);
      }
    }
    const auto start =
        inputIndicatorCatIdleTailOffset(
            allMotions[motionIndex], 0
        );
    const auto end =
        inputIndicatorCatIdleTailOffset(
            allMotions[motionIndex], 1
        );
    QCOMPARE(start.x, 0.0);
    QCOMPARE(start.y, 0.0);
    QCOMPARE(end.x, 0.0);
    QCOMPARE(end.y, 0.0);
  }
  for (size_t left = 0; left < samples.size(); ++left) {
    for (size_t right = left + 1;
         right < samples.size();
         ++right) {
      double difference = 0;
      for (size_t index = 0;
           index < samples[left].size();
           ++index) {
        difference = std::max(
            difference,
            std::hypot(
                samples[left][index].x -
                    samples[right][index].x,
                samples[left][index].y -
                    samples[right][index].y
            )
        );
      }
      QVERIFY(difference > 0.1);
    }
  }
}

void InputIndicatorGeometryTests::catIdleTailMotionGatesMovementAndReducedMotion()
{
  const auto fresh =
      inputIndicatorCatIdleTailMotionInitialState(
          0x2468ace0U
      );
  const auto idle =
      inputIndicatorCatIdleTailMotionAdvance(
          fresh,
          InputIndicatorMotionState::Idle,
          1000,
          false
      );
  QVERIFY(idle.frame.active);

  const auto walk =
      inputIndicatorCatIdleTailMotionAdvance(
          idle.state,
          InputIndicatorMotionState::Walk,
          1100,
          false
      );
  QVERIFY(!walk.frame.active);
  QCOMPARE(walk.frame.progress, 0.0);
  const auto run =
      inputIndicatorCatIdleTailMotionAdvance(
          walk.state,
          InputIndicatorMotionState::Run,
          1200,
          false
      );
  QVERIFY(!run.frame.active);
  QCOMPARE(run.frame.progress, 0.0);

  const auto reentered =
      inputIndicatorCatIdleTailMotionAdvance(
          run.state,
          InputIndicatorMotionState::Idle,
          2000,
          false
      );
  QVERIFY(reentered.frame.active);
  QVERIFY(reentered.frame.motion != idle.frame.motion);
  QCOMPARE(reentered.frame.progress, 0.0);
  QCOMPARE(reentered.state.startedMilliseconds, 2000.0);

  const auto reduced =
      inputIndicatorCatIdleTailMotionAdvance(
          fresh,
          InputIndicatorMotionState::Idle,
          1000,
          true
      );
  QVERIFY(!reduced.frame.active);
  QCOMPARE(reduced.state.seed, fresh.seed);
  QCOMPARE(
      reduced.state.remainingMask,
      fresh.remainingMask
  );
  QCOMPARE(
      reduced.state.hasLastMotion,
      fresh.hasLastMotion
  );
  QCOMPARE(reduced.frame.progress, 0.0);
  const InputIndicatorPoint rest{.x = 3.4, .y = 7.0};
  const auto unchanged =
      inputIndicatorCatIdleTailPoint(
          rest, reduced.frame
      );
  QCOMPARE(unchanged.x, rest.x);
  QCOMPARE(unchanged.y, rest.y);

  const auto invalidTime =
      inputIndicatorCatIdleTailMotionAdvance(
          fresh,
          InputIndicatorMotionState::Idle,
          std::numeric_limits<double>::quiet_NaN(),
          false
      );
  QVERIFY(std::isfinite(
      invalidTime.frame.progress
  ));
  QVERIFY(std::isfinite(
      invalidTime.state.startedMilliseconds
  ));

  const auto nan =
      inputIndicatorCatIdleTailOffset(
          InputIndicatorCatIdleTailMotion::LazySweep,
          std::numeric_limits<double>::quiet_NaN()
      );
  const auto negative =
      inputIndicatorCatIdleTailOffset(
          InputIndicatorCatIdleTailMotion::LazySweep,
          -1
      );
  const auto over =
      inputIndicatorCatIdleTailOffset(
          InputIndicatorCatIdleTailMotion::LazySweep,
          2
      );
  QCOMPARE(nan.x, 0.0);
  QCOMPARE(nan.y, 0.0);
  QCOMPARE(negative.x, 0.0);
  QCOMPARE(negative.y, 0.0);
  QCOMPARE(over.x, 0.0);
  QCOMPARE(over.y, 0.0);
}

void InputIndicatorGeometryTests::catIdleTailMotionIsSeededAndFacingDeterministic()
{
  auto leftState =
      inputIndicatorCatIdleTailMotionInitialState(
          0x10203040U
      );
  auto rightState =
      inputIndicatorCatIdleTailMotionInitialState(
          0x10203040U
      );
  for (const double time : {0.0, 300.0, 900.0, 1800.0, 2700.0}) {
    const auto left =
        inputIndicatorCatIdleTailMotionAdvance(
            leftState,
            InputIndicatorMotionState::Idle,
            time,
            false
        );
    const auto right =
        inputIndicatorCatIdleTailMotionAdvance(
            rightState,
            InputIndicatorMotionState::Idle,
            time,
            false
        );
    QCOMPARE(left.state.seed, right.state.seed);
    QCOMPARE(
        left.state.remainingMask,
        right.state.remainingMask
    );
    QCOMPARE(
        left.state.lastMotion,
        right.state.lastMotion
    );
    QCOMPARE(left.state.running, right.state.running);
    QCOMPARE(
        left.state.startedMilliseconds,
        right.state.startedMilliseconds
    );
    QCOMPARE(left.frame.motion, right.frame.motion);
    QCOMPARE(left.frame.progress, right.frame.progress);
    leftState = left.state;
    rightState = right.state;
  }

  bool differentOrder = false;
  auto firstState =
      inputIndicatorCatIdleTailMotionInitialState(1);
  auto secondState =
      inputIndicatorCatIdleTailMotionInitialState(
          0xfeedcafeU
      );
  for (int index = 0; index < 5; ++index) {
    const double time =
        index == 0
            ? 0
            : firstState.startedMilliseconds +
                  inputIndicatorCatIdleTailMotionDuration(
                      firstState.lastMotion
                  );
    const auto first =
        inputIndicatorCatIdleTailMotionAdvance(
            firstState,
            InputIndicatorMotionState::Idle,
            time,
            false
        );
    const double secondTime =
        index == 0
            ? 0
            : secondState.startedMilliseconds +
                  inputIndicatorCatIdleTailMotionDuration(
                      secondState.lastMotion
                  );
    const auto second =
        inputIndicatorCatIdleTailMotionAdvance(
            secondState,
            InputIndicatorMotionState::Idle,
            secondTime,
            false
        );
    differentOrder =
        differentOrder ||
        first.frame.motion != second.frame.motion;
    firstState = first.state;
    secondState = second.state;
  }
  QVERIFY(differentOrder);

  const auto active =
      inputIndicatorCatIdleTailMotionAdvance(
          inputIndicatorCatIdleTailMotionInitialState(
              0xabcdef01U
          ),
          InputIndicatorMotionState::Idle,
          0,
          false
      );
  const auto midpoint =
      inputIndicatorCatIdleTailMotionAdvance(
          active.state,
          InputIndicatorMotionState::Idle,
          inputIndicatorCatIdleTailMotionDuration(
              active.frame.motion
          ) * 0.5,
          false
      );
  QVERIFY(midpoint.frame.active);
  const auto sourcePoint =
      InputIndicatorPoint{.x = 3.4, .y = 7.0};
  const auto right =
      inputIndicatorCatIdleTailPoint(
          sourcePoint, midpoint.frame
      );
  const auto left =
      inputIndicatorCatFacingPoint(right, false);
  const auto restored =
      inputIndicatorCatFacingPoint(left, false);
  QCOMPARE(left.x, 30.0 - right.x);
  QCOMPARE(left.y, right.y);
  QCOMPARE(restored.x, right.x);
  QCOMPARE(restored.y, right.y);
  QVERIFY(right.x != sourcePoint.x ||
          right.y != sourcePoint.y);
}

void InputIndicatorGeometryTests::catSourceStartleTimelineUsesFiniteNeutralEndpoints()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  InputIndicatorCatSourceStartleState state;
  state = inputIndicatorCatSourceStartleTrigger(
      state,
      Source::LatinABC,
      Source::Korean2Set,
      100,
      false
  );

  const auto start =
      inputIndicatorCatSourceStartleAdvance(
          state, 100, false
      );
  const auto recoil =
      inputIndicatorCatSourceStartleAdvance(
          state, 170, false
      );
  const auto fur =
      inputIndicatorCatSourceStartleAdvance(
          state, 260, false
      );
  const auto ended =
      inputIndicatorCatSourceStartleAdvance(
          state, 400, false
      );

  QCOMPARE(
      start.state.latestSource,
      Source::Korean2Set
  );
  QVERIFY(start.frame.active);
  QCOMPARE(start.frame.recoilOffsetX, 0.0);
  QCOMPARE(start.frame.horizontalScale, 1.0);
  QCOMPARE(start.frame.dorsalLift, 0.0);
  QVERIFY(recoil.frame.active);
  QVERIFY(recoil.frame.recoilOffsetX < 0);
  QVERIFY(recoil.frame.horizontalScale >= 0.92);
  QCOMPARE(recoil.frame.dorsalLift, 0.0);
  QVERIFY(fur.frame.active);
  QCOMPARE(fur.frame.recoilOffsetX, 0.0);
  QCOMPARE(fur.frame.horizontalScale, 1.0);
  QVERIFY(std::abs(fur.frame.dorsalLift - 2.4) < 1e-9);
  QVERIFY(!ended.frame.active);
  QCOMPARE(ended.frame.recoilOffsetX, 0.0);
  QCOMPARE(ended.frame.horizontalScale, 1.0);
  QCOMPARE(ended.frame.dorsalLift, 0.0);

  for (double now = 100; now <= 400; now += 1) {
    const auto step =
        inputIndicatorCatSourceStartleAdvance(
            state, now, false
        );
    QVERIFY(std::isfinite(step.frame.progress));
    QVERIFY(std::isfinite(
        step.frame.recoilOffsetX
    ));
    QVERIFY(std::isfinite(
        step.frame.horizontalScale
    ));
    QVERIFY(std::isfinite(step.frame.dorsalLift));
    QVERIFY(step.frame.recoilOffsetX >= -0.45);
    QVERIFY(step.frame.recoilOffsetX <= 0);
    QVERIFY(step.frame.horizontalScale >= 0.92);
    QVERIFY(step.frame.horizontalScale <= 1);
    QVERIFY(step.frame.dorsalLift >= 0);
    QVERIFY(step.frame.dorsalLift <= 2.4);
  }

  const InputIndicatorPoint point{
      .x = 15.5,
      .y = 12.5,
  };
  const auto startPoint =
      inputIndicatorCatStartlePoint(
          point, start.frame, true
      );
  const auto endPoint =
      inputIndicatorCatStartlePoint(
          point, ended.frame, true
      );
  QCOMPARE(startPoint.x, point.x);
  QCOMPARE(startPoint.y, point.y);
  QCOMPARE(endPoint.x, point.x);
  QCOMPARE(endPoint.y, point.y);
}

void InputIndicatorGeometryTests::catSourceStartleCoalescesLatestSourceAtFiftyMilliseconds()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  InputIndicatorCatSourceStartleState state;
  state = inputIndicatorCatSourceStartleTrigger(
      state,
      Source::LatinABC,
      Source::Korean2Set,
      0,
      false
  );
  state = inputIndicatorCatSourceStartleTrigger(
      state,
      Source::Korean2Set,
      Source::LatinABC,
      20,
      false
  );
  state = inputIndicatorCatSourceStartleTrigger(
      state,
      Source::LatinABC,
      Source::Korean2Set,
      35,
      false
  );
  state = inputIndicatorCatSourceStartleTrigger(
      state,
      Source::Korean2Set,
      Source::Korean2Set,
      49,
      false
  );
  const auto throttled =
      inputIndicatorCatSourceStartleAdvance(
          state, 49, false
      );
  QCOMPARE(
      throttled.state.lastStartedMilliseconds,
      0.0
  );
  QVERIFY(throttled.state.pending);
  const auto replacement =
      inputIndicatorCatSourceStartleAdvance(
          state, 50, false
      );
  QCOMPARE(
      replacement.state.lastStartedMilliseconds,
      50.0
  );
  QCOMPARE(
      replacement.state.latestSource,
      Source::Korean2Set
  );
  QVERIFY(!replacement.state.pending);
  QVERIFY(replacement.frame.active);

  double previousStart =
      replacement.state.lastStartedMilliseconds;
  Source current = Source::Korean2Set;
  auto repeated =
      replacement.state;
  for (double now = 60; now <= 1000; now += 10) {
    const auto next =
        current == Source::LatinABC
            ? Source::Korean2Set
            : Source::LatinABC;
    repeated =
        inputIndicatorCatSourceStartleTrigger(
            repeated, current, next, now, false
        );
    current = next;
    const auto step =
        inputIndicatorCatSourceStartleAdvance(
            repeated, now, false
        );
    repeated = step.state;
    if (repeated.lastStartedMilliseconds !=
        previousStart) {
      QVERIFY(
          repeated.lastStartedMilliseconds -
              previousStart >=
          50
      );
      previousStart =
          repeated.lastStartedMilliseconds;
    }
  }
  QVERIFY(repeated.active);
  QCOMPARE(repeated.latestSource, current);
}

void InputIndicatorGeometryTests::catSourceStartleRejectsNonEventsAndReducedMotion()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  InputIndicatorCatSourceStartleState state;
  const auto initial =
      inputIndicatorCatSourceStartleTrigger(
          state,
          Source::Unknown,
          Source::LatinABC,
          10,
          false
      );
  QVERIFY(!initial.active);
  QVERIFY(!initial.pending);
  QVERIFY(!initial.hasStarted);

  const auto duplicate =
      inputIndicatorCatSourceStartleTrigger(
          initial,
          Source::LatinABC,
          Source::LatinABC,
          20,
          false
      );
  QVERIFY(!duplicate.active);
  QVERIFY(!duplicate.pending);
  const auto unknown =
      inputIndicatorCatSourceStartleTrigger(
          duplicate,
          Source::LatinABC,
          Source::Unknown,
          30,
          false
      );
  QVERIFY(!unknown.active);
  QVERIFY(!unknown.pending);

  auto active =
      inputIndicatorCatSourceStartleTrigger(
          unknown,
          Source::LatinABC,
          Source::Korean2Set,
          40,
          false
      );
  const auto reduced =
      inputIndicatorCatSourceStartleAdvance(
          active, 100, true
      );
  QVERIFY(!reduced.frame.active);
  QVERIFY(!reduced.state.active);
  QVERIFY(!reduced.state.pending);
  QCOMPARE(reduced.frame.recoilOffsetX, 0.0);
  QCOMPARE(reduced.frame.horizontalScale, 1.0);
  QCOMPARE(reduced.frame.dorsalLift, 0.0);

  const auto reducedTrigger =
      inputIndicatorCatSourceStartleTrigger(
          reduced.state,
          Source::Korean2Set,
          Source::LatinABC,
          100,
          true
      );
  QVERIFY(!reducedTrigger.active);
  QVERIFY(!reducedTrigger.pending);

  const auto invalid =
      inputIndicatorCatSourceStartleAdvance(
          active,
          std::numeric_limits<double>::quiet_NaN(),
          false
      );
  QVERIFY(std::isfinite(invalid.frame.progress));
  QVERIFY(std::isfinite(
      invalid.frame.recoilOffsetX
  ));
  QVERIFY(std::isfinite(
      invalid.frame.horizontalScale
  ));
  QVERIFY(std::isfinite(invalid.frame.dorsalLift));
}

void InputIndicatorGeometryTests::catSourceStartleWarpsOnlyApprovedDorsalRegion()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto recoil =
      inputIndicatorCatSourceStartleAdvance(
          state, 70, false
      );
  const auto fur =
      inputIndicatorCatSourceStartleAdvance(
          state, 160, false
      );
  const auto rest =
      inputIndicatorCatSourceStartleAdvance(
          state, 300, false
      );

  const InputIndicatorPoint tail{
      .x = 5,
      .y = 7,
  };
  const InputIndicatorPoint dorsal{
      .x = 15.5,
      .y = 12.5,
  };
  const InputIndicatorPoint head{
      .x = 22,
      .y = 16,
  };
  const auto recoilPoint =
      inputIndicatorCatStartlePoint(
          dorsal, recoil.frame, true
      );
  QVERIFY(recoilPoint.x < dorsal.x);
  const auto furTail =
      inputIndicatorCatStartlePoint(
          tail, fur.frame, true
      );
  const auto furDorsal =
      inputIndicatorCatStartlePoint(
          dorsal, fur.frame, true
      );
  const auto furOnlyDorsal =
      inputIndicatorCatStartlePoint(
          dorsal, fur.frame, false
      );
  const auto furHead =
      inputIndicatorCatStartlePoint(
          head, fur.frame, true
      );
  QCOMPARE(furTail.y, tail.y);
  QVERIFY(furDorsal.y > dorsal.y);
  QCOMPARE(furOnlyDorsal.y, dorsal.y);
  QCOMPARE(furHead.y, head.y);

  for (const auto point :
       {tail, dorsal, head}) {
    const auto ended =
        inputIndicatorCatStartlePoint(
            point, rest.frame, true
        );
    QCOMPARE(ended.x, point.x);
    QCOMPARE(ended.y, point.y);
  }
}

void InputIndicatorGeometryTests::catPanelSourceChangesTriggerOnlyOneStartle()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint fixedPointer{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  MacInputIndicatorPanel panel(
      {},
      [fixedPointer] {
        return InputIndicatorTarget{
            .point = fixedPointer,
            .kind =
                InputIndicatorTargetKind::Pointer,
        };
      }
  );
  const MacInputIndicatorPanelOptions latin{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  const MacInputIndicatorPanelOptions korean{
      .source = Source::Korean2Set,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(latin));
  NSView *view = catPanelView();
  QVERIFY(view);
  QVERIFY([view respondsToSelector:
                    NSSelectorFromString(
                        @"catStartleActive"
                    )]);
  QVERIFY(![[view valueForKey:@"catStartleActive"]
      boolValue]);
  QVERIFY(![view respondsToSelector:
                     NSSelectorFromString(
                         @"haloPulseCount"
                     )]);

  QVERIFY(panel.show(latin));
  QVERIFY(![[view valueForKey:@"catStartleActive"]
      boolValue]);
  QVERIFY(panel.show(korean));
  QVERIFY([[view valueForKey:@"catStartleActive"]
      boolValue]);
  QCOMPARE(
      [[view valueForKey:@"catStartleLatestSource"]
          integerValue],
      static_cast<NSInteger>(Source::Korean2Set)
  );
  QCOMPARE(
      panel.move(latin.position)
          .frameIntervalMilliseconds,
      8
  );

  QTest::qWait(20);
  QVERIFY(panel.show(latin));
  QVERIFY([[view valueForKey:@"catStartlePending"]
      boolValue]);
  QTest::qWait(10);
  QVERIFY(panel.show(korean));
  QCOMPARE(
      [[view valueForKey:@"catStartleLatestSource"]
          integerValue],
      static_cast<NSInteger>(Source::Korean2Set)
  );
  QTest::qWait(30);
  const auto replaced =
      panel.move(latin.position);
  QCOMPARE(replaced.frameIntervalMilliseconds, 8);
  QVERIFY(![[view valueForKey:@"catStartlePending"]
      boolValue]);
  QVERIFY([[view valueForKey:@"catStartleActive"]
      boolValue]);

  MacInputIndicatorPanelOptions unknown =
      korean;
  unknown.source = Source::Unknown;
  QVERIFY(!panel.show(unknown));
  QVERIFY(![[view valueForKey:@"catStartleActive"]
      boolValue]);
  QVERIFY(![[view valueForKey:@"catStartlePending"]
      boolValue]);
}

void InputIndicatorGeometryTests::catStartleReplacesHaloAndResumesIdleTail()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint fixedPointer{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  MacInputIndicatorPanel panel(
      {},
      [fixedPointer] {
        return InputIndicatorTarget{
            .point = fixedPointer,
            .kind =
                InputIndicatorTargetKind::Pointer,
        };
      }
  );
  const MacInputIndicatorPanelOptions latin{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  const MacInputIndicatorPanelOptions korean{
      .source = Source::Korean2Set,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(latin));
  NSView *view = catPanelView();
  QVERIFY(view);
  QTest::qWait(500);
  const auto before =
      panel.move(latin.position);
  QCOMPARE(before.frameIntervalMilliseconds, 75);
  const auto beforeMotion =
      [[view valueForKey:@"catIdleTailMotion"]
          integerValue];
  const double beforeProgress =
      [[view valueForKey:@"catIdleTailProgress"]
          doubleValue];
  QVERIFY([[view valueForKey:@"catIdleTailActive"]
      boolValue]);

  QVERIFY(panel.show(korean));
  QVERIFY([[view valueForKey:@"catStartleActive"]
      boolValue]);
  QVERIFY(![[view valueForKey:@"catIdleTailActive"]
      boolValue]);
  [view displayIfNeeded];
  NSBitmapImageRep *startleBefore =
      [view bitmapImageRepForCachingDisplayInRect:
                view.bounds];
  QVERIFY(startleBefore);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:startleBefore];
  QTest::qWait(160);
  const auto peak =
      panel.move(korean.position);
  QCOMPARE(peak.frameIntervalMilliseconds, 8);
  [view displayIfNeeded];
  NSBitmapImageRep *startlePeak =
      [view bitmapImageRepForCachingDisplayInRect:
                view.bounds];
  QVERIFY(startlePeak);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:startlePeak];
  const double startleScale =
      static_cast<double>(startlePeak.pixelsWide) /
      view.bounds.size.width;
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  const NSInteger dorsalLeft =
      static_cast<NSInteger>(
          std::floor(
              (
                  style.canvasOffsetX +
                  macInputIndicatorDisplayPoint(
                      {.x = 13, .y = 0}
                  ).x
              ) *
              startleScale
          )
      );
  const NSInteger dorsalRight =
      static_cast<NSInteger>(
          std::ceil(
              (
                  style.canvasOffsetX +
                  macInputIndicatorDisplayPoint(
                      {.x = 18.5, .y = 0}
                  ).x
              ) *
              startleScale
          )
      );
  const NSInteger dorsalBottom =
      static_cast<NSInteger>(
          std::floor(
              (
                  style.canvasOffsetY +
                  macInputIndicatorDisplayPoint(
                      {.x = 0, .y = 9.5}
                  ).y
              ) *
              startleScale
          )
      );
  const NSInteger dorsalTop =
      static_cast<NSInteger>(
          std::ceil(
              (
                  style.canvasOffsetY +
                  macInputIndicatorDisplayPoint(
                      {.x = 0, .y = 17}
                  ).y
              ) *
              startleScale
          )
      );
  int dorsalPixels = 0;
  for (NSInteger y = dorsalBottom;
       y < dorsalTop;
       ++y) {
    for (NSInteger x = dorsalLeft;
         x < dorsalRight;
         ++x) {
      const double beforeAlpha =
          [startleBefore colorAtX:x y:y]
              .alphaComponent;
      const double peakAlpha =
          [startlePeak colorAtX:x y:y]
              .alphaComponent;
      if (std::abs(beforeAlpha - peakAlpha) >
          0.02) {
        ++dorsalPixels;
      }
    }
  }
  qInfo() << "cat-startle-dorsal-pixels"
          << dorsalPixels
          << "scale" << startleScale;
  QVERIFY(dorsalPixels > 0);
  QTest::qWait(160);
  const auto after =
      panel.move(korean.position);
  QCOMPARE(after.frameIntervalMilliseconds, 75);
  QVERIFY(![[view valueForKey:@"catStartleActive"]
      boolValue]);
  QVERIFY([[view valueForKey:@"catIdleTailActive"]
      boolValue]);
  QCOMPARE(
      [[view valueForKey:@"catIdleTailMotion"]
          integerValue],
      beforeMotion
  );
  const double afterProgress =
      [[view valueForKey:@"catIdleTailProgress"]
          doubleValue];
  QVERIFY(std::abs(
      afterProgress - beforeProgress
  ) < 0.08);
}

void InputIndicatorGeometryTests::dogAndTurtleStartleOnSourceChange()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint fixedPointer{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    MacInputIndicatorPanel panel(
        {},
        [fixedPointer] {
          return InputIndicatorTarget{
              .point = fixedPointer,
              .kind =
                  InputIndicatorTargetKind::Pointer,
          };
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    options.source = Source::Korean2Set;
    QVERIFY(panel.show(options));
    QVERIFY([[view valueForKey:@"catStartleActive"]
        boolValue]);
    QCOMPARE(
        [[view valueForKey:@"catStartleLatestSource"]
            integerValue],
        static_cast<NSInteger>(Source::Korean2Set)
    );
    QVERIFY(
        [[view valueForKey:@"transitionProgress"]
            doubleValue] < 1.0
    );
    const auto result =
        panel.move(options.position);
    QVERIFY(result.animating);
    QCOMPARE(result.frameIntervalMilliseconds, 8);
    panel.hide();
  }
}

void InputIndicatorGeometryTests::dogAndTurtleIdlePatternsRepaint()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    MacInputIndicatorPanel panel(
        {},
        [fixedCursor] {
          return InputIndicatorTarget{
              .point = {
                  .x = fixedCursor.x,
                  .y = fixedCursor.y,
              },
              .kind =
                  InputIndicatorTargetKind::Pointer,
          };
        }
    );
    const MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    [view displayIfNeeded];
    NSBitmapImageRep *before =
        [view bitmapImageRepForCachingDisplayInRect:
                  view.bounds];
    QVERIFY(before);
    [view cacheDisplayInRect:view.bounds
           toBitmapImageRep:before];
    const double beforeProgress =
        [[view valueForKey:@"catIdleTailProgress"]
            doubleValue];
    QVERIFY([[view valueForKey:@"catIdleTailActive"]
        boolValue]);

    QTest::qWait(650);
    const auto result =
        panel.move(options.position);
    QVERIFY(result.visible);
    QVERIFY(result.animating);
    QCOMPARE(result.frameIntervalMilliseconds, 75);
    [view displayIfNeeded];
    NSBitmapImageRep *after =
        [view bitmapImageRepForCachingDisplayInRect:
                  view.bounds];
    QVERIFY(after);
    [view cacheDisplayInRect:view.bounds
           toBitmapImageRep:after];
    const int changed =
        bitmapChangedPixels(before, after);
    qInfo() << "dog-turtle-panel-idle"
            << static_cast<int>(companion)
            << beforeProgress
            << [[view valueForKey:
                  @"catIdleTailProgress"]
                   doubleValue]
            << changed;
    QVERIFY(changed > 0);
    QVERIFY(
        [[view valueForKey:@"catIdleTailProgress"]
            doubleValue] > beforeProgress
    );
    panel.hide();
  }
}

void InputIndicatorGeometryTests::dogAndTurtleReactionCoalescesAndEnds()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    MacInputIndicatorPanel panel(
        {},
        [fixedCursor] {
          return InputIndicatorTarget{
              .point = {
                  .x = fixedCursor.x,
                  .y = fixedCursor.y,
              },
              .kind =
                  InputIndicatorTargetKind::Pointer,
          };
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    options.source = Source::Korean2Set;
    QVERIFY(panel.show(options));
    QTest::qWait(20);
    options.source = Source::LatinABC;
    QVERIFY(panel.show(options));
    QTest::qWait(140);
    const auto peak =
        panel.move(options.position);
    QVERIFY(peak.visible);
    QCOMPARE(peak.frameIntervalMilliseconds, 8);
    QVERIFY([[view valueForKey:@"catStartleActive"]
        boolValue]);
    QCOMPARE(
        [[view valueForKey:@"catStartleLatestSource"]
            integerValue],
        static_cast<NSInteger>(Source::LatinABC)
    );
    QVERIFY(
        [[view valueForKey:@"catStartleHaloAlpha"]
            doubleValue] > 0
    );
    QVERIFY(
        [[view valueForKey:@"catStartlePending"]
            boolValue] == NO
    );
    const double peakScale =
        [[view valueForKey:@"catStartleHaloScale"]
            doubleValue];
    QVERIFY(peakScale <= 1.12);
    QVERIFY(peakScale > 1.0);

    QTest::qWait(210);
    const auto ended =
        panel.move(options.position);
    QVERIFY(ended.visible);
    QVERIFY(![[view valueForKey:@"catStartleActive"]
        boolValue]);
    QVERIFY(![[view valueForKey:@"catStartlePending"]
        boolValue]);
    QCOMPARE(
        [[view valueForKey:@"catStartleHaloAlpha"]
            doubleValue],
        0.0
    );
    QVERIFY([[view valueForKey:@"catIdleTailActive"]
        boolValue]);
    QCOMPARE(ended.frameIntervalMilliseconds, 75);
    panel.hide();
  }
}

void InputIndicatorGeometryTests::allCompanionPanelsHonorHeadingAndGlyphCoverage()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto idle =
      InputIndicatorCompanionIdleFrame{};
  const auto reaction =
      InputIndicatorCompanionStartleFrame{};
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  constexpr int paddingPoints = 4;
  constexpr double heading =
      M_PI / 4;
  for (const auto companion : companions) {
    for (const int scale : {1, 2}) {
      NSBitmapImageRep *straightBody =
          companionBodyBitmap(
              companion,
              InputIndicatorMotionState::Idle,
              0,
              idle,
              reaction,
              true,
              scale,
              paddingPoints,
              true,
              0
          );
      NSBitmapImageRep *diagonalBody =
          companionBodyBitmap(
              companion,
              InputIndicatorMotionState::Idle,
              0,
              idle,
              reaction,
              true,
              scale,
              paddingPoints,
              true,
              heading
          );
      NSBitmapImageRep *straightGlyph =
          companionGlyphBitmap(
              companion,
              InputIndicatorMotionState::Idle,
              Source::LatinABC,
              true,
              scale,
              paddingPoints,
              0
          );
      NSBitmapImageRep *diagonalGlyph =
          companionGlyphBitmap(
              companion,
              InputIndicatorMotionState::Idle,
              Source::LatinABC,
              true,
              scale,
              paddingPoints,
              heading
          );
      QVERIFY(straightBody);
      QVERIFY(diagonalBody);
      QVERIFY(straightGlyph);
      QVERIFY(diagonalGlyph);
      QVERIFY(
          bitmapChangedPixels(
              straightBody, diagonalBody
          ) > 0
      );
      const auto straightBounds =
          bitmapAlphaBounds(straightGlyph);
      const auto diagonalBounds =
          bitmapAlphaBounds(diagonalGlyph);
      QVERIFY(std::abs(
          straightBounds.width -
          diagonalBounds.width
      ) <= 1);
      QVERIFY(std::abs(
          straightBounds.height -
          diagonalBounds.height
      ) <= 1);
      for (NSInteger y = 0;
           y < diagonalGlyph.pixelsHigh;
           ++y) {
        for (NSInteger x = 0;
             x < diagonalGlyph.pixelsWide;
             ++x) {
          const double glyphAlpha =
              [diagonalGlyph colorAtX:x y:y]
                  .alphaComponent;
          const double bodyAlpha =
              [diagonalBody colorAtX:x y:y]
                  .alphaComponent;
          if (glyphAlpha > 0.02) {
            QVERIFY(bodyAlpha > 0.02);
          }
        }
      }
      [straightBody release];
      [diagonalBody release];
      [straightGlyph release];
      [diagonalGlyph release];
    }

    const auto fixedCursor =
        fixedPanelTestPointer();
    InputIndicatorTarget target{
        .point = {
            .x = fixedCursor.x,
            .y = fixedCursor.y,
        },
        .kind =
            InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    const MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    target.point.x += 300;
    target.point.y += 200;
    QTest::qWait(100);
    const auto step =
        panel.move(options.position);
    QVERIFY(step.visible);
    const double renderedHeading =
        [[view valueForKey:
              @"catBodyHeadingRadians"]
            doubleValue];
    QVERIFY(std::isfinite(renderedHeading));
    QVERIFY(std::abs(renderedHeading) > 0.01);
    panel.hide();
  }
}

void InputIndicatorGeometryTests::catPursuitBoundsLargeJumpAndNeverTeleports()
{
  const InputIndicatorTarget target{
      .point = {.x = 1000, .y = 0},
      .kind = InputIndicatorTargetKind::Pointer,
  };
  const auto initialized =
      inputIndicatorCatPursuitAdvance(
          {},
          target,
          125000,
          8,
          true,
          false
      );
  QVERIFY(initialized);
  QVERIFY(initialized->state.initialized);
  QCOMPARE(initialized->state.position.x, 1000.0);
  QCOMPARE(initialized->state.position.y, 0.0);
  QVERIFY(initialized->reached);

  InputIndicatorCatPursuitState state{
      .position = {.x = 0, .y = 0},
      .headingRadians = 0,
      .initialized = true,
  };
  std::vector<double> positions;
  positions.push_back(state.position.x);
  int steps = 0;
  while (true) {
    const auto step =
        inputIndicatorCatPursuitAdvance(
            state,
            target,
            125000,
            8,
            false,
            false
        );
    QVERIFY(step);
    QVERIFY(step->state.position.x >= state.position.x);
    QVERIFY(step->state.position.x <= target.point.x);
    QVERIFY(step->distanceMoved <= 5.7600001);
    QVERIFY(
        step->state.motionState ==
        InputIndicatorMotionState::Run
    );
    positions.push_back(step->state.position.x);
    state = step->state;
    ++steps;
    if (step->reached) {
      break;
    }
    QVERIFY(steps < 400);
  }
  QCOMPARE(state.position.x, target.point.x);
  QCOMPARE(state.position.y, target.point.y);
  QVERIFY(steps > 100);
  QVERIFY(positions.size() > 100);
}

void InputIndicatorGeometryTests::companionPursuitScalesCapsWithoutChangingGates()
{
  struct SpeedCase
  {
    double multiplier;
    double walkDistance;
    double runDistance;
  };
  const SpeedCase cases[] = {
      {.multiplier = 0.5,
       .walkDistance = 0.48,
       .runDistance = 2.88},
      {.multiplier = 1.0,
       .walkDistance = 0.96,
       .runDistance = 5.76},
      {.multiplier = 2.0,
       .walkDistance = 1.92,
       .runDistance = 11.52},
  };
  for (const auto speed : cases) {
    const InputIndicatorCatPursuitState origin{
        .initialized = true,
    };
    const InputIndicatorTarget walkTarget{
        .point = {.x = 20, .y = 0},
        .kind = InputIndicatorTargetKind::Pointer,
    };
    const auto walk =
        inputIndicatorCompanionPursuitAdvance(
            origin,
            walkTarget,
            0,
            8,
            false,
            false,
            speed.multiplier
        );
    QVERIFY(walk);
    QVERIFY(std::abs(
        walk->distanceMoved - speed.walkDistance
    ) < 1e-9);
    QCOMPARE(
        walk->state.motionState,
        InputIndicatorMotionState::Walk
    );
    const InputIndicatorTarget runTarget{
        .point = {.x = 100, .y = 0},
        .kind = InputIndicatorTargetKind::Pointer,
    };
    const auto run =
        inputIndicatorCompanionPursuitAdvance(
            origin,
            runTarget,
            0,
            8,
            false,
            false,
            speed.multiplier
        );
    QVERIFY(run);
    QVERIFY(std::abs(
        run->distanceMoved - speed.runDistance
    ) < 1e-9);
    QCOMPARE(
        run->state.motionState,
        InputIndicatorMotionState::Run
    );

    for (const auto target :
         {walkTarget, runTarget}) {
      InputIndicatorCatPursuitState state = origin;
      int steps = 0;
      while (true) {
        const auto step =
            inputIndicatorCompanionPursuitAdvance(
                state,
                target,
                0,
                8,
                false,
                false,
                speed.multiplier
            );
        QVERIFY(step);
        QVERIFY(
            step->state.position.x >=
            state.position.x
        );
        QVERIFY(
            step->state.position.x <=
            target.point.x
        );
        QVERIFY(
            step->state.position.y ==
            state.position.y
        );
        state = step->state;
        if (step->reached) {
          break;
        }
        QVERIFY(++steps < 400);
      }
      QCOMPARE(state.position.x, target.point.x);
      QCOMPARE(state.position.y, target.point.y);
    }
  }

  const InputIndicatorCatPursuitState origin{
      .initialized = true,
  };
  const InputIndicatorTarget fortySeven{
      .point = {.x = 47, .y = 0},
      .kind = InputIndicatorTargetKind::Pointer,
  };
  const auto belowTargetSpeed =
      inputIndicatorCompanionPursuitAdvance(
          origin, fortySeven, 259.999,
          8, false, false, 2.0
      );
  QVERIFY(belowTargetSpeed);
  QCOMPARE(
      belowTargetSpeed->state.motionState,
      InputIndicatorMotionState::Walk
  );
  const auto atTargetSpeed =
      inputIndicatorCompanionPursuitAdvance(
          origin, fortySeven, 260,
          8, false, false, 2.0
      );
  QVERIFY(atTargetSpeed);
  QCOMPARE(
      atTargetSpeed->state.motionState,
      InputIndicatorMotionState::Run
  );
  const auto atDistance =
      inputIndicatorCompanionPursuitAdvance(
          origin,
          {
              .point = {.x = 48, .y = 0},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          0,
          8,
          false,
          false,
          2.0
      );
  QVERIFY(atDistance);
  QCOMPARE(
      atDistance->state.motionState,
      InputIndicatorMotionState::Run
  );
  InputIndicatorCatPursuitState running{
      .motionState = InputIndicatorMotionState::Run,
      .initialized = true,
  };
  const auto hysteresisHolds =
      inputIndicatorCompanionPursuitAdvance(
          running,
          {
              .point = {.x = 13, .y = 0},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          0,
          8,
          false,
          false,
          2.0
      );
  QVERIFY(hysteresisHolds);
  QCOMPARE(
      hysteresisHolds->state.motionState,
      InputIndicatorMotionState::Run
  );
  const auto hysteresisReleases =
      inputIndicatorCompanionPursuitAdvance(
          running,
          {
              .point = {.x = 12, .y = 0},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          0,
          8,
          false,
          false,
          2.0
      );
  QVERIFY(hysteresisReleases);
  QCOMPARE(
      hysteresisReleases->state.motionState,
      InputIndicatorMotionState::Walk
  );

  const auto reduced =
      inputIndicatorCompanionPursuitAdvance(
          origin,
          {
              .point = {.x = 100, .y = 200},
              .kind = InputIndicatorTargetKind::Caret,
          },
          999,
          8,
          false,
          true,
          0.5
      );
  QVERIFY(reduced);
  QCOMPARE(reduced->state.position.x, 100.0);
  QCOMPARE(reduced->state.position.y, 200.0);
  QCOMPARE(
      reduced->state.motionState,
      InputIndicatorMotionState::Idle
  );
  QVERIFY(reduced->reached);

  const double invalidFactors[] = {
      std::numeric_limits<double>::quiet_NaN(),
      std::numeric_limits<double>::infinity(),
      0.0,
      0.499,
      2.001,
  };
  for (const double factor : invalidFactors) {
    QVERIFY(!inputIndicatorCompanionPursuitAdvance(
        origin,
        {
            .point = {.x = 20, .y = 0},
            .kind =
                InputIndicatorTargetKind::Pointer,
        },
        0,
        8,
        false,
        false,
        factor
    ));
  }
}

void InputIndicatorGeometryTests::companionModelUsesFiveSharedIdlePatterns()
{
  auto state =
      inputIndicatorCompanionIdleMotionInitialState(
          0x12345678
      );
  std::set<int> patterns;
  std::optional<int> previous;
  double now = 0;
  for (int advancement = 0;
       advancement < 40;
       ++advancement) {
    const auto step =
        inputIndicatorCompanionIdleMotionAdvance(
            state,
            InputIndicatorMotionState::Idle,
            now,
            false
        );
    QVERIFY(step.frame.active);
    QVERIFY(step.frame.progress >= 0);
    QVERIFY(step.frame.progress < 1);
    const int pattern =
        static_cast<int>(step.frame.motion);
    patterns.insert(pattern);
    if (previous) {
      QVERIFY(pattern != *previous);
    }
    previous = pattern;
    state = step.state;
    now +=
        inputIndicatorCompanionIdleMotionDuration(
            step.frame.motion
        );
  }
  QCOMPARE(patterns.size(), size_t{5});

  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    (void)companion;
    const auto walking =
        inputIndicatorCompanionIdleMotionAdvance(
            state,
            InputIndicatorMotionState::Walk,
            now,
            false
        );
    QVERIFY(!walking.frame.active);
    QVERIFY(!walking.state.running);
    const auto running =
        inputIndicatorCompanionIdleMotionAdvance(
            state,
            InputIndicatorMotionState::Run,
            now,
            false
        );
    QVERIFY(!running.frame.active);
    QVERIFY(!running.state.running);
    const auto reduced =
        inputIndicatorCompanionIdleMotionAdvance(
            state,
            InputIndicatorMotionState::Idle,
            now,
            true
        );
    QVERIFY(!reduced.frame.active);
    QVERIFY(!reduced.state.running);
  }
}

void InputIndicatorGeometryTests::companionMotionPoseDistinguishesDogAndTurtleGaits()
{
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    const auto idle =
        inputIndicatorCompanionMotionPose(
            companion,
            InputIndicatorMotionState::Idle,
            0.25,
            false
        );
    const auto walkQuarter =
        inputIndicatorCompanionMotionPose(
            companion,
            InputIndicatorMotionState::Walk,
            0.25,
            false
        );
    const auto walkThreeQuarters =
        inputIndicatorCompanionMotionPose(
            companion,
            InputIndicatorMotionState::Walk,
            0.75,
            false
        );
    const auto run =
        inputIndicatorCompanionMotionPose(
            companion,
            InputIndicatorMotionState::Run,
            0.25,
            false
        );
    for (const double value :
         {
             idle.bodyBob,
             idle.bodyStretch,
             idle.tailPhase,
             idle.limbStride,
             idle.bodyLead,
             walkQuarter.bodyBob,
             walkQuarter.bodyStretch,
             walkQuarter.tailPhase,
             walkQuarter.limbStride,
             walkQuarter.bodyLead,
             run.bodyBob,
             run.bodyStretch,
             run.tailPhase,
             run.limbStride,
             run.bodyLead,
         }) {
      QVERIFY(std::isfinite(value));
    }
    QVERIFY(
        walkQuarter.limbStride *
            walkThreeQuarters.limbStride <
        0
    );
    QVERIFY(
        std::abs(run.limbStride) >
        std::abs(walkQuarter.limbStride)
    );
    if (companion ==
        InputIndicatorCompanion::Dog) {
      QVERIFY(std::abs(walkQuarter.bodyBob) > 0.2);
      QVERIFY(run.bodyLead > walkQuarter.bodyLead);
    }
    if (companion ==
        InputIndicatorCompanion::Turtle) {
      QVERIFY(std::abs(walkQuarter.bodyBob) > 0.1);
      QVERIFY(run.bodyLead > walkQuarter.bodyLead);
    }
    const auto reduced =
        inputIndicatorCompanionMotionPose(
            companion,
            InputIndicatorMotionState::Run,
            0.25,
            true
        );
    QCOMPARE(reduced.bodyBob, 0.0);
    QCOMPARE(reduced.bodyStretch, 0.0);
    QCOMPARE(reduced.tailPhase, 0.0);
    QCOMPARE(reduced.limbStride, 0.0);
    QCOMPARE(reduced.bodyLead, 0.0);
  }
}

void InputIndicatorGeometryTests::dogAndTurtleReactionPointsReturnToNeutral()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  auto reactionState =
      inputIndicatorCompanionSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto peak =
      inputIndicatorCompanionSourceStartleAdvance(
          reactionState, 160, false
      );
  const auto ended =
      inputIndicatorCompanionSourceStartleAdvance(
          reactionState, 300, false
      );
  reactionState = peak.state;
  QVERIFY(peak.frame.active);
  QVERIFY(!ended.frame.active);

  const InputIndicatorCompanionIdleFrame idle;
  const auto dogEar =
      InputIndicatorPoint{.x = 20, .y = 19};
  const auto dogTail =
      InputIndicatorPoint{.x = 3, .y = 12};
  const auto turtleHead =
      InputIndicatorPoint{.x = 27, .y = 13};
  const auto turtleShell =
      InputIndicatorPoint{.x = 12, .y = 17};
  const struct
  {
    InputIndicatorCompanion companion;
    InputIndicatorPoint point;
  } cases[] = {
      {InputIndicatorCompanion::Dog, dogEar},
      {InputIndicatorCompanion::Dog, dogTail},
      {InputIndicatorCompanion::Turtle, turtleHead},
      {InputIndicatorCompanion::Turtle, turtleShell},
  };
  for (const auto &testCase : cases) {
    const auto atPeak =
        inputIndicatorCompanionArtworkPoint(
            testCase.companion,
            testCase.point,
            InputIndicatorMotionState::Idle,
            0,
            idle,
            peak.frame
        );
    QVERIFY(
        std::abs(atPeak.x - testCase.point.x) >
            1e-9 ||
        std::abs(atPeak.y - testCase.point.y) >
            1e-9
    );
    const auto atEnd =
        inputIndicatorCompanionArtworkPoint(
            testCase.companion,
            testCase.point,
            InputIndicatorMotionState::Idle,
            0,
            idle,
            ended.frame
        );
    QCOMPARE(atEnd.x, testCase.point.x);
    QCOMPARE(atEnd.y, testCase.point.y);
  }
  QVERIFY(
      peak.frame.horizontalScale >= 0.92
  );
  QVERIFY(peak.frame.haloAlpha > 0);
}

void InputIndicatorGeometryTests::companionHeadingTransformsBodyButNotGlyphBounds()
{
  constexpr double heading =
      3.14159265358979323846 / 4.0;
  const InputIndicatorPoint bodyPoint{
      .x = 17,
      .y = 11,
  };
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    const auto transformed =
        inputIndicatorCompanionBodyPoint(
            companion,
            bodyPoint,
            true,
            1,
            heading
        );
    QVERIFY(std::isfinite(transformed.x));
    QVERIFY(std::isfinite(transformed.y));
    const InputIndicatorRect glyph{
        .x = transformed.x - 4,
        .y = transformed.y - 3.5,
        .width = 8,
        .height = 7,
    };
    QCOMPARE(glyph.width, 8.0);
    QCOMPARE(glyph.height, 7.0);
  }
}

void InputIndicatorGeometryTests::companionArtworkUsesContinuousSpeciesSilhouettes()
{
  const auto dog =
      macInputIndicatorDogArtwork();
  const auto turtle =
      macInputIndicatorTurtleArtwork();
  QVERIFY(dog.silhouette.size() >= 40);
  QVERIFY(turtle.silhouette.size() >= 32);
  const InputIndicatorRect logicalBounds{
      .x = 1,
      .y = 3,
      .width = 28,
      .height = 20,
  };
  const MacInputIndicatorCompanionArtwork artworks[] = {
      dog, turtle
  };
  for (const auto &artwork : artworks) {
    QVERIFY(
        artwork.silhouetteBounds.x >=
        logicalBounds.x
    );
    QVERIFY(
        artwork.silhouetteBounds.y >=
        logicalBounds.y
    );
    QVERIFY(
        artwork.silhouetteBounds.x +
            artwork.silhouetteBounds.width <=
        logicalBounds.x + logicalBounds.width
    );
    QVERIFY(
        artwork.silhouetteBounds.y +
            artwork.silhouetteBounds.height <=
        logicalBounds.y + logicalBounds.height
    );
    QVERIFY(
        artwork.innerLanguageBounds.x >=
        artwork.silhouetteBounds.x
    );
    QVERIFY(
        artwork.innerLanguageBounds.y >=
        artwork.silhouetteBounds.y
    );
    QVERIFY(
        artwork.innerLanguageBounds.x +
            artwork.innerLanguageBounds.width <=
        artwork.silhouetteBounds.x +
            artwork.silhouetteBounds.width
    );
    QVERIFY(
        artwork.innerLanguageBounds.y +
            artwork.innerLanguageBounds.height <=
        artwork.silhouetteBounds.y +
            artwork.silhouetteBounds.height
    );
    QVERIFY(!artwork.silhouette.empty());
    QCOMPARE(
        static_cast<int>(
            artwork.silhouette.front().type
        ),
        static_cast<int>(
            MacInputIndicatorCatPathCommandType::Move
        )
    );
    QCOMPARE(
        static_cast<int>(
            artwork.silhouette.back().type
        ),
        static_cast<int>(
            MacInputIndicatorCatPathCommandType::Close
        )
    );
  }
}

void InputIndicatorGeometryTests::dogAndTurtleIdleAndGaitPixelsChangeAtOneAndTwoX()
{
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  constexpr int paddingPoints = 4;
  const InputIndicatorCompanionIdleFrame restIdle;
  const InputIndicatorCompanionStartleFrame restStartle;
  const InputIndicatorCompanionIdleMotion motions[] = {
      InputIndicatorCompanionIdleMotion::RelaxedSway,
      InputIndicatorCompanionIdleMotion::TipFlick,
      InputIndicatorCompanionIdleMotion::CurlUnfurl,
      InputIndicatorCompanionIdleMotion::LazySweep,
      InputIndicatorCompanionIdleMotion::QuestionLift,
  };
  for (const auto companion : companions) {
    for (const int scale : {1, 2}) {
      NSBitmapImageRep *rest =
          companionBodyBitmap(
              companion,
              InputIndicatorMotionState::Idle,
              0,
              restIdle,
              restStartle,
              true,
              scale,
              paddingPoints,
              true
          );
      QVERIFY(rest);
      int minimumIdlePixels =
          std::numeric_limits<int>::max();
      for (const auto motion : motions) {
        const InputIndicatorCompanionIdleFrame frame{
            .motion = motion,
            .progress = 0.38,
            .active = true,
        };
        NSBitmapImageRep *animated =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                frame,
                restStartle,
                true,
                scale,
                paddingPoints,
                true
            );
        QVERIFY(animated);
        const int changed =
            bitmapChangedPixels(rest, animated);
        minimumIdlePixels =
            std::min(
                minimumIdlePixels, changed
            );
        qInfo() << "companion-idle-pixels"
                << static_cast<int>(companion)
                << static_cast<int>(motion)
                << scale
                << changed;
        QVERIFY(changed > 0);
        [animated release];
      }

      const struct
      {
        InputIndicatorMotionState state;
        double firstPhase;
        double secondPhase;
      } gaits[] = {
          {
              .state =
                  InputIndicatorMotionState::Walk,
              .firstPhase = 0.1,
              .secondPhase = 0.6,
          },
          {
              .state =
                  InputIndicatorMotionState::Run,
              .firstPhase = 0.1,
              .secondPhase = 0.6,
          },
      };
      for (const auto gait : gaits) {
        NSBitmapImageRep *first =
            companionBodyBitmap(
                companion,
                gait.state,
                gait.firstPhase,
                restIdle,
                restStartle,
                true,
                scale,
                paddingPoints,
                true
            );
        NSBitmapImageRep *second =
            companionBodyBitmap(
                companion,
                gait.state,
                gait.secondPhase,
                restIdle,
                restStartle,
                true,
                scale,
                paddingPoints,
                true
            );
        QVERIFY(first);
        QVERIFY(second);
        const int changed =
            bitmapChangedPixels(first, second);
        qInfo() << "companion-gait-pixels"
                << static_cast<int>(companion)
                << static_cast<int>(gait.state)
                << scale
                << changed;
        QVERIFY(changed > 0);
        [first release];
        [second release];
      }
      QVERIFY(minimumIdlePixels > 0);
      [rest release];
    }
  }
}

void InputIndicatorGeometryTests::dogAndTurtleReactionAndHaloPixelsUseOneLayer()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  constexpr int paddingPoints = 4;
  const InputIndicatorCompanionIdleFrame idle;
  const InputIndicatorCompanionStartleFrame rest;
  const auto trigger =
      inputIndicatorCompanionSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto peak =
      inputIndicatorCompanionSourceStartleAdvance(
          trigger, 160, false
      );
  const auto ended =
      inputIndicatorCompanionSourceStartleAdvance(
          trigger, 300, false
      );
  int totalHaloPixels = 0;
  int totalColorPixels = 0;
  int outsidePixels = 0;

  for (const auto companion : companions) {
    for (const auto source : sources) {
      const auto expectedColor =
          macInputIndicatorGlyphColor(
              source,
              InputIndicatorTone::Automatic
          );
      const double expectedSum =
          expectedColor.red +
          expectedColor.green +
          expectedColor.blue;
      for (const int scale : {1, 2}) {
        const auto style =
            macInputIndicatorPanelStyle(
                companion
            );
        const NSInteger canvasLeft =
            paddingPoints * scale;
        const NSInteger canvasBottom =
            paddingPoints * scale;
        const NSInteger canvasRight =
            canvasLeft +
            static_cast<NSInteger>(
                style.canvasWidth
            ) *
                scale;
        const NSInteger canvasTop =
            canvasBottom +
            static_cast<NSInteger>(
                style.canvasHeight
            ) *
                scale;
        NSBitmapImageRep *baseline =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                idle,
                rest,
                true,
                scale,
                paddingPoints,
                true
            );
        NSBitmapImageRep *body =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                idle,
                peak.frame,
                true,
                scale,
                paddingPoints,
                true
            );
        NSBitmapImageRep *paint =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                idle,
                peak.frame,
                true,
                scale,
                paddingPoints,
                true,
                0,
                1,
                true,
                source
            );
        NSBitmapImageRep *endBody =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                idle,
                ended.frame,
                true,
                scale,
                paddingPoints,
                true
            );
        NSBitmapImageRep *endPaint =
            companionBodyBitmap(
                companion,
                InputIndicatorMotionState::Idle,
                0,
                idle,
                ended.frame,
                true,
                scale,
                paddingPoints,
                true,
                0,
                1,
                true,
                source
            );
        QVERIFY(baseline);
        QVERIFY(body);
        QVERIFY(paint);
        QVERIFY(endBody);
        QVERIFY(endPaint);
        QVERIFY(
            bitmapChangedPixels(baseline, body) > 0
        );
        QCOMPARE(
            bitmapChangedPixels(
                baseline, endBody
            ),
            0
        );
        QCOMPARE(
            bitmapChangedPixels(
                endBody, endPaint
            ),
            0
        );
        int haloPixels = 0;
        int colorPixels = 0;
        for (NSInteger y = 0;
             y < paint.pixelsHigh;
             ++y) {
          for (NSInteger x = 0;
               x < paint.pixelsWide;
               ++x) {
            const NSColor *color =
                [paint colorAtX:x y:y];
            const double alpha =
                color.alphaComponent;
            const double bodyAlpha =
                [body colorAtX:x y:y]
                    .alphaComponent;
            if (alpha > 0.02 &&
                (x < canvasLeft ||
                 x >= canvasRight ||
                 y < canvasBottom ||
                 y >= canvasTop)) {
              ++outsidePixels;
            }
            if (alpha <= 0.12 ||
                bodyAlpha > 0) {
              continue;
            }
            ++haloPixels;
            const double sum =
                color.redComponent +
                color.greenComponent +
                color.blueComponent;
            if (sum > 0 &&
                std::abs(
                    color.redComponent /
                        sum -
                    expectedColor.red /
                        expectedSum
                ) <= kHaloHueRatioTolerance &&
                std::abs(
                    color.greenComponent /
                        sum -
                    expectedColor.green /
                        expectedSum
                ) <= kHaloHueRatioTolerance &&
                std::abs(
                    color.blueComponent /
                        sum -
                    expectedColor.blue /
                        expectedSum
                ) <= kHaloHueRatioTolerance) {
              ++colorPixels;
            }
          }
        }
        qInfo() << "companion-reaction-pixels"
                << static_cast<int>(companion)
                << static_cast<int>(source)
                << scale
                << "body"
                << bitmapChangedPixels(
                       baseline, body
                   )
                << "halo" << haloPixels
                << "color" << colorPixels;
        QVERIFY(haloPixels > 0);
        QCOMPARE(colorPixels, haloPixels);
        totalHaloPixels += haloPixels;
        totalColorPixels += colorPixels;
        [baseline release];
        [body release];
        [paint release];
        [endBody release];
        [endPaint release];
      }
    }
  }
  QCOMPARE(outsidePixels, 0);
  QVERIFY(totalHaloPixels > 0);
  QCOMPARE(totalColorPixels, totalHaloPixels);
}

void InputIndicatorGeometryTests::allCompanionCanvasContainsEightHeadings()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  constexpr int paddingPoints = 4;
  const InputIndicatorCompanionIdleFrame idle{
      .motion =
          InputIndicatorCompanionIdleMotion::LazySweep,
      .progress = 0.42,
      .active = true,
  };
  const auto reactionState =
      inputIndicatorCompanionSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto peak =
      inputIndicatorCompanionSourceStartleAdvance(
          reactionState, 160, false
      );
  int cases = 0;
  int outsidePixels = 0;
  int paintOutsidePixels = 0;
  int glyphOutsidePixels = 0;
  int haloPixels = 0;
  for (const int scale : {1, 2}) {
    for (const auto companion : companions) {
      const auto style =
          macInputIndicatorPanelStyle(companion);
      const NSInteger canvasLeft =
          paddingPoints * scale;
      const NSInteger canvasBottom =
          paddingPoints * scale;
      const NSInteger canvasRight =
          canvasLeft +
          static_cast<NSInteger>(
              style.canvasWidth
          ) *
              scale;
      const NSInteger canvasTop =
          canvasBottom +
          static_cast<NSInteger>(
              style.canvasHeight
          ) *
              scale;
      for (const auto source : sources) {
        for (const bool facesRight : facings) {
          for (const double heading : headings) {
            NSBitmapImageRep *body =
                companionBodyBitmap(
                    companion,
                    InputIndicatorMotionState::Idle,
                    0,
                    idle,
                    peak.frame,
                    facesRight,
                    scale,
                    paddingPoints,
                    true,
                    heading
                );
            NSBitmapImageRep *paint =
                companionBodyBitmap(
                    companion,
                    InputIndicatorMotionState::Idle,
                    0,
                    idle,
                    peak.frame,
                    facesRight,
                    scale,
                    paddingPoints,
                    true,
                    heading,
                    1,
                    true,
                    source
                );
            NSBitmapImageRep *glyph =
                companionGlyphBitmap(
                    companion,
                    InputIndicatorMotionState::Idle,
                    source,
                    facesRight,
                    scale,
                    paddingPoints,
                    heading
                );
            QVERIFY(body);
            QVERIFY(paint);
            QVERIFY(glyph);
            int caseOutsidePixels = 0;
            int caseHaloPixels = 0;
            for (NSInteger y = 0;
                 y < paint.pixelsHigh;
                 ++y) {
              for (NSInteger x = 0;
                   x < paint.pixelsWide;
                   ++x) {
                const double paintAlpha =
                    [paint colorAtX:x y:y]
                        .alphaComponent;
                const double bodyAlpha =
                    [body colorAtX:x y:y]
                        .alphaComponent;
                const double glyphAlpha =
                    [glyph colorAtX:x y:y]
                        .alphaComponent;
                if (paintAlpha > 0.02 &&
                    (x < canvasLeft ||
                     x >= canvasRight ||
                     y < canvasBottom ||
                     y >= canvasTop)) {
                  ++caseOutsidePixels;
                  ++paintOutsidePixels;
                }
                if (glyphAlpha > 0.02 &&
                    bodyAlpha <= 0.02) {
                  ++caseOutsidePixels;
                  ++glyphOutsidePixels;
                }
                if (paintAlpha > 0.02 &&
                    bodyAlpha == 0) {
                  ++caseHaloPixels;
                  ++haloPixels;
                }
              }
            }
            QCOMPARE(caseOutsidePixels, 0);
            QVERIFY(caseHaloPixels > 0);
            outsidePixels += caseOutsidePixels;
            [body release];
            [paint release];
            [glyph release];
            ++cases;
          }
        }
      }
    }
  }
  qInfo() << "dog-turtle-rotating-canvas"
          << "outsidePixels" << outsidePixels
          << "paintOutside" << paintOutsidePixels
          << "glyphOutside" << glyphOutsidePixels
          << "haloPixels" << haloPixels
          << "cases" << cases;
  QCOMPARE(cases, 128);
  QCOMPARE(paintOutsidePixels, 0);
  QCOMPARE(glyphOutsidePixels, 0);
  QCOMPARE(outsidePixels, 0);
  QVERIFY(haloPixels > 0);
}

void InputIndicatorGeometryTests::catPursuitWalksNearAndSettlesWithoutOvershoot()
{
  const InputIndicatorTarget target{
      .point = {.x = 10, .y = 0},
      .kind = InputIndicatorTargetKind::Pointer,
  };
  InputIndicatorCatPursuitState state{
      .position = {.x = 0, .y = 0},
      .initialized = true,
  };
  const auto first =
      inputIndicatorCatPursuitAdvance(
          state, target, 40, 8, false, false
      );
  QVERIFY(first);
  QCOMPARE(
      first->state.motionState,
      InputIndicatorMotionState::Walk
  );
  QVERIFY(first->distanceMoved <= 0.9600001);
  state = first->state;

  while (!first->reached) {
    const auto step =
        inputIndicatorCatPursuitAdvance(
            state, target, 40, 8, false, false
        );
    QVERIFY(step);
    QVERIFY(step->state.position.x >= state.position.x);
    QVERIFY(step->state.position.x <= target.point.x);
    state = step->state;
    if (step->reached) {
      break;
    }
  }
  QCOMPARE(state.position.x, target.point.x);
  QCOMPARE(state.position.y, target.point.y);
  state.stoppedMilliseconds = 0;
  state.motionState = InputIndicatorMotionState::Walk;
  const auto at179 =
      inputIndicatorCatPursuitAdvance(
          state, target, 0, 179, false, false
      );
  QVERIFY(at179);
  QCOMPARE(
      at179->state.motionState,
      InputIndicatorMotionState::Walk
  );
  const auto at180 =
      inputIndicatorCatPursuitAdvance(
          at179->state, target, 0, 1, false, false
      );
  QVERIFY(at180);
  QCOMPARE(
      at180->state.motionState,
      InputIndicatorMotionState::Idle
  );

  const InputIndicatorPoint approaches[] = {
      {.x = 10, .y = 0},
      {.x = -10, .y = 0},
      {.x = 0, .y = 10},
      {.x = 0, .y = -10},
      {.x = 7, .y = 7},
      {.x = -7, .y = -7},
  };
  for (const auto point : approaches) {
    InputIndicatorCatPursuitState current{
        .position = {},
        .initialized = true,
    };
    const InputIndicatorTarget directional{
        .point = point,
        .kind = InputIndicatorTargetKind::Pointer,
    };
    double previousDistance =
        std::hypot(point.x, point.y);
    for (int attempt = 0; attempt < 100; ++attempt) {
      const auto step =
          inputIndicatorCatPursuitAdvance(
              current,
              directional,
              20,
              8,
              false,
              false
          );
      QVERIFY(step);
      const double distance =
          std::hypot(
              directional.point.x -
                  step->state.position.x,
              directional.point.y -
                  step->state.position.y
          );
      QVERIFY(distance <= previousDistance + 1e-9);
      previousDistance = distance;
      current = step->state;
      if (step->reached) {
        break;
      }
    }
    QCOMPARE(current.position.x, point.x);
    QCOMPARE(current.position.y, point.y);
  }
}

void InputIndicatorGeometryTests::catPursuitHandlesEightHeadingsDeterministically()
{
  constexpr double kPi = 3.14159265358979323846;
  const double angles[] = {
      0,
      kPi / 4,
      kPi / 2,
      3 * kPi / 4,
      kPi,
      5 * kPi / 4,
      3 * kPi / 2,
      7 * kPi / 4,
  };
  for (const double angle : angles) {
    InputIndicatorCatPursuitState state{
        .position = {},
        .headingRadians = angle,
        .initialized = true,
    };
    const InputIndicatorTarget target{
        .point = {
            .x = std::cos(angle) * 100,
            .y = std::sin(angle) * 100,
        },
    };
    const auto step =
        inputIndicatorCatPursuitAdvance(
            state, target, 800, 8, false, false
        );
    QVERIFY(step);
    QVERIFY(std::abs(
        inputIndicatorNormalizedAngle(
            step->state.headingRadians - angle
        )
    ) < 1e-9);
  }

  InputIndicatorCatPursuitState turning{
      .position = {},
      .headingRadians = 3.1,
      .initialized = true,
  };
  const InputIndicatorTarget wrapTarget{
      .point = {
          .x = std::cos(-3.1) * 100,
          .y = std::sin(-3.1) * 100,
      },
  };
  const auto turned =
      inputIndicatorCatPursuitAdvance(
          turning, wrapTarget, 800, 16, false, false
      );
  QVERIFY(turned);
  QVERIFY(std::abs(
      inputIndicatorNormalizedAngle(
          turned->state.headingRadians - 3.1
      )
  ) <= 0.1600001);

  const auto straight =
      inputIndicatorCatBodyPoint(
          {.x = 20, .y = 10},
          true,
          1,
          0
      );
  QCOMPARE(straight.x, 20.0);
  QCOMPARE(straight.y, 10.0);

  const auto diagonal =
      inputIndicatorCatBodyPoint(
          {.x = 20, .y = 10},
          true,
          1,
          kPi / 4
      );
  const double diagonalLean =
      inputIndicatorCompanionVisualLeanRadians(
          InputIndicatorCompanion::Cat,
          kPi / 4,
          true
      );
  const double cosine =
      std::cos(diagonalLean);
  const double sine =
      std::sin(diagonalLean);
  QVERIFY(std::abs(
      diagonal.x -
      (15 + 5 * cosine + 4 * sine)
  ) < 1e-9);
  QVERIFY(std::abs(
      diagonal.y -
      (14 + 5 * sine - 4 * cosine)
  ) < 1e-9);

  const auto left =
      inputIndicatorCatBodyPoint(
          {.x = 20, .y = 10},
          false,
          1,
          kPi
      );
  QCOMPARE(left.x, 10.0);
  QCOMPARE(left.y, 10.0);
}

void InputIndicatorGeometryTests::catPursuitRejectsInvalidAndHonorsReducedMotion()
{
  InputIndicatorCatPursuitState valid{
      .position = {.x = 10, .y = 20},
      .initialized = true,
  };
  const auto reduced =
      inputIndicatorCatPursuitAdvance(
          valid,
          {
              .point = {.x = 100, .y = 200},
              .kind = InputIndicatorTargetKind::Caret,
          },
          999,
          8,
          false,
          true
      );
  QVERIFY(reduced);
  QCOMPARE(reduced->state.position.x, 100.0);
  QCOMPARE(reduced->state.position.y, 200.0);
  QCOMPARE(
      reduced->targetKind,
      InputIndicatorTargetKind::Caret
  );
  QCOMPARE(
      reduced->state.motionState,
      InputIndicatorMotionState::Idle
  );
  QVERIFY(reduced->reached);

  const double nan =
      std::numeric_limits<double>::quiet_NaN();
  const double infinity =
      std::numeric_limits<double>::infinity();
  QVERIFY(!inputIndicatorCatPursuitAdvance(
      valid,
      {.point = {.x = nan, .y = 0}},
      10,
      8,
      false,
      false
  ));
  QVERIFY(!inputIndicatorCatPursuitAdvance(
      valid,
      {.point = {.x = 10, .y = 0}},
      -1,
      8,
      false,
      false
  ));
  QVERIFY(!inputIndicatorCatPursuitAdvance(
      valid,
      {.point = {.x = 10, .y = 0}},
      10,
      -1,
      false,
      false
  ));
  QVERIFY(!inputIndicatorCatPursuitAdvance(
      {
          .position = {.x = infinity, .y = 0},
          .initialized = true,
      },
      {.point = {.x = 10, .y = 0}},
      10,
      8,
      false,
      false
  ));
  QVERIFY(!inputIndicatorCatPursuitAdvance(
      {
          .position = {.x = infinity, .y = 0},
          .initialized = true,
      },
      {.point = {.x = 10, .y = 0}},
      10,
      8,
      false,
      true
  ));
}

void InputIndicatorGeometryTests::catPursuitTreatsPointerAndCaretTargetsIdentically()
{
  const InputIndicatorCatPursuitState state{
      .position = {.x = 10, .y = 20},
      .velocity = {.x = 5, .y = 3},
      .headingRadians = 0.3,
      .stoppedMilliseconds = 0,
      .motionState = InputIndicatorMotionState::Walk,
      .initialized = true,
  };
  const auto pointer =
      inputIndicatorCatPursuitAdvance(
          state,
          {
              .point = {.x = 200, .y = 130},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          800,
          8,
          false,
          false
      );
  const auto caret =
      inputIndicatorCatPursuitAdvance(
          state,
          {
              .point = {.x = 200, .y = 130},
              .kind = InputIndicatorTargetKind::Caret,
          },
          800,
          8,
          false,
          false
      );
  QVERIFY(pointer);
  QVERIFY(caret);
  QCOMPARE(pointer->state.position.x,
           caret->state.position.x);
  QCOMPARE(pointer->state.position.y,
           caret->state.position.y);
  QCOMPARE(pointer->state.velocity.x,
           caret->state.velocity.x);
  QCOMPARE(pointer->state.velocity.y,
           caret->state.velocity.y);
  QCOMPARE(pointer->state.headingRadians,
           caret->state.headingRadians);
  QCOMPARE(pointer->state.motionState,
           caret->state.motionState);
  QCOMPARE(pointer->distanceMoved,
           caret->distanceMoved);
  QCOMPARE(
      pointer->targetKind,
      InputIndicatorTargetKind::Pointer
  );
  QCOMPARE(
      caret->targetKind,
      InputIndicatorTargetKind::Caret
  );
}

void InputIndicatorGeometryTests::catPursuitPreservesInitializedStateAcrossRepresentationChanges()
{
  const InputIndicatorCatPursuitState initialized{
      .position = {.x = 123, .y = 456},
      .velocity = {.x = 7, .y = 2},
      .headingRadians = 0.7,
      .stoppedMilliseconds = 15,
      .motionState = InputIndicatorMotionState::Run,
      .initialized = true,
  };
  const auto sourceChange =
      inputIndicatorCatPursuitAdvance(
          initialized,
          {
              .point = {.x = 223, .y = 456},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          0,
          0,
          false,
          false
      );
  QVERIFY(sourceChange);
  QCOMPARE(sourceChange->state.position.x,
           initialized.position.x);
  QCOMPARE(sourceChange->state.position.y,
           initialized.position.y);
  QCOMPARE(sourceChange->state.headingRadians,
           initialized.headingRadians);
  QCOMPARE(sourceChange->distanceMoved, 0.0);
  QVERIFY(sourceChange->state.initialized);

  const auto firstVisible =
      inputIndicatorCatPursuitAdvance(
          initialized,
          {
              .point = {.x = 223, .y = 456},
              .kind = InputIndicatorTargetKind::Pointer,
          },
          0,
          8,
          true,
          false
      );
  QVERIFY(firstVisible);
  QCOMPARE(firstVisible->state.position.x, 223.0);
  QCOMPARE(firstVisible->state.position.y, 456.0);
  QVERIFY(firstVisible->reached);
}

void InputIndicatorGeometryTests::catPursuitPanelTraversesLargeTargetJump()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  MacInputIndicatorPanel panel(
      {},
      [&target] {
        return target;
      }
  );
  const MacInputIndicatorPanelOptions options{
      .source =
          deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  QCOMPARE(style.width, 33.0);
  QCOMPARE(style.height, 31.0);
  QCOMPARE(style.canvasWidth, 49.0);
  QCOMPARE(style.canvasHeight, 49.0);
  QCOMPARE(style.canvasOffsetX, 8.0);
  QCOMPARE(style.canvasOffsetY, 9.0);

  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  target.point.x =
      fixedCursor.x <
              NSMidX(containingScreen)
          ? std::max(
                fixedCursor.x + 700,
                NSMinX(containingScreen) + 700
            )
          : std::min(
                fixedCursor.x - 700,
                NSMaxX(containingScreen) - 700
            );
  target.point.y =
      fixedCursor.y <
              NSMidY(containingScreen)
          ? std::min(
                fixedCursor.y + 500,
                NSMaxY(containingScreen) - 80
            )
          : std::max(
                fixedCursor.y - 500,
                NSMinY(containingScreen) + 80
            );
  QVERIFY(NSPointInRect(
      NSMakePoint(target.point.x, target.point.y),
      containingScreen
  ));

  const std::vector<InputIndicatorRect> screens{{
      .x = containingScreen.origin.x,
      .y = containingScreen.origin.y,
      .width = containingScreen.size.width,
      .height = containingScreen.size.height,
  }};
  const auto expected =
      positionInputIndicator(
          target.point,
          {.width = style.width, .height = style.height},
          screens,
          options.position,
          style.cursorGap,
          style.screenMargin
      );
  QVERIFY(expected);

  const auto visibleOrigin =
      [view, style] {
        const auto origin =
            view.window.frame.origin;
        return InputIndicatorPoint{
            .x = origin.x + style.canvasOffsetX,
            .y = origin.y + style.canvasOffsetY,
        };
      };
  std::vector<InputIndicatorPoint> positions;
  positions.push_back(visibleOrigin());
  const double expectedHeading =
      std::atan2(
          expected->y - positions.front().y,
          expected->x - positions.front().x
      );
  bool reached = false;
  for (int tick = 0; tick < 400; ++tick) {
    QTest::qWait(8);
    const auto result =
        panel.move(options.position);
    QVERIFY(result.visible);
    QVERIFY(!result.reducedMotion);
    QCOMPARE(result.frameIntervalMilliseconds, 8);
    const auto current = visibleOrigin();
    const auto previous = positions.back();
    const double movement =
        std::hypot(
            current.x - previous.x,
            current.y - previous.y
        );
    const double kPanelCoordinateTolerance =
        0.5 * std::sqrt(2.0);
    QVERIFY(
        movement <=
        5.760001 + kPanelCoordinateTolerance
    );
    const double previousDistance =
        std::hypot(
            expected->x - previous.x,
            expected->y - previous.y
        );
    const double currentDistance =
        std::hypot(
            expected->x - current.x,
            expected->y - current.y
        );
    QVERIFY(
        currentDistance <=
        previousDistance + kPanelCoordinateTolerance
    );
    if (tick == 20) {
      const double renderedHeading =
          [[view valueForKey:@"catBodyHeadingRadians"]
              doubleValue];
      QVERIFY(std::isfinite(renderedHeading));
      QVERIFY(std::abs(
          inputIndicatorNormalizedAngle(
              renderedHeading - expectedHeading
          )
      ) < 1.0);
    }
    positions.push_back(current);
    if (currentDistance <=
        kPanelCoordinateTolerance) {
      reached = true;
      break;
    }
  }
  QVERIFY(reached);
  QVERIFY(positions.size() > 20);
  const auto final = positions.back();
  QVERIFY(std::abs(final.x - expected->x) <= 0.5);
  QVERIFY(std::abs(final.y - expected->y) <= 0.5);
}

void InputIndicatorGeometryTests::catPanelUsesCursorVectorForMovingLean()
{
  using Clock = std::chrono::steady_clock;
  using Source = deskflow::input::InputIndicatorSource;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  const MacInputIndicatorPanelOptions options{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
      .position = InputIndicatorPosition::CursorBottomRight,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  const auto style = macInputIndicatorPanelStyle(options.companion);
  const auto visibleOrigin = [view, style] {
    const auto origin = view.window.frame.origin;
    return InputIndicatorPoint{
        .x = origin.x + style.canvasOffsetX,
        .y = origin.y + style.canvasOffsetY,
    };
  };
  const auto previous = visibleOrigin();
  target.point.x += 300;
  now += std::chrono::milliseconds(8);
  QVERIFY(panel.move(options.position).visible);

  const auto current = visibleOrigin();
  const InputIndicatorPoint currentCenter{
      .x = current.x + style.width / 2.0,
      .y = current.y + style.height / 2.0,
  };
  const double cursorHeading = std::atan2(target.point.y - currentCenter.y, target.point.x - currentCenter.x);
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const auto badgeTarget = positionInputIndicator(
      target.point,
      {
          .width = style.width,
          .height = style.height,
      },
      {{.x = containingScreen.origin.x,
        .y = containingScreen.origin.y,
        .width = containingScreen.size.width,
        .height = containingScreen.size.height}},
      options.position, style.cursorGap, style.screenMargin
  );
  QVERIFY(badgeTarget);
  const double badgeHeading = std::atan2(badgeTarget->y - previous.y, badgeTarget->x - previous.x);
  QVERIFY(std::abs(inputIndicatorNormalizedAngle(cursorHeading - badgeHeading)) > 0.05);
  const double expectedHeading =
      inputIndicatorCatCursorLeanHeading(0, currentCenter, target.point, 8, true, false, true);
  const double renderedHeading = [[view valueForKey:@"catBodyHeadingRadians"] doubleValue];
  QVERIFY(std::abs(inputIndicatorNormalizedAngle(renderedHeading - expectedHeading)) < 0.01);
  QVERIFY(
      std::abs(inputIndicatorCompanionVisualLeanRadians(InputIndicatorCompanion::Cat, renderedHeading, true)) <=
      20.0 * M_PI / 180.0 + 1e-9
  );
}

void InputIndicatorGeometryTests::catDefaultFixedModeHonorsPursuitHeadingTurnLimit()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind =
          InputIndicatorTargetKind::Pointer,
  };
  MacInputIndicatorPanel panel(
      {},
      [&target] {
        return target;
      }
  );
  MacInputIndicatorPanelOptions options{
      .source =
          deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QCOMPARE(
      options.position,
      InputIndicatorPosition::CursorBottomRight
  );
  QCOMPARE(options.followSpeedPercent, 100);
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);

  target.point.x += 300;
  target.point.y += 300;
  QTest::qWait(8);
  const auto step =
      panel.move(options.position);
  QVERIFY(step.visible);
  const double actualHeading =
      [[view valueForKey:
            @"catBodyHeadingRadians"]
          doubleValue];
  constexpr double expectedMaximumTurn =
      10.0 * 8.0 / 1000.0;

  const auto motionState =
      static_cast<InputIndicatorMotionState>(
          [[view valueForKey:@"motionState"]
              integerValue]
      );
  const double motionPhase =
      [[view valueForKey:@"motionPhase"]
          doubleValue];
  const auto pose =
      inputIndicatorCatPose(
          motionState,
          motionPhase,
          false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(
          pose.artworkFrame
      );
  const InputIndicatorCatIdleTailFrame tail{
      .motion =
          static_cast<InputIndicatorCatIdleTailMotion>(
              [[view valueForKey:
                    @"catIdleTailMotion"]
                  integerValue]
          ),
      .progress =
          [[view valueForKey:
                @"catIdleTailProgress"]
              doubleValue],
      .active =
          [[view valueForKey:
                @"catIdleTailActive"]
              boolValue],
  };
  const InputIndicatorCatStartleFrame startle{
      .active =
          [[view valueForKey:@"catStartleActive"]
              boolValue],
      .progress =
          [[view valueForKey:@"catStartleProgress"]
              doubleValue],
      .recoilOffsetX =
          [[view valueForKey:
                @"catStartleRecoilOffsetX"]
              doubleValue],
      .horizontalScale =
          [[view valueForKey:
                @"catStartleHorizontalScale"]
              doubleValue],
      .dorsalLift =
          [[view valueForKey:
                @"catStartleDorsalLift"]
              doubleValue],
      .haloScale =
          [[view valueForKey:
                @"catStartleHaloScale"]
              doubleValue],
      .haloAlpha =
          [[view valueForKey:
                @"catStartleHaloAlpha"]
              doubleValue],
  };
  NSBitmapImageRep *expectedBody =
      catBodyBitmap(
          pose,
          artwork,
          tail,
          true,
          2,
          4,
          true,
          startle,
          expectedMaximumTurn,
          true
      );
  NSBitmapImageRep *actualBody =
      catBodyBitmap(
          pose,
          artwork,
          tail,
          true,
          2,
          4,
          true,
          startle,
          actualHeading,
          true
      );
  QVERIFY(expectedBody);
  QVERIFY(actualBody);
  const int bodyChanged =
      bitmapChangedPixels(
          expectedBody, actualBody
      );
  qInfo() << "default-cat-heading-regression"
          << "actual" << actualHeading
          << "allowed" << expectedMaximumTurn
          << "bodyChangedPixels"
          << bodyChanged;
  [expectedBody release];
  [actualBody release];
  QVERIFY(std::abs(
      inputIndicatorNormalizedAngle(
          actualHeading
      )
  ) <= expectedMaximumTurn + 1e-6);
  panel.hide();
}

void InputIndicatorGeometryTests::companionPursuitPanelHonorsFollowSpeed()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const std::vector<InputIndicatorRect> screens{{
      .x = containingScreen.origin.x,
      .y = containingScreen.origin.y,
      .width = containingScreen.size.width,
      .height = containingScreen.size.height,
  }};
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  const struct
  {
    int percent;
    double movementCap;
    int minimumIntermediatePositions;
  } speeds[] = {
      {.percent = 50,
       .movementCap = 2.88,
       .minimumIntermediatePositions = 100},
      {.percent = 100,
       .movementCap = 5.76,
       .minimumIntermediatePositions = 40},
      {.percent = 200,
       .movementCap = 11.52,
       .minimumIntermediatePositions = 10},
  };

  for (const auto companion : companions) {
    const auto style =
        macInputIndicatorPanelStyle(companion);
    for (const auto speed : speeds) {
      InputIndicatorTarget target{
          .point = {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
          .kind =
              InputIndicatorTargetKind::Pointer,
      };
      MacInputIndicatorPanel panel(
          {},
          [&target] {
            return target;
          }
      );
      const MacInputIndicatorPanelOptions options{
          .source =
              deskflow::input::InputIndicatorSource::LatinABC,
          .companion = companion,
          .followSpeedPercent = speed.percent,
      };
      QVERIFY(panel.show(options));
      NSView *view = catPanelView();
      QVERIFY(view);
      const auto visibleOrigin =
          [view, style] {
            const auto origin =
                view.window.frame.origin;
            return InputIndicatorPoint{
                .x =
                    origin.x +
                    style.canvasOffsetX,
                .y =
                    origin.y +
                    style.canvasOffsetY,
            };
          };

      target.point.x =
          fixedCursor.x <
                  NSMidX(containingScreen)
              ? std::max(
                    fixedCursor.x + 700,
                    NSMinX(containingScreen) +
                        700
                )
              : std::min(
                    fixedCursor.x - 700,
                    NSMaxX(containingScreen) -
                        700
                );
      target.point.y =
          fixedCursor.y <
                  NSMidY(containingScreen)
              ? std::min(
                    fixedCursor.y + 500,
                    NSMaxY(containingScreen) -
                        80
                )
              : std::max(
                    fixedCursor.y - 500,
                    NSMinY(containingScreen) +
                        80
                );
      const auto expected =
          positionInputIndicator(
              target.point,
              {
                  .width = style.width,
                  .height = style.height,
              },
              screens,
              options.position,
              style.cursorGap,
              style.screenMargin
          );
      QVERIFY(expected);

      std::vector<InputIndicatorPoint> positions{
          visibleOrigin()
      };
      const double quantizationTolerance =
          std::sqrt(2.0);
      bool reached = false;
      for (int tick = 0;
           tick < 600;
           ++tick) {
        QTest::qWait(8);
        const auto result =
            panel.move(options.position);
        QVERIFY(result.visible);
        QVERIFY(!result.reducedMotion);
        QCOMPARE(
            result.frameIntervalMilliseconds,
            8
        );
        const auto current = visibleOrigin();
        const auto previous = positions.back();
        const double movement =
            std::hypot(
                current.x - previous.x,
                current.y - previous.y
            );
        if (movement >
            speed.movementCap +
                quantizationTolerance) {
          qInfo() << "companion-speed-step"
                  << static_cast<int>(companion)
                  << speed.percent
                  << tick
                  << movement
                  << speed.movementCap;
        }
        QVERIFY(
            movement <=
            speed.movementCap +
                quantizationTolerance
        );
        const double previousDistance =
            std::hypot(
                expected->x - previous.x,
                expected->y - previous.y
            );
        const double currentDistance =
            std::hypot(
                expected->x - current.x,
                expected->y - current.y
            );
        QVERIFY(
            currentDistance <=
            previousDistance +
                quantizationTolerance
        );
        positions.push_back(current);
        if (std::abs(current.x - expected->x) < 1.0 &&
            std::abs(current.y - expected->y) < 1.0) {
          reached = true;
          break;
        }
      }
      QVERIFY(reached);
      QVERIFY(
          static_cast<int>(positions.size()) >
          speed.minimumIntermediatePositions
      );
      const auto final = positions.back();
      QVERIFY(
          std::abs(final.x - expected->x) < 1.0
      );
      QVERIFY(
          std::abs(final.y - expected->y) < 1.0
      );
      panel.hide();
    }
  }
}

void InputIndicatorGeometryTests::companionPursuitPanelSpeedChangePreservesPosition()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);

  for (const auto companion : companions) {
    InputIndicatorTarget target{
        .point = {
            .x = fixedCursor.x,
            .y = fixedCursor.y,
        },
        .kind = InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    const MacInputIndicatorPanelOptions options{
        .source =
            deskflow::input::InputIndicatorSource::LatinABC,
        .companion = companion,
        .followSpeedPercent = 50,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x =
                  origin.x +
                  style.canvasOffsetX,
              .y =
                  origin.y +
                  style.canvasOffsetY,
          };
        };
    target.point.x =
        fixedCursor.x < NSMidX(containingScreen)
            ? std::min(
                  fixedCursor.x + 700,
                  NSMaxX(containingScreen) - 80
              )
            : std::max(
                  fixedCursor.x - 700,
                  NSMinX(containingScreen) + 80
              );
    QTest::qWait(8);
    QVERIFY(panel.move(options.position).visible);
    const auto beforeChange = visibleOrigin();
    panel.setFollowSpeedPercent(200);
    const auto afterChange = visibleOrigin();
    QCOMPARE(afterChange.x, beforeChange.x);
    QCOMPARE(afterChange.y, beforeChange.y);

    QTest::qWait(8);
    QVERIFY(panel.move(options.position).visible);
    const auto afterMove = visibleOrigin();
    const double movement =
        std::hypot(
            afterMove.x - beforeChange.x,
            afterMove.y - beforeChange.y
        );
    QVERIFY(movement > 2.88);
    QVERIFY(
        movement <=
        11.52 + std::sqrt(2.0)
    );
    panel.hide();
  }
}

void InputIndicatorGeometryTests::companionPursuitPanelPreservesPositionOnSourceAndSpaceChange()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    InputIndicatorTarget target{
        .point = {
            .x = fixedCursor.x,
            .y = fixedCursor.y,
        },
        .kind =
            InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto style =
        macInputIndicatorPanelStyle(companion);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x =
                  origin.x +
                  style.canvasOffsetX,
              .y =
                  origin.y +
                  style.canvasOffsetY,
          };
        };

    target.point.x +=
        target.point.x < 1000 ? 500 : -500;
    QTest::qWait(8);
    QVERIFY(panel.move(options.position).visible);
    const auto beforeSource = visibleOrigin();
    options.source = Source::Korean2Set;
    QVERIFY(panel.show(options));
    const auto afterSource = visibleOrigin();
    QVERIFY(std::hypot(
        afterSource.x - beforeSource.x,
        afterSource.y - beforeSource.y
    ) <= 5.760001 + std::sqrt(2.0));

    QTest::qWait(8);
    QVERIFY(panel.move(options.position).visible);
    const auto beforeSpace = visibleOrigin();
    [[NSWorkspace sharedWorkspace].notificationCenter
        postNotificationName:
            NSWorkspaceActiveSpaceDidChangeNotification
                  object:nil];
    QCoreApplication::processEvents();
    QVERIFY(panel.move(options.position).visible);
    const auto afterSpace = visibleOrigin();
    QVERIFY(std::hypot(
        afterSpace.x - beforeSpace.x,
        afterSpace.y - beforeSpace.y
    ) <= 5.760001 + std::sqrt(2.0));
    panel.hide();
  }
}

void InputIndicatorGeometryTests::catPursuitPanelSettlesWithinWholePointOfFractionalTargets()
{
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  NSScreen *screen = NSScreen.screens.firstObject;
  QVERIFY(screen);
  const NSRect screenFrame = screen.frame;
  const std::vector<InputIndicatorRect> screens{{
      .x = screenFrame.origin.x,
      .y = screenFrame.origin.y,
      .width = screenFrame.size.width,
      .height = screenFrame.size.height,
  }};
  const NSPoint start = fixedPanelTestPointer();
  // AppKit gives the panel window a whole point origin, so a target whose
  // exact position has a fractional part can be reproduced only to within
  // a point per axis. These are fractions that failed with a live pointer.
  const std::array<InputIndicatorPoint, 5> fractions{{
      {.x = 0.25, .y = 0.25},
      {.x = 0.5, .y = 0.5},
      {.x = 0.75, .y = 0.75},
      {.x = 0.98, .y = 0.719},
      {.x = 0.3, .y = 0.7},
  }};
  for (const auto &fraction : fractions) {
    InputIndicatorTarget target{
        .point = {
            .x = start.x + fraction.x,
            .y = start.y + fraction.y,
        },
        .kind = InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    const MacInputIndicatorPanelOptions options{
        .source =
            deskflow::input::InputIndicatorSource::LatinABC,
        .companion = InputIndicatorCompanion::Cat,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    const auto visibleOrigin =
        [view, style] {
          const auto origin =
              view.window.frame.origin;
          return InputIndicatorPoint{
              .x = origin.x + style.canvasOffsetX,
              .y = origin.y + style.canvasOffsetY,
          };
        };

    target.point.x -= 300;
    target.point.y -= 200;
    const auto expected =
        positionInputIndicator(
            target.point,
            {.width = style.width, .height = style.height},
            screens,
            options.position,
            style.cursorGap,
            style.screenMargin
        );
    QVERIFY(expected);
    bool settled = false;
    InputIndicatorPoint settledOrigin{};
    for (int tick = 0; tick < 400; ++tick) {
      QTest::qWait(8);
      const auto result =
          panel.move(options.position);
      QVERIFY(result.visible);
      if (result.frameIntervalMilliseconds != 8) {
        settled = true;
        settledOrigin = visibleOrigin();
        break;
      }
    }
    QVERIFY(settled);
    QVERIFY(
        std::abs(settledOrigin.x - expected->x) < 1.0
    );
    QVERIFY(
        std::abs(settledOrigin.y - expected->y) < 1.0
    );
    for (int tick = 0; tick < 5; ++tick) {
      QTest::qWait(8);
      const auto idle =
          panel.move(options.position);
      QVERIFY(idle.frameIntervalMilliseconds != 8);
      const auto current = visibleOrigin();
      QCOMPARE(current.x, settledOrigin.x);
      QCOMPARE(current.y, settledOrigin.y);
    }
  }
}

void InputIndicatorGeometryTests::catPursuitPanelPreservesPositionOnSourceAndSpaceChange()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  MacInputIndicatorPanel panel(
      {},
      [&target] {
        return target;
      }
  );
  MacInputIndicatorPanelOptions options{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  const auto visibleOrigin =
      [view, style] {
        const auto origin =
            view.window.frame.origin;
        return InputIndicatorPoint{
            .x = origin.x + style.canvasOffsetX,
            .y = origin.y + style.canvasOffsetY,
        };
      };

  target.point.x +=
      target.point.x < 1000 ? 500 : -500;
  QTest::qWait(8);
  QVERIFY(panel.move(options.position).visible);
  const auto beforeSource = visibleOrigin();
  options.source = Source::Korean2Set;
  QVERIFY(panel.show(options));
  const auto afterSource = visibleOrigin();
  QVERIFY(std::hypot(
      afterSource.x - beforeSource.x,
      afterSource.y - beforeSource.y
  ) <= 5.760001 + 0.5 * std::sqrt(2.0));

  QTest::qWait(8);
  QVERIFY(panel.move(options.position).visible);
  const auto beforeSpace = visibleOrigin();
  [[NSWorkspace sharedWorkspace].notificationCenter
      postNotificationName:
          NSWorkspaceActiveSpaceDidChangeNotification
                    object:nil];
  QCoreApplication::processEvents();
  QVERIFY(panel.move(options.position).visible);
  const auto afterSpace = visibleOrigin();
  QVERIFY(std::hypot(
      afterSpace.x - beforeSpace.x,
      afterSpace.y - beforeSpace.y
  ) <= 5.760001 + 0.5 * std::sqrt(2.0));
}

void InputIndicatorGeometryTests::catPursuitRotatesSilhouetteButKeepsGlyphUpright()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  const InputIndicatorCatIdleTailFrame restTail;
  const InputIndicatorCatStartleFrame restStartle;
  constexpr double heading =
      M_PI / 4.0;
  constexpr int scale = 2;
  constexpr int paddingPoints = 4;

  NSBitmapImageRep *straightBody =
      catBodyBitmap(
          pose,
          artwork,
          restTail,
          true,
          scale,
          paddingPoints,
          false,
          restStartle,
          0,
          true
      );
  NSBitmapImageRep *diagonalBody =
      catBodyBitmap(
          pose,
          artwork,
          restTail,
          true,
          scale,
          paddingPoints,
          false,
          restStartle,
          heading,
          true
      );
  NSBitmapImageRep *straightGlyph =
      catGlyphBitmap(
          pose,
          InputIndicatorMotionState::Idle,
          true,
          scale,
          paddingPoints,
          Source::LatinABC,
          0,
          true
      );
  NSBitmapImageRep *diagonalGlyph =
      catGlyphBitmap(
          pose,
          InputIndicatorMotionState::Idle,
          true,
          scale,
          paddingPoints,
          Source::LatinABC,
          heading,
          true
      );
  QVERIFY(straightBody);
  QVERIFY(diagonalBody);
  QVERIFY(straightGlyph);
  QVERIFY(diagonalGlyph);
  QVERIFY(bitmapChangedPixels(
      straightBody, diagonalBody
  ) > 0);
  const auto straightGlyphBounds =
      bitmapAlphaBounds(straightGlyph);
  const auto diagonalGlyphBounds =
      bitmapAlphaBounds(diagonalGlyph);
  QVERIFY(straightGlyphBounds.width > 0);
  QVERIFY(diagonalGlyphBounds.width > 0);
  QVERIFY(std::abs(
      straightGlyphBounds.width -
      diagonalGlyphBounds.width
  ) <= 1);
  QVERIFY(std::abs(
      straightGlyphBounds.height -
      diagonalGlyphBounds.height
  ) <= 1);
  QVERIFY(
      bitmapChangedPixels(
          straightGlyph, diagonalGlyph
      ) > 0
  );

  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  const NSInteger panelLeft =
      (paddingPoints + style.canvasOffsetX) * scale;
  const NSInteger panelBottom =
      (paddingPoints + style.canvasOffsetY) * scale;
  const NSInteger visibleRight =
      panelLeft +
      static_cast<NSInteger>(
          std::lround(style.width)
      ) *
          scale;
  const NSInteger visibleTop =
      panelBottom +
      static_cast<NSInteger>(
          std::lround(style.height)
      ) *
          scale;
  QCOMPARE(panelLeft, 24);
  QCOMPARE(panelBottom, 26);
  QCOMPARE(visibleRight - panelLeft, 66);
  QCOMPARE(visibleTop - panelBottom, 62);

  for (NSInteger y = 0;
       y < diagonalBody.pixelsHigh;
       ++y) {
    for (NSInteger x = 0;
         x < diagonalBody.pixelsWide;
         ++x) {
      const double bodyAlpha =
          [diagonalBody colorAtX:x y:y]
              .alphaComponent;
      const double glyphAlpha =
          [diagonalGlyph colorAtX:x y:y]
              .alphaComponent;
      if (glyphAlpha > 0.02) {
        QVERIFY(bodyAlpha > 0.02);
      }
    }
  }
  [straightBody release];
  [diagonalBody release];
  [straightGlyph release];
  [diagonalGlyph release];

  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  MacInputIndicatorPanel panel(
      {},
      [&target] {
        return target;
      }
  );
  const MacInputIndicatorPanelOptions options{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  [view displayIfNeeded];
  NSBitmapImageRep *beforePanel =
      [view bitmapImageRepForCachingDisplayInRect:
                view.bounds];
  QVERIFY(beforePanel);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:beforePanel];
  target.point.x +=
      target.point.x < 1000 ? 300 : -300;
  target.point.y +=
      target.point.y < 700 ? 300 : -300;
  QTest::qWait(100);
  const auto diagonalMove =
      panel.move(options.position);
  QVERIFY(diagonalMove.visible);
  QCOMPARE(
      diagonalMove.frameIntervalMilliseconds,
      8
  );
  [view displayIfNeeded];
  const double renderedHeading =
      [[view valueForKey:@"catBodyHeadingRadians"]
          doubleValue];
  QVERIFY(std::isfinite(renderedHeading));
  QVERIFY(std::abs(renderedHeading) > 0.01);
  NSBitmapImageRep *afterPanel =
      [view bitmapImageRepForCachingDisplayInRect:
                view.bounds];
  QVERIFY(afterPanel);
  [view cacheDisplayInRect:view.bounds
         toBitmapImageRep:afterPanel];
  QVERIFY(bitmapChangedPixels(
      beforePanel, afterPanel
  ) > 0);
}

void InputIndicatorGeometryTests::catPursuitCanvasContainsEightHeadings()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  constexpr int paddingPoints = 4;
  int cases = 0;
  int outsidePixels = 0;
  for (const int scale : {1, 2, 5}) {
    const auto style =
        macInputIndicatorPanelStyle(
            InputIndicatorCompanion::Cat
        );
    const NSInteger canvasLeft =
        paddingPoints * scale;
    const NSInteger canvasBottom =
        paddingPoints * scale;
    const NSInteger canvasRight =
        canvasLeft +
        static_cast<NSInteger>(
            std::lround(style.canvasWidth)
        ) *
            scale;
    const NSInteger canvasTop =
        canvasBottom +
        static_cast<NSInteger>(
            std::lround(style.canvasHeight)
        ) *
            scale;
    for (const auto source : sources) {
      for (const bool facesRight : facings) {
        for (const double heading : headings) {
          const InputIndicatorCatIdleTailFrame tail{
              .motion =
                  InputIndicatorCatIdleTailMotion::QuestionLift,
              .progress = 0.5,
              .active = true,
          };
          const InputIndicatorCatStartleFrame startle{
              .active = true,
              .progress = 160.0 / 300.0,
              .horizontalScale = 1,
              .dorsalLift = 1.8,
          };
          NSBitmapImageRep *body =
              catBodyBitmap(
                  pose,
                  artwork,
                  tail,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  startle,
                  heading,
                  true
              );
          NSBitmapImageRep *glyph =
              catGlyphBitmap(
                  pose,
                  InputIndicatorMotionState::Idle,
                  facesRight,
                  scale,
                  paddingPoints,
                  source,
                  heading,
                  true
              );
          QVERIFY(body);
          QVERIFY(glyph);
          int caseOutsidePixels = 0;
          for (NSInteger y = 0;
               y < body.pixelsHigh;
               ++y) {
            for (NSInteger x = 0;
                 x < body.pixelsWide;
                 ++x) {
              const double bodyAlpha =
                  [body colorAtX:x y:y]
                      .alphaComponent;
              const double glyphAlpha =
                  [glyph colorAtX:x y:y]
                      .alphaComponent;
              if (bodyAlpha > 0.02 &&
                  (x < canvasLeft ||
                   x >= canvasRight ||
                   y < canvasBottom ||
                   y >= canvasTop)) {
                ++caseOutsidePixels;
              }
              if (glyphAlpha > 0.02 &&
                  bodyAlpha <= 0.02) {
                ++caseOutsidePixels;
              }
            }
          }
          outsidePixels += caseOutsidePixels;
          QCOMPARE(caseOutsidePixels, 0);
          [body release];
          [glyph release];
          ++cases;
        }
      }
    }
  }
  qInfo() << "pursuit-canvas-outsidePixels"
          << outsidePixels
          << "cases" << cases;
  QCOMPARE(cases, 96);
  QCOMPARE(outsidePixels, 0);
}

void InputIndicatorGeometryTests::catPursuitCaretTargetFollowsSamePath()
{
  const auto fixedCursor =
      fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point = {
          .x = fixedCursor.x,
          .y = fixedCursor.y,
      },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  MacInputIndicatorPanel panel(
      {},
      [&target] {
        return target;
      }
  );
  const MacInputIndicatorPanelOptions options{
      .source =
          deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  target.kind =
      InputIndicatorTargetKind::Caret;
  target.point.x +=
      target.point.x < 1000 ? 300 : -300;
  QTest::qWait(8);
  const auto caretStep =
      panel.move(options.position);
  QVERIFY(caretStep.visible);
  QCOMPARE(caretStep.frameIntervalMilliseconds, 8);
  QVERIFY(std::isfinite(
      [[catPanelView()
          valueForKey:@"catBodyHeadingRadians"]
          doubleValue]
  ));

  target.kind =
      InputIndicatorTargetKind::Pointer;
  target.point = {
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  QTest::qWait(8);
  const auto pointerStep =
      panel.move(options.position);
  QVERIFY(pointerStep.visible);
  QCOMPARE(pointerStep.frameIntervalMilliseconds, 8);
}

void InputIndicatorGeometryTests::catStartleFurReachesTwoPointFourWithoutChangingTiming()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto recoil =
      inputIndicatorCatSourceStartleAdvance(
          state, 70, false
      );
  const auto peak =
      inputIndicatorCatSourceStartleAdvance(
          state, 160, false
      );
  const auto ended =
      inputIndicatorCatSourceStartleAdvance(
          state, 300, false
      );

  QCOMPARE(recoil.frame.dorsalLift, 0.0);
  QVERIFY(std::abs(
      peak.frame.dorsalLift - 2.4
  ) < 1e-9);
  QVERIFY(!ended.frame.active);
  QCOMPARE(ended.frame.dorsalLift, 0.0);

  const InputIndicatorPoint dorsal{
      .x = 15.5,
      .y = 12.5,
  };
  const auto peakPoint =
      inputIndicatorCatStartlePoint(
          dorsal, peak.frame, true
      );
  QVERIFY(std::abs(
      peakPoint.y - dorsal.y - 2.4
  ) < 1e-9);
}

void InputIndicatorGeometryTests::catStartleGlowUsesOneBoundedEnvelope()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto start =
      inputIndicatorCatSourceStartleAdvance(
          state, 0, false
      );
  const auto peak =
      inputIndicatorCatSourceStartleAdvance(
          state, 150, false
      );
  const auto ended =
      inputIndicatorCatSourceStartleAdvance(
          state, 300, false
      );
  QCOMPARE(start.frame.haloScale, 1.0);
  QCOMPARE(start.frame.haloAlpha, 0.0);
  QVERIFY(std::abs(
      peak.frame.haloScale - 1.12
  ) < 1e-9);
  QVERIFY(std::abs(
      peak.frame.haloAlpha - 0.16
  ) < 1e-9);
  QCOMPARE(ended.frame.haloScale, 1.0);
  QCOMPARE(ended.frame.haloAlpha, 0.0);

  for (double age = 0; age <= 300; age += 1) {
    const auto step =
        inputIndicatorCatSourceStartleAdvance(
            state, age, false
        );
    QVERIFY(std::isfinite(step.frame.haloScale));
    QVERIFY(std::isfinite(step.frame.haloAlpha));
    QVERIFY(step.frame.haloScale >= 1.0);
    QVERIFY(step.frame.haloScale <= 1.12);
    QVERIFY(step.frame.haloAlpha >= 0.0);
    QVERIFY(step.frame.haloAlpha <= 0.16);
  }
}

void InputIndicatorGeometryTests::catStartleLatestSourceSelectsGlowColor()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  state =
      inputIndicatorCatSourceStartleTrigger(
          state,
          Source::Korean2Set,
          Source::LatinABC,
          20,
          false
      );
  const auto step =
      inputIndicatorCatSourceStartleAdvance(
          state, 50, false
      );
  const auto colored =
      inputIndicatorCatSourceStartleAdvance(
          step.state, 100, false
      );
  QCOMPARE(
      step.state.latestSource,
      Source::LatinABC
  );
  const auto selected =
      macInputIndicatorGlyphColor(
          step.state.latestSource,
          InputIndicatorTone::Automatic
      );
  const auto latin =
      macInputIndicatorGlyphColor(
          Source::LatinABC,
          InputIndicatorTone::Automatic
      );
  const auto korean =
      macInputIndicatorGlyphColor(
          Source::Korean2Set,
          InputIndicatorTone::Automatic
      );
  QCOMPARE(selected.red, latin.red);
  QCOMPARE(selected.green, latin.green);
  QCOMPARE(selected.blue, latin.blue);
  QVERIFY(selected.blue > selected.red);
  QVERIFY(korean.red > korean.blue);
  QVERIFY(colored.frame.haloAlpha > 0.0);
}

void InputIndicatorGeometryTests::catStartleFurAndGlowRespectReducedMotion()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto reduced =
      inputIndicatorCatSourceStartleAdvance(
          state, 160, true
      );
  QVERIFY(!reduced.frame.active);
  QCOMPARE(reduced.frame.dorsalLift, 0.0);
  QCOMPARE(reduced.frame.haloScale, 1.0);
  QCOMPARE(reduced.frame.haloAlpha, 0.0);
  QVERIFY(!reduced.state.active);
  QVERIFY(!reduced.state.pending);
}

void InputIndicatorGeometryTests::catStartleFurIsVisiblyStrongerThanOldPeak()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto peak =
      inputIndicatorCatSourceStartleAdvance(
          state, 160, false
      );
  auto oldPeak = peak.frame;
  oldPeak.dorsalLift = 1.8;
  const InputIndicatorCatIdleTailFrame restTail;

  for (const int scale : {1, 2, 5}) {
    NSBitmapImageRep *baseline =
        catBodyBitmap(
            pose,
            artwork,
            restTail,
            true,
            scale,
            4,
            false,
            {},
            0,
            true
        );
    NSBitmapImageRep *oldFur =
        catBodyBitmap(
            pose,
            artwork,
            restTail,
            true,
            scale,
            4,
            false,
            oldPeak,
            0,
            true
        );
    NSBitmapImageRep *newFur =
        catBodyBitmap(
            pose,
            artwork,
            restTail,
            true,
            scale,
            4,
            false,
            peak.frame,
            0,
            true
        );
    QVERIFY(baseline);
    QVERIFY(oldFur);
    QVERIFY(newFur);
    const int oldChanged =
        bitmapChangedPixels(baseline, oldFur);
    const int newChanged =
        bitmapChangedPixels(baseline, newFur);
    const int additional =
        bitmapChangedPixels(oldFur, newFur);
    qInfo() << "cat-fur-pixels"
            << "scale" << scale
            << "old" << oldChanged
            << "new" << newChanged
            << "additional" << additional;
    QVERIFY(oldChanged > 0);
    QVERIFY(newChanged > oldChanged);
    QVERIFY(additional > 0);
    [baseline release];
    [oldFur release];
    [newFur release];
  }
}

void InputIndicatorGeometryTests::catStartleGlowIsSingleColoredAndBehindBody()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto fixedCursor =
      fixedPanelTestPointer();
  const InputIndicatorPoint fixedPointer{
      .x = fixedCursor.x,
      .y = fixedCursor.y,
  };
  const struct
  {
    Source from;
    Source to;
    bool redDominant;
  } transitions[] = {
      {Source::LatinABC, Source::Korean2Set, true},
      {Source::Korean2Set, Source::LatinABC, false},
  };

  for (const auto transition : transitions) {
    InputIndicatorTarget target{
        .point = fixedPointer,
        .kind = InputIndicatorTargetKind::Pointer,
    };
    MacInputIndicatorPanel panel(
        {},
        [&target] {
          return target;
        }
    );
    MacInputIndicatorPanelOptions options{
        .source = transition.from,
        .companion = InputIndicatorCompanion::Cat,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    options.source = transition.to;
    QVERIFY(panel.show(options));
    QVERIFY([view respondsToSelector:
                     NSSelectorFromString(
                         @"catStartleHaloScale"
                     )]);
    QVERIFY([view respondsToSelector:
                     NSSelectorFromString(
                         @"catStartleHaloAlpha"
                     )]);

    const auto countHaloPixels =
      [&](double waitMilliseconds)
          -> std::tuple<int, int, double, double> {
          QTest::qWait(
              static_cast<int>(waitMilliseconds)
          );
          const auto result =
              panel.move(options.position);
          if (!result.visible) {
            return {-1, -1, 0.0, 0.0};
          }
          [view displayIfNeeded];
          const InputIndicatorCatStartleFrame frame{
              .active =
                  [[view valueForKey:@"catStartleActive"]
                      boolValue],
              .progress =
                  [[view valueForKey:@"catStartleProgress"]
                      doubleValue],
              .recoilOffsetX =
                  [[view valueForKey:@"catStartleRecoilOffsetX"]
                      doubleValue],
              .horizontalScale =
                  [[view valueForKey:@"catStartleHorizontalScale"]
                      doubleValue],
              .dorsalLift =
                  [[view valueForKey:@"catStartleDorsalLift"]
                      doubleValue],
              .haloScale =
                  [[view valueForKey:@"catStartleHaloScale"]
                      doubleValue],
              .haloAlpha =
                  [[view valueForKey:@"catStartleHaloAlpha"]
                      doubleValue],
          };
          const InputIndicatorCatIdleTailFrame tail{
              .motion = static_cast<
                  InputIndicatorCatIdleTailMotion>(
                  [[view valueForKey:@"catIdleTailMotion"]
                      integerValue]
              ),
              .progress =
                  [[view valueForKey:@"catIdleTailProgress"]
                      doubleValue],
              .active =
                  [[view valueForKey:@"catIdleTailActive"]
                      boolValue],
          };
          const bool facesRight =
              [[view valueForKey:@"facesRight"]
                  boolValue];
          const double facingScale =
              [[view valueForKey:@"facingScaleX"]
                  doubleValue];
          const double heading =
              [[view valueForKey:@"catBodyHeadingRadians"]
                  doubleValue];
          const auto pose =
              inputIndicatorCatPose(
                  InputIndicatorMotionState::Idle,
                  0,
                  false
              );
          const auto artwork =
              macInputIndicatorCatArtwork(
                  pose.artworkFrame
              );
          constexpr int scale = 2;
          NSBitmapImageRep *body =
              catBodyBitmap(
                  pose,
                  artwork,
                  tail,
                  facesRight,
                  scale,
                  0,
                  true,
                  frame,
                  heading,
                  true,
                  facingScale
              );
          NSBitmapImageRep *actual =
              [view bitmapImageRepForCachingDisplayInRect:
                        view.bounds];
          if (!body || !actual) {
            if (body) {
              [body release];
            }
            return {-1, -1, 0.0, 0.0};
          }
          [view cacheDisplayInRect:view.bounds
                 toBitmapImageRep:actual];
          int pixels = 0;
          int colorMatches = 0;
          double correctColorExcess = 0;
          double wrongColorExcess = 0;
          for (NSInteger y = 0;
               y < actual.pixelsHigh;
               ++y) {
            for (NSInteger x = 0;
                 x < actual.pixelsWide;
                 ++x) {
              const NSColor *color =
                  [actual colorAtX:x y:y];
              const double actualAlpha =
                  color.alphaComponent;
              const double bodyAlpha =
                  [body colorAtX:x y:y]
                      .alphaComponent;
              if (actualAlpha <= 0.04 ||
                  bodyAlpha > 0.50 ||
                  actualAlpha <=
                      bodyAlpha + 0.01) {
                continue;
              }
              if (std::abs(
                      color.redComponent -
                      color.blueComponent
                  ) <= 0.02) {
                continue;
              }
              ++pixels;
              const double channelExcess =
                  transition.redDominant
                      ? color.redComponent -
                            color.blueComponent
                      : color.blueComponent -
                            color.redComponent;
              correctColorExcess +=
                  std::max(channelExcess, 0.0);
              wrongColorExcess +=
                  std::max(-channelExcess, 0.0);
              if ((transition.redDominant &&
                   color.redComponent >
                       color.blueComponent) ||
                  (!transition.redDominant &&
                   color.blueComponent >
                       color.redComponent)) {
                ++colorMatches;
              }
            }
          }
          [body release];
          return {
              pixels,
              colorMatches,
              correctColorExcess,
              wrongColorExcess
          };
        };

    const auto atStart =
        countHaloPixels(0);
    QVERIFY(std::get<0>(atStart) >= 0);
    const auto atPeak =
        countHaloPixels(160);
    qInfo()
        << "cat-startle-glow"
        << std::get<0>(atPeak)
        << std::get<1>(atPeak)
        << std::get<2>(atPeak)
        << std::get<3>(atPeak)
        << (transition.redDominant ? "red" : "blue");
    QVERIFY(std::get<0>(atPeak) >= 0);
    QVERIFY(std::get<0>(atPeak) > 0);
    QVERIFY(
        std::get<2>(atPeak) >
            std::get<3>(atPeak)
    );
    QVERIFY(
        [[view valueForKey:@"catStartleHaloScale"]
            doubleValue] <= 1.12
    );
    QVERIFY(
        [[view valueForKey:@"catStartleHaloAlpha"]
            doubleValue] <= 0.16
    );
    const auto atEnd =
        countHaloPixels(160);
    qInfo()
        << "cat-startle-glow-end"
        << std::get<0>(atEnd)
        << std::get<1>(atEnd)
        << std::get<2>(atEnd)
        << std::get<3>(atEnd);
    QVERIFY(std::get<0>(atEnd) >= 0);
    QVERIFY(
        std::get<2>(atPeak) >
            std::get<2>(atEnd)
    );
    panel.hide();
  }
}

void InputIndicatorGeometryTests::catStartleFurAndGlowStayInsideRotatingCanvas()
{
  using Source =
      deskflow::input::InputIndicatorSource;
  const auto pose =
      inputIndicatorCatPose(
          InputIndicatorMotionState::Idle, 0, false
      );
  const auto artwork =
      macInputIndicatorCatArtwork(pose.artworkFrame);
  const InputIndicatorCatIdleTailFrame tail{
      .motion =
          InputIndicatorCatIdleTailMotion::QuestionLift,
      .progress = 0.5,
      .active = true,
  };
  const auto state =
      inputIndicatorCatSourceStartleTrigger(
          {},
          Source::LatinABC,
          Source::Korean2Set,
          0,
          false
      );
  const auto peak =
      inputIndicatorCatSourceStartleAdvance(
          state, 160, false
      );
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0,
      M_PI / 4,
      M_PI / 2,
      3 * M_PI / 4,
      M_PI,
      5 * M_PI / 4,
      3 * M_PI / 2,
      7 * M_PI / 4,
  };
  constexpr int paddingPoints = 4;
  const auto style =
      macInputIndicatorPanelStyle(
          InputIndicatorCompanion::Cat
      );
  int cases = 0;
  int outsidePixels = 0;
  int paintOutsidePixels = 0;
  int glyphOutsidePixels = 0;
  int haloOnlyPixels = 0;
  int haloCorePixels = 0;
  int haloColorPixels = 0;
  double haloMinimumAlpha = 1;
  double haloMaximumAlpha = 0;

  QVERIFY(std::abs(
      peak.frame.dorsalLift - 2.4
  ) < 1e-9);
  QVERIFY(peak.frame.haloScale > 1.0);
  QVERIFY(peak.frame.haloScale <= 1.12);
  QVERIFY(peak.frame.haloAlpha > 0.0);
  QVERIFY(peak.frame.haloAlpha <= 0.16);

  for (const int scale : {1, 2, 5}) {
    const NSInteger canvasLeft =
        paddingPoints * scale;
    const NSInteger canvasBottom =
        paddingPoints * scale;
    const NSInteger canvasRight =
        canvasLeft +
        static_cast<NSInteger>(
            std::lround(style.canvasWidth)
        ) *
            scale;
    const NSInteger canvasTop =
        canvasBottom +
        static_cast<NSInteger>(
            std::lround(style.canvasHeight)
        ) *
            scale;

    for (const auto source : sources) {
      const auto sourceColor =
          macInputIndicatorGlyphColor(
              source,
              InputIndicatorTone::Automatic
          );
      const double sourceColorSum =
          sourceColor.red +
          sourceColor.green +
          sourceColor.blue;
      for (const bool facesRight : facings) {
        for (const double heading : headings) {
          NSBitmapImageRep *body =
              catBodyBitmap(
                  pose,
                  artwork,
                  tail,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  peak.frame,
                  heading,
                  true,
                  1,
                  false,
                  source
              );
          NSBitmapImageRep *paint =
              catBodyBitmap(
                  pose,
                  artwork,
                  tail,
                  facesRight,
                  scale,
                  paddingPoints,
                  true,
                  peak.frame,
                  heading,
                  true,
                  1,
                  true,
                  source
              );
          NSBitmapImageRep *glyph =
              catGlyphBitmap(
                  pose,
                  InputIndicatorMotionState::Idle,
                  facesRight,
                  scale,
                  paddingPoints,
                  source,
                  heading,
                  true
              );
          QVERIFY(body);
          QVERIFY(paint);
          QVERIFY(glyph);
          int caseOutsidePixels = 0;
          int caseHaloOnlyPixels = 0;

          for (NSInteger y = 0;
               y < paint.pixelsHigh;
               ++y) {
            for (NSInteger x = 0;
                 x < paint.pixelsWide;
                 ++x) {
              const NSColor *color =
                  [paint colorAtX:x y:y];
              const double paintAlpha =
                  color.alphaComponent;
              const double bodyAlpha =
                  [body colorAtX:x y:y]
                      .alphaComponent;
              const double glyphAlpha =
                  [glyph colorAtX:x y:y]
                      .alphaComponent;
              if (paintAlpha > 0.02 &&
                  (x < canvasLeft ||
                   x >= canvasRight ||
                   y < canvasBottom ||
                   y >= canvasTop)) {
                ++caseOutsidePixels;
                ++paintOutsidePixels;
              }
              if (glyphAlpha > 0.02 &&
                  bodyAlpha <= 0.02) {
                ++caseOutsidePixels;
                ++glyphOutsidePixels;
              }
              if (paintAlpha <= 0.02 ||
                  bodyAlpha > 0) {
                continue;
              }
              ++caseHaloOnlyPixels;
              ++haloOnlyPixels;
              haloMinimumAlpha =
                  std::min(
                      haloMinimumAlpha,
                      paintAlpha
                  );
              haloMaximumAlpha =
                  std::max(
                      haloMaximumAlpha,
                      paintAlpha
                  );
              const double paintColorSum =
                  color.redComponent +
                  color.greenComponent +
                  color.blueComponent;
              if (paintAlpha <= 0.12) {
                continue;
              }
              ++haloCorePixels;
              if (paintColorSum > 0 &&
                  std::abs(
                      color.redComponent /
                          paintColorSum -
                      sourceColor.red /
                          sourceColorSum
                  ) <= kHaloHueRatioTolerance &&
                  std::abs(
                      color.greenComponent /
                          paintColorSum -
                      sourceColor.green /
                          sourceColorSum
                  ) <= kHaloHueRatioTolerance &&
                  std::abs(
                      color.blueComponent /
                          paintColorSum -
                      sourceColor.blue /
                          sourceColorSum
                  ) <= kHaloHueRatioTolerance) {
                ++haloColorPixels;
              }
            }
          }
          outsidePixels += caseOutsidePixels;
          QCOMPARE(caseOutsidePixels, 0);
          QVERIFY(caseHaloOnlyPixels > 0);
          [body release];
          [paint release];
          [glyph release];
          ++cases;
        }
      }
    }
  }

  qInfo() << "startle-rotating-canvas"
          << "outsidePixels" << outsidePixels
          << "paintOutside" << paintOutsidePixels
          << "glyphOutside" << glyphOutsidePixels
          << "haloOnlyPixels" << haloOnlyPixels
          << "haloCorePixels" << haloCorePixels
          << "haloColorPixels" << haloColorPixels
          << "haloFrameAlpha"
          << peak.frame.haloAlpha
          << "haloEdgeAlphaRange"
          << haloMinimumAlpha
          << haloMaximumAlpha
          << "cases" << cases;
  QCOMPARE(cases, 96);
  QCOMPARE(paintOutsidePixels, 0);
  QCOMPARE(glyphOutsidePixels, 0);
  QCOMPARE(outsidePixels, 0);
  QVERIFY(haloCorePixels > 0);
  QCOMPARE(haloColorPixels, haloCorePixels);
  QVERIFY(haloMinimumAlpha < 0.05);
  const double maximumCompositedAlpha =
      1 - std::pow(
          1 - peak.frame.haloAlpha, 2
      );
  QVERIFY(
      haloMaximumAlpha <=
      maximumCompositedAlpha + 0.002
  );
}

void InputIndicatorGeometryTests::catPanelLifecycleKeepsSingleTransparentBacking()
{
  using Source = deskflow::input::InputIndicatorSource;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  int invalidations = 0;
  auto panelOwner =
      std::make_unique<MacInputIndicatorPanel>([&invalidations] { ++invalidations; }, [&target] { return target; });
  auto &panel = *panelOwner;
  QCOMPARE(catPanelCount(), 1);
  const MacInputIndicatorPanelOptions latin{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  MacInputIndicatorPanelOptions korean = latin;
  korean.source = Source::Korean2Set;

  QVERIFY(panel.show(latin));
  NSView *const view = catPanelView();
  QVERIFY(view);
  NSWindow *const window = view.window;
  QVERIFY(window);
  QCOMPARE(catPanelCount(), 1);

  panel.hide();
  QVERIFY(!window.visible);
  QCOMPARE(catPanelCount(), 1);
  QVERIFY(panel.show(latin));
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(catPanelView(), view);
  QCOMPARE(view.window, window);

  QVERIFY(panel.show(korean));
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(catPanelView(), view);
  QCOMPARE(view.window, window);
  QTest::qWait(340);
  QVERIFY(panel.move(korean.position).visible);

  const int invalidationsBeforeSpaceChange = invalidations;
  [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification
                                                                    object:nil];
  QTest::qWait(25);
  QVERIFY(invalidations > invalidationsBeforeSpaceChange);
  QVERIFY(panel.move(korean.position).visible);
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(catPanelView(), view);
  QCOMPARE(view.window, window);

  [view displayIfNeeded];
  NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  QVERIFY(bitmap);
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  const double backingScale = static_cast<double>(bitmap.pixelsWide) / view.bounds.size.width;
  const auto alphaBounds = bitmapAlphaBounds(bitmap);
  const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
  QVERIFY(alphaBounds.width > 0);
  QVERIFY(alphaBounds.x / backingScale >= style.canvasOffsetX - 1.0);
  QVERIFY(alphaBounds.y / backingScale >= style.canvasOffsetY - 1.0);
  QVERIFY((alphaBounds.x + alphaBounds.width) / backingScale <= style.canvasOffsetX + style.width + 1.0);
  QVERIFY((alphaBounds.y + alphaBounds.height) / backingScale <= style.canvasOffsetY + style.height + 1.0);
  [bitmap release];
  panelOwner.reset();
  QCOMPARE(catPanelCount(), 0);
}

void InputIndicatorGeometryTests::companionPanelShowOverFullScreenControlsCollectionBehavior()
{
  using Source = deskflow::input::InputIndicatorSource;
  const auto fixedCursor = fixedPanelTestPointer();
  NSWindowCollectionBehavior enabledBehavior = NSWindowCollectionBehaviorStationary |
                                               NSWindowCollectionBehaviorCanJoinAllSpaces |
                                               NSWindowCollectionBehaviorFullScreenAuxiliary;
  if (@available(macOS 13.0, *)) {
    enabledBehavior |= NSWindowCollectionBehaviorCanJoinAllApplications;
  }
  const NSWindowCollectionBehavior disabledBehavior = NSWindowCollectionBehaviorTransient;
  QVERIFY(!(enabledBehavior & NSWindowCollectionBehaviorTransient));
  QVERIFY(enabledBehavior & NSWindowCollectionBehaviorStationary);
  QVERIFY(!(enabledBehavior & NSWindowCollectionBehaviorManaged));
  if (@available(macOS 13.0, *)) {
    QVERIFY(!(enabledBehavior & NSWindowCollectionBehaviorAuxiliary));
  }
  NSApplication *const application =
      [NSApplication sharedApplication];
  const auto originalActivationPolicy =
      application.activationPolicy;
  const auto restoreActivationPolicy =
      qScopeGuard([application, originalActivationPolicy] {
        [application setActivationPolicy:originalActivationPolicy];
      });
  QVERIFY([application setActivationPolicy:NSApplicationActivationPolicyAccessory]);
  const InputIndicatorCompanion companions[] = {
      InputIndicatorCompanion::Cat,
      InputIndicatorCompanion::Dog,
      InputIndicatorCompanion::Turtle,
  };
  for (const auto companion : companions) {
    InputIndicatorTarget target{
        .point =
            {
                .x = fixedCursor.x,
                .y = fixedCursor.y,
            },
        .kind = InputIndicatorTargetKind::Pointer,
    };
    int invalidations = 0;
    MacInputIndicatorPanel panel(
        [&invalidations] { ++invalidations; },
        [&target] { return target; }
    );
    MacInputIndicatorPanelOptions options{
        .source = Source::LatinABC,
        .companion = companion,
        .showOverFullScreen = true,
    };
    QVERIFY(panel.show(options));
    NSView *view = catPanelView();
    QVERIFY(view);
    NSWindow *window = view.window;
    QVERIFY(window);
    QVERIFY(!window.canHide);
    QCOMPARE(window.collectionBehavior, enabledBehavior);
    QCOMPARE(catPanelCount(), 1);

    const int invalidationsBeforeDisable = invalidations;
    panel.setShowOverFullScreen(false);
    QCOMPARE(invalidations, invalidationsBeforeDisable + 1);
    QCOMPARE(window.collectionBehavior, disabledBehavior);
    QTRY_VERIFY_WITH_TIMEOUT(window.visible, 1000);
    QCOMPARE(catPanelView(), view);
    QCOMPARE(view.window, window);
    QCOMPARE(catPanelCount(), 1);

    options.source = Source::Korean2Set;
    options.showOverFullScreen = false;
    QVERIFY(panel.show(options));
    QCOMPARE(window.collectionBehavior, disabledBehavior);
    [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification
                                                                      object:nil];
    QTest::qWait(25);
    QVERIFY(panel.move(options.position).visible);
    QCOMPARE(window.collectionBehavior, disabledBehavior);
    QCOMPARE(catPanelView(), view);
    QCOMPARE(view.window, window);
    QCOMPARE(catPanelCount(), 1);

    const int invalidationsBeforeEnable = invalidations;
    panel.setShowOverFullScreen(true);
    QCOMPARE(invalidations, invalidationsBeforeEnable + 1);
    QCOMPARE(window.collectionBehavior, enabledBehavior);
    QVERIFY(panel.move(options.position).visible);
    QVERIFY(window.visible);
    panel.reattach();
    QTRY_VERIFY_WITH_TIMEOUT(window.visible, 1000);
    QCOMPARE(catPanelView(), view);
    QCOMPARE(view.window, window);
    QCOMPARE(catPanelCount(), 1);

    panel.reattach();
    panel.hide();
    QTest::qWait(25);
    QVERIFY(!window.visible);
    QCOMPARE(view.window, window);
    QCOMPARE(catPanelCount(), 1);
  }
}

void InputIndicatorGeometryTests::applicationPolicyStaysAccessoryWhileMainWindowShows()
{
  QVERIFY(isolateMainWindowPolicyTestState());
  const auto indicatorEnabled =
      Settings::value(Settings::Gui::InputIndicatorEnabled);
  const auto showOverFullScreen =
      Settings::value(Settings::Gui::InputIndicatorShowOverFullScreen);
  const auto tlsEnabled =
      Settings::value(Settings::Security::TlsEnabled);
  const auto restoreSettings = qScopeGuard([&] {
    Settings::setValue(Settings::Gui::InputIndicatorEnabled, indicatorEnabled);
    Settings::setValue(
        Settings::Gui::InputIndicatorShowOverFullScreen,
        showOverFullScreen
    );
    Settings::setValue(Settings::Security::TlsEnabled, tlsEnabled);
  });
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, true);
  Settings::setValue(Settings::Security::TlsEnabled, false);

  NSApplication *const application =
      [NSApplication sharedApplication];
  const auto originalActivationPolicy =
      application.activationPolicy;
  const bool originallyHidden = static_cast<bool>(application.hidden);
  const bool originallyActive = static_cast<bool>(application.active);
  const auto restoreApplication = qScopeGuard([&] {
    [application setActivationPolicy:originalActivationPolicy];
    if (originallyHidden) {
      [application hide:nil];
    } else {
      [application unhideWithoutActivation];
    }
    if (originallyActive) {
      [application activateIgnoringOtherApps:YES];
    } else {
      [application deactivate];
    }
  });
  QVERIFY([application setActivationPolicy:NSApplicationActivationPolicyRegular]);

  MainWindow window;
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyAccessory
  );

  QVERIFY([application setActivationPolicy:NSApplicationActivationPolicyRegular]);
  MainWindowTestAccess::showAndActivate(window);
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyAccessory
  );
  QVERIFY(window.isVisible());

  Settings::setValue(
      Settings::Gui::InputIndicatorShowOverFullScreen, false
  );
  QCoreApplication::processEvents();
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyRegular
  );

  Settings::setValue(
      Settings::Gui::InputIndicatorShowOverFullScreen, true
  );
  QCoreApplication::processEvents();
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyAccessory
  );

  Settings::setValue(
      Settings::Gui::InputIndicatorEnabled, false
  );
  QCoreApplication::processEvents();
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyRegular
  );

  Settings::setValue(
      Settings::Gui::InputIndicatorEnabled, true
  );
  QCoreApplication::processEvents();
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyAccessory
  );
}

void InputIndicatorGeometryTests::applicationPolicyHideUsesOverlayUnhideBranch()
{
  QVERIFY(isolateMainWindowPolicyTestState());
  const auto indicatorEnabled =
      Settings::value(Settings::Gui::InputIndicatorEnabled);
  const auto showOverFullScreen =
      Settings::value(Settings::Gui::InputIndicatorShowOverFullScreen);
  const auto tlsEnabled =
      Settings::value(Settings::Security::TlsEnabled);
  const auto restoreSettings = qScopeGuard([&] {
    Settings::setValue(Settings::Gui::InputIndicatorEnabled, indicatorEnabled);
    Settings::setValue(
        Settings::Gui::InputIndicatorShowOverFullScreen,
        showOverFullScreen
    );
    Settings::setValue(Settings::Security::TlsEnabled, tlsEnabled);
  });
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, true);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, true);
  Settings::setValue(Settings::Security::TlsEnabled, false);

  NSApplication *const application =
      [NSApplication sharedApplication];
  const auto originalActivationPolicy =
      application.activationPolicy;
  const bool originallyHidden = static_cast<bool>(application.hidden);
  const bool originallyActive = static_cast<bool>(application.active);
  const auto restoreApplication = qScopeGuard([&] {
    [application setActivationPolicy:originalActivationPolicy];
    if (originallyHidden) {
      [application hide:nil];
    } else {
      [application unhideWithoutActivation];
    }
    if (originallyActive) {
      [application activateIgnoringOtherApps:YES];
    } else {
      [application deactivate];
    }
  });

  MainWindow window;
  MainWindowTestAccess::showAndActivate(window);
  {
    NativeApplicationHideSpy hideSpy;
    MainWindowTestAccess::hide(window);
    QCOMPARE(sNativeHideCalls, 0);
    QCOMPARE(sNativeUnhideWithoutActivationCalls, 1);
    QCOMPARE(sNativeDeactivateCalls, 1);
  }
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyAccessory
  );
  QVERIFY(!window.isVisible());

  Settings::setValue(
      Settings::Gui::InputIndicatorShowOverFullScreen, false
  );
  QCoreApplication::processEvents();
  {
    NativeApplicationHideSpy hideSpy;
    MainWindowTestAccess::hide(window);
    QCOMPARE(sNativeHideCalls, 1);
    QCOMPARE(sNativeUnhideWithoutActivationCalls, 0);
    QCOMPARE(sNativeDeactivateCalls, 0);
  }
  QCOMPARE(
      application.activationPolicy,
      NSApplicationActivationPolicyRegular
  );
}

void InputIndicatorGeometryTests::applicationPolicyHidesTheDockOnlyWhileTheMainWindowIsClosed()
{
  QVERIFY(isolateMainWindowPolicyTestState());
  const auto indicatorEnabled = Settings::value(Settings::Gui::InputIndicatorEnabled);
  const auto showOverFullScreen = Settings::value(Settings::Gui::InputIndicatorShowOverFullScreen);
  const auto hideDockWhenClosed = Settings::value(Settings::Gui::HideDockWhenClosed);
  const auto autoHide = Settings::value(Settings::Gui::Autohide);
  const auto closeToTray = Settings::value(Settings::Gui::CloseToTray);
  const auto closeReminder = Settings::value(Settings::Gui::CloseReminder);
  const auto tlsEnabled = Settings::value(Settings::Security::TlsEnabled);
  const auto restoreSettings = qScopeGuard([&] {
    Settings::setValue(Settings::Gui::InputIndicatorEnabled, indicatorEnabled);
    Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, showOverFullScreen);
    Settings::setValue(Settings::Gui::HideDockWhenClosed, hideDockWhenClosed);
    Settings::setValue(Settings::Gui::Autohide, autoHide);
    Settings::setValue(Settings::Gui::CloseToTray, closeToTray);
    Settings::setValue(Settings::Gui::CloseReminder, closeReminder);
    Settings::setValue(Settings::Security::TlsEnabled, tlsEnabled);
  });
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, false);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, false);
  Settings::setValue(Settings::Gui::HideDockWhenClosed, true);
  Settings::setValue(Settings::Gui::Autohide, false);
  Settings::setValue(Settings::Gui::CloseToTray, true);
  Settings::setValue(Settings::Gui::CloseReminder, false);
  Settings::setValue(Settings::Security::TlsEnabled, false);

  NSApplication *const application = [NSApplication sharedApplication];
  const auto originalActivationPolicy = application.activationPolicy;
  const bool originallyHidden = static_cast<bool>(application.hidden);
  const bool originallyActive = static_cast<bool>(application.active);
  const auto restoreApplication = qScopeGuard([&] {
    [application setActivationPolicy:originalActivationPolicy];
    if (originallyHidden) {
      [application hide:nil];
    } else {
      [application unhideWithoutActivation];
    }
    if (originallyActive)
      [application activateIgnoringOtherApps:YES];
    else
      [application deactivate];
  });
  QVERIFY([application setActivationPolicy:NSApplicationActivationPolicyRegular]);

  MainWindow window;
  MainWindowTestAccess::setTrayAvailable(window, true);
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);

  MainWindowTestAccess::showAndActivate(window);
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);
  QVERIFY(window.isVisible());

  {
    NativeApplicationHideSpy hideSpy;
    QVERIFY(MainWindowTestAccess::closeAsTheOsDoes(window));
    QCOMPARE(sNativeHideCalls, 0);
    QCOMPARE(sNativeUnhideWithoutActivationCalls, 1);
    QCOMPARE(sNativeDeactivateCalls, 1);
  }
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyAccessory);
  QVERIFY(!window.isVisible());

  Settings::setValue(Settings::Gui::HideDockWhenClosed, false);
  QCoreApplication::processEvents();
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);
  Settings::setValue(Settings::Gui::HideDockWhenClosed, true);
  QCoreApplication::processEvents();
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyAccessory);

  MainWindowTestAccess::showAndActivate(window);
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);
  QVERIFY(window.isVisible());

  Settings::setValue(Settings::Gui::HideDockWhenClosed, false);
  QCoreApplication::processEvents();
  QVERIFY(MainWindowTestAccess::closeAsTheOsDoes(window));
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);
  QVERIFY(!window.isVisible());
}

void InputIndicatorGeometryTests::applicationPolicyHidesTheDockAtAutoHiddenStartup()
{
  QVERIFY(isolateMainWindowPolicyTestState());
  const auto indicatorEnabled = Settings::value(Settings::Gui::InputIndicatorEnabled);
  const auto showOverFullScreen = Settings::value(Settings::Gui::InputIndicatorShowOverFullScreen);
  const auto hideDockWhenClosed = Settings::value(Settings::Gui::HideDockWhenClosed);
  const auto autoHide = Settings::value(Settings::Gui::Autohide);
  const auto tlsEnabled = Settings::value(Settings::Security::TlsEnabled);
  const auto restoreSettings = qScopeGuard([&] {
    Settings::setValue(Settings::Gui::InputIndicatorEnabled, indicatorEnabled);
    Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, showOverFullScreen);
    Settings::setValue(Settings::Gui::HideDockWhenClosed, hideDockWhenClosed);
    Settings::setValue(Settings::Gui::Autohide, autoHide);
    Settings::setValue(Settings::Security::TlsEnabled, tlsEnabled);
  });
  Settings::setValue(Settings::Gui::InputIndicatorEnabled, false);
  Settings::setValue(Settings::Gui::InputIndicatorShowOverFullScreen, false);
  Settings::setValue(Settings::Gui::HideDockWhenClosed, true);
  Settings::setValue(Settings::Gui::Autohide, true);
  Settings::setValue(Settings::Security::TlsEnabled, false);

  NSApplication *const application = [NSApplication sharedApplication];
  const auto originalActivationPolicy = application.activationPolicy;
  const auto restoreApplication =
      qScopeGuard([&] { [application setActivationPolicy:originalActivationPolicy]; });
  QVERIFY([application setActivationPolicy:NSApplicationActivationPolicyRegular]);

  MainWindow window;
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyAccessory);

  MainWindowTestAccess::showAndActivate(window);
  QCOMPARE(application.activationPolicy, NSApplicationActivationPolicyRegular);
}

void InputIndicatorGeometryTests::catPanelIdleGrowthResizesAndClearsSameBacking()
{
  using Source = deskflow::input::InputIndicatorSource;
  using Clock = std::chrono::steady_clock;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  const MacInputIndicatorPanelOptions options{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  NSView *const view = catPanelView();
  QVERIFY(view);
  NSWindow *const window = view.window;
  QVERIFY(window);
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(std::lround(view.bounds.size.width), 49L);

  now += std::chrono::seconds(20);
  const auto middleStep = panel.move(options.position);
  QVERIFY(middleStep.visible);
  QCOMPARE(middleStep.frameIntervalMilliseconds, 75);
  const double middleScale = [[view valueForKey:@"idleGrowthScale"] doubleValue];
  QCOMPARE(middleScale, 3.0);
  QVERIFY(view.bounds.size.width > 49.0);
  QVERIFY(view.bounds.size.width < 245.0);

  now += std::chrono::seconds(15);
  const auto maximumStep = panel.move(options.position);
  QVERIFY(maximumStep.visible);
  QCOMPARE(maximumStep.frameIntervalMilliseconds, 75);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);
  QCOMPARE(std::lround(view.bounds.size.width), 245L);
  QCOMPARE(std::lround(view.bounds.size.height), 245L);
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(view.window, window);

  MacInputIndicatorPanelOptions korean = options;
  korean.source = Source::Korean2Set;
  QVERIFY(panel.show(korean));
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);
  QCOMPARE(std::lround(view.bounds.size.width), 245L);
  [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceActiveSpaceDidChangeNotification
                                                                    object:nil];
  QTest::qWait(25);
  QVERIFY(panel.move(korean.position).visible);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(view.window, window);

  const auto visibleOrigin = [view](double scale) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, scale);
    const auto origin = view.window.frame.origin;
    return InputIndicatorPoint{
        .x = origin.x + style.canvasOffsetX,
        .y = origin.y + style.canvasOffsetY,
    };
  };
  for (int tick = 0; tick < 400; ++tick) {
    now += std::chrono::milliseconds(8);
    QVERIFY(panel.move(options.position).visible);
  }
  const auto styleAtFive = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 5.0);
  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const auto maximumTarget = positionInputIndicator(
      target.point,
      {
          .width = styleAtFive.width,
          .height = styleAtFive.height,
      },
      {{.x = containingScreen.origin.x,
        .y = containingScreen.origin.y,
        .width = containingScreen.size.width,
        .height = containingScreen.size.height}},
      options.position, styleAtFive.cursorGap, styleAtFive.screenMargin
  );
  QVERIFY(maximumTarget);
  const auto grownOrigin = visibleOrigin(5.0);
  QVERIFY(std::abs(grownOrigin.x - maximumTarget->x) < 1.0);
  QVERIFY(std::abs(grownOrigin.y - maximumTarget->y) < 1.0);
  QCOMPARE(styleAtFive.cursorGap, 7.0);

  target.point.x += 120;
  const auto beforeMovement = visibleOrigin(5.0);
  const auto movementStep = panel.move(options.position);
  QVERIFY(movementStep.visible);
  QCOMPARE(movementStep.frameIntervalMilliseconds, 8);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);
  const auto firstMovement = visibleOrigin(5.0);
  QVERIFY(std::hypot(firstMovement.x - beforeMovement.x, firstMovement.y - beforeMovement.y) < 3.0);
  now += std::chrono::milliseconds(150);
  const auto shrinkStep = panel.move(options.position);
  QVERIFY(shrinkStep.visible);
  QCOMPARE(shrinkStep.frameIntervalMilliseconds, 8);
  const double shrinkingScale = [[view valueForKey:@"idleGrowthScale"] doubleValue];
  QCOMPARE(shrinkingScale, 3.0);
  const auto midShrink = visibleOrigin(shrinkingScale);
  const double midShrinkMovement = std::hypot(midShrink.x - firstMovement.x, midShrink.y - firstMovement.y);
  const auto styleAtThree = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 3.0);
  const auto targetAtFive = positionInputIndicator(
      target.point,
      {
          .width = styleAtFive.width,
          .height = styleAtFive.height,
      },
      {{.x = containingScreen.origin.x,
        .y = containingScreen.origin.y,
        .width = containingScreen.size.width,
        .height = containingScreen.size.height}},
      options.position, styleAtFive.cursorGap, styleAtFive.screenMargin
  );
  const auto targetAtThree = positionInputIndicator(
      target.point,
      {
          .width = styleAtThree.width,
          .height = styleAtThree.height,
      },
      {{.x = containingScreen.origin.x,
        .y = containingScreen.origin.y,
        .width = containingScreen.size.width,
        .height = containingScreen.size.height}},
      options.position, styleAtThree.cursorGap, styleAtThree.screenMargin
  );
  QVERIFY(targetAtFive);
  QVERIFY(targetAtThree);
  const double sizeTargetDelta = std::hypot(targetAtThree->x - targetAtFive->x, targetAtThree->y - targetAtFive->y);
  qInfo() << "cat-panel-shrink-movement" << midShrinkMovement;
  QVERIFY(midShrinkMovement <= sizeTargetDelta + 5.760001 + std::sqrt(2.0));
  now += std::chrono::milliseconds(150);
  QVERIFY(panel.move(options.position).visible);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 1.0);
  QCOMPARE(std::lround(view.bounds.size.width), 49L);
  QCOMPARE(catPanelCount(), 1);
  QCOMPARE(view.window, window);

  for (int tick = 0; tick < 400; ++tick) {
    now += std::chrono::milliseconds(8);
    QVERIFY(panel.move(options.position).visible);
  }
  QCOMPARE(panel.move(options.position).frameIntervalMilliseconds, 75);
  [view displayIfNeeded];
  NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  QVERIFY(bitmap);
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  const double backingScale = static_cast<double>(bitmap.pixelsWide) / view.bounds.size.width;
  const auto alphaBounds = bitmapAlphaBounds(bitmap);
  const auto normalStyle = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
  QVERIFY(alphaBounds.width > 0);
  QVERIFY(alphaBounds.x / backingScale >= normalStyle.canvasOffsetX - 1.0);
  QVERIFY(alphaBounds.y / backingScale >= normalStyle.canvasOffsetY - 1.0);
  QVERIFY((alphaBounds.x + alphaBounds.width) / backingScale <= normalStyle.canvasOffsetX + normalStyle.width + 1.0);
  QVERIFY((alphaBounds.y + alphaBounds.height) / backingScale <= normalStyle.canvasOffsetY + normalStyle.height + 1.0);
  [bitmap release];
}

void InputIndicatorGeometryTests::catPanelIdleGrowthResetKeepsAnchorEveryFrame()
{
  using Source = deskflow::input::InputIndicatorSource;
  using Clock = std::chrono::steady_clock;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  const MacInputIndicatorPanelOptions options{
      .source = Source::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
  };
  QVERIFY(panel.show(options));
  NSView *const view = catPanelView();
  QVERIFY(view);

  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const std::vector<InputIndicatorRect> screens{{
      .x = containingScreen.origin.x,
      .y = containingScreen.origin.y,
      .width = containingScreen.size.width,
      .height = containingScreen.size.height,
  }};

  now += std::chrono::seconds(35);
  QVERIFY(panel.move(options.position).visible);
  for (int tick = 0; tick < 400; ++tick) {
    now += std::chrono::milliseconds(8);
    QVERIFY(panel.move(options.position).visible);
  }
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);

  const auto expectedOrigin = [&](double scale) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, scale);
    return positionInputIndicator(
        target.point,
        {
            .width = style.width,
            .height = style.height,
        },
        screens, options.position, style.cursorGap, style.screenMargin
    );
  };
  const auto visibleOrigin = [view](double scale) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, scale);
    const auto origin = view.window.frame.origin;
    return InputIndicatorPoint{
        .x = origin.x + style.canvasOffsetX,
        .y = origin.y + style.canvasOffsetY,
    };
  };

  target.point.x += 1.0;
  const auto resetStarted = panel.move(options.position);
  QVERIFY(resetStarted.visible);
  QCOMPARE(resetStarted.frameIntervalMilliseconds, 8);
  double previousScale = [[view valueForKey:@"idleGrowthScale"] doubleValue];
  auto previousExpected = expectedOrigin(previousScale);
  QVERIFY(previousExpected);
  auto previousVisible = visibleOrigin(previousScale);

  for (int tick = 0; tick < 38; ++tick) {
    now += std::chrono::milliseconds(8);
    const auto step = panel.move(options.position);
    QVERIFY(step.visible);
    const double scale = [[view valueForKey:@"idleGrowthScale"] doubleValue];
    QVERIFY(scale <= previousScale);
    const auto expected = expectedOrigin(scale);
    QVERIFY(expected);
    const auto visible = visibleOrigin(scale);
    QVERIFY(std::abs(visible.x - expected->x) < 1.0);
    QVERIFY(std::abs(visible.y - expected->y) < 1.0);
    if (tick > 0) {
      const double sizeTargetDelta = std::hypot(expected->x - previousExpected->x, expected->y - previousExpected->y);
      const double cursorIndependentMovement = std::hypot(visible.x - previousVisible.x, visible.y - previousVisible.y);
      QVERIFY(cursorIndependentMovement <= sizeTargetDelta + std::sqrt(2.0));
    }
    previousScale = scale;
    previousExpected = expected;
    previousVisible = visible;
  }
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 1.0);
}

void InputIndicatorGeometryTests::catPanelIdleGrowthLiveMaximumRescalesWithoutTeleport()
{
  using Clock = std::chrono::steady_clock;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  const MacInputIndicatorPanelOptions options{
      .source = deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
      .idleGrowthMaxScale = 5.0,
  };
  QVERIFY(panel.show(options));
  NSView *view = catPanelView();
  QVERIFY(view);
  now += std::chrono::seconds(35);
  QVERIFY(panel.move(options.position).visible);
  for (int tick = 0; tick < 80; ++tick) {
    now += std::chrono::milliseconds(8);
    QVERIFY(panel.move(options.position).visible);
  }
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);

  const auto visibleOrigin = [view](double scale) {
    const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, scale);
    const auto origin = view.window.frame.origin;
    return InputIndicatorPoint{
        .x = origin.x + style.canvasOffsetX,
        .y = origin.y + style.canvasOffsetY,
    };
  };
  const auto before = visibleOrigin(5.0);
  panel.setIdleGrowthMaxScale(1.5);
  QVERIFY(panel.move(options.position).visible);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 5.0);
  now += std::chrono::milliseconds(150);
  QVERIFY(panel.move(options.position).visible);
  const double middleScale = [[view valueForKey:@"idleGrowthScale"] doubleValue];
  QCOMPARE(middleScale, 3.25);
  const auto middle = visibleOrigin(middleScale);
  QVERIFY(std::hypot(middle.x - before.x, middle.y - before.y) > 0.0);

  now += std::chrono::milliseconds(150);
  QVERIFY(panel.move(options.position).visible);
  QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 1.5);
  const auto final = visibleOrigin(1.5);
  const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat, 1.5);
  const auto screen = NSScreen.screens.firstObject.frame;
  const auto expected = positionInputIndicator(
      target.point, {.width = style.width, .height = style.height},
      {{.x = screen.origin.x, .y = screen.origin.y, .width = screen.size.width, .height = screen.size.height}},
      options.position, style.cursorGap, style.screenMargin
  );
  QVERIFY(expected);
  QVERIFY(std::abs(final.x - expected->x) < 1.0);
  QVERIFY(std::abs(final.y - expected->y) < 1.0);

  panel.hide();
  MacInputIndicatorPanelOptions disabledGrowth = options;
  disabledGrowth.idleGrowthMaxScale = 1.0;
  QVERIFY(panel.show(disabledGrowth));
  now += std::chrono::seconds(35);
  QVERIFY(panel.move(options.position).visible);
  QCOMPARE([[catPanelView() valueForKey:@"idleGrowthScale"] doubleValue], 1.0);
}

void InputIndicatorGeometryTests::catPanelOverlapCompositesOnceWithoutDarkJoints()
{
  using Clock = std::chrono::steady_clock;
  using Source = deskflow::input::InputIndicatorSource;
  const auto fixedCursor = fixedPanelTestPointer();
  for (const double idleScale : {1.0, 5.0}) {
    for (const int opacityPercent : {60, 100}) {
      InputIndicatorTarget target{
          .point =
              {
                  .x = fixedCursor.x,
                  .y = fixedCursor.y,
              },
          .kind = InputIndicatorTargetKind::Pointer,
      };
      Clock::time_point now{};
      MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
      const MacInputIndicatorPanelOptions options{
          .source = Source::LatinABC,
          .companion = InputIndicatorCompanion::Cat,
          .opacityPercent = opacityPercent,
      };
      QVERIFY(panel.show(options));
      if (idleScale > 1.0) {
        now += std::chrono::seconds(35);
        QVERIFY(panel.move(options.position).visible);
      }
      NSView *view = catPanelView();
      QVERIFY(view);
      QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], idleScale);
      const auto pose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
      const InputIndicatorCatIdleTailFrame tail{
          .motion =
              static_cast<InputIndicatorCatIdleTailMotion>([[view valueForKey:@"catIdleTailMotion"] integerValue]),
          .progress = [[view valueForKey:@"catIdleTailProgress"] doubleValue],
          .active = [[view valueForKey:@"catIdleTailActive"] boolValue],
      };
      [view displayIfNeeded];
      NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
      QVERIFY(bitmap);
      [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
      const double backingScale = static_cast<double>(bitmap.pixelsWide) / view.bounds.size.width;
      const int pixelScale = static_cast<int>(std::lround(backingScale));
      const auto overlap = catFarNearOverlapPixel(pose, tail, pixelScale, idleScale);
      QVERIFY(overlap);
      const NSInteger pixelX = static_cast<NSInteger>(std::lround(overlap->x));
      const NSInteger pixelY = static_cast<NSInteger>(std::lround(overlap->y));
      QVERIFY(pixelX >= 0);
      QVERIFY(pixelY >= 0);
      QVERIFY(pixelX < bitmap.pixelsWide);
      QVERIFY(pixelY < bitmap.pixelsHigh);
      const NSColor *pixel = [bitmap colorAtX:pixelX y:pixelY];
      QVERIFY(pixel);
      const double expectedAlpha = opacityPercent / 100.0;
      const auto body = macInputIndicatorBodyColor(Source::LatinABC, InputIndicatorTone::Automatic);
      const auto edge =
          macInputIndicatorColorModel(
              InputIndicatorTone::Automatic
          ).edge;
      const auto farFill =
          macInputIndicatorBlendColor(
              body,
              edge,
              0.18
          );
      const MacInputIndicatorRgb pixelRgb{
          .red = pixel.redComponent,
          .green = pixel.greenComponent,
          .blue = pixel.blueComponent,
      };
      qInfo() << "cat-overlap-composite" << idleScale << opacityPercent << pixelX << pixelY << pixel.alphaComponent
              << relativeLuminance(pixelRgb);
      QVERIFY(pixel.alphaComponent <= expectedAlpha + 0.012);
      QVERIFY(
          relativeLuminance(pixelRgb) >=
          relativeLuminance(farFill) - 0.015
      );
      [bitmap release];
      panel.hide();
    }
  }
}

void InputIndicatorGeometryTests::companionSettingDefaultsToCat()
{
  QCOMPARE(
      inputIndicatorCompanionFromSetting(QStringLiteral("cat")),
      InputIndicatorCompanion::Cat
  );
  QCOMPARE(
      inputIndicatorCompanionFromSetting(QStringLiteral("dog")),
      InputIndicatorCompanion::Dog
  );
  QCOMPARE(
      inputIndicatorCompanionFromSetting(QStringLiteral("turtle")),
      InputIndicatorCompanion::Turtle
  );
  QCOMPARE(
      inputIndicatorCompanionFromSetting(QStringLiteral("other")),
      InputIndicatorCompanion::Cat
  );
}

void InputIndicatorGeometryTests::motionOffsetClampsAndRespectsReducedMotion()
{
  const auto shortMotion = inputIndicatorMotionOffset(
      {.x = 10, .y = 10}, {.x = 13, .y = 10}, 8, false
  );
  QVERIFY(shortMotion);
  QCOMPARE(shortMotion->x, 3.0);
  QCOMPARE(shortMotion->y, 0.0);

  const auto longMotion = inputIndicatorMotionOffset(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, 8, false
  );
  QVERIFY(longMotion);
  QCOMPARE(longMotion->x, 8.0);
  QCOMPARE(longMotion->y, 0.0);

  const auto reduced = inputIndicatorMotionOffset(
      {.x = 0, .y = 0}, {.x = 100, .y = 100}, 8, true
  );
  QVERIFY(reduced);
  QCOMPARE(reduced->x, 0.0);
  QCOMPARE(reduced->y, 0.0);
}

void InputIndicatorGeometryTests::transitionProgressEasesAndRespectsReducedMotion()
{
  QCOMPARE(inputIndicatorTransitionProgress(0, 200, false), 0.0);
  QCOMPARE(inputIndicatorTransitionProgress(100, 200, false), 0.5);
  QCOMPARE(inputIndicatorTransitionProgress(200, 200, false), 1.0);
  QCOMPARE(inputIndicatorTransitionProgress(100, 200, true), 1.0);
}

void InputIndicatorGeometryTests::companionMotionStateClassifiesIdleWalkRun()
{
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Idle, 0, 0, 0, 180, false
      ),
      InputIndicatorMotionState::Idle
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Idle, 30, 0, 0, 0, false
      ),
      InputIndicatorMotionState::Walk
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Idle, 0, 3, 0, 0, false
      ),
      InputIndicatorMotionState::Walk
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Walk, 650, 0, 0, 0, false
      ),
      InputIndicatorMotionState::Run
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Walk, 0, 48, 0, 0, false
      ),
      InputIndicatorMotionState::Run
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Walk, 0, 0, 24, 0, false
      ),
      InputIndicatorMotionState::Run
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Run, 900, 0, 0, 0, false
      ),
      InputIndicatorMotionState::Run
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Run, 900, 48, 24, 0, true
      ),
      InputIndicatorMotionState::Idle
  );
}

void InputIndicatorGeometryTests::companionMotionStateKeepsMovingForSettleDelay()
{
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Run, 0, 0, 0, 179, false
      ),
      InputIndicatorMotionState::Run
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Run, 0, 0, 0, 180, false
      ),
      InputIndicatorMotionState::Idle
  );
  QCOMPARE(
      inputIndicatorMotionState(
          InputIndicatorMotionState::Walk, 0, 0, 0, 179, false
      ),
      InputIndicatorMotionState::Walk
  );
}

void InputIndicatorGeometryTests::companionMotionPhaseWrapsPerState()
{
  QCOMPARE(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Idle, 0
      ),
      0.0
  );
  QCOMPARE(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Idle, 600
      ),
      0.5
  );
  QCOMPARE(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Idle, 1200
      ),
      0.0
  );
  QCOMPARE(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Walk, 125
      ),
      0.5
  );
  QVERIFY(std::abs(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Run,
          1000.0 / 14.0
      ) - 0.5
  ) < 1e-9);
  QCOMPARE(
      inputIndicatorMotionPhase(
          InputIndicatorMotionState::Run,
          std::numeric_limits<double>::quiet_NaN()
      ),
      0.0
  );
}

void InputIndicatorGeometryTests::companionMotionPoseHonorsBounds()
{
  const auto idle = inputIndicatorMotionPose(
      InputIndicatorMotionState::Idle, 0.25, false
  );
  QCOMPARE(idle.bodyBob, 0.0);
  QCOMPARE(idle.bodyStretch, 0.0);
  QCOMPARE(idle.tailSway, 2.0);

  const auto walk = inputIndicatorMotionPose(
      InputIndicatorMotionState::Walk, 0.25, false
  );
  QCOMPARE(walk.bodyBob, 0.45);
  QCOMPARE(walk.bodyStretch, 0.025);
  QCOMPARE(walk.tailSway, 0.0);

  const auto run = inputIndicatorMotionPose(
      InputIndicatorMotionState::Run, 0.25, false
  );
  QCOMPARE(run.bodyBob, 0.9);
  QCOMPARE(run.bodyStretch, 0.07);
  QCOMPARE(run.tailSway, 0.0);

  const auto reduced = inputIndicatorMotionPose(
      InputIndicatorMotionState::Run, 0.25, true
  );
  QCOMPARE(reduced.bodyBob, 0.0);
  QCOMPARE(reduced.bodyStretch, 0.0);
  QCOMPARE(reduced.tailSway, 0.0);
}

void InputIndicatorGeometryTests::catPoseTransitionReachesBothEndpoints()
{
  auto state = inputIndicatorCatPoseTransitionInitialState();
  auto walking = inputIndicatorCatPoseTransitionAdvance(state, InputIndicatorMotionState::Walk, 0.25, 0, false);
  QVERIFY(!walking.frame.active);
  QCOMPARE(walking.frame.idleWeight, 0.0);
  QCOMPARE(walking.frame.movingState, InputIndicatorMotionState::Walk);

  auto sitting = inputIndicatorCatPoseTransitionAdvance(walking.state, InputIndicatorMotionState::Idle, 0, 100, false);
  QVERIFY(sitting.frame.active);
  QVERIFY(sitting.frame.targetIdle);
  QCOMPARE(sitting.frame.idleWeight, 0.0);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 260, false);
  QCOMPARE(sitting.frame.idleWeight, 0.5);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 420, false);
  QVERIFY(!sitting.frame.active);
  QVERIFY(sitting.frame.targetIdle);
  QCOMPARE(sitting.frame.idleWeight, 1.0);

  auto running = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Run, 0.4, 500, false);
  QVERIFY(running.frame.active);
  QVERIFY(!running.frame.targetIdle);
  QCOMPARE(running.frame.idleWeight, 1.0);
  running = inputIndicatorCatPoseTransitionAdvance(running.state, InputIndicatorMotionState::Run, 0.55, 660, false);
  QCOMPARE(running.frame.idleWeight, 0.5);
  QCOMPARE(running.frame.movingState, InputIndicatorMotionState::Run);
  QCOMPARE(running.frame.movingPhase, 0.55);
  running = inputIndicatorCatPoseTransitionAdvance(running.state, InputIndicatorMotionState::Run, 0.8, 820, false);
  QVERIFY(!running.frame.active);
  QCOMPARE(running.frame.idleWeight, 0.0);
}

void InputIndicatorGeometryTests::catPoseTransitionReversesWithoutJump()
{
  auto moving = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), InputIndicatorMotionState::Walk, 0.2, 0, false
  );
  auto sitting = inputIndicatorCatPoseTransitionAdvance(moving.state, InputIndicatorMotionState::Idle, 0, 1000, false);
  sitting = inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Idle, 0, 1080, false);
  const double interruptedWeight = sitting.frame.idleWeight;
  QVERIFY(interruptedWeight > 0 && interruptedWeight < 1);

  auto reversing =
      inputIndicatorCatPoseTransitionAdvance(sitting.state, InputIndicatorMotionState::Walk, 0.35, 1080, false);
  QVERIFY(reversing.frame.active);
  QCOMPARE(reversing.frame.idleWeight, interruptedWeight);
  reversing =
      inputIndicatorCatPoseTransitionAdvance(reversing.state, InputIndicatorMotionState::Walk, 0.4, 1120, false);
  QVERIFY(reversing.frame.idleWeight < interruptedWeight);

  auto reversingAgain =
      inputIndicatorCatPoseTransitionAdvance(reversing.state, InputIndicatorMotionState::Idle, 0, 1120, false);
  QCOMPARE(reversingAgain.frame.idleWeight, reversing.frame.idleWeight);
  reversingAgain =
      inputIndicatorCatPoseTransitionAdvance(reversingAgain.state, InputIndicatorMotionState::Idle, 0, 1280, false);
  QVERIFY(reversingAgain.frame.idleWeight > reversing.frame.idleWeight);

  auto runChange =
      inputIndicatorCatPoseTransitionAdvance(moving.state, InputIndicatorMotionState::Run, 0.55, 50, false);
  QVERIFY(!runChange.frame.active);
  QCOMPARE(runChange.frame.movingState, InputIndicatorMotionState::Run);
  QCOMPARE(runChange.frame.movingPhase, 0.55);
}

void InputIndicatorGeometryTests::catPoseTransitionReducedAndIdleMotionReset()
{
  auto state = inputIndicatorCatPoseTransitionInitialState();
  const auto walking = inputIndicatorCatPoseTransitionAdvance(
      state, InputIndicatorMotionState::Walk, std::numeric_limits<double>::quiet_NaN(), 100, false
  );
  QVERIFY(std::isfinite(walking.frame.movingPhase));

  const auto reducedIdle =
      inputIndicatorCatPoseTransitionAdvance(walking.state, InputIndicatorMotionState::Idle, 0, 200, true);
  QVERIFY(!reducedIdle.frame.active);
  QCOMPARE(reducedIdle.frame.idleWeight, 1.0);

  const auto reducedMoving =
      inputIndicatorCatPoseTransitionAdvance(reducedIdle.state, InputIndicatorMotionState::Run, 0.5, 250, true);
  QVERIFY(!reducedMoving.frame.active);
  QCOMPARE(reducedMoving.frame.idleWeight, 0.0);
  QCOMPARE(reducedMoving.frame.movingState, InputIndicatorMotionState::Run);

  state = inputIndicatorCatPoseTransitionInitialState();
  const auto freshIdle = inputIndicatorCatPoseTransitionAdvance(state, InputIndicatorMotionState::Idle, 0, 300, false);
  QVERIFY(!freshIdle.frame.active);
  QCOMPARE(freshIdle.frame.idleWeight, 1.0);
}

void InputIndicatorGeometryTests::catPoseTransitionMicroMotionsCoverEveryQuarter()
{
  constexpr std::array<double, 14> samples{
      0.0, 0.0625, 0.125, 0.1875, 0.25, 0.3125, 0.375, 0.4375, 0.5, 0.5625, 0.625, 0.6875, 0.75, 1.0,
  };
  auto moving = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), InputIndicatorMotionState::Walk, 0.25, 0, false
  );
  auto transition = inputIndicatorCatPoseTransitionAdvance(moving.state, InputIndicatorMotionState::Idle, 0, 0, false);
  const auto frameAt = [&transition](double sample) {
    return inputIndicatorCatPoseTransitionAdvance(
               transition.state, InputIndicatorMotionState::Idle, 0,
               sample * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
    )
        .frame;
  };
  std::set<unsigned int> phaseIds;
  for (const double sample : samples) {
    const auto frame = frameAt(sample);
    const auto &micro = frame.micro;
    QVERIFY(std::isfinite(micro.canonicalProgress));
    QVERIFY(std::isfinite(micro.localProgress));
    QVERIFY(std::isfinite(micro.pawHaunch));
    QVERIFY(std::isfinite(micro.upperTurn));
    QVERIFY(std::isfinite(micro.headAlign));
    QVERIFY(std::abs(micro.canonicalProgress - sample) < 1e-9);

    const bool peakSample = sample > 0 && sample < 0.75 && sample != 0.25 && sample != 0.5;
    if (peakSample) {
      QVERIFY(micro.active);
      QVERIFY(micro.subphase >= 1);
      phaseIds.insert(static_cast<unsigned int>(micro.quarter * 3 + micro.subphase));
    } else {
      QVERIFY(!micro.active);
    }
    if (sample == 0 || sample == 0.25 || sample == 0.5 || sample >= 0.75) {
      QCOMPARE(micro.pawHaunch, 0.0);
      QCOMPARE(micro.upperTurn, 0.0);
      QCOMPARE(micro.headAlign, 0.0);
    }
  }
  QCOMPARE(phaseIds.size(), 9U);

  auto idle = inputIndicatorCatPoseTransitionAdvance(
      inputIndicatorCatPoseTransitionInitialState(), InputIndicatorMotionState::Idle, 0, 0, false
  );
  auto reverseStart = inputIndicatorCatPoseTransitionAdvance(idle.state, InputIndicatorMotionState::Run, 0.5, 0, false);
  std::set<unsigned int> reversePhaseIds;
  for (const double sample : samples) {
    const auto step = inputIndicatorCatPoseTransitionAdvance(
        reverseStart.state, InputIndicatorMotionState::Run, 0.5,
        sample * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
    );
    const auto &micro = step.frame.micro;
    const bool peakSample = sample > 0 && sample < 0.75 && sample != 0.25 && sample != 0.5;
    QVERIFY(std::abs(micro.canonicalProgress - sample) < 1e-9);
    if (peakSample) {
      QVERIFY(micro.active);
      reversePhaseIds.insert(static_cast<unsigned int>(micro.quarter * 3 + micro.subphase));
    }
  }
  QCOMPARE(reversePhaseIds.size(), 9U);

  for (const double quarterStart : {0.0, 0.25, 0.5}) {
    const auto paw = frameAt(quarterStart + 0.0625).micro;
    const auto turn = frameAt(quarterStart + 0.125).micro;
    const auto head = frameAt(quarterStart + 0.1875).micro;
    QVERIFY(std::abs(paw.pawHaunch) > 0.20);
    QCOMPARE(paw.upperTurn, 0.0);
    QCOMPARE(paw.headAlign, 0.0);
    QCOMPARE(turn.pawHaunch, 0.0);
    QVERIFY(std::abs(turn.upperTurn) > 0.20);
    QCOMPARE(turn.headAlign, 0.0);
    QCOMPARE(head.pawHaunch, 0.0);
    QCOMPARE(head.upperTurn, 0.0);
    QVERIFY(std::abs(head.headAlign) > 0.20);
  }

  const auto forward = frameAt(0.375);
  const auto interrupted = inputIndicatorCatPoseTransitionAdvance(
      transition.state, InputIndicatorMotionState::Idle, 0,
      0.375 * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
  );
  const auto reverse = inputIndicatorCatPoseTransitionAdvance(
                           interrupted.state, InputIndicatorMotionState::Walk, 0.25,
                           0.375 * kInputIndicatorCatPoseTransitionDurationMilliseconds, false
  )
                           .frame;
  QCOMPARE(reverse.idleWeight, forward.idleWeight);
  QCOMPARE(reverse.micro.canonicalProgress, forward.micro.canonicalProgress);
  QCOMPARE(reverse.micro.pawHaunch, forward.micro.pawHaunch);
  QCOMPARE(reverse.micro.upperTurn, forward.micro.upperTurn);
  QCOMPARE(reverse.micro.headAlign, forward.micro.headAlign);

  for (const double weight : {
           std::numeric_limits<double>::quiet_NaN(),
           std::numeric_limits<double>::infinity(),
           -0.5,
           1.5,
       }) {
    const auto micro = inputIndicatorCatPoseTransitionMicroFrameForWeight(weight, true);
    QVERIFY(std::isfinite(micro.canonicalProgress));
    QVERIFY(std::isfinite(micro.localProgress));
    QVERIFY(std::isfinite(micro.pawHaunch));
    QVERIFY(std::isfinite(micro.upperTurn));
    QVERIFY(std::isfinite(micro.headAlign));
    QVERIFY(!micro.active);
  }

  constexpr double epsilon = 1e-5;
  const auto smooth = [](double value) {
    const double clamped = std::clamp(value, 0.0, 1.0);
    return clamped * clamped * (3.0 - 2.0 * clamped);
  };
  for (const double boundary : {0.25, 0.5, 0.75}) {
    const auto before = inputIndicatorCatPoseTransitionMicroFrameForWeight(smooth(boundary - epsilon), true);
    const auto at = inputIndicatorCatPoseTransitionMicroFrameForWeight(smooth(boundary), true);
    const auto after = inputIndicatorCatPoseTransitionMicroFrameForWeight(smooth(boundary + epsilon), true);
    for (const double left : {
             before.pawHaunch / epsilon,
             before.upperTurn / epsilon,
             before.headAlign / epsilon,
         }) {
      QVERIFY(std::abs(left) < 0.01);
    }
    for (const double right : {
             after.pawHaunch / epsilon,
             after.upperTurn / epsilon,
             after.headAlign / epsilon,
         }) {
      QVERIFY(std::abs(right) < 0.01);
    }
    QCOMPARE(at.pawHaunch, 0.0);
    QCOMPARE(at.upperTurn, 0.0);
    QCOMPARE(at.headAlign, 0.0);
  }
}

void InputIndicatorGeometryTests::catPoseTransitionMicroMotionsWarpApprovedRegionsOnly()
{
  const auto movingPose = inputIndicatorCatPose(InputIndicatorMotionState::Walk, 0.25, false);
  const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const InputIndicatorPoint frontPaw{
      .x = 19.0,
      .y = 4.0,
  };
  const InputIndicatorPoint upperBody{
      .x = 15.0,
      .y = 11.0,
  };
  const InputIndicatorPoint head{
      .x = 18.5,
      .y = 15.0,
  };
  const auto microAtProgress = [](double progress) {
    return transitionStepAtSample(progress, true, InputIndicatorMotionState::Walk, 0.25).frame.micro;
  };

  for (const auto *pose : {&movingPose, &idlePose}) {
    const bool idle = pose == &idlePose;
    const auto pawMicro = microAtProgress(0.0625);
    const auto turnMicro = microAtProgress(0.125);
    const auto headMicro = microAtProgress(0.1875);
    const auto pawOffset = inputIndicatorCatPoseTransitionMicroOffset(*pose, frontPaw, pawMicro, idle);
    const auto upperOffset = inputIndicatorCatPoseTransitionMicroOffset(*pose, upperBody, turnMicro, idle);
    const auto headOffset = inputIndicatorCatPoseTransitionMicroOffset(*pose, head, headMicro, idle);
    QVERIFY(std::hypot(pawOffset.x, pawOffset.y) > 0.08);
    QVERIFY(std::hypot(upperOffset.x, upperOffset.y) > 0.10);
    QVERIFY(std::hypot(headOffset.x, headOffset.y) > 0.08);
    QVERIFY(std::abs(pawOffset.x) <= 0.70);
    QVERIFY(std::abs(pawOffset.y) <= 0.70);
    QVERIFY(std::abs(upperOffset.x) <= 0.55);
    QVERIFY(std::abs(upperOffset.y) <= 0.55);
    QVERIFY(std::abs(headOffset.x) <= 0.45);
    QVERIFY(std::abs(headOffset.y) <= 0.45);
  }

  for (const double progress : {0.0, 0.25, 0.5, 0.75, 1.0}) {
    const auto frame = microAtProgress(progress);
    for (const auto &pose : {movingPose, idlePose}) {
      for (const auto &point : {frontPaw, upperBody, head}) {
        const auto offset = inputIndicatorCatPoseTransitionMicroOffset(pose, point, frame, false);
        QCOMPARE(offset.x, 0.0);
        QCOMPARE(offset.y, 0.0);
      }
    }
  }
}

void InputIndicatorGeometryTests::catPoseTransitionHasDistinctIntermediateFrames()
{
  const InputIndicatorPoint movingHead{
      .x = 23.0,
      .y = 14.0,
  };
  const InputIndicatorPoint movingHaunch{
      .x = 15.5,
      .y = 8.0,
  };
  const InputIndicatorPoint rearEar{
      .x = 19.0,
      .y = 20.5,
  };
  InputIndicatorCatPoseTransitionFrame frame{
      .active = true,
      .idleWeight = 0,
      .movingState = InputIndicatorMotionState::Walk,
      .movingPhase = 0.25,
      .targetIdle = true,
  };
  const auto exactMoving = inputIndicatorCatPoseTransitionPoint(movingHead, frame, false);
  QCOMPARE(exactMoving.x, movingHead.x);
  QCOMPARE(exactMoving.y, movingHead.y);

  frame.idleWeight = 1;
  const auto exactRear = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
  QCOMPARE(exactRear.x, rearEar.x);
  QCOMPARE(exactRear.y, rearEar.y);

  frame.idleWeight = 0;
  const auto movingLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(movingLabel.pointSize, 6.4);
  QCOMPARE(movingLabel.minimumPointSize, 6.0);
  frame.idleWeight = 0.5;
  const auto middleLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(middleLabel.pointSize, 6.6);
  QCOMPARE(middleLabel.minimumPointSize, 6.15);
  frame.idleWeight = 1;
  const auto idleLabel =
      macInputIndicatorCatPoseTransitionLabelPreference(deskflow::input::InputIndicatorSource::Korean2Set, frame);
  QCOMPARE(idleLabel.pointSize, 6.8);
  QCOMPARE(idleLabel.minimumPointSize, 6.3);

  frame.idleWeight = std::numeric_limits<double>::quiet_NaN();
  const auto invalidWeight = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
  QCOMPARE(invalidWeight.x, rearEar.x);
  QCOMPARE(invalidWeight.y, rearEar.y);
  frame.idleWeight = 0.5;
  const auto invalidPoint = inputIndicatorCatPoseTransitionPoint(
      {
          .x = std::numeric_limits<double>::quiet_NaN(),
          .y = rearEar.y,
      },
      frame, true
  );
  QVERIFY(std::isnan(invalidPoint.x));
  QCOMPARE(invalidPoint.y, rearEar.y);

  const double weights[] = {0.25, 0.5, 0.75};
  double previousMovingDistance = 0;
  double previousRearExpansion = 0;
  for (const double weight : weights) {
    frame.idleWeight = weight;
    const auto moved = inputIndicatorCatPoseTransitionPoint(movingHead, frame, false);
    const auto seated = inputIndicatorCatPoseTransitionPoint(rearEar, frame, true);
    QVERIFY(std::isfinite(moved.x));
    QVERIFY(std::isfinite(moved.y));
    QVERIFY(std::isfinite(seated.x));
    QVERIFY(std::isfinite(seated.y));
    const double movingDistance = std::abs(moved.x - movingHead.x);
    const double rearExpansion = std::abs(seated.x - rearEar.x) + std::abs(seated.y - rearEar.y);
    QVERIFY(movingDistance >= previousMovingDistance - 1e-9);
    QVERIFY(rearExpansion <= previousRearExpansion + 100.0);
    previousMovingDistance = movingDistance;
    if (weight == 0.25) {
      previousRearExpansion = rearExpansion;
    } else {
      QVERIFY(rearExpansion <= previousRearExpansion + 1e-9);
      previousRearExpansion = rearExpansion;
    }
  }

  frame.idleWeight = 0.5;
  const auto paw = inputIndicatorCatPoseTransitionPoint(movingHaunch, frame, false);
  const double pawDistance = std::hypot(paw.x - movingHaunch.x, paw.y - movingHaunch.y);
  QVERIFY(pawDistance <= 2.0);

  struct MovingInput
  {
    InputIndicatorMotionState state;
    double phase;
  };
  const MovingInput movingInputs[] = {
      {
          .state = InputIndicatorMotionState::Walk,
          .phase = 0.0,
      },
      {
          .state = InputIndicatorMotionState::Walk,
          .phase = 0.4,
      },
      {
          .state = InputIndicatorMotionState::Walk,
          .phase = 0.75,
      },
      {
          .state = InputIndicatorMotionState::Run,
          .phase = 0.5,
      },
  };
  const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const auto idleArtwork = macInputIndicatorCatArtwork(idlePose.artworkFrame);
  const InputIndicatorCatIdleTailFrame tail;
  const auto source = deskflow::input::InputIndicatorSource::LatinABC;
  const auto bodyColor = macInputIndicatorBodyColor(source, InputIndicatorTone::Automatic);
  constexpr int padding = 4;
  const InputIndicatorRect regions[] = {
      {
          .x = 7.5,
          .y = 2.0,
          .width = 16.5,
          .height = 5.5,
      },
      {
          .x = 8.0,
          .y = 7.0,
          .width = 15.0,
          .height = 7.5,
      },
      {
          .x = 9.0,
          .y = 12.0,
          .width = 15.0,
          .height = 10.0,
      },
  };
  const double microSamples[] = {
      0.0625, 0.125, 0.1875, 0.3125, 0.375, 0.4375, 0.5625, 0.625, 0.6875,
  };
  int microSampleIndex = 0;
  for (const double sample : microSamples) {
    const auto step = transitionStepAtSample(sample, true);
    auto withoutMicro = step.frame;
    withoutMicro.micro = {};
    NSBitmapImageRep *withMicro = catBodyBitmap(
        idlePose, idleArtwork, tail, true, 5, padding, false, {}, 0, true, 1, false, source, bodyColor, 1, {},
        step.frame
    );
    NSBitmapImageRep *base = catBodyBitmap(
        idlePose, idleArtwork, tail, true, 5, padding, false, {}, 0, true, 1, false, source, bodyColor, 1, {},
        withoutMicro
    );
    QVERIFY(withMicro);
    QVERIFY(base);
    QVERIFY2(
        bitmapChangedPixels(base, withMicro) > 0,
        qPrintable(QStringLiteral("micro sample %1 did not change raster").arg(sample))
    );
    const auto displayRect = macInputIndicatorDisplayRect(regions[microSampleIndex % 3]);
    QVERIFY2(
        bitmapChangedPixelsInRect(base, withMicro, displayRect, 5, padding) > 0,
        qPrintable(
            QStringLiteral("micro sample %1 did not change expected region %2").arg(sample).arg(microSampleIndex % 3)
        )
    );
    [withMicro release];
    [base release];
    ++microSampleIndex;
  }
  int rasterCases = 0;
  for (const auto &movingInput : movingInputs) {
    const auto movingPose = inputIndicatorCatPose(movingInput.state, movingInput.phase, false);
    const auto movingArtwork = macInputIndicatorCatArtwork(movingPose.artworkFrame);
    for (const int scale : {1, 2, 5}) {
      const InputIndicatorCatPoseTransitionFrame movingTransition{
          .active = true,
          .progress = 0,
          .idleWeight = 0,
          .movingState = movingInput.state,
          .movingPhase = movingInput.phase,
          .targetIdle = false,
      };
      const InputIndicatorCatPoseTransitionFrame idleTransition{
          .active = true,
          .progress = 0,
          .idleWeight = 1,
          .movingState = movingInput.state,
          .movingPhase = movingInput.phase,
          .targetIdle = true,
      };
      for (const bool includeStroke : {false, true}) {
        NSBitmapImageRep *movingBaseline = catBodyBitmap(
            movingPose, movingArtwork, tail, true, scale, padding, includeStroke, {}, 0, true, 1, false, source,
            bodyColor
        );
        NSBitmapImageRep *movingActive = catBodyBitmap(
            movingPose, movingArtwork, tail, true, scale, padding, includeStroke, {}, 0, true, 1, false, source,
            bodyColor, 1, {}, movingTransition
        );
        NSBitmapImageRep *idleBaseline = catBodyBitmap(
            idlePose, idleArtwork, tail, true, scale, padding, includeStroke, {}, 0, true, 1, false, source, bodyColor
        );
        NSBitmapImageRep *idleActive = catBodyBitmap(
            idlePose, idleArtwork, tail, true, scale, padding, includeStroke, {}, 0, true, 1, false, source, bodyColor,
            1, {}, idleTransition
        );
        QVERIFY(movingBaseline);
        QVERIFY(movingActive);
        QVERIFY(idleBaseline);
        QVERIFY(idleActive);
        QCOMPARE(bitmapPremultipliedColorDifferencePixels(movingBaseline, movingActive), 0);
        QCOMPARE(bitmapPremultipliedColorDifferencePixels(idleBaseline, idleActive), 0);
        [movingBaseline release];
        [movingActive release];
        [idleBaseline release];
        [idleActive release];
      }
      NSBitmapImageRep *movingGlyph =
          catGlyphBitmap(movingPose, movingInput.state, true, scale, padding, source, 0, true);
      NSBitmapImageRep *movingTransitionGlyph =
          catGlyphBitmap(movingPose, movingInput.state, true, scale, padding, source, 0, true, 1, movingTransition);
      NSBitmapImageRep *idleGlyph =
          catGlyphBitmap(idlePose, InputIndicatorMotionState::Idle, true, scale, padding, source, 0, true);
      NSBitmapImageRep *idleTransitionGlyph = catGlyphBitmap(
          idlePose, InputIndicatorMotionState::Idle, true, scale, padding, source, 0, true, 1, idleTransition
      );
      QVERIFY(movingGlyph);
      QVERIFY(movingTransitionGlyph);
      QVERIFY(idleGlyph);
      QVERIFY(idleTransitionGlyph);
      QCOMPARE(bitmapPremultipliedColorDifferencePixels(movingGlyph, movingTransitionGlyph), 0);
      QCOMPARE(bitmapPremultipliedColorDifferencePixels(idleGlyph, idleTransitionGlyph), 0);
      [movingGlyph release];
      [movingTransitionGlyph release];
      [idleGlyph release];
      [idleTransitionGlyph release];
      for (const bool movingToIdle : {true, false}) {
        std::array<NSBitmapImageRep *, kCatTransitionReviewSamples.size()> frames{};
        for (size_t index = 0; index < frames.size(); ++index) {
          const auto step = transitionStepAtSample(
              kCatTransitionReviewSamples[index], movingToIdle, movingInput.state, movingInput.phase
          );
          const bool movingEndpoint = step.frame.idleWeight <= 1e-9;
          const auto &pose = movingEndpoint ? movingPose : idlePose;
          const auto &artwork = movingEndpoint ? movingArtwork : idleArtwork;
          frames[index] = catBodyBitmap(
              pose, artwork, tail, true, scale, padding, false, {}, 0, true, 1, false, source, bodyColor, 1, {},
              step.frame
          );
          QVERIFY(frames[index]);
          const auto bounds = bitmapAlphaBounds(frames[index]);
          QVERIFY(bounds.width > 0);
          const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
          QVERIFY(bounds.x >= padding * scale);
          QVERIFY(bounds.x + bounds.width <= (padding + style.canvasWidth) * scale);
          QVERIFY(bounds.y >= padding * scale);
          QVERIFY(bounds.y + bounds.height <= (padding + style.canvasHeight) * scale);
          if (index > 0) {
            QVERIFY2(
                bitmapChangedPixels(frames[index - 1], frames[index]) > 0,
                qPrintable(QStringLiteral("direction=%1 state=%2 phase=%3 scale=%4 sample=%5 previous=%6")
                               .arg(movingToIdle)
                               .arg(static_cast<int>(movingInput.state))
                               .arg(movingInput.phase)
                               .arg(scale)
                               .arg(kCatTransitionReviewSamples[index])
                               .arg(kCatTransitionReviewSamples[index - 1]))
            );
          }
          if (index > 0 && index < frames.size() - 1) {
            QVERIFY(bitmapChangedPixels(frames.front(), frames[index]) > 0);
          }
          if (kCatTransitionReviewSamples[index] >= 0.75) {
            auto withoutMicro = step.frame;
            withoutMicro.micro = {};
            NSBitmapImageRep *base = catBodyBitmap(
                pose, artwork, tail, true, scale, padding, false, {}, 0, true, 1, false, source, bodyColor, 1, {},
                withoutMicro
            );
            QVERIFY(base);
            QCOMPARE(bitmapPremultipliedColorDifferencePixels(base, frames[index]), 0);
            [base release];
          }
        }
        for (size_t index = 1; index < frames.size() - 1; ++index) {
          QVERIFY(bitmapChangedPixels(frames[index], frames.back()) > 0);
        }
        QCOMPARE(bitmapChangedPixels(frames.front(), frames.back()) > 0, true);
        int upperChanges = 0;
        int lowerChanges = 0;
        const NSInteger middleY = frames[0].pixelsHigh / 2;
        for (NSInteger y = 0; y < frames[0].pixelsHigh; ++y) {
          for (NSInteger x = 0; x < frames[0].pixelsWide; ++x) {
            const double difference =
                std::abs([frames[0] colorAtX:x y:y].alphaComponent - [frames[8] colorAtX:x y:y].alphaComponent);
            if (difference <= 0.02) {
              continue;
            }
            if (y < middleY) {
              ++lowerChanges;
            } else {
              ++upperChanges;
            }
          }
        }
        QVERIFY(upperChanges > 0);
        QVERIFY(lowerChanges > 0);
        for (NSBitmapImageRep *frame : frames) {
          [frame release];
        }
        ++rasterCases;
      }
    }
  }
  QCOMPARE(rasterCases, 24);
}

void InputIndicatorGeometryTests::catPoseTransitionKeepsStrongOutlineAtEveryFrame()
{
  const auto movingPose = inputIndicatorCatPose(InputIndicatorMotionState::Walk, 0.25, false);
  const auto movingArtwork = macInputIndicatorCatArtwork(movingPose.artworkFrame);
  const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const auto idleArtwork = macInputIndicatorCatArtwork(idlePose.artworkFrame);
  const InputIndicatorCatIdleTailFrame tail;
  const auto source = deskflow::input::InputIndicatorSource::LatinABC;
  const auto bodyColor = macInputIndicatorBodyColor(source, InputIndicatorTone::Automatic);
  int cases = 0;
  for (const bool movingToIdle : {true, false}) {
    for (const int scale : {1, 5}) {
      const auto movingEndpoint = transitionStepAtSample(movingToIdle ? 0.0 : 1.0, movingToIdle);
      const auto idleEndpoint = transitionStepAtSample(movingToIdle ? 1.0 : 0.0, movingToIdle);
      const auto render = [&](const auto &step, bool includeStroke) {
        const bool moving = step.frame.idleWeight <= 1e-9;
        const auto &pose = moving ? movingPose : idlePose;
        const auto &artwork = moving ? movingArtwork : idleArtwork;
        return catBodyBitmap(
            pose, artwork, tail, true, scale, 4, includeStroke, {}, 0, true, 1, false, source, bodyColor, 1, {},
            step.frame
        );
      };
      NSBitmapImageRep *movingFill = render(movingEndpoint, false);
      NSBitmapImageRep *movingStroke = render(movingEndpoint, true);
      NSBitmapImageRep *idleFill = render(idleEndpoint, false);
      NSBitmapImageRep *idleStroke = render(idleEndpoint, true);
      QVERIFY(movingFill);
      QVERIFY(movingStroke);
      QVERIFY(idleFill);
      QVERIFY(idleStroke);
      const auto movingMetrics = catOutlineMetrics(movingFill, movingStroke);
      const auto idleMetrics = catOutlineMetrics(idleFill, idleStroke);
      const double minimumP10 = std::min(movingMetrics.p10Alpha, idleMetrics.p10Alpha);
      const double minimumThickness = std::min(movingMetrics.thicknessRatio, idleMetrics.thicknessRatio);
      const double maximumThickness = std::max(movingMetrics.thicknessRatio, idleMetrics.thicknessRatio);
      [movingFill release];
      [movingStroke release];
      [idleFill release];
      [idleStroke release];

      for (const double sample : kCatTransitionReviewSamples) {
        const auto step = transitionStepAtSample(sample, movingToIdle);
        NSBitmapImageRep *fill = render(step, false);
        NSBitmapImageRep *stroke = render(step, true);
        QVERIFY(fill);
        QVERIFY(stroke);
        const auto metrics = catOutlineMetrics(fill, stroke);
        const QString context = QStringLiteral(
                                    "direction=%1 sample=%2 scale=%3 p10=%4 endpointP10=%5 thickness=%6 "
                                    "endpointThickness=%7-%8 components=%9"
        )
                                    .arg(movingToIdle)
                                    .arg(sample)
                                    .arg(scale)
                                    .arg(metrics.p10Alpha)
                                    .arg(minimumP10)
                                    .arg(metrics.thicknessRatio)
                                    .arg(minimumThickness)
                                    .arg(maximumThickness)
                                    .arg(metrics.connectedComponents);
        QVERIFY2(metrics.p10Alpha >= minimumP10 - 0.02, qPrintable(context));
        QVERIFY2(metrics.thicknessRatio >= minimumThickness * 0.90, qPrintable(context));
        QVERIFY2(metrics.thicknessRatio <= maximumThickness * 1.35, qPrintable(context));
        QCOMPARE(metrics.connectedComponents, 1);
        [fill release];
        [stroke release];
        ++cases;
      }
    }
  }
  QCOMPARE(cases, 56);
}

void InputIndicatorGeometryTests::catPoseTransitionKeepsGlyphInsideAndPanelAnchored()
{
  using Source = deskflow::input::InputIndicatorSource;
  const auto movingPose = inputIndicatorCatPose(InputIndicatorMotionState::Walk, 0.25, false);
  const auto movingArtwork = macInputIndicatorCatArtwork(movingPose.artworkFrame);
  const auto idlePose = inputIndicatorCatPose(InputIndicatorMotionState::Idle, 0, false);
  const auto idleArtwork = macInputIndicatorCatArtwork(idlePose.artworkFrame);
  const InputIndicatorCatIdleTailFrame tail;
  const Source sources[] = {
      Source::LatinABC,
      Source::Korean2Set,
  };
  const bool facings[] = {true, false};
  const double headings[] = {
      0, M_PI / 4, M_PI / 2, 3 * M_PI / 4, M_PI, 5 * M_PI / 4, 3 * M_PI / 2, 7 * M_PI / 4,
  };
  int cases = 0;
  for (const bool movingToIdle : {true, false}) {
    for (const double sample : kCatTransitionReviewSamples) {
      const auto step = transitionStepAtSample(sample, movingToIdle);
      const double weight = step.frame.idleWeight;
      const bool showMoving = weight <= 1e-9;
      const auto &pose = showMoving ? movingPose : idlePose;
      const auto &artwork = showMoving ? movingArtwork : idleArtwork;
      const auto &transition = step.frame;
      for (const auto source : sources) {
        for (const bool facesRight : facings) {
          for (const double heading : headings) {
            NSBitmapImageRep *body = catBodyBitmap(
                pose, artwork, tail, facesRight, 5, 4, false, {}, heading, true, 1, false, source,
                macInputIndicatorBodyColor(source, InputIndicatorTone::Automatic), 1, {}, transition
            );
            NSBitmapImageRep *glyph = catGlyphBitmap(
                pose, movingToIdle ? InputIndicatorMotionState::Idle : InputIndicatorMotionState::Walk, facesRight, 5,
                4, source, heading, true, 1, transition
            );
            QVERIFY(body);
            QVERIFY(glyph);
            const auto bounds = bitmapAlphaBounds(body);
            QVERIFY(bounds.width > 0);
            const auto style = macInputIndicatorPanelStyle(InputIndicatorCompanion::Cat);
            QVERIFY(bounds.x >= 4 * 5);
            QVERIFY(bounds.x + bounds.width <= (4 + style.canvasWidth) * 5);
            QVERIFY(bounds.y >= 4 * 5);
            QVERIFY(bounds.y + bounds.height <= (4 + style.canvasHeight) * 5);
            for (NSInteger y = 0; y < glyph.pixelsHigh; ++y) {
              for (NSInteger x = 0; x < glyph.pixelsWide; ++x) {
                if ([glyph colorAtX:x y:y].alphaComponent <= 0.02) {
                  continue;
                }
                QVERIFY2(
                    [body colorAtX:x y:y].alphaComponent > 0.02,
                    qPrintable(QStringLiteral("direction=%1 weight=%2 source=%3 facing=%4 heading=%5 glyph=(%6,%7)")
                                   .arg(movingToIdle)
                                   .arg(weight)
                                   .arg(static_cast<int>(source))
                                   .arg(facesRight)
                                   .arg(heading)
                                   .arg(x)
                                   .arg(y))
                );
              }
            }
            [glyph release];
            [body release];
            ++cases;
          }
        }
      }
    }
  }
  QCOMPARE(cases, 896);
}

void InputIndicatorGeometryTests::catPanelPoseTransitionReversesAtSameAnchor()
{
  using Clock = std::chrono::steady_clock;
  const auto fixedCursor = fixedPanelTestPointer();
  InputIndicatorTarget target{
      .point =
          {
              .x = fixedCursor.x,
              .y = fixedCursor.y,
          },
      .kind = InputIndicatorTargetKind::Pointer,
  };
  Clock::time_point now{};
  MacInputIndicatorPanel panel({}, [&target] { return target; }, [&now] { return now; });
  const MacInputIndicatorPanelOptions options{
      .source = deskflow::input::InputIndicatorSource::LatinABC,
      .companion = InputIndicatorCompanion::Cat,
      .idleGrowthMaxScale = 1.0,
  };
  QVERIFY(panel.show(options));
  NSView *const view = catPanelView();
  QVERIFY(view);
  NSWindow *const window = view.window;
  QVERIFY(window);
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroActive"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroCanonicalProgress"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroPawHaunch"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroUpperTurn"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroHeadAlign"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroLocalProgress"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroQuarter"));
  QVERIFY(class_getProperty([view class], "catPoseTransitionMicroSubphase"));
  const auto origin = [window] {
    return InputIndicatorPoint{
        .x = window.frame.origin.x,
        .y = window.frame.origin.y,
    };
  };
  QCOMPARE(std::lround(view.bounds.size.width), 49L);
  QCOMPARE(std::lround(view.bounds.size.height), 49L);
  QCOMPARE([[view valueForKey:@"catPoseTransitionActive"] boolValue], false);
  QCOMPARE([[view valueForKey:@"catPoseTransitionIdleWeight"] doubleValue], 1.0);

  NSRect containingScreen;
  bool foundScreen = false;
  for (NSScreen *screen in NSScreen.screens) {
    if (NSPointInRect(fixedCursor, screen.frame)) {
      containingScreen = screen.frame;
      foundScreen = true;
      break;
    }
  }
  QVERIFY(foundScreen);
  const double targetJump = fixedCursor.x < NSMidX(containingScreen) ? 12.0 : -12.0;
  target.point.x += targetJump;

  constexpr double maximumStep = 5.760001;
  const double coordinateTolerance = 0.5 * std::sqrt(2.0);
  InputIndicatorPoint previousOrigin = origin();
  bool sawMovingTransition = false;
  bool sawMicroMotion = false;
  bool sawReversal = false;
  bool completed = false;
  bool previousTargetIdle = true;
  double previousWeight = 1.0;
  double previousMicroCanonical = 0;
  double previousMicroPawHaunch = 0;
  double previousMicroUpperTurn = 0;
  double previousMicroHeadAlign = 0;
  for (int tick = 0; tick < 100; ++tick) {
    now += std::chrono::milliseconds(8);
    const auto step = panel.move(options.position);
    QVERIFY(step.visible);
    QVERIFY(!step.reducedMotion);
    QCOMPARE(catPanelView(), view);
    QCOMPARE(view.window, window);
    QCOMPARE(std::lround(view.bounds.size.width), 49L);
    QCOMPARE(std::lround(view.bounds.size.height), 49L);
    QCOMPARE([[view valueForKey:@"idleGrowthScale"] doubleValue], 1.0);

    const bool active = [[view valueForKey:@"catPoseTransitionActive"] boolValue];
    const bool targetIdle = [[view valueForKey:@"catPoseTransitionTargetIdle"] boolValue];
    const double weight = [[view valueForKey:@"catPoseTransitionIdleWeight"] doubleValue];
    const bool microActive = [[view valueForKey:@"catPoseTransitionMicroActive"] boolValue];
    const double microCanonical = [[view valueForKey:@"catPoseTransitionMicroCanonicalProgress"] doubleValue];
    const double microLocal = [[view valueForKey:@"catPoseTransitionMicroLocalProgress"] doubleValue];
    const double microPawHaunch = [[view valueForKey:@"catPoseTransitionMicroPawHaunch"] doubleValue];
    const double microUpperTurn = [[view valueForKey:@"catPoseTransitionMicroUpperTurn"] doubleValue];
    const double microHeadAlign = [[view valueForKey:@"catPoseTransitionMicroHeadAlign"] doubleValue];
    QVERIFY(std::isfinite(microCanonical));
    QVERIFY(std::isfinite(microLocal));
    QVERIFY(std::isfinite(microPawHaunch));
    QVERIFY(std::isfinite(microUpperTurn));
    QVERIFY(std::isfinite(microHeadAlign));
    const auto currentOrigin = origin();
    const double originStep = std::hypot(currentOrigin.x - previousOrigin.x, currentOrigin.y - previousOrigin.y);
    QVERIFY(originStep <= maximumStep + coordinateTolerance);
    if (targetIdle) {
      QVERIFY(originStep <= coordinateTolerance);
    }
    if (active) {
      QCOMPARE(step.frameIntervalMilliseconds, 8);
      if (!targetIdle) {
        sawMovingTransition = true;
      } else {
        QVERIFY(![[view valueForKey:@"catIdleTailActive"] boolValue]);
        QVERIFY(![[view valueForKey:@"catIdleLookBackActive"] boolValue]);
      }
      if (microActive) {
        sawMicroMotion = true;
        QVERIFY(std::abs(microPawHaunch) > 1e-9 || std::abs(microUpperTurn) > 1e-9 || std::abs(microHeadAlign) > 1e-9);
      }
    }
    if (!previousTargetIdle && targetIdle) {
      sawReversal = true;
      QVERIFY(active);
      QVERIFY(std::abs(weight - previousWeight) < 0.05);
      QVERIFY(std::abs(microCanonical - previousMicroCanonical) < 0.10);
      QVERIFY(std::abs(microPawHaunch - previousMicroPawHaunch) < 0.50);
      QVERIFY(std::abs(microUpperTurn - previousMicroUpperTurn) < 0.50);
      QVERIFY(std::abs(microHeadAlign - previousMicroHeadAlign) < 0.50);
    }
    if (sawReversal && targetIdle && !active) {
      completed = true;
      QCOMPARE(weight, 1.0);
      QVERIFY(!microActive);
      QCOMPARE(microPawHaunch, 0.0);
      QCOMPARE(microUpperTurn, 0.0);
      QCOMPARE(microHeadAlign, 0.0);
      QCOMPARE(step.frameIntervalMilliseconds, 75);
      QVERIFY(originStep <= coordinateTolerance);
      break;
    }
    previousOrigin = currentOrigin;
    previousTargetIdle = targetIdle;
    previousWeight = weight;
    previousMicroCanonical = microCanonical;
    previousMicroPawHaunch = microPawHaunch;
    previousMicroUpperTurn = microUpperTurn;
    previousMicroHeadAlign = microHeadAlign;
  }
  QVERIFY(sawMicroMotion);
  QVERIFY(sawMovingTransition);
  QVERIFY(sawReversal);
  QVERIFY(completed);

  target.point.x -= targetJump;
  now += std::chrono::milliseconds(8);
  const auto movingAgain = panel.move(options.position);
  QVERIFY(movingAgain.visible);
  QVERIFY([[view valueForKey:@"catPoseTransitionActive"] boolValue]);
  const auto beforeStartle = origin();
  MacInputIndicatorPanelOptions korean = options;
  korean.source = deskflow::input::InputIndicatorSource::Korean2Set;
  QVERIFY(panel.show(korean));
  QCOMPARE(catPanelView(), view);
  QCOMPARE(view.window, window);
  QVERIFY(![[view valueForKey:@"catPoseTransitionActive"] boolValue]);
  QVERIFY(![[view valueForKey:@"catPoseTransitionMicroActive"] boolValue]);
  QCOMPARE([[view valueForKey:@"catPoseTransitionMicroPawHaunch"] doubleValue], 0.0);
  QCOMPARE([[view valueForKey:@"catPoseTransitionMicroUpperTurn"] doubleValue], 0.0);
  QCOMPARE([[view valueForKey:@"catPoseTransitionMicroHeadAlign"] doubleValue], 0.0);
  QCOMPARE([[view valueForKey:@"catPoseTransitionIdleWeight"] doubleValue], 0.0);
  QVERIFY(![[view valueForKey:@"catPoseTransitionTargetIdle"] boolValue]);
  QVERIFY([[view valueForKey:@"catStartleActive"] boolValue]);
  const auto afterStartle = origin();
  QVERIFY(std::hypot(afterStartle.x - beforeStartle.x, afterStartle.y - beforeStartle.y) <= coordinateTolerance);
}

void InputIndicatorGeometryTests::companionMotionFrameIntervalsStayLowDuty()
{
  QCOMPARE(
      inputIndicatorMotionFrameInterval(
          InputIndicatorMotionState::Idle, false
      ),
      75
  );
  QCOMPARE(
      inputIndicatorMotionFrameInterval(
          InputIndicatorMotionState::Walk, false
      ),
      8
  );
  QCOMPARE(
      inputIndicatorMotionFrameInterval(
          InputIndicatorMotionState::Run, false
      ),
      8
  );
  QCOMPARE(
      inputIndicatorMotionFrameInterval(
          InputIndicatorMotionState::Idle, true
      ),
      0
  );
  QCOMPARE(
      inputIndicatorMotionFrameInterval(
          InputIndicatorMotionState::Run, true
      ),
      0
  );
}

void InputIndicatorGeometryTests::followerCatchesUpWithoutOvershoot()
{
  const auto first = followInputIndicator(
      {.x = 0, .y = 0}, {.x = 10, .y = 0}, 0.5, 18
  );
  QVERIFY(first);
  QCOMPARE(first->x, 5.0);
  QCOMPARE(first->y, 0.0);

  auto current = *first;
  current = *followInputIndicator(
      current, {.x = 10, .y = 0}, 0.5, 18
  );
  QCOMPARE(current.x, 7.5);
  current = *followInputIndicator(
      current, {.x = 10, .y = 0}, 0.5, 18
  );
  QCOMPARE(current.x, 8.75);
  QVERIFY(current.x <= 10.0);

  const auto approachingFromAhead = followInputIndicator(
      {.x = 12, .y = 0}, {.x = 10, .y = 0}, 0.5, 18
  );
  QVERIFY(approachingFromAhead);
  QCOMPARE(approachingFromAhead->x, 11.0);
  QVERIFY(approachingFromAhead->x >= 10.0);
}

void InputIndicatorGeometryTests::followerCapsTrailingLag()
{
  const auto result = followInputIndicator(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, 0.5, 18
  );

  QVERIFY(result);
  QCOMPARE(result->x, 82.0);
  QCOMPARE(result->y, 0.0);
}

void InputIndicatorGeometryTests::followerRejectsInvalidInput()
{
  const auto nan = std::numeric_limits<double>::quiet_NaN();

  QVERIFY(!followInputIndicator(
      {.x = nan, .y = 0}, {.x = 10, .y = 0}, 0.5, 18
  ));
  QVERIFY(!followInputIndicator(
      {.x = 0, .y = 0}, {.x = 10, .y = nan}, 0.5, 18
  ));
  QVERIFY(!followInputIndicator(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, 0, 18
  ));
  QVERIFY(!followInputIndicator(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, -0.1, 18
  ));
  QVERIFY(!followInputIndicator(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, 1.1, 18
  ));
  QVERIFY(!followInputIndicator(
      {.x = 0, .y = 0}, {.x = 100, .y = 0}, 0.5, -1
  ));
}

QTEST_MAIN(InputIndicatorGeometryTests)
