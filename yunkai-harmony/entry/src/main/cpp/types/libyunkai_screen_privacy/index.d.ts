export interface NativePrivacyCapabilities {
  nativePrivacyApiLevel: number;
  supportsPrivacyProtectCallback: boolean;
  supportsPrivacyMaskStrategy: boolean;
  supportsContentChangedCallback: boolean;
}

export interface NativePrivacyEvent {
  sessionId: number;
  generation: number;
  type: string;
  code: number;
  systemWindowProtection: boolean;
  sensitiveAppProtection: boolean;
  payloadValid: boolean;
  timestamp: number;
}

export interface NativeStartResult {
  ok: boolean;
  errCode: number;
  sessionId: number;
  generation: number;
  detail: string;
}

export interface NativeStopResult {
  ok: boolean;
  errCode: number;
}

export const getCapabilities: () => NativePrivacyCapabilities;
export const getAuthGeneration: () => number;
export const startSession: (
  width: number,
  height: number,
  privacyMaskMode: number,
  onEvent: (ev: NativePrivacyEvent) => void
) => NativeStartResult;
export const stopSession: (sessionId?: number) => NativeStopResult;
