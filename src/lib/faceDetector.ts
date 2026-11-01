// Optional in-browser face-presence check using MediaPipe. Video frames never leave the browser.
// It needs the model and the WebAssembly files, which are fetched from public hosts when the interview starts.
// If anything fails (offline, blocked, unsupported device), face checks are simply off and the interview continues.

/** Must match the installed @mediapipe/tasks-vision version (a test checks this). */
export const MEDIAPIPE_VERSION = '1.1.1';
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
