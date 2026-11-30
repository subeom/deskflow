/*
 * Deskflow -- mouse and keyboard sharing utility
 * SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
 * SPDX-License-Identifier: GPL-2.0-only WITH LicenseRef-OpenSSL-Exception
 */

#include "WindowsInputIndicatorPanel.h"

#include "MacInputIndicatorCatArtwork.h"
#include "MacInputIndicatorCompanionArtwork.h"

#include <QCursor>
#include <QFont>
#include <QFontMetricsF>
#include <QGuiApplication>
#include <QPainter>
#include <QPainterPath>
#include <QScreen>
#include <QWidget>

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <Windows.h>
#ifdef far
#undef far
#endif
#ifdef near
#undef near
#endif

#include <algorithm>
#include <cmath>
#include <utility>

namespace deskflow::gui::input {

namespace {

constexpr double kSettledDistance = 0.25;
constexpr int kMinimumGlyphPixelSize = 5;
QString indicatorLabel(deskflow::input::InputIndicatorSource source)
{
  switch (source) {
  case deskflow::input::InputIndicatorSource::LatinABC:
    return QStringLiteral("A");
  case deskflow::input::InputIndicatorSource::Korean2Set:
    return QString(QChar(0xD55C));
  case deskflow::input::InputIndicatorSource::Unknown:
    return {};
  }
  return {};
}

QColor indicatorColor(MacInputIndicatorRgb color, double opacity)
{
  return QColor::fromRgbF(color.red, color.green, color.blue, std::clamp(opacity, 0.0, 1.0));
}

double distance(InputIndicatorPoint point)
{
  return std::hypot(point.x, point.y);
}

bool reducedMotion()
{
  BOOL animationsEnabled = TRUE;
  if (!SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animationsEnabled, 0)) {
    return true;
  }
  return animationsEnabled == FALSE;
}

InputIndicatorPoint windowsPointerTarget()
{
  const auto point = QCursor::pos();
  return {
      .x = static_cast<double>(point.x()),
      .y = -static_cast<double>(point.y()),
  };
}

std::vector<InputIndicatorRect> screenRects()
{
  std::vector<InputIndicatorRect> result;
  const auto screens = QGuiApplication::screens();
  result.reserve(screens.size());
  for (const auto *screen : screens) {
    const auto geometry = screen->geometry();
    result.push_back({
        .x = static_cast<double>(geometry.x()),
        .y = -static_cast<double>(geometry.y() + geometry.height()),
        .width = static_cast<double>(geometry.width()),
        .height = static_cast<double>(geometry.height()),
    });
  }
  return result;
}

bool foregroundOccupiesMonitor()
{
  const HWND foreground = GetForegroundWindow();
  if (!foreground || !IsWindowVisible(foreground)) {
    return false;
  }
  RECT window{};
  MONITORINFO monitor{sizeof(MONITORINFO)};
  const HMONITOR screen = MonitorFromWindow(foreground, MONITOR_DEFAULTTONEAREST);
  return GetWindowRect(foreground, &window) && screen && GetMonitorInfoW(screen, &monitor) &&
         EqualRect(&window, &monitor.rcMonitor);
}

template <class Deform>
QPainterPath makeArtworkPath(std::span<const MacInputIndicatorCatPathCommand> commands, Deform deform)
{
  QPainterPath path;
  for (const auto &command : commands) {
    switch (command.type) {
    case MacInputIndicatorCatPathCommandType::Move: {
      const auto point = deform(command.x1, command.y1);
      path.moveTo(point.x, point.y);
      break;
    }
    case MacInputIndicatorCatPathCommandType::Line: {
      const auto point = deform(command.x1, command.y1);
      path.lineTo(point.x, point.y);
      break;
    }
    case MacInputIndicatorCatPathCommandType::Cubic: {
      const auto control1 = deform(command.x1, command.y1);
      const auto control2 = deform(command.x2, command.y2);
      const auto point = deform(command.x3, command.y3);
      path.cubicTo(control1.x, control1.y, control2.x, control2.y, point.x, point.y);
      break;
    }
    case MacInputIndicatorCatPathCommandType::Close:
      path.closeSubpath();
      break;
    }
  }
  return path;
}

QPainterPath makeCompanionPath(
    InputIndicatorCompanion companion, std::span<const MacInputIndicatorCatPathCommand> commands,
    InputIndicatorMotionState motionState, double motionPhase, const InputIndicatorCompanionIdleFrame &idleFrame,
    const InputIndicatorCompanionStartleFrame &startleFrame, bool facesRight, double facingScaleX,
    double bodyHeadingRadians
)
{
  return makeArtworkPath(
      commands, [companion, motionState, motionPhase, &idleFrame, &startleFrame, facesRight, facingScaleX,
                 bodyHeadingRadians](double x, double y) {
        const auto animated = inputIndicatorCompanionArtworkPoint(
            companion, {.x = x, .y = y}, motionState, motionPhase, idleFrame, startleFrame
        );
        return inputIndicatorCompanionBodyPoint(companion, animated, facesRight, facingScaleX, bodyHeadingRadians);
      }
  );
}

QPainterPath makeCatFarPath(
    std::span<const MacInputIndicatorCatPathCommand> commands, const InputIndicatorCatStartleFrame &startleFrame,
    bool facesRight, double facingScaleX, double bodyHeadingRadians
)
{
  return makeArtworkPath(commands, [&startleFrame, facesRight, facingScaleX, bodyHeadingRadians](double x, double y) {
    const auto startlePoint = inputIndicatorCatStartlePoint({.x = x, .y = y}, startleFrame, false);
    return inputIndicatorCatBodyPoint(startlePoint, facesRight, facingScaleX, bodyHeadingRadians);
  });
}

QPainterPath makeCatNearPath(
    const InputIndicatorCatPose &pose, std::span<const MacInputIndicatorCatPathCommand> commands,
    const InputIndicatorCatIdleTailFrame &tailFrame, const InputIndicatorCatStartleFrame &startleFrame, bool facesRight,
    double facingScaleX, double bodyHeadingRadians
)
{
  return makeArtworkPath(
      commands, [&pose, &tailFrame, &startleFrame, facesRight, facingScaleX, bodyHeadingRadians](double x, double y) {
        const auto facePoint =
            inputIndicatorCatRoundedFacePoint({.x = x, .y = y}, pose.headBounds, pose.innerLanguageBounds);
        const auto torsoPoint = inputIndicatorCatTorsoPoint(pose, facePoint);
        const auto tailPoint = inputIndicatorCatIdleTailPoint(torsoPoint, tailFrame);
        const auto startlePoint = inputIndicatorCatStartlePoint(tailPoint, startleFrame, true);
        return inputIndicatorCatBodyPoint(startlePoint, facesRight, facingScaleX, bodyHeadingRadians);
      }
  );
}

QTransform artworkTransform(
    const MacInputIndicatorPanelStyle &style, double idleScale, int baseScalePercent, double canvasHeight
)
{
  const auto displayOrigin = macInputIndicatorDisplayPoint({}, idleScale, baseScalePercent);
  QTransform transform;
  transform.translate(displayOrigin.x + style.canvasOffsetX, canvasHeight - (displayOrigin.y + style.canvasOffsetY));
  transform.scale(style.visualScale, -style.visualScale);
  return transform;
}

QRectF transformedRect(const QTransform &transform, const InputIndicatorRect &rect)
{
  return transform.mapRect(QRectF(rect.x, rect.y, rect.width, rect.height));
}

void fillSilhouette(QPainter &painter, const QPainterPath &path, const QColor &fill, const QColor &edge)
{
  QPen pen(edge, 0.55);
  pen.setJoinStyle(Qt::RoundJoin);
  painter.setPen(pen);
  painter.setBrush(fill);
  painter.drawPath(path);
}

void drawHalo(
    QPainter &painter, const QPainterPath &silhouette, bool motionReduced,
    const InputIndicatorCompanionStartleFrame &startleFrame, deskflow::input::InputIndicatorSource reactionSource,
    InputIndicatorTone tone, MacInputIndicatorRenderAlpha alpha
)
{
  if (motionReduced || !startleFrame.active || startleFrame.haloAlpha <= 0) {
    return;
  }
  QTransform haloTransform;
  haloTransform.translate(15, 14);
  haloTransform.scale(startleFrame.haloScale, startleFrame.haloScale);
  haloTransform.translate(-15, -14);
  const auto haloPath = haloTransform.map(silhouette);
  const auto color =
      indicatorColor(macInputIndicatorGlyphColor(reactionSource, tone), alpha.detail * startleFrame.haloAlpha);
  painter.setPen(QPen(color, 1.6));
  painter.setBrush(color);
  painter.drawPath(haloPath);
}

QPainterPath companionSilhouette(
    InputIndicatorCompanion companion, InputIndicatorMotionState motionState, double motionPhase, bool motionReduced,
    bool facesRight, double facingScaleX, double bodyHeadingRadians, const InputIndicatorCompanionIdleFrame &idleFrame,
    const InputIndicatorCatIdleTailFrame &catTailFrame, const InputIndicatorCatStartleFrame &catStartleFrame
)
{
  if (companion == InputIndicatorCompanion::Cat) {
    const auto pose = inputIndicatorCatPose(
        motionState, motionState == InputIndicatorMotionState::Idle ? 0 : motionPhase, motionReduced
    );
    const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
    const auto farPath = makeCatFarPath(artwork.far, catStartleFrame, facesRight, facingScaleX, bodyHeadingRadians);
    const auto nearPath = makeCatNearPath(
        pose, artwork.near, catTailFrame, catStartleFrame, facesRight, facingScaleX, bodyHeadingRadians
    );
    QPainterPath silhouette = farPath;
    silhouette.addPath(nearPath);
    return silhouette;
  }
  const auto startleFrame = InputIndicatorCompanionStartleFrame{
      .active = catStartleFrame.active,
      .progress = catStartleFrame.progress,
      .recoilOffsetX = catStartleFrame.recoilOffsetX,
      .horizontalScale = catStartleFrame.horizontalScale,
      .dorsalLift = catStartleFrame.dorsalLift,
      .haloScale = catStartleFrame.haloScale,
      .haloAlpha = catStartleFrame.haloAlpha,
  };
  if (companion == InputIndicatorCompanion::Dog) {
    return makeCompanionPath(
        companion, macInputIndicatorDogArtwork().silhouette, motionState, motionPhase, idleFrame, startleFrame,
        facesRight, facingScaleX, bodyHeadingRadians
    );
  }
  return makeCompanionPath(
      companion, macInputIndicatorTurtleArtwork().silhouette, motionState, motionPhase, idleFrame, startleFrame,
      facesRight, facingScaleX, bodyHeadingRadians
  );
}

struct ViewRenderState
{
  InputIndicatorCompanion companion = InputIndicatorCompanion::Cat;
  deskflow::input::InputIndicatorSource source = deskflow::input::InputIndicatorSource::Unknown;
  deskflow::input::InputIndicatorSource previousSource = deskflow::input::InputIndicatorSource::Unknown;
  InputIndicatorTone tone = InputIndicatorTone::Automatic;
  int opacityPercent = 65;
  double transitionProgress = 1;
  double idleGrowthScale = 1;
  int baseScalePercent = kInputIndicatorBaseScaleDefaultPercent;
  InputIndicatorMotionState motionState = InputIndicatorMotionState::Idle;
  double motionPhase = 0;
  double motionX = 0;
  double motionY = 0;
  bool reducedMotion = false;
  bool facesRight = true;
  double facingScaleX = 1;
  double bodyHeadingRadians = 0;
  InputIndicatorCompanionIdleFrame idleFrame;
  InputIndicatorCatIdleTailFrame idleTailFrame;
  InputIndicatorCatStartleFrame startleFrame;
  deskflow::input::InputIndicatorSource reactionSource = deskflow::input::InputIndicatorSource::Unknown;
};

class InputIndicatorView : public QWidget
{
public:
  InputIndicatorView()
  {
    setAttribute(Qt::WA_TranslucentBackground);
    setAttribute(Qt::WA_ShowWithoutActivating);
    setAttribute(Qt::WA_TransparentForMouseEvents);
    setAttribute(Qt::WA_NoSystemBackground);
    setWindowFlags(
        Qt::Tool | Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint | Qt::BypassWindowManagerHint |
        Qt::WindowDoesNotAcceptFocus | Qt::WindowTransparentForInput
    );
    setFocusPolicy(Qt::NoFocus);
  }

