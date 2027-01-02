import abilityTest from './Ability.test';
import logicTest from './Logic.test';
import themeModeTest from './ThemeMode.test';
import phaseH1Test from './PhaseH1.test';
import phaseH2Test from './PhaseH2.test';
import phaseH3Test from './PhaseH3.test';
import phaseH4Test from './PhaseH4.test';
import themeSystemTest from './ThemeSystem.test';

export default function testsuite() {
  abilityTest();
  logicTest();
  themeModeTest();
  phaseH1Test();
  phaseH2Test();
  phaseH3Test();
  phaseH4Test();
  themeSystemTest();
}
