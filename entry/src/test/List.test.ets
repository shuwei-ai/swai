import localUnitTest from './LocalUnit.test';
import runCodeToolTest from './RunCodeTool.test';
import terminalEnhancementTest from './TerminalEnhancement.test';
import developerDebugGuideTest from './DeveloperDebugGuide.test';
import calendarToolTest from './CalendarTool.test';
import publicFileToolTest from './PublicFileTool.test';
import remoteBashToolTest from './RemoteBashTool.test';

export default function testsuite() {
  localUnitTest();
  runCodeToolTest();
  terminalEnhancementTest();
  developerDebugGuideTest();
  calendarToolTest();
  publicFileToolTest();
  remoteBashToolTest();
}
