import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HuksAesGcmSecretCipher, SecretCipher } from '../../store/SecretCipher';
import { utf8Decode } from './HdcProtocol';

const LOG_DOMAIN = 0x2026;
const LOG_TAG = 'HdcDirect';

export const PREF_HDC_DIRECT_KEY: string = 'yunkai_hdc_direct_key';
export const PREF_KEY_PRIV_ENC: string = 'privKeyEnc';
export const PREF_KEY_PUB_PEM: string = 'pubKeyPem';

const LEGACY_PROBE_PRIV_FILE: string = 'hdc_direct_probe_priv.der';
const LEGACY_PROBE_PUB_FILE: string = 'hdc_direct_probe_pub.pem';

export interface HdcKeyMaterial {
  priKey: cryptoFramework.PriKey;
  pubPem: string;
  reused: boolean;
}

export function formatHdcErr(err: Object | null | undefined): string {
  if (err === null || err === undefined) {
    return 'unknown_error';
  }
  const be = err as BusinessError;
  if (typeof be.code === 'number') {
    return `code=${be.code}:${be.message}`;
  }
  const e = err as Error;
  if (typeof e.message === 'string' && e.message !== '') {
    return e.message;
  }
  return String(err);
}

export function resolveAppContext(ctx: common.Context): common.Context {
  try {
    return ctx.getApplicationContext();
  } catch (_e) {
    return ctx;
  }
}

function formatSpkiPem(spkiDer: Uint8Array): string {
  const b64 = new util.Base64Helper().encodeToStringSync(spkiDer).replace(/[\r\n]/g, '');
  const lines: string[] = [];
  for (let i = 0; i < b64.length; i += 64) {
    lines.push(b64.slice(i, i + 64));
  }
  return `-----BEGIN PUBLIC KEY-----\n${lines.join('\n')}\n-----END PUBLIC KEY-----\n`;
}

async function readBinaryFile(path: string): Promise<Uint8Array> {
  const stat = await fs.stat(path);
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const buf = new ArrayBuffer(stat.size);
    const readLen = await fs.read(file.fd, buf);
    return new Uint8Array(buf, 0, readLen);
  } finally {
    await fs.close(file);
  }
}

async function unlinkIfExists(path: string): Promise<void> {
  try {
    if (await fs.access(path)) {
      await fs.unlink(path);
    }
  } catch (e) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to unlink legacy probe file: %{public}s', formatHdcErr(e as Object));
  }
}

export class HdcDirectKeyStore {
  private static opQueue: Promise<void> = Promise.resolve();

  private static enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const next = HdcDirectKeyStore.opQueue.then(fn, fn);
    HdcDirectKeyStore.opQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  static async loadOrCreateKey(
    ctx: common.Context,
    cipher: SecretCipher = HuksAesGcmSecretCipher.instance
  ): Promise<HdcKeyMaterial> {
    const appCtx = resolveAppContext(ctx);
    return await HdcDirectKeyStore.enqueue<HdcKeyMaterial>(async (): Promise<HdcKeyMaterial> => {
      const p = await preferences.getPreferences(appCtx, PREF_HDC_DIRECT_KEY);
      const b64 = new util.Base64Helper();
      const generator = cryptoFramework.createAsyKeyGenerator('RSA3072|PRIMES_2');

      const storedPrivEnc = (await p.get(PREF_KEY_PRIV_ENC, '')) as string;
      const storedPubPem = (await p.get(PREF_KEY_PUB_PEM, '')) as string;
      if (storedPrivEnc !== '' && storedPubPem !== '') {
        const plainPrivB64 = await cipher.decryptOrNull(storedPrivEnc);
        if (plainPrivB64 === null || plainPrivB64 === '') {
          throw new Error('hdc_direct_key_decrypt_failed');
        }
        const privDer = b64.decodeSync(plainPrivB64);
        const pair = await generator.convertKey(null, { data: privDer });
        return { priKey: pair.priKey, pubPem: storedPubPem, reused: true };
      }
      if (storedPrivEnc !== '' && storedPubPem === '') {
        throw new Error('hdc_direct_key_pub_missing');
      }

      const legacyPrivPath = `${appCtx.filesDir}/${LEGACY_PROBE_PRIV_FILE}`;
      const legacyPubPath = `${appCtx.filesDir}/${LEGACY_PROBE_PUB_FILE}`;
      if ((await fs.access(legacyPrivPath)) && (await fs.access(legacyPubPath))) {
        const privDer = await readBinaryFile(legacyPrivPath);
        const pubPem = utf8Decode(await readBinaryFile(legacyPubPath));
        const pair = await generator.convertKey(null, { data: privDer });
        const privB64 = b64.encodeToStringSync(privDer).replace(/[\r\n]/g, '');
        const privEnc = await cipher.encrypt(privB64);
        await p.put(PREF_KEY_PRIV_ENC, privEnc);
        await p.put(PREF_KEY_PUB_PEM, pubPem);
        await p.flush();
        await unlinkIfExists(legacyPrivPath);
        await unlinkIfExists(legacyPubPath);
        hilog.info(LOG_DOMAIN, LOG_TAG, 'Migrated legacy probe keypair into HUKS Preferences');
        return { priKey: pair.priKey, pubPem: pubPem, reused: true };
      }
      if (await fs.access(legacyPrivPath)) {
        await unlinkIfExists(legacyPrivPath);
      }

      const pair = await generator.generateKeyPair();
      const spkiDer = pair.pubKey.getEncoded().data;
      const privDer = pair.priKey.getEncoded().data;
      const pubPem = formatSpkiPem(spkiDer);
      const privB64 = b64.encodeToStringSync(privDer).replace(/[\r\n]/g, '');
      const privEnc = await cipher.encrypt(privB64);
      await p.put(PREF_KEY_PRIV_ENC, privEnc);
      await p.put(PREF_KEY_PUB_PEM, pubPem);
      await p.flush();
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Generated and HUKS-sealed new RSA-3072 hdc direct keypair');
      return { priKey: pair.priKey, pubPem: pubPem, reused: false };
    });
  }
}

export async function signChallengePssSha512(priKey: cryptoFramework.PriKey, token: Uint8Array): Promise<Uint8Array> {
  const signer = cryptoFramework.createSign('RSA3072|PSS|SHA512|MGF1_SHA512');
  signer.setSignSpec(cryptoFramework.SignSpecItem.PSS_SALT_LEN_NUM, 64);
  await signer.init(priKey);
  const blob = await signer.sign({ data: token });
  return blob.data;
}
