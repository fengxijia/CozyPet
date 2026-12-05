export const moods = { idle: '发呆', think: '思考', sad: '难过', cheer: '开心', angry: '生气', love: '比心', sleep: '打瞌睡', run: '跑步' } as const;
export type Mood = keyof typeof moods;
export type Mode = 'full' | 'mini' | 'hidden';
export type Pet = 'doro' | 'taffy';
export const pets: Record<Pet, string> = { doro: 'Doro', taffy: 'Taffy' };
export const modes: Record<Mode, string> = { full: '完整', mini: '小图标', hidden: '隐藏' };
export const RUN_RATE = 0.64;
export function availableMoods(pet: Pet): Mood[] { return (Object.keys(moods) as Mood[]).filter(m => m !== 'run' || pet === 'doro'); }
export function frameAt(elapsed: number, durations: number[], rate: number): number {
  const total = durations.reduce((sum, d) => sum + d, 0);
  if (total <= 0 || rate <= 0) return 0;
  let cursor = Math.max(0, elapsed * rate) % total;
  for (let i = 0; i < durations.length; i++) { if (cursor < durations[i]) return i; cursor -= durations[i]; }
  return 0;
}
export function restore(raw: string | null): { pet: Pet; mode: Mode } {
  try { const value = JSON.parse(raw ?? '{}'); return { pet: Object.hasOwn(pets, value.pet) ? value.pet : 'doro', mode: value.mode === 'mini' ? 'mini' : 'full' }; }
  catch { return { pet: 'doro', mode: 'full' }; }
}
