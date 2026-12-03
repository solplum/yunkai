import { socket } from '@kit.NetworkKit';
import { HdcActionRequest, HdcActionResponse, HdcTransport } from './HdcTransport';

export class NativeHdcDirectTransport implements HdcTransport {
  readonly kind: 'NATIVE_DIRECT' = 'NATIVE_DIRECT';
  private readonly host: string;
  private readonly port: number;
  private readonly timeoutMs: number;

  constructor(host: string = '127.0.0.1', port: number = 8710, timeoutMs: number = 2500) {
    this.host = host.trim();
    this.port = port;
    this.timeoutMs = timeoutMs;
  }

  async probeTcpReachable(): Promise<boolean> {
    if (this.host === '' || this.port <= 0) {
      return false;
    }
    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    try {
      await tcp.connect({
        address: { address: this.host, port: this.port, family: 1 },
        timeout: this.timeoutMs
      });
      return true;
    } catch (_e) {
      return false;
    } finally {
      try {
        await tcp.close();
      } catch (_e) {
        // Ignore close failure on unopened socket.
      }
    }
  }

  async probe(): Promise<boolean> {
    // Retail HarmonyOS requires verified wireless hdcd RSA handshake on a physical device; TCP alone is insufficient.
    return false;
  }

  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    const reachable = await this.probeTcpReachable();
    return {
      ok: false,
      displayId: req.displayId,
      detail: reachable
        ? 'tcp_port_open_but_native_hdcd_rsa_handshake_requires_real_device_enablement'
        : 'native_hdcd_unreachable_use_companion_relay'
    };
  }
}
