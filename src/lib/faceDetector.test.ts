import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { FACE_MODEL_URL, FACE_WASM_BASE, MEDIAPIPE_VERSION } from './faceDetector';

describe('face detector configuration', () => {
  it('pins the WebAssembly files to the installed library version, so an upgrade cannot silently mismatch them', () => {
    const installed = JSON.parse(readFileSync(join(__dirname, '../../node_modules/@mediapipe/tasks-vision/package.json'), 'utf8')).version;
    expect(MEDIAPIPE_VERSION).toBe(installed);
    expect(FACE_WASM_BASE).toContain(`@mediapipe/tasks-vision@${installed}/wasm`);
  });
  it('loads files only over https', () => {
    expect(FACE_WASM_BASE.startsWith('https://')).toBe(true);
    expect(FACE_MODEL_URL.startsWith('https://')).toBe(true);
    expect(FACE_MODEL_URL.endsWith('.tflite')).toBe(true);
  });
});
