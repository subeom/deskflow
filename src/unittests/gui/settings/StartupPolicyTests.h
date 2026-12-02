#include <QTest>

class StartupPolicyTests : public QObject
{
  Q_OBJECT
private Q_SLOTS:
  void policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled_data();
  void policy_resumesOnlyWhenTheLastRunWasActiveAndResumeIsEnabled();
  void policy_doesNotWriteModeOrClientConfiguration();
};
