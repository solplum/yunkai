import { textRecognition } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { FrameLumaGrid } from './FrameLumaGrid';
import { OcrPoint, OcrSpan } from './OcrSpatialMerger';

export interface DecodedRgbaFrame {
  rgba: Uint8Array;
  width: number;
  height: number;
}

export interface DecodedOcrResult {
  rgba: Uint8Array;
  width: number;
  height: number;
  lumaGrid: number[];
  isMostlyBlack: boolean;
  spans: OcrSpan[];
}

export class OfflineOcrEngine {
  static async recognizePixelMap(pixelMap: image.PixelMap): Promise<OcrSpan[]> {
    const visionInfo: textRecognition.VisionInfo = { pixelMap: pixelMap };
    const cfg: textRecognition.TextRecognitionConfiguration = { isDirectionDetectionSupported: false };
    const result: textRecognition.TextRecognitionResult = await textRecognition.recognizeText(visionInfo, cfg);
    const spans: OcrSpan[] = [];
    for (let b = 0; b < result.blocks.length; b++) {
      const block = result.blocks[b];
      for (let l = 0; l < block.lines.length; l++) {
        const line = block.lines[l];
        const pts: OcrPoint[] = [];
        for (let p = 0; p < line.cornerPoints.length; p++) {
          pts.push({ x: line.cornerPoints[p].x, y: line.cornerPoints[p].y });
        }
        spans.push({
          text: line.value,
          cornerPoints: pts
        });
      }
    }
    return spans;
  }

  static async decodeAndRecognize(encodedBytes: Uint8Array, runOcr: boolean = true): Promise<DecodedOcrResult> {
    if (encodedBytes.length === 0) {
      throw new Error('empty_image_bytes');
    }
    const buf = new ArrayBuffer(encodedBytes.byteLength);
    new Uint8Array(buf).set(encodedBytes);
    const src: image.ImageSource = image.createImageSource(buf);
    try {
      const info: image.ImageInfo = await src.getImageInfo();
      const pm: image.PixelMap = await src.createPixelMap({
        desiredSize: { width: info.size.width, height: info.size.height },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      try {
        const byteCount = info.size.width * info.size.height * 4;
        const outBuf = new ArrayBuffer(byteCount);
        await pm.readPixelsToBuffer(outBuf);
        const rgba = new Uint8Array(outBuf);
        // Compute luma BEFORE invoking OCR so masked/black frames never reach CoreVisionKit.
        const lumaGrid = FrameLumaGrid.computeRgbaLumaGrid(rgba, info.size.width, info.size.height);
        const black = FrameLumaGrid.isMostlyBlack(lumaGrid);
        const spans = (runOcr && !black) ? await OfflineOcrEngine.recognizePixelMap(pm) : [];
        return {
          rgba: rgba,
          width: info.size.width,
          height: info.size.height,
          lumaGrid: lumaGrid,
          isMostlyBlack: black,
          spans: spans
        };
      } finally {
        try {
          await pm.release();
        } catch (_e) {
          // Ensure PixelMap failure does not skip ImageSource release in outer finally.
        }
      }
    } finally {
      try {
        await src.release();
      } catch (_e) {
        // Ignore duplicate release error.
      }
    }
  }

  static async decodeEncodedImageToRgba(encodedBytes: Uint8Array): Promise<DecodedRgbaFrame> {
    const res = await OfflineOcrEngine.decodeAndRecognize(encodedBytes, false);
    return { rgba: res.rgba, width: res.width, height: res.height };
  }

  static async recognizeEncodedImage(encodedBytes: Uint8Array): Promise<OcrSpan[]> {
    if (encodedBytes.length === 0) {
      return [];
    }
    const res = await OfflineOcrEngine.decodeAndRecognize(encodedBytes, true);
    return res.spans;
  }
}
