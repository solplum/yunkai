import { util } from '@kit.ArkTS';
import {
  DriverPoint,
  DriverRect,
  ScreenDriver,
  ScreenDriverNode,
  ScreenDriverSnapshot
} from '../protocol/Protocols';
import { HdcTransport } from '../hdc/HdcTransport';

interface RawLayoutAttrs {
  type?: string;
  text?: string;
  hint?: string;
  bounds?: string;
  clickable?: string | boolean;
  editable?: string | boolean;
  focused?: string | boolean;
  checked?: string | boolean;
  selected?: string | boolean;
  password?: string | boolean;
  inputType?: string | number;
  bundleName?: string;
}

interface RawLayoutElement {
  attributes?: RawLayoutAttrs;
  children?: RawLayoutElement[];
}

function parseBoolAttr(v: string | boolean | undefined): boolean {
  if (typeof v === 'boolean') {
    return v;
  }
  if (typeof v === 'string') {
    return v.trim().toLowerCase() === 'true';
  }
  return false;
}

export function parseBoundsString(raw: string | undefined): DriverRect {
  if (raw === undefined || raw === '') {
    return { left: 0, top: 0, right: 0, bottom: 0 };
  }
  const m = /\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]/.exec(raw);
  if (m === null) {
    return { left: 0, top: 0, right: 0, bottom: 0 };
  }
  return {
    left: parseInt(m[1], 10),
    top: parseInt(m[2], 10),
    right: parseInt(m[3], 10),
    bottom: parseInt(m[4], 10)
  };
}

function assertValidDisplayId(displayId: number): void {
  if (!Number.isInteger(displayId) || displayId < 0) {
    throw new Error(`invalid_display_id:${displayId}`);
  }
}

export class UiTestScreenDriver implements ScreenDriver {
  private readonly transport: HdcTransport;
  private lastActionUncertain: boolean = false;

  constructor(transport: HdcTransport) {
    this.transport = transport;
  }

  wasLastActionUncertain(): boolean {
    return this.lastActionUncertain;
  }

  async isConnected(): Promise<boolean> {
    return await this.transport.probe();
  }

  async dumpLayout(displayId: number): Promise<ScreenDriverSnapshot> {
    assertValidDisplayId(displayId);
    const resp = await this.transport.execAction({ action: 'dumpLayout', displayId: displayId });
    if (!resp.ok || resp.layoutJson === undefined || resp.layoutJson.trim() === '') {
      throw new Error(`dumpLayout failed on display ${displayId}: ${resp.detail}`);
    }
    if (resp.displayId !== displayId) {
      throw new Error(`dumpLayout display mismatch: expected ${displayId}, got ${resp.displayId}`);
    }
    return UiTestScreenDriver.parseLayoutSnapshot(
      resp.displayId,
      resp.bundleName !== undefined ? resp.bundleName : '',
      resp.layoutJson
    );
  }

  async screenCap(displayId: number): Promise<Uint8Array> {
    assertValidDisplayId(displayId);
    const resp = await this.transport.execAction({ action: 'screenCap', displayId: displayId });
    if (!resp.ok || resp.displayId !== displayId || resp.imageBase64 === undefined || resp.imageBase64 === '') {
      return new Uint8Array(0);
    }
    return new util.Base64Helper().decodeSync(resp.imageBase64);
  }

