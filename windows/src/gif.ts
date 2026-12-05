import { parseGIF, decompressFrames } from 'gifuct-js';
import { frameAt } from './model';
/** Decode only the small running GIF; original expression GIFs use the browser decoder. */
export async function loadRunGif(url: string) {
  const response = await fetch(url);
  if (!response.ok) throw new Error('跑步动画加载失败');
  const gif = parseGIF(await response.arrayBuffer());
  const frames = decompressFrames(gif, true);
  if (!frames.length) throw new Error('跑步动画没有画面');
  const width = gif.lsd.width, height = gif.lsd.height;
  const surface = document.createElement('canvas'); surface.width = width; surface.height = height;
  const ctx = surface.getContext('2d')!;
  const patch = document.createElement('canvas');
  const images: ImageData[] = [];
  for (const frame of frames) {
    const before = frame.disposalType === 3 ? ctx.getImageData(0, 0, width, height) : null;
    const d = frame.dims; patch.width = d.width; patch.height = d.height;
    patch.getContext('2d')!.putImageData(new ImageData(new Uint8ClampedArray(frame.patch), d.width, d.height), 0, 0);
    ctx.drawImage(patch, d.left, d.top);
    images.push(ctx.getImageData(0, 0, width, height));
    if (frame.disposalType === 2) ctx.clearRect(d.left, d.top, d.width, d.height);
    if (before) ctx.putImageData(before, 0, 0);
  }
  const durations = frames.map(f => Math.max(20, f.delay || 100));
  return { width, height, draw(canvas: HTMLCanvasElement, elapsed: number, rate: number) {
    if (canvas.width !== width || canvas.height !== height) { canvas.width = width; canvas.height = height; }
    canvas.getContext('2d')!.putImageData(images[frameAt(elapsed, durations, rate)], 0, 0);
  }};
}
