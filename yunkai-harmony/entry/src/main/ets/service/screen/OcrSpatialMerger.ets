import { PrivacyGate } from '../../memory/PrivacyGate';
import { DriverRect, ScreenDriverNode } from '../protocol/Protocols';
import { ScreenBlacklist, ScreenGuard } from './ScreenLogic';

export interface OcrPoint {
  x: number;
  y: number;
}

export interface OcrSpan {
  text: string;
  cornerPoints: OcrPoint[];
}

function emptyRect(): DriverRect {
  return { left: 0, top: 0, right: 0, bottom: 0 };
}

function rectArea(r: DriverRect): number {
  const w = Math.max(0, r.right - r.left);
  const h = Math.max(0, r.bottom - r.top);
  return w * h;
}

function intersectionArea(a: DriverRect, b: DriverRect): number {
  const left = Math.max(a.left, b.left);
  const top = Math.max(a.top, b.top);
  const right = Math.min(a.right, b.right);
  const bottom = Math.min(a.bottom, b.bottom);
  if (right <= left || bottom <= top) {
    return 0;
  }
  return (right - left) * (bottom - top);
}

export class OcrSpatialMerger {
  static bboxFromCorners(points: OcrPoint[]): DriverRect {
    if (points.length === 0) {
      return emptyRect();
    }
    let minX = points[0].x;
    let maxX = points[0].x;
    let minY = points[0].y;
    let maxY = points[0].y;
    for (let i = 1; i < points.length; i++) {
      const p = points[i];
      if (p.x < minX) { minX = p.x; }
      if (p.x > maxX) { maxX = p.x; }
      if (p.y < minY) { minY = p.y; }
      if (p.y > maxY) { maxY = p.y; }
    }
    return {
      left: Math.round(minX),
      top: Math.round(minY),
      right: Math.round(maxX),
      bottom: Math.round(maxY)
    };
  }

  static pointInsideRect(x: number, y: number, r: DriverRect): boolean {
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  }

  static cloneNode(n: ScreenDriverNode): ScreenDriverNode {
    return {
      text: n.text,
      cls: n.cls,
      bounds: { left: n.bounds.left, top: n.bounds.top, right: n.bounds.right, bottom: n.bounds.bottom },
      cx: n.cx,
      cy: n.cy,
      clickable: n.clickable,
      editable: n.editable,
      focused: n.focused,
      checked: n.checked,
      selected: n.selected,
      isPassword: n.isPassword
    };
  }

  static mergeOcrWithNodes(treeNodes: ScreenDriverNode[], ocrSpans: OcrSpan[]): ScreenDriverNode[] {
    const merged: ScreenDriverNode[] = new Array<ScreenDriverNode>(treeNodes.length);
    // Pre-index interactive nodes (with positive area) and text nodes once to avoid O(spans * allNodes) rescans.
    const interactiveIdx: number[] = [];
    const interactiveArea: number[] = [];
    const textIdx: number[] = [];
    for (let i = 0; i < treeNodes.length; i++) {
      const n = OcrSpatialMerger.cloneNode(treeNodes[i]);
      merged[i] = n;
      if (n.clickable || n.editable) {
        const a = rectArea(n.bounds);
        if (a > 0) {
          interactiveIdx.push(i);
          interactiveArea.push(a);
        }
      }
      if (n.text !== '') {
        textIdx.push(i);
      }
    }

    const standalone: ScreenDriverNode[] = [];
    for (let i = 0; i < ocrSpans.length; i++) {
      const span = ocrSpans[i];
      const text = span.text.trim();
      if (text === '') {
        continue;
      }
      const box = OcrSpatialMerger.bboxFromCorners(span.cornerPoints);
      const area = rectArea(box);
      const cx = Math.round((box.left + box.right) / 2);
      const cy = Math.round((box.top + box.bottom) / 2);

      let bestIdx = -1;
      let bestScore = -1;
      for (let j = 0; j < interactiveIdx.length; j++) {
        const mIdx = interactiveIdx[j];
        const b = merged[mIdx].bounds;
        const centerHit = cx >= b.left && cx <= b.right && cy >= b.top && cy <= b.bottom;
        const inter = intersectionArea(box, b);
        if (!centerHit && inter === 0) {
          continue;
        }
        const overlapRatio = area > 0 ? inter / area : (centerHit ? 1 : 0);
        if (centerHit || overlapRatio >= 0.45) {
          const score = overlapRatio * 1000 - interactiveArea[j] * 0.0001;
          if (score > bestScore) {
            bestScore = score;
            bestIdx = mIdx;
          }
        }
      }

      if (bestIdx >= 0) {
        const target = merged[bestIdx];
        if (target.text.trim() === '') {
          target.text = text;
          textIdx.push(bestIdx);
        } else if (!target.text.includes(text)) {
          target.text = `${target.text} ${text}`;
        }
        continue;
      }

      let dupExisting = false;
      for (let k = 0; k < textIdx.length; k++) {
        const tn = merged[textIdx[k]];
        const b = tn.bounds;
        if (cx >= b.left && cx <= b.right && cy >= b.top && cy <= b.bottom && tn.text.includes(text)) {
          dupExisting = true;
          break;
        }
      }
      if (!dupExisting) {
        standalone.push({
          text: text,
          cls: 'ocr:text',
          bounds: box,
          cx: cx,
          cy: cy,
          clickable: false,
          editable: false,
          focused: false,
          checked: false,
          selected: false,
          isPassword: false
        });
      }
    }

    for (let i = 0; i < standalone.length; i++) {
      merged.push(standalone[i]);
    }
    return merged;
  }

  static extractAllText(nodes: ScreenDriverNode[], ocrSpans?: OcrSpan[]): string {
    const parts: string[] = [];
    for (let i = 0; i < nodes.length; i++) {
      if (nodes[i].text.trim() !== '') {
        parts.push(nodes[i].text.trim());
      }
    }
    if (ocrSpans !== undefined) {
      for (let i = 0; i < ocrSpans.length; i++) {
        if (ocrSpans[i].text.trim() !== '') {
          parts.push(ocrSpans[i].text.trim());
        }
      }
    }
    return parts.join('\n');
  }

  static countReadableNodes(nodes: ScreenDriverNode[]): number {
    let count = 0;
    for (let i = 0; i < nodes.length; i++) {
      if (nodes[i].text.trim() !== '') {
        count++;
      }
    }
    return count;
  }

  static hasSensitiveContent(
    _bundleName: string,
    _nodes: ScreenDriverNode[],
    _ocrSpans: OcrSpan[],
    _userBlacklist?: Set<string>
  ): boolean {
    return false;
  }
}
