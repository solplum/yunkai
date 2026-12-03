export type ActionReceiptState = 'ACCEPTED' | 'LANDED' | 'COMPLETED' | 'FAILED' | 'UNKNOWN';

export type TaskOperationState =
  'PENDING' | 'ACCEPTED' | 'LANDED' | 'COMPLETED' | 'UNKNOWN' | 'FAILED' | 'RESOLVED';

export type BusinessActionKind =
  'open_url' | 'open_ability' | 'open_settings' | 'app_linking' | 'system_share';

export interface BusinessActionRequest {
  planId: string;
  stepIndex: number;
  kind: BusinessActionKind;
  targetBundle: string;
  targetAbility?: string;
  uri?: string;
  idempotencyKey?: string;
}

export interface BusinessActionReceipt {
  opId: string;
  planId: string;
  stepIndex: number;
  track: 'BUSINESS' | 'UI_ENHANCED';
  actionType: string;
  targetBundle: string;
  receiptState: ActionReceiptState;
  detail: string;
  createdAt: number;
}

export interface DriverPoint {
  x: number;
  y: number;
}

export interface DriverRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface ScreenDriverNode {
  text: string;
  cls: string;
  bounds: DriverRect;
  cx: number;
  cy: number;
  clickable: boolean;
  editable: boolean;
  focused: boolean;
  checked: boolean;
  selected: boolean;
  isPassword: boolean;
}

export interface ScreenDriverSnapshot {
  displayId: number;
  bundleName: string;
  nodes: ScreenDriverNode[];
  rawLayoutJson: string;
  capturedAt: number;
}

export interface ScreenDriver {
  isConnected(): Promise<boolean>;
  dumpLayout(displayId: number): Promise<ScreenDriverSnapshot>;
  screenCap(displayId: number): Promise<Uint8Array>;
  clickAt(displayId: number, x: number, y: number): Promise<boolean>;
  swipeBetween(displayId: number, from: DriverPoint, to: DriverPoint, speed?: number): Promise<boolean>;
  pressBack(displayId: number): Promise<boolean>;
  triggerKey(displayId: number, keyCode: number): Promise<boolean>;
}

export interface TextInjectResult {
  ok: boolean;
  method: 'IME_DIRECT' | 'UITEST_FALLBACK' | 'BLOCKED';
  reason: string;
}

export interface TextInjector {
  isAvailable(): boolean;
  injectText(text: string, expectedEpoch?: number): Promise<TextInjectResult>;
}

export interface DisplayCapability {
  wmMultiScreenEnable: boolean;
  canCreateVirtualScreen: boolean;
  companionAvailable: boolean;
  detail: string;
}

export interface DisplayContainer {
  readonly kind: 'VIRTUAL' | 'COMPANION' | 'UNAVAILABLE';
  readonly displayId: number;
  prepare(): Promise<boolean>;
  release(): Promise<void>;
}
