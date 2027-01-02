import localUnitTest from './LocalUnit.test';
import runCodeToolTest from './RunCodeTool.test';
import terminalEnhancementTest from './TerminalEnhancement.test';
import developerDebugGuideTest from './DeveloperDebugGuide.test';
import calendarToolTest from './CalendarTool.test';
import publicFileToolTest from './PublicFileTool.test';
import torchToolTest from './TorchTool.test';
import deviceToolTest from './DeviceTool.test';
import locationToolTest from './LocationTool.test';
import notifyToolTest from './NotifyTool.test';
import remoteBashToolTest from './RemoteBashTool.test';
import automationPresenceTrackerTest from './AutomationPresenceTracker.test';

export default function testsuite() {
  localUnitTest();
  runCodeToolTest();
  terminalEnhancementTest();
  developerDebugGuideTest();
  calendarToolTest();
  publicFileToolTest();
  torchToolTest();
  deviceToolTest();
  locationToolTest();
  notifyToolTest();
  remoteBashToolTest();
  automationPresenceTrackerTest();
}
