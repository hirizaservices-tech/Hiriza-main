import { useCallback, useEffect, useRef, useState } from 'react';
import { FaceMonitor, type IntegrityEvent } from '../lib/integrity';
import { startFaceChecks, type FaceChecks } from '../lib/faceDetector';

type CameraStatus = 'starting' | 'on' | 'blocked' | 'stopped';
type FaceStatus = 'starting' | 'on' | 'unavailable';

/**
 * Self-view for the AI interview. The video is never recorded or uploaded: it only feeds this preview and the
 * in-browser face check. Problems are reported as advisory notes through onEvent.
 */
export function CameraPanel({ onEvent }: { onEvent: (e: IntegrityEvent) => void }) {
  const video = useRef<HTMLVideoElement>(null);
  const stream = useRef<MediaStream | null>(null);
  const faces = useRef<FaceChecks | null>(null);
  const monitor = useRef<FaceMonitor | null>(null);
  const emit = useRef(onEvent);
  emit.current = onEvent;
  const [status, setStatus] = useState<CameraStatus>('starting');
  const [faceStatus, setFaceStatus] = useState<FaceStatus>('starting');

  const stopAll = useCallback(() => {
    monitor.current?.finish(Date.now());
    faces.current?.stop();
    faces.current = null;
    stream.current?.getTracks().forEach((t) => t.stop());
    stream.current = null;
  }, []);

  const start = useCallback(async () => {
    setStatus('starting'); setFaceStatus('starting');
    if (!navigator.mediaDevices?.getUserMedia) { setStatus('blocked'); emit.current({ kind: 'camera_lost' }); return; }
    try {
      const s = await navigator.mediaDevices.getUserMedia({ video: { width: 320, height: 240, facingMode: 'user' }, audio: false });
      stream.current = s;
      s.getVideoTracks()[0]?.addEventListener('ended', () => { setStatus('stopped'); emit.current({ kind: 'camera_lost' }); });
      if (video.current) { video.current.srcObject = s; await video.current.play().catch(() => undefined); }
      setStatus('on');

      monitor.current = new FaceMonitor((e) => emit.current(e));
      const checks = video.current ? await startFaceChecks(video.current, (n) => monitor.current?.observe(Date.now(), n)) : null;
      faces.current = checks;
      setFaceStatus(checks ? 'on' : 'unavailable');
    } catch {
      setStatus('blocked');
      emit.current({ kind: 'camera_lost' });
    }
  }, []);

  useEffect(() => { void start(); return stopAll; }, [start, stopAll]);

  const label =
    status === 'on' ? 'Camera on' : status === 'starting' ? 'Starting the camera…' : status === 'blocked' ? 'Camera blocked' : 'Camera stopped';

  return (
    <section className="rounded-2xl border border-line bg-white p-3" aria-label="Camera self-view">
      <div className="overflow-hidden rounded-xl bg-navy" style={{ aspectRatio: '4 / 3' }}>
        <video ref={video} muted playsInline autoPlay className="h-full w-full object-cover" style={{ transform: 'scaleX(-1)' }} aria-label="Your camera preview" />
      </div>
      <p className="mt-2 text-sm font-medium text-ink" role="status">{label}</p>
      {status === 'on' && (
        <p className="text-xs text-muted">
          {faceStatus === 'on' ? 'Face checks are running in your browser.' : faceStatus === 'starting' ? 'Loading face checks…' : 'Face checks aren’t available on this device. The camera still works.'}
        </p>
      )}
      {(status === 'blocked' || status === 'stopped') && (
        <div className="mt-1">
          <p className="text-xs text-muted">Allow camera access in your browser, then try again. The interview can continue, and the camera problem is noted for review.</p>
          <button className="btn-secondary mt-2 w-full" onClick={() => { stopAll(); void start(); }}>Try the camera again</button>
        </div>
      )}
      <p className="mt-2 text-xs text-muted">Your video isn’t recorded, uploaded, or stored.</p>
    </section>
  );
}