  ViewRenderState state;

protected:
  void paintEvent(QPaintEvent *) override;
  void showEvent(QShowEvent *) override;
};

void InputIndicatorView::showEvent(QShowEvent *event)
{
  QWidget::showEvent(event);
  auto *window = reinterpret_cast<HWND>(winId());
  auto style = GetWindowLongPtrW(window, GWL_EXSTYLE);
  SetWindowLongPtrW(window, GWL_EXSTYLE, style | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT);
  SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}

void drawLanguageGlyph(
    QPainter &painter, const ViewRenderState &state, const QTransform &transform, const QPainterPath &labelSilhouette,
    InputIndicatorRect labelBounds, double idleScale, int baseScalePercent
)
{
  const auto previous = state.previousSource;
  const auto current = state.source;
  const auto paintLabel = [&painter, &state, transform, &labelSilhouette, labelBounds,
                           idleScale, baseScalePercent](deskflow::input::InputIndicatorSource source, double alpha) {
    const auto text = indicatorLabel(source);
    if (text.isEmpty() || alpha <= 0) {
      return;
    }
    auto preference =
        macInputIndicatorDisplayLabelPreference(source, state.motionState, idleScale, baseScalePercent);
    const auto labelRect = transformedRect(transform, labelBounds);
    QFont font = painter.font();
    font.setWeight(QFont::DemiBold);
    font.setPixelSize(std::max(
        kMinimumGlyphPixelSize, static_cast<int>(std::ceil(preference.pointSize))
    ));
    QFontMetricsF metrics(font);
    for (int attempt = 0;
         attempt < 5 && (metrics.horizontalAdvance(text) > labelRect.width() || metrics.height() > labelRect.height());
         ++attempt) {
      const double scale = std::min(
          labelRect.width() / std::max(metrics.horizontalAdvance(text), 1.0),
          labelRect.height() / std::max(metrics.height(), 1.0)
      );
      font.setPixelSize(std::max(
          std::max(kMinimumGlyphPixelSize, static_cast<int>(std::ceil(preference.minimumPointSize))),
          static_cast<int>(std::ceil(font.pixelSize() * scale))
      ));
      metrics = QFontMetricsF(font);
    }
    const auto renderAlpha = macInputIndicatorRenderAlpha(state.opacityPercent);
    QColor glyph = indicatorColor(macInputIndicatorGlyphColor(source, state.tone), renderAlpha.detail * alpha);
    painter.save();
    painter.resetTransform();
    painter.setClipPath(labelSilhouette);
    painter.setClipRect(labelRect);
    painter.setPen(glyph);
    painter.setFont(font);
    painter.drawText(labelRect, Qt::AlignCenter, text);
    painter.restore();
  };
  if (previous != current) {
    paintLabel(previous, 1.0 - state.transitionProgress);
  }
  paintLabel(current, previous == current ? 1.0 : state.transitionProgress);
}

void InputIndicatorView::paintEvent(QPaintEvent *)
{
  QPainter painter(this);
  painter.setRenderHint(QPainter::Antialiasing);
  painter.setRenderHint(QPainter::TextAntialiasing);
  painter.setCompositionMode(QPainter::CompositionMode_SourceOver);
  painter.setPen(Qt::NoPen);
  painter.setBrush(Qt::NoBrush);

  const double idleScale = std::clamp(state.idleGrowthScale, 1.0, kInputIndicatorIdleGrowthMaximumScale);
  const auto style = macInputIndicatorPanelStyle(state.companion, idleScale, state.baseScalePercent);
  const auto transform = artworkTransform(style, idleScale, state.baseScalePercent, height());
  painter.save();
  painter.setTransform(transform);

  const auto model = macInputIndicatorRenderModel(state.companion);
  InputIndicatorRect logicalLanguageBounds = model.languageBounds;
  QPainterPath labelSilhouette;
  QPainterPath silhouette;
  const auto renderAlpha = macInputIndicatorRenderAlpha(state.opacityPercent);
  const auto previousColor = macInputIndicatorBodyColor(state.previousSource, state.tone);
  const auto currentColor = macInputIndicatorBodyColor(state.source, state.tone);
  const auto bodyColor = macInputIndicatorBlendColor(previousColor, currentColor, state.transitionProgress);
  const auto fill = indicatorColor(bodyColor, renderAlpha.body);
  const auto edge = indicatorColor(macInputIndicatorColorModel(state.tone).edge, renderAlpha.body);

  const auto startle = InputIndicatorCompanionStartleFrame{
      .active = state.startleFrame.active,
      .progress = state.startleFrame.progress,
      .recoilOffsetX = state.startleFrame.recoilOffsetX,
      .horizontalScale = state.startleFrame.horizontalScale,
      .dorsalLift = state.startleFrame.dorsalLift,
      .haloScale = state.startleFrame.haloScale,
      .haloAlpha = state.startleFrame.haloAlpha,
  };

  if (state.companion == InputIndicatorCompanion::Cat) {
    const auto pose = inputIndicatorCatPose(
        state.motionState, state.motionState == InputIndicatorMotionState::Idle ? 0 : state.motionPhase,
        state.reducedMotion
    );
    const auto artwork = macInputIndicatorCatArtwork(pose.artworkFrame);
    const auto farPath =
        makeCatFarPath(artwork.far, state.startleFrame, state.facesRight, state.facingScaleX, state.bodyHeadingRadians);
    const auto nearPath = makeCatNearPath(
        pose, artwork.near, state.idleTailFrame, state.startleFrame, state.facesRight, state.facingScaleX,
        state.bodyHeadingRadians
    );
    silhouette = farPath;
    silhouette.addPath(nearPath);
    labelSilhouette = nearPath;
    logicalLanguageBounds = pose.innerLanguageBounds;
    drawHalo(painter, silhouette, state.reducedMotion, startle, state.reactionSource, state.tone, renderAlpha);
    const auto farFill = indicatorColor(
        macInputIndicatorBlendColor(bodyColor, macInputIndicatorColorModel(state.tone).edge, 0.18), renderAlpha.body
    );
    fillSilhouette(painter, farPath, farFill, edge);
    fillSilhouette(painter, nearPath, fill, edge);
  } else {
    silhouette = companionSilhouette(
        state.companion, state.motionState, state.motionPhase, state.reducedMotion, state.facesRight,
        state.facingScaleX, state.bodyHeadingRadians, state.idleFrame, state.idleTailFrame, state.startleFrame
    );
    labelSilhouette = silhouette;
    if (state.companion == InputIndicatorCompanion::Dog) {
      logicalLanguageBounds = macInputIndicatorDogArtwork().innerLanguageBounds;
    } else {
      logicalLanguageBounds = macInputIndicatorTurtleArtwork().innerLanguageBounds;
    }
    drawHalo(painter, silhouette, state.reducedMotion, startle, state.reactionSource, state.tone, renderAlpha);
    fillSilhouette(painter, silhouette, fill, edge);
  }
  painter.restore();

  const InputIndicatorPoint labelCenter{
      .x = logicalLanguageBounds.x + logicalLanguageBounds.width / 2.0,
      .y = logicalLanguageBounds.y + logicalLanguageBounds.height / 2.0,
  };
  const auto transformedLabelCenter = inputIndicatorCompanionBodyPoint(
      state.companion, labelCenter, state.facesRight, state.facingScaleX, state.bodyHeadingRadians
  );
  logicalLanguageBounds.x = transformedLabelCenter.x - logicalLanguageBounds.width / 2.0;
  logicalLanguageBounds.y = transformedLabelCenter.y - logicalLanguageBounds.height / 2.0;
  drawLanguageGlyph(
      painter, state, transform, transform.map(labelSilhouette), logicalLanguageBounds, idleScale,
      state.baseScalePercent
  );
}

} // namespace

