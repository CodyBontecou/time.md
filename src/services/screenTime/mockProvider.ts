import type { TrackedTarget } from '../../types';
import type { ScreenTimeAuthorization, ScreenTimeProvider, ScreenTimeUsage } from './types';

function seededOffset(id: string, day: number): number {
  const seed = id.split('').reduce((sum, char) => sum + char.charCodeAt(0), 0) + day * 17;
  return (seed % 21) - 10;
}

export const mockScreenTimeProvider: ScreenTimeProvider = {
  kind: 'mock',

  async getAuthorizationStatus(): Promise<ScreenTimeAuthorization> {
    return 'authorized';
  },

  async requestAuthorization(): Promise<ScreenTimeAuthorization> {
    return 'authorized';
  },

  async getDailyUsage(date: Date, targets: TrackedTarget[]): Promise<ScreenTimeUsage[]> {
    const day = date.getDate();

    return targets.map((target) => ({
      targetId: target.id,
      minutes: Math.max(0, target.minutes + seededOffset(target.id, day)),
      source: 'mock',
    }));
  },
};
