import type { Attachment } from "svelte/attachments";

// Rasterize an emoji at 25px and let CSS enlarge it without smoothing. The
// canvas stays hidden, leaving the text fallback, when canvas is blocked.
export const sprite =
  (glyph: string): Attachment<HTMLCanvasElement> =>
  (canvas) => {
  try {
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    ctx.font = '22px "Noto Color Emoji", "Apple Color Emoji", "Segoe UI Emoji", sans-serif';
    const m = ctx.measureText(glyph);
    ctx.fillText(
      glyph,
      (25 + m.actualBoundingBoxLeft - m.actualBoundingBoxRight) / 2,
      (25 + m.actualBoundingBoxAscent - m.actualBoundingBoxDescent) / 2,
    );
    const pixels = ctx.getImageData(0, 0, 25, 25);
    for (let i = 0; i < pixels.data.length; i += 4) {
      for (let c = 0; c < 3; c++) pixels.data[i + c] = Math.round(pixels.data[i + c] / 51) * 51;
      pixels.data[i + 3] = pixels.data[i + 3] > 111 ? 255 : 0;
    }
    if (!pixels.data.some((value, i) => i % 4 === 3 && value)) return;
    ctx.putImageData(pixels, 0, 0);
    canvas.hidden = false;
  } catch {
    // Keep the text emoji if canvas access is blocked.
  }
};