struct WindowsInputIndicatorPanel::Impl
{
  explicit Impl(
      std::function<void()> invalidated,
      TargetLocation target,
      Clock panelClock,
      ScreenLocations panelScreenLocations
  )
      : presentationInvalidated(std::move(invalidated)),
        targetLocation(
            target ? std::move(target)
                   : [] {
                       return InputIndicatorTarget{
                           .point =
                               windowsPointerTarget(),
                           .kind =
                               InputIndicatorTargetKind::
                                   Pointer,
                       };
                     }
        ),
        screenLocations(
            panelScreenLocations ? std::move(panelScreenLocations) : [] { return screenRects(); }
        ),
        clock(
            panelClock
                ? std::move(panelClock)
                : [] {
                    return std::chrono::
                        steady_clock::now();
                  }
        )
  {
    const auto initialTime = clock();
    idleTailMotionState = inputIndicatorCompanionIdleMotionInitialState(
        static_cast<std::uint32_t>(
            std::chrono::duration_cast<std::chrono::milliseconds>(initialTime.time_since_epoch()).count()
        )
    );
    animationEpoch = initialTime;
    view.setWindowTitle(QStringLiteral("Deskflow input indicator"));
  }

  std::function<void()> presentationInvalidated;
  TargetLocation targetLocation;
  ScreenLocations screenLocations;
  Clock clock;
  InputIndicatorView view;
  InputIndicatorCompanion companion = InputIndicatorCompanion::Cat;
  deskflow::input::InputIndicatorSource source = deskflow::input::InputIndicatorSource::Unknown;
  deskflow::input::InputIndicatorSource previousSource = deskflow::input::InputIndicatorSource::Unknown;
  std::chrono::steady_clock::time_point transitionStarted;
  std::chrono::steady_clock::time_point motionStateStarted;
  std::chrono::steady_clock::time_point previousTargetTime;
  std::chrono::steady_clock::time_point lastPointerMovement;
  InputIndicatorIdleGrowthState idleGrowthState;
  bool followerInitialized = false;
  bool previousTargetInitialized = false;
  InputIndicatorPoint follower;
  InputIndicatorPoint previousTarget;
  InputIndicatorPoint previousCursor;
  bool previousCursorInitialized = false;
  std::optional<std::size_t> activeScreenIndex;
  std::optional<QRect> lastGeometry;
  InputIndicatorPoint motion;
  InputIndicatorCompanionPursuitState pursuitState;
  double followSpeedMultiplier = 1;
  double idleGrowthMaxScale = kInputIndicatorIdleGrowthMaximumScale;
  int cursorDistancePixels = kInputIndicatorCursorDistanceDefaultPixels;
  int baseScalePercent = kInputIndicatorBaseScaleDefaultPercent;
  bool showOverFullScreen = true;
  bool approachHeadingValid = false;
  double approachHeadingRadians = 0;
  bool facesRight = true;
  bool facingTargetRight = true;
  bool facingTurning = false;
  std::chrono::steady_clock::time_point facingTurnStarted;
  std::chrono::steady_clock::time_point animationEpoch;
  InputIndicatorCompanionSourceStartleState startleState;
  bool idleTailPaused = false;
  double idleTailPauseStartedMilliseconds = 0;
  InputIndicatorMotionState motionState = InputIndicatorMotionState::Idle;
  bool previousReducedMotion = false;
  double catLeanHeadingRadians = 0;
  InputIndicatorCompanionIdleMotionState idleTailMotionState;
};