  async clickAt(displayId: number, x: number, y: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'clickAt',
      displayId: displayId,
      x: Math.round(x),
      y: Math.round(y)
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async swipeBetween(displayId: number, from: DriverPoint, to: DriverPoint, speed?: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'swipeBetween',
      displayId: displayId,
      x: Math.round(from.x),
      y: Math.round(from.y),
      x2: Math.round(to.x),
      y2: Math.round(to.y),
      speed: speed !== undefined ? Math.round(speed) : 600
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async pressBack(displayId: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({ action: 'pressBack', displayId: displayId });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async pressHome(displayId: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({ action: 'pressHome', displayId: displayId });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async triggerKey(displayId: number, keyCode: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'triggerKey',
      displayId: displayId,
      keyCode: keyCode
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async longPressAt(displayId: number, x: number, y: number): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'longPress',
      displayId: displayId,
      x: Math.round(x),
      y: Math.round(y)
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async inputTextAt(displayId: number, x: number, y: number, text: string): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'inputText',
      displayId: displayId,
      x: Math.round(x),
      y: Math.round(y),
      text: text
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async inputTextFocused(displayId: number, text: string): Promise<boolean> {
    assertValidDisplayId(displayId);
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'inputText',
      displayId: displayId,
      text: text
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok && resp.displayId === displayId;
  }

  async listApps(): Promise<string> {
    const resp = await this.transport.execAction({ action: 'listApps', displayId: 0 });
    if (!resp.ok) {
      throw new Error(`listApps failed: ${resp.detail}`);
    }
    return resp.appsJson !== undefined ? resp.appsJson : '[]';
  }

  async openApp(bundleName: string): Promise<boolean> {
    this.lastActionUncertain = false;
    const resp = await this.transport.execAction({
      action: 'openApp',
      displayId: 0,
      bundleName: bundleName.trim()
    });
    this.lastActionUncertain = resp.uncertain === true;
    return resp.ok;
  }

  static parseLayoutSnapshot(displayId: number, bundleName: string, rawLayoutJson: string): ScreenDriverSnapshot {
    const nodes: ScreenDriverNode[] = [];
    let resolvedBundle = bundleName.trim();
    const root = JSON.parse(rawLayoutJson) as RawLayoutElement;
    if (typeof root !== 'object' || root === null) {
      throw new Error('invalid_layout_root');
    }
    const walk = (el: RawLayoutElement): void => {
      const a = el.attributes;
      if (a !== undefined) {
        const attrBundle = typeof a.bundleName === 'string' ? a.bundleName.trim() : '';
        const cls = typeof a.type === 'string' ? a.type : '';
        const rect = parseBoundsString(a.bounds);
        // Retail HarmonyOS embeds the system status bar WindowScene (com.ohos.sceneboard) beside the app root.
        const isSystemStatusBar = attrBundle === 'com.ohos.sceneboard' &&
          cls === 'WindowScene' &&
          rect.top === 0 &&
          rect.bottom > 0 &&
          rect.bottom <= 200;
        if (isSystemStatusBar) {
          return;
        }
        if (resolvedBundle === '' && attrBundle !== '' && attrBundle !== 'com.ohos.sceneboard') {
          resolvedBundle = attrBundle;
        }
        // Keep parsing coexisting IME/dialog/overlay windows instead of throwing layout_bundle_mismatch.
        const textOnly = typeof a.text === 'string' ? a.text : '';
        const hintOnly = typeof a.hint === 'string' ? a.hint : '';
        let textVal = textOnly;
        if (textOnly !== '' && hintOnly !== '' && hintOnly !== textOnly) {
          textVal = `${textOnly} (${hintOnly})`;
        } else if (textOnly === '') {
          textVal = hintOnly;
        }
        const cx = Math.round((rect.left + rect.right) / 2);
        const cy = Math.round((rect.top + rect.bottom) / 2);
        const clickable = parseBoolAttr(a.clickable);
        const editable = cls === 'TextInput' || cls === 'TextArea' || cls === 'Search' || parseBoolAttr(a.editable);
        const inputTypeVal = a.inputType;
        const isPasswordPattern = inputTypeVal === 'Password' || inputTypeVal === 'NewPassword' ||
          inputTypeVal === 'NumberPassword' || inputTypeVal === 7 || inputTypeVal === 8 ||
          inputTypeVal === 9 || inputTypeVal === 11 || inputTypeVal === 13 || inputTypeVal === 15;
        const looksMasked = editable && (/^\*{4,}$/.test(textOnly.trim()) || /^•{4,}$/.test(textOnly.trim()));
        const isPassword = parseBoolAttr(a.password) || isPasswordPattern || looksMasked;
        if (cls !== '' || textVal !== '' || clickable || editable) {
          nodes.push({
            text: textVal,
            cls: cls,
            bounds: rect,
            cx: cx,
            cy: cy,
            clickable: clickable,
            editable: editable,
            focused: parseBoolAttr(a.focused),
            checked: parseBoolAttr(a.checked),
            selected: parseBoolAttr(a.selected),
            isPassword: isPassword
          });
        }
      }
      if (el.children !== undefined) {
        for (let i = 0; i < el.children.length; i++) {
          walk(el.children[i]);
        }
      }
    };
    walk(root);
    return {
      displayId: displayId,
      bundleName: resolvedBundle,
      nodes: nodes,
      rawLayoutJson: rawLayoutJson,
      capturedAt: Date.now()
    };
  }
}
