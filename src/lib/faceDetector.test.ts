import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { FACE_MODEL_URL, FACE_WASM_BASE, MEDIAPIPE_VERSION } from './faceDetector';

const root = join(__dirname, '../..');
const readJson = (path: string) => JSON.parse(readFileSync(join(root, path), 'utf8'));
const PKG = '@mediapipe/tasks-vision';

describe('face detector configuration', () => {
  it('pins the WebAssembly files to the installed library version, so an upgrade cannot silently mismatch them', () => {
    const installed = readJson(`node_modules/${PKG}/package.json`).version;
    expect(MEDIAPIPE_VERSION).toBe(installed);
    expect(FACE_WASM_BASE).toContain(`${PKG}@${installed}/wasm`);
  });

  it('pins the dependency to one exact version in package.json, matching the constant', () => {
    const spec = readJson('package.json').dependencies[PKG];
    // A range such as "^1.1.1" lets a fresh install resolve a newer JavaScript package
    // while the CDN WebAssembly stays on the old one. Only an exact version is safe.
    expect(spec).toMatch(/^\d+\.\d+\.\d+$/);
    expect(spec).toBe(MEDIAPIPE_VERSION);
  });

  it('matches the version recorded in package-lock.json, which is what npm ci installs', () => {
    const lock = readJson('package-lock.json');
    expect(lock.packages[''].dependencies[PKG]).toBe(MEDIAPIPE_VERSION);
    expect(lock.packages[`node_modules/${PKG}`].version).toBe(MEDIAPIPE_VERSION);
  });

  it('builds the CDN path from the constant only', () => {
    expect(FACE_WASM_BASE).toBe(`https://cdn.jsdelivr.net/npm/${PKG}@${MEDIAPIPE_VERSION}/wasm`);
  });

  it('loads files only over https', () => {
    expect(FACE_WASM_BASE.startsWith('https://')).toBe(true);
    expect(FACE_MODEL_URL.startsWith('https://')).toBe(true);
    expect(FACE_MODEL_URL.endsWith('.tflite')).toBe(true);
  });
});