WindowsInputIndicatorPanel::WindowsInputIndicatorPanel(
    std::function<void()> presentationInvalidated, TargetLocation targetLocation, Clock clock
)
    : WindowsInputIndicatorPanel(
          std::move(presentationInvalidated), std::move(targetLocation), std::move(clock), {}
      )
{
}

WindowsInputIndicatorPanel::WindowsInputIndicatorPanel(
    std::function<void()> presentationInvalidated, TargetLocation targetLocation, Clock clock,
    ScreenLocations screenLocations
)
    : m_impl(std::make_unique<Impl>(
          std::move(presentationInvalidated), std::move(targetLocation), std::move(clock),
          std::move(screenLocations)
      ))
{
}

WindowsInputIndicatorPanel::~WindowsInputIndicatorPanel() = default;

bool WindowsInputIndicatorPanel::show(const InputIndicatorPanelOptions &options)
{
  if (indicatorLabel(options.source).isEmpty()) {
    hide();
    return false;
  }

  const auto previousInputSource = m_impl->source;
  const auto now = m_impl->clock();
  const bool companionChanged = m_impl->companion != options.companion;
  const bool motionReduced = reducedMotion();
  const bool reducedMotionChanged = motionReduced != m_impl->previousReducedMotion;
  m_impl->previousReducedMotion = motionReduced;
  const double animationMilliseconds = std::chrono::duration<double, std::milli>(now - m_impl->animationEpoch).count();
  m_impl->startleState = inputIndicatorCompanionSourceStartleTrigger(
      m_impl->startleState, previousInputSource, options.source, animationMilliseconds, motionReduced
  );
  if (companionChanged) {
    m_impl->idleTailPaused = false;
    m_impl->idleGrowthState = {};
    m_impl->catLeanHeadingRadians = m_impl->facesRight ? 0.0 : M_PI;
  } else if (motionReduced) {
    m_impl->idleGrowthState = {};
  }
  if (companionChanged && m_impl->followerInitialized && !m_impl->pursuitState.initialized) {
    m_impl->pursuitState = {
        .position = m_impl->follower,
        .velocity = {},
        .headingRadians = m_impl->pursuitState.headingRadians,
        .motionState = m_impl->motionState,
        .initialized = true,
    };
  }
  m_impl->companion = options.companion;
  m_impl->previousSource =
      previousInputSource != deskflow::input::InputIndicatorSource::Unknown ? previousInputSource : options.source;
  m_impl->source = options.source;
  m_impl->transitionStarted = now;
  if (!m_impl->followerInitialized || companionChanged || reducedMotionChanged) {
    m_impl->motionStateStarted = now;
    m_impl->previousTargetTime = now;
    m_impl->lastPointerMovement = now;
  }
  if (companionChanged) {
    m_impl->motionState = InputIndicatorMotionState::Idle;
    m_impl->motion = {};
    m_impl->pursuitState.velocity = {};
    m_impl->pursuitState.stoppedMilliseconds = 0;
    m_impl->pursuitState.motionState = InputIndicatorMotionState::Idle;
  }
  m_impl->followSpeedMultiplier = std::clamp(options.followSpeedPercent, 50, 200) / 100.0;
  m_impl->idleGrowthMaxScale = inputIndicatorIdleGrowthMaximumScale(options.idleGrowthMaxScale);
  m_impl->cursorDistancePixels = inputIndicatorCursorDistancePixels(options.cursorDistancePixels);
  m_impl->baseScalePercent = inputIndicatorBaseScalePercent(options.baseScalePercent);
  m_impl->showOverFullScreen = options.showOverFullScreen;

  m_impl->view.state = {
      .companion = options.companion,
      .source = options.source,
      .previousSource = m_impl->previousSource,
      .tone = options.tone,
      .opacityPercent = std::clamp(options.opacityPercent, 60, 100),
      .transitionProgress = 0,
      .idleGrowthScale = m_impl->idleGrowthState.scale,
      .baseScalePercent = m_impl->baseScalePercent,
      .motionState = InputIndicatorMotionState::Idle,
      .motionPhase = 0,
      .motionX = 0,
      .motionY = 0,
      .reducedMotion = motionReduced,
      .facesRight = m_impl->facesRight,
      .facingScaleX = 1,
      .bodyHeadingRadians = 0,
      .reactionSource = m_impl->startleState.latestSource,
  };
  return move(options.position).visible;
}

