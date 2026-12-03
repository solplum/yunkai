import { common, Want } from '@kit.AbilityKit';
import { createA2AServer, OnDataCallback, Server } from '@kit.AgentFrameworkKit';

// Static @kit.AgentFrameworkKit import lives here so hvigor kit_configs rewrites it to @hms:ai.A2A.
export function createA2AServerInstance(
  agentCard: common.AgentCard,
  onData: OnDataCallback,
  want?: Want
): Server {
  return createA2AServer(agentCard, onData, want);
}
