import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseGIF, decompressFrames } from 'gifuct-js';
import { availableMoods, frameAt, restore, RUN_RATE } from './model';
test('original run GIF keeps all 17 frames; both directions share it', () => {
  const bytes = readFileSync(new URL('../public/pets/doro-action-run-left.gif', import.meta.url));
  const gif = parseGIF(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset+bytes.byteLength));
  const frames = decompressFrames(gif,true);
  assert.equal(frames.length,17); assert.equal(gif.lsd.width,115);
  assert.equal(frames.reduce((sum,f)=>sum+f.delay,0),340);
  assert.equal(frames[0].patch[3],0);
});
test('0.64x playback loops at 531.25ms and handles the frame boundaries', () => {
  const delays = Array(17).fill(20);
  assert.equal(frameAt(31,delays,RUN_RATE),0);
  assert.equal(frameAt(31.25,delays,RUN_RATE),1);
  assert.equal(frameAt(531.25,delays,RUN_RATE),0);
});
test('menus keep all expressions, and run is only offered with an asset', () => {
  assert.equal(availableMoods('doro').length,8);
  assert.ok(!availableMoods('taffy').includes('run'));
});
test('bad preferences and hidden startup recover to a visible pet', () => {
  assert.deepEqual(restore('{'), {pet:'doro',mode:'full'});
  assert.deepEqual(restore('{"pet":"doro-live2d","mode":"hidden"}'), {pet:'doro',mode:'full'});
  assert.deepEqual(restore('{"pet":"taffy","mode":"mini"}'), {pet:'taffy',mode:'mini'});
});
