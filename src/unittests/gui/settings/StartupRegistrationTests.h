#include <QTest>

class StartupRegistrationTests : public QObject
{
  Q_OBJECT
private Q_SLOTS:
  void status_helpersPresentApprovalAsEnabled();
  void macPathsAndPlistUseTheExactApplication();
  void linuxPathsRespectOnlyAbsoluteXdgConfigHome();
  void desktopExecQuotesOneSafeArgument();
  void windowsRunCommandQuotesOneSafeArgument();
  void fileRegistrationCreatesUpdatesAndDeletesLaunchAgent();
  void fileRegistrationCreatesUpdatesAndDeletesLinuxDesktop();
  void fileRegistrationTreatsMalformedOrStaleFilesAsDisabled_data();
  void fileRegistrationTreatsMalformedOrStaleFilesAsDisabled();
};
