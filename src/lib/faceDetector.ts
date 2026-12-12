// Optional in-browser face-presence check using MediaPipe. Video frames never leave the browser.
// It needs the model and the WebAssembly files, which are fetched from public hosts when the interview starts.
// If anything fails (offline, blocked, unsupported device), face checks are simply off and the interview continues.

/**
 * Must equal the exact @mediapipe/tasks-vision version installed from package-lock.json.
 * The JavaScript API comes from the bundled npm package, but the WebAssembly runtime is
 * fetched from the CDN at this version, and the two must come from the same release.
 * package.json pins the dependency exactly (no "^") so an install cannot drift away from
 * this constant; faceDetector.test.ts checks the constant, package.json, the lockfile and
 * the installed package against each other.
 */
export const MEDIAPIPE_VERSION = '1.2.0';
export const FACE_WASM_BASE = `https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@${MEDIAPIPE_VERSION}/wasm`;
export const FACE_MODEL_URL = 'https://storage.googleapis.com/mediapipe-models/face_detector/blaze_face_short_range/float16/1/blaze_face_short_range.tflite';

export interface FaceChecks { stop: () => void }

export async function startFaceChecks(video: HTMLVideoElement, onFaces: (count: number) => void, intervalMs = 500): Promise<FaceChecks | null> {
  try {
    const { FilesetResolver, FaceDetector } = await import('@mediapipe/tasks-vision');
    const fileset = await FilesetResolver.forVisionTasks(FACE_WASM_BASE);
    const detector = await FaceDetector.createFromOptions(fileset, {
      baseOptions: { modelAssetPath: FACE_MODEL_URL, delegate: 'CPU' },
      runningMode: 'VIDEO',
      minDetectionConfidence: 0.5,
    });
    const timer = window.setInterval(() => {
      if (video.readyState < 2 || video.videoWidth === 0) return;
      try { onFaces(detector.detectForVideo(video, performance.now()).detections.length); } catch { /* skip a bad frame */ }
    }, intervalMs);
    return { stop: () => { window.clearInterval(timer); try { detector.close(); } catch { /* already closed */ } } };
  } catch {
    return null;
  }
}
