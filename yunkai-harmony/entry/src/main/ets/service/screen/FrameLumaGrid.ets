export const FRAME_LUMA_GRID_COLS: number = 8;
export const FRAME_LUMA_GRID_ROWS: number = 8;
export const FRAME_LUMA_GRID_SIZE: number = FRAME_LUMA_GRID_COLS * FRAME_LUMA_GRID_ROWS;

export class FrameLumaGrid {
  static computeRgbaLumaGrid(rgba: Uint8Array, width: number, height: number): number[] {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return [];
    }
    const grid: number[] = [];
    for (let gy = 0; gy < FRAME_LUMA_GRID_ROWS; gy++) {
      const py = Math.min(height - 1, Math.floor(((gy + 0.5) * height) / FRAME_LUMA_GRID_ROWS));
      for (let gx = 0; gx < FRAME_LUMA_GRID_COLS; gx++) {
        const px = Math.min(width - 1, Math.floor(((gx + 0.5) * width) / FRAME_LUMA_GRID_COLS));
        const offset = (py * width + px) * 4;
        const r = rgba[offset];
        const g = rgba[offset + 1];
        const b = rgba[offset + 2];
        const luma = Math.round(0.299 * r + 0.587 * g + 0.114 * b);
        grid.push(luma);
      }
    }
    return grid;
  }

  static isMostlyBlack(grid: number[], maxAvgLuma: number = 10, minDarkCells: number = 58): boolean {
    if (grid.length === 0) {
      return true;
    }
    let sum = 0;
    let darkCount = 0;
    let maxVal = 0;
    for (let i = 0; i < grid.length; i++) {
      const v = grid[i];
      sum += v;
      if (v <= 14) {
        darkCount++;
      }
      if (v > maxVal) {
        maxVal = v;
      }
    }
    if (maxVal === 0) {
      return true;
    }
    const avg = sum / grid.length;
    const thresholdCells = Math.min(grid.length, Math.max(1, Math.floor((minDarkCells * grid.length) / FRAME_LUMA_GRID_SIZE)));
    return avg <= maxAvgLuma && darkCount >= thresholdCells;
  }

  static gridDiffScore(a: number[], b: number[]): number {
    if (a.length === 0 || b.length === 0 || a.length !== b.length) {
      return 0;
    }
    let diffSum = 0;
    for (let i = 0; i < a.length; i++) {
      diffSum += Math.abs(a[i] - b[i]);
    }
    return diffSum / (a.length * 255);
  }
}
