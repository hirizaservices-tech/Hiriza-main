import { getCachedValue, invalidateCachedValue } from './cache';
import { supabase } from './supabase';

export interface CareerTrackOption {
  id: string;
  name: string;
}

/** Career tracks are admin-maintained reference data; cache for five minutes. */
export function getActiveCareerTracks(): Promise<CareerTrackOption[]> {
  return getCachedValue('reference:career-tracks:active', 5 * 60_000, async () => {
    if (!supabase) throw new Error('The backend is not connected.');
    const { data, error } = await supabase
      .from('career_tracks')
      .select('id, name')
      .eq('is_active', true)
      .order('sort_order');
    if (error) throw error;
    return (data ?? []) as CareerTrackOption[];
  });
}

/** Call after an administrator changes the active career-track catalogue. */
export function invalidateCareerTracks(): void {
  invalidateCachedValue('reference:career-tracks:active');
}
