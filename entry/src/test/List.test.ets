import localUnitTest from './LocalUnit.test';
import wechatStylerTest from './WechatStyler.test';
import runCodeToolTest from './RunCodeTool.test';
import terminalEnhancementTest from './TerminalEnhancement.test';
import developerDebugGuideTest from './DeveloperDebugGuide.test';
import calendarToolTest from './CalendarTool.test';
import publicFileToolTest from './PublicFileTool.test';

export default function testsuite() {
  localUnitTest();
  wechatStylerTest();
  runCodeToolTest();
  terminalEnhancementTest();
  developerDebugGuideTest();
  calendarToolTest();
  publicFileToolTest();
}
