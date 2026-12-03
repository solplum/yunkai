import { huks } from '@kit.UniversalKeystoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

export const SECRET_ENC_PREFIX: string = 'enc:v1:';
const KEY_ALIAS: string = 'yunkai_cfg_aes_v1';
const AAD_TEXT: string = 'yunkai_cfg_v1';
const NONCE_BYTES: number = 12;
const GCM_TAG_BYTES: number = 16;

export interface SecretCipher {
  encrypt(plain: string): Promise<string>;
  decryptOrNull(stored: string): Promise<string | null>;
  isEncrypted(stored: string): boolean;
}

export interface DecodedSecret {
  value: string;
  needsMigration: boolean;
  decryptFailed: boolean;
}

export function isEncryptedSecret(stored: string): boolean {
  return stored.startsWith(SECRET_ENC_PREFIX);
}

export async function decodeStoredSecret(raw: string, cipher: SecretCipher): Promise<DecodedSecret> {
  if (raw === '') {
    return { value: '', needsMigration: false, decryptFailed: false };
  }
  if (cipher.isEncrypted(raw)) {
    const plain = await cipher.decryptOrNull(raw);
    if (plain === null) {
      return { value: '', needsMigration: false, decryptFailed: true };
    }
    return { value: plain, needsMigration: false, decryptFailed: false };
  }
  return { value: raw, needsMigration: true, decryptFailed: false };
}

export class HuksAesGcmSecretCipher implements SecretCipher {
  static readonly instance: HuksAesGcmSecretCipher = new HuksAesGcmSecretCipher();

  private readonly alias: string;
  private readonly b64: util.Base64Helper = new util.Base64Helper();
  private readonly encoder: util.TextEncoder = new util.TextEncoder();
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private ensureKeyInFlight: Promise<void> | null = null;

  constructor(alias: string = KEY_ALIAS) {
    this.alias = alias;
  }

  isEncrypted(stored: string): boolean {
    return isEncryptedSecret(stored);
  }

  async encrypt(plain: string): Promise<string> {
    if (plain === '') {
      return '';
    }
    await this.ensureKey();
    const nonce = await this.randomBytes(NONCE_BYTES);
    const aad = this.encoder.encodeInto(AAD_TEXT);
    const plainBytes = this.encoder.encodeInto(plain);
    const props: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
      { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aad }
    ];
    let handle: number = -1;
    try {
      const session = await huks.initSession(this.alias, { properties: props });
      handle = session.handle;
      const fin = await huks.finishSession(handle, { properties: props, inData: plainBytes });
      handle = -1;
      const outData = fin.outData;
      if (outData === undefined || outData.length < GCM_TAG_BYTES) {
        throw new Error('HUKS GCM encrypt returned empty payload');
      }
      return `${SECRET_ENC_PREFIX}${this.b64.encodeToStringSync(nonce)}:${this.b64.encodeToStringSync(outData)}`;
    } finally {
      if (handle !== -1) {
        try {
          await huks.abortSession(handle, { properties: [] });
        } catch (_e) {
          // Best-effort abort when finishSession failed.
        }
      }
    }
  }

  async decryptOrNull(stored: string): Promise<string | null> {
    if (stored === '') {
      return '';
    }
    if (!this.isEncrypted(stored)) {
      return null;
    }
    const payload = stored.substring(SECRET_ENC_PREFIX.length);
    const sep = payload.indexOf(':');
    if (sep <= 0 || sep >= payload.length - 1) {
      return null;
    }
    let handle: number = -1;
    try {
      const nonce = this.b64.decodeSync(payload.substring(0, sep));
      const rawOut = this.b64.decodeSync(payload.substring(sep + 1));
      if (nonce.length !== NONCE_BYTES || rawOut.length < GCM_TAG_BYTES) {
        return null;
      }
      const splitIdx = rawOut.length - GCM_TAG_BYTES;
      const ct = rawOut.slice(0, splitIdx);
      const aeTag = rawOut.slice(splitIdx);
      const aad = this.encoder.encodeInto(AAD_TEXT);
      const props: huks.HuksParam[] = [
        { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
        { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
        { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
        { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
        { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
        { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
        { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: aad },
        { tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: aeTag }
      ];
      const session = await huks.initSession(this.alias, { properties: props });
      handle = session.handle;
      const fin = await huks.finishSession(handle, { properties: props, inData: ct });
      handle = -1;
      const outData = fin.outData;
      if (outData === undefined) {
        return '';
      }
      return this.decoder.decodeToString(outData);
    } catch (_e) {
      return null;
    } finally {
      if (handle !== -1) {
        try {
          await huks.abortSession(handle, { properties: [] });
        } catch (_abortErr) {
          // Best-effort abort.
        }
      }
    }
  }

  private async ensureKey(): Promise<void> {
    if (this.ensureKeyInFlight !== null) {
      return await this.ensureKeyInFlight;
    }
    const task = this.ensureKeyImpl();
    this.ensureKeyInFlight = task;
    try {
      await task;
    } finally {
      if (this.ensureKeyInFlight === task) {
        this.ensureKeyInFlight = null;
      }
    }
  }

  private async ensureKeyImpl(): Promise<void> {
    // Do not swallow hasKeyItem IPC/environment errors: only generate when HUKS explicitly reports false.
    const exists = await huks.hasKeyItem(this.alias, { properties: [] });
    if (exists) {
      return;
    }
    const genProps: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_KEY_OVERRIDE, value: false }
    ];
    try {
      await huks.generateKeyItem(this.alias, { properties: genProps });
    } catch (e) {
      const createdByRace = await huks.hasKeyItem(this.alias, { properties: [] }).catch(() => false);
      if (!createdByRace) {
        throw e as Error;
      }
    }
  }

  private async randomBytes(len: number): Promise<Uint8Array> {
    const rand = cryptoFramework.createRandom();
    const blob = await rand.generateRandom(len);
    return blob.data;
  }
}
