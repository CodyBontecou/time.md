import type { TrackedTarget } from '../../types';
import type { ScreenTimeAuthorization, ScreenTimeDetailedUsage, ScreenTimeProvider, ScreenTimeUsage } from './types';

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

  async getDetailedUsage(date: Date): Promise<ScreenTimeDetailedUsage[]> {
    const day = date.getDate();
    const start = new Date(date);
    start.setHours(9, 0, 0, 0);

    return [
      {
        kind: 'application',
        identifier: 'com.reddit.Reddit',
        displayName: 'Reddit',
        category: 'Social',
        deviceName: 'Demo iPhone',
        deviceModel: 'iPhone',
        startMs: start.getTime(),
        endMs: start.getTime() + 30 * 60 * 1000,
        durationMs: Math.max(0, 44 + seededOffset('reddit', day)) * 60 * 1000,
        minutes: Math.max(0, 44 + seededOffset('reddit', day)),
        pickups: 8,
        notifications: 3,
      },
      {
        kind: 'webDomain',
        identifier: 'instagram.com',
        displayName: 'instagram.com',
        category: 'Social',
        deviceName: 'Demo iPhone',
        deviceModel: 'iPhone',
        startMs: start.getTime() + 2 * 60 * 60 * 1000,
        endMs: start.getTime() + 2.5 * 60 * 60 * 1000,
        durationMs: Math.max(0, 22 + seededOffset('instagram', day)) * 60 * 1000,
        minutes: Math.max(0, 22 + seededOffset('instagram', day)),
      },
    ];
  },
};