void WindowsInputIndicatorPanel::setFollowSpeedPercent(int percent)
{
  m_impl->followSpeedMultiplier = std::clamp(percent, 50, 200) / 100.0;
}

void WindowsInputIndicatorPanel::setIdleGrowthMaxScale(double maximumScale)
{
  const double next = inputIndicatorIdleGrowthMaximumScale(maximumScale);
  if (m_impl->idleGrowthMaxScale == next) {
    return;
  }
  m_impl->idleGrowthMaxScale = next;
  if (m_impl->presentationInvalidated) {
    m_impl->presentationInvalidated();
  }
}

void WindowsInputIndicatorPanel::setShowOverFullScreen(bool enabled)
{
  if (m_impl->showOverFullScreen == enabled) {
    return;
  }
  m_impl->showOverFullScreen = enabled;
  if (m_impl->presentationInvalidated) {
    m_impl->presentationInvalidated();
  }
}

InputIndicatorPanelMoveResult WindowsInputIndicatorPanel::move(InputIndicatorPosition position)
{
  if (!m_impl->showOverFullScreen && foregroundOccupiesMonitor()) {
    hide();
    return {};
  }
  const auto now = m_impl->clock();
  const bool motionReduced = reducedMotion();
  if (motionReduced != m_impl->previousReducedMotion) {
    m_impl->previousReducedMotion = motionReduced;
    m_impl->lastPointerMovement = now;
    if (motionReduced) {
      m_impl->idleGrowthState = {};
    }
  }
  const auto style = macInputIndicatorPanelStyle(
      m_impl->companion, m_impl->idleGrowthState.scale, m_impl->baseScalePercent
  );
  const auto targetLocation = m_impl->targetLocation();
  const auto screens = m_impl->screenLocations();
  const auto targetScreenIndex =
      inputIndicatorContainingScreen(targetLocation.point, screens);
  if (!targetScreenIndex || *targetScreenIndex >= screens.size()) {
    if (m_impl->view.isVisible() && m_impl->lastGeometry) {
      m_impl->view.update();
      return {
          .visible = true,
          .animating = true,
          .frameIntervalMilliseconds = 8,
      };
    }
    return {};
  }
  const bool screenChanged =
      m_impl->activeScreenIndex && *m_impl->activeScreenIndex != *targetScreenIndex;
  const InputIndicatorPoint cursorDelta{
      .x = targetLocation.point.x - m_impl->previousCursor.x,
      .y = targetLocation.point.y - m_impl->previousCursor.y,
  };
  const bool cursorMoved = m_impl->previousCursorInitialized && distance(cursorDelta) > kSettledDistance;
  std::optional<double> approachHeading;
  if (position == InputIndicatorPosition::CursorFollowApproach && m_impl->approachHeadingValid &&
      std::isfinite(m_impl->approachHeadingRadians)) {
    approachHeading = m_impl->approachHeadingRadians;
  }
  const auto target = positionInputIndicator(
      targetLocation.point,
      {
          .width = style.width,
          .height = style.height,
      },
      screens, position, m_impl->cursorDistancePixels, style.screenMargin, approachHeading
  );
  if (!target) {
    if (m_impl->view.isVisible() && m_impl->lastGeometry) {
      m_impl->view.update();
      return {
          .visible = true,
          .animating = true,
          .frameIntervalMilliseconds = 8,
      };
    }
    return {};
  }

  const auto transitionElapsed = std::chrono::duration<double, std::milli>(now - m_impl->transitionStarted).count();
  const auto transitionProgress = inputIndicatorTransitionProgress(
      transitionElapsed, style.transitionMilliseconds, motionReduced || m_impl->previousSource == m_impl->source
  );

  double pointerSpeed = 0;
  double pointerDistance = 0;
  double elapsedMilliseconds = 8;
  if (m_impl->previousTargetInitialized) {
    elapsedMilliseconds = std::chrono::duration<double, std::milli>(now - m_impl->previousTargetTime).count();
    const InputIndicatorPoint targetDelta{
        .x = target->x - m_impl->previousTarget.x,
        .y = target->y - m_impl->previousTarget.y,
    };
    pointerDistance = distance(targetDelta);
    if (elapsedMilliseconds > 0 && std::isfinite(elapsedMilliseconds)) {
      pointerSpeed = pointerDistance * 1000.0 / elapsedMilliseconds;
    }
  }
  if (cursorMoved) {
    m_impl->lastPointerMovement = now;
  } else {
    pointerSpeed = 0;
  }
  const double idleMilliseconds = std::chrono::duration<double, std::milli>(now - m_impl->lastPointerMovement).count();
  const double animationMillisecondsAtStart =
      std::chrono::duration<double, std::milli>(now - m_impl->animationEpoch).count();
  const auto idleGrowthStep = inputIndicatorIdleGrowthAdvance(
      m_impl->idleGrowthState, m_impl->companion, idleMilliseconds, animationMillisecondsAtStart, cursorMoved,
      motionReduced, m_impl->idleGrowthMaxScale
  );
  const double idleScale = idleGrowthStep.scale;
  const bool idleScaleChanged = std::abs(idleScale - m_impl->idleGrowthState.scale) > 0.0001;
  m_impl->idleGrowthState = idleGrowthStep.state;
  const auto renderedStyle = macInputIndicatorPanelStyle(
      m_impl->companion, idleScale, m_impl->baseScalePercent
  );
  const auto renderedTarget = idleScaleChanged ? positionInputIndicator(
                                                     targetLocation.point,
                                                     {
                                                         .width = renderedStyle.width,
                                                         .height = renderedStyle.height,
                                                     },
                                                     screens, position, m_impl->cursorDistancePixels,
                                                     renderedStyle.screenMargin, approachHeading
                                                 )
                                               : target;
  if (!renderedTarget) {
    if (m_impl->view.isVisible() && m_impl->lastGeometry) {
      m_impl->view.update();
      return {
          .visible = true,
          .animating = true,
          .frameIntervalMilliseconds = 8,
      };
    }
    return {};
  }
  if (!m_impl->pursuitState.initialized && m_impl->followerInitialized) {
    m_impl->pursuitState.position = m_impl->follower;
    m_impl->pursuitState.initialized = true;
  }
  const bool hadPursuitPosition = m_impl->pursuitState.initialized;
  const auto previousPursuitPosition = m_impl->pursuitState.position;
  const bool initializePursuit = !m_impl->pursuitState.initialized || screenChanged;
  const auto pursuit = inputIndicatorCompanionPursuitAdvance(
      m_impl->pursuitState, {.point = *target, .kind = targetLocation.kind}, pointerSpeed, elapsedMilliseconds,
      initializePursuit, motionReduced, m_impl->followSpeedMultiplier
  );
  if (!pursuit) {
    if (m_impl->view.isVisible() && m_impl->lastGeometry) {
      m_impl->view.update();
      return {
          .visible = true,
          .animating = true,
          .frameIntervalMilliseconds = 8,
      };
    }
    return {};
  }
  auto nextPursuitState = pursuit->state;
  const bool scaleOnlyPursuit = !cursorMoved && idleScaleChanged && !initializePursuit;
  if (idleScaleChanged) {
    nextPursuitState.position.x += renderedTarget->x - target->x;
    nextPursuitState.position.y += renderedTarget->y - target->y;
  }
  if (scaleOnlyPursuit) {
    nextPursuitState.velocity = {};
    nextPursuitState.headingRadians = m_impl->pursuitState.headingRadians;
    nextPursuitState.motionState = InputIndicatorMotionState::Idle;
    nextPursuitState.stoppedMilliseconds = 180;
  }
  if (screenChanged) {
    nextPursuitState.velocity = {};
    nextPursuitState.motionState = InputIndicatorMotionState::Idle;
    nextPursuitState.stoppedMilliseconds = 0;
    m_impl->approachHeadingValid = false;
  }
  const auto clampedFollower = inputIndicatorClampFollowerCanvas(
      nextPursuitState.position,
      {.width = renderedStyle.canvasWidth, .height = renderedStyle.canvasHeight},
      {.x = renderedStyle.canvasOffsetX, .y = renderedStyle.canvasOffsetY},
      screens[*targetScreenIndex], renderedStyle.screenMargin
  );
  if (!clampedFollower) {
    if (m_impl->view.isVisible() && m_impl->lastGeometry) {
      m_impl->view.update();
      return {
          .visible = true,
          .animating = true,
          .frameIntervalMilliseconds = 8,
      };
    }
    return {};
  }
  if (distance({
          .x = clampedFollower->x - nextPursuitState.position.x,
          .y = clampedFollower->y - nextPursuitState.position.y,
      }) > kSettledDistance) {
    nextPursuitState.position = *clampedFollower;
    nextPursuitState.velocity = {};
    nextPursuitState.motionState = InputIndicatorMotionState::Idle;
  }
  if (!initializePursuit && !motionReduced && position == InputIndicatorPosition::CursorFollowApproach &&
      !pursuit->reached && pursuit->distanceMoved > kSettledDistance && hadPursuitPosition) {
    const InputIndicatorPoint previousPursuitCenter{
        .x = previousPursuitPosition.x + style.width / 2.0,
        .y = previousPursuitPosition.y + style.height / 2.0,
    };
    const InputIndicatorPoint approach{
        .x = targetLocation.point.x - previousPursuitCenter.x,
        .y = targetLocation.point.y - previousPursuitCenter.y,
    };
    const double approachDistance = distance(approach);
    if (approachDistance > kSettledDistance && std::isfinite(approachDistance)) {
      std::optional<double> heading;
      if (cursorMoved) {
        heading = std::atan2(cursorDelta.y, cursorDelta.x);
      } else if (!m_impl->approachHeadingValid) {
        heading = std::atan2(approach.y, approach.x);
      }
      if (heading && (!m_impl->approachHeadingValid ||
                      std::abs(inputIndicatorNormalizedAngle(*heading - m_impl->approachHeadingRadians)) > 0.01)) {
        m_impl->approachHeadingRadians = *heading;
        m_impl->approachHeadingValid = true;
      }
    }
  }
  m_impl->pursuitState = nextPursuitState;
  m_impl->follower = m_impl->pursuitState.position;
  m_impl->followerInitialized = true;
  m_impl->motion = motionReduced || scaleOnlyPursuit ? InputIndicatorPoint{} : pursuit->movement;
  const auto nextMotionState = m_impl->pursuitState.motionState;
  if (nextMotionState != m_impl->motionState) {
    m_impl->motionState = nextMotionState;
    m_impl->motionStateStarted = now;
  }
  const auto motionPhase = inputIndicatorMotionPhase(
      m_impl->motionState, std::chrono::duration<double, std::milli>(now - m_impl->motionStateStarted).count()
  );
  const double animationMilliseconds = std::chrono::duration<double, std::milli>(now - m_impl->animationEpoch).count();
  const auto startleStep =
      inputIndicatorCompanionSourceStartleAdvance(m_impl->startleState, animationMilliseconds, motionReduced);
  m_impl->startleState = startleStep.state;
  const bool startleSuspendsIdle =
      m_impl->motionState == InputIndicatorMotionState::Idle && (startleStep.frame.active || startleStep.state.pending);
  InputIndicatorCompanionIdleFrame idleFrame;
  InputIndicatorCatIdleTailFrame idleTailFrame;
  if (startleSuspendsIdle) {
    if (!m_impl->idleTailPaused) {
      m_impl->idleTailPaused = true;
      m_impl->idleTailPauseStartedMilliseconds = animationMilliseconds;
    }
  } else {
    if (m_impl->idleTailPaused) {
      if (m_impl->motionState == InputIndicatorMotionState::Idle && !motionReduced &&
          m_impl->idleTailMotionState.running) {
        m_impl->idleTailMotionState.startedMilliseconds +=
            animationMilliseconds - m_impl->idleTailPauseStartedMilliseconds;
      }
      m_impl->idleTailPaused = false;
    }
    const auto idleTailStep = inputIndicatorCompanionIdleMotionAdvance(
        m_impl->idleTailMotionState, m_impl->motionState, animationMilliseconds, motionReduced
    );
    m_impl->idleTailMotionState = idleTailStep.state;
    idleFrame = idleTailStep.frame;
    idleTailFrame = idleTailStep.frame;
  }

  m_impl->previousTarget = *renderedTarget;
  m_impl->previousTargetTime = now;
  m_impl->previousTargetInitialized = true;
  m_impl->previousCursor = targetLocation.point;
  m_impl->previousCursorInitialized = true;

  if (motionReduced || distance(m_impl->motion) <= kSettledDistance) {
    m_impl->motion = {};
  }
  const auto followerDistance = distance({
      .x = renderedTarget->x - m_impl->follower.x,
      .y = renderedTarget->y - m_impl->follower.y,
  });
  if (followerDistance <= kSettledDistance) {
    m_impl->follower = *renderedTarget;
  }
  if (distance(m_impl->motion) <= kSettledDistance) {
    m_impl->motion = {};
  }

  MacInputIndicatorFacingPose facingPose{
      .facesRight = m_impl->facesRight,
      .turning = false,
      .horizontalScale = 1,
      .progress = 1,
  };
  if (motionReduced) {
    const bool desired = m_impl->facingTurning
                             ? m_impl->facingTargetRight
                             : inputIndicatorCompanionFacesRight(m_impl->facesRight, m_impl->motion.x);
    m_impl->facesRight = desired;
    m_impl->facingTargetRight = desired;
    m_impl->facingTurning = false;
    facingPose = macInputIndicatorFacingPose(desired, desired, 0, true);
  } else {
    if (!m_impl->facingTurning) {
      const bool desired = inputIndicatorCompanionFacesRight(m_impl->facesRight, m_impl->motion.x);
      if (macInputIndicatorFacingTurnStarts(m_impl->facesRight, desired, m_impl->facingTurning)) {
        m_impl->facingTargetRight = desired;
        m_impl->facingTurnStarted = now;
        m_impl->facingTurning = true;
      }
    }
    if (m_impl->facingTurning) {
      const double elapsed = std::chrono::duration<double, std::milli>(now - m_impl->facingTurnStarted).count();
      facingPose = macInputIndicatorFacingPose(m_impl->facesRight, m_impl->facingTargetRight, elapsed, false);
      if (!facingPose.turning) {
        m_impl->facesRight = m_impl->facingTargetRight;
        m_impl->facingTurning = false;
      }
    } else {
      facingPose = macInputIndicatorFacingPose(m_impl->facesRight, m_impl->facesRight, 0, false);
    }
  }

  double bodyHeadingRadians = m_impl->pursuitState.headingRadians;
  if (m_impl->companion == InputIndicatorCompanion::Cat) {
    const InputIndicatorPoint companionCenter{
        .x = m_impl->follower.x + renderedStyle.width / 2.0,
        .y = m_impl->follower.y + renderedStyle.height / 2.0,
    };
    bodyHeadingRadians = inputIndicatorCatCursorLeanHeading(
        m_impl->catLeanHeadingRadians, companionCenter, targetLocation.point, elapsedMilliseconds,
        m_impl->motionState != InputIndicatorMotionState::Idle, motionReduced, facingPose.facesRight
    );
    m_impl->catLeanHeadingRadians = bodyHeadingRadians;
  }
  const bool animating = transitionProgress < 1.0 || idleGrowthStep.animating || followerDistance > kSettledDistance ||
                         distance(m_impl->motion) > kSettledDistance || startleStep.frame.active ||
                         startleStep.state.pending || facingPose.turning;
  const bool startleAnimating = startleStep.frame.active || startleStep.state.pending;
  const bool locomotionAnimating = !motionReduced && (m_impl->motionState == InputIndicatorMotionState::Idle ||
                                                      m_impl->motionState == InputIndicatorMotionState::Walk ||
                                                      m_impl->motionState == InputIndicatorMotionState::Run);
  const int frameInterval =
      transitionProgress < 1.0 || startleAnimating || facingPose.turning || idleGrowthStep.shrinking
          ? 8
          : inputIndicatorMotionFrameInterval(m_impl->motionState, motionReduced);

  m_impl->view.state.previousSource = m_impl->previousSource;
  m_impl->view.state.source = m_impl->source;
  m_impl->view.state.transitionProgress = transitionProgress;
  m_impl->view.state.idleGrowthScale = idleScale;
  m_impl->view.state.baseScalePercent = m_impl->baseScalePercent;
  m_impl->view.state.motionState = m_impl->motionState;
  m_impl->view.state.motionPhase = motionReduced ? 0 : motionPhase;
  m_impl->view.state.motionX = m_impl->motion.x;
  m_impl->view.state.motionY = m_impl->motion.y;
  m_impl->view.state.reducedMotion = motionReduced;
  m_impl->view.state.facesRight = facingPose.facesRight;
  m_impl->view.state.facingScaleX = facingPose.horizontalScale;
  m_impl->view.state.bodyHeadingRadians = bodyHeadingRadians;
  m_impl->view.state.idleFrame = idleFrame;
  m_impl->view.state.idleTailFrame = idleTailFrame;
  m_impl->view.state.startleFrame = startleStep.frame;
  m_impl->view.state.reactionSource = startleStep.state.latestSource;
  const QRect geometry(
      std::lround(m_impl->follower.x - renderedStyle.canvasOffsetX),
      std::lround(-(m_impl->follower.y + renderedStyle.canvasHeight - renderedStyle.canvasOffsetY)),
      std::lround(renderedStyle.canvasWidth),
      std::lround(renderedStyle.canvasHeight)
  );
  if (m_impl->view.geometry() != geometry) {
    m_impl->view.setGeometry(geometry);
  }
  m_impl->lastGeometry = geometry;
  if (!m_impl->view.isVisible()) {
    m_impl->view.show();
    m_impl->view.raise();
  }
  m_impl->activeScreenIndex = targetScreenIndex;
  m_impl->view.update();
  if (!m_impl->view.isVisible()) {
    hide();
    return {};
  }
  if (transitionProgress >= 1.0) {
    m_impl->previousSource = m_impl->source;
  }
  return {
      .visible = true,
      .animating = animating || locomotionAnimating,
      .reducedMotion = motionReduced,
      .frameIntervalMilliseconds = frameInterval,
  };
}

void WindowsInputIndicatorPanel::hide()
{
  m_impl->view.hide();
  m_impl->activeScreenIndex.reset();
  m_impl->lastGeometry.reset();
  m_impl->idleTailMotionState.running = false;
  m_impl->idleTailPaused = false;
  m_impl->catLeanHeadingRadians = m_impl->facesRight ? 0.0 : M_PI;
  m_impl->idleGrowthState = {};
  m_impl->lastPointerMovement = m_impl->clock();
  m_impl->startleState = {};
  m_impl->view.state.idleGrowthScale = 1;
  m_impl->view.state.startleFrame = {};
  m_impl->view.state.reactionSource = deskflow::input::InputIndicatorSource::Unknown;
  m_impl->view.update();
}

} // namespace deskflow::gui::input
